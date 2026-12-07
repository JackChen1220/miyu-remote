import AppKit
import ApplicationServices
import MiVoiceCore

final class Controller {
    let capture = PacketCapture(), hid = RemoteHID(), audio = AudioBridge(), pipeline = VoicePipeline()
    var gate = ConfirmGate()
    var onUpdate: (() -> Void)?
    var status = "准备完成权限与输入法设置"
    var running = false, captureReady = false
    var frames = 0, crcErrors = 0, sequenceGaps = 0
    var lastButton = "无", buttonEdges = 0, sends = 0
    var manageInput = UserDefaults.standard.object(forKey: "manageInput") as? Bool ?? true
    var rightCommand = UserDefaults.standard.bool(forKey: "rightCommand")
    var mappings: [String: String] = ["confirm":"return", "back":"delete", "up":"up", "down":"down", "left":"left", "right":"right", "menu":"cmd+shift+p", "home":"none", "power":"none"]
    private var target: FocusTarget?
    private var voiceKeyHeld = false, heldRightCommand = false, prepared = false
    private var captureFinished = false, finishRequested = false, recognitionTimedOut = false
    private var pendingSamples: [[Int16]] = []
    private var generation = 0
    private var recognitionStarted: TimeInterval = 0
    private var lastText: String?, stableSince = ProcessInfo.processInfo.systemUptime
    private var poll: Timer?, repeatTimer: Timer?, watchdog: DispatchWorkItem?
    private var statusFile: URL
    private var focusReason = ""
    private var steps: [String] = []
    private var backGesture = BackPressGesture()
    private var backWork: DispatchWorkItem?
    private var backTarget: FocusTarget?
    private var backCancelledVoice = false
    private var confirmDoublePress = ConfirmDoublePress()
    private let codexQueueAction = CodexQueueAction()
    private var lastConfirmWindow: AXUIElement?
    private var steers = 0

    init() {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MiVoice", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        statusFile = directory.appendingPathComponent("diagnostics.json")
        if let saved = UserDefaults.standard.dictionary(forKey: "shortcuts") as? [String: String] { mappings.merge(saved) { _, new in new } }
        if !UserDefaults.standard.bool(forKey: "backDeleteGestureV1") {
            mappings["back"] = "delete"
            UserDefaults.standard.set(mappings, forKey: "shortcuts")
            UserDefaults.standard.set(true, forKey: "backDeleteGestureV1")
        }
        audio.recoverInterruptedRoute()
        capture.onPacket = { [weak self] in self?.pipeline.packet($0) }
        capture.onStatus = { [weak self] text, ready in
            guard let self else { return }
            self.captureReady = ready
            if ready, self.running {
                if self.hid.start() { self.update("已就绪：点击输入框，按住麦克风键说话") }
                else { self.running = false; self.capture.stop(); self.update(self.status) }
            } else { if !ready, self.voiceKeyHeld { self.cancel(sendEscape: false) }; self.update(text) }
        }
        hid.onStatus = { [weak self] in self?.update($0) }
        hid.onButton = { [weak self] in self?.button($0, down: $1) }
        pipeline.onSamples = { [weak self] pcm, epoch in
            guard let self, self.generation == epoch, self.gate.phase == .recording || self.gate.phase == .draining else { return }
            if self.prepared { self.audio.enqueue(pcm) }
            else if self.pendingSamples.count < 400 { self.pendingSamples.append(pcm) }
            else { self.cancel(sendEscape: false); self.update("音频通道启动过慢，已取消本段") }
        }
        pipeline.onCounters = { [weak self] f, e, g, epoch in
            guard let self, self.generation == epoch else { return }
            self.frames = f; self.crcErrors = e; self.sequenceGaps = g; self.refresh()
        }
        audio.onFailure = { [weak self] in self?.cancel(sendEscape: false); self?.update($0) }
        poll = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.tick() }
    }
    func update(_ text: String) { status = text; refresh() }
    func refresh() {
        onUpdate?()
        let state: [String: Any] = ["running":running, "capture_ready":captureReady, "capture_backend":capture.backend,
            "input_monitoring":RemoteHID.permission, "accessibility":AXIsProcessTrusted(),
            "mapped_services":hid.mappingCount, "phase":String(describing: gate.phase),
            "frames":frames, "crc_errors":crcErrors, "sequence_gaps":sequenceGaps,
            "last_button":lastButton, "button_edges":buttonEdges, "confirm_injections":sends, "codex_steers":steers,
            "status":status, "focus_reason":focusReason, "voice_key_held":voiceKeyHeld,
            "recent_steps":steps, "timestamp":Date().timeIntervalSince1970]
        if let data = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: statusFile, options: .atomic) }
    }
    func saveSettings() {
        UserDefaults.standard.set(mappings, forKey: "shortcuts")
        UserDefaults.standard.set(manageInput, forKey: "manageInput")
        UserDefaults.standard.set(rightCommand, forKey: "rightCommand")
    }
    func start() {
        guard RemoteHID.permission, AXIsProcessTrusted() else { update("请先授予输入监控和辅助功能，再点击启动"); return }
        guard AudioDevices.blackHole != nil else { update("未找到 BlackHole 2ch"); return }
        stop(); running = true; capture.start(); refresh()
    }
    func stop() {
        running = false; captureReady = false
        cancel(sendEscape: false); hid.stop(); capture.stop(); pipeline.reset(); audio.stop()
        update("控制已停止，遥控器原按键映射已恢复")
    }
    func button(_ button: RemoteButton, down: Bool) {
        guard running, captureReady else { return }
        lastButton = button.label + (down ? " 按下" : " 松开"); buttonEdges += 1
        trace("\(button.rawValue):\(down ? "down" : "up")")
        if down && button != .confirm { confirmDoublePress.reset(); codexQueueAction.cancel(); lastConfirmWindow = nil }
        if button == .microphone { if down { begin() } else { release() }; refresh(); return }
        if button == .back { handleBack(down: down); refresh(); return }
        if !down { repeatTimer?.invalidate(); repeatTimer = nil; refresh(); return }
        if button == .confirm {
            let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
            let isCodex = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == CodexQueueAction.bundleID
            let now = ProcessInfo.processInfo.systemUptime
            switch confirmDoublePress.press(now: now, pid: pid, isCodex: isCodex) {
            case .ignore: return
            case .steer:
                codexQueueAction.perform(pid: pid, window: lastConfirmWindow) { [weak self] success in
                    guard let self else { return }
                    if success { self.steers += 1; self.trace("confirm:codex_steer"); self.update("已引导最新排队消息") }
                    else { self.update("没有可引导的队列消息，或当前按钮不可用") }
                }
                return
            case .send: break
            }
            if gate.phase == .ready, target?.stillFocused() != true { cancel(sendEscape: false); update("焦点已变化，本次确认未发送"); return }
            guard gate.canConfirm(pid: pid) else { update("请等文字出现在输入框，再按确认发送"); return }
            lastConfirmWindow = isCodex ? CodexQueueAction.focusedWindow(pid: pid) : nil
            let shortcut = mappings[button.rawValue] ?? "return"
            if InputControl.tap(shortcut) {
                confirmDoublePress.didSend(now: ProcessInfo.processInfo.systemUptime, pid: pid, isCodex: isCodex && InputControl.parse(shortcut)?.0 == 36)
                sends += 1; target = nil; update("已执行确认快捷键")
            }
            return
        }
        guard gate.phase != .recording && gate.phase != .draining && gate.phase != .recognizing else { return }
        execute(button)
        if [.up, .down, .left, .right].contains(button) {
            repeatTimer?.invalidate()
            let timer = Timer(timeInterval: 0.09, repeats: true) { [weak self] _ in self?.execute(button) }
            timer.fireDate = Date().addingTimeInterval(0.45); RunLoop.main.add(timer, forMode: .common); repeatTimer = timer
        }
        refresh()
    }
    private func execute(_ button: RemoteButton) {
        let action = mappings[button.rawValue] ?? "none"
        if action != "none" { _ = InputControl.tap(action) }
    }
    private func handleBack(down: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        if down {
            if [.recording, .draining, .recognizing].contains(gate.phase) {
                cancel(sendEscape: true); backCancelledVoice = true; return
            }
            backCancelledVoice = false
            backTarget = FocusTarget.capture()
            backGesture.press(now: now); backWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.performBack(self.backGesture.thresholdReached(now: ProcessInfo.processInfo.systemUptime))
            }
            backWork = work; DispatchQueue.main.asyncAfter(deadline: .now() + 0.81, execute: work)
        } else {
            backWork?.cancel(); backWork = nil
            if backCancelledVoice { backCancelledVoice = false; return }
            performBack(backGesture.release(now: now)); backTarget = nil
        }
    }
    private func performBack(_ action: BackPressAction) {
        guard let destination = backTarget, destination.stillFocused() else {
            if action != .none { update("焦点已变化，未执行删除") }; return
        }
        switch action {
        case .none: break
        case .shortPress: execute(.back); update("已执行返回键：\(mappings["back"] ?? "delete")")
        case .clearAll:
            if InputControl.clearField(destination) {
                gate.clear(); target = nil; trace("back:clear_field"); update("已清空当前文字输入框")
            } else { update("当前焦点不是可确认的文字输入框，未执行清空") }
        }
    }
    private func cancelBack() {
        backWork?.cancel(); backWork = nil; backGesture.cancel(); backTarget = nil; backCancelledVoice = false
    }
    private func begin() {
        guard gate.phase != .recording && gate.phase != .draining && gate.phase != .recognizing else { return }
        guard let focused = FocusTarget.capture() else { update("请先点击可输入文字的位置，再按麦克风键"); return }
        guard InputControl.selectWeType() else { update("请启用微信输入法的拼音输入源"); return }
        cancelBack()
        target = focused; gate.start(pid: focused.pid); generation += 1
        focusReason = ""; trace("target:\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "unknown")")
        let epoch = generation
        prepared = false; pendingSamples.removeAll(); frames = 0; crcErrors = 0; sequenceGaps = 0
        captureFinished = false; finishRequested = false; recognitionTimedOut = false
        pipeline.arm(epoch: epoch); heldRightCommand = rightCommand
        audio.prepare(manageInput: manageInput) { [weak self] success in
            guard let self, self.generation == epoch else { return }
            guard success, self.target?.stillFocused() == true else { self.cancel(sendEscape: false); return }
            self.prepared = true
            InputControl.voiceKey(down: true, rightCommand: self.heldRightCommand); self.voiceKeyHeld = true
            self.trace("voice_shortcut:down")
            self.pendingSamples.forEach { self.audio.enqueue($0) }; self.pendingSamples.removeAll()
            self.update("正在说话 · 松开麦克风键后结束 · 返回可取消")
            if self.gate.phase == .draining && self.captureFinished { self.finishAudio(epoch: epoch) }
        }
        watchdog?.cancel()
        let watchdog = DispatchWorkItem { [weak self] in
            guard let self, self.generation == epoch, self.gate.phase == .recording else { return }
            self.release(); self.update("本段已达 120 秒，自动结束")
        }
        self.watchdog = watchdog; DispatchQueue.main.asyncAfter(deadline: .now() + 120, execute: watchdog)
        update("正在准备微信语音输入…")
    }
    private func release() {
        guard gate.phase == .recording else { return }
        gate.release(); watchdog?.cancel(); update("正在送完最后一段声音…")
        let epoch = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) { [weak self] in
            guard let self, self.generation == epoch else { return }
            self.pipeline.finish { f, e, g in
                guard self.generation == epoch else { return }
                self.frames = f; self.crcErrors = e; self.sequenceGaps = g
                self.captureFinished = true
                if f == 0 { self.cancel(sendEscape: false); self.update("本次未收到遥控器音频，请保持连接后重试"); return }
                if self.prepared { self.finishAudio(epoch: epoch) }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self, self.generation == epoch, self.gate.phase == .draining else { return }
            self.cancel(sendEscape: true); self.update("音频通道未能及时结束，本段已取消")
        }
    }
    private func finishAudio(epoch: Int) {
        guard !finishRequested else { return }
        finishRequested = true
        audio.finish { [weak self] in
            guard let self, self.generation == epoch, self.gate.phase == .draining else { return }
            if self.voiceKeyHeld { InputControl.voiceKey(down: false, rightCommand: self.heldRightCommand); self.voiceKeyHeld = false }
            self.gate.drained(); self.recognitionStarted = ProcessInfo.processInfo.systemUptime
            self.trace("voice_shortcut:up;audio_frames:\(self.frames)")
            self.lastText = nil; self.stableSince = self.recognitionStarted
            self.update("微信正在识别；文字出现并稳定后，按确认发送")
        }
    }
    private func tick() {
        guard running else { return }
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let ownPanel = frontPID == ProcessInfo.processInfo.processIdentifier && target?.pid != frontPID && gate.phase == .recognizing
        if [.recording, .draining, .recognizing, .ready].contains(gate.phase), !ownPanel, target?.voiceContext() != true {
            focusReason = "foreground_changed_to:\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "unknown")"
            trace(focusReason)
            cancel(sendEscape: false); update("输入焦点已变化，本段已停止；请在目标输入框重试"); return
        }
        if ownPanel { return }
        guard gate.phase == .recognizing, let target else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let current = FocusTarget.text(target.element), current != target.initial {
            if current != lastText { lastText = current; stableSince = now }
            if now - stableSince >= 0.6 && now - recognitionStarted >= 0.8 {
                gate.textReady(); audio.restoreAfterRecognition(); trace("text_stable")
                update("文字已输入 · 按遥控器中间的确认键发送，或继续说话追加")
            }
        }
        if now - recognitionStarted > 18 && !recognitionTimedOut {
            recognitionTimedOut = true
            audio.restoreAfterRecognition()
            update("无法确认输入法是否完成；文字已出现时，可点“文字已出现”后按确认")
        }
    }
    func markTextReady() {
        guard gate.phase == .recognizing, let target else { update("当前没有等待完成的语音"); return }
        NSRunningApplication(processIdentifier: target.pid)?.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            guard self.gate.phase == .recognizing, target.stillFocused() else { self.update("请先回到原输入框"); return }
            self.gate.textReady(); self.audio.restoreAfterRecognition(); self.update("已确认文字出现，可按遥控器确认发送")
        }
    }
    func cancel(sendEscape: Bool) {
        cancelBack()
        confirmDoublePress.reset(); codexQueueAction.cancel(); lastConfirmWindow = nil
        generation += 1; watchdog?.cancel(); repeatTimer?.invalidate(); repeatTimer = nil
        pipeline.reset(); audio.cancel(); pendingSamples.removeAll(); prepared = false
        if sendEscape && target?.stillFocused() == true { _ = InputControl.tap("escape") }
        if voiceKeyHeld { InputControl.voiceKey(down: false, rightCommand: heldRightCommand); voiceKeyHeld = false }
        gate.clear(); target = nil; update("本段已取消")
    }
    func shutdown() { stop(); poll?.invalidate() }
    private func trace(_ event: String) {
        steps.append("\(Int(Date().timeIntervalSince1970)) \(event)")
        if steps.count > 24 { steps.removeFirst(steps.count - 24) }
    }
}
