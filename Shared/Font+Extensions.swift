import SwiftUI

/// A system font that follows the text size setting. Its size is exact at
/// Large, the default, and grows and shrinks from there.
///
/// Not a text style such as `.body`: those only come in Apple's sizes, and this
/// design uses several that aren't among them. Use `.font(.scaled(size: 17))`
/// for anything readable, and `.font(.system(size:))` only for a mark drawn
/// inside a shape that doesn't grow.
struct ScaledFont {
    let size: CGFloat
    var weight: Font.Weight = .regular
    var width: Font.Width = .standard

    static func scaled(size: CGFloat, weight: Font.Weight = .regular, width: Font.Width = .standard) -> ScaledFont {
        ScaledFont(size: size, weight: weight, width: width)
    }

    /// The style whose growth this size follows. Large type grows by a smaller
    /// share than small type, so a headline doesn't outgrow the screen.
    fileprivate var textStyle: Font.TextStyle {
        switch size {
        case ..<13: .caption
        case ..<14: .footnote
        case ..<16: .subheadline
        case ..<17: .callout
        case ..<19: .body
        case ..<22: .title3
        case ..<28: .title2
        case ..<32: .title
        default: .largeTitle
        }
    }
}

extension ScaledFont {
    /// The headline balance on a wallet's own screen. Same size the Georgia
    /// serif occupied, now in the rounded face the rest of the app uses.
    static let walletTotal = scaled(size: 32, weight: .bold)

    // Wallet card. `.fontDesign(.rounded)` is applied once on the card root and
    // cascades, so these deliberately don't carry a design of their own.
    static let walletName = scaled(size: 16, weight: .semibold)
    static let walletBalance = scaled(size: 17, weight: .bold)

    /// The ₿ ahead of the balance. Heavier than the figure it introduces, so it
    /// reads as a mark rather than a leading digit.
    static let walletBalanceMark = scaled(size: 17, weight: .heavy)
    static let walletFiat = scaled(size: 15, weight: .semibold)
}

extension View {
    func font(_ font: ScaledFont) -> some View {
        modifier(ScaledFontModifier(font: font))
    }

    /// Steps the whole view down through the text sizes until it fits, so a long
    /// balance is never cut off and its ₿ shrinks along with it. Never goes below
    /// Large, where the view is left exactly as it is. Apply it to a single view,
    /// and not inside a row that shares its width with something else.
    func fittingTextSize(in axes: Axis.Set = .horizontal, when isActive: Bool = true) -> some View {
        modifier(FittingTextSize(axes: axes, isActive: isActive))
    }
}

private struct ScaledFontModifier: ViewModifier {
    private let font: ScaledFont
    @ScaledMetric private var size: CGFloat

    init(font: ScaledFont) {
        self.font = font
        _size = ScaledMetric(wrappedValue: font.size, relativeTo: font.textStyle)
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: font.weight).width(font.width))
    }
}

private struct FittingTextSize: ViewModifier {
    let axes: Axis.Set
    let isActive: Bool
    @Environment(\.dynamicTypeSize) private var textSize

    func body(content: Content) -> some View {
        if isActive, textSize > .large {
            ViewThatFits(in: axes) {
                ForEach(DynamicTypeSize.allCases.filter { $0 >= .large && $0 <= textSize }.reversed(), id: \.self) { size in
                    content.dynamicTypeSize(size)
                }
            }
        } else {
            content
        }
    }
}
