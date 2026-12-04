import Foundation
import SwiftData

@Model
final class Wallet {
    /// How many wallets the app tracks before asking to be paid for. One is
    /// enough to see the app work on your own coins, which is what the ask
    /// rests on — anyone tracking a second is past deciding whether to trust it.
    static let freeLimit = 1

    // Every attribute has a default and the relationship is optional because
    // iCloud sync refuses any model that doesn't.
    var name: String = ""
    @Relationship(deleteRule: .cascade, inverse: \BitcoinAddress.wallet)
    var addresses: [BitcoinAddress]? = []
    var createdAt: Date = Date.now

    /// Stored as optional raw strings rather than as the enums themselves.
    /// Lightweight migration only fills a declared default for primitive
    /// attributes; a non-optional enum comes back nil on rows that predate it
    /// and traps on cast. Optional attributes are always safe to add.
    ///
    /// nil means "not chosen" — the tile is then derived from the name, so
    /// wallets created before this existed still look varied.
    private var symbolName: String?
    private var accentName: String?

    /// The target balance, in satoshis. nil means the wallet has no goal.
    /// Optional for the same reason the two above are.
    var goalSatoshis: Int64?

    /// Names this wallet to a widget's stored configuration, which outlives the
    /// app process and has to survive a rename. Optional for the same migration
    /// reason as the fields above; filled the first time a snapshot is written,
    /// and never changed afterwards.
    var widgetID: UUID?

    var symbol: WalletSymbol {
        get { symbolName.flatMap(WalletSymbol.init(rawValue:)) ?? Self.defaultSymbol(for: name) }
        set { symbolName = newValue.rawValue }
    }

    var accent: WalletAccent {
        get { accentName.flatMap(WalletAccent.init(rawValue:)) ?? Self.defaultAccent(for: name) }
        set { accentName = newValue.rawValue }
    }

    /// What both delete confirmations say, so they can't drift apart.
    static let removalNote = "This removes the wallet from your tracker. Your bitcoin on-chain is not affected."

    init(name: String) {
        self.name = name
        self.addresses = []
        self.createdAt = .now
    }

    var addressList: [BitcoinAddress] { addresses ?? [] }

    func add(_ address: BitcoinAddress) {
        addresses = addressList + [address]
    }

    var balance: AddressBalance {
        addressList.reduce(.zero) { running, address in
            AddressBalance(
                confirmedSatoshis: running.confirmedSatoshis + address.balanceSatoshis,
                pendingSatoshis: running.pendingSatoshis + address.pendingSatoshis
            )
        }
    }

    var totalSatoshis: Int64 { balance.totalSatoshis }

    var totalBTC: Double { balance.totalBTC }
}

// MARK: - Goal

extension Wallet {
    var hasGoal: Bool { (goalSatoshis ?? 0) > 0 }

    var goalBTC: Double? {
        guard hasGoal, let goalSatoshis else { return nil }
        return Double(goalSatoshis) / .satoshisPerBTC
    }

    /// Deliberately unclamped: a wallet past its target reads 140% rather than
    /// stalling at 100%, which is the whole reward for overshooting.
    var goalProgress: Double? {
        guard hasGoal, let goalSatoshis else { return nil }
        return Double(totalSatoshis) / Double(goalSatoshis)
    }

    /// The goal put back into the editing field. Full satoshi precision, minus
    /// the trailing zeros that precision leaves behind — nobody typed "0.02000000".
    var goalEditText: String {
        goalBTC?.trimmedBTCDigits ?? ""
    }

    /// Parses what someone typed into the goal field. Both the add flow and the
    /// edit sheet validate and save through this, so they can't disagree about
    /// what counts as a usable amount.
    static func goalSatoshis(fromBTCText text: String) -> Int64? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }

        let parts = trimmed.replacingOccurrences(of: ",", with: ".").split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return nil }

        let whole = parts[0].isEmpty ? "0" : String(parts[0])
        let fraction = parts.count == 2 ? String(parts[1].prefix(8)) : ""
        guard whole.allSatisfy(\.isNumber), fraction.allSatisfy(\.isNumber) else { return nil }

        // Assembled as an integer string rather than multiplied as a Double:
        // 0.1 * 100_000_000 lands on 10000000.000000002, which truncates short.
        let padded = fraction.padding(toLength: 8, withPad: "0", startingAt: 0)
        guard let satoshis = Int64(whole + padded), satoshis > 0 else { return nil }
        return satoshis
    }
}

// MARK: - Widget snapshot
extension Wallet {
    /// Flattened for the widget, which never sees SwiftData. Mutating rather
    /// than computed because a wallet that has never been on the Home Screen
    /// has no `widgetID` yet, and this is the moment it earns one.
    func snapshot() -> WalletSnapshot {
        if widgetID == nil { widgetID = UUID() }

        return WalletSnapshot(
            id: widgetID ?? UUID(),
            name: name,
            symbol: symbol,
            accent: accent,
            addresses: addressList.map(\.address),
            balanceSatoshis: balance.confirmedSatoshis,
            pendingSatoshis: balance.pendingSatoshis,
            goalSatoshis: goalSatoshis,
            lastUpdated: addressList.compactMap(\.lastUpdated).min()
        )
    }
}

// MARK: - Address lookup

extension Wallet {
    /// The wallet already tracking this address, if any. The same address in two
    /// wallets would be counted twice in every total, so it may only live in one.
    static func owner(of address: String, in wallets: [Wallet]) -> Wallet? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return wallets.first { wallet in
            wallet.addressList.contains {
                $0.address.caseInsensitiveCompare(trimmed) == .orderedSame
            }
        }
    }
}

// MARK: - Derived defaults

extension Wallet {
    static func defaultSymbol(for name: String) -> WalletSymbol {
        let pool = WalletSymbol.derivable
        return pool[Int(name.stableHash % UInt64(pool.count))]
    }

    static func defaultAccent(for name: String) -> WalletAccent {
        // A second, independent hash rather than shifted bits of the first:
        // shifting left symbol and accent visibly correlated on short names.
        WalletAccent.allCases[Int(name.stableHashAlt % UInt64(WalletAccent.allCases.count))]
    }
}

private extension String {
    /// djb2. Deliberately not `hashValue`, which Swift seeds randomly per
    /// process — a wallet would pick a different tile on every launch.
    var stableHash: UInt64 {
        unicodeScalars.reduce(UInt64(5381)) { ($0 &* 33) &+ UInt64($1.value) }
    }

    var stableHashAlt: UInt64 {
        unicodeScalars.reduce(UInt64(7919)) { ($0 &* 31) ^ UInt64($1.value) }
    }
}
