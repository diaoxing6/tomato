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

    private var engine = TimerEngine()
    private var store: TimerStore?
    private var noteWrite: DispatchWorkItem?
    private var selectedTask: (id: String, title: String)?
    private var reviewing = false
    private var reviewDirty = false
    private var resetReviewDate = false
    private var tickTimer: Timer?
    private var activity: NSObjectProtocol?
    private var lastWebState: TimerSnapshot?
    private var pendingNotice: String?
    let preferences = Preferences()
    private var webReady = false
    private var launchComplete = false
    private let timerMenu = NSMenu(title: "计时")
    private let toggleItem = NSMenuItem()
    private let chime = NSSound(named: "Glass")
    private var page: URL { Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Web")! }
    private(set) var mainWindow: NSWindow!
    private(set) var web: WKWebView!
    private(set) var bar: MenuBar!
    private(set) var orb: FloatingOrb!
    private let orbWindowItem = NSMenuItem()
    private var mainScreen: NSScreen?

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: ["finishChime": true, "orbEnabled": false, "orbSize": 120])
        #if INTEGRATION
        if !CommandLine.arguments.contains("--check-saved-orb") {
            for key in ["orbEnabled", "orbSize", "orbPosition-v1"] { UserDefaults.standard.removeObject(forKey: key) }
        }
        #endif
        #if !INTEGRATION
        UNUserNotificationCenter.current().delegate = self
        #endif
        guard loadEngine() else { NSApp.terminate(nil); return }
        setupMenus()
        bar = MenuBar(target: self)
        bar.onOpen = { [weak self] in self?.refresh() }
        setupWindow()
        mainScreen = mainWindow.screen
        orb = FloatingOrb { [weak self] in
            guard let self else { return }
            self.showTimer()
            #if !INTEGRATION
            self.mainWindow.orderFrontRegardless()
            #endif
        }
        orb.face.onToggle = { [weak self] in self?.toggleTimer() }
        orb.face.onSkip = { [weak self] in self?.skipTimer() }
        preferences.onOrbVisibilityChange = { [weak self] in self?.refresh(force: true) }
        preferences.onOrbLayoutChange = { [weak self] reset in self?.orb.reposition(reset: reset) }
        launchComplete = true
        let local = NotificationCenter.default
        local.addObserver(self, selector: #selector(screensChanged),
                          name: NSApplication.didChangeScreenParametersNotification, object: nil)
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
        launchComplete = false
        orb?.dismiss()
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
    func applicationDidHide(_ notification: Notification) {
        if launchComplete { refresh(force: true) }
    }
    func windowDidChangeScreen(_ notification: Notification) {
        if let screen = mainWindow?.screen { mainScreen = screen }
    }
    @objc private func screensChanged() { orb?.reposition() }
    func windowDidMiniaturize(_ notification: Notification) { refresh(force: true) }
    func windowDidDeminiaturize(_ notification: Notification) { refresh(force: true) }
    func windowDidBecomeKey(_ notification: Notification) {
        if launchComplete { refresh(force: true) }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        refresh(force: true)
        return false
    }
    private func syncOrb(_ state: TimerSnapshot) {
        guard launchComplete else { return }
        let enabled = preferences.showsOrb
        let title = enabled ? "关闭悬浮球" : "开启悬浮球"
        if orbWindowItem.title != title {
            orbWindowItem.title = title
            bar.orbItem.title = title
        }
        if enabled {
            orb.show(state, on: mainScreen)
        } else {
            orb.dismiss()
        }
    }
    @objc func toggleOrb() {
        guard launchComplete else { return }
        preferences.showsOrb.toggle()
    }
    @objc private func timeChanged() {
        reviewDirty = true
        refresh(force: true)
    }
    private func loadEngine() -> Bool {
        do {
            #if INTEGRATION
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            #else
            let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true)
            let directory = base.appendingPathComponent("local.shiguang.tomato", isDirectory: true)
            #endif
            let storage = TimerStore(directory: directory, defaults: .standard)
            engine = try storage.load()
            store = storage
            return true
        } catch {
            // An unreadable archive must never be replaced by an empty timer on quit.
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "无法读取专注记录"
            alert.informativeText = "原始记录已保留。请检查应用的数据文件和访问权限。\n" + error.localizedDescription
            alert.addButton(withTitle: "退出")
            alert.runModal()
            return false
        }
    }
    private func saveEngine() {
        noteWrite?.cancel()
        noteWrite = nil
        do {
            try store?.save(engine)
        } catch {
            NSLog("数据保存失败 %@", error.localizedDescription)
            sendError("记录未能保存到磁盘，请检查可用空间和文件权限")
        }
    }
    private func saveNote(_ value: Any?) {
        guard let form = value as? [String: String], let day = form["day"], let text = form["text"],
              engine.setNote(day: day, text: text, now: Date()) else {
            sendError("复盘未保存，请检查日期和字数")
            return
        }
        // Batch keystrokes, including IME edits. Closing the page or quitting flushes pending changes.
        noteWrite?.cancel()
        let job = DispatchWorkItem { [weak self] in self?.saveEngine() }
        noteWrite = job
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: job)
    }
    private func sendError(_ message: String) {
        guard webReady else { return }
        web.callAsyncJavaScript("window.showToast(message)", arguments: ["message": message],
                               in: nil, in: .page, completionHandler: nil)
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
        reviewDirty = true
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
        case "toggleOrb":
            toggleOrb()
        case "ready":
            webReady = true
            refresh(force: true)
        case "theme":
            if let theme = payload["value"] as? String { setTheme(theme) }
        case "task":
            if let value = payload["value"] as? [String: String],
               let id = value["id"], let title = value["title"], !id.isEmpty, !title.isEmpty {
                selectedTask = (String(id.prefix(128)), String(title.prefix(60)))
            } else { selectedTask = nil }
        case "review":
            openReview()
        case "reviewClosed":
            reviewing = false
            if noteWrite != nil { saveEngine() }
        case "note":
            saveNote(payload["value"])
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
            reviewDirty = true
            finishStage(completion)
        } else if let action {
            pendingNotice = nil
            notice = engine.perform(action, value: value, now: now,
                                    taskID: selectedTask?.id, taskTitle: selectedTask?.title)
        }
        if completion != nil || action != nil { saveEngine() }
        let s = engine.snapshot(now: now)
        setActivity(s.isRunning)
        bar.update(s)
        syncOrb(s)
        toggleItem.title = s.buttonTitle
        if webReady && mainWindow.isVisible && !mainWindow.isMiniaturized && !NSApp.isHidden {
            if reviewing && reviewDirty { publishReview(now: now) }
            if force || lastWebState != s || notice != nil || pendingNotice != nil {
                publish(s, notice: notice ?? pendingNotice)
                pendingNotice = nil
                lastWebState = s
            }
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
        data["focusTitle"] = engine.currentFocusTitle()
        data["orbEnabled"] = preferences.showsOrb
        web.callAsyncJavaScript("window.receiveTimer(state)", arguments: ["state": data],
                               in: nil, in: .page, completionHandler: nil)
    }
    private func publishReview(now: Date) {
        guard let encoded = try? JSONEncoder().encode(engine.review(now: now)),
              let payload = try? JSONSerialization.jsonObject(with: encoded) else { return }
        web.callAsyncJavaScript("window.receiveReview(payload, resetDate)",
                               arguments: ["payload": payload, "resetDate": resetReviewDate],
                               in: nil, in: .page) { [weak self] result in
            if case .failure(let error) = result {
                NSLog("回顾加载失败 %@", error.localizedDescription)
                self?.sendError("每日回顾加载失败，请返回计时器重试")
            }
        }
        reviewDirty = false
        resetReviewDate = false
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
        engine.perform("select", value: "focus", now: Date().addingTimeInterval(-1502))
        engine.perform("toggle", value: nil, now: Date().addingTimeInterval(-1501),
                       taskID: selectedTask?.id, taskTitle: selectedTask?.title)
        refresh()
    }
    func reloadTestArchive() throws {
        if let store { engine = try store.load() }
        reviewDirty = true
        refresh(force: true)
    }
    func testArchive() throws -> ReviewPayload {
        try store!.load().review(now: Date())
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
        #if INTEGRATION
        if CommandLine.arguments.contains("--quiet") {
            if NSApp.isHidden { NSApp.unhideWithoutActivation() }
            if mainWindow.isMiniaturized { mainWindow.deminiaturize(nil) }
            mainWindow.orderBack(nil)
            refresh(force: true)
            return
        }
        #endif
        activateApp()
        if mainWindow.isMiniaturized { mainWindow.deminiaturize(nil) }
        mainWindow.makeKeyAndOrderFront(nil)
        refresh(force: true)
    }
    @objc func showTimer() {
        reviewing = false
        if noteWrite != nil { saveEngine() }
        showMainWindow()
        if webReady { web.evaluateJavaScript("window.closeReview()") }
    }
    @objc func openReview() {
        resetReviewDate = !reviewing
        reviewing = true
        reviewDirty = true
        showMainWindow()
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
        entry(window, "打开主窗口", #selector(showTimer), "1", target: self)
        entry(window, "每日回顾", #selector(openReview), "2", target: self)
        orbWindowItem.target = self
        orbWindowItem.action = #selector(toggleOrb)
        orbWindowItem.keyEquivalent = "3"
        orbWindowItem.keyEquivalentModifierMask = .command
        window.addItem(orbWindowItem)
        entry(window, "最小化", #selector(NSWindow.performMiniaturize(_:)), "m")
        entry(window, "关闭窗口", #selector(NSWindow.performClose(_:)), "w")
        NSApp.mainMenu = root
        NSApp.windowsMenu = window
    }
}
