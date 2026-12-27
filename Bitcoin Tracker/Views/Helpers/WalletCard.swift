import SwiftUI

struct WalletRow: View {
    let wallet: Wallet
    /// Only ever true beside the detail column on iPad, where the list has to
    /// say which wallet the right side is showing.
    var isSelected = false

    @Environment(PortfolioViewModel.self) private var viewModel
    @Environment(\.dynamicTypeSize) private var textSize

    // Both follow the gentlest curve: they mark the name rather than carry it,
    // and at its own rate they would crowd it out of the card.
    @ScaledMetric(relativeTo: .largeTitle) private var tileSize: CGFloat = 25
    @ScaledMetric(relativeTo: .largeTitle) private var ringSize: CGFloat = 22

    /// The balance panel's internal padding. The header borrows it as leading
    /// padding so the symbol tile lines up with the ₿ directly beneath it.
    private let panelInset: CGFloat = 12

    private var balance: AddressBalance { wallet.balance }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            balancePanel
        }
        // The list can offer less height than the card needs while a row resizes,
        // and the figures would shrink to meet it. Only width may do that.
        .fixedSize(horizontal: false, vertical: true)
        .padding(4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: .cardRadius, style: .continuous)
                .fill(Custom.fillPrimary)
        )
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: .cardRadius, style: .continuous)
                    .strokeBorder(Color.brand, lineWidth: 2)
            }
        }
        // Applied once here; every Text below inherits the rounded design.
        .fontDesign(.rounded)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var header: some View {
        Group {
            if textSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 9) {
                        symbolTile
                        Spacer(minLength: 8)
                        goalProgress
                    }

                    // Still read first, though it's drawn second.
                    name.accessibilitySortPriority(1)
                }
            } else {
                HStack(spacing: 9) {
                    symbolTile
                    name
                    Spacer(minLength: 8)
                    goalProgress
                }
            }
        }
        .padding(.top, panelInset)
        .padding(.horizontal, panelInset)
    }

    private var symbolTile: some View {
        RoundedRectangle(cornerRadius: tileSize * 8 / 25, style: .continuous)
            .fill(wallet.accent.color)
            .frame(width: tileSize, height: tileSize)
            .overlay {
                Image(systemName: wallet.symbol.systemName)
                    .font(.system(size: tileSize * 15 / 25, weight: .semibold))
                    .foregroundStyle(.onAccent)
            }
            .accessibilityHidden(true)
    }

    private var name: some View {
        Text(wallet.name)
            .font(.walletName)
            .foregroundStyle(Custom.labelSecondary)
    }

    @ViewBuilder
    private var goalProgress: some View {
        if let progress = wallet.goalProgress {
            HStack(spacing: 8) {
                Text(viewModel.formattedGoalPercent(progress))
                    .font(.walletFiat)
                    .foregroundStyle(Custom.labelTertiary)

                GoalRing(
                    progress: progress,
                    size: ringSize,
                    trackWidth: ringSize * 3 / 22,
                    progressWidth: ringSize * 5 / 22
                )
            }
        }
    }

    private var balancePanel: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Sized as a pair, so the fiat line never outgrows the balance.
            VStack(alignment: .leading, spacing: 4) {
                // ₿ and ≡ are literal characters rather than SF Symbols so they sit
                // on the text baseline and pick up the rounded design.
                HStack(spacing: 4) {
                    if let prefix = viewModel.amountPrefix {
                        Text(prefix)
                            .font(.walletBalanceMark)
                            .foregroundStyle(Custom.labelTertiary)
                    }

                    Text(viewModel.formattedAmount(btc: wallet.totalBTC))
                        .font(.walletBalance)
                        .foregroundStyle(.label)

                    if let suffix = viewModel.amountSuffix {
                        Text(suffix)
                            .font(.walletFiat)
                            .foregroundStyle(Custom.labelTertiary)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)

                if viewModel.showsFiatValues {
                    HStack(spacing: 2) {
                        Text("\u{2261}")
                            .font(.walletFiat)
                            .foregroundStyle(Custom.labelTertiary)

                        Text(viewModel.formattedFiatWhole(viewModel.fiatValue(btc: wallet.totalBTC)))
                            .font(.walletFiat)
                            .foregroundStyle(Custom.labelTertiary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                }
            }
            .fittingTextSize()

            if balance.hasPending {
                Text("\(viewModel.formattedPending(balance.pendingSatoshis)) pending")
                    .font(.caption)
                    .foregroundStyle(.brand)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(panelInset)
        .background(
            RoundedRectangle(cornerRadius: .cardInsetRadius, style: .continuous)
                .fill(Custom.backgroundBase)
        )
    }
}
