import Foundation

/// A 256-bit unsigned integer as four little-endian 64-bit limbs — the one
/// number size secp256k1 needs, with only the operations key derivation uses.
nonisolated struct UInt256: Equatable, Comparable, Sendable {
    /// `limbs[0]` is the least significant.
    var limbs: [UInt64]

    static let zero = UInt256(limbs: [0, 0, 0, 0])
    static let one = UInt256(limbs: [1, 0, 0, 0])

    init(limbs: [UInt64]) {
        precondition(limbs.count == 4)
        self.limbs = limbs
    }

    init?(bigEndian bytes: some Collection<UInt8>) {
        guard bytes.count == 32 else { return nil }
        var limbs: [UInt64] = [0, 0, 0, 0]
        for (offset, byte) in bytes.enumerated() {
            let limb = 3 - offset / 8
            limbs[limb] = limbs[limb] << 8 | UInt64(byte)
        }
        self.limbs = limbs
    }

    init?(hex: String) {
        guard hex.count == 64 else { return nil }
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        self.init(bigEndian: bytes)
    }

    var bigEndianBytes: [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(32)
        for limb in limbs.reversed() {
            for shift in stride(from: 56, through: 0, by: -8) {
                bytes.append(UInt8(truncatingIfNeeded: limb >> UInt64(shift)))
            }
        }
        return bytes
    }

    var isZero: Bool { limbs.allSatisfy { $0 == 0 } }
    var isOdd: Bool { limbs[0] & 1 == 1 }

    func bit(_ index: Int) -> Bool {
        (limbs[index / 64] >> UInt64(index % 64)) & 1 == 1
    }

    static func < (lhs: UInt256, rhs: UInt256) -> Bool {
        for index in (0..<4).reversed() where lhs.limbs[index] != rhs.limbs[index] {
            return lhs.limbs[index] < rhs.limbs[index]
        }
        return false
    }

    /// The sum modulo 2²⁵⁶, and whether it wrapped.
    func addingReportingOverflow(_ other: UInt256) -> (partialValue: UInt256, overflow: Bool) {
        var result: [UInt64] = [0, 0, 0, 0]
        var carry = false
        for index in 0..<4 {
            let (sum, overflowA) = limbs[index].addingReportingOverflow(other.limbs[index])
            let (total, overflowB) = sum.addingReportingOverflow(carry ? 1 : 0)
            result[index] = total
            carry = overflowA || overflowB
        }
        return (UInt256(limbs: result), carry)
    }

    /// The difference modulo 2²⁵⁶, and whether it borrowed.
    func subtractingReportingOverflow(_ other: UInt256) -> (partialValue: UInt256, overflow: Bool) {
        var result: [UInt64] = [0, 0, 0, 0]
        var borrow = false
        for index in 0..<4 {
            let (difference, overflowA) = limbs[index].subtractingReportingOverflow(other.limbs[index])
            let (total, overflowB) = difference.subtractingReportingOverflow(borrow ? 1 : 0)
            result[index] = total
            borrow = overflowA || overflowB
        }
        return (UInt256(limbs: result), borrow)
    }

    /// The full 512-bit product, as eight little-endian limbs.
    func multipliedFullWidth(by other: UInt256) -> [UInt64] {
        var result = [UInt64](repeating: 0, count: 8)
        for i in 0..<4 {
            var carry: UInt64 = 0
            for j in 0..<4 {
                // a·b + r + carry ≤ 2¹²⁸ − 1, so the high word never overflows.
                let (high, low) = limbs[i].multipliedFullWidth(by: other.limbs[j])
                let (sum, overflowA) = result[i + j].addingReportingOverflow(low)
                let (total, overflowB) = sum.addingReportingOverflow(carry)
                result[i + j] = total
                carry = high &+ (overflowA ? 1 : 0) &+ (overflowB ? 1 : 0)
            }
            result[i + 4] = carry
        }
        return result
    }
}
