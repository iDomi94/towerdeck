import Foundation

/// Loose JSON access. The Unraid API delivers BigInt scalars as strings and
/// leaves out fields older servers do not know, so parsing never throws.
typealias JSON = [String: Any]

enum J {
    static func map(_ v: Any?) -> JSON { v as? JSON ?? [:] }

    static func list(_ v: Any?) -> [JSON] { (v as? [Any])?.compactMap { $0 as? JSON } ?? [] }

    static func string(_ v: Any?) -> String? {
        switch v {
        case let s as String: return s
        case let n as NSNumber: return n.stringValue
        default: return nil
        }
    }

    /// Like [string] but treats "" as missing.
    static func nonEmpty(_ v: Any?) -> String? {
        guard let s = string(v), !s.isEmpty else { return nil }
        return s
    }

    static func int(_ v: Any?) -> Int? {
        switch v {
        case let n as NSNumber where !isBool(n): return n.intValue
        case let s as String: return Int(s) ?? Double(s).map { Int($0) }
        default: return nil
        }
    }

    static func double(_ v: Any?) -> Double? {
        switch v {
        case let n as NSNumber where !isBool(n): return n.doubleValue
        case let s as String: return Double(s)
        default: return nil
        }
    }

    static func bool(_ v: Any?) -> Bool? {
        guard let n = v as? NSNumber, isBool(n) else { return nil }
        return n.boolValue
    }

    /// JSONSerialization returns booleans as NSNumber; tell them apart from 0/1.
    private static func isBool(_ n: NSNumber) -> Bool { CFGetTypeID(n) == CFBooleanGetTypeID() }

    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let iso = ISO8601DateFormatter()

    static func date(_ v: Any?) -> Date? {
        guard let s = v as? String, !s.isEmpty else { return nil }
        return isoFractional.date(from: s) ?? iso.date(from: s)
    }
}

enum Format {
    private static let units = ["B", "KB", "MB", "GB", "TB", "PB"]

    /// Formats bytes with decimal (SI) units, like the Unraid WebGUI does.
    static func bytes(_ bytes: Double?, decimals: Int = 1) -> String {
        guard let bytes else { return "–" }
        var value = bytes
        var unit = 0
        while value >= 1000 && unit < units.count - 1 {
            value /= 1000
            unit += 1
        }
        let digits = unit == 0 ? 0 : decimals
        return String(format: "%.\(digits)f %@", value, units[unit])
    }

    static func bytes(_ bytes: Int?) -> String { Format.bytes(bytes.map(Double.init)) }

    /// Unraid reports array and share sizes in KiB.
    static func kib(_ kib: Int?) -> String { bytes(kib.map { Double($0) * 1024 }) }

    static func percent(_ fraction: Double?) -> String {
        guard let fraction else { return "–" }
        return String(format: "%.0f %%", fraction * 100)
    }

    /// Compact duration such as "12d 4h" or "3h 12m".
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds) / 60
        let hours = minutes / 60
        let days = hours / 24
        if days > 0 { return "\(days)d \(hours % 24)h" }
        if hours > 0 { return "\(hours)h \(minutes % 60)m" }
        return "\(minutes)m"
    }
}

/// Normalises user input such as `tower.local` or `192.168.1.10:8080`
/// to a base URL. Defaults to http, which is what a fresh Unraid uses.
func parseServerAddress(_ input: String) -> URL? {
    var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.isEmpty { return nil }
    if !text.contains("://") { text = "http://" + text }
    guard let parsed = URLComponents(string: text),
          let scheme = parsed.scheme?.lowercased(), scheme == "http" || scheme == "https",
          let host = parsed.host, !host.isEmpty
    else { return nil }
    var c = URLComponents()
    c.scheme = scheme
    c.host = host
    c.port = parsed.port
    return c.url
}
