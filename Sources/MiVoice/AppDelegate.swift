import AppKit
import ApplicationServices
import MiVoiceCore
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate {
    let controller = Controller()
    var panel: ControlPanel!
    var statusItem: NSStatusItem!
    var permissionTimer: Timer?
    private var lastPresentationState: Data?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "local.mivoice.control")
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        guard others.isEmpty else { others.first?.activate(); NSApp.terminate(nil); return }
        NSApp.setActivationPolicy(.accessory)
        panel = ControlPanel(owner: self)
        buildMenu()
        controller.onUpdate = { [weak self] in self?.update() }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.update() }
        controller.refresh()
        panel.window.center()
        show()
    }

    private func buildMenu() {
        let appMenu = NSMenu()
        let root = NSMenuItem(), menu = NSMenu()
        menu.addItem(withTitle: "关于米语", action: #selector(about), keyEquivalent: "")
        menu.addItem(withTitle: "关闭控制面板", action: #selector(hide), keyEquivalent: "w")
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出米语遥控器", action: #selector(quit), keyEquivalent: "q")
        root.submenu = menu; appMenu.addItem(root)
        let editRoot = NSMenuItem(title: "编辑", action: nil, keyEquivalent: ""), edit = NSMenu(title: "编辑")
        edit.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editRoot.submenu = edit; appMenu.addItem(editRoot)
        NSApp.mainMenu = appMenu

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let statusMenu = NSMenu()
        for (title, action) in [("显示控制面板", #selector(show)), ("隐藏控制面板", #selector(hide)), ("启动控制", #selector(start)), ("停止并恢复按键", #selector(stop)), ("退出米语并恢复按键", #selector(quit))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self; statusMenu.addItem(item)
        }
        statusItem.menu = statusMenu
    }

    func update() {
        panel?.update()
        statusItem?.button?.title = controller.gate.phase == .recording ? "● 米语" : "米语"
        recordPresentationState()
    }
    private func recordPresentationState() {
        guard let panel, let statusItem else { return }
        let state: [String: Any] = ["panel_visible": panel.window.isVisible,
            "menu_bar_item_visible": statusItem.isVisible,
            "accessory_app": NSApp.activationPolicy() == .accessory,
            "window_width": panel.window.frame.width, "window_height": panel.window.frame.height]
        guard let data = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys]), data != lastPresentationState else { return }
        lastPresentationState = data
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MiVoice")
        try? data.write(to: folder.appendingPathComponent("interface-state.json"), options: .atomic)
    }
    @objc func inputPermission() {
        RemoteHID.requestPermission()
        controller.update("请在系统设置 → 隐私与安全性 → 输入监控，开启米语遥控器；按系统提示退出并重新打开")
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") { NSWorkspace.shared.open(url) }
    }
    @objc func accessibilityPermission() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(url) }
    }
    @objc func start() { if panel.saveSettings() { controller.start() } }
    @objc func stop() { controller.stop() }
    @objc func cancel() { controller.cancel(sendEscape: false) }
    @objc func textReady() { controller.markTextReady() }
    @objc func save() { if panel.saveSettings() { controller.update("设置已保存") } }
    @objc func show() { NSApp.unhide(nil); panel.window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); recordPresentationState() }
    @objc func hide() { panel.window.orderOut(nil); NSApp.hide(nil); recordPresentationState() }
    @objc func about() { panel.select(.about); show() }
    @objc func enableBackgroundService() {
        do { try ServiceRegistration.register(); controller.update(ServiceRegistration.statusText) }
        catch { controller.update("\(ServiceRegistration.statusText)（\((error as NSError).code)）") }
        if ServiceRegistration.service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }
    @objc func disableBackgroundService() {
        controller.stop()
        do { try ServiceRegistration.unregister(); controller.update("后台服务已移除") }
        catch { controller.update("移除后台服务失败（\((error as NSError).code)）") }
    }
    @objc func quit() { NSApp.terminate(nil) }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Menu-bar utility: incidental reopen/activation events must not undo a
        // user's explicit close. Only the status-menu Show action opens a panel.
        false
    }
    func applicationWillTerminate(_ notification: Notification) { permissionTimer?.invalidate(); controller.shutdown() }
}
