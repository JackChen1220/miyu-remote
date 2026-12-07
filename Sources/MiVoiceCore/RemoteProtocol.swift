import Foundation

public enum RemoteButton: String, CaseIterable, Codable {
    case microphone, confirm, back, up, down, left, right, menu, home, power, volumeUp, volumeDown
    public var label: String {
        switch self {
        case .microphone: return "麦克风"
        case .confirm: return "确认"
        case .back: return "返回"
        case .up: return "上"
        case .down: return "下"
        case .left: return "左"
        case .right: return "右"
        case .menu: return "菜单"
        case .home: return "主页"
        case .power: return "电源"
        case .volumeUp: return "音量＋"
        case .volumeDown: return "音量－"
        }
    }
    public static func keyboard(_ usage: UInt8) -> Self? {
        switch usage {
        case 0x3e: return .microphone
        case 0x28: return .confirm
        case 0xf1, 0x29, 0x2a: return .back
        case 0x52: return .up
        case 0x51: return .down
        case 0x50: return .left
        case 0x4f: return .right
        case 0x65: return .menu
        case 0x4a: return .home
        case 0x66: return .power
        default: return nil
        }
    }
}

/// Binds a changing ACL handle only to a F5 report correlated with the target
/// HID device. Unrelated audio/keyboard notifications are discarded immediately.
public struct XiaomiAudioGate {
    public private(set) var connection: UInt16?
    private var armTime: TimeInterval?
    private var recentF5: (UInt16, TimeInterval)?
    public init() {}
    public mutating func arm(now: TimeInterval) {
        armTime = now
        connection = nil
        if let (handle, time) = recentF5, abs(now - time) <= 0.25 { connection = handle }
    }
    public mutating func reset() { connection = nil; armTime = nil; recentF5 = nil }
    public mutating func accept(_ item: PacketLoggerATTValue, now: TimeInterval) -> Data? {
        if item.attributeHandle == 0x2e, item.value.count == 8,
           item.value[2] == 0x3e, item.value.dropFirst(3).allSatisfy({ $0 == 0 }) {
            recentF5 = (item.connectionHandle, now)
            if let armTime, abs(now - armTime) <= 0.25 { connection = item.connectionHandle }
        }
        guard item.connectionHandle == connection,
              [UInt16(0x40), 0x44, 0x48].contains(item.attributeHandle),
              item.value.count == 60 else { return nil }
        let bytes = [UInt8](item.value)
        guard bytes[0] == 1, [8, 0x38, 0xc8, 0xf8].contains(bytes[1]),
              bytes[2] == 0xad, bytes[3] == 0, bytes[4] == 0 else { return nil }
        return Data(bytes[2..<59])
    }
}

public enum VoicePhase: Equatable { case idle, recording, draining, recognizing, ready, cancelled }

/// Confirm presses during capture or recognition are discarded, never queued.
/// A focus change invalidates a pending confirmation.
public struct ConfirmGate {
    public private(set) var phase: VoicePhase = .idle
    public private(set) var targetPID: Int32?
    public init() {}
    public mutating func start(pid: Int32) { targetPID = pid; phase = .recording }
    public mutating func release() { if phase == .recording { phase = .draining } }
    public mutating func drained() { if phase == .draining { phase = .recognizing } }
    public mutating func textReady() { if phase == .recognizing { phase = .ready } }
    public mutating func cancel() { phase = .cancelled; targetPID = nil }
    public mutating func canConfirm(pid: Int32) -> Bool {
        if phase == .idle { return true }
        guard phase == .ready, targetPID == pid else { return false }
        phase = .idle; targetPID = nil
        return true
    }
    public mutating func clear() { phase = .idle; targetPID = nil }
}
