import Foundation
import SystemConfiguration

public enum Formatters {
    public static func formatSpeed(_ bps: UInt64, compact: Bool = false, useBits: Bool = false) -> String {
        if useBits {
            let bits = bps &* 8
            if bits < 1000 {
                return compact ? "\(bits) b" : "\(bits) bps"
            }
            let kbps = Double(bits) / 1000.0
            if kbps < 1000.0 {
                let unit = compact ? "Kb" : "Kbps"
                return kbps >= 100.0 ? String(format: "%.0f %@", kbps, unit) : String(format: "%.1f %@", kbps, unit)
            }
            let mbps = kbps / 1000.0
            if mbps < 1000.0 {
                let unit = compact ? "Mb" : "Mbps"
                return formatThreeSigDigits(mbps, unit: unit)
            }
            let gbps = mbps / 1000.0
            let unit = compact ? "Gb" : "Gbps"
            return formatThreeSigDigits(gbps, unit: unit)
        }
        if bps < 1024 {
            return "\(bps) B/s"
        }
        let kb = Double(bps) / 1024.0
        if kb < 1024.0 {
            let unit = compact ? "K/s" : "KB/s"
            return kb >= 100.0 ? String(format: "%.0f %@", kb, unit) : String(format: "%.1f %@", kb, unit)
        }
        let mb = kb / 1024.0
        if mb < 1024.0 {
            let unit = compact ? "M/s" : "MB/s"
            return formatThreeSigDigits(mb, unit: unit)
        }
        let gb = mb / 1024.0
        let unit = compact ? "G/s" : "GB/s"
        return formatThreeSigDigits(gb, unit: unit)
    }

    private static func formatThreeSigDigits(_ value: Double, unit: String) -> String {
        if value >= 100.0 {
            return String(format: "%.0f %@", value, unit)
        }
        if value >= 10.0 {
            return String(format: "%.1f %@", value, unit)
        }
        return String(format: "%.2f %@", value, unit)
    }

    /// Splits a speed into (numericValue, unit) matching the big-number + unit display (e.g. ("5", "KB"), ("1.42", "MB")).
    public static func splitSpeed(_ bps: UInt64) -> (value: String, unit: String) {
        if bps == 0 {
            return ("0", "KB")
        }
        if bps < 1024 {
            return ("\(bps)", "B")
        }
        let kb = Double(bps) / 1024.0
        if kb < 1024.0 {
            let valStr = kb >= 10.0 ? String(format: "%.0f", kb) : String(format: "%.0f", kb.rounded(.toNearestOrAwayFromZero))
            if kb < 10.0 && kb.truncatingRemainder(dividingBy: 1.0) >= 0.05 && valStr == "0" {
                return (String(format: "%.1f", kb), "KB")
            }
            return (valStr, "KB")
        }
        let mb = kb / 1024.0
        if mb < 1024.0 {
            let valStr = mb >= 100.0 ? String(format: "%.0f", mb) : String(format: "%.2f", mb)
            return (valStr, "MB")
        }
        let gb = mb / 1024.0
        return (String(format: "%.2f", gb), "GB")
    }

    /// Compact speed without "/s" for AVG and app rows (e.g. "0 KB", "4 KB", "1.2 MB").
    public static func formatSpeedCompactNoPerSec(_ bps: UInt64) -> String {
        if bps == 0 {
            return "0 KB"
        }
        if bps < 1024 {
            return "\(bps) B"
        }
        let kb = Double(bps) / 1024.0
        if kb < 1024.0 {
            return String(format: "%.0f KB", kb.rounded())
        }
        let mb = kb / 1024.0
        if mb < 1024.0 {
            return mb >= 100.0 ? String(format: "%.0f MB", mb) : String(format: "%.1f MB", mb)
        }
        let gb = mb / 1024.0
        return String(format: "%.2f GB", gb)
    }

    public static func formatBytes(_ bytes: UInt64) -> String {
        if bytes < 1024 {
            return "\(bytes) B"
        }
        let kb = Double(bytes) / 1024.0
        if kb < 1024.0 {
            return String(format: "%.1f KB", kb)
        }
        let mb = kb / 1024.0
        if mb < 1024.0 {
            return mb >= 100.0 ? String(format: "%.1f MB", mb) : String(format: "%.2f MB", mb)
        }
        let gb = mb / 1024.0
        if gb < 1024.0 {
            return String(format: "%.2f GB", gb)
        }
        let tb = gb / 1024.0
        return String(format: "%.2f TB", tb)
    }

    public static func interfaceDisplayName(for bsdName: String) -> String {
        guard !bsdName.isEmpty else { return L10n.tr("网络", "Network") }
        if let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] {
            for iface in all {
                if let bsd = SCNetworkInterfaceGetBSDName(iface) as String?, bsd == bsdName {
                    if let localized = SCNetworkInterfaceGetLocalizedDisplayName(iface) as String?, !localized.isEmpty {
                        return localized
                    }
                }
            }
        }
        return bsdName
    }

    public static func cString<T>(_ tuple: T) -> String {
        withUnsafePointer(to: tuple) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<T>.size) { cstr in
                String(cString: cstr)
            }
        }
    }
}
