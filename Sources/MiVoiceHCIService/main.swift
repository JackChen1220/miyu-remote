import Foundation
import Security
import Darwin
import MiVoiceHCITransport

// No command runner, preference mutation or general filesystem API is exported.
// The service only acquires the existing Apple capture right as root and relays
// bounded packets to the exact, installation-approved client code hash and UID.
final class CaptureSession: NSObject, MiVoiceHCIServiceProtocol {
    let connection: NSXPCConnection
    weak var host: CaptureHost?
    private var pending: [Data] = []
    private var awaitingAck = false
    private var epoch = 0
    init(connection: NSXPCConnection, host: CaptureHost) { self.connection = connection; self.host = host }
    func begin(reply: @escaping (Int, Bool, String) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let host = self.host else { reply(1, false, "service_unavailable"); return }
            if let previous = host.active, previous !== self { previous.end(); previous.connection.invalidate() }
            self.reset(); host.resetBackpressure(); host.active = self; host.capture.start()
            reply(HCIServiceIdentity.version, true, "starting")
        }
    }
    func stop(reply: @escaping () -> Void) { DispatchQueue.main.async { self.end(); reply() } }
    func end() {
        if host?.active === self { host?.capture.stop(); host?.active = nil }
        reset()
    }
    private func reset() { epoch += 1; pending.removeAll(); awaitingAck = false }
    func sendStatus(_ text: String, ready: Bool) {
        (connection.remoteObjectProxy as? MiVoiceHCIPacketReceiver)?.status(text, ready: ready)
    }
    func enqueue(_ packet: Data) {
        guard packet.count < 70_000 else { return }
        guard pending.count < 32 else { sendStatus("后台音频接收过慢，已停止", ready: false); end(); connection.invalidate(); return }
        pending.append(packet); pump()
    }
    private func pump() {
        guard !awaitingAck, !pending.isEmpty else { return }
        awaitingAck = true
        let packet = pending.removeFirst(), token = epoch
        let remote = connection.remoteObjectProxyWithErrorHandler { [weak self] _ in
            DispatchQueue.main.async { self?.end() }
        } as? MiVoiceHCIPacketReceiver
        remote?.receive(packet) { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.epoch == token else { return }
                self.awaitingAck = false; self.pump()
            }
        }
    }
}

final class CaptureHost: NSObject, NSXPCListenerDelegate {
    let policy: HCIClientPolicy
    let capture = DirectPacketCapture(interactiveAuthorization: false)
    var active: CaptureSession?
    private let lock = NSLock()
    private var connections: [UUID: NSXPCConnection] = [:]
    private let handoffSlots = DispatchSemaphore(value: 32)
    private var handoffFailed = false
    func resetBackpressure() { lock.lock(); handoffFailed = false; lock.unlock() }
    init(policy: HCIClientPolicy) {
        self.policy = policy; super.init()
        capture.onStatus = { [weak self] text, ready in self?.active?.sendStatus(text, ready: ready) }
        capture.onFailure = { [weak self] _ in self?.active?.connection.invalidate() }
        capture.onPacket = { [weak self] packet in
            guard let self else { return }
            guard self.handoffSlots.wait(timeout: .now()) == .success else {
                self.lock.lock(); let announce = !self.handoffFailed; self.handoffFailed = true; self.lock.unlock()
                if announce { DispatchQueue.main.async { self.active?.sendStatus("后台音频交接过慢，已停止", ready: false); self.active?.connection.invalidate() } }
                return
            }
            // Never wait synchronously on main: DirectPacketCapture's status
            // callbacks validate their generation by reading its serial queue.
            DispatchQueue.main.async { defer { self.handoffSlots.signal() }; self.active?.enqueue(packet) }
        }
    }
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard policy.allows(userID: connection.effectiveUserIdentifier), let requirement = policy.clientRequirement else { return false }
        lock.lock(); defer { lock.unlock() }
        guard connections.count < 4 else { return false }
        let id = UUID(), session = CaptureSession(connection: connection, host: self)
        // The OS evaluates the dynamic peer identity for the connection; PID-only
        // lookup or a caller-supplied application name is deliberately insufficient.
        connection.setCodeSigningRequirement(requirement)
        connection.exportedInterface = NSXPCInterface(with: MiVoiceHCIServiceProtocol.self)
        connection.remoteObjectInterface = NSXPCInterface(with: MiVoiceHCIPacketReceiver.self)
        connection.exportedObject = session
        connection.invalidationHandler = { [weak self, weak session, weak connection] in
            DispatchQueue.main.async {
                session?.end(); connection?.exportedObject = nil
                self?.lock.lock(); self?.connections.removeValue(forKey: id); self?.lock.unlock()
            }
        }
        connection.interruptionHandler = { [weak connection] in connection?.invalidate() }
        connections[id] = connection; connection.resume(); return true
    }
}

if CommandLine.arguments.contains("--probe-authorization") {
    var authorization: AuthorizationRef?
    var status = AuthorizationCreate(nil, nil, [], &authorization)
    if status == errAuthorizationSuccess, let authorization {
        status = "com.apple.PacketLogger.HCI".withCString { name in
            var item = AuthorizationItem(name: name, valueLength: 0, value: nil, flags: 0)
            return withUnsafeMutablePointer(to: &item) { ptr in
                var rights = AuthorizationRights(count: 1, items: ptr)
                return AuthorizationCopyRights(authorization, &rights, nil, [.extendRights, .preAuthorize], nil)
            }
        }
        AuthorizationFree(authorization, [.destroyRights])
    }
    print("{\"root\":\(geteuid() == 0),\"authorization_status\":\(status),\"interaction_allowed\":false}")
    exit(status == errAuthorizationSuccess ? 0 : 1)
}

guard geteuid() == 0 else { fputs("MiVoiceHCIService requires a system service installation.\n", stderr); exit(1) }
do {
    let url = URL(fileURLWithPath: HCIServiceIdentity.policyPath)
    for path in [url.path, url.deletingLastPathComponent().path, "/Library/Application Support/MiVoice", "/Library/Application Support", "/Library"] {
        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        guard (attributes[.ownerAccountID] as? NSNumber)?.intValue == 0,
              let mode = attributes[.posixPermissions] as? NSNumber, mode.intValue & 0o022 == 0,
              (attributes[.type] as? FileAttributeType) != .typeSymbolicLink else { throw NSError(domain: "Unsafe policy ownership", code: 1) }
    }
    let policy = try PropertyListDecoder().decode(HCIClientPolicy.self, from: Data(contentsOf: url))
    guard policy.clientRequirement != nil else { throw NSError(domain: "Invalid client policy", code: 2) }
    let host = CaptureHost(policy: policy)
    let listener = NSXPCListener(machServiceName: HCIServiceIdentity.machService)
    listener.delegate = host; listener.resume()
    withExtendedLifetime((host, listener)) { dispatchMain() }
} catch { fputs("MiVoice HCI policy rejected: \(error.localizedDescription)\n", stderr); exit(1) }
