import Foundation
import MiVoiceCore

final class VoicePipeline {
    private let queue = DispatchQueue(label: "local.mivoice.protocol")
    private var parser = PacketLoggerATTStreamParser()
    private var gate = XiaomiAudioGate()
    private var decoder = MSBCDecoder()
    private var active = false
    private var previousH2: UInt8?
    private var frames = 0, errors = 0, gaps = 0
    private var epoch = 0
    var onSamples: (([Int16], Int) -> Void)?
    var onCounters: ((Int, Int, Int, Int) -> Void)?
    func packet(_ bytes: Data) {
        let received = ProcessInfo.processInfo.systemUptime
        queue.async {
            for item in self.parser.appendXPCPacket(bytes) {
                guard let frame = self.gate.accept(item, now: received), self.active else { continue }
                do {
                    let sequence: [UInt8] = [8, 0x38, 0xc8, 0xf8]
                    let h2 = item.value[1]
                    if let previous = self.previousH2, let index = sequence.firstIndex(of: previous), h2 != sequence[(index + 1) % 4] {
                        self.gaps += 1; self.decoder.reset()
                    }
                    self.previousH2 = h2
                    let pcm = try self.decoder.decode(frame)
                    self.frames += 1
                    let epoch = self.epoch
                    DispatchQueue.main.async { self.onSamples?(pcm, epoch) }
                } catch { self.errors += 1; self.decoder.reset() }
                if self.frames % 40 == 0 {
                    let counts = (self.frames, self.errors, self.gaps, self.epoch)
                    DispatchQueue.main.async { self.onCounters?(counts.0, counts.1, counts.2, counts.3) }
                }
            }
        }
    }
    func arm(epoch: Int) {
        let now = ProcessInfo.processInfo.systemUptime
        queue.async {
            self.gate.arm(now: now); self.decoder.reset(); self.active = true; self.epoch = epoch
            self.previousH2 = nil; self.frames = 0; self.errors = 0; self.gaps = 0
        }
    }
    func finish(_ completion: @escaping (Int, Int, Int) -> Void) {
        queue.async {
            self.active = false
            let counts = (self.frames, self.errors, self.gaps)
            DispatchQueue.main.async { completion(counts.0, counts.1, counts.2) }
        }
    }
    func reset() { queue.async { self.active = false; self.parser.reset(); self.gate.reset(); self.decoder.reset() } }
}
