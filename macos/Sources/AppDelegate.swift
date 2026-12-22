import AppKit
import Combine
import SwiftUI

/// 独立悬浮面板：不挂载为 NSStatusBarWindow 的子窗口，避免 Ice 等菜单栏管理工具
/// 自动收起隐藏区时连带把面板关掉；同时允许接收键盘焦点与下拉菜单交互。
private final class MenuBarPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let engine = RotationEngine()
    private var model: AppModel!
    private var statusItem: NSStatusItem!
    private var panel: MenuBarPanel?
    private var globalMouseMonitor: Any?
    private var localKeyMonitor: Any?
    private var cancellable: AnyCancellable?
    private let arguments: [String]

    init(arguments: [String]) {
        self.arguments = arguments
        super.init()
    }

    // MARK: 生命周期

    func applicationDidFinishLaunching(_ notification: Notification) {
        model = AppModel(engine: engine)
        setupStatusItem()
        setupPanel()
        engine.start()
        model.refresh()

        cancellable = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateStatusItem() }
        }

        if !arguments.contains("--autostart") || arguments.contains("--show-settings") {
            DispatchQueue.main.async { [weak self] in
                self?.showPanel()
            }
        }
        Log.info("DisplayRotate 已启动，参数：\(arguments.dropFirst().joined(separator: " "))")
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopEventMonitors()
        engine.shutdown()
        Log.info("DisplayRotate 已退出")
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // MARK: 菜单栏

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = statusItem.button else { return }
        button.image = StatusIcon.make(connected: false)
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        updateStatusItem()
    }

    private func setupPanel() {
        let hosting = NSHostingController(rootView: SettingsView(model: model))
        hosting.sizingOptions = .preferredContentSize

        let created = MenuBarPanel(
            contentRect: NSRect(x: 0, y: 0, width: 324, height: 240),
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        created.contentViewController = hosting
        created.isFloatingPanel = true
        created.level = .popUpMenu
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        created.isOpaque = false
        created.backgroundColor = .clear
        created.hasShadow = true
        // 关键：避免 Ice 收起隐藏栏或系统焦点切换时自动隐藏面板
        created.hidesOnDeactivate = false
        created.isReleasedWhenClosed = false
        panel = created
    }

    private func updateStatusItem() {
        guard let button = statusItem?.button, let model else { return }
        let active = model.connected && model.ready
        button.image = StatusIcon.make(connected: active)
        button.toolTip = "DisplayRotate — \(model.statusText)"
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        let event = NSApp.currentEvent
        let isSecondary = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if isSecondary {
            if isPanelVisible { closePanel() }
            showContextMenu()
        } else {
            togglePanel()
        }
    }

    private func showContextMenu() {
        statusItem.menu = buildMenu()
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()

        let open = NSMenuItem(title: "打开控制面板", action: #selector(showPanelAction), keyEquivalent: ",")
        open.target = self
        menu.addItem(open)

        let status = NSMenuItem(title: model.statusText, action: nil, keyEquivalent: "")
        status.attributedTitle = statusTitle()
        status.isEnabled = false
        menu.addItem(status)

        menu.addItem(.separator())

        let toggle = NSMenuItem(
            title: model.connected ? "断开连接" : "连接传感器",
            action: #selector(toggleConnection),
            keyEquivalent: ""
        )
        toggle.target = self
        toggle.isEnabled = model.connected || !model.selectedPort.isEmpty
        menu.addItem(toggle)

        let reset = NSMenuItem(title: "一键复位到 0°", action: #selector(resetRotation), keyEquivalent: "r")
        reset.target = self
        reset.isEnabled = model.rotationAvailable && !model.displays.isEmpty
        menu.addItem(reset)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "退出 DisplayRotate", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        return menu
    }

    private func statusTitle() -> NSAttributedString {
        let color: NSColor = (model.connected && model.ready)
            ? .systemGreen
            : (model.connected ? .systemOrange : .systemRed)
        let text = NSMutableAttributedString(
            string: "● ",
            attributes: [.foregroundColor: color, .font: NSFont.systemFont(ofSize: 12)]
        )
        text.append(NSAttributedString(
            string: model.statusText,
            attributes: [.foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.systemFont(ofSize: 12)]
        ))
        return text
    }

    // MARK: 悬浮面板

    private var isPanelVisible: Bool {
        panel?.isVisible == true
    }

    @objc private func showPanelAction() {
        showPanel()
    }

    private func togglePanel() {
        if isPanelVisible {
            closePanel()
        } else {
            showPanel()
        }
    }

    private func showPanel() {
        guard let panel, let button = statusItem.button else { return }
        model.refresh()
        positionPanel(panel, relativeTo: button)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        startEventMonitors()
    }

    private func closePanel() {
        panel?.orderOut(nil)
        stopEventMonitors()
    }

    private func positionPanel(_ panel: NSPanel, relativeTo button: NSStatusBarButton) {
        guard let contentView = panel.contentViewController?.view else { return }
        contentView.layoutSubtreeIfNeeded()
        let fitted = contentView.fittingSize
        let width = max(fitted.width, 324)
        let height = max(fitted.height, 200)

        let buttonRect: NSRect
        if let buttonWindow = button.window {
            buttonRect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        } else {
            buttonRect = .zero
        }

        let mouse = NSEvent.mouseLocation
        let screen = button.window?.screen
            ?? NSScreen.screens.first(where: { $0.frame.contains(mouse) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        guard let visible = screen?.visibleFrame else {
            panel.setContentSize(NSSize(width: width, height: height))
            return
        }

        let rawX: CGFloat
        if buttonRect.width > 0 && visible.minX <= buttonRect.midX && buttonRect.midX <= visible.maxX {
            rawX = buttonRect.midX - width / 2
        } else if visible.minX <= mouse.x && mouse.x <= visible.maxX {
            rawX = mouse.x - width / 2
        } else {
            rawX = visible.maxX - width - 12
        }

        let x = min(max(rawX, visible.minX + 8), visible.maxX - width - 8)
        let topAnchor: CGFloat
        if buttonRect.height > 0 && buttonRect.minY <= visible.maxY + 44 && buttonRect.minY >= visible.minY + height {
            topAnchor = min(buttonRect.minY, visible.maxY)
        } else {
            topAnchor = visible.maxY
        }
        let y = max(visible.minY + 8, topAnchor - height - 6)

        panel.setFrame(NSRect(x: round(x), y: round(y), width: width, height: height), display: true)
    }

    /// 仅当点击完全落在面板及自身弹窗/菜单/状态栏图标之外时才收起
    private func isPointInsideOwnedUI(_ screenPoint: NSPoint) -> Bool {
        if RunLoop.current.currentMode == .eventTracking {
            return true
        }
        if let panel, panel.isVisible, panel.frame.insetBy(dx: -2, dy: -2).contains(screenPoint) {
            return true
        }
        if let statusWindow = statusItem.button?.window, statusWindow.frame.contains(screenPoint) {
            return true
        }
        for window in NSApp.windows where window.isVisible {
            if window.frame.contains(screenPoint) {
                return true
            }
        }
        return false
    }

    private func startEventMonitors() {
        stopEventMonitors()

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, self.isPanelVisible else { return }
            let location = NSEvent.mouseLocation
            if self.isPointInsideOwnedUI(location) {
                return
            }
            self.closePanel()
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isPanelVisible else { return event }
            if event.keyCode == 53 { // Escape
                self.closePanel()
                return nil
            }
            return event
        }
    }

    private func stopEventMonitors() {
        if let monitor = globalMouseMonitor {
            NSEvent.removeMonitor(monitor)
            globalMouseMonitor = nil
        }
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
    }

    // MARK: 菜单动作

    @objc private func toggleConnection() {
        if model.connected {
            model.disconnect()
        } else {
            model.connect()
        }
    }

    @objc private func resetRotation() {
        model.resetRotation()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
