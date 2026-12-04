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

    /// The extended public key (xpub, ypub or zpub) this wallet watches, if
    /// any. The addresses found below it live in `addresses` beside any added
    /// by hand, so every total and list reads them without knowing the
    /// difference.
    var extendedKey: String?
    private var addressTypeName: String?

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

// MARK: - Extended key

extension Wallet {
    var keyAddressType: AddressType? {
        get { addressTypeName.flatMap(AddressType.init(rawValue:)) }
        set { addressTypeName = newValue?.rawValue }
    }

    /// Parsed on demand: the key's string is what syncs, and parsing costs a
    /// square root, so this is for scans rather than for view bodies.
    var parsedKey: ExtendedPublicKey? {
        extendedKey.flatMap { try? ExtendedPublicKey($0) }
    }

    var hasExtendedKey: Bool { extendedKey != nil }

    var derivedAddresses: [BitcoinAddress] { addressList.filter(\.isDerived) }

    /// Everything but a key's spent addresses: what the wallet's list shows,
    /// what the widget refetches, and what the "Updated" stamp is read from.
    var liveAddresses: [BitcoinAddress] { addressList.filter { !$0.isSpentDerived } }

    /// When the wallet's figures were last current. Read from the live
    /// addresses, but a key whose addresses are all spent still has a time:
    /// the last check of those.
    var lastUpdated: Date? {
        liveAddresses.isEmpty
            ? addressList.compactMap(\.lastUpdated).max()
            : liveAddresses.compactMap(\.lastUpdated).min()
    }

    /// Whose transaction histories Recent Activity fetches. A key's spent
    /// addresses are left out, all but the newest few on each chain, since a
    /// long-held wallet can have hundreds and the explorers throttle. Netting
    /// still counts every address as the wallet's own.
    var activitySources: [BitcoinAddress] {
        let recentSpent = Dictionary(grouping: addressList.filter(\.isSpentDerived)) { $0.derivationChain ?? 0 }
            .values
            .flatMap { $0.sorted { ($0.derivationIndex ?? 0) > ($1.derivationIndex ?? 0) }.prefix(Self.recentSpentPerChain) }
        return liveAddresses + recentSpent
    }

    private static let recentSpentPerChain = 5

    var spentDerivedCount: Int { addressList.count(where: \.isSpentDerived) }

    /// The first index past the last used address on a chain, where the next
    /// scan starts. Includes used addresses this wallet skipped because
    /// another wallet tracks them, or every scan would retread them.
    func nextIndex(on chain: AddressScanner.Chain, key: ExtendedPublicKey) -> Int {
        let used = derivedAddresses
            .filter { $0.derivationChain == chain.rawValue }
            .compactMap(\.derivationIndex)
        let skipped = KeyScanLog.highestSkippedIndex(for: key, on: chain) ?? -1
        return max(used.max() ?? -1, skipped) + 1
    }

    func watch(_ key: ExtendedPublicKey, as type: AddressType) {
        extendedKey = key.serialized
        keyAddressType = type
    }

    /// True while this wallet still exists and watches exactly this key as
    /// this type. A scan rechecks it after its long wait, since the key may
    /// have been stopped, changed or the wallet deleted in the meantime.
    func isWatching(_ key: ExtendedPublicKey, as type: AddressType) -> Bool {
        modelContext != nil && !isDeleted && extendedKey == key.serialized && keyAddressType == type
    }

    /// Indices below the last used address on a chain that aren't among the
    /// key's addresses here: never used when last looked at, or tracked
    /// elsewhere. The daily scan looks at them again.
    func holes(on chain: AddressScanner.Chain, key: ExtendedPublicKey) -> [Int] {
        let known = Set(
            derivedAddresses
                .filter { $0.derivationChain == chain.rawValue }
                .compactMap(\.derivationIndex)
        )
        return (0..<nextIndex(on: chain, key: key)).filter { !known.contains($0) }
    }

    /// Adds what a scan found. An address already tracked by hand, here or in
    /// another wallet, stays as it is: the same address twice would be
    /// counted twice, and one added by hand stays the person's to remove.
    func adopt(_ found: [AddressScanner.Found], key: ExtendedPublicKey, among wallets: [Wallet]) {
        var own: [String: BitcoinAddress] = [:]
        for address in addressList { own[address.address.lowercased()] = address }
        let elsewhere = Set(
            wallets.filter { $0.persistentModelID != persistentModelID }
                .flatMap(\.addressList)
                .map { $0.address.lowercased() }
        )

        var added: [BitcoinAddress] = []
        for item in found {
            let id = item.address.lowercased()
            if let existing = own[id] {
                if existing.isDerived {
                    existing.apply(item.summary.balance)
                } else {
                    KeyScanLog.recordSkipped(index: item.index, for: key, on: item.chain)
                }
            } else if elsewhere.contains(id) {
                KeyScanLog.recordSkipped(index: item.index, for: key, on: item.chain)
            } else {
                let address = BitcoinAddress(address: item.address)
                address.derivationChain = item.chain.rawValue
                address.derivationIndex = item.index
                address.apply(item.summary.balance)
                added.append(address)
                own[id] = address
            }
        }
        // One assignment, not one per address: each reassignment is diffed by
        // SwiftData and mirrored to CloudKit.
        if !added.isEmpty { addresses = addressList + added }
    }

    /// Two devices scanning before they've synced can each add the same
    /// address. A copy added by hand wins, then the earliest (one from before
    /// `addedAt` existed counts as earliest), so both devices delete the same
    /// copy and never both.
    func removeDuplicateAddresses() {
        let groups = Dictionary(grouping: addressList) { $0.address.lowercased() }
        for copies in groups.values where copies.count > 1 {
            let ordered = copies.sorted { lhs, rhs in
                if lhs.isDerived != rhs.isDerived { return !lhs.isDerived }
                return (lhs.addedAt ?? .distantPast) < (rhs.addedAt ?? .distantPast)
            }
            for extra in ordered.dropFirst() {
                addresses?.removeAll { $0.persistentModelID == extra.persistentModelID }
                extra.modelContext?.delete(extra)
            }
        }
    }

    /// Forgets the key and every address found through it. Addresses added by
    /// hand stay.
    func stopWatchingKey() {
        if let key = parsedKey { KeyScanLog.forget(key) }
        for address in derivedAddresses {
            addresses?.removeAll { $0.persistentModelID == address.persistentModelID }
            address.modelContext?.delete(address)
        }
        extendedKey = nil
        keyAddressType = nil
    }

    /// Takes on a pasted key and what its scan found. Both paste screens
    /// save through here, so they can't drift apart.
    func watch(_ scan: ScannedKey, among wallets: [Wallet]) {
        watch(scan.key, as: scan.addressType)
        adopt(scan.found, key: scan.key, among: wallets)
        if scan.isComplete { KeyScanLog.recordFullScan(for: scan.key) }
    }

    /// The wallet already watching this key, in any of its prefixes.
    static func owner(ofKey key: ExtendedPublicKey, in wallets: [Wallet]) -> Wallet? {
        wallets.first { wallet in
            guard let other = wallet.parsedKey else { return false }
            return other.publicKey == key.publicKey && other.chainCode == key.chainCode
        }
    }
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
            addresses: liveAddresses.map(\.address),
            balanceSatoshis: balance.confirmedSatoshis,
            pendingSatoshis: balance.pendingSatoshis,
            goalSatoshis: goalSatoshis,
            lastUpdated: lastUpdated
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
