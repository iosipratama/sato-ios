import CryptoKit
import Foundation

nonisolated enum Hashing {
    static func sha256(_ bytes: some Collection<UInt8>) -> [UInt8] {
        Array(SHA256.hash(data: Array(bytes)))
    }

    /// RIPEMD-160 of SHA-256: the 20-byte digest every address is built from.
    static func hash160(_ bytes: some Collection<UInt8>) -> [UInt8] {
        RIPEMD160.hash(sha256(bytes))
    }
}

/// Base58 with a four-byte double-SHA-256 checksum: legacy addresses and
/// extended keys.
nonisolated enum Base58 {
    private static let alphabet = Array("123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz".utf8)
    private static let values: [UInt8: Int] = Dictionary(
        uniqueKeysWithValues: alphabet.enumerated().map { ($1, $0) }
    )

    static func encodeCheck(_ payload: [UInt8]) -> String {
        encode(payload + checksum(payload))
    }

    static func decodeCheck(_ string: String) -> [UInt8]? {
        guard let data = decode(string), data.count > 4 else { return nil }
        let payload = Array(data.dropLast(4))
        guard checksum(payload) == Array(data.suffix(4)) else { return nil }
        return payload
    }

    static func encode(_ bytes: [UInt8]) -> String {
        let leadingZeros = bytes.prefix { $0 == 0 }.count
        var digits: [UInt8] = []  // little-endian base-58 digits
        for byte in bytes {
            var carry = Int(byte)
            for index in digits.indices {
                carry += Int(digits[index]) << 8
                digits[index] = UInt8(carry % 58)
                carry /= 58
            }
            while carry > 0 {
                digits.append(UInt8(carry % 58))
                carry /= 58
            }
        }
        let encoded = digits.reversed().map { alphabet[Int($0)] }
        return String(repeating: "1", count: leadingZeros) + String(decoding: encoded, as: UTF8.self)
    }

    static func decode(_ string: String) -> [UInt8]? {
        var bytes: [UInt8] = []  // little-endian
        for character in string.utf8 {
            guard var carry = values[character] else { return nil }
            for index in bytes.indices {
                carry += Int(bytes[index]) * 58
                bytes[index] = UInt8(carry & 0xFF)
                carry >>= 8
            }
            while carry > 0 {
                bytes.append(UInt8(carry & 0xFF))
                carry >>= 8
            }
        }
        let leadingZeros = string.utf8.prefix { $0 == UInt8(ascii: "1") }.count
        return [UInt8](repeating: 0, count: leadingZeros) + bytes.reversed()
    }

    private static func checksum(_ payload: [UInt8]) -> [UInt8] {
        Array(Hashing.sha256(Hashing.sha256(payload)).prefix(4))
    }
}

/// BIP 173 / BIP 350 encoding for SegWit addresses.
nonisolated enum Bech32 {
    private static let charset = Array("qpzry9x8gf2tvdw0s3jn54khce6mua7l".utf8)
    private static let generator: [UInt32] = [0x3B6A_57B2, 0x2650_8E6D, 0x1EA1_19FA, 0x3D42_33DD, 0x2A14_62B3]

    /// Version 0 programs use bech32; version 1 and later use bech32m.
    static func segwitAddress(program: [UInt8], version: UInt8, hrp: String = "bc") -> String {
        let data = [version] + convertBits(program, from: 8, to: 5)
        let constant: UInt32 = version == 0 ? 1 : 0x2BC8_30A3
        let values = expand(hrp) + data
        let mod = polymod(values + [0, 0, 0, 0, 0, 0]) ^ constant
        let checksum = (0..<6).map { UInt8((mod >> UInt32(5 * (5 - $0))) & 31) }
        let encoded = (data + checksum).map { charset[Int($0)] }
        return hrp + "1" + String(decoding: encoded, as: UTF8.self)
    }

    private static func polymod(_ values: [UInt8]) -> UInt32 {
        var checksum: UInt32 = 1
        for value in values {
            let top = checksum >> 25
            checksum = ((checksum & 0x1FF_FFFF) << 5) ^ UInt32(value)
            for index in 0..<5 where (top >> UInt32(index)) & 1 == 1 {
                checksum ^= generator[index]
            }
        }
        return checksum
    }

    private static func expand(_ hrp: String) -> [UInt8] {
        let bytes = Array(hrp.utf8)
        return bytes.map { $0 >> 5 } + [0] + bytes.map { $0 & 31 }
    }

    /// Regroups bits, padding the final group with zeros.
    private static func convertBits(_ data: [UInt8], from: Int, to: Int) -> [UInt8] {
        var accumulator = 0
        var bits = 0
        var result: [UInt8] = []
        let mask = (1 << to) - 1
        // Only the bits not yet emitted are kept, so a 32-byte program can't overflow.
        let keep = (1 << (from + to - 1)) - 1
        for value in data {
            accumulator = ((accumulator << from) | Int(value)) & keep
            bits += from
            while bits >= to {
                bits -= to
                result.append(UInt8((accumulator >> bits) & mask))
            }
        }
        if bits > 0 {
            result.append(UInt8((accumulator << (to - bits)) & mask))
        }
        return result
    }
}
