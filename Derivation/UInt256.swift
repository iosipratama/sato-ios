import Foundation

/// A 256-bit unsigned integer as four little-endian 64-bit limbs — the one
/// number size secp256k1 needs, with only the operations key derivation uses.
///
/// Stored inline rather than as an array: a scan derives thousands of points,
/// and a heap allocation per arithmetic step made it ten times slower.
nonisolated struct UInt256: Equatable, Comparable, Sendable {
    /// `w0` is the least significant.
    var w0: UInt64
    var w1: UInt64
    var w2: UInt64
    var w3: UInt64

    static let zero = UInt256(0, 0, 0, 0)
    static let one = UInt256(1, 0, 0, 0)

    init(_ w0: UInt64, _ w1: UInt64, _ w2: UInt64, _ w3: UInt64) {
        self.w0 = w0
        self.w1 = w1
        self.w2 = w2
        self.w3 = w3
    }

    init?(bigEndian bytes: some Collection<UInt8>) {
        guard bytes.count == 32 else { return nil }
        var limbs: [UInt64] = [0, 0, 0, 0]
        for (offset, byte) in bytes.enumerated() {
            let limb = 3 - offset / 8
            limbs[limb] = limbs[limb] << 8 | UInt64(byte)
        }
        self.init(limbs[0], limbs[1], limbs[2], limbs[3])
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
        for limb in [w3, w2, w1, w0] {
            for shift in stride(from: 56, through: 0, by: -8) {
                bytes.append(UInt8(truncatingIfNeeded: limb >> UInt64(shift)))
            }
        }
        return bytes
    }

    var isZero: Bool { (w0 | w1 | w2 | w3) == 0 }
    var isOdd: Bool { w0 & 1 == 1 }

    func limb(_ index: Int) -> UInt64 {
        switch index {
        case 0: w0
        case 1: w1
        case 2: w2
        default: w3
        }
    }

    func bit(_ index: Int) -> Bool {
        (limb(index / 64) >> UInt64(index % 64)) & 1 == 1
    }

    /// Four bits starting at `4 · index`.
    func nibble(_ index: Int) -> Int {
        Int((limb(index / 16) >> UInt64((index % 16) * 4)) & 0xF)
    }

    static func < (lhs: UInt256, rhs: UInt256) -> Bool {
        if lhs.w3 != rhs.w3 { return lhs.w3 < rhs.w3 }
        if lhs.w2 != rhs.w2 { return lhs.w2 < rhs.w2 }
        if lhs.w1 != rhs.w1 { return lhs.w1 < rhs.w1 }
        return lhs.w0 < rhs.w0
    }

    /// The sum modulo 2²⁵⁶, and whether it wrapped.
    func addingReportingOverflow(_ other: UInt256) -> (partialValue: UInt256, overflow: Bool) {
        let (r0, c0) = Self.add(w0, other.w0, false)
        let (r1, c1) = Self.add(w1, other.w1, c0)
        let (r2, c2) = Self.add(w2, other.w2, c1)
        let (r3, c3) = Self.add(w3, other.w3, c2)
        return (UInt256(r0, r1, r2, r3), c3)
    }

    /// The difference modulo 2²⁵⁶, and whether it borrowed.
    func subtractingReportingOverflow(_ other: UInt256) -> (partialValue: UInt256, overflow: Bool) {
        let (r0, b0) = Self.subtract(w0, other.w0, false)
        let (r1, b1) = Self.subtract(w1, other.w1, b0)
        let (r2, b2) = Self.subtract(w2, other.w2, b1)
        let (r3, b3) = Self.subtract(w3, other.w3, b2)
        return (UInt256(r0, r1, r2, r3), b3)
    }

    /// The full 512-bit product as (low, high) halves.
    func multipliedFullWidth(by other: UInt256) -> (low: UInt256, high: UInt256) {
        var r: (UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0, 0, 0, 0, 0)
        withUnsafeMutableBytes(of: &r) { raw in
            let result = raw.bindMemory(to: UInt64.self)
            for i in 0..<4 {
                let a = limb(i)
                var carry: UInt64 = 0
                for j in 0..<4 {
                    // a·b + r + carry ≤ 2¹²⁸ − 1, so the high word never overflows.
                    let (high, low) = a.multipliedFullWidth(by: other.limb(j))
                    let (sum, overflowA) = result[i + j].addingReportingOverflow(low)
                    let (total, overflowB) = sum.addingReportingOverflow(carry)
                    result[i + j] = total
                    carry = high &+ (overflowA ? 1 : 0) &+ (overflowB ? 1 : 0)
                }
                result[i + 4] = carry
            }
        }
        return (UInt256(r.0, r.1, r.2, r.3), UInt256(r.4, r.5, r.6, r.7))
    }

    private static func add(_ a: UInt64, _ b: UInt64, _ carry: Bool) -> (UInt64, Bool) {
        let (sum, overflowA) = a.addingReportingOverflow(b)
        let (total, overflowB) = sum.addingReportingOverflow(carry ? 1 : 0)
        return (total, overflowA || overflowB)
    }

    private static func subtract(_ a: UInt64, _ b: UInt64, _ borrow: Bool) -> (UInt64, Bool) {
        let (difference, overflowA) = a.subtractingReportingOverflow(b)
        let (total, overflowB) = difference.subtractingReportingOverflow(borrow ? 1 : 0)
        return (total, overflowA || overflowB)
    }
}
