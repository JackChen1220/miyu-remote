// Swift adaptation of mac20777/vibecoding-voice msbc-decoder.mjs.
// Copyright (c) 2026 macheng2017. MIT; see MSBC-LICENSE.txt.
import Foundation

public enum MSBCError: Error { case header, crc }
public final class MSBCDecoder {
    private var history = [Double](repeating: 0, count: 160)
    private let matrix: [[Double]] = (0..<16).map { k in
        (0..<8).map { i in cos((Double(i) + 0.5) * Double(k + 4) * .pi / 8) }
    }
    private static let prototype: [Double] = [
  0.00000000e0, 1.56575398e-4, 3.43256425e-4, 5.54620202e-4,
  8.23919506e-4, 1.13992507e-3, 1.47640169e-3, 1.78371725e-3,
  2.01182542e-3, 2.10371989e-3, 1.99454554e-3, 1.61656283e-3,
  9.02154502e-4, -1.78805361e-4, -1.64973098e-3, -3.49717454e-3,
  5.65949473e-3, 8.02941163e-3, 1.04584443e-2, 1.27472335e-2,
  1.46525263e-2, 1.59045603e-2, 1.62208471e-2, 1.53184106e-2,
  1.29371806e-2, 8.85757540e-3, 2.92408442e-3, -4.91578024e-3,
  -1.46404076e-2, -2.61098752e-2, -3.90751381e-2, -5.31873032e-2,
  6.79989431e-2, 8.29847578e-2, 9.75753918e-2, 1.11196689e-1,
  1.23264548e-1, 1.33264415e-1, 1.40753505e-1, 1.45389847e-1,
  1.46955068e-1, 1.45389847e-1, 1.40753505e-1, 1.33264415e-1,
  1.23264548e-1, 1.11196689e-1, 9.75753918e-2, 8.29847578e-2,
  -6.79989431e-2, -5.31873032e-2, -3.90751381e-2, -2.61098752e-2,
  -1.46404076e-2, -4.91578024e-3, 2.92408442e-3, 8.85757540e-3,
  1.29371806e-2, 1.53184106e-2, 1.62208471e-2, 1.59045603e-2,
  1.46525263e-2, 1.27472335e-2, 1.04584443e-2, 8.02941163e-3,
  -5.65949473e-3, -3.49717454e-3, -1.64973098e-3, -1.78805361e-4,
  9.02154502e-4, 1.61656283e-3, 1.99454554e-3, 2.10371989e-3,
  2.01182542e-3, 1.78371725e-3, 1.47640169e-3, 1.13992507e-3,
  8.23919506e-4, 5.54620202e-4, 3.43256425e-4, 1.56575398e-4
]
    public init() {}
    public func reset() { history = [Double](repeating: 0, count: 160) }
    public func decode(_ data: Data) throws -> [Int16] {
        let f = [UInt8](data)
        guard f.count == 57, f[0] == 0xad, f[1] == 0, f[2] == 0 else { throw MSBCError.header }
        var crc: UInt8 = 0x0f
        for byte in [f[1], f[2]] + Array(f[4..<8]) {
            crc ^= byte
            for _ in 0..<8 { crc = (crc & 0x80) != 0 ? (crc &<< 1) ^ 0x1d : crc &<< 1 }
        }
        guard crc == f[3] else { throw MSBCError.crc }
        let sf: [Int] = (0..<8).map { Int((f[4 + ($0 >> 1)] >> ((1 - ($0 & 1)) * 4)) & 0xf) }
        let bits = allocation(sf)
        let levels = bits.map { (1 << $0) - 1 }
        var position = 64
        var pcm = [Int16](); pcm.reserveCapacity(120)
        for _ in 0..<15 {
            var sub = [Double](repeating: 0, count: 8)
            for sb in 0..<8 where levels[sb] != 0 {
                var sample = 0
                for _ in 0..<bits[sb] {
                    sample = (sample << 1) | Int((f[position >> 3] >> (7 - (position & 7))) & 1)
                    position += 1
                }
                sub[sb] = pow(2, Double(sf[sb] + 1)) * (Double(2 * sample + 1) / Double(levels[sb]) - 1)
            }
            for i in stride(from: 159, through: 16, by: -1) { history[i] = history[i - 16] }
            for k in 0..<16 { history[k] = zip(matrix[k], sub).reduce(0) { $0 + $1.0 * $1.1 } }
            var u = [Double](repeating: 0, count: 80)
            for i in 0..<5 { for j in 0..<8 {
                u[i * 16 + j] = history[i * 32 + j]
                u[i * 16 + 8 + j] = history[i * 32 + 24 + j]
            }}
            for j in 0..<8 {
                var sum = 0.0
                for tap in 0..<10 { let n = j + 8 * tap; sum += u[n] * Self.prototype[n] * -8 }
                pcm.append(Int16(max(-32768, min(32767, floor(sum + 0.5)))))
            }
        }
        return pcm
    }
    private func allocation(_ sf: [Int]) -> [Int] {
        let offsets = [-2, 0, 0, 0, 0, 0, 0, 1]
        let need = (0..<8).map { i -> Int in
            if sf[i] == 0 { return -5 }
            let value = sf[i] - offsets[i]
            return value > 0 ? value / 2 : value
        }
        var bitcount = 0, slicecount = 0, bitslice = max(0, need.max()!) + 1
        repeat {
            bitslice -= 1; bitcount += slicecount; slicecount = 0
            for n in need {
                if n > bitslice + 1 && n < bitslice + 16 { slicecount += 1 }
                else if n == bitslice + 1 { slicecount += 2 }
            }
        } while bitcount + slicecount < 26
        if bitcount + slicecount == 26 { bitcount += slicecount; bitslice -= 1 }
        var bits = need.map { $0 < bitslice + 2 ? 0 : min($0 - bitslice, 16) }
        for sb in 0..<8 where bitcount < 26 {
            if bits[sb] >= 2 && bits[sb] < 16 { bits[sb] += 1; bitcount += 1 }
            else if need[sb] == bitslice + 1 && 26 > bitcount + 1 { bits[sb] = 2; bitcount += 2 }
        }
        for sb in 0..<8 where bitcount < 26 {
            if bits[sb] < 16 { bits[sb] += 1; bitcount += 1 }
        }
        return bits
    }
}
