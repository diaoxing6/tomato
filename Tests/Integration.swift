// Compiled only by 'bash build.sh integration'. No interaction with the release
// app's data, notification authorization, sound or login preference.
import AppKit
import WebKit

extension AppDelegate {
    func startIntegrationChecks() {
        Task { @MainActor [self] in
            let dir = Bundle.main.bundleURL.deletingLastPathComponent()
            let logFile = dir.appendingPathComponent("checks.log")
            var report = ""
            @MainActor func record(_ text: String) {
                report += text + "\n"
                try? report.write(to: logFile, atomically: true, encoding: .utf8)
            }
            @MainActor func check(_ ok: Bool, _ title: String) throws {
                record((ok ? "PASS " : "FAIL ") + title)
                if !ok { throw NSError(domain: title, code: 1) }
            }
            @MainActor func delay(_ time: Double) async {
                try? await Task.sleep(nanoseconds: UInt64(time * 1e9))
            }
            @MainActor func js(_ command: String) async throws -> String {
                let v = try await web.evaluateJavaScript(command)
                return v as? String ?? ""
            }
            @MainActor func capture(_ name: String) async throws {
                let config = WKSnapshotConfiguration()
                config.snapshotWidth = NSNumber(value: Double(web.bounds.width / (mainWindow.backingScaleFactor)))
                let image = try await web.takeSnapshot(configuration: config)
                let data = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
                try data.write(to: dir.appendingPathComponent(name + ".png"))
            }
            @MainActor func captureView(_ view: NSView, _ name: String) throws {
                if let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: bitmap)
                    try bitmap.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
                }
            }
            @MainActor func statusTime() -> String { bar.item.button?.title.trimmingCharacters(in: .whitespaces) ?? "" }
            @MainActor func menuClick(_ title: String) throws {
                let i = bar.menu.indexOfItem(withTitle: title)
                try check(i >= 0, "菜单项 " + title)
                bar.menu.performActionForItem(at: i)
            }
            record("Starting integration checks")
            defer { NSApp.terminate(nil) }
            do {
                for _ in 0..<60 {
                    if (try? await js("typeof window.receiveTimer")) == "function" { break }
                    await delay(0.15)
                }
                await delay(0.35)
                record("Page \(web.url?.path ?? "nil"), frame \(web.bounds), status frame \(String(describing:bar.item.button?.window?.frame))")
                try await capture("main")
                let display = "document.getElementById('timerDisplay').textContent"
                let initial = try await js(display)
                try check(initial == "25:00" && statusTime() == initial && bar.item.isVisible, "菜单栏和主窗口一致 " + initial)
                try check(bar.item.button?.window != nil, "菜单栏按钮已附加")
                _ = try await js("document.getElementById('toggleTimerBtn').click(); 'ok'")
                await delay(0.22)
                try check(bar.toggle.title == "暂停计时", "从网页开始")
                let priorTime = statusTime()
                let closeMenu = Timer(timeInterval: 1.35, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        if let content = self.bar.menu.item(at: 0)?.view?.window?.contentView {
                            try? captureView(content, "menu")
                        }
                        self.bar.menu.cancelTracking()
                    }
                }
                RunLoop.main.add(closeMenu, forMode: .common)
                bar.menu.popUp(positioning: nil, at: NSPoint(x: 80, y: 30), in: web)
                try check(statusTime() != priorTime, "菜单展开时倒计时 " + statusTime())
                mainWindow.performClose(nil)
                await delay(2.25)
                let afterClose = statusTime()
                try check(!mainWindow.isVisible && bar.item.isVisible && afterClose.hasPrefix("24:"), "关闭后倒计时 " + afterClose)
                try menuClick("暂停计时")
                let paused = statusTime()
                await delay(1.12)
                try check(statusTime() == paused, "菜单栏暂停 " + paused)
                try menuClick("打开主窗口")
                await delay(0.35)
                let text = try await js(display)
                try check(mainWindow.isVisible && text == paused, "重开后时间同步 " + text)
                try menuClick("继续专注")
                NSApp.hide(nil)
                await delay(1.45)
                let hiddenTime = statusTime()
                try check(NSApp.isHidden && hiddenTime != paused && bar.item.isVisible, "⌘H 隐藏后菜单栏 " + hiddenTime)
                try menuClick("暂停计时")
                try menuClick("打开主窗口")
                await delay(0.35)
                let afterHide = try await js(display)
                try check(mainWindow.isVisible && afterHide == statusTime(), "取消隐藏后同步")
                try menuClick("重置计时")
                try menuClick("下一阶段")
                await delay(0.2)
                let next = try await js(display)
                try check(next == "05:00" && next == statusTime(), "跳过专注")
                _ = try await js("document.querySelector('[data-mode=long]').click();'ok'")
                await delay(0.18)
                try check(statusTime() == "15:00", "长休息")
                _ = try await js("document.querySelector('#plusMinBtn').click();'ok'")
                await delay(0.18)
                try check(statusTime() == "20:00", "增加五分钟")
                simulateEnd()
                await delay(0.22)
                let totals = try await js("document.querySelector('#completedCount').textContent + ',' + document.querySelector('#totalMinutes').textContent")
                try check(totals == "1,25" && statusTime() == "05:00", "到时统计、切换并停止 " + totals)
                let task = try await js("""
                    document.querySelector('#taskInput').value='测试 <abc> 任务';
                    document.querySelector('#taskForm').requestSubmit();
                    document.querySelector('.task .check').click();
                    document.querySelector('#activeTaskLabel').textContent + document.querySelector('#taskSummary').textContent
                    """)
                try check(task == "测试 <abc> 任务1 / 3 完成", "添加和勾选 " + task)
                let task2 = try await js("document.querySelector('.task .delete').click();document.querySelector('#taskSummary').textContent")
                try check(task2 == "0 / 2 完成", "删除任务")
                let theme = try await js("document.querySelector('[data-theme-btn=dawn]').click();JSON.parse(localStorage.getItem('focus_space_state_v1')).theme")
                try check(theme == "dawn", "主题保存")
                // Verify the mixer graph while routing its output into a silent gain node.
                let channels = try await js("""
                    window.AudioContext = class extends AudioContext {
                        constructor() { super(); this.silent = this.createGain(); this.silent.gain.value = 0; this.silent.connect(super.destination); }
                        get destination() {return this.silent;}
                    };
                    document.querySelectorAll('[data-sound]').forEach(b=>b.click());
                    Array.from(document.querySelectorAll('[data-sound-slider]'),el=>el.value).join(',')
                    """)
                try check(channels == "45,45,45", "混音器三个声道 " + channels)
                let muted = try await js("document.querySelector('#muteAllBtn').click(); Array.from(document.querySelectorAll('[data-sound-slider]'),el=>el.value).join(',')")
                try check(muted == "0,0,0", "全部静音")
                mainWindow.setContentSize(NSSize(width: 760, height: 565))
                await delay(2.8)
                try await capture("small")
                let fit = try await js("""
                    [innerWidth, innerHeight, document.body.scrollWidth, document.body.scrollHeight,
                    document.querySelector('#taskList').clientHeight,document.querySelector('#taskList').scrollHeight].join(',')
                    """)
                record("布局 " + fit)
                showPreferences()
                await delay(0.45)
                if let prefs = NSApp.windows.first(where: { $0.title == "设置" }) {
                    try captureView(prefs.contentView!, "settings")
                    try check(prefs.contentView!.subviews.filter { $0 is NSSwitch }.count == 3, "设置开关")
                    prefs.close()
                } else { try check(false, "设置窗口") }
                record("ALL PASSED")
            } catch { record("ERROR \(error)") }
        }
    }
}
