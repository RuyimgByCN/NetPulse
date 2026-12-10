import AppKit
import CIfSampler
import CNetCore
import Darwin
import NetPulseShared

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let bridge = NetCoreBridge.shared

    private var statusItem: NSStatusItem?
    private var statusView: StatusBarView?

    private var popover: NSPopover?
    private var popoverVC: PopoverViewController?
    private var floatingWC: FloatingSpeedWindowController?
    private var floatingPopover: NSPopover?
    private var floatingAppListVC: FloatingAppListViewController?
    private var historyWC: HistoryWindowController?
    private var prefsWC: PreferencesWindowController?
    private var sigtermSource: DispatchSourceSignal?
    private var popoverReleaseWorkItem: DispatchWorkItem?
    private var floatingPopoverReleaseWorkItem: DispatchWorkItem?
    private var lastFloatingPopoverClosedAt: TimeInterval = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        terminateExistingInstances()
        if !bridge.showMenuBarSpeed && !bridge.showFloatingWindow {
            bridge.showMenuBarSpeed = true
        }
        syncDisplayVisibility()
        setupWorkspaceNotifications()

        bridge.onInterfaceTick = { [weak self] snap in
            guard let self else { return }
            self.updateSpeedViews(with: snap)
            if self.popover?.isShown == true {
                self.popoverVC?.updateInterfaceSnapshot(snap)
            }
            if self.floatingPopover?.isShown == true {
                self.floatingAppListVC?.updateInterfaceSnapshot(snap)
            }
        }
        bridge.onPreferencesChanged = { [weak self] in
            guard let self else { return }
            self.syncDisplayVisibility()
            self.prefsWC?.reloadDisplayToggles()
            if self.popover?.isShown == true {
                self.popoverVC?.updateInterfaceSnapshot(self.bridge.latestSnapshot)
                self.popoverVC?.reloadUsageAndApps()
            }
            if self.floatingPopover?.isShown == true {
                self.floatingAppListVC?.updateInterfaceSnapshot(self.bridge.latestSnapshot)
                self.floatingAppListVC?.reloadApps()
            }
        }
        bridge.onPauseStateChanged = { [weak self] paused in
            guard let self else { return }
            self.statusView?.setPaused(paused)
            self.floatingWC?.setPaused(paused)
            if self.popover?.isShown == true {
                self.popoverVC?.updatePauseButtonAppearance()
                self.popoverVC?.updateInterfaceSnapshot(self.bridge.latestSnapshot)
            }
            if self.floatingPopover?.isShown == true {
                self.floatingAppListVC?.updatePauseButtonAppearance()
                self.floatingAppListVC?.updateInterfaceSnapshot(self.bridge.latestSnapshot)
            }
        }
        bridge.onLanguageChanged = { [weak self] in
            self?.handleLanguageChanged()
        }
        bridge.start()
        setupSignalHandlers()

        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) {
            malloc_zone_pressure_relief(nil, 0)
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

    func applicationWillTerminate(_ notification: Notification) {
        bridge.shutdown()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if bridge.showMenuBarSpeed && statusItem != nil {
            if popover?.isShown != true {
                togglePopover()
            }
        } else if bridge.showFloatingWindow, let wc = floatingWC {
            wc.showFloating()
            if floatingPopover?.isShown != true {
                toggleFloatingAppList()
            }
        } else {
            openPreferencesWindow()
        }
        return true
    }

    private func terminateExistingInstances() {
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let targetBundleID = Bundle.main.bundleIdentifier ?? "com.netpulse.monitor"

        let existing = NSWorkspace.shared.runningApplications.filter { app in
            guard app.processIdentifier != selfPID else { return false }
            if app.bundleIdentifier == targetBundleID {
                return true
            }
            if app.executableURL?.lastPathComponent == "NetPulse" {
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

    private var statusBarWidth: CGFloat {
        StatusBarView.preferredWidth(
            compact: bridge.compactStatusUnits,
            useBits: bridge.useBitsPerSecond,
            showArrows: bridge.showStatusBarArrows
        )
    }

    private func updateSpeedViews(with snap: np_if_snapshot_t) {
        statusView?.update(
            rxBps: snap.rx_bps,
            txBps: snap.tx_bps,
            compact: bridge.compactStatusUnits,
            useBits: bridge.useBitsPerSecond,
            dimIdle: bridge.dimIdleStatusBar,
            highlightThresholdBps: bridge.highlightThresholdBps,
            showArrows: bridge.showStatusBarArrows
        )
        floatingWC?.update(
            rxBps: snap.rx_bps,
            txBps: snap.tx_bps,
            compact: bridge.compactStatusUnits,
            useBits: bridge.useBitsPerSecond,
            dimIdle: bridge.dimIdleStatusBar,
            highlightThresholdBps: bridge.highlightThresholdBps,
            showArrows: bridge.showFloatingArrows
        )
    }

    private func syncDisplayVisibility() {
        if bridge.showMenuBarSpeed {
            if statusItem == nil {
                setupStatusBar()
                statusView?.setPaused(bridge.isPaused)
                updateSpeedViews(with: bridge.latestSnapshot)
            } else if let item = statusItem, item.length != statusBarWidth {
                item.length = statusBarWidth
                statusView?.needsDisplay = true
            }
        } else if let item = statusItem {
            popoverReleaseWorkItem?.cancel()
            popoverReleaseWorkItem = nil
            if popover?.isShown == true {
                popover?.performClose(nil)
            }
            popover?.contentViewController = nil
            popover = nil
            popoverVC = nil
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
            statusView = nil
        }

        if bridge.showFloatingWindow {
            if floatingWC == nil {
                let wc = FloatingSpeedWindowController()
                wc.onLeftClick = { [weak self] in
                    self?.toggleFloatingAppList()
                }
                wc.onBuildContextMenu = { [weak self] in
                    self?.buildContextMenu() ?? NSMenu()
                }
                wc.onDragBegan = { [weak self] in
                    if self?.floatingPopover?.isShown == true {
                        self?.floatingPopover?.performClose(nil)
                    }
                }
                wc.setPaused(bridge.isPaused)
                wc.update(
                    rxBps: bridge.latestSnapshot.rx_bps,
                    txBps: bridge.latestSnapshot.tx_bps,
                    compact: bridge.compactStatusUnits,
                    useBits: bridge.useBitsPerSecond,
                    dimIdle: bridge.dimIdleStatusBar,
                    highlightThresholdBps: bridge.highlightThresholdBps,
                    showArrows: bridge.showFloatingArrows
                )
                floatingWC = wc
                wc.showFloating()
            }
        } else if let wc = floatingWC {
            floatingPopoverReleaseWorkItem?.cancel()
            floatingPopoverReleaseWorkItem = nil
            if floatingPopover?.isShown == true {
                floatingPopover?.performClose(nil)
            }
            floatingPopover?.contentViewController = nil
            floatingPopover = nil
            floatingAppListVC = nil
            wc.close()
            floatingWC = nil
        }
    }

    private func setupStatusBar() {
        let width = statusBarWidth
        let item = NSStatusBar.system.statusItem(withLength: width)
        let view = StatusBarView(frame: NSRect(x: 0, y: 0, width: width, height: 22))
        view.onLeftClick = { [weak self] in
            self?.togglePopover()
        }
        view.onBuildContextMenu = { [weak self] in
            self?.buildContextMenu() ?? NSMenu()
        }

        if let button = item.button {
            button.title = ""
            button.image = nil
            view.frame = button.bounds
            view.autoresizingMask = [.width, .height]
            button.addSubview(view)
        }
        statusItem = item
        statusView = view
    }

    private func setupWorkspaceNotifications() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
    }

    @objc private func willSleep() {
        bridge.handleWillSleep()
    }

    @objc private func didWake() {
        bridge.handleDidWake()
    }

    private func togglePopover() {
        popoverReleaseWorkItem?.cancel()
        popoverReleaseWorkItem = nil

        if let pop = popover, pop.isShown {
            pop.performClose(nil)
            return
        }
        guard let button = statusItem?.button else { return }
        if popover == nil {
            let vc = PopoverViewController()
            vc.onOpenHistory = { [weak self] in
                self?.popover?.performClose(nil)
                self?.openHistoryWindow()
            }
            vc.onOpenPreferences = { [weak self] in
                self?.popover?.performClose(nil)
                self?.openPreferencesWindow()
            }
            vc.onQuit = {
                NSApplication.shared.terminate(nil)
            }
            let pop = NSPopover()
            pop.contentViewController = vc
            pop.behavior = .transient
            pop.animates = true
            pop.delegate = self
            self.popoverVC = vc
            self.popover = pop
        }
        NSApp.activate(ignoringOtherApps: true)
        popover?.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    private func toggleFloatingAppList() {
        floatingPopoverReleaseWorkItem?.cancel()
        floatingPopoverReleaseWorkItem = nil

        if let pop = floatingPopover, pop.isShown {
            pop.performClose(nil)
            return
        }
        if ProcessInfo.processInfo.systemUptime - lastFloatingPopoverClosedAt < 0.25 {
            return
        }
        guard let wc = floatingWC else { return }
        if floatingPopover == nil {
            let vc = FloatingAppListViewController()
            vc.onOpenHistory = { [weak self] in
                self?.floatingPopover?.performClose(nil)
                self?.openHistoryWindow()
            }
            vc.onOpenPreferences = { [weak self] in
                self?.floatingPopover?.performClose(nil)
                self?.openPreferencesWindow()
            }
            vc.onQuit = {
                NSApplication.shared.terminate(nil)
            }
            let pop = NSPopover()
            pop.contentViewController = vc
            pop.behavior = .transient
            pop.animates = true
            pop.delegate = self
            self.floatingAppListVC = vc
            self.floatingPopover = pop
        }
        NSApp.activate(ignoringOtherApps: true)
        floatingPopover?.show(
            relativeTo: wc.anchorView.bounds,
            of: wc.anchorView,
            preferredEdge: wc.preferredPopoverEdge()
        )
    }

    func popoverDidClose(_ notification: Notification) {
        let closed = notification.object as? NSPopover
        if closed === floatingPopover {
            lastFloatingPopoverClosedAt = ProcessInfo.processInfo.systemUptime
            floatingPopoverReleaseWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                if self.floatingPopover?.isShown == true {
                    return
                }
                self.floatingPopover?.contentViewController = nil
                self.floatingPopover = nil
                self.floatingAppListVC = nil
                self.clearIconCacheIfIdle()
                malloc_zone_pressure_relief(nil, 0)
            }
            floatingPopoverReleaseWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: work)
            return
        }

        if closed === popover || closed == nil {
            popoverReleaseWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                if self.popover?.isShown == true {
                    return
                }
                self.popover?.contentViewController = nil
                self.popover = nil
                self.popoverVC = nil
                self.clearIconCacheIfIdle()
                malloc_zone_pressure_relief(nil, 0)
            }
            popoverReleaseWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: work)
        }
    }

    private func clearIconCacheIfIdle() {
        if popover?.isShown != true && floatingPopover?.isShown != true && historyWC == nil {
            AppIconCache.shared.clear()
        }
    }

    private func handleLanguageChanged() {
        popoverReleaseWorkItem?.cancel()
        popoverReleaseWorkItem = nil
        if popover?.isShown == true {
            popover?.performClose(nil)
        }
        popover?.contentViewController = nil
        popover = nil
        popoverVC = nil

        floatingPopoverReleaseWorkItem?.cancel()
        floatingPopoverReleaseWorkItem = nil
        if floatingPopover?.isShown == true {
            floatingPopover?.performClose(nil)
        }
        floatingPopover?.contentViewController = nil
        floatingPopover = nil
        floatingAppListVC = nil

        syncDisplayVisibility()
        updateSpeedViews(with: bridge.latestSnapshot)
        statusView?.needsDisplay = true
        floatingWC?.anchorView.needsDisplay = true

        if let oldPrefs = prefsWC {
            let topLeft = oldPrefs.window.map { NSPoint(x: $0.frame.minX, y: $0.frame.maxY) }
            oldPrefs.onClose = nil
            oldPrefs.close()
            prefsWC = nil
            openPreferencesWindow()
            if let topLeft {
                prefsWC?.window?.setFrameTopLeftPoint(topLeft)
            }
        }

        if let oldHist = historyWC {
            let frame = oldHist.window?.frame
            oldHist.onClose = nil
            oldHist.close()
            historyWC = nil
            openHistoryWindow()
            if let frame {
                historyWC?.window?.setFrame(frame, display: true)
            }
        }
    }

    private func buildContextMenu() -> NSMenu {
        let menu = NSMenu()
        let pauseTitle = bridge.isPaused
            ? L10n.tr("恢复监控", "Resume Monitoring")
            : L10n.tr("暂停监控", "Pause Monitoring")
        let pauseItem = NSMenuItem(title: pauseTitle, action: #selector(togglePauseAction), keyEquivalent: "p")
        pauseItem.target = self
        menu.addItem(pauseItem)

        let ip = Formatters.cString(bridge.latestSnapshot.active_ip)
        let copyTitle = ip.isEmpty
            ? L10n.tr("复制本机 IP（无）", "Copy Local IP (None)")
            : L10n.tr("复制本机 IP (\(ip))", "Copy Local IP (\(ip))")
        let copyIPItem = NSMenuItem(title: copyTitle, action: #selector(copyLocalIPAction), keyEquivalent: "")
        copyIPItem.target = self
        copyIPItem.isEnabled = !ip.isEmpty
        menu.addItem(copyIPItem)

        let modeMenu = NSMenu()
        let physItem = NSMenuItem(
            title: L10n.tr("仅物理网卡（防代理翻倍）", "Physical Interfaces Only"),
            action: #selector(selectPhysicalModeAction),
            keyEquivalent: ""
        )
        physItem.target = self
        physItem.state = bridge.interfaceMode == 0 ? .on : .off
        let allItem = NSMenuItem(
            title: L10n.tr("全部非回环网卡", "All Non-Loopback Interfaces"),
            action: #selector(selectAllModeAction),
            keyEquivalent: ""
        )
        allItem.target = self
        allItem.state = bridge.interfaceMode == 1 ? .on : .off
        modeMenu.addItem(physItem)
        modeMenu.addItem(allItem)

        let modeParent = NSMenuItem(title: L10n.tr("网卡统计模式", "Interface Mode"), action: nil, keyEquivalent: "")
        modeParent.submenu = modeMenu
        menu.addItem(modeParent)

        menu.addItem(.separator())

        let menuBarItem = NSMenuItem(
            title: L10n.tr("显示顶部菜单栏网速", "Show Menu Bar Speed"),
            action: #selector(toggleMenuBarDisplayAction),
            keyEquivalent: ""
        )
        menuBarItem.target = self
        menuBarItem.state = bridge.showMenuBarSpeed ? .on : .off
        menuBarItem.isEnabled = !(bridge.showMenuBarSpeed && !bridge.showFloatingWindow)
        menu.addItem(menuBarItem)

        let floatingItem = NSMenuItem(
            title: L10n.tr("显示桌面悬浮窗", "Show Floating Window"),
            action: #selector(toggleFloatingDisplayAction),
            keyEquivalent: ""
        )
        floatingItem.target = self
        floatingItem.state = bridge.showFloatingWindow ? .on : .off
        floatingItem.isEnabled = !(bridge.showFloatingWindow && !bridge.showMenuBarSpeed)
        menu.addItem(floatingItem)

        menu.addItem(.separator())

        let histItem = NSMenuItem(
            title: L10n.tr("历史流量统计...", "Traffic History..."),
            action: #selector(openHistoryAction),
            keyEquivalent: ""
        )
        histItem.target = self
        menu.addItem(histItem)

        let prefsItem = NSMenuItem(
            title: L10n.tr("偏好设置...", "Preferences..."),
            action: #selector(openPreferencesAction),
            keyEquivalent: ","
        )
        prefsItem.target = self
        menu.addItem(prefsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: L10n.tr("退出 NetPulse", "Quit NetPulse"),
            action: #selector(quitAction),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)
        return menu
    }

    @objc private func togglePauseAction() { bridge.togglePause() }
    @objc private func copyLocalIPAction() {
        let ip = Formatters.cString(bridge.latestSnapshot.active_ip)
        guard !ip.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(ip, forType: .string)
    }
    @objc private func selectPhysicalModeAction() { bridge.interfaceMode = 0 }
    @objc private func selectAllModeAction() { bridge.interfaceMode = 1 }
    @objc private func toggleMenuBarDisplayAction() {
        let next = !bridge.showMenuBarSpeed
        if !next && !bridge.showFloatingWindow { return }
        bridge.showMenuBarSpeed = next
    }
    @objc private func toggleFloatingDisplayAction() {
        let next = !bridge.showFloatingWindow
        if !next && !bridge.showMenuBarSpeed { return }
        bridge.showFloatingWindow = next
    }
    @objc private func openHistoryAction() { openHistoryWindow() }
    @objc private func openPreferencesAction() { openPreferencesWindow() }
    @objc private func quitAction() { NSApplication.shared.terminate(nil) }

    private func openHistoryWindow() {
        if historyWC == nil {
            let wc = HistoryWindowController()
            wc.onClose = { [weak self] in
                self?.historyWC = nil
                AppIconCache.shared.clear()
                malloc_zone_pressure_relief(nil, 0)
            }
            historyWC = wc
        }
        NSApp.activate(ignoringOtherApps: true)
        historyWC?.showWindow(nil)
        historyWC?.window?.makeKeyAndOrderFront(nil)
    }

    private func openPreferencesWindow() {
        if prefsWC == nil {
            let wc = PreferencesWindowController()
            wc.onClose = { [weak self] in
                self?.prefsWC = nil
                malloc_zone_pressure_relief(nil, 0)
            }
            prefsWC = wc
        }
        NSApp.activate(ignoringOtherApps: true)
        prefsWC?.showWindow(nil)
        prefsWC?.window?.makeKeyAndOrderFront(nil)
    }
}
