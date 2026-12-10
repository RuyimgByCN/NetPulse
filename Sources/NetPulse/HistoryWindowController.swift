import AppKit
import NetPulseShared

@MainActor
private final class TrafficBarChartView: NSView {
    struct BarPoint {
        let label: String
        let startTs: Int64
        let endTs: Int64
        let rx: UInt64
        let tx: UInt64
    }

    private var bars: [BarPoint] = []
    var selectedIndex: Int?
    var onSelectBar: ((Int?) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(bars: [BarPoint], selectedIndex: Int? = nil) {
        self.bars = bars
        self.selectedIndex = selectedIndex
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard !bars.isEmpty else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let padLeft: CGFloat = 12
        let padRight: CGFloat = 12
        let plotWidth = max(1, bounds.width - padLeft - padRight)
        guard pt.x >= padLeft && pt.x <= padLeft + plotWidth else { return }

        let idx = min(bars.count - 1, max(0, Int((pt.x - padLeft) / (plotWidth / CGFloat(bars.count)))))
        let next = (selectedIndex == idx) ? nil : idx
        selectedIndex = next
        needsDisplay = true
        onSelectBar?(next)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        ctx.setFillColor(NSColor.quaternaryLabelColor.withAlphaComponent(0.14).cgColor)
        ctx.fill(bounds)

        let padLeft: CGFloat = 12
        let padRight: CGFloat = 12
        let padTop: CGFloat = 20
        let padBottom: CGFloat = 22
        let plot = NSRect(
            x: padLeft,
            y: padBottom,
            width: max(1, bounds.width - padLeft - padRight),
            height: max(1, bounds.height - padTop - padBottom)
        )

        let maxVal = max(bars.map { $0.rx &+ $0.tx }.max() ?? 0, 1024)

        let peakStr = "\(L10n.tr("峰值", "Peak")) \(Formatters.formatBytes(maxVal))"
        let labelAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        let peakSize = (peakStr as NSString).size(withAttributes: labelAttrs)
        (peakStr as NSString).draw(at: NSPoint(x: bounds.width - peakSize.width - 10, y: bounds.height - 16), withAttributes: labelAttrs)

        let downLegend = L10n.tr("■ 下载", "■ Download") as NSString
        let downAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .medium),
            .foregroundColor: NSColor.systemBlue
        ]
        let downSize = downLegend.size(withAttributes: downAttrs)
        downLegend.draw(at: NSPoint(x: 10, y: bounds.height - 16), withAttributes: downAttrs)

        let upLegend = L10n.tr("■ 上传", "■ Upload") as NSString
        upLegend.draw(at: NSPoint(x: 10 + downSize.width + 12, y: bounds.height - 16), withAttributes: [
            .font: NSFont.systemFont(ofSize: 10, weight: .medium),
            .foregroundColor: NSColor.systemGreen
        ])

        guard !bars.isEmpty else { return }

        let slotWidth = plot.width / CGFloat(bars.count)
        let barWidth = max(3, min(22, slotWidth * 0.62))
        let labelStep = max(1, bars.count / 8)

        for (idx, bar) in bars.enumerated() {
            let total = bar.rx &+ bar.tx
            let slotX = plot.minX + slotWidth * CGFloat(idx)
            if selectedIndex == idx {
                ctx.setFillColor(NetPulseColors.accentBlue.withAlphaComponent(0.14).cgColor)
                ctx.fill(CGRect(x: slotX + 1, y: plot.minY, width: max(2, slotWidth - 2), height: plot.height))
            }
            let x = slotX + (slotWidth - barWidth) * 0.5
            let totalH = plot.height * CGFloat(Double(total) / Double(maxVal))
            let rxH = total > 0 ? totalH * CGFloat(Double(bar.rx) / Double(total)) : 0
            let txH = max(0, totalH - rxH)

            if rxH > 0 {
                ctx.setFillColor(NSColor.systemBlue.withAlphaComponent(0.85).cgColor)
                ctx.fill(CGRect(x: x, y: plot.minY, width: barWidth, height: rxH))
            }
            if txH > 0 {
                ctx.setFillColor(NSColor.systemGreen.withAlphaComponent(0.85).cgColor)
                ctx.fill(CGRect(x: x, y: plot.minY + rxH, width: barWidth, height: txH))
            }

            if idx % labelStep == 0 || idx == bars.count - 1 {
                let s = bar.label as NSString
                let sz = s.size(withAttributes: labelAttrs)
                let lx = min(bounds.width - sz.width - 4, max(4, x + barWidth * 0.5 - sz.width * 0.5))
                s.draw(at: NSPoint(x: lx, y: 4), withAttributes: labelAttrs)
            }
        }
    }
}

@MainActor
private final class HistoryAppRowView: NSTableCellView {
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let badgeLabel = NSTextField(labelWithString: L10n.tr("代理", "Proxy"))
    private let barBg = NSView()
    private let barFill = NSView()
    private let downLabel = NSTextField(labelWithString: "")
    private let upLabel = NSTextField(labelWithString: "")
    private let totalLabel = NSTextField(labelWithString: "")
    private var barWidthConstraint: NSLayoutConstraint?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        iconView.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        nameLabel.lineBreakMode = .byTruncatingTail

        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.font = .systemFont(ofSize: 9.5, weight: .semibold)
        badgeLabel.textColor = .systemOrange
        badgeLabel.wantsLayer = true
        badgeLabel.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.14).cgColor
        badgeLabel.layer?.cornerRadius = 4
        badgeLabel.alignment = .center

        barBg.translatesAutoresizingMaskIntoConstraints = false
        barBg.wantsLayer = true
        barBg.layer?.backgroundColor = NSColor.quaternaryLabelColor.withAlphaComponent(0.18).cgColor
        barBg.layer?.cornerRadius = 3

        barFill.translatesAutoresizingMaskIntoConstraints = false
        barFill.wantsLayer = true
        barFill.layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(0.8).cgColor
        barFill.layer?.cornerRadius = 3
        barBg.addSubview(barFill)

        downLabel.translatesAutoresizingMaskIntoConstraints = false
        downLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        downLabel.textColor = .secondaryLabelColor
        downLabel.alignment = .right

        upLabel.translatesAutoresizingMaskIntoConstraints = false
        upLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        upLabel.textColor = .secondaryLabelColor
        upLabel.alignment = .right

        totalLabel.translatesAutoresizingMaskIntoConstraints = false
        totalLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        totalLabel.alignment = .right

        addSubview(iconView)
        addSubview(nameLabel)
        addSubview(badgeLabel)
        addSubview(barBg)
        addSubview(downLabel)
        addSubview(upLabel)
        addSubview(totalLabel)

        let wConstraint = barFill.widthAnchor.constraint(equalToConstant: 0)
        barWidthConstraint = wConstraint

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 20),
            iconView.heightAnchor.constraint(equalToConstant: 20),

            nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            nameLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 190),

            badgeLabel.leadingAnchor.constraint(equalTo: nameLabel.trailingAnchor, constant: 6),
            badgeLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            badgeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 36),

            barBg.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 270),
            barBg.centerYAnchor.constraint(equalTo: centerYAnchor),
            barBg.widthAnchor.constraint(equalToConstant: 120),
            barBg.heightAnchor.constraint(equalToConstant: 6),

            barFill.leadingAnchor.constraint(equalTo: barBg.leadingAnchor),
            barFill.topAnchor.constraint(equalTo: barBg.topAnchor),
            barFill.bottomAnchor.constraint(equalTo: barBg.bottomAnchor),
            wConstraint,

            downLabel.trailingAnchor.constraint(equalTo: upLabel.leadingAnchor, constant: -14),
            downLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            downLabel.widthAnchor.constraint(equalToConstant: 78),

            upLabel.trailingAnchor.constraint(equalTo: totalLabel.leadingAnchor, constant: -14),
            upLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            upLabel.widthAnchor.constraint(equalToConstant: 78),

            totalLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            totalLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            totalLabel.widthAnchor.constraint(equalToConstant: 82)
        ])
    }

    func configure(with item: AppTrafficItem, maxMetric: UInt64, sortMode: AppSortMode) {
        iconView.image = AppIconCache.shared.icon(
            forBundlePath: item.bundlePath,
            isSystem: item.isSystem,
            isProxy: item.isProxy
        )
        nameLabel.stringValue = item.appName
        badgeLabel.isHidden = !item.isProxy
        downLabel.stringValue = "↓\(Formatters.formatBytes(item.totalRx))"
        upLabel.stringValue = "↑\(Formatters.formatBytes(item.totalTx))"
        totalLabel.stringValue = Formatters.formatBytes(item.totalBytes)

        let metric: UInt64
        switch sortMode {
        case .total:
            metric = item.totalBytes
            barFill.layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(0.8).cgColor
        case .download:
            metric = item.totalRx
            barFill.layer?.backgroundColor = NetPulseColors.downloadGreen.withAlphaComponent(0.85).cgColor
        case .upload:
            metric = item.totalTx
            barFill.layer?.backgroundColor = NetPulseColors.uploadPink.withAlphaComponent(0.85).cgColor
        }

        let ratio = maxMetric > 0 ? min(1.0, Double(metric) / Double(maxMetric)) : 0.0
        barWidthConstraint?.constant = CGFloat(120.0 * ratio)
    }
}

@MainActor
final class HistoryWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSMenuDelegate {
    private let bridge = NetCoreBridge.shared
    var onClose: (() -> Void)?

    private let periodControl = NSSegmentedControl(
        labels: [L10n.tr("今日", "Today"), L10n.tr("近 7 天", "7 Days"), L10n.tr("近 30 天", "30 Days")],
        trackingMode: .selectOne,
        target: nil,
        action: nil
    )
    private let excludeProxyBtn = NSButton(
        checkboxWithTitle: L10n.tr("排除代理进程（推荐，防重复计数）", "Exclude Proxy (Recommended)"),
        target: nil,
        action: nil
    )
    private let searchField = NSSearchField()
    private let drilldownBadgeBtn = NSButton(title: "", target: nil, action: nil)
    private let sortControl = NSSegmentedControl(
        labels: [L10n.tr("按总量", "Total"), L10n.tr("按下行", "Down"), L10n.tr("按上行", "Up")],
        trackingMode: .selectOne,
        target: nil,
        action: nil
    )
    private let kpiDownLabel = NSTextField(labelWithString: "0 B")
    private let kpiUpLabel = NSTextField(labelWithString: "0 B")
    private let kpiTotalLabel = NSTextField(labelWithString: "0 B")
    private let barChart = TrafficBarChartView()
    private let tableView = NSTableView()

    private var allItems: [AppTrafficItem] = []
    private var periodItems: [AppTrafficItem] = []
    private var bars: [TrafficBarChartView.BarPoint] = []
    private var selectedBarIndex: Int?
    private var filteredItems: [AppTrafficItem] = []
    private var maxAppMetric: UInt64 = 1
    private var sortMode: AppSortMode = .total
    private let rowMenuHandler = AppRowContextMenuHandler()

    convenience init() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 740, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = L10n.tr("NetPulse 流量历史统计", "NetPulse Traffic History")
        win.minSize = NSSize(width: 680, height: 480)
        win.center()
        self.init(window: win)
        win.delegate = self
        setupUI()
        reloadData()
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }

    private func setupUI() {
        guard let root = window?.contentView else { return }

        periodControl.translatesAutoresizingMaskIntoConstraints = false
        periodControl.selectedSegment = 0
        periodControl.target = self
        periodControl.action = #selector(reloadData)

        excludeProxyBtn.translatesAutoresizingMaskIntoConstraints = false
        excludeProxyBtn.state = .on
        excludeProxyBtn.target = self
        excludeProxyBtn.action = #selector(reloadData)

        let exportBtn = NSButton(title: L10n.tr("导出 CSV", "Export CSV"), target: self, action: #selector(exportCSV))
        exportBtn.translatesAutoresizingMaskIntoConstraints = false
        exportBtn.bezelStyle = .rounded

        let refreshBtn = NSButton(title: L10n.tr("刷新", "Refresh"), target: self, action: #selector(reloadData))
        refreshBtn.translatesAutoresizingMaskIntoConstraints = false
        refreshBtn.bezelStyle = .rounded

        let kpiStack = NSStackView(views: [
            makeKPIBox(title: L10n.tr("总下载", "Total Download"), valueLabel: kpiDownLabel, color: .systemBlue),
            makeKPIBox(title: L10n.tr("总上传", "Total Upload"), valueLabel: kpiUpLabel, color: .systemGreen),
            makeKPIBox(title: L10n.tr("总计流量", "Total Traffic"), valueLabel: kpiTotalLabel, color: .labelColor)
        ])
        kpiStack.translatesAutoresizingMaskIntoConstraints = false
        kpiStack.distribution = .fillEqually
        kpiStack.spacing = 12

        barChart.translatesAutoresizingMaskIntoConstraints = false
        barChart.onSelectBar = { [weak self] idx in
            self?.handleBarSelected(idx)
        }

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.placeholderString = L10n.tr("按应用名称筛选...", "Filter by app name...")
        searchField.delegate = self

        drilldownBadgeBtn.translatesAutoresizingMaskIntoConstraints = false
        drilldownBadgeBtn.bezelStyle = .rounded
        drilldownBadgeBtn.controlSize = .small
        drilldownBadgeBtn.contentTintColor = NetPulseColors.accentBlue
        drilldownBadgeBtn.target = self
        drilldownBadgeBtn.action = #selector(clearDrilldown)
        drilldownBadgeBtn.isHidden = true

        sortControl.translatesAutoresizingMaskIntoConstraints = false
        sortControl.segmentStyle = .rounded
        sortControl.selectedSegment = sortMode.rawValue
        sortControl.target = self
        sortControl.action = #selector(sortChanged)

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("HistoryCol"))
        col.resizingMask = .autoresizingMask
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.rowHeight = 34
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(historyRowClicked)

        let rowMenu = NSMenu()
        rowMenu.delegate = self
        tableView.menu = rowMenu

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        root.addSubview(periodControl)
        root.addSubview(excludeProxyBtn)
        root.addSubview(refreshBtn)
        root.addSubview(exportBtn)
        root.addSubview(kpiStack)
        root.addSubview(barChart)
        root.addSubview(searchField)
        root.addSubview(drilldownBadgeBtn)
        root.addSubview(sortControl)
        root.addSubview(scroll)

        NSLayoutConstraint.activate([
            periodControl.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            periodControl.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),

            excludeProxyBtn.centerYAnchor.constraint(equalTo: periodControl.centerYAnchor),
            excludeProxyBtn.leadingAnchor.constraint(equalTo: periodControl.trailingAnchor, constant: 16),

            exportBtn.centerYAnchor.constraint(equalTo: periodControl.centerYAnchor),
            exportBtn.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),

            refreshBtn.centerYAnchor.constraint(equalTo: periodControl.centerYAnchor),
            refreshBtn.trailingAnchor.constraint(equalTo: exportBtn.leadingAnchor, constant: -8),

            kpiStack.topAnchor.constraint(equalTo: periodControl.bottomAnchor, constant: 14),
            kpiStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            kpiStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            kpiStack.heightAnchor.constraint(equalToConstant: 58),

            barChart.topAnchor.constraint(equalTo: kpiStack.bottomAnchor, constant: 12),
            barChart.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            barChart.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            barChart.heightAnchor.constraint(equalToConstant: 140),

            searchField.topAnchor.constraint(equalTo: barChart.bottomAnchor, constant: 12),
            searchField.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            searchField.widthAnchor.constraint(equalToConstant: 210),

            drilldownBadgeBtn.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            drilldownBadgeBtn.leadingAnchor.constraint(equalTo: searchField.trailingAnchor, constant: 10),

            sortControl.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            sortControl.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),

            scroll.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16)
        ])
    }

    private func makeKPIBox(title: String, valueLabel: NSTextField, color: NSColor) -> NSView {
        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = 8
        box.borderWidth = 0.5
        box.borderColor = NSColor.separatorColor
        box.fillColor = NSColor.controlBackgroundColor

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 11)
        titleLabel.textColor = .secondaryLabelColor

        valueLabel.translatesAutoresizingMaskIntoConstraints = false
        valueLabel.font = .monospacedDigitSystemFont(ofSize: 17, weight: .bold)
        valueLabel.textColor = color

        box.addSubview(titleLabel)
        box.addSubview(valueLabel)
        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: box.topAnchor, constant: 8),
            titleLabel.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12),
            valueLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            valueLabel.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12)
        ])
        return box
    }

    @objc private func reloadData() {
        let cal = Calendar.current
        let now = Date()
        let startOfToday = cal.startOfDay(for: now)
        let excludeProxy = (excludeProxyBtn.state == .on)

        let startDate: Date
        let bucketSec: Int64
        let bucketCount: Int
        let fmt = DateFormatter()

        switch periodControl.selectedSegment {
        case 1:
            startDate = cal.date(byAdding: .day, value: -6, to: startOfToday) ?? startOfToday
            bucketSec = 86400
            bucketCount = 7
            fmt.dateFormat = "MM/dd"
        case 2:
            startDate = cal.date(byAdding: .day, value: -29, to: startOfToday) ?? startOfToday
            bucketSec = 86400
            bucketCount = 30
            fmt.dateFormat = "MM/dd"
        default:
            startDate = startOfToday
            bucketSec = 3600
            bucketCount = 24
            fmt.dateFormat = "HH:00"
        }

        let startTs = Int64(startDate.timeIntervalSince1970)
        let endTs = Int64(now.timeIntervalSince1970) + 3600

        selectedBarIndex = nil
        drilldownBadgeBtn.isHidden = true

        periodItems = bridge.queryApps(startTs: startTs, endTs: endTs, excludeProxy: excludeProxy, maxCount: 512)
        allItems = periodItems
        let buckets = bridge.queryBuckets(startTs: startTs, endTs: endTs, bucketSec: 3600, excludeProxy: excludeProxy, maxCount: 800)

        var bucketMap: [Int64: (rx: UInt64, tx: UInt64)] = [:]
        for b in buckets {
            let key: Int64
            if bucketSec == 3600 {
                key = b.bucketTs
            } else {
                let d = Date(timeIntervalSince1970: TimeInterval(b.bucketTs))
                key = Int64(cal.startOfDay(for: d).timeIntervalSince1970)
            }
            let prev = bucketMap[key] ?? (0, 0)
            bucketMap[key] = (prev.rx &+ b.bytesIn, prev.tx &+ b.bytesOut)
        }

        var newBars: [TrafficBarChartView.BarPoint] = []
        for i in 0..<bucketCount {
            let ts: Int64
            if bucketSec == 3600 {
                ts = startTs + Int64(i) * 3600
            } else {
                let d = cal.date(byAdding: .day, value: i, to: startDate) ?? startDate
                ts = Int64(d.timeIntervalSince1970)
            }
            let entry = bucketMap[ts]
            newBars.append(TrafficBarChartView.BarPoint(
                label: fmt.string(from: Date(timeIntervalSince1970: TimeInterval(ts))),
                startTs: ts,
                endTs: ts + bucketSec,
                rx: entry?.rx ?? 0,
                tx: entry?.tx ?? 0
            ))
        }
        self.bars = newBars
        barChart.update(bars: newBars, selectedIndex: nil)

        updateKPIsAndFilter()
    }

    private func handleBarSelected(_ idx: Int?) {
        selectedBarIndex = idx
        let excludeProxy = (excludeProxyBtn.state == .on)
        if let idx, idx >= 0 && idx < bars.count {
            let bar = bars[idx]
            drilldownBadgeBtn.title = "\(L10n.tr("时段", "Slot")): \(bar.label) ✕"
            drilldownBadgeBtn.isHidden = false
            allItems = bridge.queryApps(startTs: bar.startTs, endTs: bar.endTs, excludeProxy: excludeProxy, maxCount: 512)
        } else {
            drilldownBadgeBtn.isHidden = true
            allItems = periodItems
        }
        updateKPIsAndFilter()
    }

    @objc private func clearDrilldown() {
        selectedBarIndex = nil
        barChart.selectedIndex = nil
        barChart.needsDisplay = true
        drilldownBadgeBtn.isHidden = true
        allItems = periodItems
        updateKPIsAndFilter()
    }

    private func updateKPIsAndFilter() {
        var sumRx: UInt64 = 0
        var sumTx: UInt64 = 0
        for item in allItems {
            sumRx &+= item.totalRx
            sumTx &+= item.totalTx
        }
        kpiDownLabel.stringValue = Formatters.formatBytes(sumRx)
        kpiUpLabel.stringValue = Formatters.formatBytes(sumTx)
        kpiTotalLabel.stringValue = Formatters.formatBytes(sumRx &+ sumTx)

        applyFilter()
    }

    @objc private func historyRowClicked() {
        let row = tableView.clickedRow
        guard row >= 0 && row < filteredItems.count else { return }
        guard let menu = tableView.menu else { return }
        rowMenuHandler.populate(menu, for: filteredItems[row]) { [weak self] in
            self?.reloadData()
        }
        let rect = tableView.rect(ofRow: row)
        menu.popUp(positioning: nil, at: NSPoint(x: rect.midX, y: rect.midY), in: tableView)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let row = tableView.clickedRow
        guard row >= 0 && row < filteredItems.count else {
            menu.removeAllItems()
            return
        }
        rowMenuHandler.populate(menu, for: filteredItems[row]) { [weak self] in
            self?.reloadData()
        }
    }

    private func applyFilter() {
        let q = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var items = q.isEmpty ? allItems : allItems.filter { $0.appName.lowercased().contains(q) }
        AppSortMode.sort(&items, mode: sortMode, groupProxyAtBottom: false)
        filteredItems = items
        switch sortMode {
        case .total:
            maxAppMetric = filteredItems.map(\.totalBytes).max() ?? 1
        case .download:
            maxAppMetric = filteredItems.map(\.totalRx).max() ?? 1
        case .upload:
            maxAppMetric = filteredItems.map(\.totalTx).max() ?? 1
        }
        tableView.reloadData()
    }

    @objc private func sortChanged() {
        sortMode = AppSortMode(rawValue: sortControl.selectedSegment) ?? .total
        applyFilter()
    }

    func controlTextDidChange(_ obj: Notification) {
        applyFilter()
    }

    @objc private func exportCSV() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "netpulse_traffic.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        var csv = "app_name,app_key,is_proxy,is_system,bytes_in,bytes_out,total_bytes\n"
        for item in filteredItems {
            let name = item.appName.replacingOccurrences(of: "\"", with: "\"\"")
            let key = item.appKey.replacingOccurrences(of: "\"", with: "\"\"")
            csv += "\"\(name)\",\"\(key)\",\(item.isProxy ? 1 : 0),\(item.isSystem ? 1 : 0),\(item.totalRx),\(item.totalTx),\(item.totalBytes)\n"
        }
        try? csv.write(to: url, atomically: true, encoding: .utf8)
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        filteredItems.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0 && row < filteredItems.count else { return nil }
        let id = NSUserInterfaceItemIdentifier("HistoryAppRow")
        let rowView = (tableView.makeView(withIdentifier: id, owner: self) as? HistoryAppRowView) ?? {
            let v = HistoryAppRowView()
            v.identifier = id
            return v
        }()
        rowView.configure(with: filteredItems[row], maxMetric: maxAppMetric, sortMode: sortMode)
        return rowView
    }
}
