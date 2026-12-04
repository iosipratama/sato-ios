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

    /// The highest used index on a chain that this device found tracked in
    /// another wallet, so scans move past it rather than starting below it.
    static func highestSkippedIndex(for key: ExtendedPublicKey, on chain: AddressScanner.Chain) -> Int? {
        skipped[skipID(for: key, chain)]
    }

    static func recordSkipped(index: Int, for key: ExtendedPublicKey, on chain: AddressScanner.Chain) {
        var updated = skipped
        let id = skipID(for: key, chain)
        updated[id] = max(updated[id] ?? -1, index)
        UserDefaults.standard.set(updated, forKey: skippedKey)
    }

    /// Wipes what this device remembers about a key, so watching it again
    /// starts with a full scan.
    static func forget(_ key: ExtendedPublicKey) {
        var dates = log
        dates[id(for: key)] = nil
        UserDefaults.standard.set(dates, forKey: defaultsKey)

        var indexes = skipped
        for chain in AddressScanner.Chain.allCases { indexes[skipID(for: key, chain)] = nil }
        UserDefaults.standard.set(indexes, forKey: skippedKey)
    }

    private static let skippedKey = "extendedKeySkippedIndexes"

    private static var skipped: [String: Int] {
        UserDefaults.standard.dictionary(forKey: skippedKey) as? [String: Int] ?? [:]
    }

    private static func skipID(for key: ExtendedPublicKey, _ chain: AddressScanner.Chain) -> String {
        "\(id(for: key))/\(chain.rawValue)"
    }

    private static var log: [String: Date] {
        UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: Date] ?? [:]
    }

    private static func id(for key: ExtendedPublicKey) -> String {
        String(key.fingerprint, radix: 16)
    }
}
