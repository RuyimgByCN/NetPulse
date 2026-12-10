import AppKit
import NetPulseShared

@MainActor
final class PreferencesWindowController: NSWindowController, NSWindowDelegate {
    private let bridge = NetCoreBridge.shared
    var onClose: (() -> Void)?
    private var isCheckingUpdates = false

    private let launchAtLoginCheck = NSButton(
        checkboxWithTitle: L10n.tr("登录 macOS 时自动启动 NetPulse", "Launch NetPulse at macOS login"),
        target: nil,
        action: nil
    )
    private let showMenuBarCheck = NSButton(
        checkboxWithTitle: L10n.tr("显示顶部菜单栏网速", "Show speed in menu bar"),
        target: nil,
        action: nil
    )
    private let showStatusBarArrowsCheck = NSButton(
        checkboxWithTitle: L10n.tr("显示状态栏上下行图标（↑ / ↓）", "Show menu bar up/down arrows (↑ / ↓)"),
        target: nil,
        action: nil
    )
    private let showFloatingCheck = NSButton(
        checkboxWithTitle: L10n.tr("显示桌面悬浮窗网速（点击显示应用列表，可拖动）", "Show floating speed window (draggable, click for app list)"),
        target: nil,
        action: nil
    )
    private let showFloatingArrowsCheck = NSButton(
        checkboxWithTitle: L10n.tr("显示悬浮窗上下行图标（↑ / ↓）", "Show floating window up/down arrows (↑ / ↓)"),
        target: nil,
        action: nil
    )
    private let compactUnitCheck = NSButton(
        checkboxWithTitle: L10n.tr("使用紧凑速率单位（K/s、M/s 或 Kb、Mb）", "Use compact speed units (K/s, M/s or Kb, Mb)"),
        target: nil,
        action: nil
    )
    private let bitsUnitCheck = NSButton(
        checkboxWithTitle: L10n.tr("使用比特速率单位（Kbps / Mbps）", "Use bits per second (Kbps / Mbps)"),
        target: nil,
        action: nil
    )
    private let dimIdleCheck = NSButton(
        checkboxWithTitle: L10n.tr("空闲时淡显网速", "Dim speed display when idle"),
        target: nil,
        action: nil
    )
    private let highlightCheck = NSButton(
        checkboxWithTitle: L10n.tr("高流量高亮网速（阈值 MB/s）:", "Highlight high traffic (threshold MB/s):"),
        target: nil,
        action: nil
    )
    private let highlightThresholdField = NSTextField()
    private let appTrackingCheck = NSButton(
        checkboxWithTitle: L10n.tr("启用 App 数据用量追踪（实时监控各应用流量）", "Enable per-app traffic tracking"),
        target: nil,
        action: nil
    )
    private let privacyHiddenCheck = NSButton(
        checkboxWithTitle: L10n.tr("默认隐藏面板中的 IP 与出口信息", "Hide IP and exit info in popover by default"),
        target: nil,
        action: nil
    )
    private let languagePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let ifaceModePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let specificIfacePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let proxyTokensField = NSTextField()
    private let dailyQuotaField = NSTextField()
    private let monthlyQuotaField = NSTextField()
    private let retentionPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private lazy var checkUpdateBtn: NSButton = {
        let btn = NSButton(
            title: L10n.tr("检查更新", "Check for Updates"),
            target: self,
            action: #selector(checkForUpdates)
        )
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.bezelStyle = .rounded
        btn.imagePosition = .imageLeading
        if let updateImg = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            btn.image = updateImg.withSymbolConfiguration(cfg)
        }
        return btn
    }()

    convenience init() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 730),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = L10n.tr("NetPulse 偏好设置", "NetPulse Preferences")
        win.center()
        self.init(window: win)
        win.delegate = self
        setupUI()
        loadValues()
    }

    func windowWillClose(_ notification: Notification) {
        saveTextFields()
        onClose?()
    }

    private func setupUI() {
        guard let root = window?.contentView else { return }

        launchAtLoginCheck.translatesAutoresizingMaskIntoConstraints = false
        launchAtLoginCheck.target = self
        launchAtLoginCheck.action = #selector(launchAtLoginToggled)

        showMenuBarCheck.translatesAutoresizingMaskIntoConstraints = false
        showMenuBarCheck.target = self
        showMenuBarCheck.action = #selector(showMenuBarToggled)

        showStatusBarArrowsCheck.translatesAutoresizingMaskIntoConstraints = false
        showStatusBarArrowsCheck.target = self
        showStatusBarArrowsCheck.action = #selector(showStatusBarArrowsToggled)

        showFloatingCheck.translatesAutoresizingMaskIntoConstraints = false
        showFloatingCheck.target = self
        showFloatingCheck.action = #selector(showFloatingToggled)

        showFloatingArrowsCheck.translatesAutoresizingMaskIntoConstraints = false
        showFloatingArrowsCheck.target = self
        showFloatingArrowsCheck.action = #selector(showFloatingArrowsToggled)

        compactUnitCheck.translatesAutoresizingMaskIntoConstraints = false
        compactUnitCheck.target = self
        compactUnitCheck.action = #selector(compactUnitsToggled)

        bitsUnitCheck.translatesAutoresizingMaskIntoConstraints = false
        bitsUnitCheck.target = self
        bitsUnitCheck.action = #selector(bitsUnitToggled)

        dimIdleCheck.translatesAutoresizingMaskIntoConstraints = false
        dimIdleCheck.target = self
        dimIdleCheck.action = #selector(dimIdleToggled)

        highlightCheck.translatesAutoresizingMaskIntoConstraints = false
        highlightCheck.target = self
        highlightCheck.action = #selector(highlightToggled)

        highlightThresholdField.translatesAutoresizingMaskIntoConstraints = false
        highlightThresholdField.controlSize = .small
        highlightThresholdField.alignment = .right
        highlightThresholdField.target = self
        highlightThresholdField.action = #selector(textFieldsSubmitted)

        appTrackingCheck.translatesAutoresizingMaskIntoConstraints = false
        appTrackingCheck.target = self
        appTrackingCheck.action = #selector(appTrackingToggled)

        privacyHiddenCheck.translatesAutoresizingMaskIntoConstraints = false
        privacyHiddenCheck.target = self
        privacyHiddenCheck.action = #selector(privacyHiddenToggled)

        let languageTitle = NSTextField(labelWithString: L10n.tr("界面语言:", "Language:"))
        languageTitle.translatesAutoresizingMaskIntoConstraints = false
        languageTitle.font = .systemFont(ofSize: 12.5, weight: .medium)

        languagePopup.translatesAutoresizingMaskIntoConstraints = false
        languagePopup.addItems(withTitles: [
            L10n.tr("跟随系统", "Follow System"),
            "简体中文",
            "English"
        ])
        languagePopup.target = self
        languagePopup.action = #selector(languageChanged)

        let ifaceTitle = NSTextField(labelWithString: L10n.tr("全局网速统计网卡:", "Global Speed Interface:"))
        ifaceTitle.translatesAutoresizingMaskIntoConstraints = false
        ifaceTitle.font = .systemFont(ofSize: 12.5, weight: .medium)

        ifaceModePopup.translatesAutoresizingMaskIntoConstraints = false
        ifaceModePopup.addItems(withTitles: [
            L10n.tr("仅物理网卡（推荐，防代理/TUN 翻倍）", "Physical Only (Recommended)"),
            L10n.tr("全部非回环网卡", "All Non-Loopback Interfaces"),
            L10n.tr("指定单个网卡", "Specific Interface")
        ])
        ifaceModePopup.target = self
        ifaceModePopup.action = #selector(ifaceModeChanged)

        specificIfacePopup.translatesAutoresizingMaskIntoConstraints = false
        specificIfacePopup.target = self
        specificIfacePopup.action = #selector(specificIfaceChanged)

        let proxyTitle = NSTextField(wrappingLabelWithString: L10n.tr(
            "自定义代理内核进程名（逗号分隔，也可在面板中右键应用一键标记）:",
            "Custom proxy process names (comma-separated, or right-click an app row):"
        ))
        proxyTitle.translatesAutoresizingMaskIntoConstraints = false
        proxyTitle.font = .systemFont(ofSize: 12.5, weight: .medium)

        proxyTokensField.translatesAutoresizingMaskIntoConstraints = false
        proxyTokensField.placeholderString = L10n.tr(
            "例如: clash, mihomo, custom-tunnel",
            "e.g. clash, mihomo, custom-tunnel"
        )
        proxyTokensField.target = self
        proxyTokensField.action = #selector(textFieldsSubmitted)

        let proxyHint = NSTextField(wrappingLabelWithString: L10n.tr(
            "内置已自动识别: verge-mihomo, clash, mihomo, surge, sing-box, v2ray, xray, stash, shadowsocks, trojan, hysteria, zerotier-one, tailscaled, wireguard, openvpn 等。",
            "Built-in detection includes: verge-mihomo, clash, mihomo, surge, sing-box, v2ray, xray, stash, shadowsocks, trojan, hysteria, zerotier-one, tailscaled, wireguard, openvpn, etc."
        ))
        proxyHint.translatesAutoresizingMaskIntoConstraints = false
        proxyHint.font = .systemFont(ofSize: 11)
        proxyHint.textColor = .secondaryLabelColor

        let quotaTitle = NSTextField(wrappingLabelWithString: L10n.tr(
            "流量配额提醒（物理网卡，填 0 表示关闭，达到 80% / 100% 时发送系统通知）:",
            "Data quota alerts (physical interfaces, 0 to disable, notifies at 80% / 100%):"
        ))
        quotaTitle.translatesAutoresizingMaskIntoConstraints = false
        quotaTitle.font = .systemFont(ofSize: 12.5, weight: .medium)

        let dailyLabel = NSTextField(labelWithString: L10n.tr("每日上限 (GB):", "Daily Limit (GB):"))
        dailyLabel.translatesAutoresizingMaskIntoConstraints = false
        dailyLabel.font = .systemFont(ofSize: 12)

        dailyQuotaField.translatesAutoresizingMaskIntoConstraints = false
        dailyQuotaField.controlSize = .small
        dailyQuotaField.alignment = .right
        dailyQuotaField.target = self
        dailyQuotaField.action = #selector(textFieldsSubmitted)

        let monthlyLabel = NSTextField(labelWithString: L10n.tr("每月上限 (GB):", "Monthly Limit (GB):"))
        monthlyLabel.translatesAutoresizingMaskIntoConstraints = false
        monthlyLabel.font = .systemFont(ofSize: 12)

        monthlyQuotaField.translatesAutoresizingMaskIntoConstraints = false
        monthlyQuotaField.controlSize = .small
        monthlyQuotaField.alignment = .right
        monthlyQuotaField.target = self
        monthlyQuotaField.action = #selector(textFieldsSubmitted)

        let retentionTitle = NSTextField(labelWithString: L10n.tr("历史数据保留周期:", "History Retention:"))
        retentionTitle.translatesAutoresizingMaskIntoConstraints = false
        retentionTitle.font = .systemFont(ofSize: 12.5, weight: .medium)

        retentionPopup.translatesAutoresizingMaskIntoConstraints = false
        retentionPopup.addItems(withTitles: [
            L10n.tr("30 天", "30 Days"),
            L10n.tr("90 天", "90 Days"),
            L10n.tr("365 天", "365 Days")
        ])
        retentionPopup.target = self
        retentionPopup.action = #selector(retentionChanged)

        let showDBBtn = NSButton(
            title: L10n.tr("在 Finder 中显示数据库", "Show Database in Finder"),
            target: self,
            action: #selector(revealDB)
        )
        showDBBtn.translatesAutoresizingMaskIntoConstraints = false
        showDBBtn.bezelStyle = .rounded

        let clearDBBtn = NSButton(
            title: L10n.tr("清空历史数据", "Clear History"),
            target: self,
            action: #selector(clearHistory)
        )
        clearDBBtn.translatesAutoresizingMaskIntoConstraints = false
        clearDBBtn.bezelStyle = .rounded

        let footerSep = NSBox()
        footerSep.translatesAutoresizingMaskIntoConstraints = false
        footerSep.boxType = .separator

        let versionText = "NetPulse \(UpdateChecker.displayVersion)"
        let repoLabel = NSTextField(labelWithString: versionText)
        repoLabel.translatesAutoresizingMaskIntoConstraints = false
        repoLabel.font = .systemFont(ofSize: 11.5)
        repoLabel.textColor = .secondaryLabelColor
        if let build = UpdateChecker.currentBuild {
            repoLabel.toolTip = "\(versionText) (Build \(build))"
        }

        checkUpdateBtn.setContentCompressionResistancePriority(.required, for: .horizontal)

        let starBtn = NSButton(
            title: L10n.tr("点个 Star", "Star on GitHub"),
            target: self,
            action: #selector(openGitHubStar)
        )
        starBtn.translatesAutoresizingMaskIntoConstraints = false
        starBtn.bezelStyle = .rounded
        starBtn.imagePosition = .imageLeading
        starBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
        if let starImg = NSImage(systemSymbolName: "star.fill", accessibilityDescription: nil) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
            starBtn.image = starImg.withSymbolConfiguration(cfg)
            starBtn.contentTintColor = .systemOrange
        }

        for v in [
            launchAtLoginCheck, showMenuBarCheck, showStatusBarArrowsCheck,
            showFloatingCheck, showFloatingArrowsCheck,
            compactUnitCheck, bitsUnitCheck, dimIdleCheck,
            highlightCheck, highlightThresholdField, appTrackingCheck, privacyHiddenCheck,
            languageTitle, languagePopup,
            ifaceTitle, ifaceModePopup, specificIfacePopup,
            proxyTitle, proxyTokensField, proxyHint,
            quotaTitle, dailyLabel, dailyQuotaField, monthlyLabel, monthlyQuotaField,
            retentionTitle, retentionPopup, showDBBtn, clearDBBtn,
            footerSep, repoLabel, checkUpdateBtn, starBtn
        ] {
            root.addSubview(v)
        }

        NSLayoutConstraint.activate([
            launchAtLoginCheck.topAnchor.constraint(equalTo: root.topAnchor, constant: 18),
            launchAtLoginCheck.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),

            showMenuBarCheck.topAnchor.constraint(equalTo: launchAtLoginCheck.bottomAnchor, constant: 8),
            showMenuBarCheck.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),

            showStatusBarArrowsCheck.topAnchor.constraint(equalTo: showMenuBarCheck.bottomAnchor, constant: 8),
            showStatusBarArrowsCheck.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),

            showFloatingCheck.topAnchor.constraint(equalTo: showStatusBarArrowsCheck.bottomAnchor, constant: 8),
            showFloatingCheck.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),

            showFloatingArrowsCheck.topAnchor.constraint(equalTo: showFloatingCheck.bottomAnchor, constant: 8),
            showFloatingArrowsCheck.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),

            compactUnitCheck.topAnchor.constraint(equalTo: showFloatingArrowsCheck.bottomAnchor, constant: 8),
            compactUnitCheck.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),

            bitsUnitCheck.topAnchor.constraint(equalTo: compactUnitCheck.bottomAnchor, constant: 8),
            bitsUnitCheck.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),

            dimIdleCheck.topAnchor.constraint(equalTo: bitsUnitCheck.bottomAnchor, constant: 8),
            dimIdleCheck.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),

            highlightCheck.topAnchor.constraint(equalTo: dimIdleCheck.bottomAnchor, constant: 8),
            highlightCheck.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),

            highlightThresholdField.centerYAnchor.constraint(equalTo: highlightCheck.centerYAnchor),
            highlightThresholdField.leadingAnchor.constraint(equalTo: highlightCheck.trailingAnchor, constant: 8),
            highlightThresholdField.widthAnchor.constraint(equalToConstant: 56),

            appTrackingCheck.topAnchor.constraint(equalTo: highlightCheck.bottomAnchor, constant: 8),
            appTrackingCheck.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),

            privacyHiddenCheck.topAnchor.constraint(equalTo: appTrackingCheck.bottomAnchor, constant: 8),
            privacyHiddenCheck.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),

            languageTitle.topAnchor.constraint(equalTo: privacyHiddenCheck.bottomAnchor, constant: 14),
            languageTitle.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),

            languagePopup.centerYAnchor.constraint(equalTo: languageTitle.centerYAnchor),
            languagePopup.leadingAnchor.constraint(equalTo: languageTitle.trailingAnchor, constant: 10),
            languagePopup.widthAnchor.constraint(equalToConstant: 150),

            ifaceTitle.topAnchor.constraint(equalTo: languageTitle.bottomAnchor, constant: 14),
            ifaceTitle.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),

            ifaceModePopup.topAnchor.constraint(equalTo: ifaceTitle.bottomAnchor, constant: 6),
            ifaceModePopup.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            ifaceModePopup.widthAnchor.constraint(equalToConstant: 290),

            specificIfacePopup.centerYAnchor.constraint(equalTo: ifaceModePopup.centerYAnchor),
            specificIfacePopup.leadingAnchor.constraint(equalTo: ifaceModePopup.trailingAnchor, constant: 10),
            specificIfacePopup.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            proxyTitle.topAnchor.constraint(equalTo: ifaceModePopup.bottomAnchor, constant: 14),
            proxyTitle.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            proxyTitle.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            proxyTokensField.topAnchor.constraint(equalTo: proxyTitle.bottomAnchor, constant: 6),
            proxyTokensField.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            proxyTokensField.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            proxyHint.topAnchor.constraint(equalTo: proxyTokensField.bottomAnchor, constant: 6),
            proxyHint.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            proxyHint.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            quotaTitle.topAnchor.constraint(equalTo: proxyHint.bottomAnchor, constant: 14),
            quotaTitle.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            quotaTitle.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            dailyLabel.topAnchor.constraint(equalTo: quotaTitle.bottomAnchor, constant: 8),
            dailyLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),

            dailyQuotaField.centerYAnchor.constraint(equalTo: dailyLabel.centerYAnchor),
            dailyQuotaField.leadingAnchor.constraint(equalTo: dailyLabel.trailingAnchor, constant: 6),
            dailyQuotaField.widthAnchor.constraint(equalToConstant: 64),

            monthlyLabel.centerYAnchor.constraint(equalTo: dailyLabel.centerYAnchor),
            monthlyLabel.leadingAnchor.constraint(equalTo: dailyQuotaField.trailingAnchor, constant: 22),

            monthlyQuotaField.centerYAnchor.constraint(equalTo: dailyLabel.centerYAnchor),
            monthlyQuotaField.leadingAnchor.constraint(equalTo: monthlyLabel.trailingAnchor, constant: 6),
            monthlyQuotaField.widthAnchor.constraint(equalToConstant: 64),

            retentionTitle.topAnchor.constraint(equalTo: dailyLabel.bottomAnchor, constant: 16),
            retentionTitle.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),

            retentionPopup.centerYAnchor.constraint(equalTo: retentionTitle.centerYAnchor),
            retentionPopup.leadingAnchor.constraint(equalTo: retentionTitle.trailingAnchor, constant: 10),
            retentionPopup.widthAnchor.constraint(equalToConstant: 120),

            showDBBtn.topAnchor.constraint(equalTo: retentionTitle.bottomAnchor, constant: 16),
            showDBBtn.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),

            clearDBBtn.centerYAnchor.constraint(equalTo: showDBBtn.centerYAnchor),
            clearDBBtn.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            footerSep.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            footerSep.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            footerSep.bottomAnchor.constraint(equalTo: starBtn.topAnchor, constant: -12),

            repoLabel.centerYAnchor.constraint(equalTo: starBtn.centerYAnchor),
            repoLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            repoLabel.trailingAnchor.constraint(lessThanOrEqualTo: checkUpdateBtn.leadingAnchor, constant: -12),

            checkUpdateBtn.centerYAnchor.constraint(equalTo: starBtn.centerYAnchor),
            checkUpdateBtn.trailingAnchor.constraint(equalTo: starBtn.leadingAnchor, constant: -8),

            starBtn.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            starBtn.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14)
        ])
    }

    func reloadDisplayToggles() {
        showMenuBarCheck.state = bridge.showMenuBarSpeed ? .on : .off
        showStatusBarArrowsCheck.state = bridge.showStatusBarArrows ? .on : .off
        showFloatingCheck.state = bridge.showFloatingWindow ? .on : .off
        showFloatingArrowsCheck.state = bridge.showFloatingArrows ? .on : .off
    }

    private func loadValues() {
        launchAtLoginCheck.state = bridge.launchAtLoginEnabled ? .on : .off
        reloadDisplayToggles()
        compactUnitCheck.state = bridge.compactStatusUnits ? .on : .off
        bitsUnitCheck.state = bridge.useBitsPerSecond ? .on : .off
        dimIdleCheck.state = bridge.dimIdleStatusBar ? .on : .off
        highlightCheck.state = bridge.highlightHighTraffic ? .on : .off
        highlightThresholdField.stringValue = String(format: "%.1f", bridge.highlightThresholdMBps)
        highlightThresholdField.isEnabled = bridge.highlightHighTraffic
        appTrackingCheck.state = bridge.appTrackingEnabled ? .on : .off
        privacyHiddenCheck.state = bridge.isPrivacyHidden ? .on : .off

        switch bridge.appLanguage {
        case .system: languagePopup.selectItem(at: 0)
        case .zhHans: languagePopup.selectItem(at: 1)
        case .en: languagePopup.selectItem(at: 2)
        }

        let modeIdx = max(0, min(2, Int(bridge.interfaceMode)))
        ifaceModePopup.selectItem(at: modeIdx)

        specificIfacePopup.removeAllItems()
        let ifaces = bridge.listInterfaces()
        for iface in ifaces {
            let suffix = iface.ipv4.isEmpty ? "" : " (\(iface.ipv4))"
            specificIfacePopup.addItem(withTitle: "\(iface.name)\(suffix)")
            specificIfacePopup.lastItem?.representedObject = iface.name
        }
        let savedSpecific = bridge.specificInterfaceName
        if let idx = ifaces.firstIndex(where: { $0.name == savedSpecific }) {
            specificIfacePopup.selectItem(at: idx)
        }
        specificIfacePopup.isEnabled = (modeIdx == 2)

        proxyTokensField.stringValue = bridge.customProxyTokens
        dailyQuotaField.stringValue = bridge.dailyQuotaGB > 0 ? String(format: "%.1f", bridge.dailyQuotaGB) : "0"
        monthlyQuotaField.stringValue = bridge.monthlyQuotaGB > 0 ? String(format: "%.1f", bridge.monthlyQuotaGB) : "0"

        switch bridge.retentionDays {
        case 30: retentionPopup.selectItem(at: 0)
        case 365: retentionPopup.selectItem(at: 2)
        default: retentionPopup.selectItem(at: 1)
        }
    }

    @objc private func launchAtLoginToggled() {
        let want = launchAtLoginCheck.state == .on
        do {
            try bridge.setLaunchAtLogin(want)
        } catch {
            launchAtLoginCheck.state = bridge.launchAtLoginEnabled ? .on : .off
            let alert = NSAlert()
            alert.messageText = L10n.tr("无法修改开机自启", "Cannot Change Launch at Login")
            alert.informativeText = L10n.tr(
                "请先将 NetPulse.app 移入「应用程序」目录后再开启，或检查系统设置中的登录项权限。\n(\(error.localizedDescription))",
                "Please move NetPulse.app to /Applications first, or check Login Items permission in System Settings.\n(\(error.localizedDescription))"
            )
            alert.runModal()
        }
    }

    @objc private func showMenuBarToggled() {
        let want = (showMenuBarCheck.state == .on)
        if !want && !bridge.showFloatingWindow {
            let alert = NSAlert()
            alert.messageText = L10n.tr("至少需要保留一种网速显示方式", "At Least One Display Mode Required")
            alert.informativeText = L10n.tr(
                "顶部菜单栏与桌面悬浮窗不能同时关闭，否则将无法从桌面打开主面板或偏好设置。",
                "Menu bar and floating window cannot both be turned off."
            )
            alert.addButton(withTitle: L10n.tr("开启悬浮窗并关闭菜单栏", "Enable Floating Window & Hide Menu Bar"))
            alert.addButton(withTitle: L10n.tr("取消", "Cancel"))
            if alert.runModal() == .alertFirstButtonReturn {
                bridge.showFloatingWindow = true
                bridge.showMenuBarSpeed = false
                reloadDisplayToggles()
            } else {
                showMenuBarCheck.state = .on
            }
            return
        }
        bridge.showMenuBarSpeed = want
    }

    @objc private func showStatusBarArrowsToggled() {
        bridge.showStatusBarArrows = (showStatusBarArrowsCheck.state == .on)
    }

    @objc private func showFloatingToggled() {
        let want = (showFloatingCheck.state == .on)
        if !want && !bridge.showMenuBarSpeed {
            let alert = NSAlert()
            alert.messageText = L10n.tr("至少需要保留一种网速显示方式", "At Least One Display Mode Required")
            alert.informativeText = L10n.tr(
                "顶部菜单栏与桌面悬浮窗不能同时关闭，否则将无法从桌面打开主面板或偏好设置。",
                "Menu bar and floating window cannot both be turned off."
            )
            alert.addButton(withTitle: L10n.tr("开启菜单栏并关闭悬浮窗", "Enable Menu Bar & Hide Floating Window"))
            alert.addButton(withTitle: L10n.tr("取消", "Cancel"))
            if alert.runModal() == .alertFirstButtonReturn {
                bridge.showMenuBarSpeed = true
                bridge.showFloatingWindow = false
                reloadDisplayToggles()
            } else {
                showFloatingCheck.state = .on
            }
            return
        }
        bridge.showFloatingWindow = want
    }

    @objc private func showFloatingArrowsToggled() {
        bridge.showFloatingArrows = (showFloatingArrowsCheck.state == .on)
    }

    @objc private func compactUnitsToggled() { bridge.compactStatusUnits = (compactUnitCheck.state == .on) }
    @objc private func bitsUnitToggled() { bridge.useBitsPerSecond = (bitsUnitCheck.state == .on) }
    @objc private func dimIdleToggled() { bridge.dimIdleStatusBar = (dimIdleCheck.state == .on) }

    @objc private func highlightToggled() {
        bridge.highlightHighTraffic = (highlightCheck.state == .on)
        highlightThresholdField.isEnabled = bridge.highlightHighTraffic
    }

    @objc private func appTrackingToggled() { bridge.appTrackingEnabled = (appTrackingCheck.state == .on) }
    @objc private func privacyHiddenToggled() { bridge.isPrivacyHidden = (privacyHiddenCheck.state == .on) }

    @objc private func languageChanged() {
        saveTextFields()
        switch languagePopup.indexOfSelectedItem {
        case 1: bridge.appLanguage = .zhHans
        case 2: bridge.appLanguage = .en
        default: bridge.appLanguage = .system
        }
    }

    @objc private func ifaceModeChanged() {
        let idx = ifaceModePopup.indexOfSelectedItem
        bridge.interfaceMode = Int32(idx)
        specificIfacePopup.isEnabled = (idx == 2)
        if idx == 2, let name = specificIfacePopup.selectedItem?.representedObject as? String {
            bridge.specificInterfaceName = name
        }
    }

    @objc private func specificIfaceChanged() {
        if let name = specificIfacePopup.selectedItem?.representedObject as? String {
            bridge.specificInterfaceName = name
        }
    }

    @objc private func textFieldsSubmitted() {
        saveTextFields()
    }

    private func saveTextFields() {
        let val = proxyTokensField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if val != bridge.customProxyTokens {
            bridge.customProxyTokens = val
        }
        if let threshold = Double(highlightThresholdField.stringValue), threshold > 0 {
            bridge.highlightThresholdMBps = threshold
        }
        if let d = Double(dailyQuotaField.stringValue) {
            bridge.dailyQuotaGB = max(0, d)
        }
        if let m = Double(monthlyQuotaField.stringValue) {
            bridge.monthlyQuotaGB = max(0, m)
        }
    }

    @objc private func retentionChanged() {
        switch retentionPopup.indexOfSelectedItem {
        case 0: bridge.retentionDays = 30
        case 2: bridge.retentionDays = 365
        default: bridge.retentionDays = 90
        }
    }

    @objc private func revealDB() {
        NSWorkspace.shared.activateFileViewerSelecting([bridge.dbURL])
    }

    @objc private func clearHistory() {
        let alert = NSAlert()
        alert.messageText = L10n.tr("确认清空所有历史流量记录？", "Clear All Traffic History?")
        alert.informativeText = L10n.tr(
            "该操作不可撤销，会删除 SQLite 数据库中的全部历史记录。",
            "This cannot be undone and will delete all historical records from the SQLite database."
        )
        alert.alertStyle = .warning
        alert.addButton(withTitle: L10n.tr("清空", "Clear"))
        alert.addButton(withTitle: L10n.tr("取消", "Cancel"))
        if alert.runModal() == .alertFirstButtonReturn {
            _ = bridge.clearHistory()
        }
    }

    @objc private func checkForUpdates() {
        guard !isCheckingUpdates else { return }
        isCheckingUpdates = true
        checkUpdateBtn.isEnabled = false
        checkUpdateBtn.title = L10n.tr("检查中…", "Checking…")

        UpdateChecker.checkLatestRelease { [weak self] result in
            guard let self else { return }
            self.isCheckingUpdates = false
            self.checkUpdateBtn.isEnabled = true
            self.checkUpdateBtn.title = L10n.tr("检查更新", "Check for Updates")
            guard self.window?.isVisible == true else { return }
            UpdateChecker.presentResultAlert(result, appName: "NetPulse", window: self.window)
        }
    }

    @objc private func openGitHubStar() {
        NSWorkspace.shared.open(UpdateChecker.repoURL)
    }
}
