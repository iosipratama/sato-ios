import Foundation

/// The elliptic curve Bitcoin keys live on, y² = x³ + 7 over the prime field p.
///
/// Public-key arithmetic only: no secret ever passes through here, so none of
/// this needs to run in constant time.
nonisolated enum Secp256k1 {
    static let p = UInt256(hex: "FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEFFFFFC2F")!
    static let n = UInt256(hex: "FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141")!

    static let generator = Point(
        x: UInt256(hex: "79BE667EF9DCBBAC55A06295CE870B07029BFCDB2DCE28D959F2815B16F81798")!,
        y: UInt256(hex: "483ADA7726A3C4655DA4FBFC0E1108A8FD17B448A68554199C47D08FFB10D4B8")!
    )

    private static let seven = UInt256(limbs: [7, 0, 0, 0])
    private static let inverseExponent = UInt256(hex: "FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEFFFFFC2D")!
    /// (p + 1) / 4. p ≡ 3 (mod 4), so a square root is a single exponentiation.
    private static let sqrtExponent = UInt256(hex: "3FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFBFFFFF0C")!

    /// A point in affine coordinates. Never the point at infinity.
    struct Point: Equatable, Sendable {
        var x: UInt256
        var y: UInt256

        /// A 33-byte SEC1 compressed key: 02 or 03 for the parity of y, then x.
        init?(compressed bytes: some Collection<UInt8>) {
            guard bytes.count == 33, let prefix = bytes.first, prefix == 2 || prefix == 3,
                  let x = UInt256(bigEndian: bytes.dropFirst()), x < Secp256k1.p else { return nil }
            let rhs = Secp256k1.add(Secp256k1.multiply(Secp256k1.square(x), x), Secp256k1.seven)
            guard let root = Secp256k1.squareRoot(rhs) else { return nil }
            self.x = x
            self.y = root.isOdd == (prefix == 3) ? root : Secp256k1.subtract(.zero, root)
        }

        init(x: UInt256, y: UInt256) {
            self.x = x
            self.y = y
        }

        var compressed: [UInt8] { [y.isOdd ? 3 : 2] + x.bigEndianBytes }
    }

    /// Jacobian coordinates (X/Z², Y/Z³) let addition skip a field inversion
    /// per step; only the final conversion back to affine pays for one.
    struct JacobianPoint: Sendable {
        var x: UInt256
        var y: UInt256
        var z: UInt256

        static let infinity = JacobianPoint(x: .one, y: .one, z: .zero)

        var isInfinity: Bool { z.isZero }

        init(x: UInt256, y: UInt256, z: UInt256) {
            self.x = x
            self.y = y
            self.z = z
        }

        init(_ point: Point) {
            self.init(x: point.x, y: point.y, z: .one)
        }

        var affine: Point? {
            guard !isInfinity else { return nil }
            let zInverse = Secp256k1.inverse(z)
            let zInverseSquared = Secp256k1.square(zInverse)
            return Point(
                x: Secp256k1.multiply(x, zInverseSquared),
                y: Secp256k1.multiply(y, Secp256k1.multiply(zInverseSquared, zInverse))
            )
        }
    }

    // MARK: - Group law

    static func multiply(_ point: Point, by scalar: UInt256) -> JacobianPoint {
        let base = JacobianPoint(point)
        var result = JacobianPoint.infinity
        for index in (0..<256).reversed() {
            result = double(result)
            if scalar.bit(index) { result = add(result, base) }
        }
        return result
    }

    static func double(_ point: JacobianPoint) -> JacobianPoint {
        guard !point.isInfinity, !point.y.isZero else { return .infinity }
        let a = square(point.x)
        let b = square(point.y)
        let c = square(b)
        let d = twice(subtract(subtract(square(add(point.x, b)), a), c))
        let e = add(twice(a), a)
        let x3 = subtract(square(e), twice(d))
        let y3 = subtract(multiply(e, subtract(d, x3)), twice(twice(twice(c))))
        let z3 = twice(multiply(point.y, point.z))
        return JacobianPoint(x: x3, y: y3, z: z3)
    }

    static func add(_ p1: JacobianPoint, _ p2: JacobianPoint) -> JacobianPoint {
        if p1.isInfinity { return p2 }
        if p2.isInfinity { return p1 }

        let z1z1 = square(p1.z)
        let z2z2 = square(p2.z)
        let u1 = multiply(p1.x, z2z2)
        let u2 = multiply(p2.x, z1z1)
        let s1 = multiply(multiply(p1.y, p2.z), z2z2)
        let s2 = multiply(multiply(p2.y, p1.z), z1z1)
        let h = subtract(u2, u1)
        let r = twice(subtract(s2, s1))

        if h.isZero {
            return r.isZero ? double(p1) : .infinity
        }

        let i = square(twice(h))
        let j = multiply(h, i)
        let v = multiply(u1, i)
        let x3 = subtract(subtract(square(r), j), twice(v))
        let y3 = subtract(multiply(r, subtract(v, x3)), twice(multiply(s1, j)))
        let z3 = multiply(subtract(subtract(square(add(p1.z, p2.z)), z1z1), z2z2), h)
        return JacobianPoint(x: x3, y: y3, z: z3)
    }

    // MARK: - Field arithmetic mod p
    // Every input is already reduced below p.

    static func add(_ a: UInt256, _ b: UInt256) -> UInt256 {
        let (sum, overflow) = a.addingReportingOverflow(b)
        guard overflow || sum >= p else { return sum }
        return sum.subtractingReportingOverflow(p).partialValue
    }

    static func subtract(_ a: UInt256, _ b: UInt256) -> UInt256 {
        let (difference, borrow) = a.subtractingReportingOverflow(b)
        guard borrow else { return difference }
        return difference.addingReportingOverflow(p).partialValue
    }

    static func twice(_ a: UInt256) -> UInt256 { add(a, a) }

    static func multiply(_ a: UInt256, _ b: UInt256) -> UInt256 {
        reduce(a.multipliedFullWidth(by: b))
    }

    static func square(_ a: UInt256) -> UInt256 { multiply(a, a) }

    static func inverse(_ a: UInt256) -> UInt256 { power(a, inverseExponent) }

    static func squareRoot(_ a: UInt256) -> UInt256? {
        let root = power(a, sqrtExponent)
        return square(root) == a ? root : nil
    }

    private static func power(_ base: UInt256, _ exponent: UInt256) -> UInt256 {
        var result = UInt256.one
        for index in (0..<256).reversed() {
            result = square(result)
            if exponent.bit(index) { result = multiply(result, base) }
        }
        return result
    }

    /// p = 2²⁵⁶ − 0x1000003D1, so 2²⁵⁶ ≡ 0x1000003D1 and the high half of a
    /// product folds back into the low half with one small multiplication.
    private static func reduce(_ wide: [UInt64]) -> UInt256 {
        let fold: UInt64 = 0x1_0000_03D1

        var low: [UInt64] = [0, 0, 0, 0]
        var carry: UInt64 = 0
        for index in 0..<4 {
            let (high, product) = wide[index + 4].multipliedFullWidth(by: fold)
            let (sum, overflowA) = wide[index].addingReportingOverflow(product)
            let (total, overflowB) = sum.addingReportingOverflow(carry)
            low[index] = total
            carry = high &+ (overflowA ? 1 : 0) &+ (overflowB ? 1 : 0)
        }

        let (high, product) = carry.multipliedFullWidth(by: fold)
        var (result, overflow) = UInt256(limbs: low).addingReportingOverflow(UInt256(limbs: [product, high, 0, 0]))
        if overflow {
            result = result.addingReportingOverflow(UInt256(limbs: [fold, 0, 0, 0])).partialValue
        }
        while result >= p {
            result = result.subtractingReportingOverflow(p).partialValue
        }
        return result
    }
}
