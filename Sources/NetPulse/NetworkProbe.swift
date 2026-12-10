import CFNetwork
import Foundation

struct NetworkEndpointInfo: Sendable {
    let ip: String
    let region: String
    let latencyMs: Int?

    var isEmpty: Bool { ip.isEmpty && latencyMs == nil }
}

struct NetworkProbeResult: Sendable {
    let direct: NetworkEndpointInfo
    let proxy: NetworkEndpointInfo?
    let isProxyActive: Bool
}

enum NetworkProbe {
    static func hasSystemProxy() -> Bool {
        guard let dict = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] else {
            return false
        }
        let keys = ["HTTPEnable", "HTTPSEnable", "SOCKSEnable", "ProxyAutoConfigEnable"]
        for key in keys {
            if let num = dict[key] as? NSNumber, num.intValue != 0 {
                return true
            }
        }
        return false
    }

    @MainActor
    static func probe(completion: @escaping @MainActor (NetworkProbeResult) -> Void) -> Task<Void, Never> {
        let systemProxyEnabled = hasSystemProxy()
        return Task.detached(priority: .utility) {
            let directCfg = URLSessionConfiguration.ephemeral
            directCfg.timeoutIntervalForRequest = 3.5
            directCfg.timeoutIntervalForResource = 4.5
            directCfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            directCfg.urlCache = nil
            directCfg.connectionProxyDictionary = [:]
            let directSession = URLSession(configuration: directCfg)
            defer { directSession.finishTasksAndInvalidate() }

            let proxyCfg = URLSessionConfiguration.ephemeral
            proxyCfg.timeoutIntervalForRequest = 3.5
            proxyCfg.timeoutIntervalForResource = 4.5
            proxyCfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            proxyCfg.urlCache = nil
            proxyCfg.connectionProxyDictionary = nil
            let proxySession = URLSession(configuration: proxyCfg)
            defer { proxySession.finishTasksAndInvalidate() }

            async let directGeoTask = fetchDirectGeo(session: directSession)
            async let directLatencyTask = measureLatency(
                session: directSession,
                targets: [
                    "https://connect.rom.miui.com/generate_204",
                    "https://www.apple.com/library/test/success.html"
                ]
            )
            async let proxyGeoTask = fetchInternationalGeo(session: proxySession)
            async let proxyLatencyTask = measureLatency(
                session: proxySession,
                targets: [
                    "https://cp.cloudflare.com/generate_204",
                    "https://www.apple.com/library/test/success.html"
                ]
            )

            let directGeo = await directGeoTask
            let directLatency = await directLatencyTask
            let proxyGeo = await proxyGeoTask
            let proxyLatency = await proxyLatencyTask

            if Task.isCancelled { return }

            let directInfo = NetworkEndpointInfo(
                ip: directGeo.ip,
                region: directGeo.region,
                latencyMs: directLatency
            )
            let proxyInfo = NetworkEndpointInfo(
                ip: proxyGeo.ip,
                region: proxyGeo.region,
                latencyMs: proxyLatency
            )

            let ipsDiffer = !directInfo.ip.isEmpty && !proxyInfo.ip.isEmpty && directInfo.ip != proxyInfo.ip
            let isProxyActive = systemProxyEnabled || ipsDiffer

            let result: NetworkProbeResult
            if isProxyActive {
                result = NetworkProbeResult(direct: directInfo, proxy: proxyInfo, isProxyActive: true)
            } else {
                let primary = !directInfo.ip.isEmpty ? directInfo : proxyInfo
                result = NetworkProbeResult(direct: primary, proxy: nil, isProxyActive: false)
            }

            await MainActor.run {
                completion(result)
            }
        }
    }

    private static func fetchDirectGeo(session: URLSession) async -> (ip: String, region: String) {
        if let res = await fetchIpipGeo(session: session) {
            return res
        }
        if let res = await fetchPconlineGeo(session: session) {
            return res
        }
        return await fetchInternationalGeo(session: session)
    }

    private static func fetchIpipGeo(session: URLSession) async -> (ip: String, region: String)? {
        if Task.isCancelled { return nil }
        guard let url = URL(string: "https://myip.ipip.net/json") else { return nil }
        var req = URLRequest(url: url)
        req.setValue("NetPulse/1.1", forHTTPHeaderField: "User-Agent")
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return nil
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let dataObj = json["data"] as? [String: Any],
                  let ip = dataObj["ip"] as? String, !ip.isEmpty else {
                return nil
            }
            let rawLoc = (dataObj["location"] as? [String]) ?? []
            var parts: [String] = []
            for item in rawLoc.prefix(3) {
                let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty && !parts.contains(trimmed) {
                    parts.append(trimmed)
                }
            }
            return (ip, parts.joined(separator: " · "))
        } catch {
            return nil
        }
    }

    private static func fetchPconlineGeo(session: URLSession) async -> (ip: String, region: String)? {
        if Task.isCancelled { return nil }
        guard let url = URL(string: "https://whois.pconline.com.cn/ipJson.jsp?json=true") else { return nil }
        var req = URLRequest(url: url)
        req.setValue("NetPulse/1.1", forHTTPHeaderField: "User-Agent")
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return nil
            }
            let gbkEnc = String.Encoding(
                rawValue: CFStringConvertEncodingToNSStringEncoding(
                    CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
                )
            )
            let decoded = String(data: data, encoding: gbkEnc) ?? String(data: data, encoding: .utf8)
            guard let rawStr = decoded?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let utf8Data = rawStr.data(using: .utf8),
                  let json = try JSONSerialization.jsonObject(with: utf8Data) as? [String: Any],
                  let ip = json["ip"] as? String, !ip.isEmpty else {
                return nil
            }
            var parts: [String] = []
            for key in ["pro", "city"] {
                if let val = json[key] as? String {
                    let trimmed = val.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty && !parts.contains(trimmed) {
                        parts.append(trimmed)
                    }
                }
            }
            return (ip, parts.joined(separator: " · "))
        } catch {
            return nil
        }
    }

    private static func fetchInternationalGeo(session: URLSession) async -> (ip: String, region: String) {
        let endpoints = [
            "https://api.ip.sb/geoip",
            "https://ipinfo.io/json"
        ]
        for urlStr in endpoints {
            if Task.isCancelled { return ("", "") }
            guard let url = URL(string: urlStr) else { continue }
            var req = URLRequest(url: url)
            req.setValue("NetPulse/1.1", forHTTPHeaderField: "User-Agent")
            do {
                let (data, resp) = try await session.data(for: req)
                guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    continue
                }
                guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let ip = json["ip"] as? String, !ip.isEmpty else {
                    continue
                }
                let code = (json["country_code"] as? String) ?? (json["country"] as? String) ?? ""
                let city = (json["city"] as? String) ?? ""
                let region: String
                if !code.isEmpty && !city.isEmpty {
                    region = "\(code) · \(city)"
                } else if !code.isEmpty {
                    region = code
                } else {
                    region = city
                }
                return (ip, region)
            } catch {
                continue
            }
        }
        return ("", "")
    }

    private static func measureLatency(session: URLSession, targets: [String]) async -> Int? {
        for urlStr in targets {
            if Task.isCancelled { return nil }
            guard let url = URL(string: urlStr) else { continue }
            var req = URLRequest(url: url)
            req.httpMethod = "HEAD"
            let t0 = DispatchTime.now().uptimeNanoseconds
            do {
                let (_, resp) = try await session.data(for: req)
                if let http = resp as? HTTPURLResponse, (200..<400).contains(http.statusCode) {
                    let elapsedNs = DispatchTime.now().uptimeNanoseconds &- t0
                    return max(1, Int(elapsedNs / 1_000_000))
                }
            } catch {
                continue
            }
        }
        return nil
    }
}
