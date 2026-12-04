import Foundation
import Testing

/// Published test vectors. If any of these fail, derived addresses are wrong
/// and the balances built on them can't be trusted.
struct DerivationTests {
    @Test(arguments: [
        ("", "9c1185a5c5e9fc54612808977ee8f548b2258d31"),
        ("abc", "8eb208f7e05d987a9b044a8e98c6b087f15a0bfc"),
        ("message digest", "5d0689ef49d2fae572b881b123a85ffa21595f36"),
        ("12345678901234567890123456789012345678901234567890123456789012345678901234567890",
         "9b752e45573d4b39f4dbd3323cab82bf63326bfb"),
    ])
    func ripemd160(input: String, expected: String) {
        #expect(hex(RIPEMD160.hash(Array(input.utf8))) == expected)
    }

    /// BIP 32 test vector 1, public derivation steps.
    @Test(arguments: [
        ("xpub68Gmy5EdvgibQVfPdqkBBCHxA5htiqg55crXYuXoQRKfDBFA1WEjWgP6LHhwBZeNK1VTsfTFUHCdrfp1bgwQ9xv5ski8PX9rL2dZXvgGDnw",
         UInt32(1),
         "xpub6ASuArnXKPbfEwhqN6e3mwBcDTgzisQN1wXN9BJcM47sSikHjJf3UFHKkNAWbWMiGj7Wf5uMash7SyYq527Hqck2AxYysAA7xmALppuCkwQ"),
        ("xpub6FHa3pjLCk84BayeJxFW2SP4XRrFd1JYnxeLeU8EqN3vDfZmbqBqaGJAyiLjTAwm6ZLRQUMv1ZACTj37sR62cfN7fe5JnJ7dh8zL4fiyLHV",
         UInt32(1_000_000_000),
         "xpub6H1LXWLaKsWFhvm6RVpEL9P4KfRZSW7abD2ttkWP3SSQvnyA8FSVqNTEcYFgJS2UaFcxupHiYkro49S8yGasTvXEYBVPamhGW6cFJodrTHy"),
    ])
    func bip32PublicDerivation(parent: String, index: UInt32, expected: String) throws {
        let key = try ExtendedPublicKey(parent)
        #expect(key.serialized == parent)
        #expect(try key.child(index).serialized == expected)
    }

    /// BIP 84: native SegWit from the "abandon … about" mnemonic.
    @Test func bip84NativeSegwit() throws {
        let key = try ExtendedPublicKey("zpub6rFR7y4Q2AijBEqTUquhVz398htDFrtymD9xYYfG1m4wAcvPhXNfE3EfH1r1ADqtfSdVCToUG868RvUUkgDKf31mGDtKsAYz2oz2AGutZYs")
        #expect(key.version.impliedAddressType == .nativeSegwit)
        #expect(try key.address(chain: 0, index: 0, as: .nativeSegwit) == "bc1qcr8te4kr609gcawutmrza0j4xv80jy8z306fyu")
        #expect(try key.address(chain: 0, index: 1, as: .nativeSegwit) == "bc1qnjg0jd8228aq7egyzacy8cys3knf9xvrerkf9g")
        #expect(try key.address(chain: 1, index: 0, as: .nativeSegwit) == "bc1q8c6fshw2dlwun7ekn9qwf37cu2rn755upcp6el")
    }

    /// BIP 49: SegWit wrapped in P2SH, same mnemonic.
    @Test func bip49NestedSegwit() throws {
        let key = try ExtendedPublicKey("ypub6Ww3ibxVfGzLrAH1PNcjyAWenMTbbAosGNB6VvmSEgytSER9azLDWCxoJwW7Ke7icmizBMXrzBx9979FfaHxHcrArf3zbeJJJUZPf663zsP")
        #expect(try key.address(chain: 0, index: 0, as: .nestedSegwit) == "37VucYSaXLCAsxYyAPfbSi9eh4iEcbShgf")
    }

    /// BIP 44: legacy, same mnemonic.
    @Test func bip44Legacy() throws {
        let key = try ExtendedPublicKey("xpub6BosfCnifzxcFwrSzQiqu2DBVTshkCXacvNsWGYJVVhhawA7d4R5WSWGFNbi8Aw6ZRc1brxMyWMzG3DSSSSoekkudhUd9yLb6qx39T9nMdj")
        #expect(try key.address(chain: 0, index: 0, as: .legacy) == "1LqBGSKuX5yYUonjxT5qGfpUsXKYYWeabA")
    }

    @Test func rejectsPrivateKeys() throws {
        let xpub = "xpub661MyMwAqRbcFtXgS5sYJABqqG9YLmC4Q1Rdap9gSE8NqtwybGhePY2gZ29ESFjqJoCu1Rupje8YtGqsefD265TMg7usUDFdp6W1EGMcet8"
        var data = try #require(Base58.decodeCheck(xpub))
        data.replaceSubrange(0..<4, with: [0x04, 0x88, 0xAD, 0xE4])
        #expect(throws: ExtendedPublicKey.ParseError.privateKey) {
            try ExtendedPublicKey(Base58.encodeCheck(data))
        }
    }

    @Test func rejectsTypos() {
        #expect(throws: ExtendedPublicKey.ParseError.notAnExtendedKey) {
            try ExtendedPublicKey("xpub661MyMwAqRbcFtXgS5sYJABqqG9YLmC4Q1Rdap9gSE8NqtwybGhePY2gZ29ESFjqJoCu1Rupje8YtGqsefD265TMg7usUDFdp6W1EGMcet9")
        }
        #expect(throws: ExtendedPublicKey.ParseError.notAnExtendedKey) {
            try ExtendedPublicKey("bc1qcr8te4kr609gcawutmrza0j4xv80jy8z306fyu")
        }
    }

    @Test func rejectsHardenedIndex() throws {
        let key = try ExtendedPublicKey("xpub6BosfCnifzxcFwrSzQiqu2DBVTshkCXacvNsWGYJVVhhawA7d4R5WSWGFNbi8Aw6ZRc1brxMyWMzG3DSSSSoekkudhUd9yLb6qx39T9nMdj")
        #expect(throws: ExtendedPublicKey.DerivationError.hardenedIndex) {
            try key.child(0x8000_0000)
        }
    }

    private func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}
