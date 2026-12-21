import AppKit
import ServiceManagement
import UserNotifications

@MainActor
final class Preferences: NSObject {
    private var window: NSWindow?
    private let chime = NSSwitch()
    private let banners = NSSwitch()
    private let login = NSSwitch()
    private let bannerHint = NSTextField(labelWithString: "")
    private let loginHint = NSTextField(labelWithString: "")
    private let defaults = UserDefaults.standard
    private var permissionCheck: Task<Void, Never>?
    private let bannerHelp = "主窗口隐藏时也能收到结束提醒。"
    private let bannerDenied = "请在“系统设置 → 通知 → 专注拾光”中允许通知。"

    func show() {
        if window == nil { window = makeWindow() }
        window?.makeKeyAndOrderFront(nil)
        syncIfOpen()
    }

    func syncIfOpen() {
        guard window?.isVisible == true else { return }
        chime.state = defaults.bool(forKey: "finishChime") ? .on : .off
        syncLogin()
        guard banners.isEnabled else { return }
        banners.state = defaults.bool(forKey: "showBanners") ? .on : .off
        permissionCheck?.cancel()
        permissionCheck = Task { [weak self] in
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            guard !Task.isCancelled, let self else { return }
            if settings.authorizationStatus == .denied {
                self.banners.state = .off
                self.bannerHint.stringValue = self.bannerDenied
            } else {
                self.bannerHint.stringValue = self.bannerHelp
            }
        }
    }

    private func makeWindow() -> NSWindow {
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 448, height: 286),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = "设置"
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        let view = panel.contentView!
        let group = NSBox(frame: NSRect(x: 18, y: 66, width: 412, height: 204))
        group.boxType = .custom
        group.titlePosition = .noTitle
        group.fillColor = .controlBackgroundColor
        group.borderColor = .separatorColor
        group.borderWidth = 0.5
        group.cornerRadius = 12
        view.addSubview(group)

        func row(_ y: CGFloat, _ symbol: String, _ color: NSColor, _ title: String,
                 _ hint: NSTextField, _ control: NSSwitch, _ action: Selector) {
            let image = NSImageView(frame: NSRect(x: 34, y: y - 12, width: 24, height: 24))
            image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 16, weight: .medium))
            image.contentTintColor = color
            view.addSubview(image)
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 13, weight: .medium)
            label.frame = NSRect(x: 67, y: y, width: 302, height: 20)
            view.addSubview(label)
            hint.font = .systemFont(ofSize: 11.5)
            hint.textColor = .secondaryLabelColor
            hint.frame = NSRect(x: 67, y: y - 21, width: 302, height: 19)
            view.addSubview(hint)
            control.setAccessibilityLabel(title)
            control.target = self
            control.action = action
            control.sizeToFit()
            control.setFrameOrigin(NSPoint(x: 412 - control.frame.width, y: y - control.frame.height / 2))
            view.addSubview(control)
        }
        row(236, "speaker.wave.2.fill", .systemBlue, "结束时播放提示音",
            NSTextField(labelWithString: "每次专注或休息结束时播放一声短音。"), chime, #selector(toggleChime))
        bannerHint.stringValue = bannerHelp
        row(168, "bell.fill", .systemOrange, "结束时显示系统通知",
            bannerHint, banners, #selector(toggleBanners))
        row(100, "power", .systemGreen, "登录时自动启动",
            loginHint, login, #selector(toggleLogin))
        for y in [134, 202] {
            let divider = NSBox()
            divider.boxType = .separator
            divider.frame = NSRect(x: 69, y: y, width: 344, height: 1)
            view.addSubview(divider)
        }
        let note = NSTextField(wrappingLabelWithString:
            "关闭主窗口后，倒计时会继续显示在菜单栏。\n按 ⌘Q 退出时，计时会暂停。")
        note.font = .systemFont(ofSize: 12)
        note.textColor = .secondaryLabelColor
        note.alignment = .center
        note.frame = NSRect(x: 18, y: 11, width: 412, height: 40)
        view.addSubview(note)
        panel.center()
        return panel
    }

    @objc private func toggleChime() {
        defaults.set(chime.state == .on, forKey: "finishChime")
    }

    @objc private func toggleBanners() {
        permissionCheck?.cancel()
        guard banners.state == .on else {
            defaults.set(false, forKey: "showBanners")
            bannerHint.stringValue = bannerHelp
            return
        }
        banners.isEnabled = false
        bannerHint.stringValue = "正在请求通知权限…"
        Task {
            defer { banners.isEnabled = true }
            do {
                let allowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
                defaults.set(allowed, forKey: "showBanners")
                banners.state = allowed ? .on : .off
                bannerHint.stringValue = allowed ? bannerHelp : bannerDenied
            } catch {
                defaults.set(false, forKey: "showBanners")
                banners.state = .off
                bannerHint.stringValue = "无法请求通知权限，请检查系统通知设置。"
            }
        }
    }

    private func syncLogin() {
        let state = SMAppService.mainApp.status
        login.state = state == .enabled ? .on : .off
        loginHint.stringValue = state == .requiresApproval
            ? "需要系统批准。打开开关可前往“登录项”设置。"
            : "登录 Mac 时自动打开专注拾光。"
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        let enable = login.state == .on
        do {
            if enable {
                if service.status == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                } else if service.status != .enabled {
                    try service.register()
                }
            } else if service.status == .enabled {
                try service.unregister()
            }
            syncLogin()
        } catch {
            syncLogin()
            if service.status != .requiresApproval {
                loginHint.stringValue = "更改失败，请在“系统设置 → 通用 → 登录项”中检查。"
            }
            NSLog("登录项设置失败 %@", error.localizedDescription)
        }
    }
}
