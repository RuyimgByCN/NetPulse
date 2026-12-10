import AppKit
import CIfSampler
import CNetCore
import NetPulseShared

@MainActor
final class FloatingAppListViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    private let bridge = NetCoreBridge.shared

    var onOpenHistory: (() -> Void)?
    var onOpenPreferences: (() -> Void)?
    var onQuit: (() -> Void)?

    private let appTrackingBtn = NSButton(title: L10n.tr("应用流量列表 • On", "App Traffic • On"), target: nil, action: nil)
    private let speedSummaryLabel = NSTextField(labelWithString: "↑ 0 B/s  ↓ 0 B/s")
    private let pauseBtn = NSButton()

    private let hideSystemBtn = NSButton(checkboxWithTitle: L10n.tr("隐藏系统", "Hide Sys"), target: nil, action: nil)
    private let hideProxyBtn = NSButton(checkboxWithTitle: L10n.tr("隐藏代理", "Hide Proxy"), target: nil, action: nil)
    private let sortControl = NSSegmentedControl(
        labels: [L10n.tr("实时", "Live"), L10n.tr("总量", "Total"), L10n.tr("↓下行", "↓In"), L10n.tr("↑上行", "↑Out")],
        trackingMode: .selectOne,
        target: nil,
        action: nil
    )

    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let emptyLabel = NSTextField(labelWithString: L10n.tr("暂无活跃应用流量", "No active app traffic"))
    private let trackingOffLabel = NSTextField(labelWithString: L10n.tr("App 数据用量追踪已关闭（点击上方开启）", "App traffic tracking is off (click above to enable)"))

    private var displayedItems: [AppTrafficItem] = []
    private var refreshTimer: DispatchSourceTimer?
    private let rowMenuHandler = AppRowContextMenuHandler()

    override func loadView() {
        let effect = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 340, height: 380))
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        self.view = effect
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        hideSystemBtn.state = bridge.hideSystemProcesses ? .on : .off
        hideProxyBtn.state = bridge.hideProxyProcesses ? .on : .off
        sortControl.selectedSegment = bridge.floatingAppSortMode.rawValue
        updatePauseButtonAppearance()
        updateInterfaceSnapshot(bridge.latestSnapshot)
        reloadApps()
        startRefreshTimer()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        stopRefreshTimer()
    }

    private func setupUI() {
        let root = view
        let sidePad: CGFloat = 14

        appTrackingBtn.translatesAutoresizingMaskIntoConstraints = false
        appTrackingBtn.isBordered = false
        appTrackingBtn.alignment = .left
        appTrackingBtn.font = .systemFont(ofSize: 13.5, weight: .semibold)
        appTrackingBtn.contentTintColor = NetPulseColors.accentBlue
        appTrackingBtn.target = self
        appTrackingBtn.action = #selector(toggleAppTracking)

        speedSummaryLabel.translatesAutoresizingMaskIntoConstraints = false
        speedSummaryLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        speedSummaryLabel.textColor = .secondaryLabelColor
        speedSummaryLabel.lineBreakMode = .byTruncatingTail

        pauseBtn.translatesAutoresizingMaskIntoConstraints = false
        pauseBtn.isBordered = false
        pauseBtn.wantsLayer = true
        pauseBtn.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.9).cgColor
        pauseBtn.layer?.cornerRadius = 13
        pauseBtn.layer?.borderWidth = 0.5
        pauseBtn.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.4).cgColor
        pauseBtn.contentTintColor = .labelColor
        pauseBtn.target = self
        pauseBtn.action = #selector(togglePause)
        updatePauseButtonAppearance()

        let headerDiv = DottedDividerView()
        headerDiv.translatesAutoresizingMaskIntoConstraints = false

        hideSystemBtn.translatesAutoresizingMaskIntoConstraints = false
        hideSystemBtn.controlSize = .mini
        hideSystemBtn.font = .systemFont(ofSize: 10.5)
        hideSystemBtn.state = bridge.hideSystemProcesses ? .on : .off
        hideSystemBtn.target = self
        hideSystemBtn.action = #selector(filterToggled)

        hideProxyBtn.translatesAutoresizingMaskIntoConstraints = false
        hideProxyBtn.controlSize = .mini
        hideProxyBtn.font = .systemFont(ofSize: 10.5)
        hideProxyBtn.state = bridge.hideProxyProcesses ? .on : .off
        hideProxyBtn.target = self
        hideProxyBtn.action = #selector(filterToggled)

        sortControl.translatesAutoresizingMaskIntoConstraints = false
        sortControl.controlSize = .mini
        sortControl.segmentStyle = .rounded
        sortControl.font = .systemFont(ofSize: 10)
        sortControl.selectedSegment = bridge.floatingAppSortMode.rawValue
        sortControl.target = self
        sortControl.action = #selector(sortChanged)

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("FloatingAppCol"))
        col.resizingMask = .autoresizingMask
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.rowHeight = 46
        tableView.backgroundColor = .clear
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.selectionHighlightStyle = .none
        tableView.intercellSpacing = NSSize(width: 0, height: 0)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(appRowClicked)

        let rowMenu = NSMenu()
        rowMenu.delegate = self
        tableView.menu = rowMenu

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.autohidesScrollers = true

        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.font = .systemFont(ofSize: 12)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.isHidden = true

        trackingOffLabel.translatesAutoresizingMaskIntoConstraints = false
        trackingOffLabel.font = .systemFont(ofSize: 12)
        trackingOffLabel.textColor = .secondaryLabelColor
        trackingOffLabel.alignment = .center
        trackingOffLabel.isHidden = true

        let footerDiv = NSBox()
        footerDiv.translatesAutoresizingMaskIntoConstraints = false
        footerDiv.boxType = .separator

        let historyBtn = NSButton(title: L10n.tr("历史统计", "History"), target: self, action: #selector(openHistory))
        historyBtn.translatesAutoresizingMaskIntoConstraints = false
        historyBtn.bezelStyle = .rounded
        historyBtn.controlSize = .small

        let prefsBtn = NSButton(title: L10n.tr("偏好设置", "Preferences"), target: self, action: #selector(openPrefs))
        prefsBtn.translatesAutoresizingMaskIntoConstraints = false
        prefsBtn.bezelStyle = .rounded
        prefsBtn.controlSize = .small

        let quitBtn = NSButton(title: L10n.tr("退出", "Quit"), target: self, action: #selector(quitApp))
        quitBtn.translatesAutoresizingMaskIntoConstraints = false
        quitBtn.bezelStyle = .rounded
        quitBtn.controlSize = .small

        for v in [
            appTrackingBtn, speedSummaryLabel, pauseBtn, headerDiv,
            hideSystemBtn, hideProxyBtn, sortControl,
            scrollView, emptyLabel, trackingOffLabel,
            footerDiv, historyBtn, prefsBtn, quitBtn
        ] {
            root.addSubview(v)
        }

        NSLayoutConstraint.activate([
            appTrackingBtn.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            appTrackingBtn.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: sidePad),
            appTrackingBtn.trailingAnchor.constraint(lessThanOrEqualTo: pauseBtn.leadingAnchor, constant: -8),

            speedSummaryLabel.topAnchor.constraint(equalTo: appTrackingBtn.bottomAnchor, constant: 2),
            speedSummaryLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: sidePad),
            speedSummaryLabel.trailingAnchor.constraint(lessThanOrEqualTo: pauseBtn.leadingAnchor, constant: -8),

            pauseBtn.centerYAnchor.constraint(equalTo: appTrackingBtn.bottomAnchor),
            pauseBtn.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -sidePad),
            pauseBtn.widthAnchor.constraint(equalToConstant: 42),
            pauseBtn.heightAnchor.constraint(equalToConstant: 26),

            headerDiv.topAnchor.constraint(equalTo: speedSummaryLabel.bottomAnchor, constant: 8),
            headerDiv.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: sidePad),
            headerDiv.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -sidePad),

            hideSystemBtn.topAnchor.constraint(equalTo: headerDiv.bottomAnchor, constant: 8),
            hideSystemBtn.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: sidePad),

            hideProxyBtn.centerYAnchor.constraint(equalTo: hideSystemBtn.centerYAnchor),
            hideProxyBtn.leadingAnchor.constraint(equalTo: hideSystemBtn.trailingAnchor, constant: 6),

            sortControl.centerYAnchor.constraint(equalTo: hideSystemBtn.centerYAnchor),
            sortControl.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -sidePad),

            scrollView.topAnchor.constraint(equalTo: hideSystemBtn.bottomAnchor, constant: 6),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: sidePad),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -sidePad),
            scrollView.bottomAnchor.constraint(equalTo: footerDiv.topAnchor, constant: -6),

            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),

            trackingOffLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            trackingOffLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),

            footerDiv.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            footerDiv.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            footerDiv.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -36),

            historyBtn.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: sidePad),
            historyBtn.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),

            quitBtn.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -sidePad),
            quitBtn.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),

            prefsBtn.trailingAnchor.constraint(equalTo: quitBtn.leadingAnchor, constant: -8),
            prefsBtn.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8)
        ])
    }

    func updatePauseButtonAppearance() {
        let symbol = bridge.isPaused ? "play.fill" : "pause.fill"
        let img = NSImage(
            systemSymbolName: symbol,
            accessibilityDescription: bridge.isPaused ? L10n.tr("恢复", "Resume") : L10n.tr("暂停", "Pause")
        )
        pauseBtn.image = img
        pauseBtn.contentTintColor = bridge.isPaused ? NetPulseColors.accentBlue : .labelColor
    }

    func updateInterfaceSnapshot(_ snap: np_if_snapshot_t) {
        if bridge.isPaused {
            speedSummaryLabel.stringValue = L10n.tr("已暂停", "Paused")
            return
        }
        let upStr = Formatters.formatSpeed(snap.tx_bps, compact: bridge.compactStatusUnits, useBits: bridge.useBitsPerSecond)
        let downStr = Formatters.formatSpeed(snap.rx_bps, compact: bridge.compactStatusUnits, useBits: bridge.useBitsPerSecond)
        speedSummaryLabel.stringValue = "↑ \(upStr)  ↓ \(downStr)"
    }

    func reloadApps() {
        hideSystemBtn.state = bridge.hideSystemProcesses ? .on : .off
        hideProxyBtn.state = bridge.hideProxyProcesses ? .on : .off
        sortControl.selectedSegment = bridge.floatingAppSortMode.rawValue

        let trackingOn = bridge.appTrackingEnabled
        appTrackingBtn.title = trackingOn
            ? L10n.tr("应用流量列表 • On", "App Traffic • On")
            : L10n.tr("应用流量列表 • Off", "App Traffic • Off")
        appTrackingBtn.contentTintColor = trackingOn ? NetPulseColors.accentBlue : .secondaryLabelColor
        scrollView.isHidden = !trackingOn
        trackingOffLabel.isHidden = trackingOn
        hideSystemBtn.isEnabled = trackingOn
        hideProxyBtn.isEnabled = trackingOn
        sortControl.isEnabled = trackingOn

        guard trackingOn else {
            emptyLabel.isHidden = true
            displayedItems = []
            tableView.reloadData()
            return
        }

        let hideSys = bridge.hideSystemProcesses
        let hideProxy = bridge.hideProxyProcesses
        let raw = bridge.queryTodayMergedApps(maxCount: 256)

        var filtered = raw.filter { item in
            if hideSys && item.isSystem { return false }
            if hideProxy && item.isProxy { return false }
            return true
        }

        FloatingAppSortMode.sort(&filtered, mode: bridge.floatingAppSortMode)

        displayedItems = filtered
        emptyLabel.isHidden = !displayedItems.isEmpty
        tableView.reloadData()
    }

    private func startRefreshTimer() {
        stopRefreshTimer()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 1.0, repeating: .seconds(1), leeway: .milliseconds(80))
        timer.setEventHandler { [weak self] in
            self?.reloadApps()
        }
        timer.resume()
        refreshTimer = timer
    }

    private func stopRefreshTimer() {
        refreshTimer?.cancel()
        refreshTimer = nil
    }

    // MARK: - Actions

    @objc private func appRowClicked() {
        let row = tableView.clickedRow
        guard row >= 0 && row < displayedItems.count else { return }
        guard let menu = tableView.menu else { return }
        rowMenuHandler.populate(menu, for: displayedItems[row]) { [weak self] in
            self?.reloadApps()
        }
        let rect = tableView.rect(ofRow: row)
        menu.popUp(positioning: nil, at: NSPoint(x: rect.midX, y: rect.midY), in: tableView)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let row = tableView.clickedRow
        guard row >= 0 && row < displayedItems.count else {
            menu.removeAllItems()
            return
        }
        rowMenuHandler.populate(menu, for: displayedItems[row]) { [weak self] in
            self?.reloadApps()
        }
    }

    @objc private func togglePause() {
        bridge.togglePause()
        updatePauseButtonAppearance()
        updateInterfaceSnapshot(bridge.latestSnapshot)
    }

    @objc private func toggleAppTracking() {
        bridge.appTrackingEnabled.toggle()
        reloadApps()
    }

    @objc private func filterToggled() {
        bridge.hideSystemProcesses = (hideSystemBtn.state == .on)
        bridge.hideProxyProcesses = (hideProxyBtn.state == .on)
        reloadApps()
    }

    @objc private func sortChanged() {
        bridge.floatingAppSortMode = FloatingAppSortMode(rawValue: sortControl.selectedSegment) ?? .speed
        reloadApps()
    }

    @objc private func openHistory() { onOpenHistory?() }
    @objc private func openPrefs() { onOpenPreferences?() }
    @objc private func quitApp() { onQuit?() }

    // MARK: - NSTableViewDataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        displayedItems.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0 && row < displayedItems.count else { return nil }
        let id = NSUserInterfaceItemIdentifier("FloatingAppTrafficRow")
        let rowView = (tableView.makeView(withIdentifier: id, owner: self) as? AppTrafficRowView) ?? {
            let v = AppTrafficRowView()
            v.identifier = id
            return v
        }()
        let rowSortMode: AppSortMode
        switch bridge.floatingAppSortMode {
        case .speed, .total: rowSortMode = .total
        case .download: rowSortMode = .download
        case .upload: rowSortMode = .upload
        }
        rowView.configure(with: displayedItems[row], sortMode: rowSortMode)
        return rowView
    }
}
