import SwiftUI

/// A titled group of settings rows on a single rounded surface. Rows are
/// separated by spacing alone — no hairlines. An optional footer explains the
/// group below the surface, the way the system's own grouped lists do.
struct SettingsGroup<Content: View>: View {
    let title: String?
    var footer: String?
    @ViewBuilder var content: Content

    var body: some View {
        // Two stacks rather than one: the footer sits 12 below the surface,
        // which a shared spacing of 8 would turn into 20.
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                if let title {
                    Text(title)
                        .font(.scaled(size: 17, weight: .semibold))
                        .foregroundStyle(.secondaryLabel)
                        .padding(.horizontal, 4)
                }

                VStack(spacing: 0) {
                    content
                }
                .background(
                    RoundedRectangle(cornerRadius: .cardRadius, style: .continuous)
                        .fill(.groupedBackground)
                )
            }

            if let footer {
                Text(footer)
                    .font(.scaled(size: 15))
                    .foregroundStyle(Custom.labelSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .padding(.top, 12)
            }
        }
    }
}

/// One row: leading glyph, label, and whatever the row is for on the trailing
/// side. The glyph is a template asset, so it tints from the colour roles
/// rather than carrying its own colour. At the accessibility text sizes the
/// label moves under the glyph, so it keeps the width of the row.
struct SettingsRow<Trailing: View>: View {
    private enum Glyph {
        case asset(ImageResource)
        case symbol(String)
    }

    private let glyph: Glyph
    private let title: String
    private let value: String?
    private let trailing: Trailing

    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .largeTitle) private var glyphSize: CGFloat = 22

    /// `value` is the row's current choice, shown just ahead of `trailing`.
    init(icon: ImageResource, title: String, value: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.glyph = .asset(icon)
        self.title = title
        self.value = value
        self.trailing = trailing()
    }

    /// For rows with no drawn asset of their own — the theme row, whose
    /// half-filled circle SF Symbols already draw well, and the debug screen,
    /// which isn't worth commissioning artwork for.
    init(systemImage: String, title: String, @ViewBuilder trailing: () -> Trailing) {
        self.glyph = .symbol(systemImage)
        self.title = title
        self.value = nil
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 14) {
            if textSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    glyphView
                    titleText
                    valueText
                }
                .multilineTextAlignment(.leading)

                Spacer(minLength: 0)

                trailing
            } else {
                glyphView
                titleText

                Spacer(minLength: 8)

                if value != nil {
                    HStack(spacing: 5) {
                        valueText
                        trailing
                    }
                } else {
                    trailing
                }
            }
        }
        .padding(.horizontal, 16)
        // Only once a label can wrap: at Large the minimum height is the row.
        .padding(.vertical, textSize > .large ? 12 : 0)
        .frame(minHeight: 52)
        // Without this the gap between the label and the trailing control isn't
        // hit-testable, so rows wrapped in a button only respond to their text.
        .contentShape(.rect)
    }

    private var titleText: some View {
        Text(title)
            .font(.scaled(size: 17, weight: .semibold))
            .foregroundStyle(.label)
            .multilineTextAlignment(.leading)
    }

    @ViewBuilder private var valueText: some View {
        if let value {
            Text(value)
                .font(.scaled(size: 17))
                .foregroundStyle(.label)
        }
    }

    private var glyphView: some View {
        Group {
            switch glyph {
            case .asset(let resource):
                Image(resource)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
            case .symbol(let name):
                Image(systemName: name)
                    .font(.system(size: glyphSize * 17 / 22))
            }
        }
        .frame(width: glyphSize, height: glyphSize)
        .foregroundStyle(.secondaryLabel)
        .accessibilityHidden(true)
    }
}

/// A row that opens a web page inside the app, with the chevron the design shows.
struct SettingsLinkRow: View {
    let icon: ImageResource
    let title: String
    let url: URL

    @State private var page: URL?

    var body: some View {
        Button {
            page = url
        } label: {
            SettingsRow(icon: icon, title: title) {
                Image(systemName: "chevron.right")
                    .font(.scaled(size: 14, weight: .semibold))
                    .foregroundStyle(.tertiaryLabel)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isLink)
        .webPage($page)
    }
}
