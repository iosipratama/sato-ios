import CryptoKit
import Foundation

/// A BIP 32 extended public key (xpub, ypub or zpub): enough to derive every
/// receive and change address of one wallet account, and nothing that can spend.
nonisolated struct ExtendedPublicKey: Equatable, Sendable {
    var version: Version
    var depth: UInt8
    var parentFingerprint: UInt32
    var childNumber: UInt32
    var chainCode: [UInt8]
    var publicKey: Secp256k1.Point

    /// The mainnet single-signature prefixes. The prefix only hints at the
    /// address type: many wallets export a plain xpub for SegWit accounts too.
    enum Version: UInt32, Sendable, CaseIterable {
        case xpub = 0x0488_B21E
        case ypub = 0x049D_7CB2
        case zpub = 0x04B2_4746

        var impliedAddressType: AddressType {
            switch self {
            case .xpub: .legacy
            case .ypub: .nestedSegwit
            case .zpub: .nativeSegwit
            }
        }
    }

    enum ParseError: Error, Equatable {
        case notAnExtendedKey
        /// xprv, yprv, zprv and their kin. Sato must never hold one.
        case privateKey
        case testnet
        case multisig
        case invalidPublicKey
    }

    enum DerivationError: Error, Equatable {
        case hardenedIndex
        /// BIP 32 says to skip such an index; the odds are below 1 in 2¹²⁷.
        case invalidChild
    }

    /// True for anything shaped like an extended key, public or private, so
    /// the caller can say why it was refused rather than "not an address".
    static func isExtendedKeyShaped(_ string: String) -> Bool {
        Base58.decodeCheck(string.trimmingCharacters(in: .whitespacesAndNewlines))?.count == 78
    }

    init(_ string: String) throws {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = Base58.decodeCheck(trimmed), data.count == 78 else {
            throw ParseError.notAnExtendedKey
        }

        let rawVersion = Self.uint32(data[0..<4])
        guard let version = Version(rawValue: rawVersion) else {
            throw Self.unsupported[rawVersion] ?? ParseError.notAnExtendedKey
        }
        guard let publicKey = Secp256k1.Point(compressed: data[45..<78]) else {
            throw ParseError.invalidPublicKey
        }

        self.version = version
        self.depth = data[4]
        self.parentFingerprint = Self.uint32(data[5..<9])
        self.childNumber = Self.uint32(data[9..<13])
        self.chainCode = Array(data[13..<45])
        self.publicKey = publicKey
    }

    private init(
        version: Version, depth: UInt8, parentFingerprint: UInt32,
        childNumber: UInt32, chainCode: [UInt8], publicKey: Secp256k1.Point
    ) {
        self.version = version
        self.depth = depth
        self.parentFingerprint = parentFingerprint
        self.childNumber = childNumber
        self.chainCode = chainCode
        self.publicKey = publicKey
    }

    /// Non-hardened child derivation (CKDpub).
    func child(_ index: UInt32) throws -> ExtendedPublicKey {
        guard index < 0x8000_0000 else { throw DerivationError.hardenedIndex }

        let message = publicKey.compressed + Self.bytes(index)
        let mac = Array(HMAC<SHA512>.authenticationCode(for: message, using: SymmetricKey(data: chainCode)))
        guard let tweak = UInt256(bigEndian: mac[0..<32]), !tweak.isZero, tweak < Secp256k1.n else {
            throw DerivationError.invalidChild
        }

        let sum = Secp256k1.add(
            Secp256k1.multiplyGenerator(by: tweak),
            Secp256k1.JacobianPoint(publicKey)
        )
        guard let childKey = sum.affine else { throw DerivationError.invalidChild }

        return ExtendedPublicKey(
            version: version,
            depth: depth &+ 1,
            parentFingerprint: fingerprint,
            childNumber: index,
            chainCode: Array(mac[32..<64]),
            publicKey: childKey
        )
    }

    /// The address at `chain/index` below this key: chain 0 receives, chain 1
    /// is change.
    func address(chain: UInt32, index: UInt32, as type: AddressType) throws -> String {
        try child(chain).child(index).address(as: type)
    }

    func address(as type: AddressType) -> String {
        type.address(forHash160: Hashing.hash160(publicKey.compressed))
    }

    var fingerprint: UInt32 {
        Self.uint32(Hashing.hash160(publicKey.compressed).prefix(4))
    }

    var serialized: String {
        var data = Self.bytes(version.rawValue)
        data.append(depth)
        data += Self.bytes(parentFingerprint)
        data += Self.bytes(childNumber)
        data += chainCode
        data += publicKey.compressed
        return Base58.encodeCheck(data)
    }

    private static let unsupported: [UInt32: ParseError] = [
        0x0488_ADE4: .privateKey, 0x049D_7878: .privateKey, 0x04B2_430C: .privateKey,
        0x0295_B005: .privateKey, 0x02AA_7A99: .privateKey,
        0x0435_8394: .privateKey, 0x044A_4E28: .privateKey, 0x045F_18BC: .privateKey,
        0x0435_87CF: .testnet, 0x044A_5262: .testnet, 0x045F_1C76: .testnet,
        0x0295_B43F: .multisig, 0x02AA_7ED3: .multisig,
    ]

    private static func uint32(_ bytes: some Collection<UInt8>) -> UInt32 {
        bytes.reduce(0) { $0 << 8 | UInt32($1) }
    }

    private static func bytes(_ value: UInt32) -> [UInt8] {
        [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> UInt32($0)) }
    }
}

/// How a public key becomes an address.
nonisolated enum AddressType: String, Codable, Sendable, CaseIterable {
    /// P2PKH, "1…" (BIP 44).
    case legacy
    /// P2SH-wrapped P2WPKH, "3…" (BIP 49).
    case nestedSegwit
    /// P2WPKH, "bc1q…" (BIP 84).
    case nativeSegwit

    var displayName: String {
        switch self {
        case .legacy: "Legacy"
        case .nestedSegwit: "Nested SegWit"
        case .nativeSegwit: "Native SegWit"
        }
    }

    func address(forHash160 hash: [UInt8]) -> String {
        switch self {
        case .legacy:
            Base58.encodeCheck([0x00] + hash)
        case .nestedSegwit:
            Base58.encodeCheck([0x05] + Hashing.hash160([0x00, 0x14] + hash))
        case .nativeSegwit:
            Bech32.segwitAddress(program: hash, version: 0)
        }
    }
}
