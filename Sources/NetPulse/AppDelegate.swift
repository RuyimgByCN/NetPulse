import AppKit
import CNetCore
import Darwin

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let bridge = NetCoreBridge.shared

    private var statusItem: NSStatusItem!
    private var statusView: StatusBarView!

    private var popover: NSPopover?
    private var popoverVC: PopoverViewController?
    private var historyWC: HistoryWindowController?
    private var prefsWC: PreferencesWindowController?
    private var sigtermSource: DispatchSourceSignal?
    private var popoverReleaseWorkItem: DispatchWorkItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        terminateExistingInstances()
        setupStatusBar()
        setupWorkspaceNotifications()

        bridge.onInterfaceTick = { [weak self] snap in
            guard let self else { return }
            self.statusView.update(
                rxBps: snap.rx_bps,
                txBps: snap.tx_bps,
                compact: self.bridge.compactStatusUnits,
                useBits: self.bridge.useBitsPerSecond,
                dimIdle: self.bridge.dimIdleStatusBar,
                highlightThresholdBps: self.bridge.highlightThresholdBps
            )
            if self.popover?.isShown == true {
                self.popoverVC?.updateInterfaceSnapshot(snap)
            }
        }
        bridge.onPreferencesChanged = { [weak self] in
            guard let self else { return }
            if self.popover?.isShown == true {
                self.popoverVC?.updateInterfaceSnapshot(self.bridge.latestSnapshot)
                self.popoverVC?.reloadUsageAndApps()
            }
        }
        bridge.onPauseStateChanged = { [weak self] paused in
            guard let self else { return }
            self.statusView.setPaused(paused)
            if self.popover?.isShown == true {
                self.popoverVC?.updatePauseButtonAppearance()
                self.popoverVC?.updateInterfaceSnapshot(self.bridge.latestSnapshot)
            }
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
        if popover?.isShown != true {
            togglePopover()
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

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: 78)
        statusView = StatusBarView(frame: NSRect(x: 0, y: 0, width: 78, height: 22))
        statusView.onLeftClick = { [weak self] in
            self?.togglePopover()
        }
        statusView.onBuildContextMenu = { [weak self] in
            self?.buildContextMenu() ?? NSMenu()
        }

        if let button = statusItem.button {
            button.title = ""
            button.image = nil
            statusView.frame = button.bounds
            statusView.autoresizingMask = [.width, .height]
            button.addSubview(statusView)
        }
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
        guard let button = statusItem.button else { return }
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

    func popoverDidClose(_ notification: Notification) {
        popoverReleaseWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.popover?.isShown == true {
                return
            }
            self.popover?.contentViewController = nil
            self.popover = nil
            self.popoverVC = nil
            AppIconCache.shared.clear()
            malloc_zone_pressure_relief(nil, 0)
        }
        popoverReleaseWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: work)
    }

    private func buildContextMenu() -> NSMenu {
        let menu = NSMenu()
        let pauseTitle = bridge.isPaused ? "恢复监控" : "暂停监控"
        let pauseItem = NSMenuItem(title: pauseTitle, action: #selector(togglePauseAction), keyEquivalent: "p")
        pauseItem.target = self
        menu.addItem(pauseItem)

        let ip = Formatters.cString(bridge.latestSnapshot.active_ip)
        let copyIPItem = NSMenuItem(title: ip.isEmpty ? "复制本机 IP（无）" : "复制本机 IP (\(ip))", action: #selector(copyLocalIPAction), keyEquivalent: "")
        copyIPItem.target = self
        copyIPItem.isEnabled = !ip.isEmpty
        menu.addItem(copyIPItem)

        let modeMenu = NSMenu()
        let physItem = NSMenuItem(title: "仅物理网卡（防代理翻倍）", action: #selector(selectPhysicalModeAction), keyEquivalent: "")
        physItem.target = self
        physItem.state = bridge.interfaceMode == 0 ? .on : .off
        let allItem = NSMenuItem(title: "全部非回环网卡", action: #selector(selectAllModeAction), keyEquivalent: "")
        allItem.target = self
        allItem.state = bridge.interfaceMode == 1 ? .on : .off
        modeMenu.addItem(physItem)
        modeMenu.addItem(allItem)

        let modeParent = NSMenuItem(title: "网卡统计模式", action: nil, keyEquivalent: "")
        modeParent.submenu = modeMenu
        menu.addItem(modeParent)

        menu.addItem(.separator())

        let histItem = NSMenuItem(title: "历史流量统计...", action: #selector(openHistoryAction), keyEquivalent: "")
        histItem.target = self
        menu.addItem(histItem)

        let prefsItem = NSMenuItem(title: "偏好设置...", action: #selector(openPreferencesAction), keyEquivalent: ",")
        prefsItem.target = self
        menu.addItem(prefsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 NetPulse", action: #selector(quitAction), keyEquivalent: "q")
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
