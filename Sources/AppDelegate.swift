import AppKit
import WebKit
import UserNotifications

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate,
                         WKScriptMessageHandler, WKNavigationDelegate, UNUserNotificationCenterDelegate {
    static let appName = "专注拾光"
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }

    private let engineKey = "timer-engine-v1"
    private var engine = TimerEngine()
    private var tickTimer: Timer?
    private var activity: NSObjectProtocol?
    private var lastWebState: TimerSnapshot?
    private var pendingNotice: String?
    private let preferences = Preferences()
    private var webReady = false
    private var launchComplete = false
    private let timerMenu = NSMenu(title: "计时")
    private let toggleItem = NSMenuItem()
    private let chime = NSSound(named: "Glass")
    private var page: URL { Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Web")! }
    private(set) var mainWindow: NSWindow!
    private(set) var web: WKWebView!
    private(set) var bar: MenuBar!

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: ["finishChime": true])
        #if !INTEGRATION
        UNUserNotificationCenter.current().delegate = self
        if let data = UserDefaults.standard.data(forKey: engineKey),
           let restored = try? JSONDecoder().decode(TimerEngine.self, from: data) {
            engine = restored
        }
        #endif
        setupMenus()
        bar = MenuBar(target: self)
        bar.onOpen = { [weak self] in self?.refresh() }
        setupWindow()
        launchComplete = true
        let local = NotificationCenter.default
        for name: Notification.Name in [.NSCalendarDayChanged, .NSSystemTimeZoneDidChange, .NSSystemClockDidChange] {
            local.addObserver(self, selector: #selector(timeChanged), name: name, object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(timeChanged), name: NSWorkspace.didWakeNotification, object: nil)
        showMainWindow()
        #if INTEGRATION
        startIntegrationChecks()
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) {
        tickTimer?.invalidate()
        setActivity(false)
        engine.pauseForQuit(now: Date())
        saveEngine()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if launchComplete { showMainWindow() }
        return true
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        guard launchComplete else { return }
        refresh(force: true)
        preferences.syncIfOpen()
    }
    func applicationDidUnhide(_ notification: Notification) {
        if launchComplete { refresh(force: true) }
    }
    func windowDidDeminiaturize(_ notification: Notification) { refresh(force: true) }
    func windowDidBecomeKey(_ notification: Notification) {
        if launchComplete { refresh(force: true) }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }
    @objc private func timeChanged() { refresh(force: true) }
    private func saveEngine() {
        #if !INTEGRATION
        if let data = try? JSONEncoder().encode(engine) {
            UserDefaults.standard.set(data, forKey: engineKey)
        }
        #endif
    }

    private func setupWindow() {
        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "tomato")
        config.mediaTypesRequiringUserActionForPlayback = []
        #if INTEGRATION
        config.websiteDataStore = .nonPersistent()
        #endif
        web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.allowsMagnification = false
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 680),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        mainWindow = window
        window.title = Self.appName
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.contentMinSize = NSSize(width: 760, height: 565)
        window.contentView = web
        window.delegate = self
        window.center()
        #if !INTEGRATION
        window.setFrameAutosaveName("TomatoWindow")
        #endif
        setTheme("midnight")
        loadPage()
    }
    private func setTheme(_ name: String) {
        let colors = ["midnight": 0x111C30, "dawn": 0xF3F6FD, "forest": 0x082923, "sunset": 0x301725]
        guard let rgb = colors[name] else { return }
        let color = NSColor(srgbRed: CGFloat(rgb >> 16)/255, green: CGFloat(rgb >> 8 & 255)/255,
                            blue: CGFloat(rgb & 255)/255, alpha: 1)
        mainWindow.appearance = NSAppearance(named: name == "dawn" ? .aqua : .darkAqua)
        mainWindow.backgroundColor = color
        web.underPageBackgroundColor = color
    }
    private func loadPage() {
        webReady = false
        web.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { loadPage() }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let local = action.request.url?.standardizedFileURL == page.standardizedFileURL
        decisionHandler(local && action.targetFrame?.isMainFrame == true ? .allow : .cancel)
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.webView === web, message.frameInfo.isMainFrame,
              let payload = message.body as? [String: Any], let action = payload["action"] as? String else { return }
        switch action {
        case "ready":
            webReady = true
            refresh(force: true)
        case "theme":
            if let theme = payload["value"] as? String { setTheme(theme) }
        case "toggle", "reset", "skip", "select", "adjust":
            refresh(action: action, value: payload["value"])
        default: break
        }
    }

    // Only a running timer needs regular work. The deadline, not the firing cadence,
    // determines the seconds remaining. Common modes keep the menu live while open.
    private func setActivity(_ running: Bool) {
        if running && activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                            reason: "更新菜单栏中的剩余时间")
        } else if !running, let token = activity {
            ProcessInfo.processInfo.endActivity(token)
            activity = nil
        }
    }
    private func refresh(action: String? = nil, value: Any? = nil, force: Bool = false) {
        let now = Date()
        let completion = engine.tick(now: now)
        var notice = completion
        if let completion {
            pendingNotice = completion
            finishStage(completion)
        } else if let action {
            pendingNotice = nil
            notice = engine.perform(action, value: value, now: now)
        }
        if completion != nil || action != nil { saveEngine() }
        let s = engine.snapshot(now: now)
        setActivity(s.isRunning)
        bar.update(s)
        toggleItem.title = s.buttonTitle
        if webReady && mainWindow.isVisible && !mainWindow.isMiniaturized && !NSApp.isHidden,
           force || lastWebState != s || notice != nil || pendingNotice != nil {
            publish(s, notice: notice ?? pendingNotice)
            pendingNotice = nil
            lastWebState = s
        }
        tickTimer?.invalidate()
        tickTimer = nil
        if let wait = engine.nextTickInterval(now: Date()) {
            let timer = Timer(timeInterval: max(0.008, wait + 0.003), repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            timer.tolerance = 0.025
            tickTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }
    private func publish(_ s: TimerSnapshot, notice: String?) {
        guard let encoded = try? JSONEncoder().encode(s),
              var data = try? JSONSerialization.jsonObject(with: encoded) as? [String: Any] else { return }
        data["message"] = notice
        web.callAsyncJavaScript("window.receiveTimer(state)", arguments: ["state": data],
                               in: nil, in: .page, completionHandler: nil)
    }
    private func finishStage(_ message: String) {
        #if !INTEGRATION
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "finishChime") { chime?.play() }
        if defaults.bool(forKey: "showBanners") {
            let content = UNMutableNotificationContent()
            content.title = Self.appName
            content.body = message
            let request = UNNotificationRequest(identifier: "stage", content: content, trigger: nil)
            UNUserNotificationCenter.current().add(request) { error in
                if let error { NSLog("通知发送失败 %@", error.localizedDescription) }
            }
        }
        #endif
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                    withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async { [weak self] in self?.showMainWindow() }
        completionHandler()
    }
    #if INTEGRATION
    func simulateEnd() {
        engine = TimerEngine()
        engine.perform("toggle", value: nil, now: Date().addingTimeInterval(-1501))
        refresh()
    }
    #endif
}

extension AppDelegate {
    private func activateApp() {
        if NSApp.isHidden { NSApp.unhide(nil) }
        if #available(macOS 14.0, *) { NSApp.activate() }
        else { NSApp.activate(ignoringOtherApps: true) }
    }
    @objc func showMainWindow() {
        guard let mainWindow else { return }
        activateApp()
        if mainWindow.isMiniaturized { mainWindow.deminiaturize(nil) }
        mainWindow.makeKeyAndOrderFront(nil)
        refresh(force: true)
    }
    @objc func showPreferences() { activateApp(); preferences.show() }
    @objc func toggleTimer() { refresh(action: "toggle") }
    @objc func skipTimer() { refresh(action: "skip") }
    @objc func resetTimer() { refresh(action: "reset") }
    @objc func quitApp() { NSApp.terminate(nil) }
    @objc private func aboutApp() {
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: Self.appName,
            .credits: NSAttributedString(string: "关闭窗口后，计时仍会在菜单栏继续。")
        ])
    }

    private func setupMenus() {
        let root = NSMenu()
        func group(_ menu: NSMenu) {
            let title = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
            root.addItem(title)
            title.submenu = menu
        }
        func entry(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "",
                   target: AnyObject? = nil, modifiers: NSEvent.ModifierFlags = .command) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.target = target
            item.keyEquivalentModifierMask = modifiers
        }
        let app = NSMenu(title: Self.appName)
        group(app)
        entry(app, "关于专注拾光", #selector(aboutApp), target: self)
        app.addItem(.separator())
        entry(app, "设置…", #selector(showPreferences), ",", target: self)
        app.addItem(.separator())
        entry(app, "隐藏专注拾光", #selector(NSApplication.hide(_:)), "h")
        entry(app, "隐藏其他", #selector(NSApplication.hideOtherApplications(_:)), "h", modifiers: [.command, .option])
        entry(app, "全部显示", #selector(NSApplication.unhideAllApplications(_:)))
        app.addItem(.separator())
        entry(app, "退出专注拾光", #selector(quitApp), "q", target: self)

        group(timerMenu)
        toggleItem.title = "开始专注"
        toggleItem.action = #selector(toggleTimer)
        toggleItem.target = self
        toggleItem.keyEquivalent = "\r"
        toggleItem.keyEquivalentModifierMask = .command
        timerMenu.addItem(toggleItem)
        entry(timerMenu, "重置计时", #selector(resetTimer), "r", target: self, modifiers: [.command, .shift])
        entry(timerMenu, "下一阶段", #selector(skipTimer), "n", target: self, modifiers: [.command, .shift])

        let edit = NSMenu(title: "编辑")
        group(edit)
        entry(edit, "撤销", Selector(("undo:")), "z")
        entry(edit, "重做", Selector(("redo:")), "z", modifiers: [.command, .shift])
        edit.addItem(.separator())
        entry(edit, "剪切", #selector(NSText.cut(_:)), "x")
        entry(edit, "拷贝", #selector(NSText.copy(_:)), "c")
        entry(edit, "粘贴", #selector(NSText.paste(_:)), "v")
        entry(edit, "全选", #selector(NSText.selectAll(_:)), "a")

        let window = NSMenu(title: "窗口")
        group(window)
        entry(window, "打开主窗口", #selector(showMainWindow), "1", target: self)
        entry(window, "最小化", #selector(NSWindow.performMiniaturize(_:)), "m")
        entry(window, "关闭窗口", #selector(NSWindow.performClose(_:)), "w")
        NSApp.mainMenu = root
        NSApp.windowsMenu = window
    }
}
