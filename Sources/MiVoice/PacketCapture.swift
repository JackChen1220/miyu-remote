import Foundation
import MiVoiceHCITransport

private final class PacketReceiver: NSObject, MiVoiceHCIPacketReceiver {
    var packet: ((Data, @escaping () -> Void) -> Void)?
    var update: ((String, Bool) -> Void)?
    func receive(_ data: Data, reply: @escaping () -> Void) { if let packet { packet(data, reply) } else { reply() } }
    func status(_ message: String, ready: Bool) { update?(message, ready) }
}

/// Prefers the separately approved, version-pinned root capture service. If it is
/// absent or unavailable, the existing normal interactive authorization remains.
final class PacketCapture {
    private let queue = DispatchQueue(label: "local.mivoice.transport")
    private var direct: DirectPacketCapture?
    private var helper: NSXPCConnection?
    private var receiver: PacketReceiver?
    private var generation = 0
    private var tryingHelper = false
    private var backendValue = "stopped"
    private let interactiveAuthorization: Bool
    init(interactiveAuthorization: Bool = true) { self.interactiveAuthorization = interactiveAuthorization }
    var backend: String { queue.sync { backendValue } }
    var onPacket: ((Data) -> Void)?
    var onStatus: ((String, Bool) -> Void)?

    func start() {
        queue.async { [self] in
            self.stopOnQueue()
            let epoch = self.generation
            guard let requirement = self.helperRequirement() else { self.startDirect(epoch: epoch); return }
            self.tryingHelper = true; self.backendValue = "helper_connecting"
            let connection = NSXPCConnection(machServiceName: HCIServiceIdentity.machService, options: .privileged)
            connection.setCodeSigningRequirement(requirement)
            connection.remoteObjectInterface = NSXPCInterface(with: MiVoiceHCIServiceProtocol.self)
            connection.exportedInterface = NSXPCInterface(with: MiVoiceHCIPacketReceiver.self)
            let receiver = PacketReceiver()
            receiver.packet = { [weak self] data, reply in
                guard let self else { reply(); return }
                self.queue.async {
                    defer { reply() }
                    guard self.generation == epoch, self.tryingHelper else { return }
                    self.onPacket?(data)
                }
            }
            receiver.update = { [weak self] message, ready in
                self?.queue.async {
                    guard let self, self.generation == epoch, self.tryingHelper else { return }
                    if ready { self.backendValue = "privileged_helper" }
                    self.status(message, ready: ready, epoch: epoch)
                }
            }
            connection.exportedObject = receiver
            connection.invalidationHandler = { [weak self] in self?.queue.async { self?.fallback(epoch: epoch) } }
            connection.interruptionHandler = { [weak connection] in connection?.invalidate() }
            self.helper = connection; self.receiver = receiver
            connection.resume()
            let remote = connection.remoteObjectProxyWithErrorHandler { [weak self] _ in
                self?.queue.async { self?.fallback(epoch: epoch) }
            } as? MiVoiceHCIServiceProtocol
            remote?.begin { version, accepted, _ in
                self.queue.async {
                    guard self.generation == epoch, self.tryingHelper else { return }
                    guard version == HCIServiceIdentity.version, accepted, connection.effectiveUserIdentifier == 0 else { self.fallback(epoch: epoch); return }
                    // Receiving a reply is not proof that the HCI stream is ready.
                    if self.backendValue != "privileged_helper" { self.backendValue = "helper_authorizing" }
                }
            }
            self.queue.asyncAfter(deadline: .now() + 3) {
                guard self.generation == epoch, self.backendValue == "helper_connecting" else { return }
                self.fallback(epoch: epoch)
            }
            self.queue.asyncAfter(deadline: .now() + 28) {
                guard self.generation == epoch, self.backendValue == "helper_authorizing" else { return }
                self.fallback(epoch: epoch)
            }
        }
    }
    func stop() { queue.async { self.stopOnQueue() } }
    private func stopOnQueue() {
        generation += 1; tryingHelper = false; backendValue = "stopped"
        direct?.stop(); direct = nil
        helper?.invalidate(); helper = nil; receiver = nil
    }
    private func fallback(epoch: Int) {
        guard generation == epoch, tryingHelper else { return }
        tryingHelper = false; helper?.invalidate(); helper = nil; receiver = nil
        status("后台采集服务不可用，使用标准授权", ready: false, epoch: epoch)
        startDirect(epoch: epoch)
    }
    private func startDirect(epoch: Int) {
        guard generation == epoch else { return }
        backendValue = "direct"
        let direct = DirectPacketCapture(interactiveAuthorization: interactiveAuthorization)
        direct.onPacket = { [weak self] data in
            self?.queue.async { guard let self, self.generation == epoch else { return }; self.onPacket?(data) }
        }
        direct.onStatus = { [weak self] text, ready in
            self?.queue.async { self?.status(text, ready: ready, epoch: epoch) }
        }
        self.direct = direct; direct.start()
    }
    private func status(_ text: String, ready: Bool, epoch: Int) {
        guard generation == epoch else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.queue.sync(execute: { self.generation == epoch }) else { return }
            self.onStatus?(text, ready)
        }
    }
    private func helperRequirement() -> String? {
        guard let url = Bundle.main.url(forResource: "HCIHelperIdentity", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let object = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String],
              let hash = object["codeHash"] else { return nil }
        return HCIServiceIdentity.requirement(identifier: HCIServiceIdentity.helperIdentifier, codeHash: hash)
    }
}
