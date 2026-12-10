import AppKit
import Foundation

public enum UpdateChecker {
    public static let repoURL = URL(string: "https://github.com/RuyimgByCN/NetPulse")!
    public static let releasesLatestPageURL = URL(string: "https://github.com/RuyimgByCN/NetPulse/releases/latest")!
    private static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/RuyimgByCN/NetPulse/releases/latest")!
    private static let fallbackVersion = "1.2.1"

    public struct ReleaseInfo: Sendable, Equatable {
        public let version: String
        public let tagName: String
        public let htmlURL: URL
        public let releaseNotes: String

        public init(version: String, tagName: String, htmlURL: URL, releaseNotes: String) {
            self.version = version
            self.tagName = tagName
            self.htmlURL = htmlURL
            self.releaseNotes = releaseNotes
        }
    }

    public enum UpdateCheckResult: Sendable {
        case updateAvailable(current: String, latest: ReleaseInfo)
        case upToDate(current: String, latestTag: String)
        case failure(String)
    }

    public static var currentVersion: String {
        let raw = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let raw, !raw.isEmpty {
            return normalizeVersion(raw)
        }
        return fallbackVersion
    }

    public static var currentBuild: String? {
        let raw = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let raw, !raw.isEmpty else { return nil }
        return raw
    }

    public static var displayVersion: String {
        "v\(currentVersion)"
    }

    public static func normalizeVersion(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    public static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let left = parseComponents(lhs)
        let right = parseComponents(rhs)

        let maxCount = max(left.core.count, right.core.count)
        for idx in 0..<maxCount {
            let lVal = idx < left.core.count ? left.core.coreVal(at: idx) : 0
            let rVal = idx < right.core.count ? right.core.coreVal(at: idx) : 0
            if lVal < rVal { return .orderedAscending }
            if lVal > rVal { return .orderedDescending }
        }

        switch (left.preRelease, right.preRelease) {
        case (nil, nil):
            return .orderedSame
        case (nil, .some):
            return .orderedDescending
        case (.some, nil):
            return .orderedAscending
        case let (.some(lPre), .some(rPre)):
            return lPre.compare(rPre, options: [.numeric, .caseInsensitive])
        }
    }

    private struct GitHubReleasePayload: Decodable {
        let tagName: String?
        let htmlURL: String?
        let body: String?

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlURL = "html_url"
            case body
        }
    }

    public enum ParseError: Error, LocalizedError {
        case missingTagName

        public var errorDescription: String? {
            switch self {
            case .missingTagName:
                return L10n.tr("发布信息缺少版本号标签", "Release payload missing tag_name")
            }
        }
    }

    public static func parseLatestRelease(data: Data) throws -> ReleaseInfo {
        let payload = try JSONDecoder().decode(GitHubReleasePayload.self, from: data)
        guard let rawTag = payload.tagName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawTag.isEmpty else {
            throw ParseError.missingTagName
        }

        let version = normalizeVersion(rawTag)
        let url: URL
        if let rawURL = payload.htmlURL?.trimmingCharacters(in: .whitespacesAndNewlines),
           let parsed = URL(string: rawURL) {
            url = parsed
        } else {
            url = releasesLatestPageURL
        }

        let rawNotes = (payload.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let maxNoteLength = 600
        let notes: String
        if rawNotes.count > maxNoteLength {
            notes = String(rawNotes.prefix(maxNoteLength)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
        } else {
            notes = rawNotes
        }

        return ReleaseInfo(version: version, tagName: rawTag, htmlURL: url, releaseNotes: notes)
    }

    public static func checkLatestRelease(completion: @escaping @MainActor (UpdateCheckResult) -> Void) {
        let current = currentVersion
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 12
        cfg.urlCache = nil
        cfg.httpCookieStorage = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData

        let session = URLSession(configuration: cfg)
        var req = URLRequest(url: latestReleaseAPIURL)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("NetPulse/\(current)", forHTTPHeaderField: "User-Agent")

        let task = session.dataTask(with: req) { data, response, error in
            let result: UpdateCheckResult
            if let error {
                result = .failure(error.localizedDescription)
            } else if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                switch http.statusCode {
                case 403:
                    result = .failure(L10n.tr(
                        "GitHub API 请求频率受限（HTTP 403），请稍后再试或直接打开发布页查看。",
                        "GitHub API rate limit reached (HTTP 403). Please try again later or open the Releases page."
                    ))
                case 404:
                    result = .failure(L10n.tr(
                        "未找到已发布的版本信息（HTTP 404）。",
                        "No published releases found (HTTP 404)."
                    ))
                default:
                    result = .failure(L10n.tr(
                        "服务器返回异常状态码（HTTP \(http.statusCode)）。",
                        "Server returned unexpected status (HTTP \(http.statusCode))."
                    ))
                }
            } else if let data {
                do {
                    let latest = try parseLatestRelease(data: data)
                    if compareVersions(latest.version, current) == .orderedDescending {
                        result = .updateAvailable(current: current, latest: latest)
                    } else {
                        result = .upToDate(current: current, latestTag: latest.tagName)
                    }
                } catch {
                    result = .failure(L10n.tr(
                        "解析版本信息失败：\(error.localizedDescription)",
                        "Failed to parse release info: \(error.localizedDescription)"
                    ))
                }
            } else {
                result = .failure(L10n.tr("未收到服务器响应数据。", "Empty response from server."))
            }

            Task { @MainActor in
                completion(result)
            }
        }
        task.resume()
        session.finishTasksAndInvalidate()
    }

    @MainActor
    public static func presentResultAlert(_ result: UpdateCheckResult, appName: String, window: NSWindow? = nil) {
        let alert = NSAlert()
        var primaryAction: (() -> Void)?

        switch result {
        case let .updateAvailable(current, latest):
            alert.alertStyle = .informational
            alert.messageText = L10n.tr(
                "发现新版本 \(latest.tagName)",
                "New Version Available (\(latest.tagName))"
            )
            var details = L10n.tr(
                "当前版本：v\(current)\n最新版本：\(latest.tagName)",
                "Current version: v\(current)\nLatest version: \(latest.tagName)"
            )
            if !latest.releaseNotes.isEmpty {
                details += "\n\n" + latest.releaseNotes
            }
            alert.informativeText = details
            alert.addButton(withTitle: L10n.tr("前往下载", "Download"))
            alert.addButton(withTitle: L10n.tr("稍后", "Later"))
            primaryAction = {
                NSWorkspace.shared.open(latest.htmlURL)
            }

        case let .upToDate(current, _):
            alert.alertStyle = .informational
            alert.messageText = L10n.tr("当前已是最新版本", "You're Up to Date")
            alert.informativeText = L10n.tr(
                "\(appName) v\(current) 已是最新版本。",
                "\(appName) v\(current) is the latest version."
            )
            alert.addButton(withTitle: L10n.tr("好", "OK"))

        case let .failure(message):
            alert.alertStyle = .warning
            alert.messageText = L10n.tr("检查更新失败", "Update Check Failed")
            alert.informativeText = L10n.tr(
                "\(message)\n\n你也可以前往 GitHub Releases 页面手动检查最新版本。",
                "\(message)\n\nYou can also check the GitHub Releases page manually."
            )
            alert.addButton(withTitle: L10n.tr("打开发布页", "Open Releases Page"))
            alert.addButton(withTitle: L10n.tr("好", "OK"))
            primaryAction = {
                NSWorkspace.shared.open(releasesLatestPageURL)
            }
        }

        if let window, window.isVisible {
            alert.beginSheetModal(for: window) { response in
                if response == .alertFirstButtonReturn {
                    primaryAction?()
                }
            }
        } else {
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn {
                primaryAction?()
            }
        }
    }

    private static func parseComponents(_ raw: String) -> (core: [Int], preRelease: String?) {
        let normalized = normalizeVersion(raw)
        let withoutBuild = normalized.split(separator: "+", maxSplits: 1).first.map(String.init) ?? normalized
        let parts = withoutBuild.split(separator: "-", maxSplits: 1)
        let coreStr = String(parts[0])
        let preRelease = parts.count > 1 ? String(parts[1]) : nil
        let core = coreStr.split(separator: ".").map { Int($0) ?? 0 }
        return (core, preRelease)
    }
}

private extension Array where Element == Int {
    func coreVal(at index: Int) -> Int {
        index < count ? self[index] : 0
    }
}
