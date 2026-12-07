import AVFoundation
import CoreAudio
import AudioToolbox

struct AudioDevice {
    let id: AudioDeviceID
    let name: String
    let uid: String
}

enum AudioDevices {
    static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr, let value else { return "" }
        return value.takeRetainedValue() as String
    }
    static func list() -> [AudioDevice] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.map { AudioDevice(id: $0, name: string($0, kAudioObjectPropertyName), uid: string($0, kAudioDevicePropertyDeviceUID)) }
    }
    static var blackHole: AudioDevice? { list().first { $0.uid == "BlackHole2ch_UID" || $0.name == "BlackHole 2ch" } }
    static func defaultInput() -> AudioDeviceID {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var device: AudioDeviceID = 0; var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        _ = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return device
    }
    @discardableResult static func setDefaultInput(_ device: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var id = device
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &id) == noErr
    }
}

/// Output-only: publishes only decoded remote samples to the existing BlackHole.
/// No Mac microphone recording and no default/system output-device changes.
final class AudioBridge {
    private let queue = DispatchQueue(label: "local.mivoice.audio")
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var pending = 0
    private var epoch = 0
    private var playing = false
    private var drain: (() -> Void)?
    private var format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
    private var originalInput: AudioDeviceID?
    private var routedDevice: AudioDeviceID?
    var onFailure: ((String) -> Void)?

    func prepare(manageInput: Bool, completion: @escaping (Bool) -> Void) {
        queue.async {
            do {
                guard let device = AudioDevices.blackHole else { throw NSError(domain: "BlackHole 2ch 未找到", code: 1) }
                if self.engine == nil {
                    let engine = AVAudioEngine(), player = AVAudioPlayerNode()
                    guard let unit = engine.outputNode.audioUnit else { throw NSError(domain: "音频输出不可用", code: 2) }
                    var id = device.id
                    let result = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout<AudioDeviceID>.size))
                    guard result == noErr else { throw NSError(domain: "无法选择 BlackHole 输出", code: Int(result)) }
                    engine.attach(player); engine.connect(player, to: engine.mainMixerNode, format: self.format)
                    engine.prepare(); try engine.start()
                    self.engine = engine; self.player = player
                }
                self.epoch += 1; let epoch = self.epoch
                self.player?.stop(); self.pending = 0; self.playing = false; self.drain = nil
                if manageInput {
                    let old = AudioDevices.defaultInput()
                    if old != device.id {
                        guard AudioDevices.setDefaultInput(device.id) else { throw NSError(domain: "默认输入设备切换失败", code: 3) }
                        self.originalInput = old; self.routedDevice = device.id
                        UserDefaults.standard.set(AudioDevices.string(old, kAudioDevicePropertyDeviceUID), forKey: "originalInputUID")
                    }
                }
                DispatchQueue.main.async { completion(true) }
                // Fn's hold threshold needs pre-roll. Keep all first samples queued.
                self.queue.asyncAfter(deadline: .now() + 0.75) {
                    guard self.epoch == epoch else { return }
                    self.player?.play(); self.playing = true; self.completeIfDrained()
                }
            } catch {
                self.restoreInput()
                DispatchQueue.main.async { self.onFailure?("\(error.localizedDescription)"); completion(false) }
            }
        }
    }
    func enqueue(_ pcm: [Int16], gain: Float = 2) {
        queue.async {
            guard let player = self.player, let buffer = AVAudioPCMBuffer(pcmFormat: self.format, frameCapacity: AVAudioFrameCount(pcm.count)), let samples = buffer.floatChannelData?[0] else { return }
            buffer.frameLength = AVAudioFrameCount(pcm.count)
            for i in pcm.indices { samples[i] = max(-0.98, min(0.98, Float(pcm[i]) / 32768 * gain)) }
            let epoch = self.epoch; self.pending += 1
            player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in
                self.queue.async {
                    guard self.epoch == epoch else { return }
                    self.pending -= 1; self.completeIfDrained()
                }
            }
        }
    }
    func finish(_ completion: @escaping () -> Void) {
        queue.async { self.drain = completion; self.completeIfDrained() }
    }
    private func completeIfDrained() {
        guard pending == 0, playing, let completion = drain else { return }
        drain = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: completion)
    }
    func restoreAfterRecognition() { queue.async { self.restoreInput() } }
    private func restoreInput() {
        if let originalInput, let routedDevice, AudioDevices.defaultInput() == routedDevice { _ = AudioDevices.setDefaultInput(originalInput) }
        originalInput = nil; routedDevice = nil
        UserDefaults.standard.removeObject(forKey: "originalInputUID")
    }
    func recoverInterruptedRoute() {
        guard let uid = UserDefaults.standard.string(forKey: "originalInputUID") else { return }
        if let current = AudioDevices.blackHole, AudioDevices.defaultInput() == current.id,
           let original = AudioDevices.list().first(where: { $0.uid == uid }) { _ = AudioDevices.setDefaultInput(original.id) }
        UserDefaults.standard.removeObject(forKey: "originalInputUID")
    }
    func cancel() {
        queue.async { self.epoch += 1; self.drain = nil; self.player?.stop(); self.pending = 0; self.playing = false; self.restoreInput() }
    }
    func stop() {
        queue.sync { self.epoch += 1; self.drain = nil; self.player?.stop(); self.engine?.stop(); self.player = nil; self.engine = nil; self.pending = 0; self.restoreInput() }
    }
}
