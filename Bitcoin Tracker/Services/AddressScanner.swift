import Foundation

/// Finds which of an extended key's addresses have ever been used.
///
/// Wallets hand out addresses in order, so a run of unused ones means the
/// wallet hasn't gone further. Twenty is the gap BIP 44 sets and every major
/// wallet honours.
nonisolated enum AddressScanner {
    static let gapLimit = 20

    /// What an everyday refresh looks past the last used address. Enough for
    /// the next few receipts; the daily full scan catches anything further out.
    static let routineGap = Gap(receive: 5, change: 2)
    static let fullGap = Gap(receive: gapLimit, change: gapLimit)

    /// The same ceiling as balance refreshes, for the same throttling reason.
    private static let batchSize = 4

    /// Called with how many addresses have been checked so far.
    typealias Progress = @Sendable (Int) -> Void

    struct Gap: Sendable {
        var receive: Int
        var change: Int
    }

    /// Chain 0 receives, chain 1 takes change.
    enum Chain: Int, Sendable, CaseIterable {
        case receive = 0
        case change = 1
    }

    struct Found: Sendable, Equatable {
        var chain: Chain
        var index: Int
        var address: String
        var summary: AddressSummary
    }

    /// A ypub or zpub says what it is. A plain xpub is exported for every
    /// address type by some wallets, so its first receive address is looked up
    /// in each form; nil when none has history and the person has to say.
    @concurrent
    static func detectAddressType(for key: ExtendedPublicKey) async throws -> AddressType? {
        guard key.version == .xpub else { return key.version.impliedAddressType }

        let first = try key.child(UInt32(Chain.receive.rawValue)).child(0)
        // Newest first, so a tie (which can't happen on a real chain) favours
        // what a modern wallet would have made.
        let candidates: [AddressType] = [.nativeSegwit, .nestedSegwit, .legacy]

        let used = try await withThrowingTaskGroup(of: (AddressType, Bool).self) { group in
            for type in candidates {
                let address = first.address(as: type)
                group.addTask { (type, try await summary(for: address).isUsed) }
            }
            var used: Set<AddressType> = []
            for try await (type, isUsed) in group where isUsed { used.insert(type) }
            return used
        }
        return candidates.first(where: used.contains)
    }

    /// Both chains, each from its own starting index.
    @concurrent
    static func scan(
        _ key: ExtendedPublicKey,
        as type: AddressType,
        receiveFrom receiveStart: Int = 0,
        changeFrom changeStart: Int = 0,
        gap: Gap,
        progress: Progress? = nil
    ) async throws -> [Found] {
        let receive = try await scan(key, as: type, chain: .receive, from: receiveStart, gap: gap.receive) { checked in
            progress?(checked)
        }
        let checkedOnReceive = receive.checked
        let change = try await scan(key, as: type, chain: .change, from: changeStart, gap: gap.change) { checked in
            progress?(checkedOnReceive + checked)
        }
        return receive.found + change.found
    }

    @concurrent
    private static func scan(
        _ key: ExtendedPublicKey,
        as type: AddressType,
        chain: Chain,
        from start: Int,
        gap: Int,
        progress: Progress
    ) async throws -> (found: [Found], checked: Int) {
        let chainKey = try key.child(UInt32(chain.rawValue))
        var found: [Found] = []
        var unusedRun = 0
        var next = start

        while unusedRun < gap {
            let batch = try (next..<next + batchSize).map { index in
                (index, try chainKey.child(UInt32(index)).address(as: type))
            }
            next += batchSize

            let summaries = try await withThrowingTaskGroup(of: (Int, AddressSummary).self) { group in
                for (index, address) in batch {
                    group.addTask { (index, try await summary(for: address)) }
                }
                var summaries: [Int: AddressSummary] = [:]
                for try await (index, summary) in group { summaries[index] = summary }
                return summaries
            }

            for (index, address) in batch {
                guard let summary = summaries[index] else { continue }
                if summary.isUsed {
                    found.append(Found(chain: chain, index: index, address: address, summary: summary))
                    unusedRun = 0
                } else {
                    unusedRun += 1
                }
            }
            progress(next - start)
        }

        return (found, next - start)
    }

    /// Looks up particular indices on one chain: those below the last used
    /// address that weren't used at the last look. A wallet can hand out
    /// several addresses before any is paid, and one paid late sits below
    /// where the forward scan starts.
    @concurrent
    static func check(
        _ key: ExtendedPublicKey,
        as type: AddressType,
        chain: Chain,
        indices: [Int]
    ) async throws -> [Found] {
        guard !indices.isEmpty else { return [] }
        let chainKey = try key.child(UInt32(chain.rawValue))
        var found: [Found] = []

        for start in stride(from: 0, to: indices.count, by: batchSize) {
            let batch = try indices[start..<min(start + batchSize, indices.count)].map { index in
                (index, try chainKey.child(UInt32(index)).address(as: type))
            }
            try await withThrowingTaskGroup(of: Found?.self) { group in
                for (index, address) in batch {
                    group.addTask {
                        let summary = try await summary(for: address)
                        return summary.isUsed ? Found(chain: chain, index: index, address: address, summary: summary) : nil
                    }
                }
                for try await item in group {
                    if let item { found.append(item) }
                }
            }
        }
        return found
    }

    private static func summary(for address: String) async throws -> AddressSummary {
        try await BitcoinAPIService.retrying {
            try await BitcoinAPIService.shared.fetchSummary(for: address)
        }
    }
}
