import AppKit
import ApplicationServices
import MiVoiceCore

enum PanelPage: Int, CaseIterable {
    case connection, shortcuts, testing, permissions, about
    var title: String { ["连接与语音", "按键控制", "输入测试", "权限与设置", "关于米语"][rawValue] }
    var symbol: String { ["link", "keyboard", "text.cursor", "slider.horizontal.3", "info.circle"][rawValue] }

}

final class ControlPanel: NSObject, NSWindowDelegate {
    weak var owner: AppDelegate?
    let controller: Controller
    let window: NSWindow
    let heading = PanelStyle.label("连接与语音", size: 25, weight: .bold)
    let status = PanelStyle.label("", size: 12, weight: .medium)
    let badge = PanelStyle.label("控制未启动", size: 12, weight: .medium)
    let deviceState = PanelStyle.label("控制未启动", size: 12)
    let audioState = PanelStyle.label("等待启动", size: 12, secondary: true)
    let permissionState = PanelStyle.label("", size: 12, secondary: true)
    let metrics = PanelStyle.label("", size: 12, secondary: true)
    let serviceStatus = PanelStyle.label("", size: 12, secondary: true)
    let history = PanelStyle.label("尚未发送", size: 14, secondary: true)
    let manageInput = NSButton(checkboxWithTitle: "自动切换麦克风，识别后恢复", target: nil, action: nil)
    let voiceShortcut = NSPopUpButton()
    let startButton = NSButton()
    var shortcutFields: [String: NSTextField] = [:]
    private var navigation: [PanelPage: NavigationButton] = [:]
    private var pages: [PanelPage: NSView] = [:]
    private let pageHost = NSView()
    private var selectedPage = PanelPage.connection

    init(owner: AppDelegate) {
        self.owner = owner; controller = owner.controller
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 720),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        window.title = "米语遥控器"
        window.delegate = self
        window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false; window.minSize = NSSize(width: 980, height: 720)
        window.standardWindowButton(.closeButton)?.target = owner
        window.standardWindowButton(.closeButton)?.action = #selector(AppDelegate.hide)
        status.maximumNumberOfLines = 2
        history.maximumNumberOfLines = 3
        history.lineBreakMode = .byTruncatingTail
        buildShell(); buildPages(); select(.connection)
        window.setContentSize(NSSize(width: 980, height: 720))
    }

    private func action(_ title: String, _ selector: Selector, prominent: Bool = false) -> NSButton {
        let b = NSButton(title: title, target: owner, action: selector)
        b.bezelStyle = .rounded; b.controlSize = .regular
        if prominent { b.bezelColor = .controlAccentColor }
        return b
    }
    private func fieldRow(_ title: String, _ control: NSView) -> NSView {
        let text = PanelStyle.label(title, size: 13, weight: .medium)
        text.widthAnchor.constraint(equalToConstant: 100).isActive = true
        return PanelStyle.row([text, control, NSView()])
    }
    private func hint(_ text: String) -> NSTextField { PanelStyle.label(text, size: 12, secondary: true) }

    private func buildShell() {
        let root = NSView(); window.contentView = root
        let sidebar = NSVisualEffectView(); sidebar.material = .sidebar; sidebar.blendingMode = .behindWindow
        let detail = NSView()
        for v in [sidebar, detail] { root.addSubview(v); v.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor), sidebar.topAnchor.constraint(equalTo: root.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: root.bottomAnchor), sidebar.widthAnchor.constraint(equalToConstant: 164),
            detail.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor), detail.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            detail.topAnchor.constraint(equalTo: root.topAnchor), detail.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
        let brand = NSImageView(image: PanelStyle.asset("MiVoiceIcon") ?? NSImage())
        brand.widthAnchor.constraint(equalToConstant: 44).isActive = true; brand.heightAnchor.constraint(equalToConstant: 44).isActive = true
        let name = PanelStyle.vertical([PanelStyle.label("米语", size: 18, weight: .bold), hint("MIYU  ·  0.4.1")], spacing: 3)
        let header = PanelStyle.row([brand, name], spacing: 8)
        sidebar.addSubview(header); header.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([header.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 54), header.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 14), header.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -12)])
        let navStack = NSStackView(); navStack.orientation = .vertical; navStack.spacing = 6; navStack.alignment = .leading
        sidebar.addSubview(navStack); navStack.translatesAutoresizingMaskIntoConstraints = false
        for page in PanelPage.allCases {
            let b = NavigationButton(title: "  " + page.title, target: self, action: #selector(changePage(_:)))
            b.tag = page.rawValue; b.isBordered = false; b.setButtonType(.momentaryChange)
            b.font = .systemFont(ofSize: 13, weight: .semibold); b.alignment = .left
            b.image = NSImage(systemSymbolName: page.symbol, accessibilityDescription: nil)
            b.imagePosition = .imageLeading; b.imageScaling = .scaleProportionallyDown
            b.contentTintColor = .secondaryLabelColor; b.setAccessibilityLabel(page.title)
            navStack.addArrangedSubview(b); b.translatesAutoresizingMaskIntoConstraints = false
            b.heightAnchor.constraint(equalToConstant: 40).isActive = true
            b.widthAnchor.constraint(equalTo: navStack.widthAnchor).isActive = true
            navigation[page] = b
        }
        NSLayoutConstraint.activate([navStack.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 32), navStack.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 10), navStack.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -10)])
        let titles = heading
        let topRow = PanelStyle.row([titles, NSView(), badge])
        badge.setContentHuggingPriority(.required, for: .horizontal)
        let divider = PanelStyle.separator(), bottomDivider = PanelStyle.separator()
        let footer = status
        for v in [topRow, divider, pageHost, bottomDivider, footer] { detail.addSubview(v); v.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            topRow.leadingAnchor.constraint(equalTo: detail.leadingAnchor, constant: 22), topRow.trailingAnchor.constraint(equalTo: detail.trailingAnchor, constant: -22), topRow.topAnchor.constraint(equalTo: detail.topAnchor, constant: 24),
            divider.topAnchor.constraint(equalTo: topRow.bottomAnchor, constant: 18), divider.leadingAnchor.constraint(equalTo: detail.leadingAnchor), divider.trailingAnchor.constraint(equalTo: detail.trailingAnchor),
            footer.leadingAnchor.constraint(equalTo: detail.leadingAnchor, constant: 22), footer.trailingAnchor.constraint(equalTo: detail.trailingAnchor, constant: -22), footer.bottomAnchor.constraint(equalTo: detail.bottomAnchor, constant: -16),
            bottomDivider.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -14), bottomDivider.leadingAnchor.constraint(equalTo: detail.leadingAnchor), bottomDivider.trailingAnchor.constraint(equalTo: detail.trailingAnchor),
            pageHost.topAnchor.constraint(equalTo: divider.bottomAnchor), pageHost.leadingAnchor.constraint(equalTo: detail.leadingAnchor), pageHost.trailingAnchor.constraint(equalTo: detail.trailingAnchor), pageHost.bottomAnchor.constraint(equalTo: bottomDivider.topAnchor)
        ])
    }

    private func buildPages() {
        install(.connection, content: connectionPage())
        install(.shortcuts, content: shortcutsPage())
        install(.testing, content: testingPage())
        install(.permissions, content: permissionsPage())
        install(.about, content: aboutPage())
    }
    private func install(_ page: PanelPage, content: NSView) {
        content.translatesAutoresizingMaskIntoConstraints = false
        pages[page] = content
    }

    private func connectionPage() -> NSView {
        let illustration = RemoteIllustration(); illustration.heightAnchor.constraint(equalToConstant: 230).isActive = true
        let device = PanelStyle.card("小米语音遥控器", [deviceState, illustration,
            PanelStyle.separator(), hint("Model 0001 · 经典款一代")])
        device.widthAnchor.constraint(equalToConstant: 202).isActive = true
        voiceShortcut.addItems(withTitles: ["长按 Fn（默认）", "长按右 Command"])
        voiceShortcut.selectItem(at: controller.rightCommand ? 1 : 0)
        voiceShortcut.widthAnchor.constraint(equalToConstant: 180).isActive = true
        voiceShortcut.setAccessibilityLabel("微信输入法语音快捷键")
        manageInput.state = controller.manageInput ? .on : .off
        manageInput.font = .systemFont(ofSize: 12)
        let voice = PanelStyle.card("微信输入法", [
            fieldRow("语音快捷键", voiceShortcut),
            hint("与微信输入法的语音快捷键保持一致。"),
            PanelStyle.separator(), fieldRow("音频通道", PanelStyle.label("BlackHole 2ch", size: 13, weight: .medium)),
            manageInput, hint("输入法麦克风选择 BlackHole 2ch 或系统默认。"),
            PanelStyle.row([action("保存设置", #selector(AppDelegate.save))])
        ])
        startButton.title = "启动控制"; startButton.target = owner; startButton.action = #selector(AppDelegate.start)
        startButton.bezelStyle = .rounded; startButton.bezelColor = .controlAccentColor
        let session = PanelStyle.card("遥控器控制", [
            PanelStyle.row([startButton, action("停止控制", #selector(AppDelegate.stop))]), audioState,
            PanelStyle.separator(),
            PanelStyle.label("按住说话 · 松开输入 · 确认发送", size: 12)
        ])
        let right = PanelStyle.vertical([voice, session], spacing: 12)
        let body = PanelStyle.row([device, right], spacing: 14); body.alignment = .top
        return body
    }

    private func shortcutsPage() -> NSView {
        let actions: [RemoteButton] = [.confirm, .back, .menu, .home, .up, .down, .left, .right, .power]
        var cells: [NSView] = []
        for b in actions {
            let field = NSTextField(string: controller.mappings[b.rawValue] ?? "none")
            field.placeholderString = "none"; field.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
            field.setAccessibilityLabel("\(b.label)快捷键"); field.widthAnchor.constraint(equalToConstant: 158).isActive = true
            shortcutFields[b.rawValue] = field
            let name = PanelStyle.label(b == .back ? "返回（短按）" : b.label, size: 13, weight: .medium)
            let cell = PanelStyle.row([name, NSView(), field], spacing: 8)
            cell.heightAnchor.constraint(equalToConstant: 30).isActive = true
            cells.append(cell)
        }
        cells.append(hint("音量键沿用系统控制"))
        var rows: [NSView] = []
        for index in stride(from: 0, to: cells.count, by: 2) {
            let row = PanelStyle.row([cells[index], cells[index + 1]], spacing: 30)
            cells[index].widthAnchor.constraint(equalTo: cells[index + 1].widthAnchor).isActive = true
            rows.append(row)
        }
        return PanelStyle.vertical([
            PanelStyle.card("按键映射", rows),
            PanelStyle.card("返回键手势", [hint("短按按上方设置执行；长按 0.8 秒清空输入框；录音或识别时取消语音。")]),
            hint("Codex：双击确认，引导最新排队消息。"),
            hint("组合键示例：cmd+return、cmd+shift+p；none 为禁用。方向键支持连发。"),
            PanelStyle.row([action("保存快捷键", #selector(AppDelegate.save), prominent: true)])
        ], spacing: 12)
    }

    private func testingPage() -> NSView {
        let editor = DemoEditor(frame: NSRect(x: 0, y: 0, width: 700, height: 130))
        editor.font = .systemFont(ofSize: 17); editor.isRichText = false; editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false; editor.isAutomaticDashSubstitutionEnabled = false
        editor.setAccessibilityLabel("遥控器语音测试输入框"); editor.textContainerInset = NSSize(width: 14, height: 14)
        let scroll = NSScrollView(); scroll.documentView = editor; scroll.hasVerticalScroller = false; scroll.borderType = .bezelBorder
        scroll.heightAnchor.constraint(equalToConstant: 130).isActive = true
        editor.onSend = { [weak self] text in
            self?.history.stringValue = text.isEmpty ? "输入框为空，还没有可发送的文字。" : text
            self?.history.textColor = .labelColor
            self?.controller.update("本地确认发送测试已记录")
        }
        return PanelStyle.vertical([
            PanelStyle.card("语音输入", [hint("点击输入框后，按住麦克风键说话。"), scroll,
                PanelStyle.row([action("取消语音", #selector(AppDelegate.cancel)), action("文字已出现", #selector(AppDelegate.textReady))])]),
            PanelStyle.card("模拟发送结果", [history, hint("仅本地测试，不执行命令。")])
        ], spacing: 12)
    }
    private func permissionsPage() -> NSView {
        metrics.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        return PanelStyle.vertical([
            PanelStyle.card("系统权限", [permissionState,
                PanelStyle.row([action("输入监控", #selector(AppDelegate.inputPermission)), action("辅助功能", #selector(AppDelegate.accessibilityPermission))])]),
            PanelStyle.card("后台采集", [serviceStatus, PanelStyle.row([action("启用免重复授权", #selector(AppDelegate.enableBackgroundService)), action("移除后台服务", #selector(AppDelegate.disableBackgroundService))])]),
            PanelStyle.card("诊断", [metrics, hint("Model 0001 · HW 2.2 · FW 2671 · SW A.2.1.6"), hint("不保存录音或转写历史。")])
        ], spacing: 12)
    }
    private func aboutPage() -> NSView {
        let image = NSImageView(image: PanelStyle.asset("MiVoiceBrand") ?? NSImage())
        image.imageScaling = .scaleProportionallyDown; image.heightAnchor.constraint(equalToConstant: 170).isActive = true
        image.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        image.setContentHuggingPriority(.init(1), for: .horizontal)
        return PanelStyle.vertical([
            PanelStyle.card("米语 · MIYU", [image, hint("0.4.1 · 小米遥控器语音输入与快捷键控制")]),
            PanelStyle.card("开源参考", [hint("界面参考 SayAll，使用独立 AppKit 实现。"), hint("mSBC 解码与抓包解析的 MIT 来源见随应用附带的 THIRD_PARTY_NOTICES.md。")])
        ], spacing: 12)
    }

    @objc private func changePage(_ sender: NSButton) { if let page = PanelPage(rawValue: sender.tag) { select(page) } }
    func windowShouldClose(_ sender: NSWindow) -> Bool { owner?.hide(); return false }
    func select(_ page: PanelPage) {
        selectedPage = page; heading.stringValue = page.title
        for view in pages.values { view.removeFromSuperview() }
        if let content = pages[page] {
            pageHost.addSubview(content)
            NSLayoutConstraint.activate([
                content.leadingAnchor.constraint(equalTo: pageHost.leadingAnchor, constant: 20),
                content.trailingAnchor.constraint(equalTo: pageHost.trailingAnchor, constant: -20),
                content.topAnchor.constraint(equalTo: pageHost.topAnchor, constant: 20),
                content.bottomAnchor.constraint(lessThanOrEqualTo: pageHost.bottomAnchor, constant: -20)
            ])
        }
        for (key, button) in navigation {
            button.state = key == page ? .on : .off
            button.contentTintColor = key == page ? .controlAccentColor : .secondaryLabelColor
            button.needsDisplay = true
        }
    }
    func update() {
        status.stringValue = controller.status
        serviceStatus.stringValue = ServiceRegistration.statusText
        let ready = controller.running && controller.captureReady && controller.hid.mappingCount > 0
        badge.stringValue = ready ? "● 遥控器已就绪" : (controller.running ? "● 正在连接" : "○ 控制未启动")
        badge.textColor = ready ? .systemGreen : .secondaryLabelColor
        deviceState.stringValue = ready ? "● 已连接" : "○ 未启动"
        deviceState.textColor = ready ? .systemGreen : .secondaryLabelColor
        audioState.stringValue = controller.gate.phase == .recording ? "● 正在说话" : (ready ? "语音已就绪" : "语音未启动")
        permissionState.stringValue = "输入监控：\(RemoteHID.permission ? "已授权" : "待授权")    辅助功能：\(AXIsProcessTrusted() ? "已授权" : "待授权")    BlackHole：\(AudioDevices.blackHole != nil ? "已安装" : "未找到")"
        metrics.stringValue = "最近按键：\(controller.lastButton)\n事件 \(controller.buttonEdges)    音频帧 \(controller.frames)    确认 \(controller.sends)\nCRC 错误 \(controller.crcErrors)    序列跳变 \(controller.sequenceGaps)"
        startButton.isEnabled = !controller.running || !controller.captureReady
    }
    func saveSettings() -> Bool {
        guard ![VoicePhase.recording, .draining].contains(controller.gate.phase) else { controller.update("请先松开麦克风键，再修改设置"); return false }
        var mappings = controller.mappings
        for (key, field) in shortcutFields {
            let text = field.stringValue.trimmingCharacters(in: .whitespaces).lowercased()
            guard text == "none" || InputControl.parse(text) != nil else { controller.update("快捷键格式无效：\(text)"); return false }
            mappings[key] = text
        }
        controller.mappings = mappings
        controller.manageInput = manageInput.state == .on
        controller.rightCommand = voiceShortcut.indexOfSelectedItem == 1
        controller.saveSettings(); return true
    }
}
