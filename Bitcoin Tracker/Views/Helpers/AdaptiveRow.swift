import SwiftUI

/// Two things at either end of a row, stacked at the accessibility text sizes
/// where they no longer fit side by side.
struct AdaptiveRow<Leading: View, Trailing: View>: View {
    var alignment: VerticalAlignment = .center
    var spacing: CGFloat?
    var minGap: CGFloat = 8
    var stackedSpacing: CGFloat = 4
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        if textSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: stackedSpacing) {
                leading
                trailing
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: alignment, spacing: spacing) {
                leading
                Spacer(minLength: minGap)
                trailing
            }
        }
    }
}
