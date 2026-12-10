import AppKit
import CIfSampler
import CNetCore
import NetPulseShared

@MainActor
final class AppIconCache {
    static let shared = AppIconCache()

    private let cache = NSCache<NSString, NSImage>()
    private lazy var defaultDaemonIcon: NSImage = {
        let img = NSImage(systemSymbolName: "gearshape.2", accessibilityDescription: nil)
            ?? NSWorkspace.shared.icon(forFile: "/bin/sh")
        return resize(img, to: NSSize(width: 28, height: 28))
    }()

    private init() {
        cache.countLimit = 32
    }

    func clear() {
        cache.removeAllObjects()
    }

    func icon(forBundlePath bundlePath: String, isSystem: Bool, isProxy: Bool) -> NSImage {
        if bundlePath.isEmpty {
            if isProxy {
                let key = "__proxy_28__" as NSString
                if let cached = cache.object(forKey: key) { return cached }
                let img = NSImage(systemSymbolName: "shield.lefthalf.filled", accessibilityDescription: nil) ?? defaultDaemonIcon
                let resized = resize(img, to: NSSize(width: 28, height: 28))
                cache.setObject(resized, forKey: key)
                return resized
            }
            return defaultDaemonIcon
        }

        let key = "\(bundlePath)#28" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        let raw = NSWorkspace.shared.icon(forFile: bundlePath)
        let resized = resize(raw, to: NSSize(width: 28, height: 28))
        cache.setObject(resized, forKey: key)
        return resized
    }

    private func resize(_ image: NSImage, to size: NSSize) -> NSImage {
        let out = NSImage(size: size)
        out.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .copy, fraction: 1.0)
        out.unlockFocus()
        return out
    }
}

@MainActor
final class AppTrafficRowView: NSTableCellView {
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let badgeLabel = NSTextField(labelWithString: L10n.tr("代理", "Proxy"))
    private let totalBytesLabel = NSTextField(labelWithString: "")
    private let speedLabel = NSTextField(labelWithString: "")
    private let divider = DottedDividerView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyDown
        iconView.wantsLayer = true
        iconView.layer?.cornerRadius = 6
        iconView.layer?.masksToBounds = true

        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = .systemFont(ofSize: 13, weight: .regular)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.font = .systemFont(ofSize: 9.5, weight: .semibold)
        badgeLabel.textColor = .systemOrange
        badgeLabel.wantsLayer = true
        badgeLabel.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.14).cgColor
        badgeLabel.layer?.cornerRadius = 4
        badgeLabel.alignment = .center
        badgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        badgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        totalBytesLabel.translatesAutoresizingMaskIntoConstraints = false
        totalBytesLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        totalBytesLabel.textColor = .secondaryLabelColor

        speedLabel.translatesAutoresizingMaskIntoConstraints = false
        speedLabel.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
        speedLabel.alignment = .right
        speedLabel.textColor = .labelColor
        speedLabel.setContentHuggingPriority(.required, for: .horizontal)
        speedLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        divider.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconView)
        addSubview(nameLabel)
        addSubview(badgeLabel)
        addSubview(totalBytesLabel)
        addSubview(speedLabel)
        addSubview(divider)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -1),
            iconView.widthAnchor.constraint(equalToConstant: 28),
            iconView.heightAnchor.constraint(equalToConstant: 28),

            nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            nameLabel.topAnchor.constraint(equalTo: topAnchor, constant: 5),

            badgeLabel.leadingAnchor.constraint(equalTo: nameLabel.trailingAnchor, constant: 6),
            badgeLabel.centerYAnchor.constraint(equalTo: nameLabel.centerYAnchor),
            badgeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 36),
            badgeLabel.trailingAnchor.constraint(lessThanOrEqualTo: speedLabel.leadingAnchor, constant: -8),

            totalBytesLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            totalBytesLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            totalBytesLabel.trailingAnchor.constraint(lessThanOrEqualTo: speedLabel.leadingAnchor, constant: -8),

            speedLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            speedLabel.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -1),

            divider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            divider.bottomAnchor.constraint(equalTo: bottomAnchor),
            divider.heightAnchor.constraint(equalToConstant: 3)
        ])
    }

    func configure(with item: AppTrafficItem, sortMode: AppSortMode) {
        iconView.image = AppIconCache.shared.icon(
            forBundlePath: item.bundlePath,
            isSystem: item.isSystem,
            isProxy: item.isProxy
        )
        nameLabel.stringValue = item.appName
        badgeLabel.isHidden = !item.isProxy

        switch sortMode {
        case .total:
            totalBytesLabel.stringValue = Formatters.formatBytes(item.totalBytes)
        case .download:
            totalBytesLabel.stringValue = "↓ \(Formatters.formatBytes(item.totalRx)) · \(L10n.tr("总", "Total")) \(Formatters.formatBytes(item.totalBytes))"
        case .upload:
            totalBytesLabel.stringValue = "↑ \(Formatters.formatBytes(item.totalTx)) · \(L10n.tr("总", "Total")) \(Formatters.formatBytes(item.totalBytes))"
        }

        let upStr = Formatters.formatSpeedCompactNoPerSec(item.txBps)
        let downStr = Formatters.formatSpeedCompactNoPerSec(item.rxBps)
        speedLabel.stringValue = "↑ \(upStr)  ↓ \(downStr)"
    }
}

@MainActor
final class AppRowContextMenuHandler: NSObject {
    private var item: AppTrafficItem?
    private var onUpdated: (() -> Void)?

    func populate(_ menu: NSMenu, for item: AppTrafficItem, onUpdated: @escaping () -> Void) {
        menu.removeAllItems()
        self.item = item
        self.onUpdated = onUpdated

        let header = NSMenuItem(
            title: "\(item.appName)  ·  ↓\(Formatters.formatBytes(item.totalRx))  ↑\(Formatters.formatBytes(item.totalTx))",
            action: nil,
            keyEquivalent: ""
        )
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        let toggleTitle = item.isProxy
            ? L10n.tr("取消代理进程标记", "Unmark as Proxy")
            : L10n.tr("标记为代理进程", "Mark as Proxy")
        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(toggleProxy), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        let diskPath = !item.bundlePath.isEmpty ? item.bundlePath : (item.appKey.hasPrefix("/") ? item.appKey : "")
        if !diskPath.isEmpty && FileManager.default.fileExists(atPath: diskPath) {
            let revealItem = NSMenuItem(title: L10n.tr("在访达中显示", "Show in Finder"), action: #selector(revealInFinder), keyEquivalent: "")
            revealItem.target = self
            revealItem.representedObject = diskPath
            menu.addItem(revealItem)
        }

        let copyItem = NSMenuItem(title: L10n.tr("复制路径 / 进程名", "Copy Path / Process Name"), action: #selector(copyIdentifier), keyEquivalent: "")
        copyItem.target = self
        menu.addItem(copyItem)
    }

    @objc private func toggleProxy() {
        guard let item else { return }
        NetCoreBridge.shared.toggleProxyClassification(for: item)
        onUpdated?()
    }

    @objc private func revealInFinder(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    @objc private func copyIdentifier() {
        guard let item else { return }
        let value = !item.bundlePath.isEmpty ? item.bundlePath : item.appKey
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }
}

@MainActor
final class PopoverViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    private let bridge = NetCoreBridge.shared

    var onOpenHistory: (() -> Void)?
    var onOpenPreferences: (() -> Void)?
    var onQuit: (() -> Void)?

    // Header
    private let networkTagLabel = NSTextField(labelWithString: L10n.tr("网络", "Network"))
    private let ifaceTitleLabel = NSTextField(labelWithString: "Wi-Fi")
    private let privacyTextLabel = NSTextField(labelWithString: L10n.tr("已隐藏", "Hidden"))
    private let privacyToggleBtn = NSButton(title: "•••", target: nil, action: nil)
    private let probeRefreshBtn = NSButton()
    private let pauseBtn = NSButton()
    private let headerDetailStack = NSStackView()
    private let probingLabel = NSTextField(labelWithString: L10n.tr("检测出口中...", "Probing exit..."))
    private let directExitRow = NSStackView()
    private let directBadge = NSTextField(labelWithString: L10n.tr("正常出口", "Direct"))
    private let directExitLabel = NSTextField(labelWithString: "")
    private let proxyExitRow = NSStackView()
    private let proxyBadge = NSTextField(labelWithString: L10n.tr("代理出口", "Proxy"))
    private let proxyExitLabel = NSTextField(labelWithString: "")

    // Upload Row
    private let upValueLabel = NSTextField(labelWithString: "0")
    private let upUnitLabel = NSTextField(labelWithString: "KB")
    private let upSubLabel = NSTextField(labelWithString: "↑ 0 B • AVG: 0 KB")
    private let upSparkline = SingleSeriesSparklineView(color: NetPulseColors.uploadPink)

    // Download Row
    private let downValueLabel = NSTextField(labelWithString: "0")
    private let downUnitLabel = NSTextField(labelWithString: "KB")
    private let downSubLabel = NSTextField(labelWithString: "↓ 0 B • AVG: 0 KB")
    private let downSparkline = SingleSeriesSparklineView(color: NetPulseColors.downloadGreen)

    // 24H Usage
    private let usageTitleLabel = NSTextField(labelWithString: L10n.tr("数据用量", "Data Usage"))
    private let up24Bars = HourlyUsageBarsView(color: NetPulseColors.uploadPink)
    private let down24Bars = HourlyUsageBarsView(color: NetPulseColors.downloadGreen)
    private let up24Title = NSTextField(labelWithString: L10n.tr("上载", "Upload"))
    private let down24Title = NSTextField(labelWithString: L10n.tr("下载", "Download"))
    private let up24TotalLabel = NSTextField(labelWithString: "0 B")
    private let down24TotalLabel = NSTextField(labelWithString: "0 B")

    // App Tracking
    private let appTrackingBtn = NSButton(title: L10n.tr("App 数据用量追踪 • On", "App Traffic • On"), target: nil, action: nil)
    private let historyChevronBtn = NSButton()
    private let hideSystemBtn = NSButton(checkboxWithTitle: L10n.tr("隐藏系统", "Hide Sys"), target: nil, action: nil)
    private let hideProxyBtn = NSButton(checkboxWithTitle: L10n.tr("隐藏代理", "Hide Proxy"), target: nil, action: nil)
    private let sortControl = NSSegmentedControl(
        labels: [L10n.tr("总量", "Total"), L10n.tr("↓下行", "↓Down"), L10n.tr("↑上行", "↑Up")],
        trackingMode: .selectOne,
        target: nil,
        action: nil
    )
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let trackingOffLabel = NSTextField(labelWithString: L10n.tr("App 数据用量追踪已关闭（点击上方开启）", "App traffic tracking is off (click above to enable)"))

    private var displayedItems: [AppTrafficItem] = []
    private var refreshTimer: DispatchSourceTimer?
    private var probeTask: Task<Void, Never>?
    private var lastProbeResult: NetworkProbeResult?
    private var isProbing = false
    private let rowMenuHandler = AppRowContextMenuHandler()

    override func loadView() {
        let effect = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 356, height: 620))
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
        bridge.setPopoverVisible(true)
        updatePauseButtonAppearance()
        updateInterfaceSnapshot(bridge.latestSnapshot)
        reloadUsageAndApps()
        startRefreshTimer()
        if !bridge.isPrivacyHidden && !bridge.isPaused && lastProbeResult == nil {
            runNetworkProbe()
        }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        probeTask?.cancel()
        probeTask = nil
        stopRefreshTimer()
        bridge.setPopoverVisible(false)
    }

    private func setupUI() {
        let root = view
        let sidePad: CGFloat = 16

        // 1. Header
        networkTagLabel.translatesAutoresizingMaskIntoConstraints = false
        networkTagLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        networkTagLabel.textColor = NetPulseColors.accentBlue

        ifaceTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        ifaceTitleLabel.font = .systemFont(ofSize: 22, weight: .bold)
        ifaceTitleLabel.textColor = .labelColor
        ifaceTitleLabel.lineBreakMode = .byTruncatingTail

        privacyTextLabel.translatesAutoresizingMaskIntoConstraints = false
        privacyTextLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
        privacyTextLabel.textColor = .secondaryLabelColor
        privacyTextLabel.lineBreakMode = .byTruncatingTail
        privacyTextLabel.maximumNumberOfLines = 1
        privacyTextLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        privacyToggleBtn.translatesAutoresizingMaskIntoConstraints = false
        privacyToggleBtn.isBordered = false
        privacyToggleBtn.wantsLayer = true
        privacyToggleBtn.layer?.backgroundColor = NSColor.quaternaryLabelColor.withAlphaComponent(0.28).cgColor
        privacyToggleBtn.layer?.cornerRadius = 8
        privacyToggleBtn.font = .systemFont(ofSize: 10, weight: .bold)
        privacyToggleBtn.setContentHuggingPriority(.required, for: .horizontal)
        privacyToggleBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
        privacyToggleBtn.target = self
        privacyToggleBtn.action = #selector(togglePrivacy)

        probeRefreshBtn.translatesAutoresizingMaskIntoConstraints = false
        probeRefreshBtn.isBordered = false
        probeRefreshBtn.image = NSImage(
            systemSymbolName: "arrow.clockwise",
            accessibilityDescription: L10n.tr("检测出口 IP 与延迟", "Probe Exit IP & Latency")
        )
        probeRefreshBtn.contentTintColor = .secondaryLabelColor
        probeRefreshBtn.setContentHuggingPriority(.required, for: .horizontal)
        probeRefreshBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
        probeRefreshBtn.target = self
        probeRefreshBtn.action = #selector(refreshProbeClicked)
        probeRefreshBtn.isHidden = bridge.isPrivacyHidden

        let localInfoRow = NSStackView(views: [privacyTextLabel, privacyToggleBtn, probeRefreshBtn])
        localInfoRow.translatesAutoresizingMaskIntoConstraints = false
        localInfoRow.orientation = .horizontal
        localInfoRow.alignment = .centerY
        localInfoRow.spacing = 6
        localInfoRow.detachesHiddenViews = true

        probingLabel.translatesAutoresizingMaskIntoConstraints = false
        probingLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        probingLabel.textColor = .secondaryLabelColor
        probingLabel.isHidden = true

        directBadge.translatesAutoresizingMaskIntoConstraints = false
        directBadge.font = .systemFont(ofSize: 9.5, weight: .semibold)
        directBadge.textColor = NetPulseColors.downloadGreen
        directBadge.wantsLayer = true
        directBadge.layer?.backgroundColor = NetPulseColors.downloadGreen.withAlphaComponent(0.14).cgColor
        directBadge.layer?.cornerRadius = 4
        directBadge.alignment = .center
        directBadge.setContentHuggingPriority(.required, for: .horizontal)
        directBadge.setContentCompressionResistancePriority(.required, for: .horizontal)

        directExitLabel.translatesAutoresizingMaskIntoConstraints = false
        directExitLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        directExitLabel.textColor = .secondaryLabelColor
        directExitLabel.lineBreakMode = .byTruncatingTail
        directExitLabel.maximumNumberOfLines = 1
        directExitLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        directExitRow.translatesAutoresizingMaskIntoConstraints = false
        directExitRow.orientation = .horizontal
        directExitRow.alignment = .centerY
        directExitRow.spacing = 6
        directExitRow.addArrangedSubview(directBadge)
        directExitRow.addArrangedSubview(directExitLabel)
        directExitRow.isHidden = true

        proxyBadge.translatesAutoresizingMaskIntoConstraints = false
        proxyBadge.font = .systemFont(ofSize: 9.5, weight: .semibold)
        proxyBadge.textColor = .systemOrange
        proxyBadge.wantsLayer = true
        proxyBadge.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.14).cgColor
        proxyBadge.layer?.cornerRadius = 4
        proxyBadge.alignment = .center
        proxyBadge.setContentHuggingPriority(.required, for: .horizontal)
        proxyBadge.setContentCompressionResistancePriority(.required, for: .horizontal)

        proxyExitLabel.translatesAutoresizingMaskIntoConstraints = false
        proxyExitLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        proxyExitLabel.textColor = .secondaryLabelColor
        proxyExitLabel.lineBreakMode = .byTruncatingTail
        proxyExitLabel.maximumNumberOfLines = 1
        proxyExitLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        proxyExitRow.translatesAutoresizingMaskIntoConstraints = false
        proxyExitRow.orientation = .horizontal
        proxyExitRow.alignment = .centerY
        proxyExitRow.spacing = 6
        proxyExitRow.addArrangedSubview(proxyBadge)
        proxyExitRow.addArrangedSubview(proxyExitLabel)
        proxyExitRow.isHidden = true

        headerDetailStack.translatesAutoresizingMaskIntoConstraints = false
        headerDetailStack.orientation = .vertical
        headerDetailStack.alignment = .leading
        headerDetailStack.spacing = 4
        headerDetailStack.detachesHiddenViews = true
        headerDetailStack.addArrangedSubview(localInfoRow)
        headerDetailStack.addArrangedSubview(probingLabel)
        headerDetailStack.addArrangedSubview(directExitRow)
        headerDetailStack.addArrangedSubview(proxyExitRow)

        pauseBtn.translatesAutoresizingMaskIntoConstraints = false
        pauseBtn.isBordered = false
        pauseBtn.wantsLayer = true
        pauseBtn.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.9).cgColor
        pauseBtn.layer?.cornerRadius = 14
        pauseBtn.layer?.borderWidth = 0.5
        pauseBtn.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.4).cgColor
        pauseBtn.contentTintColor = .labelColor
        pauseBtn.target = self
        pauseBtn.action = #selector(togglePause)
        updatePauseButtonAppearance()

        // 2. Upload row
        upValueLabel.translatesAutoresizingMaskIntoConstraints = false
        upValueLabel.font = .monospacedDigitSystemFont(ofSize: 24, weight: .semibold)
        upValueLabel.textColor = .labelColor

        upUnitLabel.translatesAutoresizingMaskIntoConstraints = false
        upUnitLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        upUnitLabel.textColor = .labelColor

        upSubLabel.translatesAutoresizingMaskIntoConstraints = false
        upSubLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        upSubLabel.textColor = .secondaryLabelColor

        upSparkline.translatesAutoresizingMaskIntoConstraints = false

        let div1 = DottedDividerView()
        div1.translatesAutoresizingMaskIntoConstraints = false

        // 3. Download row
        downValueLabel.translatesAutoresizingMaskIntoConstraints = false
        downValueLabel.font = .monospacedDigitSystemFont(ofSize: 24, weight: .semibold)
        downValueLabel.textColor = .labelColor

        downUnitLabel.translatesAutoresizingMaskIntoConstraints = false
        downUnitLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        downUnitLabel.textColor = .labelColor

        downSubLabel.translatesAutoresizingMaskIntoConstraints = false
        downSubLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        downSubLabel.textColor = .secondaryLabelColor

        downSparkline.translatesAutoresizingMaskIntoConstraints = false

        let div2 = DottedDividerView()
        div2.translatesAutoresizingMaskIntoConstraints = false

        // 4. Data usage 24H section
        usageTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        usageTitleLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        usageTitleLabel.textColor = NetPulseColors.accentBlue

        up24Bars.translatesAutoresizingMaskIntoConstraints = false
        down24Bars.translatesAutoresizingMaskIntoConstraints = false

        up24Title.translatesAutoresizingMaskIntoConstraints = false
        up24Title.font = .systemFont(ofSize: 12.5, weight: .semibold)
        up24Title.textColor = NetPulseColors.uploadPink

        down24Title.translatesAutoresizingMaskIntoConstraints = false
        down24Title.font = .systemFont(ofSize: 12.5, weight: .semibold)
        down24Title.textColor = NetPulseColors.downloadGreen

        up24TotalLabel.translatesAutoresizingMaskIntoConstraints = false
        up24TotalLabel.font = .monospacedDigitSystemFont(ofSize: 21, weight: .semibold)
        up24TotalLabel.textColor = .labelColor

        down24TotalLabel.translatesAutoresizingMaskIntoConstraints = false
        down24TotalLabel.font = .monospacedDigitSystemFont(ofSize: 21, weight: .semibold)
        down24TotalLabel.textColor = .labelColor

        // 5. App tracking section
        appTrackingBtn.translatesAutoresizingMaskIntoConstraints = false
        appTrackingBtn.isBordered = false
        appTrackingBtn.alignment = .left
        appTrackingBtn.font = .systemFont(ofSize: 13.5, weight: .semibold)
        appTrackingBtn.contentTintColor = NetPulseColors.accentBlue
        appTrackingBtn.target = self
        appTrackingBtn.action = #selector(toggleAppTracking)

        historyChevronBtn.translatesAutoresizingMaskIntoConstraints = false
        historyChevronBtn.isBordered = false
        historyChevronBtn.image = NSImage(
            systemSymbolName: "chevron.right",
            accessibilityDescription: L10n.tr("查看历史", "View History")
        )
        historyChevronBtn.contentTintColor = NetPulseColors.accentBlue
        historyChevronBtn.target = self
        historyChevronBtn.action = #selector(openHistory)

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
        sortControl.selectedSegment = bridge.appSortMode.rawValue
        sortControl.target = self
        sortControl.action = #selector(sortChanged)

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("AppCol"))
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

        trackingOffLabel.translatesAutoresizingMaskIntoConstraints = false
        trackingOffLabel.font = .systemFont(ofSize: 12)
        trackingOffLabel.textColor = .secondaryLabelColor
        trackingOffLabel.alignment = .center
        trackingOffLabel.isHidden = true

        // 6. Footer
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
            networkTagLabel, ifaceTitleLabel, headerDetailStack, pauseBtn,
            upValueLabel, upUnitLabel, upSubLabel, upSparkline, div1,
            downValueLabel, downUnitLabel, downSubLabel, downSparkline, div2,
            usageTitleLabel, up24Bars, down24Bars, up24Title, down24Title, up24TotalLabel, down24TotalLabel,
            appTrackingBtn, historyChevronBtn, hideSystemBtn, hideProxyBtn, sortControl, scrollView, trackingOffLabel,
            footerDiv, historyBtn, prefsBtn, quitBtn
        ] {
            root.addSubview(v)
        }

        NSLayoutConstraint.activate([
            networkTagLabel.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            networkTagLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: sidePad),

            ifaceTitleLabel.topAnchor.constraint(equalTo: networkTagLabel.bottomAnchor, constant: 2),
            ifaceTitleLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: sidePad),
            ifaceTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: pauseBtn.leadingAnchor, constant: -10),

            pauseBtn.centerYAnchor.constraint(equalTo: ifaceTitleLabel.centerYAnchor),
            pauseBtn.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -sidePad),
            pauseBtn.widthAnchor.constraint(equalToConstant: 44),
            pauseBtn.heightAnchor.constraint(equalToConstant: 26),

            headerDetailStack.topAnchor.constraint(equalTo: ifaceTitleLabel.bottomAnchor, constant: 3),
            headerDetailStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: sidePad),
            headerDetailStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -sidePad),

            privacyTextLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 268),
            privacyToggleBtn.widthAnchor.constraint(equalToConstant: 28),
            privacyToggleBtn.heightAnchor.constraint(equalToConstant: 16),

            probeRefreshBtn.widthAnchor.constraint(equalToConstant: 16),
            probeRefreshBtn.heightAnchor.constraint(equalToConstant: 16),

            directBadge.widthAnchor.constraint(equalToConstant: 48),
            directBadge.heightAnchor.constraint(equalToConstant: 15),
            directExitLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 270),

            proxyBadge.widthAnchor.constraint(equalToConstant: 48),
            proxyBadge.heightAnchor.constraint(equalToConstant: 15),
            proxyExitLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 270),

            // Upload row
            upValueLabel.topAnchor.constraint(equalTo: headerDetailStack.bottomAnchor, constant: 12),
            upValueLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: sidePad),

            upUnitLabel.firstBaselineAnchor.constraint(equalTo: upValueLabel.firstBaselineAnchor),
            upUnitLabel.leadingAnchor.constraint(equalTo: upValueLabel.trailingAnchor, constant: 4),

            upSubLabel.topAnchor.constraint(equalTo: upValueLabel.bottomAnchor, constant: 2),
            upSubLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: sidePad),
            upSubLabel.trailingAnchor.constraint(lessThanOrEqualTo: upSparkline.leadingAnchor, constant: -8),

            upSparkline.topAnchor.constraint(equalTo: upValueLabel.topAnchor, constant: 2),
            upSparkline.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -sidePad),
            upSparkline.widthAnchor.constraint(equalToConstant: 122),
            upSparkline.heightAnchor.constraint(equalToConstant: 42),

            div1.topAnchor.constraint(equalTo: upSubLabel.bottomAnchor, constant: 12),
            div1.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: sidePad),
            div1.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -sidePad),

            // Download row
            downValueLabel.topAnchor.constraint(equalTo: div1.bottomAnchor, constant: 10),
            downValueLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: sidePad),

            downUnitLabel.firstBaselineAnchor.constraint(equalTo: downValueLabel.firstBaselineAnchor),
            downUnitLabel.leadingAnchor.constraint(equalTo: downValueLabel.trailingAnchor, constant: 4),

            downSubLabel.topAnchor.constraint(equalTo: downValueLabel.bottomAnchor, constant: 2),
            downSubLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: sidePad),
            downSubLabel.trailingAnchor.constraint(lessThanOrEqualTo: downSparkline.leadingAnchor, constant: -8),

            downSparkline.topAnchor.constraint(equalTo: downValueLabel.topAnchor, constant: 2),
            downSparkline.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -sidePad),
            downSparkline.widthAnchor.constraint(equalToConstant: 122),
            downSparkline.heightAnchor.constraint(equalToConstant: 42),

            div2.topAnchor.constraint(equalTo: downSubLabel.bottomAnchor, constant: 12),
            div2.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: sidePad),
            div2.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -sidePad),

            // 24H usage
            usageTitleLabel.topAnchor.constraint(equalTo: div2.bottomAnchor, constant: 12),
            usageTitleLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: sidePad),

            up24Bars.topAnchor.constraint(equalTo: usageTitleLabel.bottomAnchor, constant: 8),
            up24Bars.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: sidePad),
            up24Bars.heightAnchor.constraint(equalToConstant: 52),

            down24Bars.topAnchor.constraint(equalTo: up24Bars.topAnchor),
            down24Bars.leadingAnchor.constraint(equalTo: up24Bars.trailingAnchor, constant: 16),
            down24Bars.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -sidePad),
            down24Bars.widthAnchor.constraint(equalTo: up24Bars.widthAnchor),
            down24Bars.heightAnchor.constraint(equalToConstant: 52),

            up24Title.topAnchor.constraint(equalTo: up24Bars.bottomAnchor, constant: 6),
            up24Title.leadingAnchor.constraint(equalTo: up24Bars.leadingAnchor),

            down24Title.topAnchor.constraint(equalTo: down24Bars.bottomAnchor, constant: 6),
            down24Title.leadingAnchor.constraint(equalTo: down24Bars.leadingAnchor),

            up24TotalLabel.topAnchor.constraint(equalTo: up24Title.bottomAnchor, constant: 2),
            up24TotalLabel.leadingAnchor.constraint(equalTo: up24Bars.leadingAnchor),

            down24TotalLabel.topAnchor.constraint(equalTo: down24Title.bottomAnchor, constant: 2),
            down24TotalLabel.leadingAnchor.constraint(equalTo: down24Bars.leadingAnchor),

            // App tracking section
            appTrackingBtn.topAnchor.constraint(equalTo: up24TotalLabel.bottomAnchor, constant: 14),
            appTrackingBtn.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: sidePad),

            historyChevronBtn.centerYAnchor.constraint(equalTo: appTrackingBtn.centerYAnchor),
            historyChevronBtn.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -sidePad),
            historyChevronBtn.widthAnchor.constraint(equalToConstant: 20),
            historyChevronBtn.heightAnchor.constraint(equalToConstant: 20),

            hideSystemBtn.topAnchor.constraint(equalTo: appTrackingBtn.bottomAnchor, constant: 4),
            hideSystemBtn.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: sidePad),

            hideProxyBtn.centerYAnchor.constraint(equalTo: hideSystemBtn.centerYAnchor),
            hideProxyBtn.leadingAnchor.constraint(equalTo: hideSystemBtn.trailingAnchor, constant: 8),

            sortControl.centerYAnchor.constraint(equalTo: hideSystemBtn.centerYAnchor),
            sortControl.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -sidePad),

            scrollView.topAnchor.constraint(equalTo: hideSystemBtn.bottomAnchor, constant: 4),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: sidePad),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -sidePad),
            scrollView.bottomAnchor.constraint(equalTo: footerDiv.topAnchor, constant: -6),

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
        let ifaceBSD = Formatters.cString(snap.active_iface)
        let ip = Formatters.cString(snap.active_ip)
        ifaceTitleLabel.stringValue = Formatters.interfaceDisplayName(for: ifaceBSD)

        if bridge.isPaused {
            privacyTextLabel.stringValue = L10n.tr("已暂停", "Paused")
            privacyTextLabel.toolTip = nil
            probeRefreshBtn.isHidden = true
            probingLabel.isHidden = true
            directExitRow.isHidden = true
            proxyExitRow.isHidden = true
        } else if bridge.isPrivacyHidden {
            privacyTextLabel.stringValue = L10n.tr("已隐藏", "Hidden")
            privacyTextLabel.toolTip = nil
            probeRefreshBtn.isHidden = true
            probingLabel.isHidden = true
            directExitRow.isHidden = true
            proxyExitRow.isHidden = true
        } else {
            probeRefreshBtn.isHidden = false
            let parts = [ip, ifaceBSD].filter { !$0.isEmpty }
            let localText = parts.isEmpty ? L10n.tr("未连接", "Disconnected") : parts.joined(separator: " · ")
            privacyTextLabel.stringValue = localText
            privacyTextLabel.toolTip = localText

            if isProbing {
                probingLabel.isHidden = false
                directExitRow.isHidden = true
                proxyExitRow.isHidden = true
            } else if let probe = lastProbeResult {
                probingLabel.isHidden = true

                directBadge.stringValue = probe.isProxyActive
                    ? L10n.tr("正常出口", "Direct")
                    : L10n.tr("公网出口", "Public")
                let directText = formatEndpoint(probe.direct)
                directExitLabel.stringValue = directText
                directExitLabel.toolTip = directText
                directExitRow.isHidden = false

                if probe.isProxyActive, let proxyInfo = probe.proxy {
                    let proxyText = formatEndpoint(proxyInfo)
                    proxyExitLabel.stringValue = proxyText
                    proxyExitLabel.toolTip = proxyText
                    proxyExitRow.isHidden = false
                } else {
                    proxyExitRow.isHidden = true
                }
            } else {
                probingLabel.isHidden = true
                directExitRow.isHidden = true
                proxyExitRow.isHidden = true
            }
        }

        let upSplit = Formatters.splitSpeed(bridge.isPaused ? 0 : snap.tx_bps)
        upValueLabel.stringValue = upSplit.value
        upUnitLabel.stringValue = upSplit.unit
        let upAvg = Formatters.formatSpeedCompactNoPerSec(snap.avg_tx_bps)
        upSubLabel.stringValue = "↑ \(Formatters.formatBytes(snap.total_tx)) • AVG: \(upAvg)"

        let downSplit = Formatters.splitSpeed(bridge.isPaused ? 0 : snap.rx_bps)
        downValueLabel.stringValue = downSplit.value
        downUnitLabel.stringValue = downSplit.unit
        let downAvg = Formatters.formatSpeedCompactNoPerSec(snap.avg_rx_bps)
        downSubLabel.stringValue = "↓ \(Formatters.formatBytes(snap.total_rx)) • AVG: \(downAvg)"

        let count = Int(min(snap.history_count, UInt32(NP_HISTORY_LEN)))
        var rxArr: [UInt64] = []
        var txArr: [UInt64] = []
        rxArr.reserveCapacity(count)
        txArr.reserveCapacity(count)

        withUnsafePointer(to: snap.history) { tuplePtr in
            tuplePtr.withMemoryRebound(to: np_speed_point_t.self, capacity: Int(NP_HISTORY_LEN)) { arr in
                for i in 0..<count {
                    rxArr.append(arr[i].rx_bps)
                    txArr.append(arr[i].tx_bps)
                }
            }
        }
        upSparkline.update(values: txArr)
        downSparkline.update(values: rxArr)
    }

    func reloadUsageAndApps() {
        let usage = bridge.queryToday24HourInterfaceUsage()
        up24Bars.update(values: usage.hours.map(\.tx), currentHourIndex: usage.currentHourIndex)
        down24Bars.update(values: usage.hours.map(\.rx), currentHourIndex: usage.currentHourIndex)
        up24TotalLabel.stringValue = Formatters.formatBytes(usage.totalTx)
        down24TotalLabel.stringValue = Formatters.formatBytes(usage.totalRx)

        let trackingOn = bridge.appTrackingEnabled
        appTrackingBtn.title = trackingOn
            ? L10n.tr("App 数据用量追踪 • On", "App Traffic • On")
            : L10n.tr("App 数据用量追踪 • Off", "App Traffic • Off")
        appTrackingBtn.contentTintColor = trackingOn ? NetPulseColors.accentBlue : .secondaryLabelColor
        scrollView.isHidden = !trackingOn
        trackingOffLabel.isHidden = trackingOn
        hideSystemBtn.isEnabled = trackingOn
        hideProxyBtn.isEnabled = trackingOn
        sortControl.isEnabled = trackingOn

        guard trackingOn else {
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

        AppSortMode.sort(&filtered, mode: bridge.appSortMode, groupProxyAtBottom: false)

        displayedItems = filtered
        tableView.reloadData()
    }

    private func startRefreshTimer() {
        stopRefreshTimer()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 1.0, repeating: .seconds(1), leeway: .milliseconds(80))
        timer.setEventHandler { [weak self] in
            self?.reloadUsageAndApps()
        }
        timer.resume()
        refreshTimer = timer
    }

    private func stopRefreshTimer() {
        refreshTimer?.cancel()
        refreshTimer = nil
    }

    // MARK: - Actions

    @objc private func togglePrivacy() {
        bridge.isPrivacyHidden.toggle()
        if bridge.isPrivacyHidden {
            probeTask?.cancel()
            probeTask = nil
            isProbing = false
        } else if lastProbeResult == nil && !bridge.isPaused {
            runNetworkProbe()
        }
        updateInterfaceSnapshot(bridge.latestSnapshot)
    }

    @objc private func refreshProbeClicked() {
        guard !bridge.isPrivacyHidden, !bridge.isPaused else { return }
        runNetworkProbe()
    }

    private func formatEndpoint(_ info: NetworkEndpointInfo) -> String {
        var parts: [String] = []
        if !info.ip.isEmpty {
            let geo = info.region.isEmpty ? info.ip : "\(info.ip) (\(info.region))"
            parts.append(geo)
        }
        if let ms = info.latencyMs {
            parts.append("\(ms)ms")
        }
        return parts.isEmpty ? L10n.tr("检测失败", "Failed") : parts.joined(separator: " · ")
    }

    private func runNetworkProbe() {
        probeTask?.cancel()
        isProbing = true
        updateInterfaceSnapshot(bridge.latestSnapshot)
        probeTask = NetworkProbe.probe { [weak self] result in
            guard let self else { return }
            self.isProbing = false
            self.lastProbeResult = result
            self.updateInterfaceSnapshot(self.bridge.latestSnapshot)
        }
    }

    @objc private func appRowClicked() {
        let row = tableView.clickedRow
        guard row >= 0 && row < displayedItems.count else { return }
        guard let menu = tableView.menu else { return }
        rowMenuHandler.populate(menu, for: displayedItems[row]) { [weak self] in
            self?.reloadUsageAndApps()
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
            self?.reloadUsageAndApps()
        }
    }

    @objc private func togglePause() {
        bridge.togglePause()
        updatePauseButtonAppearance()
        updateInterfaceSnapshot(bridge.latestSnapshot)
    }

    @objc private func toggleAppTracking() {
        bridge.appTrackingEnabled.toggle()
        reloadUsageAndApps()
    }

    @objc private func filterToggled() {
        bridge.hideSystemProcesses = (hideSystemBtn.state == .on)
        bridge.hideProxyProcesses = (hideProxyBtn.state == .on)
        reloadUsageAndApps()
    }

    @objc private func sortChanged() {
        bridge.appSortMode = AppSortMode(rawValue: sortControl.selectedSegment) ?? .total
        reloadUsageAndApps()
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
        let id = NSUserInterfaceItemIdentifier("AppTrafficRow")
        let rowView = (tableView.makeView(withIdentifier: id, owner: self) as? AppTrafficRowView) ?? {
            let v = AppTrafficRowView()
            v.identifier = id
            return v
        }()
        rowView.configure(with: displayedItems[row], sortMode: bridge.appSortMode)
        return rowView
    }

    #if DEBUG
    func applyPreviewData(
        snapshot: np_if_snapshot_t,
        probeResult: NetworkProbeResult,
        hourlyUsage: Today24HUsage,
        apps: [AppTrafficItem]
    ) {
        _ = self.view
        isProbing = false
        lastProbeResult = probeResult

        updateInterfaceSnapshot(snapshot)

        let ifaceBSD = Formatters.cString(snapshot.active_iface)
        let ip = Formatters.cString(snapshot.active_ip)
        let localText = [ip, ifaceBSD].filter { !$0.isEmpty }.joined(separator: " · ")
        privacyTextLabel.stringValue = localText
        probeRefreshBtn.isHidden = false
        probingLabel.isHidden = true

        directBadge.stringValue = probeResult.isProxyActive
            ? L10n.tr("正常出口", "Direct")
            : L10n.tr("公网出口", "Public")
        directExitLabel.stringValue = formatEndpoint(probeResult.direct)
        directExitRow.isHidden = false

        if probeResult.isProxyActive, let proxyInfo = probeResult.proxy {
            proxyExitLabel.stringValue = formatEndpoint(proxyInfo)
            proxyExitRow.isHidden = false
        } else {
            proxyExitRow.isHidden = true
        }

        up24Bars.update(values: hourlyUsage.hours.map(\.tx), currentHourIndex: hourlyUsage.currentHourIndex)
        down24Bars.update(values: hourlyUsage.hours.map(\.rx), currentHourIndex: hourlyUsage.currentHourIndex)
        up24TotalLabel.stringValue = Formatters.formatBytes(hourlyUsage.totalTx)
        down24TotalLabel.stringValue = Formatters.formatBytes(hourlyUsage.totalRx)

        appTrackingBtn.title = L10n.tr("App 数据用量追踪 • On", "App Traffic • On")
        appTrackingBtn.contentTintColor = NetPulseColors.accentBlue
        scrollView.isHidden = false
        trackingOffLabel.isHidden = true
        hideSystemBtn.isEnabled = true
        hideProxyBtn.isEnabled = true
        sortControl.isEnabled = true

        displayedItems = apps
        tableView.reloadData()
        view.layoutSubtreeIfNeeded()
    }
    #endif
}
