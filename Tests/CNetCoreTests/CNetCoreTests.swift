import XCTest
@testable import CIfSampler
@testable import CNetCore

final class CNetCoreTests: XCTestCase {
    func testPhysicalInterfaceFiltering() {
        XCTAssertTrue(np_if_is_physical_name("en0"))
        XCTAssertTrue(np_if_is_physical_name("en1"))
        XCTAssertTrue(np_if_is_physical_name("en12"))

        XCTAssertFalse(np_if_is_physical_name(nil))
        XCTAssertFalse(np_if_is_physical_name(""))
        XCTAssertFalse(np_if_is_physical_name("lo0"))
        XCTAssertFalse(np_if_is_physical_name("utun0"))
        XCTAssertFalse(np_if_is_physical_name("utun4"))
        XCTAssertFalse(np_if_is_physical_name("feth9518"))
        XCTAssertFalse(np_if_is_physical_name("awdl0"))
        XCTAssertFalse(np_if_is_physical_name("llw0"))
        XCTAssertFalse(np_if_is_physical_name("bridge0"))
        XCTAssertFalse(np_if_is_physical_name("gif0"))
        XCTAssertFalse(np_if_is_physical_name("stf0"))
        XCTAssertFalse(np_if_is_physical_name("ipsec0"))
        XCTAssertFalse(np_if_is_physical_name("XHC20"))
    }

    func testNettopCSVLineParsing() {
        var name = [CChar](repeating: 0, count: Int(NP_MAX_APP_NAME))
        var pid: Int32 = 0
        var rx: UInt64 = 0
        var tx: UInt64 = 0

        let header = ",bytes_in,bytes_out,"
        XCTAssertEqual(np_nettop_parse_csv_line(header, header.utf8.count, &name, name.count, &pid, &rx, &tx), 1)

        let std = "verge-mihomo.851,57771037,57829385,"
        XCTAssertEqual(np_nettop_parse_csv_line(std, std.utf8.count, &name, name.count, &pid, &rx, &tx), 2)
        XCTAssertEqual(String(cString: name), "verge-mihomo")
        XCTAssertEqual(pid, 851)
        XCTAssertEqual(rx, 57771037)
        XCTAssertEqual(tx, 57829385)

        let utf8Line = "汽水音乐.92490,50313620,4868236,"
        XCTAssertEqual(np_nettop_parse_csv_line(utf8Line, utf8Line.utf8.count, &name, name.count, &pid, &rx, &tx), 2)
        XCTAssertEqual(String(cString: name), "汽水音乐")
        XCTAssertEqual(pid, 92490)
        XCTAssertEqual(rx, 50313620)
        XCTAssertEqual(tx, 4868236)

        let spaced = "Google Chrome H.4879,127038,67947,"
        XCTAssertEqual(np_nettop_parse_csv_line(spaced, spaced.utf8.count, &name, name.count, &pid, &rx, &tx), 2)
        XCTAssertEqual(String(cString: name), "Google Chrome H")
        XCTAssertEqual(pid, 4879)
        XCTAssertEqual(rx, 127038)
        XCTAssertEqual(tx, 67947)

        let commaAndDot = "App, Inc. v2.1234,100,200,"
        XCTAssertEqual(np_nettop_parse_csv_line(commaAndDot, commaAndDot.utf8.count, &name, name.count, &pid, &rx, &tx), 2)
        XCTAssertEqual(String(cString: name), "App, Inc. v2")
        XCTAssertEqual(pid, 1234)
        XCTAssertEqual(rx, 100)
        XCTAssertEqual(tx, 200)
    }

    func testExtractOutermostApp() {
        var bundle = [CChar](repeating: 0, count: Int(NP_MAX_BUNDLE_PATH))
        let helperPath = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"
        XCTAssertTrue(np_proc_extract_outermost_app(helperPath, &bundle, bundle.count))
        XCTAssertEqual(String(cString: bundle), "/Applications/Google Chrome.app")

        let plainPath = "/usr/sbin/mDNSResponder"
        XCTAssertFalse(np_proc_extract_outermost_app(plainPath, &bundle, bundle.count))
    }

    func testProxyDetection() {
        let resolver = np_proc_resolver_create()
        XCTAssertNotNil(resolver)
        defer { np_proc_resolver_destroy(resolver) }

        XCTAssertTrue(np_proc_is_proxy_name(resolver, "verge-mihomo"))
        XCTAssertTrue(np_proc_is_proxy_name(resolver, "Clash Verge"))
        XCTAssertTrue(np_proc_is_proxy_name(resolver, "zerotier-one"))
        XCTAssertFalse(np_proc_is_proxy_name(resolver, "Google Chrome"))
        XCTAssertFalse(np_proc_is_proxy_name(resolver, "Safari"))

        np_proc_resolver_set_custom_proxies(resolver, "my-custom-vpn, another-proxy")
        XCTAssertTrue(np_proc_is_proxy_name(resolver, "my-custom-vpn"))
        XCTAssertTrue(np_proc_is_proxy_name(resolver, "ANOTHER-PROXY-helper"))
    }

    func testProxyIgnoreOverride() {
        let resolver = np_proc_resolver_create()
        XCTAssertNotNil(resolver)
        defer { np_proc_resolver_destroy(resolver) }

        XCTAssertTrue(np_proc_is_proxy_name(resolver, "zerotier-one"))
        np_proc_resolver_set_ignored_proxies(resolver, "zerotier-one")
        XCTAssertFalse(np_proc_is_proxy_name(resolver, "zerotier-one"))
        np_proc_resolver_set_ignored_proxies(resolver, "")
        XCTAssertTrue(np_proc_is_proxy_name(resolver, "zerotier-one"))
    }

    func testTrafficDBAggregationAndQueries() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("netpulse_test_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let dbPath = tmpDir.appendingPathComponent("traffic.db").path
        let db = dbPath.withCString { np_db_open($0) }
        XCTAssertNotNil(db)
        defer { np_db_close(db) }

        let hour1: Int64 = 472223 * 3600 // aligned to hour (1700002800)
        let hour2: Int64 = hour1 + 3600

        np_db_record_delta(db, hour1 + 10, "/Applications/Safari.app", "Safari", "/Applications/Safari.app", false, false, 1000, 200)
        np_db_record_delta(db, hour1 + 25, "/Applications/Safari.app", "Safari", "/Applications/Safari.app", false, false, 500, 100)
        np_db_record_delta(db, hour2 + 15, "/Applications/Safari.app", "Safari", "/Applications/Safari.app", false, false, 300, 50)
        np_db_record_delta(db, hour1 + 30, "verge-mihomo", "verge-mihomo", "", true, false, 9000, 8000)

        XCTAssertTrue(np_db_flush(db))

        var apps = Array(repeating: np_app_traffic_t(), count: 16)
        let nonProxyCount = np_db_query_apps(db, hour1, hour2 + 3600, true, &apps, 16)
        XCTAssertEqual(nonProxyCount, 1)
        XCTAssertEqual(withUnsafePointer(to: apps[0].app_name) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(NP_MAX_APP_NAME)) { String(cString: $0) }
        }, "Safari")
        XCTAssertEqual(apps[0].total_rx, 1800)
        XCTAssertEqual(apps[0].total_tx, 350)
        XCTAssertFalse(apps[0].is_proxy)

        let allCount = np_db_query_apps(db, hour1, hour2 + 3600, false, &apps, 16)
        XCTAssertEqual(allCount, 2)
        // Non-proxy sorted before proxy
        XCTAssertFalse(apps[0].is_proxy)
        XCTAssertTrue(apps[1].is_proxy)
        XCTAssertEqual(apps[1].total_rx, 9000)
        XCTAssertEqual(apps[1].total_tx, 8000)

        var buckets = Array(repeating: np_time_bucket_t(), count: 16)
        let bucketCountNoProxy = np_db_query_buckets(db, hour1, hour2 + 3600, 3600, true, &buckets, 16)
        XCTAssertEqual(bucketCountNoProxy, 2)
        XCTAssertEqual(buckets[0].bytes_in, 1500)
        XCTAssertEqual(buckets[0].bytes_out, 300)
        XCTAssertEqual(buckets[1].bytes_in, 300)
        XCTAssertEqual(buckets[1].bytes_out, 50)

        let bucketCountWithProxy = np_db_query_buckets(db, hour1, hour2 + 3600, 3600, false, &buckets, 16)
        XCTAssertEqual(bucketCountWithProxy, 2)
        XCTAssertEqual(buckets[0].bytes_in, 10500)

        XCTAssertTrue(np_db_prune_older_than(db, hour2))
        let afterPrune = np_db_query_apps(db, hour1, hour2 + 3600, false, &apps, 16)
        XCTAssertEqual(afterPrune, 1)
        XCTAssertEqual(apps[0].total_rx, 300)

        XCTAssertTrue(np_db_clear_all(db))
        let afterClear = np_db_query_apps(db, hour1, hour2 + 3600, false, &apps, 16)
        XCTAssertEqual(afterClear, 0)
    }

    func testInterfaceSamplerBaselineAndTotals() {
        let sampler = np_if_sampler_create()
        XCTAssertNotNil(sampler)
        defer { np_if_sampler_destroy(sampler) }

        var snap = np_if_snapshot_t()
        np_if_sampler_tick(sampler, &snap)

        XCTAssertEqual(snap.delta_rx, 0)
        XCTAssertEqual(snap.delta_tx, 0)
        XCTAssertGreaterThanOrEqual(snap.history_count, 1)
        // Active host should have some boot-cumulative bytes on physical interface
        XCTAssertGreaterThan(snap.total_rx &+ snap.total_tx, 0)
    }

    func testInterfaceHourlyDBOperations() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("netpulse_iface_test_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let dbPath = tmpDir.appendingPathComponent("traffic.db").path
        let db = dbPath.withCString { np_db_open($0) }
        XCTAssertNotNil(db)
        defer { np_db_close(db) }

        let hour1: Int64 = 472223 * 3600
        let hour2: Int64 = hour1 + 3600

        np_db_record_iface_delta(db, hour1 + 5, 2000, 500)
        np_db_record_iface_delta(db, hour1 + 120, 1000, 250)
        np_db_record_iface_delta(db, hour2 + 30, 4000, 900)

        var buckets = Array(repeating: np_time_bucket_t(), count: 16)
        let count = np_db_query_iface_buckets(db, hour1, hour2 + 3600, 3600, &buckets, 16)
        XCTAssertEqual(count, 2)
        XCTAssertEqual(buckets[0].bucket_ts, hour1)
        XCTAssertEqual(buckets[0].bytes_in, 3000)
        XCTAssertEqual(buckets[0].bytes_out, 750)
        XCTAssertEqual(buckets[1].bucket_ts, hour2)
        XCTAssertEqual(buckets[1].bytes_in, 4000)
        XCTAssertEqual(buckets[1].bytes_out, 900)

        XCTAssertTrue(np_db_prune_older_than(db, hour2))
        let afterPrune = np_db_query_iface_buckets(db, hour1, hour2 + 3600, 3600, &buckets, 16)
        XCTAssertEqual(afterPrune, 1)
        XCTAssertEqual(buckets[0].bucket_ts, hour2)

        XCTAssertTrue(np_db_clear_all(db))
        let afterClear = np_db_query_iface_buckets(db, hour1, hour2 + 3600, 3600, &buckets, 16)
        XCTAssertEqual(afterClear, 0)
    }
}
