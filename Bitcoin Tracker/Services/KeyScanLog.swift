import Foundation

/// When each extended key last had its full twenty-address lookahead. Kept on
/// this device only: every device scans for itself, and a date synced from
/// another one would only tell this one to skip a scan it never ran.
///
/// Keyed by the key's fingerprint rather than the key itself, so the key never
/// sits in the preferences file.
enum KeyScanLog {
    private static let defaultsKey = "extendedKeyFullScans"

    static func isFullScanDue(for key: ExtendedPublicKey, interval: TimeInterval) -> Bool {
        guard let last = log[id(for: key)] else { return true }
        return last.addingTimeInterval(interval) < .now
    }

    static func recordFullScan(for key: ExtendedPublicKey) {
        var updated = log
        updated[id(for: key)] = .now
        UserDefaults.standard.set(updated, forKey: defaultsKey)
    }

    private static var log: [String: Date] {
        UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: Date] ?? [:]
    }

    private static func id(for key: ExtendedPublicKey) -> String {
        String(key.fingerprint, radix: 16)
    }
}
