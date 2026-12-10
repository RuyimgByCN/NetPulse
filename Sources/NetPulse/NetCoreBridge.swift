import AppKit
import CIfSampler
import CNetCore
import Darwin
import Foundation
import NetPulseShared
import ServiceManagement
import UserNotifications

enum TrafficPeriod: Int {
    case live = 0
    case today = 1
    case week = 2
    case month = 3
}

enum AppSortMode: Int {
    case total = 0
    case download = 1
    case upload = 2

    static func sort(_ items: inout [AppTrafficItem], mode: AppSortMode, groupProxyAtBottom: Bool = false) {
        items.sort { a, b in
            if groupProxyAtBottom && a.isProxy != b.isProxy {
                return !a.isProxy
            }
            switch mode {
            case .total:
                if a.totalBytes != b.totalBytes { return a.totalBytes > b.totalBytes }
                if a.totalSpeed != b.totalSpeed { return a.totalSpeed > b.totalSpeed }
            case .download:
                if a.totalRx != b.totalRx { return a.totalRx > b.totalRx }
                if a.rxBps != b.rxBps { return a.rxBps > b.rxBps }
                if a.totalBytes != b.totalBytes { return a.totalBytes > b.totalBytes }
            case .upload:
                if a.totalTx != b.totalTx { return a.totalTx > b.totalTx }
                if a.txBps != b.txBps { return a.txBps > b.txBps }
                if a.totalBytes != b.totalBytes { return a.totalBytes > b.totalBytes }
            }
            return a.appName.localizedCaseInsensitiveCompare(b.appName) == .orderedAscending
        }
    }
}

enum FloatingAppSortMode: Int {
    case speed = 0
    case total = 1
    case download = 2
    case upload = 3

    static func sort(_ items: inout [AppTrafficItem], mode: FloatingAppSortMode) {
        switch mode {
        case .speed:
            items.sort { a, b in
                if a.totalSpeed != b.totalSpeed { return a.totalSpeed > b.totalSpeed }
                if a.totalBytes != b.totalBytes { return a.totalBytes > b.totalBytes }
                return a.appName.localizedCaseInsensitiveCompare(b.appName) == .orderedAscending
            }
        case .total:
            AppSortMode.sort(&items, mode: .total, groupProxyAtBottom: false)
        case .download:
            AppSortMode.sort(&items, mode: .download, groupProxyAtBottom: false)
        case .upload:
            AppSortMode.sort(&items, mode: .upload, groupProxyAtBottom: false)
        }
    }
}

struct AppTrafficItem {
    let appKey: String
    let appName: String
    let bundlePath: String
    let rxBps: UInt64
    let txBps: UInt64
    let totalRx: UInt64
    let totalTx: UInt64
    let isProxy: Bool
    let isSystem: Bool
    let procCount: UInt32

    var totalBytes: UInt64 { totalRx &+ totalTx }
    var totalSpeed: UInt64 { rxBps &+ txBps }
}

struct InterfaceItem {
    let name: String
    let ipv4: String
    let isPhysical: Bool
    let isUp: Bool
}

struct TimeBucketItem {
    let bucketTs: Int64
    let bytesIn: UInt64
    let bytesOut: UInt64
}

struct Today24HUsage {
    let hours: [(rx: UInt64, tx: UInt64)]
    let totalRx: UInt64
    let totalTx: UInt64
    let currentHourIndex: Int
}

@MainActor
final class NetCoreBridge {
    static let shared = NetCoreBridge()

    private enum Keys {
        static let interfaceMode = "np_interface_mode"
        static let specificInterface = "np_specific_interface"
        static let customProxyTokens = "np_custom_proxy_tokens"
        static let compactStatusUnits = "np_compact_status_units"
        static let hideSystemProcesses = "np_hide_system_processes"
        static let hideProxyProcesses = "np_hide_proxy_processes"
        static let retentionDays = "np_retention_days"
        static let privacyHidden = "np_privacy_hidden"
        static let appTrackingEnabled = "np_app_tracking_enabled"
        static let appSortMode = "np_app_sort_mode"
        static let ignoredProxyTokens = "np_ignored_proxy_tokens"
        static let useBitsPerSecond = "np_use_bits_per_sec"
        static let dimIdleStatusBar = "np_dim_idle_status"
        static let highlightHighTraffic = "np_highlight_high_traffic"
        static let highlightThresholdMBps = "np_highlight_threshold_mbps"
        static let dailyQuotaGB = "np_daily_quota_gb"
        static let monthlyQuotaGB = "np_monthly_quota_gb"
        static let lastQuotaNotifyMap = "np_last_quota_notify_map"
        static let showMenuBarSpeed = "np_show_menu_bar_speed"
        static let showStatusBarArrows = "np_show_status_bar_arrows"
        static let showFloatingWindow = "np_show_floating_window"
        static let showFloatingArrows = "np_show_floating_arrows"
        static let floatingWindowPosX = "np_floating_window_x"
        static let floatingWindowPosY = "np_floating_window_y"
        static let floatingWindowHasPos = "np_floating_window_has_pos"
        static let floatingAppSortMode = "np_floating_app_sort_mode"
        static let appLanguage = L10n.languageDefaultsKey
    }

    private var ifSampler: OpaquePointer?
    private var procResolver: OpaquePointer?
    private var trafficDB: OpaquePointer?
    private var nettopEngine: OpaquePointer?

    private var tickTimer: DispatchSourceTimer?
    private var flushTimer: DispatchSourceTimer?
    private var lastPruneDay: Int = -1
    private var isPopoverVisible = false

    private(set) var isPaused = false
    private(set) var latestSnapshot = np_if_snapshot_t()
    let dbURL: URL

    var onInterfaceTick: ((np_if_snapshot_t) -> Void)?
    var onPreferencesChanged: (() -> Void)?
    var onPauseStateChanged: ((Bool) -> Void)?
    var onLanguageChanged: (() -> Void)?

    // MARK: - Preferences

    var interfaceMode: Int32 {
        get { Int32(UserDefaults.standard.integer(forKey: Keys.interfaceMode)) }
        set {
            UserDefaults.standard.set(Int(newValue), forKey: Keys.interfaceMode)
            applyInterfaceMode()
        }
    }

    var specificInterfaceName: String {
        get { UserDefaults.standard.string(forKey: Keys.specificInterface) ?? "" }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.specificInterface)
            applyInterfaceMode()
        }
    }

    var customProxyTokens: String {
        get { UserDefaults.standard.string(forKey: Keys.customProxyTokens) ?? "" }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.customProxyTokens)
            if let resolver = procResolver {
                newValue.withCString { cstr in
                    np_proc_resolver_set_custom_proxies(resolver, cstr)
                }
            }
            onPreferencesChanged?()
        }
    }

    var ignoredProxyTokens: String {
        get { UserDefaults.standard.string(forKey: Keys.ignoredProxyTokens) ?? "" }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.ignoredProxyTokens)
            if let resolver = procResolver {
                newValue.withCString { cstr in
                    np_proc_resolver_set_ignored_proxies(resolver, cstr)
                }
            }
            onPreferencesChanged?()
        }
    }

    var useBitsPerSecond: Bool {
        get { UserDefaults.standard.bool(forKey: Keys.useBitsPerSecond) }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.useBitsPerSecond)
            onInterfaceTick?(latestSnapshot)
            onPreferencesChanged?()
        }
    }

    var dimIdleStatusBar: Bool {
        get { UserDefaults.standard.bool(forKey: Keys.dimIdleStatusBar) }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.dimIdleStatusBar)
            onInterfaceTick?(latestSnapshot)
        }
    }

    var highlightHighTraffic: Bool {
        get {
            if UserDefaults.standard.object(forKey: Keys.highlightHighTraffic) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: Keys.highlightHighTraffic)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.highlightHighTraffic)
            onInterfaceTick?(latestSnapshot)
        }
    }

    var highlightThresholdMBps: Double {
        get {
            let v = UserDefaults.standard.double(forKey: Keys.highlightThresholdMBps)
            return v > 0 ? v : 2.0
        }
        set {
            UserDefaults.standard.set(max(0.1, newValue), forKey: Keys.highlightThresholdMBps)
            onInterfaceTick?(latestSnapshot)
        }
    }

    var highlightThresholdBps: UInt64 {
        guard highlightHighTraffic else { return 0 }
        return UInt64(max(0.1, highlightThresholdMBps) * 1024.0 * 1024.0)
    }

    var dailyQuotaGB: Double {
        get { max(0.0, UserDefaults.standard.double(forKey: Keys.dailyQuotaGB)) }
        set {
            UserDefaults.standard.set(max(0.0, newValue), forKey: Keys.dailyQuotaGB)
            if newValue > 0 { requestNotificationPermissionIfNeeded() }
        }
    }

    var monthlyQuotaGB: Double {
        get { max(0.0, UserDefaults.standard.double(forKey: Keys.monthlyQuotaGB)) }
        set {
            UserDefaults.standard.set(max(0.0, newValue), forKey: Keys.monthlyQuotaGB)
            if newValue > 0 { requestNotificationPermissionIfNeeded() }
        }
    }

    var compactStatusUnits: Bool {
        get { UserDefaults.standard.bool(forKey: Keys.compactStatusUnits) }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.compactStatusUnits)
            onInterfaceTick?(latestSnapshot)
            onPreferencesChanged?()
        }
    }

    var hideSystemProcesses: Bool {
        get { UserDefaults.standard.bool(forKey: Keys.hideSystemProcesses) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.hideSystemProcesses) }
    }

    var hideProxyProcesses: Bool {
        get { UserDefaults.standard.bool(forKey: Keys.hideProxyProcesses) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.hideProxyProcesses) }
    }

    var appSortMode: AppSortMode {
        get {
            AppSortMode(rawValue: UserDefaults.standard.integer(forKey: Keys.appSortMode)) ?? .total
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: Keys.appSortMode)
        }
    }

    var showMenuBarSpeed: Bool {
        get {
            if UserDefaults.standard.object(forKey: Keys.showMenuBarSpeed) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: Keys.showMenuBarSpeed)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.showMenuBarSpeed)
            onPreferencesChanged?()
        }
    }

    var showStatusBarArrows: Bool {
        get { UserDefaults.standard.bool(forKey: Keys.showStatusBarArrows) }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.showStatusBarArrows)
            onPreferencesChanged?()
            onInterfaceTick?(latestSnapshot)
        }
    }

    var showFloatingWindow: Bool {
        get { UserDefaults.standard.bool(forKey: Keys.showFloatingWindow) }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.showFloatingWindow)
            onPreferencesChanged?()
        }
    }

    var showFloatingArrows: Bool {
        get { UserDefaults.standard.bool(forKey: Keys.showFloatingArrows) }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.showFloatingArrows)
            onPreferencesChanged?()
            onInterfaceTick?(latestSnapshot)
        }
    }

    var appLanguage: AppLanguage {
        get { L10n.current }
        set {
            L10n.current = newValue
            onLanguageChanged?()
        }
    }

    var floatingWindowOrigin: NSPoint? {
        get {
            guard UserDefaults.standard.bool(forKey: Keys.floatingWindowHasPos) else {
                return nil
            }
            let x = UserDefaults.standard.double(forKey: Keys.floatingWindowPosX)
            let y = UserDefaults.standard.double(forKey: Keys.floatingWindowPosY)
            return NSPoint(x: x, y: y)
        }
        set {
            if let origin = newValue {
                UserDefaults.standard.set(Double(origin.x), forKey: Keys.floatingWindowPosX)
                UserDefaults.standard.set(Double(origin.y), forKey: Keys.floatingWindowPosY)
                UserDefaults.standard.set(true, forKey: Keys.floatingWindowHasPos)
            } else {
                UserDefaults.standard.set(false, forKey: Keys.floatingWindowHasPos)
            }
        }
    }

    var floatingAppSortMode: FloatingAppSortMode {
        get {
            FloatingAppSortMode(rawValue: UserDefaults.standard.integer(forKey: Keys.floatingAppSortMode)) ?? .speed
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: Keys.floatingAppSortMode)
        }
    }

    var isPrivacyHidden: Bool {
        get {
            if UserDefaults.standard.object(forKey: Keys.privacyHidden) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: Keys.privacyHidden)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.privacyHidden)
            onPreferencesChanged?()
        }
    }

    var appTrackingEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: Keys.appTrackingEnabled) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: Keys.appTrackingEnabled)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.appTrackingEnabled)
            if let engine = nettopEngine {
                if newValue {
                    if !isPaused {
                        np_nettop_start(engine, 1)
                        np_nettop_resume(engine)
                    }
                } else {
                    np_nettop_stop(engine)
                    malloc_zone_pressure_relief(nil, 0)
                }
            }
            onPreferencesChanged?()
        }
    }

    var retentionDays: Int {
        get {
            let val = UserDefaults.standard.integer(forKey: Keys.retentionDays)
            return val > 0 ? val : 90
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.retentionDays)
            pruneIfNeeded(force: true)
        }
    }

    var launchAtLoginEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    func setLaunchAtLogin(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    // MARK: - Init & Lifecycle

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = appSupport.appendingPathComponent("NetPulse", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.dbURL = dir.appendingPathComponent("traffic.db")

        self.ifSampler = np_if_sampler_create()
        self.procResolver = np_proc_resolver_create()
        self.trafficDB = dbURL.path.withCString { np_db_open($0) }
        self.nettopEngine = np_nettop_create(procResolver, trafficDB)

        applyInterfaceMode()
        if let resolver = procResolver {
            if !customProxyTokens.isEmpty {
                customProxyTokens.withCString { np_proc_resolver_set_custom_proxies(resolver, $0) }
            }
            if !ignoredProxyTokens.isEmpty {
                ignoredProxyTokens.withCString { np_proc_resolver_set_ignored_proxies(resolver, $0) }
            }
        }
    }

    func start() {
        if appTrackingEnabled, let engine = nettopEngine {
            np_nettop_start(engine, 1)
        }

        if tickTimer == nil {
            let t = DispatchSource.makeTimerSource(queue: .main)
            t.schedule(deadline: .now() + 0.1, repeating: .seconds(1), leeway: .milliseconds(50))
            t.setEventHandler { [weak self] in
                self?.performTick()
            }
            t.resume()
            tickTimer = t
        }

        if flushTimer == nil {
            let f = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
            f.schedule(deadline: .now() + 60.0, repeating: .seconds(60), leeway: .seconds(5))
            f.setEventHandler { [weak self] in
                Task { @MainActor [weak self] in
                    self?.flushAndPrune()
                }
            }
            f.resume()
            flushTimer = f
        }
    }

    func shutdown() {
        tickTimer?.cancel()
        tickTimer = nil

        flushTimer?.cancel()
        flushTimer = nil

        if let engine = nettopEngine {
            np_nettop_destroy(engine)
            nettopEngine = nil
        }
        if let db = trafficDB {
            np_db_close(db)
            trafficDB = nil
        }
        if let resolver = procResolver {
            np_proc_resolver_destroy(resolver)
            procResolver = nil
        }
        if let sampler = ifSampler {
            np_if_sampler_destroy(sampler)
            ifSampler = nil
        }
    }

    func togglePause() {
        isPaused.toggle()
        if isPaused {
            if let engine = nettopEngine, appTrackingEnabled {
                np_nettop_pause(engine)
            }
            if let db = trafficDB {
                np_db_flush(db)
            }
        } else {
            if let sampler = ifSampler {
                np_if_sampler_reset_baseline(sampler)
            }
            if let engine = nettopEngine, appTrackingEnabled {
                np_nettop_start(engine, 1)
                np_nettop_resume(engine)
            }
        }
        onPauseStateChanged?(isPaused)
        onInterfaceTick?(latestSnapshot)
    }

    func setPopoverVisible(_ visible: Bool) {
        isPopoverVisible = visible
    }

    func handleWillSleep() {
        if appTrackingEnabled, let engine = nettopEngine {
            np_nettop_pause(engine)
        }
        if let db = trafficDB {
            np_db_flush(db)
        }
        if let sampler = ifSampler {
            np_if_sampler_reset_baseline(sampler)
        }
    }

    func handleDidWake() {
        if let sampler = ifSampler {
            np_if_sampler_reset_baseline(sampler)
        }
        if !isPaused && appTrackingEnabled, let engine = nettopEngine {
            np_nettop_resume(engine)
        }
    }

    private func applyInterfaceMode() {
        guard let sampler = ifSampler else { return }
        let mode = np_iface_mode_t(rawValue: UInt32(max(0, min(2, interfaceMode))))
        specificInterfaceName.withCString { cstr in
            np_if_sampler_set_mode(sampler, mode, cstr)
        }
        onPreferencesChanged?()
    }

    private func performTick() {
        if isPaused {
            return
        }
        guard let sampler = ifSampler else { return }
        var snap = np_if_snapshot_t()
        np_if_sampler_tick(sampler, &snap)
        latestSnapshot = snap

        if let db = trafficDB, (snap.delta_rx > 0 || snap.delta_tx > 0) {
            let nowSec = Int64(Date().timeIntervalSince1970)
            np_db_record_iface_delta(db, nowSec, snap.delta_rx, snap.delta_tx)
        }

        onInterfaceTick?(snap)
    }

    private func flushAndPrune() {
        if let db = trafficDB {
            np_db_flush(db)
        }
        pruneIfNeeded(force: false)
        checkQuotas()
        malloc_zone_pressure_relief(nil, 0)
    }

    func toggleProxyClassification(for item: AppTrafficItem) {
        let candidate: String
        if !item.appName.isEmpty {
            candidate = item.appName
        } else {
            candidate = URL(fileURLWithPath: item.appKey).lastPathComponent
        }
        let token = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }

        var customList = splitTokens(customProxyTokens)
        var ignoredList = splitTokens(ignoredProxyTokens)
        let lowerToken = token.lowercased()

        if !item.isProxy {
            ignoredList.removeAll { lowerToken.contains($0.lowercased()) || $0.lowercased() == lowerToken }
            if !customList.contains(where: { $0.caseInsensitiveCompare(token) == .orderedSame }) {
                customList.append(token)
            }
        } else {
            customList.removeAll { lowerToken.contains($0.lowercased()) || $0.lowercased() == lowerToken }
            let stillBuiltin = token.withCString { np_proc_is_proxy_name(nil, $0) }
            if stillBuiltin && !ignoredList.contains(where: { $0.caseInsensitiveCompare(token) == .orderedSame }) {
                ignoredList.append(token)
            }
        }

        ignoredProxyTokens = ignoredList.joined(separator: ", ")
        customProxyTokens = customList.joined(separator: ", ")
    }

    private func splitTokens(_ csv: String) -> [String] {
        csv.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    func requestNotificationPermissionIfNeeded() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func checkQuotas() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        guard dailyQuotaGB > 0 || monthlyQuotaGB > 0 else { return }

        let now = Date()
        if dailyQuotaGB > 0 {
            let today = queryToday24HourInterfaceUsage()
            let used = today.totalRx &+ today.totalTx
            let limit = UInt64(dailyQuotaGB * 1024.0 * 1024.0 * 1024.0)
            let dayFmt = DateFormatter()
            dayFmt.dateFormat = "yyyy-MM-dd"
            let dayKey = dayFmt.string(from: now)
            evaluateQuota(
                scopeKey: "day_\(dayKey)",
                titlePrefix: L10n.tr("今日流量提醒", "Daily Data Quota Alert"),
                used: used,
                limit: limit
            )
        }

        if monthlyQuotaGB > 0 {
            let month = queryThisMonthInterfaceUsage()
            let used = month.totalRx &+ month.totalTx
            let limit = UInt64(monthlyQuotaGB * 1024.0 * 1024.0 * 1024.0)
            let monthFmt = DateFormatter()
            monthFmt.dateFormat = "yyyy-MM"
            let monthKey = monthFmt.string(from: now)
            evaluateQuota(
                scopeKey: "month_\(monthKey)",
                titlePrefix: L10n.tr("本月流量提醒", "Monthly Data Quota Alert"),
                used: used,
                limit: limit
            )
        }
    }

    private func evaluateQuota(scopeKey: String, titlePrefix: String, used: UInt64, limit: UInt64) {
        guard limit > 0 else { return }
        let ratio = Double(used) / Double(limit)
        let threshold: Int
        if ratio >= 1.0 {
            threshold = 100
        } else if ratio >= 0.8 {
            threshold = 80
        } else {
            return
        }

        var sentMap = (UserDefaults.standard.dictionary(forKey: Keys.lastQuotaNotifyMap) as? [String: Int]) ?? [:]
        let prev = sentMap[scopeKey] ?? 0
        if prev >= threshold {
            return
        }
        sentMap[scopeKey] = threshold
        if sentMap.count > 16 {
            sentMap = [scopeKey: threshold]
        }
        UserDefaults.standard.set(sentMap, forKey: Keys.lastQuotaNotifyMap)

        let content = UNMutableNotificationContent()
        content.title = L10n.tr("\(titlePrefix)（已达 \(threshold)%）", "\(titlePrefix) (\(threshold)% Used)")
        content.body = L10n.tr(
            "当前物理网卡已用 \(Formatters.formatBytes(used)) / 配额 \(Formatters.formatBytes(limit))",
            "Physical interface used \(Formatters.formatBytes(used)) / Quota \(Formatters.formatBytes(limit))"
        )
        content.sound = .default
        let req = UNNotificationRequest(identifier: "netpulse_quota_\(scopeKey)_\(threshold)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    private func pruneIfNeeded(force: Bool) {
        guard let db = trafficDB else { return }
        let day = Calendar.current.component(.day, from: Date())
        if !force && day == lastPruneDay {
            return
        }
        lastPruneDay = day
        let cutoff = Int64(Date().timeIntervalSince1970) - Int64(retentionDays) * 86400
        np_db_prune_older_than(db, cutoff)
    }

    // MARK: - Queries

    func listInterfaces() -> [InterfaceItem] {
        let cap = Int(NP_MAX_IFACES)
        var raw = Array(repeating: np_iface_info_t(), count: cap)
        let count = Int(np_if_sampler_list_interfaces(&raw, UInt32(cap)))
        return raw.prefix(count).map { info in
            InterfaceItem(
                name: Formatters.cString(info.name),
                ipv4: Formatters.cString(info.ipv4),
                isPhysical: info.is_physical,
                isUp: info.is_up
            )
        }
    }

    func queryToday24HourInterfaceUsage() -> Today24HUsage {
        let cal = Calendar.current
        let now = Date()
        let startOfDay = cal.startOfDay(for: now)
        let startTs = Int64(startOfDay.timeIntervalSince1970)
        let endTs = startTs + 86400
        let currentHour = cal.component(.hour, from: now)

        var hours: [(rx: UInt64, tx: UInt64)] = Array(repeating: (0, 0), count: 24)
        var totalRx: UInt64 = 0
        var totalTx: UInt64 = 0

        if let db = trafficDB {
            var raw = Array(repeating: np_time_bucket_t(), count: 32)
            let count = Int(np_db_query_iface_buckets(db, startTs, endTs, 3600, &raw, 32))
            for i in 0..<count {
                let b = raw[i]
                let idx = Int((b.bucket_ts - startTs) / 3600)
                if idx >= 0 && idx < 24 {
                    hours[idx] = (hours[idx].rx &+ b.bytes_in, hours[idx].tx &+ b.bytes_out)
                }
                totalRx &+= b.bytes_in
                totalTx &+= b.bytes_out
            }
        }

        return Today24HUsage(hours: hours, totalRx: totalRx, totalTx: totalTx, currentHourIndex: currentHour)
    }

    func queryThisMonthInterfaceUsage() -> (totalRx: UInt64, totalTx: UInt64) {
        let cal = Calendar.current
        let now = Date()
        let comps = cal.dateComponents([.year, .month], from: now)
        let startOfMonth = cal.date(from: comps) ?? cal.startOfDay(for: now)
        let startTs = Int64(startOfMonth.timeIntervalSince1970)
        let endTs = Int64(now.timeIntervalSince1970) + 3600

        var totalRx: UInt64 = 0
        var totalTx: UInt64 = 0
        if let db = trafficDB {
            var raw = Array(repeating: np_time_bucket_t(), count: 64)
            let count = Int(np_db_query_iface_buckets(db, startTs, endTs, 86400, &raw, 64))
            for i in 0..<count {
                totalRx &+= raw[i].bytes_in
                totalTx &+= raw[i].bytes_out
            }
        }
        return (totalRx, totalTx)
    }

    func queryLiveApps(maxCount: Int = 256) -> [AppTrafficItem] {
        guard appTrackingEnabled, let engine = nettopEngine else { return [] }
        var raw = Array(repeating: np_app_traffic_t(), count: maxCount)
        let count = Int(np_nettop_get_snapshot(engine, &raw, UInt32(maxCount)))
        return raw.prefix(count).map(mapAppTraffic)
    }

    func queryTodayMergedApps(maxCount: Int = 256) -> [AppTrafficItem] {
        let live = queryLiveApps(maxCount: maxCount)
        let today = queryApps(period: .today, excludeProxy: false, maxCount: maxCount)

        var merged: [String: AppTrafficItem] = [:]
        merged.reserveCapacity(today.count + live.count)

        for item in today {
            merged[item.appKey] = item
        }
        for item in live {
            if let existing = merged[item.appKey] {
                merged[item.appKey] = AppTrafficItem(
                    appKey: item.appKey,
                    appName: item.appName,
                    bundlePath: item.bundlePath.isEmpty ? existing.bundlePath : item.bundlePath,
                    rxBps: item.rxBps,
                    txBps: item.txBps,
                    totalRx: max(existing.totalRx, item.totalRx),
                    totalTx: max(existing.totalTx, item.totalTx),
                    isProxy: item.isProxy,
                    isSystem: item.isSystem,
                    procCount: item.procCount
                )
            } else {
                merged[item.appKey] = item
            }
        }
        return Array(merged.values)
    }

    func queryApps(period: TrafficPeriod, excludeProxy: Bool = false, maxCount: Int = 256) -> [AppTrafficItem] {
        if period == .live {
            return queryLiveApps(maxCount: maxCount)
        }
        let (start, end) = timeRange(for: period)
        return queryApps(startTs: start, endTs: end, excludeProxy: excludeProxy, maxCount: maxCount)
    }

    func queryApps(startTs: Int64, endTs: Int64, excludeProxy: Bool, maxCount: Int = 512) -> [AppTrafficItem] {
        guard let db = trafficDB else { return [] }
        var raw = Array(repeating: np_app_traffic_t(), count: maxCount)
        let count = Int(np_db_query_apps(db, startTs, endTs, excludeProxy, &raw, UInt32(maxCount)))
        return raw.prefix(count).map(mapAppTraffic)
    }

    func queryBuckets(startTs: Int64, endTs: Int64, bucketSec: Int64, excludeProxy: Bool, maxCount: Int = 800) -> [TimeBucketItem] {
        guard let db = trafficDB else { return [] }
        var raw = Array(repeating: np_time_bucket_t(), count: maxCount)
        let count = Int(np_db_query_buckets(db, startTs, endTs, bucketSec, excludeProxy, &raw, UInt32(maxCount)))
        return raw.prefix(count).map { b in
            TimeBucketItem(bucketTs: b.bucket_ts, bytesIn: b.bytes_in, bytesOut: b.bytes_out)
        }
    }

    func clearHistory() -> Bool {
        guard let db = trafficDB else { return false }
        return np_db_clear_all(db)
    }

    func timeRange(for period: TrafficPeriod) -> (Int64, Int64) {
        let cal = Calendar.current
        let now = Date()
        let startOfToday = cal.startOfDay(for: now)
        let endTs = Int64(now.timeIntervalSince1970) + 3600
        switch period {
        case .live:
            return (0, endTs)
        case .today:
            return (Int64(startOfToday.timeIntervalSince1970), endTs)
        case .week:
            let start = cal.date(byAdding: .day, value: -6, to: startOfToday) ?? startOfToday
            return (Int64(start.timeIntervalSince1970), endTs)
        case .month:
            let start = cal.date(byAdding: .day, value: -29, to: startOfToday) ?? startOfToday
            return (Int64(start.timeIntervalSince1970), endTs)
        }
    }

    private func mapAppTraffic(_ c: np_app_traffic_t) -> AppTrafficItem {
        AppTrafficItem(
            appKey: Formatters.cString(c.app_key),
            appName: Formatters.cString(c.app_name),
            bundlePath: Formatters.cString(c.bundle_path),
            rxBps: c.rx_bps,
            txBps: c.tx_bps,
            totalRx: c.total_rx,
            totalTx: c.total_tx,
            isProxy: c.is_proxy,
            isSystem: c.is_system,
            procCount: c.proc_count
        )
    }
}
