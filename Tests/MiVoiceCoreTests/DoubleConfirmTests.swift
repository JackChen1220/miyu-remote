import XCTest
@testable import MiVoiceCore

final class DoubleConfirmTests: XCTestCase {
    func testCodexSecondPressSteersWithoutAnotherSendAndTripleIsIgnored() {
        var g = ConfirmDoublePress()
        XCTAssertEqual(g.press(now: 1, pid: 42, isCodex: true), .send)
        g.didSend(now: 1, pid: 42, isCodex: true)
        XCTAssertEqual(g.press(now: 1.3, pid: 42, isCodex: true), .steer)
        XCTAssertEqual(g.press(now: 1.4, pid: 42, isCodex: true), .ignore)
        XCTAssertEqual(g.press(now: 2, pid: 42, isCodex: true), .send)
    }
    func testBlockedPressCannotArmDoubleAndApplicationChangeInvalidatesIt() {
        var g = ConfirmDoublePress()
        XCTAssertEqual(g.press(now: 1, pid: 42, isCodex: true), .send)
        // No didSend call: ConfirmGate rejected the early press.
        XCTAssertEqual(g.press(now: 1.2, pid: 42, isCodex: true), .send)
        g.didSend(now: 2, pid: 42, isCodex: true)
        XCTAssertEqual(g.press(now: 2.1, pid: 99, isCodex: true), .send)
        g.didSend(now: 3, pid: 42, isCodex: true)
        XCTAssertEqual(g.press(now: 3.1, pid: 42, isCodex: false), .send)
    }
    func testResetAndSlowSecondPressKeepSinglePressBehavior() {
        var g = ConfirmDoublePress()
        g.didSend(now: 1, pid: 42, isCodex: true); g.reset()
        XCTAssertEqual(g.press(now: 1.1, pid: 42, isCodex: true), .send)
        g.didSend(now: 2, pid: 42, isCodex: true)
        XCTAssertEqual(g.press(now: 2.7, pid: 42, isCodex: true), .send)
    }
    func testNewestQueueMessageMustBeUniqueAndEnabled() {
        XCTAssertEqual(CodexQueueSelection.newest([.init(position: 1, enabled: true), .init(position: 3, enabled: true), .init(position: 2, enabled: true)]), 1)
        XCTAssertNil(CodexQueueSelection.newest([.init(position: 1, enabled: true), .init(position: 2, enabled: false)]))
        XCTAssertNil(CodexQueueSelection.newest([.init(position: 2, enabled: true), .init(position: 2, enabled: true)]))
        XCTAssertNil(CodexQueueSelection.newest([]))
    }
}
