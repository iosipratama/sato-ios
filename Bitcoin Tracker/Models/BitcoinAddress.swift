import Foundation
import SwiftData

@Model
final class BitcoinAddress {
    var address: String = ""

    /// Confirmed on-chain balance. Kept under its original name so existing
    /// stores migrate without a mapping model.
    var balanceSatoshis: Int64 = 0

    /// Unconfirmed mempool delta. Negative while an outgoing spend is pending.
    /// Defaults to zero so lightweight migration can add it.
    var pendingSatoshis: Int64 = 0

    var lastUpdated: Date?
    var fetchError: String?

    var wallet: Wallet?

    /// Where the address sits below the wallet's extended key: chain 0 for
    /// receiving, 1 for change. Both nil for an address added by hand.
    var derivationChain: Int?
    var derivationIndex: Int?

    /// When this copy was made. Synced, so two devices that each added the
    /// same address agree on which copy is the original and keep that one.
    var addedAt: Date?

    init(address: String) {
        self.address = address
        self.balanceSatoshis = 0
        self.pendingSatoshis = 0
        self.lastUpdated = nil
        self.fetchError = nil
        self.addedAt = .now
    }

    var balance: AddressBalance {
        AddressBalance(confirmedSatoshis: balanceSatoshis, pendingSatoshis: pendingSatoshis)
    }

    var totalSatoshis: Int64 { balance.totalSatoshis }

    var isDerived: Bool { derivationIndex != nil }

    /// A key's address that has been used and emptied. Most of a long-held
    /// wallet's addresses end up like this; they stay tracked, so a coin that
    /// lands on one again is still counted, but they are checked daily rather
    /// than on every refresh and kept off the screen.
    var isSpentDerived: Bool {
        isDerived && lastUpdated != nil && totalSatoshis == 0 && pendingSatoshis == 0
    }

    var balanceBTC: Double {
        Double(balanceSatoshis) / .satoshisPerBTC
    }

    func apply(_ balance: AddressBalance) {
        balanceSatoshis = balance.confirmedSatoshis
        pendingSatoshis = balance.pendingSatoshis
        lastUpdated = .now
        fetchError = nil
    }

    var shortAddress: String { Self.shortened(address) }

    static func shortened(_ address: String) -> String {
        guard address.count > 12 else { return address }
        return "\(address.prefix(6))...\(address.suffix(6))"
    }
}

// MARK: - Format validation

extension BitcoinAddress {
    /// Structural checks only — length and character set. A malformed address that
    /// passes here is still rejected by the explorer when its balance is fetched.
    /// The address inside a `bitcoin:` payment link (BIP 21), which is what
    /// many wallets copy. Anything that isn't one comes back untouched.
    static func extracted(from raw: String) -> String {
        let scheme = "bitcoin:"
        guard raw.lowercased().hasPrefix(scheme) else { return raw }
        let rest = raw.dropFirst(scheme.count)
        return String(rest.prefix { $0 != "?" })
    }

    static func isValidFormat(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return isValidBech32(trimmed) || isValidBase58(trimmed)
    }

    /// Bech32/bech32m (P2WPKH, P2WSH, P2TR). Must be all one case; the data part
    /// excludes "1", "b", "i" and "o" so they can't be confused with 0/8.
    private static func isValidBech32(_ address: String) -> Bool {
        let lowered = address.lowercased()
        guard lowered.hasPrefix("bc1"), (14...74).contains(address.count) else { return false }
        guard address == lowered || address == address.uppercased() else { return false }

        let dataPart = lowered.dropFirst(3)
        let charset = Set("qpzry9x8gf2tvdw0s3jn54khce6mua7l")
        return !dataPart.isEmpty && dataPart.allSatisfy { charset.contains($0) }
    }

    /// Base58Check (P2PKH "1…", P2SH "3…"). The alphabet drops 0, O, I and l.
    private static func isValidBase58(_ address: String) -> Bool {
        guard address.hasPrefix("1") || address.hasPrefix("3") else { return false }
        guard (26...35).contains(address.count) else { return false }

        let charset = Set("123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz")
        return address.allSatisfy { charset.contains($0) }
    }
}
