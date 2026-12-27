import Foundation
import Testing

struct FiatCurrencyTests {
    @Test(arguments: [
        ("id_ID", FiatCurrency.idr),
        ("de_DE", .eur),
        ("en_US", .usd),
        // The region decides, not the language.
        ("en_ID", .idr),
        // The króna isn't one of the currencies on offer.
        ("is_IS", .usd),
        // A language with no region has no currency at all.
        ("en", .usd),
    ])
    func startingCurrency(locale: String, expected: FiatCurrency) {
        #expect(FiatCurrency.starting(for: Locale(identifier: locale)) == expected)
    }
}
