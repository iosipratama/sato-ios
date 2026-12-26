import SwiftUI

/// The one place the app asks for money. Shown when a third wallet is added,
/// and from Settings once there is something to restore.
struct PaywallView: View {
    @Environment(StoreManager.self) private var store
    @Environment(\.dismiss) private var dismiss

    @Environment(\.dynamicTypeSize) private var textSize

    @State private var page: URL?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                eyebrow
                headline
                terms

                if textSize.isAccessibilitySize { footerLinks }
            }
            .padding(.horizontal, textSize.isAccessibilitySize ? 24 : 50)
            .padding(.top, 72)
            .padding(.bottom, 24)
            .readableWidth(.readableProse, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .top) { closeBar }
        .safeAreaInset(edge: .bottom) { purchaseBar }
        .background(Custom.backgroundBase)
        .webPage($page)
        .onAppear { store.clearMessage() }
        .onChange(of: store.isUnlocked) { _, unlocked in
            if unlocked { dismiss() }
        }
    }

    private var closeBar: some View {
        HStack {
            Spacer()
            SheetCloseButton { dismiss() }
        }
        .padding(.horizontal, 16)
    }

    private var eyebrow: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(Custom.accent)
                .frame(width: 12, height: 12)

            Text("Sato Plus")
                .font(.scaled(size: 12, weight: .semibold))
                .tracking(2.4)
                .textCase(.uppercase)
                .foregroundStyle(Custom.labelSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Own the app.")
                .foregroundStyle(Custom.labelPrimary)

            Text("Add as many wallets as you like.")
                .foregroundStyle(Custom.labelTertiary)
        }
        .font(.scaled(size: 48, weight: .medium))
        .fontDesign(.rounded)
        .tracking(-1.03)
        .lineSpacing(-4)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var terms: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(store.priceLine)
                .font(.scaled(size: 20, weight: .light))
                .tracking(0.34)
                .foregroundStyle(Custom.labelPrimary)
                .opacity(0.8)

            Text("Thanks for the support 🫶")
                .font(.scaled(size: 14))
                .foregroundStyle(Custom.labelTertiary)

            if let message = store.message {
                Text(message)
                    .font(.scaled(size: 14))
                    .foregroundStyle(.negative)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // The product is absent whenever the App Store can't be reached —
            // which is always, in the simulator — so this state says so rather
            // than leaving a dead button and no explanation.
            if store.product == nil {
                let row = rowLayout(spacing: 8)
                row {
                    Text("Can’t reach the App Store.")

                    Button("Try again") {
                        Task { await store.loadProduct() }
                    }
                    .foregroundStyle(.brand)
                }
                .font(.scaled(size: 14))
                .foregroundStyle(Custom.labelTertiary)
                .buttonStyle(.plain)
            }
        }
        .fontDesign(.rounded)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var purchaseBar: some View {
        VStack(spacing: 24) {
            ProminentCapsuleButton(
                title: store.isPurchasing ? "Purchasing" : "Continue",
                isBusy: store.isPurchasing,
                isEnabled: store.canPurchase
            ) {
                Task { await store.purchase() }
            }

            // Scrolls with the page at the accessibility sizes: pinned, it
            // would leave the page no room.
            if !textSize.isAccessibilitySize { footerLinks }
        }
        .padding(.bottom, 24)
    }

    /// A row, or a column at the sizes where a row of words no longer fits.
    private func rowLayout(spacing: CGFloat) -> AnyLayout {
        textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            : AnyLayout(HStackLayout(spacing: spacing))
    }

    /// The label keeps its place under the spinner, so the row doesn't shift.
    private var restoreButton: some View {
        Button {
            Task { await store.restore() }
        } label: {
            Text("Restore")
                .opacity(store.isRestoring ? 0 : 1)
                .overlay {
                    if store.isRestoring {
                        ProgressView()
                            .controlSize(.small)
                            .tint(Custom.labelSecondary)
                    }
                }
        }
        .disabled(store.isRestoring || store.isPurchasing)
        .accessibilityLabel(store.isRestoring ? "Restoring purchase" : "Restore purchase")
    }

    private var footerLinks: some View {
        let row = rowLayout(spacing: 32)

        return row {
            Group {
                Button("Terms") { page = SupportLinks.terms }
                    .accessibilityAddTraits(.isLink)
                Button("Privacy") { page = SupportLinks.privacy }
                    .accessibilityAddTraits(.isLink)
                restoreButton
            }
            // Small type, so the touch area reaches past the text.
            .contentShape(.rect.inset(by: -14))
        }
        .font(.scaled(size: 14, weight: .medium))
        .fontDesign(.rounded)
        .tracking(-0.31)
        // Faded through the colour: `.opacity` on the row stops the buttons
        // in it from receiving taps on iOS 27.
        .foregroundStyle(Custom.labelSecondary.opacity(0.3))
        .buttonStyle(.plain)
    }
}
