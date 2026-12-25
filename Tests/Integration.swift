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
            @MainActor func capture(_ name: String, headerOnly: Bool = false) async throws {
                let config = WKSnapshotConfiguration()
                if headerOnly { config.rect = NSRect(x: 0, y: 0, width: web.bounds.width, height: 82) }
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
            @MainActor func clickOrbSwitch() async throws {
                _ = try await js("document.querySelector('#showOrbBtn').click(); 'ok'")
                await delay(0.24)
            }
            @MainActor func checkOrbSwitch(_ enabled: Bool, _ title: String) async throws {
                let value = try await js("""
                    document.querySelector('#showOrbBtn[role=switch]:enabled')?.getAttribute('aria-checked')
                    """)
                let command = enabled ? "关闭悬浮球" : "开启悬浮球"
                let shortcut = NSApp.windowsMenu?.item(withTitle: command)
                try check(value == String(enabled) && preferences.showsOrb == enabled
                          && orb.isVisible == enabled && bar.orbItem.title == command
                          && shortcut?.keyEquivalent == "3" && shortcut?.keyEquivalentModifierMask == .command,
                          title)
            }
            // Send the pointer sequence only to the test panel's hit-tested view.
            @MainActor func orbClick(_ action: OrbAction, drag: NSPoint = .zero) throws {
                let face = orb.face
                face.layoutSubtreeIfNeeded()
                let hit = OrbLayout.hitRect(action, in: face.bounds)
                let local = NSPoint(x: hit.midX, y: hit.midY)
                guard let panel = face.window, let receiver = face.hitTest(local),
                      action == .open || receiver is NSButton else {
                    throw NSError(domain: "找不到悬浮球按键 \(action)", code: 1)
                }
                let start = panel.convertPoint(toScreen: face.convert(local, to: nil))
                let end = NSPoint(x: start.x + drag.x, y: start.y + drag.y)
                @MainActor func event(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent {
                    NSEvent.mouseEvent(with: type, location: panel.convertPoint(fromScreen: point),
                        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
                }
                receiver.mouseDown(with: event(.leftMouseDown, at: start))
                if drag != .zero { receiver.mouseDragged(with: event(.leftMouseDragged, at: end)) }
                receiver.mouseUp(with: event(.leftMouseUp, at: end))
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
                let display = "document.getElementById('timerDisplay').textContent"
                let initial = try await js(display)
                try check(initial == "25:00" && statusTime() == initial && bar.item.isVisible, "菜单栏和主窗口一致 " + initial)
                try check(bar.item.button?.window != nil, "菜单栏按钮已附加")
                if let index = CommandLine.arguments.firstIndex(of: "--check-saved-orb") {
                    let expected = CommandLine.arguments.dropFirst(index + 1).first
                    try check(expected == "on" || expected == "off", "检查保存的 on 或 off 偏好")
                    let enabled = expected == "on"
                    try await checkOrbSwitch(enabled, "重启后恢复开关 \(enabled)")
                    try check(mainWindow.isVisible, "重启后主窗口正常显示")
                    if enabled {
                        try await clickOrbSwitch()
                        try await checkOrbSwitch(false, "关闭并保存开关")
                    }
                    record("ALL PASSED")
                    return
                }
                try await checkOrbSwitch(false, "未设置时悬浮球默认关闭")
                try await capture("main")
                try await capture("header-off", headerOnly: true)
                try await clickOrbSwitch()
                try await checkOrbSwitch(true, "从主界面开启，设置与两处菜单同步")
                try check(mainWindow.isVisible && !mainWindow.isMiniaturized && orb.frame.width == 120,
                          "主窗口与标准悬浮球同时显示")
                try await capture("main-enabled")
                try await capture("header-on", headerOnly: true)
                _ = try await js("document.getElementById('toggleTimerBtn').click(); 'ok'")
                await delay(0.22)
                try check(bar.toggle.title == "暂停计时" && orb.face.snapshot?.isRunning == true, "从网页开始，悬浮球同步")
                let quiet = CommandLine.arguments.contains("--quiet")
                let priorTime = statusTime()
                try await clickOrbSwitch()
                try await checkOrbSwitch(false, "主界面关闭悬浮球")
                try check(mainWindow.isVisible && bar.toggle.title == "暂停计时", "关球不影响窗口和计时")
                mainWindow.miniaturize(nil)
                await delay(1.15)
                try check(mainWindow.isMiniaturized && !orb.isVisible && statusTime() != priorTime,
                          "关球后最小化不再弹出，时间继续走")
                showMainWindow()
                await delay(0.85)
                try await checkOrbSwitch(false, "还原主窗口保持关闭")
                NSApp.hide(nil)
                await delay(0.55)
                try check(NSApp.isHidden && !orb.isVisible, "关球后 ⌘H 隐藏不弹出")
                try menuClick("开启悬浮球")
                await delay(0.2)
                try check(NSApp.isHidden && orb.isVisible && orb.face.window?.occlusionState.contains(.visible) == true,
                          "⌘H 隐藏时单独开启悬浮球")
                try menuClick("关闭悬浮球")
                try check(NSApp.isHidden && !orb.isVisible, "⌘H 隐藏时单独关闭悬浮球")
                showMainWindow()
                await delay(0.35)
                mainWindow.performClose(nil)
                await delay(0.2)
                try check(!mainWindow.isVisible && !orb.isVisible, "关球后关闭主窗口不弹出")
                try menuClick("开启悬浮球")
                try check(!mainWindow.isVisible && orb.isVisible, "从菜单栏开启不弹出主窗口")
                try menuClick("关闭悬浮球")
                try check(!mainWindow.isVisible && !orb.isVisible, "从菜单栏关闭不弹出主窗口")
                showMainWindow()
                await delay(0.3)
                try await checkOrbSwitch(false, "重开窗口后同步菜单栏选择")
                try await clickOrbSwitch()
                try await checkOrbSwitch(true, "计时中打开悬浮球")
                try captureView(orb.face, "orb-focus")
                try check(orb.face.window?.isKeyWindow == false && orb.face.window?.level == .floating,
                          "置顶且不抢键盘焦点")
                let original = orb.frame
                await delay(1.05)
                try orbClick(.toggle)
                let frozen = statusTime()
                await delay(1.10)
                let frozenWeb = try await js(display)
                try check(orb.isVisible && mainWindow.isVisible && orb.face.snapshot?.paused == true
                          && frozen == statusTime() && frozen == orb.face.snapshot?.displayTime
                          && frozenWeb == frozen && bar.toggle.title == "继续专注", "悬浮球暂停，主窗口和菜单栏同步")
                try orbClick(.toggle)
                try check(bar.toggle.title == "暂停计时" && orb.face.snapshot?.isRunning == true, "悬浮球继续专注")
                mainWindow.performClose(nil)
                try orbClick(.skip)
                try check(orb.face.snapshot?.mode == "short" && statusTime() == "05:00"
                          && bar.toggle.title == "开始休息" && orb.face.snapshot?.completedSessions == 0
                          && orb.face.snapshot?.totalFocusMinutes == 0, "悬浮球跳过专注，短休息待开始，不增加统计")
                try orbClick(.toggle)
                try check(orb.face.snapshot?.isRunning == true && bar.toggle.title == "暂停计时", "悬浮球开始休息")
                await delay(1.09)
                try orbClick(.toggle)
                try check(orb.face.snapshot?.paused == true && bar.toggle.title == "继续休息", "悬浮球暂停休息")
                try orbClick(.toggle)
                try check(orb.face.snapshot?.isRunning == true, "悬浮球继续休息")
                try orbClick(.skip)
                try check(statusTime() == "25:00" && bar.toggle.title == "开始专注"
                          && !mainWindow.isVisible && orb.isVisible, "从休息切回专注，保留悬浮球")
                try orbClick(.toggle)
                try check(orb.face.snapshot?.isRunning == true && orb.face.window?.isKeyWindow == false,
                          "悬浮球开始专注，不抢焦点")
                let divider = NSPoint(x: original.midX, y: original.midY + OrbLayout.controls.midY)
                orb.face.begin(at: NSPoint(x: divider.x - 1, y: divider.y))
                orb.face.end(at: NSPoint(x: divider.x + 1, y: divider.y))
                try check(orb.face.snapshot?.mode == "focus" && orb.face.snapshot?.isRunning == true
                          && !mainWindow.isVisible, "跨按键松手不触发动作")
                try orbClick(.skip, drag: NSPoint(x: -32, y: 20))
                try check(orb.frame == original.offsetBy(dx: -32, dy: 20)
                          && orb.face.snapshot?.mode == "focus" && orb.isVisible, "拖动切换键不跳过")
                try orbClick(.toggle, drag: NSPoint(x: 32, y: -20))
                try check(orb.frame == original && orb.face.snapshot?.isRunning == true
                          && !mainWindow.isVisible, "拖动暂停键不暂停")
                let start = NSPoint(x: original.midX, y: original.midY)
                let to = NSPoint(x: start.x - 146, y: start.y + 58)
                orb.face.begin(at: start)
                orb.face.move(to: to)
                orb.face.end(at: to)
                let dropped = orb.frame
                try check(dropped.minX == original.minX - 146 && dropped.minY == original.minY + 58
                          && orb.isVisible && !mainWindow.isVisible, "拖动不打开主窗口")
                orb.face.begin(at: to)
                orb.face.end(at: NSPoint(x: to.x + 1, y: to.y - 1))
                await delay(0.2)
                try check(orb.isVisible && mainWindow.isVisible && orb.frame == dropped, "单击小球返回且保留悬浮球")
                try await clickOrbSwitch()
                try await clickOrbSwitch()
                try check(orb.isVisible && orb.frame == dropped && mainWindow.isVisible, "重新开启保留拖动位置")
                mainWindow.miniaturize(nil)
                await delay(0.85)
                try check(mainWindow.isMiniaturized && orb.isVisible && orb.frame == dropped, "最小化显示，位置恢复")
                try check(orb.face.snapshot?.displayTime == statusTime(), "最小化悬浮球与菜单栏同步")
                try orbClick(.toggle)
                try check(mainWindow.isMiniaturized && orb.isVisible && orb.face.snapshot?.isRunning == false,
                          "最小化时悬浮球可暂停")
                try orbClick(.toggle)
                _ = orb.face.accessibilityPerformPress()
                await delay(0.85)
                try check(!mainWindow.isMiniaturized && mainWindow.isVisible && orb.isVisible, "从最小化状态恢复后仍显示")
                if !quiet {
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
                }
                _ = try await js("document.querySelector('#openReviewBtn').click(); 'ok'")
                await delay(0.33)
                let inline = try await js("document.querySelector('#reviewTimer').textContent")
                try check(orb.isVisible && inline.contains(statusTime()), "回顾时悬浮球正常显示 " + inline)
                try await capture("running-review")
                _ = try await js("document.querySelector('.review-back').click();'ok'")
                await delay(0.12)
                mainWindow.performClose(nil)
                await delay(2.25)
                let afterClose = statusTime()
                try check(!mainWindow.isVisible && bar.item.isVisible && afterClose.hasPrefix("24:"), "关闭后倒计时 " + afterClose)
                try check(orb.isVisible && orb.face.snapshot?.displayTime == afterClose, "关闭后悬浮球显示且计时同步")
                try menuClick("暂停计时")
                let paused = statusTime()
                await delay(1.12)
                try check(statusTime() == paused, "菜单栏暂停 " + paused)
                try check(orb.face.snapshot?.paused == true, "悬浮球暂停状态")
                try captureView(orb.face, "orb-paused")
                try menuClick("打开主窗口")
                await delay(0.35)
                let text = try await js(display)
                try check(mainWindow.isVisible && orb.isVisible && text == paused, "重开后时间同步 " + text)
                try menuClick("继续专注")
                NSApp.hide(nil)
                await delay(1.45)
                let hiddenTime = statusTime()
                try check(NSApp.isHidden && hiddenTime != paused && bar.item.isVisible, "⌘H 隐藏后菜单栏 " + hiddenTime)
                try check(orb.isVisible && orb.face.snapshot?.displayTime == hiddenTime, "⌘H 隐藏后悬浮球同步")
                try check(orb.face.window?.occlusionState.contains(.visible) == true, "隐藏状态悬浮球实际可见")
                try orbClick(.toggle)
                try check(NSApp.isHidden && orb.isVisible && bar.toggle.title == "继续专注", "⌘H 隐藏时悬浮球可暂停")
                try orbClick(.open)
                await delay(0.35)
                let afterHide = try await js(display)
                try check(mainWindow.isVisible && orb.isVisible && afterHide == statusTime(), "取消隐藏后同步")
                try menuClick("重置计时")
                try menuClick("下一阶段")
                await delay(0.2)
                let next = try await js(display)
                try check(next == "05:00" && next == statusTime(), "跳过专注")
                try check(mainWindow.isVisible && orb.isVisible && orb.face.snapshot?.mode == "short", "放松图标与倒计时")
                try captureView(orb.face, "orb-break")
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
                let stored = try testArchive()
                let day = stored.today
                try check(stored.days[day]?.entries.first?.taskID == "t1", "记录前端传入的任务")
                try menuClick("每日回顾")
                await delay(0.3)
                try await capture("native-review")
                let showing = try await js("document.querySelector('.review-records').textContent")
                try check(showing.contains("整理今天的核心待办事项") && showing.contains("25 分钟"), "今日任务汇总")
                let dates = try await js("String(document.querySelectorAll('.review-week [data-day]').length)")
                try check(dates == "7", "近七日")
                let verifyNote = try await js("""
                    document.querySelector('#reviewNote').value='复盘：今天测试一下 <b>字面值</b>';
                    document.querySelector('#reviewNote').dispatchEvent(new Event('input'));
                    document.querySelector('.review-week').children[5].click();
                    document.querySelector('#reviewNote').value
                    """)
                try check(verifyNote.isEmpty, "日期间笔记互不串用")
                await delay(0.42)
                let updated = try testArchive()
                try check(updated.days[day]?.note == "复盘：今天测试一下 <b>字面值</b>", "复盘自动保存到独立文件")
                try reloadTestArchive()
                let restoredNote = try await js("document.querySelector('.review-today').click();document.querySelector('#reviewNote').value")
                try check(restoredNote == updated.days[day]?.note, "今天按钮和磁盘读取")
                let rows = try await js("""
                    document.querySelector('[data-review-mode=time]').click();
                    document.querySelector('.review-time')?.textContent || ''
                    """)
                try check(rows.contains("–"), "时间明细 " + rows)
                let dateAfterPrev = try await js("""
                    document.querySelector('.review-prev-month').click();
                    document.querySelector('.review-calendar button').click();
                    document.querySelector('.review-calendar button[aria-pressed=true]').dataset.day
                    """)
                try check(dateAfterPrev < day && dateAfterPrev.hasSuffix("-01"), "翻月和选日 " + dateAfterPrev)
                _ = try await js("document.querySelector('.review-today').click(); 'ok'")
                simulateEnd()
                await delay(0.25)
                let completionCheck = try await js("document.querySelector('#reviewNote').value+'|'+document.querySelector('.review-stats').textContent")
                try check(completionCheck.hasPrefix("复盘：今天测试一下 <b>字面值</b>|2 个番茄"), "计时结束时回顾页更新并保留复盘")
                try menuClick("打开主窗口")
                await delay(0.25)
                let returned = try await js("String(document.querySelector('#reviewPage').hidden)")
                try check(returned == "true", "从菜单切回计时器")
                let task = try await js("""
                    document.querySelector('#taskInput').value='测试 <abc> 任务';
                    document.querySelector('#taskForm').requestSubmit();
                    document.querySelector('.task .check').click();
                    document.querySelector('#activeTaskLabel').textContent + document.querySelector('#taskSummary').textContent
                    """)
                try check(task == "测试 <abc> 任务1 / 3 完成", "添加和勾选 " + task)
                let task2 = try await js("document.querySelector('.task .delete').click();document.querySelector('#taskSummary').textContent")
                try check(task2 == "0 / 2 完成", "删除任务")
                _ = try await js("document.querySelector('#todayStats').click();'ok'")
                await delay(0.15)
                let opened = try await js("String(!document.querySelector('#reviewPage').hidden)")
                try check(opened == "true", "底部统计入口")
                let example = """
                    const fixture = {today:'2024-03-01',days:{
                    '2024-02-26':{sessions:3,minutes:75,note:'',entries:[]},
                    '2024-02-27':{sessions:5,minutes:125,note:'',entries:[]},
                    '2024-02-28':{sessions:3,minutes:75,note:'',entries:[]},
                    '2024-02-29':{sessions:2,minutes:50,note:'闰日',entries:[]},
                    '2024-03-01':{sessions:6,minutes:150,note:'明天上午先完成方案，再整理阅读笔记。',entries:
                    [['a','撰写项目方案','09:00','09:25'],['a','撰写项目方案','09:30','09:55'],
                     ['a','撰写项目方案','10:00','10:25'],['b','阅读与摘记','10:30','10:55'],
                     ['b','阅读与摘记','13:20','13:45'],['c','整理本周计划','14:00','14:25']]
                    .map(([taskID,title,start,end])=>({taskID,title,minutes:25,start:'2024-03-01 '+start,end:'2024-03-01 '+end}))}}};
                    window.renderReview(fixture, true);
                    document.getElementById('toast').hidden=true;
                    String(document.querySelectorAll('.review-row').length)
                    """
                let grouped = try await js(example)
                try check(grouped == "3", "6 轮按任务聚合为 3 行")
                await delay(0.28)
                try await capture("task-breakdown")
                let timeRows = try await js("document.querySelector('[data-review-mode=time]').click();String(document.querySelectorAll('.review-row').length)")
                try check(timeRows == "6", "按时间展开 6 轮")
                try await capture("timeline")
                let future = try await js("String(document.querySelectorAll('.review-calendar button:disabled').length)")
                try check(future == "30", "禁止选择将来日期")
                let leap = try await js("""
                    document.querySelector('.review-prev-month').click();
                    document.querySelector('.review-calendar button:last-child').click();
                    document.querySelector('#reviewNote').value+'|'+document.querySelector('.review-records').textContent
                    """)
                try check(leap.hasPrefix("闰日|仅有当日汇总"), "闰月及旧版数据不补造明细")
                try await capture("legacy")
                let mixed = try await js("""
                    fixture.days[fixture.today].entries.pop();
                    fixture.days[fixture.today].entries[0].title='<img src=x onerror=alert(1)>';
                    fixture.days[fixture.today].entries[0].taskID='unique';
                    fixture.days[fixture.today].entries[1].title='长任务'.repeat(20);
                    fixture.days[fixture.today].entries[1].taskID='long';
                    window.renderReview(fixture,true);
                    document.querySelector('.review-legacy').textContent+'|'+String(!document.querySelector('.review-records img'))
                    """)
                try check(mixed.contains("25 分钟|true"), "新旧混合统计和任务文本转义")
                _ = try await js("document.querySelector('.review-back').click();'ok'")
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
                let switchVisible = try await js("""
                    String(document.querySelector('#showOrbBtn').innerText.includes('悬浮球')
                           && document.querySelector('.orb-track').getBoundingClientRect().width >= 30
                           && document.querySelector('.brand').getBoundingClientRect().right
                              < document.querySelector('#showOrbBtn').getBoundingClientRect().left)
                    """)
                try check(fit.hasPrefix("760,565,760,") && switchVisible == "true", "小窗口保留文字与开关 " + fit)
                try await checkOrbSwitch(true, "浅色主题保留开关状态")
                _ = try await js("document.querySelector('#openReviewBtn').click();'ok'")
                await delay(0.25)
                let noHorizontalScroll = try await js("""
                    window.renderReview(fixture,true);
                    [innerWidth,innerHeight,document.body.scrollWidth,document.body.scrollHeight].join(',')
                    """)
                try check(noHorizontalScroll.hasPrefix("760,565,760,"), "小窗口尺寸 " + noHorizontalScroll)
                try await capture("review-small")
                do {
                    preferences.show()
                    await delay(0.45)
                    if let prefs = NSApp.windows.first(where: { $0.title == "设置" }) {
                        try captureView(prefs.contentView!, "settings")
                        try check(prefs.contentView!.subviews.filter { $0 is NSSwitch }.count == 4, "设置开关")
                        let controls = prefs.contentView!.subviews
                        let enabled = controls.first { $0.identifier?.rawValue == "orbEnabled" } as! NSSwitch
                        let sizes = controls.first { $0.identifier?.rawValue == "orbSize" } as! NSSegmentedControl
                        let restore = controls.first { $0.identifier?.rawValue == "orbResetPosition" } as! NSButton
                        mainWindow.performClose(nil)
                        try check(orb.isVisible && enabled.state == .on, "设置开关与主界面一致")
                        for (i, diameter) in [96, 152, 120].enumerated() {
                            sizes.selectedSegment = [0, 2, 1][i]
                            sizes.sendAction(sizes.action, to: sizes.target)
                            try check(orb.frame.width == CGFloat(diameter) && orb.face.bounds.width == CGFloat(diameter),
                                      "悬浮球大小 " + String(diameter))
                            try orbClick(.toggle)
                            try check(orb.face.snapshot?.isRunning == true, "开始键 " + String(diameter))
                            try captureView(orb.face, "orb-" + String(diameter))
                            let currentMode = orb.face.snapshot?.mode
                            try orbClick(.skip)
                            try check(orb.face.snapshot?.mode != currentMode && orb.face.snapshot?.isRunning == false
                                      && orb.isVisible && !mainWindow.isVisible, "切换键 " + String(diameter))
                        }
                        restore.sendAction(restore.action, to: restore.target)
                        try check(orb.frame == original, "恢复初始位置")
                        enabled.state = .off
                        enabled.sendAction(enabled.action, to: enabled.target)
                        try check(!orb.isVisible && !mainWindow.isVisible, "主窗口关闭时通过设置关球")
                        showTimer()
                        await delay(0.2)
                        let isTimer = try await js("String(document.querySelector('#reviewPage').hidden)")
                        try check(isTimer == "true", "从每日回顾返回计时器")
                        try await checkOrbSwitch(false, "主窗口重开后同步设置选择")
                        enabled.state = .on
                        enabled.sendAction(enabled.action, to: enabled.target)
                        await delay(0.2)
                        try await checkOrbSwitch(true, "设置开启时主界面同步")
                        try await clickOrbSwitch()
                        try await checkOrbSwitch(false, "主界面再次关闭")
                        try check(enabled.state == .off, "设置窗口同步关闭")
                        let windowMenu = NSApp.windowsMenu!
                        let index = windowMenu.indexOfItem(withTitle: "开启悬浮球")
                        windowMenu.performActionForItem(at: index)
                        await delay(0.24)
                        try await checkOrbSwitch(true, "⌘3 对应的窗口菜单命令开启")
                        try check(enabled.state == .on && mainWindow.isVisible, "快捷键同步设置，保留主窗口")
                        windowMenu.performActionForItem(at: index)
                        await delay(0.24)
                        try await checkOrbSwitch(false, "再次执行 ⌘3 对应命令关闭")
                        try menuClick("开启悬浮球")
                        await delay(0.2)
                        try await checkOrbSwitch(true, "菜单栏开启，主界面同步")
                        prefs.close()
                    } else { try check(false, "设置窗口") }
                }
                record("ALL PASSED")
            } catch { record("ERROR \(error)") }
        }
    }
}
