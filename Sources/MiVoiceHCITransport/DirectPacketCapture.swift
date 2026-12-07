import Foundation
import Security
import XPC

/// Uses the existing Apple capture right and an enabled HCI diagnostics configuration.
/// Never creates/replaces authorization policy or changes HCI debug preferences.
/// XPC protocol reference: DaviBaum/iRemote-A2854 (MIT, Jono Shaw, 2026).
public final class DirectPacketCapture {
    private let interactiveAuthorization: Bool
    public init(interactiveAuthorization: Bool = true) { self.interactiveAuthorization = interactiveAuthorization }
    private let queue = DispatchQueue(label: "local.mivoice.capture")
    private var connection: xpc_connection_t?
    private var authorization: AuthorizationRef?
    private var generation = 0
    private var authorized = false
    private var requestedAuth = false
    private var trafficWindow = ProcessInfo.processInfo.systemUptime
    private var trafficBytes = 0
    public var onPacket: ((Data) -> Void)?
    public var onFailure: ((String) -> Void)?
    public var onStatus: ((String, Bool) -> Void)?

    public func start() { queue.async { self.startOnQueue() } }
    public func stop() { queue.async { self.stopOnQueue() } }
    private func status(_ text: String, ready: Bool = false) {
        let epoch = generation
        DispatchQueue.main.async {
            guard self.queue.sync(execute: { self.generation == epoch }) else { return }
            self.onStatus?(text, ready)
        }
    }
    private func stopOnQueue() {
        generation += 1
        if let connection { xpc_connection_cancel(connection) }
        connection = nil; authorized = false
        if let authorization { AuthorizationFree(authorization, [.destroyRights]) }
        authorization = nil
    }
    private func fail(_ message: String) {
        stopOnQueue(); status(message)
        let epoch = generation
        DispatchQueue.main.async { [weak self] in
            guard let self, self.queue.sync(execute: { self.generation == epoch }) else { return }
            self.onFailure?(message)
        }
    }
    private func startOnQueue() {
        stopOnQueue(); requestedAuth = false
        let epoch = generation
        let conn = xpc_connection_create_mach_service("com.apple.bluetooth.BTPacketLogger", queue, UInt64(XPC_CONNECTION_MACH_SERVICE_PRIVILEGED))
        connection = conn
        xpc_connection_set_event_handler(conn) { [weak self] object in
            guard let self, self.generation == epoch else { return }
            self.handle(object, epoch: epoch, isReply: false)
        }
        status("正在连接系统蓝牙音频通道…")
        xpc_connection_activate(conn)
        send(xpc_dictionary_create_empty(), epoch: epoch)
        queue.asyncAfter(deadline: .now() + 25) { [weak self] in
            guard let self, self.generation == epoch, !self.authorized, !self.requestedAuth else { return }
            self.fail("蓝牙通道无响应；请点击启动重试")
        }
    }
    private func send(_ message: xpc_object_t, epoch: Int) {
        guard let connection else { return }
        xpc_connection_send_message_with_reply(connection, message, queue) { [weak self] object in
            guard let self, self.generation == epoch else { return }
            self.handle(object, epoch: epoch, isReply: true)
        }
    }
    private func handle(_ object: xpc_object_t, epoch: Int, isReply: Bool) {
        if xpc_get_type(object) == XPC_TYPE_ERROR {
            if !isReply { fail("蓝牙通道已断开；请点击启动重试") }
            return
        }
        guard xpc_get_type(object) == XPC_TYPE_DICTIONARY else { return }
        if let required = xpc_dictionary_get_value(object, "RequiresAuth"), xpc_get_type(required) == XPC_TYPE_BOOL {
            if xpc_bool_get_value(required) {
                guard !requestedAuth else { fail("蓝牙授权未通过，请重新启动控制并授权"); return }
                requestedAuth = true
                status(interactiveAuthorization ? "请在 macOS 对话框中授权 Bluetooth Data Capture" : "后台服务正在申请系统蓝牙采集权限")
                authorize(epoch: epoch)
            } else { authorized = true; status("蓝牙采集已就绪", ready: true) }
            return
        }
        var length = 0
        guard let bytes = xpc_dictionary_get_data(object, "packet", &length), length > 0, length < 70_000 else { return }
        let packet = Data(bytes: bytes, count: length)
        if packet.range(of: Data("Bluetooth Profile Required".utf8)) != nil {
            fail("蓝牙采集配置未生效，请检查系统配置后重试")
            return
        }
        guard authorization != nil || authorized else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if now - trafficWindow >= 1 { trafficWindow = now; trafficBytes = 0 }
        trafficBytes += length
        guard trafficBytes < 8_388_608 else { fail("蓝牙流量异常，采集已停止"); return }
        if !authorized { authorized = true; status("蓝牙采集已就绪", ready: true) }
        onPacket?(packet)
    }
    private func authorize(epoch: Int) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var ref: AuthorizationRef?
            var result = AuthorizationCreate(nil, nil, [], &ref)
            if result == errAuthorizationSuccess, let ref {
                result = "com.apple.PacketLogger.HCI".withCString { name in
                    var item = AuthorizationItem(name: name, valueLength: 0, value: nil, flags: 0)
                    return withUnsafeMutablePointer(to: &item) { pointer in
                        var rights = AuthorizationRights(count: 1, items: pointer)
                        var flags: AuthorizationFlags = [.extendRights, .preAuthorize]
                        if self?.interactiveAuthorization == true { flags.insert(.interactionAllowed) }
                        return AuthorizationCopyRights(ref, &rights, nil, flags, nil)
                    }
                }
            }
            guard let self else { if let ref { AuthorizationFree(ref, [.destroyRights]) }; return }
            self.queue.async {
                guard self.generation == epoch else { if let ref { AuthorizationFree(ref, [.destroyRights]) }; return }
                guard result == errAuthorizationSuccess, let ref else {
                    if let ref { AuthorizationFree(ref, [.destroyRights]) }
                    self.fail(result == errAuthorizationCanceled ? "蓝牙授权已取消" : "蓝牙授权失败（\(result)），请先用 Apple PacketLogger 完成一次授权")
                    return
                }
                self.authorization = ref
                var form = AuthorizationExternalForm()
                let code = AuthorizationMakeExternalForm(ref, &form)
                guard code == errAuthorizationSuccess else { self.fail("蓝牙授权封装失败（\(code)）"); return }
                let message = xpc_dictionary_create_empty()
                withUnsafeBytes(of: &form) { p in xpc_dictionary_set_data(message, "Authentication", p.baseAddress, p.count) }
                _ = withUnsafeMutableBytes(of: &form) { $0.initializeMemory(as: UInt8.self, repeating: 0) }
                self.send(message, epoch: epoch)
                self.queue.asyncAfter(deadline: .now() + 18) {
                    if self.generation == epoch && !self.authorized { self.fail("授权后蓝牙通道未就绪，请启动重试") }
                }
            }
        }
    }
}
