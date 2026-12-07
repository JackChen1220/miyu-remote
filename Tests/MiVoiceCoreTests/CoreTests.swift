import XCTest
@testable import MiVoiceCore

final class CoreTests: XCTestCase {
    func testXiaomiBackUsageF1AndEscapeCompatibility() {
        XCTAssertEqual(RemoteButton.keyboard(0xf1), .back)
        XCTAssertEqual(RemoteButton.keyboard(0x29), .back)
        XCTAssertEqual(RemoteButton.keyboard(0x3e), .microphone)
    }
    func testShortBackDoesNotFireBeforeRelease() {
        var gesture = BackPressGesture()
        gesture.press(now: 1)
        XCTAssertEqual(gesture.thresholdReached(now: 1.3), .none)
        XCTAssertEqual(gesture.release(now: 1.3), .shortPress)
        XCTAssertEqual(gesture.release(now: 1.4), .none)
    }
    func testLongBackClearsOnlyOnceAndNeverAddsShortDelete() {
        var gesture = BackPressGesture()
        gesture.press(now: 1)
        XCTAssertEqual(gesture.thresholdReached(now: 1.81), .clearAll)
        XCTAssertEqual(gesture.thresholdReached(now: 3), .none)
        XCTAssertEqual(gesture.release(now: 4), .none)
    }
    func testDelayedThresholdAndCancellation() {
        var gesture = BackPressGesture()
        gesture.press(now: 1)
        XCTAssertEqual(gesture.release(now: 2), .clearAll)
        gesture.press(now: 3); gesture.cancel()
        XCTAssertEqual(gesture.thresholdReached(now: 4), .none)
        XCTAssertEqual(gesture.release(now: 5), .none)
    }
    func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures")!)
    }
    func testSwiftDecoderMatchesIndependentReferenceStream() throws {
        let frames = try fixture("reference.msbc"), expected = try fixture("reference.pcm")
        let decoder = MSBCDecoder()
        var pcm = Data()
        for offset in stride(from: 0, to: frames.count, by: 57) {
            for var value in try decoder.decode(frames.subdata(in: offset..<offset + 57)) {
                value = value.littleEndian
                withUnsafeBytes(of: &value) { pcm.append(contentsOf: $0) }
            }
        }
        XCTAssertEqual(pcm, expected)
        XCTAssertEqual(pcm.count, frames.count / 57 * 240)
    }
    func testCorruptFrameRejected() throws {
        var frame = Data(try fixture("reference.msbc").prefix(57))
        frame[4] ^= 1
        XCTAssertThrowsError(try MSBCDecoder().decode(frame))
        frame[0] = 0x9c
        XCTAssertThrowsError(try MSBCDecoder().decode(frame))
    }
    func record(handle: UInt16, attribute: UInt16, value: Data, inbound: Bool = true) -> Data {
        let att = Data([0x1b, UInt8(truncatingIfNeeded: attribute), UInt8(attribute >> 8)]) + value
        let l2 = Data([UInt8(att.count), 0, 4, 0]) + att
        let acl = Data([UInt8(truncatingIfNeeded: handle), UInt8(handle >> 8) | 0x20, UInt8(l2.count), 0]) + l2
        let size = acl.count + 9
        return Data([0,0,0,UInt8(size),0,0,0,0,0,0,0,0,inbound ? 3 : 2]) + acl
    }
    func testArbitraryRecordChunksAndDirectionFiltering() {
        let first = record(handle: 0x402, attribute: 0x2e, value: Data([0,0,0x3e,0,0,0,0,0]))
        let stream = record(handle: 0x401, attribute: 0x17, value: Data([1]), inbound: false) + first
        var parser = PacketLoggerATTStreamParser(), values: [PacketLoggerATTValue] = []
        for offset in stride(from: 0, to: stream.count, by: 7) { values += parser.append(stream.subdata(in: offset..<min(stream.count, offset + 7))) }
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(values.first?.connectionHandle, 0x402)
        XCTAssertEqual(values.first?.attributeHandle, 0x2e)
        XCTAssertEqual(parser.bufferedByteCount, 0)
    }
    func testCaptureBindsOnlyAfterCorrelatedTargetHIDPress() throws {
        var gate = XiaomiAudioGate()
        let frame = Data([1,8]) + Data(try fixture("reference.msbc").prefix(57)) + Data([0])
        let audio = PacketLoggerATTValue(connectionHandle: 0x402, attributeHandle: 0x40, delivery: .notification, value: frame)
        XCTAssertNil(gate.accept(audio, now: 10))
        let f5 = PacketLoggerATTValue(connectionHandle: 0x402, attributeHandle: 0x2e, delivery: .notification, value: Data([0,0,0x3e,0,0,0,0,0]))
        _ = gate.accept(f5, now: 10)
        gate.arm(now: 10.04)
        XCTAssertNotNil(gate.accept(audio, now: 10.2))
        let wrongDevice = PacketLoggerATTValue(connectionHandle: 0x401, attributeHandle: 0x40, delivery: .notification, value: frame)
        XCTAssertNil(gate.accept(wrongDevice, now: 10.2))
        gate.arm(now: 20)
        XCTAssertNil(gate.accept(audio, now: 20.2))
    }
    func testConfirmNeverQueuesAnEarlyPressOrSendsAfterFocusChange() {
        var gate = ConfirmGate()
        gate.start(pid: 42)
        XCTAssertFalse(gate.canConfirm(pid: 42))
        gate.release(); XCTAssertFalse(gate.canConfirm(pid: 42))
        gate.drained(); XCTAssertFalse(gate.canConfirm(pid: 42))
        gate.textReady(); XCTAssertFalse(gate.canConfirm(pid: 99))
        XCTAssertTrue(gate.canConfirm(pid: 42))
        XCTAssertEqual(gate.phase, .idle)
    }
    func testRecordedTargetCaptureDecodesAll1675Frames() throws {
        guard let path = ProcessInfo.processInfo.environment["MIVOICE_TEST_CAPTURE"] else { throw XCTSkip("Optional local hardware capture not configured") }
        var parser = PacketLoggerATTStreamParser()
        let items = parser.append(try Data(contentsOf: URL(fileURLWithPath: path)))
        let decoder = MSBCDecoder()
        var frames = 0
        for item in items {
            if item.attributeHandle == 0x3c && item.value.first == 1 { decoder.reset() }
            if item.value.count == 60 {
                let decoded = try decoder.decode(item.value.subdata(in: 2..<59))
                XCTAssertEqual(decoded.count, 120); frames += 1
            }
        }
        XCTAssertEqual(items.count, 1687)
        XCTAssertEqual(frames, 1675)
    }
}
