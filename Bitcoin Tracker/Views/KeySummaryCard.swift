import SwiftUI

/// What a pasted key turned up: its type, used addresses and balance, with
/// a type picker when a plain xpub couldn't say.
struct KeySummaryCard: View {
    let scan: ScannedKey
    let onChooseType: (AddressType) -> Void

    @Environment(PortfolioViewModel.self) private var viewModel

    private var findings: String {
        guard scan.isComplete else { return "Addresses will be found on the next refresh" }
        switch scan.found.count {
        case 0: return "No used addresses yet"
        case 1: return "1 used address · \(viewModel.formattedBTC(scan.balance.totalBTC))"
        case let count: return "\(count) used addresses · \(viewModel.formattedBTC(scan.balance.totalBTC))"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Circle()
                    .fill(.cardBackground)
                    .frame(width: 44, height: 44)
                    .overlay {
                        Image(systemName: "key.horizontal")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.label)
                    }
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(scan.isTypeKnown ? "\(scan.addressType.displayName) key" : "Extended public key")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.label)

                    Text(findings)
                        .font(.system(size: 14))
                        .foregroundStyle(.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .accessibilityElement(children: .combine)

            if !scan.isTypeKnown {
                HStack {
                    Text("Address type")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondaryLabel)

                    Spacer()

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
