# 专注拾光 1.0

适用于 Mac 的离线番茄钟，基于 Swift、AppKit 和 WebKit。打包好的应用可以直接打开，不需要另装浏览器、Node.js 或 Swift 开发工具。

## 日常使用

- 双击「专注拾光」，点击「开始专注」。点左上角红色关闭按钮、按 ⌘W 或用 ⌘H 隐藏窗口，倒计时和已开启的环境音都会继续。若系统自动隐藏菜单栏，把指针移到屏幕上沿即可查看。
- 点击菜单栏时间可查看当前阶段和今日统计，也可以暂停、继续、重置、切换阶段或打开主窗口。点击 Dock 中的应用图标也能返回主窗口。
- 默认专注 25 分钟，短休息 5 分钟，长休息 15 分钟。每完成 4 次专注进入长休息，下一阶段等你点击后开始。只有自然结束的专注才计入当天统计。
- 暂停后可用 −5m、+5m 调整本轮时长，范围为 5 至 90 分钟。调整时长或切换阶段会清空当前进度。
- 计时期间 Mac 休眠也计入经过时间。若休眠时已到点，会在唤醒时结算一次，按原截止日期归档。按 ⌘Q 正常退出会暂停并保存当前进度。
- 点击环境音图标可开关该声道，也可拖动滑块混合三种环境音。每次启动默认为静音。
- 点击任务文字设为当前目标，点击方框标记完成。首次打开会有两条示例任务，可以直接删除。
- 从菜单栏打开「设置…」可调整提示音、系统通知和登录时自动启动。默认只开提示音。通知需要允许系统授权，登录项可能需要在系统设置中确认。开启自动启动前，建议将应用放到你打算长期使用的位置。

| 应用在前台时 | 快捷键 |
| --- | --- |
| 开始、暂停或继续 | ⌘ Return |
| 打开主窗口 | ⌘ 1 |
| 重置计时 | ⇧ ⌘ R |
| 下一阶段 | ⇧ ⌘ N |
| 设置 | ⌘ , |
| 关闭窗口 | ⌘ W |
| 退出并暂停 | ⌘ Q |

## 数据

统计、进度和设置保存在应用的 UserDefaults 中，清单和主题保存在本应用的 WebKit 本地存储中。应用标识为 `local.shiguang.tomato`。更新时保留此标识，并尽量在原位置替换应用。浏览器中原 HTML 的数据与本应用独立。程序不请求远程网页或字体。

## 修改与构建

在含有 `build.sh` 的目录打开终端。构建需要带有 macOS 13 或更新版 SDK 的 Apple Command Line Tools，建议 Swift 6 工具链。脚本会按本机架构编译并进行本地签名，未做 Apple 公证。

```sh
bash build.sh test
bash build.sh
open build/专注拾光.app
```

构建前先退出旧版。更改界面时请修改 Web 文件夹里的源码，然后重新构建，直接编辑 .app 包会破坏签名。

- `Sources/TimerEngine.swift` 实现计时、暂停、阶段切换和每日统计。运行时以截止时间为准。
- `Sources/AppDelegate.swift` 管理窗口、主菜单、提醒、状态保存和 Swift 与网页的通信。
- `Sources/MenuBar.swift` 实现顶部菜单栏按钮和下拉菜单。
- `Sources/Preferences.swift` 实现设置窗口和系统权限交互。
- `Web/index.html`、`styles.css`、`app.js` 分别负责主界面结构、主题样式、交互和白噪音。网页只在应用中接收倒计时状态。
- `Assets/AppIcon.icns` 为程序图标。需要重绘时执行 `swift Tools/MakeIcon.swift`。
- `Tests/TimerEngineTests.swift` 覆盖计时核心。界面集成测试可依次执行 `bash build.sh integration` 和 `open -W build/TomatoChecks.app`，约十秒后查看 `build/checks.log`。测试版会打开并隐藏自己的窗口，使用临时网页存储和独立的应用标识，不更改正式版数据。

## 扩展约定

界面通过 `window.webkit.messageHandlers.tomato.postMessage({action, value})` 发送操作。计时动作有 toggle、reset、skip、select 和 adjust，select 使用 focus、short 或 long，adjust 使用 -5 或 5。Swift 回传 `window.receiveTimer(state)`。增加快捷键或其他入口时，让它调用同一个计时核心即可。
