import AppKit
import ServiceManagement

if let operation = CommandLine.arguments.first(where: { ["--service-status", "--service-register", "--service-unregister"].contains($0) }) {
    var error: NSError?
    do {
        if operation == "--service-register" { try ServiceRegistration.register() }
        if operation == "--service-unregister" { try ServiceRegistration.unregister() }
    } catch let failure as NSError { error = failure }
    let result: [String: Any] = ["status":ServiceRegistration.service.status.rawValue, "description":ServiceRegistration.statusText,
        "error_domain":error?.domain ?? "", "error_code":error?.code ?? 0, "error":error?.localizedDescription ?? ""]
    print(String(data: try! JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), encoding: .utf8)!)
    exit(error == nil || ServiceRegistration.service.status == .requiresApproval ? 0 : 1)
}

if CommandLine.arguments.contains("--verify-transport") {
    let capture = PacketCapture(interactiveAuthorization: false)
    var finished = false, ready = false, lastStatus = ""
    capture.onStatus = { text, success in
        lastStatus = text; ready = success
        if success || text.contains("失败") || text.contains("未生效") || text.contains("无响应") { finished = true }
    }
    capture.start()
    let deadline = Date().addingTimeInterval(9)
    while !finished && Date() < deadline { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.1)) }
    let backend = capture.backend
    capture.stop()
    _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.1))
    let result: [String: Any] = ["backend":backend, "capture_ready":ready, "interaction_allowed":false, "status":lastStatus]
    print(String(data: try! JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), encoding: .utf8)!)
    exit(finished ? 0 : 1)
}

if CommandLine.arguments.contains("--verify-audio") {
    let bridge = AudioBridge()
    let original = AudioDevices.defaultInput()
    var finished = false, passed = false, failure = ""
    bridge.onFailure = { failure = $0; finished = true }
    bridge.prepare(manageInput: false) { success in
        guard success else { finished = true; return }
        let samples = (0..<16000).map { Int16(sin(Double($0) * 2 * .pi * 440 / 16000) * 500) }
        bridge.enqueue(samples, gain: 1)
        bridge.finish { passed = true; finished = true }
    }
    let deadline = Date().addingTimeInterval(12)
    while !finished && Date() < deadline { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.1)) }
    bridge.stop()
    let result: [String: Any] = ["blackhole_present":AudioDevices.blackHole != nil, "playback_completed":passed, "default_input_unchanged":AudioDevices.defaultInput() == original, "error":failure]
    print(String(data: try! JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), encoding: .utf8)!)
    exit(passed && AudioDevices.defaultInput() == original ? 0 : 1)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
signal(SIGTERM, SIG_IGN)
let terminationSignal = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
terminationSignal.setEventHandler { NSApp.terminate(nil) }
terminationSignal.resume()
app.run()
