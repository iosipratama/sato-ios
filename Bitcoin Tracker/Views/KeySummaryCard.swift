import SwiftUI

/// What a pasted key turned up: its type, used addresses and balance, with
/// a type picker when a plain xpub couldn't say.
struct KeySummaryCard: View {
    let scan: ScannedKey
    let onChooseType: (AddressType) -> Void

    @Environment(PortfolioViewModel.self) private var viewModel
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .largeTitle) private var circleSize: CGFloat = 44

    private var findings: String {
        guard scan.isComplete else { return "Addresses will be found on the next refresh" }
        switch scan.found.count {
        case 0: return "No used addresses yet"
        case 1: return "1 used address · \(viewModel.formattedBTC(scan.balance.totalBTC))"
        case let count: return "\(count) used addresses · \(viewModel.formattedBTC(scan.balance.totalBTC))"
        }
    }

    var body: some View {
        let summaryLayout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 14))

        VStack(spacing: 0) {
            summaryLayout {
                Circle()
                    .fill(.cardBackground)
                    .frame(width: circleSize, height: circleSize)
                    .overlay {
                        Image(systemName: "key.horizontal")
                            .font(.system(size: circleSize * 17 / 44, weight: .semibold))
                            .foregroundStyle(.label)
                    }
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(scan.isTypeKnown ? "\(scan.addressType.displayName) key" : "Extended public key")
                        .font(.scaled(size: 17, weight: .semibold))
                        .foregroundStyle(.label)

                    Text(findings)
                        .font(.scaled(size: 14))
                        .foregroundStyle(.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .accessibilityElement(children: .combine)

            if !scan.isTypeKnown {
                AdaptiveRow {
                    Text("Address type")
                        .font(.scaled(size: 15))
                        .foregroundStyle(.secondaryLabel)
                } trailing: {
                    Picker("Address type", selection: Binding(get: { scan.addressType }, set: onChooseType)) {
                        ForEach(AddressType.allCases, id: \.self) { type in
                            Text(type.displayName).tag(type)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .tint(.brand)
                }
                .padding(.leading, 16)
                .padding(.trailing, 8)
                .padding(.bottom, 10)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .fill(.groupedBackground)
        )
    }
}
