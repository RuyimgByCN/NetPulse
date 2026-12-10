import AppKit
import CIfSampler
import Darwin
import NetPulseShared
import ServiceManagement

@MainActor
final class LiteAppDelegate: NSObject, NSApplicationDelegate {
    private static let highlightThresholdBytesPerSec: UInt64 = 2 * 1024 * 1024

    private enum Keys {
        static let interfaceMode = "np_lite_interface_mode"
        static let specificInterface = "np_lite_specific_interface"
        static let compactStatusUnits = "np_lite_compact_status_units"
        static let useBitsPerSecond = "np_lite_use_bits_per_sec"
        static let showStatusBarArrows = "np_lite_show_status_bar_arrows"
        static let dimIdleStatusBar = "np_lite_dim_idle_status"
        static let highlightHighTraffic = "np_lite_highlight_high_traffic"
    }

    private var ifSampler: OpaquePointer?
    private var tickTimer: DispatchSourceTimer?
    private var sigtermSource: DispatchSourceSignal?
    private var isPaused = false
    private var isCheckingUpdates = false
    private var latestSnapshot = np_if_snapshot_t()

    private var statusItem: NSStatusItem!
    private var statusView: StatusBarView!

    // MARK: - Preferences

    private var interfaceMode: Int32 {
        get { Int32(UserDefaults.standard.integer(forKey: Keys.interfaceMode)) }
        set {
            UserDefaults.standard.set(Int(newValue), forKey: Keys.interfaceMode)
            applyInterfaceMode()
        }
    }

    private var specificInterfaceName: String {
        get { UserDefaults.standard.string(forKey: Keys.specificInterface) ?? "" }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.specificInterface)
            applyInterfaceMode()
        }
    }

    private var compactStatusUnits: Bool {
        get { UserDefaults.standard.bool(forKey: Keys.compactStatusUnits) }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.compactStatusUnits)
            refreshStatusBarLayoutAndDisplay()
        }
    }

    private var useBitsPerSecond: Bool {
        get { UserDefaults.standard.bool(forKey: Keys.useBitsPerSecond) }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.useBitsPerSecond)
            refreshStatusBarLayoutAndDisplay()
        }
    }

    private var showStatusBarArrows: Bool {
        get { UserDefaults.standard.bool(forKey: Keys.showStatusBarArrows) }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.showStatusBarArrows)
            refreshStatusBarLayoutAndDisplay()
        }
    }

    private var dimIdleStatusBar: Bool {
        get { UserDefaults.standard.bool(forKey: Keys.dimIdleStatusBar) }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.dimIdleStatusBar)
            updateStatusView()
        }
    }

    private var highlightHighTraffic: Bool {
        get {
            if UserDefaults.standard.object(forKey: Keys.highlightHighTraffic) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: Keys.highlightHighTraffic)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.highlightHighTraffic)
            updateStatusView()
        }
    }

    private var highlightThresholdBps: UInt64 {
        highlightHighTraffic ? Self.highlightThresholdBytesPerSec : 0
    }

    private var statusBarWidth: CGFloat {
        StatusBarView.preferredWidth(
            compact: compactStatusUnits,
            useBits: useBitsPerSecond,
            showArrows: showStatusBarArrows
        )
    }

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        terminateExistingInstances()
        ifSampler = np_if_sampler_create()
        applyInterfaceMode()

        setupStatusBar()
        setupWorkspaceNotifications()
        setupSignalHandlers()
        startSampling()

        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) {
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        tickTimer?.cancel()
        tickTimer = nil
        if let sampler = ifSampler {
            np_if_sampler_destroy(sampler)
            ifSampler = nil
        }
    }

    private func setupSignalHandlers() {
        signal(SIGTERM, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        src.setEventHandler {
            NSApplication.shared.terminate(nil)
        }
        src.resume()
        sigtermSource = src
    }

    private func terminateExistingInstances() {
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let targetBundleID = Bundle.main.bundleIdentifier ?? "com.netpulse.lite"

        let existing = NSWorkspace.shared.runningApplications.filter { app in
            guard app.processIdentifier != selfPID else { return false }
            if app.bundleIdentifier == targetBundleID {
                return true
            }
            if app.executableURL?.lastPathComponent == "NetPulseLite" {
                return true
            }
            return false
        }
        guard !existing.isEmpty else { return }

        for app in existing {
            app.terminate()
            kill(app.processIdentifier, SIGTERM)
        }

        for _ in 0..<50 {
            let anyAlive = existing.contains { app in
                if app.isTerminated {
                    return false
                }
                return kill(app.processIdentifier, 0) == 0 || errno != ESRCH
            }
            if !anyAlive {
                return
            }
            usleep(30_000)
        }

        for app in existing {
            if !app.isTerminated {
                app.forceTerminate()
                kill(app.processIdentifier, SIGKILL)
            }
        }
        usleep(200_000)
    }

    private func setupStatusBar() {
        let width = statusBarWidth
        statusItem = NSStatusBar.system.statusItem(withLength: width)
        statusView = StatusBarView(frame: NSRect(x: 0, y: 0, width: width, height: 22))
        statusView.openContextMenuOnLeftClick = true
        statusView.onBuildContextMenu = { [weak self] in
            self?.buildContextMenu() ?? NSMenu()
        }

        if let button = statusItem.button {
            button.title = ""
            button.image = nil
            viewInstall(statusView, in: button)
        }
    }

    private func viewInstall(_ view: StatusBarView, in button: NSStatusBarButton) {
        view.frame = button.bounds
        view.autoresizingMask = [.width, .height]
        button.addSubview(view)
    }

    private func setupWorkspaceNotifications() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
    }

    @objc private func willSleep() {
        if let sampler = ifSampler {
            np_if_sampler_reset_baseline(sampler)
        }
    }

    @objc private func didWake() {
        if let sampler = ifSampler {
            np_if_sampler_reset_baseline(sampler)
        }
    }

    private func startSampling() {
        guard tickTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 0.1, repeating: .seconds(1), leeway: .milliseconds(50))
        timer.setEventHandler { [weak self] in
            self?.performTick()
        }
        timer.resume()
        tickTimer = timer
    }

    private func applyInterfaceMode() {
        guard let sampler = ifSampler else { return }
        let mode = np_iface_mode_t(rawValue: UInt32(max(0, min(2, interfaceMode))))
        specificInterfaceName.withCString { cstr in
            np_if_sampler_set_mode(sampler, mode, cstr)
        }
    }

    private func performTick() {
        guard !isPaused, let sampler = ifSampler else { return }
        var snap = np_if_snapshot_t()
        np_if_sampler_tick(sampler, &snap)
        latestSnapshot = snap
        updateStatusView()
    }

    private func updateStatusView() {
        statusView?.setPaused(isPaused)
        statusView?.update(
            rxBps: latestSnapshot.rx_bps,
            txBps: latestSnapshot.tx_bps,
            compact: compactStatusUnits,
            useBits: useBitsPerSecond,
            dimIdle: dimIdleStatusBar,
            highlightThresholdBps: highlightThresholdBps,
            showArrows: showStatusBarArrows
        )
    }

    private func refreshStatusBarLayoutAndDisplay() {
        let targetWidth = statusBarWidth
        if statusItem != nil && statusItem.length != targetWidth {
            statusItem.length = targetWidth
        }
        updateStatusView()
        statusView?.needsDisplay = true
    }

    private func listInterfaces() -> [(name: String, ipv4: String, isPhysical: Bool, isUp: Bool)] {
        let cap = Int(NP_MAX_IFACES)
        var raw = Array(repeating: np_iface_info_t(), count: cap)
        let count = Int(np_if_sampler_list_interfaces(&raw, UInt32(cap)))
        return raw.prefix(count).map { info in
            (
                name: Formatters.cString(info.name),
                ipv4: Formatters.cString(info.ipv4),
                isPhysical: info.is_physical,
                isUp: info.is_up
            )
        }
    }

    // MARK: - Menu

    private func buildContextMenu() -> NSMenu {
        let menu = NSMenu()

        let ifaceBSD = Formatters.cString(latestSnapshot.active_iface)
        let ip = Formatters.cString(latestSnapshot.active_ip)
        let statusTitle: String
        if isPaused {
            statusTitle = L10n.tr("状态：已暂停", "Status: Paused")
        } else if ifaceBSD.isEmpty && ip.isEmpty {
            statusTitle = L10n.tr("网络：未连接", "Network: Disconnected")
        } else {
            let name = Formatters.interfaceDisplayName(for: ifaceBSD)
            let parts = [name, ifaceBSD, ip].filter { !$0.isEmpty }
            statusTitle = parts.joined(separator: " · ")
        }
        let headerItem = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        menu.addItem(headerItem)

        let pauseTitle = isPaused
            ? L10n.tr("恢复监控", "Resume Monitoring")
            : L10n.tr("暂停监控", "Pause Monitoring")
        let pauseItem = NSMenuItem(title: pauseTitle, action: #selector(togglePauseAction), keyEquivalent: "p")
        pauseItem.target = self
        menu.addItem(pauseItem)

        let copyTitle = ip.isEmpty
            ? L10n.tr("复制本机 IP（无）", "Copy Local IP (None)")
            : L10n.tr("复制本机 IP (\(ip))", "Copy Local IP (\(ip))")
        let copyIPItem = NSMenuItem(title: copyTitle, action: #selector(copyLocalIPAction), keyEquivalent: "")
        copyIPItem.target = self
        copyIPItem.isEnabled = !ip.isEmpty
        menu.addItem(copyIPItem)

        menu.addItem(.separator())

        // Interface mode submenu
        let modeMenu = NSMenu()
        let physItem = NSMenuItem(
            title: L10n.tr("仅物理网卡（防代理翻倍）", "Physical Interfaces Only"),
            action: #selector(selectPhysicalModeAction),
            keyEquivalent: ""
        )
        physItem.target = self
        physItem.state = interfaceMode == 0 ? .on : .off
        modeMenu.addItem(physItem)

        let allItem = NSMenuItem(
            title: L10n.tr("全部非回环网卡", "All Non-Loopback Interfaces"),
            action: #selector(selectAllModeAction),
            keyEquivalent: ""
        )
        allItem.target = self
        allItem.state = interfaceMode == 1 ? .on : .off
        modeMenu.addItem(allItem)

        let ifaces = listInterfaces()
        if !ifaces.isEmpty {
            modeMenu.addItem(.separator())
            for iface in ifaces {
                let suffix = iface.ipv4.isEmpty ? "" : " (\(iface.ipv4))"
                let item = NSMenuItem(
                    title: "\(iface.name)\(suffix)",
                    action: #selector(selectSpecificInterfaceAction(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = iface.name
                item.state = (interfaceMode == 2 && specificInterfaceName == iface.name) ? .on : .off
                modeMenu.addItem(item)
            }
        }

        let modeParent = NSMenuItem(title: L10n.tr("网卡统计模式", "Interface Mode"), action: nil, keyEquivalent: "")
        modeParent.submenu = modeMenu
        menu.addItem(modeParent)

        // Display submenu
        let displayMenu = NSMenu()
        let compactItem = NSMenuItem(
            title: L10n.tr("紧凑单位（K/s、M/s）", "Compact Units (K/s, M/s)"),
            action: #selector(toggleCompactUnitsAction),
            keyEquivalent: ""
        )
        compactItem.target = self
        compactItem.state = compactStatusUnits ? .on : .off
        displayMenu.addItem(compactItem)

        let bitsItem = NSMenuItem(
            title: L10n.tr("使用比特速率（Kbps / Mbps）", "Use Bits/s (Kbps / Mbps)"),
            action: #selector(toggleBitsAction),
            keyEquivalent: ""
        )
        bitsItem.target = self
        bitsItem.state = useBitsPerSecond ? .on : .off
        displayMenu.addItem(bitsItem)

        let arrowsItem = NSMenuItem(
            title: L10n.tr("显示上下行图标（↑ / ↓）", "Show Up/Down Arrows (↑ / ↓)"),
            action: #selector(toggleArrowsAction),
            keyEquivalent: ""
        )
        arrowsItem.target = self
        arrowsItem.state = showStatusBarArrows ? .on : .off
        displayMenu.addItem(arrowsItem)

        let dimItem = NSMenuItem(
            title: L10n.tr("空闲时淡显网速", "Dim When Idle"),
            action: #selector(toggleDimIdleAction),
            keyEquivalent: ""
        )
        dimItem.target = self
        dimItem.state = dimIdleStatusBar ? .on : .off
        displayMenu.addItem(dimItem)

        let highItem = NSMenuItem(
            title: L10n.tr("高流量高亮（> 2 MB/s）", "Highlight High Traffic (> 2 MB/s)"),
            action: #selector(toggleHighlightAction),
            keyEquivalent: ""
        )
        highItem.target = self
        highItem.state = highlightHighTraffic ? .on : .off
        displayMenu.addItem(highItem)

        let displayParent = NSMenuItem(title: L10n.tr("显示选项", "Display"), action: nil, keyEquivalent: "")
        displayParent.submenu = displayMenu
        menu.addItem(displayParent)

        // Language submenu
        let langMenu = NSMenu()
        let sysLangItem = NSMenuItem(
            title: L10n.tr("跟随系统", "Follow System"),
            action: #selector(selectLanguageAction(_:)),
            keyEquivalent: ""
        )
        sysLangItem.target = self
        sysLangItem.representedObject = AppLanguage.system.rawValue
        sysLangItem.state = L10n.current == .system ? .on : .off
        langMenu.addItem(sysLangItem)

        let zhLangItem = NSMenuItem(title: "简体中文", action: #selector(selectLanguageAction(_:)), keyEquivalent: "")
        zhLangItem.target = self
        zhLangItem.representedObject = AppLanguage.zhHans.rawValue
        zhLangItem.state = L10n.current == .zhHans ? .on : .off
        langMenu.addItem(zhLangItem)

        let enLangItem = NSMenuItem(title: "English", action: #selector(selectLanguageAction(_:)), keyEquivalent: "")
        enLangItem.target = self
        enLangItem.representedObject = AppLanguage.en.rawValue
        enLangItem.state = L10n.current == .en ? .on : .off
        langMenu.addItem(enLangItem)

        let langParent = NSMenuItem(title: L10n.tr("界面语言", "Language"), action: nil, keyEquivalent: "")
        langParent.submenu = langMenu
        menu.addItem(langParent)

        let loginItem = NSMenuItem(
            title: L10n.tr("登录时自动启动", "Launch at Login"),
            action: #selector(toggleLaunchAtLoginAction),
            keyEquivalent: ""
        )
        loginItem.target = self
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(loginItem)

        menu.addItem(.separator())

        let versionItem = NSMenuItem(
            title: "NetPulse Lite \(UpdateChecker.displayVersion)",
            action: nil,
            keyEquivalent: ""
        )
        versionItem.isEnabled = false
        menu.addItem(versionItem)

        let updateTitle = isCheckingUpdates
            ? L10n.tr("正在检查更新…", "Checking for Updates…")
            : L10n.tr("检查更新…", "Check for Updates…")
        let updateItem = NSMenuItem(title: updateTitle, action: #selector(checkForUpdatesAction), keyEquivalent: "")
        updateItem.target = self
        updateItem.isEnabled = !isCheckingUpdates
        menu.addItem(updateItem)

        let starItem = NSMenuItem(
            title: L10n.tr("在 GitHub 上点个 Star", "Star on GitHub"),
            action: #selector(openGitHubAction),
            keyEquivalent: ""
        )
        starItem.target = self
        menu.addItem(starItem)

        let quitItem = NSMenuItem(
            title: L10n.tr("退出 NetPulse Lite", "Quit NetPulse Lite"),
            action: #selector(quitAction),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    // MARK: - Actions

    @objc private func togglePauseAction() {
        isPaused.toggle()
        if !isPaused, let sampler = ifSampler {
            np_if_sampler_reset_baseline(sampler)
        }
        updateStatusView()
    }

    @objc private func copyLocalIPAction() {
        let ip = Formatters.cString(latestSnapshot.active_ip)
        guard !ip.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(ip, forType: .string)
    }

    @objc private func selectPhysicalModeAction() { interfaceMode = 0 }
    @objc private func selectAllModeAction() { interfaceMode = 1 }

    @objc private func selectSpecificInterfaceAction(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        UserDefaults.standard.set(name, forKey: Keys.specificInterface)
        UserDefaults.standard.set(2, forKey: Keys.interfaceMode)
        applyInterfaceMode()
    }

    @objc private func toggleCompactUnitsAction() { compactStatusUnits.toggle() }
    @objc private func toggleBitsAction() { useBitsPerSecond.toggle() }
    @objc private func toggleArrowsAction() { showStatusBarArrows.toggle() }
    @objc private func toggleDimIdleAction() { dimIdleStatusBar.toggle() }
    @objc private func toggleHighlightAction() { highlightHighTraffic.toggle() }

    @objc private func selectLanguageAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let lang = AppLanguage(rawValue: raw) else { return }
        L10n.current = lang
        refreshStatusBarLayoutAndDisplay()
    }

    @objc private func toggleLaunchAtLoginAction() {
        let want = SMAppService.mainApp.status != .enabled
        do {
            if want {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = L10n.tr("无法修改开机自启", "Cannot Change Launch at Login")
            alert.informativeText = L10n.tr(
                "请先将 NetPulse Lite.app 移入「应用程序」目录后再开启，或检查系统设置中的登录项权限。\n(\(error.localizedDescription))",
                "Please move NetPulse Lite.app to /Applications first, or check Login Items permission in System Settings.\n(\(error.localizedDescription))"
            )
            alert.runModal()
        }
    }

    @objc private func checkForUpdatesAction() {
        guard !isCheckingUpdates else { return }
        isCheckingUpdates = true
        UpdateChecker.checkLatestRelease { [weak self] result in
            guard let self else { return }
            self.isCheckingUpdates = false
            UpdateChecker.presentResultAlert(result, appName: "NetPulse Lite", window: nil)
        }
    }

    @objc private func openGitHubAction() {
        NSWorkspace.shared.open(UpdateChecker.repoURL)
    }

    @objc private func quitAction() {
        NSApplication.shared.terminate(nil)
    }
}
