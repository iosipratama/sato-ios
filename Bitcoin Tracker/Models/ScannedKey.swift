import Foundation

/// What a pasted key turned up, held until it's saved.
struct ScannedKey {
    var key: ExtendedPublicKey
    var addressType: AddressType
    /// False for a plain xpub with no history in any form, where the person
    /// has to say which kind of addresses their wallet makes.
    var isTypeKnown: Bool
    var found: [AddressScanner.Found] = []
    /// False when the scan didn't finish, so the first refresh runs it in full.
    var isComplete = false

    /// A different type is a different set of addresses, so what the scan
    /// found no longer applies. Saved this way, the first refresh runs the
    /// full scan for the chosen type.
    mutating func choose(_ type: AddressType) {
        guard type != addressType else { return }
        addressType = type
        found = []
        isComplete = false
    }

    var balance: AddressBalance {
        found.reduce(.zero) { running, item in
            AddressBalance(
                confirmedSatoshis: running.confirmedSatoshis + item.summary.balance.confirmedSatoshis,
                pendingSatoshis: running.pendingSatoshis + item.summary.balance.pendingSatoshis
            )
        }
    }

    /// Works out the address type and finds every used address. Never throws:
    /// being offline is no verdict on the key, so it still saves, and the
    /// first refresh runs the scan.
    static func scan(_ key: ExtendedPublicKey, progress: @escaping AddressScanner.Progress) async -> ScannedKey {
        // An xpub with no history could be any type. Native SegWit is what
        // today's wallets make, so it's the starting guess the picker offers.
        let isTypeKnown = key.version != .xpub
        var scan = ScannedKey(
            key: key,
            addressType: isTypeKnown ? key.version.impliedAddressType : .nativeSegwit,
            isTypeKnown: isTypeKnown
        )
        do {
            if let detected = try await AddressScanner.detectAddressType(for: key) {
                scan.addressType = detected
                scan.isTypeKnown = true
            }
            scan.found = try await AddressScanner.scan(key, as: scan.addressType, gap: AddressScanner.fullGap, progress: progress)
            scan.isComplete = true
        } catch {}
        return scan
    }

    /// Why a pasted key was refused, in the words the paste screens show.
    static func message(for error: Error) -> String {
        switch error as? ExtendedPublicKey.ParseError {
        case .privateKey:
            privateKeyMessage
        case .testnet:
            "That’s a testnet key. Sato watches real bitcoin only."
        case .multisig:
            "Multisig wallets aren’t supported yet."
        default:
            incompleteMessage
        }
    }

    /// True for text that starts like a key but may have lost characters on
    /// the way, so it can be told apart from a mistyped address.
    static func hasKeyPrefix(_ text: String) -> Bool {
        ["xpub", "ypub", "zpub", "tpub", "upub", "vpub"].contains(String(text.prefix(4))) || looksPrivate(text)
    }

    /// Starts like a private key, whole or not. Even a damaged one is close
    /// enough to the real thing that it must leave the screen.
    static func looksPrivate(_ text: String) -> Bool {
        ["xprv", "yprv", "zprv", "tprv", "uprv", "vprv", "Yprv", "Zprv"].contains(String(text.prefix(4)))
    }

    static let privateKeyMessage = "That’s a private key, which can spend your bitcoin. Sato only needs the public one: an xpub, ypub or zpub."
    static let incompleteMessage = "That key looks incomplete. Try copying it again."
}
