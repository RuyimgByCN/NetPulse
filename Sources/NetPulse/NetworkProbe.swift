import Foundation

struct NetworkProbeResult: Sendable {
    let publicIP: String
    let region: String
    let latencyMs: Int?
}

enum NetworkProbe {
    @MainActor
    static func probe(completion: @escaping @MainActor (NetworkProbeResult) -> Void) -> Task<Void, Never> {
        Task.detached(priority: .utility) {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 3.5
            cfg.timeoutIntervalForResource = 4.0
            cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            cfg.urlCache = nil
            let session = URLSession(configuration: cfg)
            defer { session.finishTasksAndInvalidate() }

            async let geoTask = fetchPublicGeo(session: session)
            async let latencyTask = measureLatency(session: session)

            let geo = await geoTask
            let latency = await latencyTask

            if Task.isCancelled { return }
            let result = NetworkProbeResult(publicIP: geo.ip, region: geo.region, latencyMs: latency)
            await MainActor.run {
                completion(result)
            }
        }
    }

    private static func fetchPublicGeo(session: URLSession) async -> (ip: String, region: String) {
        let endpoints = [
            "https://api.ip.sb/geoip",
            "https://ipinfo.io/json"
        ]
        for urlStr in endpoints {
            if Task.isCancelled { return ("", "") }
            guard let url = URL(string: urlStr) else { continue }
            var req = URLRequest(url: url)
            req.setValue("NetPulse/1.0", forHTTPHeaderField: "User-Agent")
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

    private static func measureLatency(session: URLSession) async -> Int? {
        let targets = [
            "https://cp.cloudflare.com/generate_204",
            "https://www.apple.com/library/test/success.html"
        ]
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
