import Foundation
import IOKit.hid
import IOKit.hidsystem
import MiVoiceCore

/// Per-device mappings leave every other keyboard's F5 and Return untouched.
/// Raw IOHID reports remain the source of target-remote button edges.
final class RemoteHID {
    private var manager: IOHIDManager?
    private var devices: [(IOHIDDevice, UnsafeMutablePointer<UInt8>)] = []
    private var held = Set<UInt8>()
    private var originals: [String: [[String: NSNumber]]] = [:]
    private let source = "HIDKeyboardModifierMappingSrc"
    private let destination = "HIDKeyboardModifierMappingDst"
    private let property = "UserKeyMapping" as CFString
    private let eventClient = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
    private let usages: Set<UInt64> = [0x3e, 0x28, 0xf1, 0x29, 0x2a, 0x52, 0x51, 0x50, 0x4f, 0x65, 0x4a, 0x66]
    private var timer: Timer?
    var onButton: ((RemoteButton, Bool) -> Void)?
    var onStatus: ((String) -> Void)?
    private(set) var mappingCount = 0
    static var permission: Bool { IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted }
    static func requestPermission() { _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) }

    init() {
        if let data = UserDefaults.standard.data(forKey: "mappingJournal"),
           let saved = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: [[String: NSNumber]]] { originals = saved }
    }
    private func services() -> [IOHIDServiceClient] {
        return (IOHIDEventSystemClientCopyServices(eventClient) as? [IOHIDServiceClient] ?? []).filter {
            (IOHIDServiceClientCopyProperty($0, kIOHIDVendorIDKey as CFString) as? NSNumber)?.intValue == 0x2717 &&
            (IOHIDServiceClientCopyProperty($0, kIOHIDProductIDKey as CFString) as? NSNumber)?.intValue == 0x32b8
        }
    }
    private func identity(_ service: IOHIDServiceClient) -> String {
        String((IOHIDServiceClientGetRegistryID(service) as? NSNumber)?.uint64Value ?? 0)
    }
    private func mappings(_ service: IOHIDServiceClient) -> [[String: NSNumber]] {
        IOHIDServiceClientCopyProperty(service, property) as? [[String: NSNumber]] ?? []
    }
    private func ownedSource(_ value: UInt64) -> Bool { value >> 32 == 7 && usages.contains(value & 0xffffffff) }
    private func saveJournal() {
        if originals.isEmpty { UserDefaults.standard.removeObject(forKey: "mappingJournal") }
        else if let data = try? PropertyListSerialization.data(fromPropertyList: originals, format: .binary, options: 0) { UserDefaults.standard.set(data, forKey: "mappingJournal") }
    }
    @discardableResult func applyMappings() -> Bool {
        let currentServices = services(); mappingCount = 0
        for service in currentServices {
            let id = identity(service)
            guard id != "0" else { continue }
            let current = mappings(service)
            if originals[id] == nil { originals[id] = current; saveJournal() }
            var updated = current.filter { !ownedSource($0[source]?.uint64Value ?? 0) }
            updated += usages.sorted().map { [source: NSNumber(value: (UInt64(7) << 32) | $0), destination: NSNumber(value: 0)] }
            let allPresent = usages.allSatisfy { usage in current.contains { $0[source]?.uint64Value == ((UInt64(7) << 32) | usage) && $0[destination]?.uint64Value == 0 } }
            if !allPresent { _ = IOHIDServiceClientSetProperty(service, property, updated as CFArray) }
            let readback = mappings(service)
            guard usages.allSatisfy({ usage in readback.contains { $0[source]?.uint64Value == ((UInt64(7) << 32) | usage) && $0[destination]?.uint64Value == 0 } }) else {
                onStatus?("遥控器按键接管未通过回读验证，已恢复原映射")
                restoreMappings(); return false
            }
            mappingCount += 1
        }
        return mappingCount > 0
    }
    func restoreMappings() {
        for service in services() {
            let id = identity(service)
            guard let original = originals[id] else { continue }
            let current = mappings(service)
            let owned = current.filter { ownedSource($0[source]?.uint64Value ?? 0) && $0[destination]?.uint64Value == 0 }
            let sources = Set(owned.compactMap { $0[source]?.uint64Value })
            let restored = current.filter { !sources.contains($0[source]?.uint64Value ?? 0) } + original.filter { sources.contains($0[source]?.uint64Value ?? 0) }
            if IOHIDServiceClientSetProperty(service, property, restored as CFArray) { originals.removeValue(forKey: id) }
        }
        saveJournal(); mappingCount = 0
    }
    func start() -> Bool {
        guard Self.permission else { onStatus?("请授权输入监控后重新启动控制"); return false }
        stop()
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = manager
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: 0x2717, kIOHIDProductIDKey: 0x32b8] as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { ctx, _, _, device in
            guard let ctx else { return }
            Unmanaged<RemoteHID>.fromOpaque(ctx).takeUnretainedValue().matched(device)
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { ctx, _, _, _ in
            guard let ctx else { return }
            let owner = Unmanaged<RemoteHID>.fromOpaque(ctx).takeUnretainedValue()
            owner.releaseHeld(); owner.onStatus?("遥控器连接有变化，等待重连")
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else { onStatus?("HID 监听失败：\(result)"); stop(); return false }
        guard applyMappings() else { onStatus?("未找到遥控器，或按键接管失败"); stop(); return false }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            if !self.applyMappings() { self.releaseHeld(); self.onStatus?("等待遥控器连接；已连接时会自动恢复") }
        }
        return true
    }
    private func matched(_ device: IOHIDDevice) {
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 256)
        devices.append((device, buffer))
        IOHIDDeviceRegisterInputReportCallback(device, buffer, 256, { ctx, result, _, _, reportID, bytes, length in
            guard let ctx, result == kIOReturnSuccess, reportID == 1, length == 8 || length == 9 else { return }
            let owner = Unmanaged<RemoteHID>.fromOpaque(ctx).takeUnretainedValue()
            owner.keyboard(Data(bytes: bytes, count: length))
        }, Unmanaged.passUnretained(self).toOpaque())
        _ = applyMappings()
        onStatus?("已连接小米遥控器，F5 已接管")
    }
    private func keyboard(_ report: Data) {
        let bytes = [UInt8](report)
        let keys = Set(bytes.dropFirst(bytes.count == 9 ? 3 : 2).filter { $0 > 3 })
        for key in held.subtracting(keys) { if let button = RemoteButton.keyboard(key) { onButton?(button, false) } }
        for key in keys.subtracting(held) { if let button = RemoteButton.keyboard(key) { onButton?(button, true) } }
        held = keys
    }
    private func releaseHeld() {
        for key in held { if let button = RemoteButton.keyboard(key) { onButton?(button, false) } }
        held.removeAll()
    }
    func stop() {
        timer?.invalidate(); timer = nil
        releaseHeld()
        for (device, buffer) in devices { IOHIDDeviceRegisterInputReportCallback(device, buffer, 256, nil, nil) }
        if let manager {
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        self.manager = nil
        for (_, buffer) in devices { buffer.deallocate() }
        devices.removeAll(); restoreMappings()
    }
}
