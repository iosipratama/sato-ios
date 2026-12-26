import SwiftUI
import SwiftData

struct AddAddressView: View {
    let wallet: Wallet

    @Query private var allWallets: [Wallet]
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(PortfolioViewModel.self) private var viewModel
    @Environment(\.dynamicTypeSize) private var textSize

    @State private var addressText = ""
    @State private var previewBalance: AddressBalance?
    @State private var isValidating = false
    @State private var validationError: String?
    @State private var scannedKey: ScannedKey?
    @State private var checkedCount = 0

    /// Whitespace can't be part of an address or key, and a key copied from
    /// a wrapped export arrives with line breaks inside it.
    private var trimmedAddress: String {
        addressText.filter { !$0.isWhitespace }
    }

    private var isValidFormat: Bool {
        BitcoinAddress.isValidFormat(trimmedAddress)
    }

    /// Worked out once per edit: it decodes the whole string with a double
    /// SHA-256, and half the view's properties ask.
    @State private var isKey = false

    private var duplicateOwner: Wallet? {
        Wallet.owner(of: trimmedAddress, in: allWallets)
    }

    private var duplicateMessage: String? {
        // Whether another wallet has the key is asked once, when it's scanned:
        // answering here would parse every wallet's key on each redraw.
        if isKey {
            return wallet.hasExtendedKey ? "This wallet already watches a key." : nil
        }
        guard let owner = duplicateOwner else { return nil }
        return owner.persistentModelID == wallet.persistentModelID
            ? "This address is already in this wallet."
            : "This address is already tracked in “\(owner.name)”."
    }

    /// A key saves only once scanned: its type and addresses come from the scan.
    private var canSave: Bool {
        if isKey { return scannedKey != nil && duplicateMessage == nil }
        return isValidFormat && duplicateMessage == nil
    }

    private var canCheck: Bool {
        (isKey || isValidFormat) && duplicateMessage == nil && scannedKey == nil
    }

    private var checkTitle: String {
        guard isKey else { return isValidating ? "Checking…" : "Preview Balance" }
        guard isValidating else { return "Scan Key" }
        return checkedCount == 0 ? "Scanning…" : "Scanning · \(checkedCount) checked"
    }

    private var formatMessage: String? {
        guard !trimmedAddress.isEmpty, !isValidFormat, !isKey else { return nil }
        return ScannedKey.hasKeyPrefix(trimmedAddress)
            ? ScannedKey.incompleteMessage
            : "That doesn\u{2019}t look like a Bitcoin address or key."
    }

    /// A sample address rather than an instruction — it shows the shape of the
    /// thing being asked for. Styled through `prompt` because the placeholder
    /// SwiftUI draws for a plain title can't be coloured. Shortened at the
    /// accessibility sizes, where the field would shrink all of it to fit.
    private var addressPrompt: Text {
        let sample = "1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa"
        return Text(verbatim: textSize.isAccessibilitySize ? BitcoinAddress.shortened(sample) : sample)
            .font(.subheadline.monospaced())
            .foregroundStyle(Custom.labelQuaternary)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Address or xpub")
                            .font(.caption)
                            .foregroundStyle(.secondaryLabel)
                            .kerning(1.2)
                            .textCase(.uppercase)

                        TextField("", text: $addressText, prompt: addressPrompt)
                            .textFieldStyle(.plain)
                            .font(.subheadline.monospaced())
                            .foregroundStyle(.label)
                            .accessibilityLabel("Bitcoin address or extended public key")
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .padding(.vertical, 16)
                            .padding(.horizontal, 18)
                            .background(
                                RoundedRectangle(cornerRadius: .rowRadius)
                                    .fill(.controlFill)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: .rowRadius)
                                            .strokeBorder(.divider, lineWidth: 0.5)
                                    )
                            )
                            .onChange(of: addressText) { _, new in
                                previewBalance = nil
                                scannedKey = nil
                                isKey = ExtendedPublicKey.isExtendedKeyShaped(new.filter { !$0.isWhitespace })
                                // Emptied by the private-key guard below, whose
                                // warning has to outlive the text it removed.
                                guard !new.isEmpty else { return }
                                validationError = nil
                                refuseIfPrivateKey(new)
                            }
                    }

                    if canCheck {
                        Button {
                            Task { isKey ? await scanKey() : await validateAddress() }
                        } label: {
                            HStack(spacing: 8) {
                                if isValidating {
                                    ProgressView()
                                        .tint(.brand)
                                        .scaleEffect(0.85)
                                } else {
                                    Image(systemName: isKey ? "key.horizontal" : "magnifyingglass")
                                        .font(.subheadline)
                                }
                                Text(checkTitle)
                            }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.brand)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .overlay(
                                RoundedRectangle(cornerRadius: .rowRadius)
                                    .strokeBorder(.brand.opacity(0.4), lineWidth: 1)
                            )
                        }
                        .disabled(isValidating)
                    }

                    if let scannedKey {
                        KeySummaryCard(scan: scannedKey) { type in
                            self.scannedKey?.choose(type)
                        }
                    }

                    if let balance = previewBalance {
                        let btc = balance.totalBTC
                        VStack(spacing: 6) {
                            Text("Balance Preview")
                                .font(.caption)
                                .foregroundStyle(.secondaryLabel)
                                .kerning(1.2)
                                .textCase(.uppercase)

                            if viewModel.showsFiatValues {
                                Text(viewModel.formattedFiat(viewModel.fiatValue(btc: btc)))
                                    .font(.walletTotal)
                                    .foregroundStyle(.label)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.5)
                                    .fittingTextSize()
                                    .padding(.horizontal, 16)

                                Text(viewModel.formattedBTC(btc))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondaryLabel)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.5)
                                    .padding(.horizontal, 16)
                            } else {
                                Text(viewModel.formattedBTC(btc))
                                    .font(.walletTotal)
                                    .foregroundStyle(.label)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.5)
                                    .fittingTextSize()
                                    .padding(.horizontal, 16)
                            }

                            if balance.hasPending {
                                Text("\(viewModel.formattedPending(balance.pendingSatoshis)) pending")
                                    .font(.caption)
                                    .foregroundStyle(.brand)
                            }
                        }
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                        .background(
                            RoundedRectangle(cornerRadius: .rowRadius)
                                .fill(.controlFill)
                                .overlay(
                                    RoundedRectangle(cornerRadius: .rowRadius)
                                        .strokeBorder(.divider, lineWidth: 0.5)
                                )
                        )
                    }

                    if let message = duplicateMessage ?? validationError ?? formatMessage {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.negative)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 28)
                .padding(.bottom, 16)
                .fontDesign(.rounded)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .background(.appBackground)
            .navigationTitle("Add Address")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(.secondaryLabel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saveAddress()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(canSave ? Color.brand : Color.brandDisabled)
                    .disabled(!canSave)
                }
            }
        }
        .presentationDetents(scannedKey == nil && !textSize.isAccessibilitySize ? [.medium] : [.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(.appBackground)
    }

    private func validateAddress() async {
        let trimmed = trimmedAddress
        isValidating = true
        validationError = nil
        previewBalance = nil

        do {
            previewBalance = try await BitcoinAPIService.shared.fetchBalance(for: trimmed)
        } catch {
            validationError = error.localizedDescription
        }

        isValidating = false
    }

    /// Nothing that can spend stays on screen, even for a moment.
    private func refuseIfPrivateKey(_ text: String) {
        let compact = text.filter { !$0.isWhitespace }
        // Long enough to be a pasted private key rather than someone typing
        // "xprv"; damaged or whole, it goes at once.
        if ScannedKey.looksPrivate(compact), compact.count >= 100 {
            addressText = ""
            validationError = ScannedKey.privateKeyMessage
            return
        }
        guard ExtendedPublicKey.isExtendedKeyShaped(compact) else { return }
        do {
            _ = try ExtendedPublicKey(compact)
        } catch ExtendedPublicKey.ParseError.privateKey {
            addressText = ""
            validationError = ScannedKey.message(for: ExtendedPublicKey.ParseError.privateKey)
        } catch {}
    }

    private func scanKey() async {
        let key: ExtendedPublicKey
        do {
            key = try ExtendedPublicKey(trimmedAddress)
        } catch {
            if error as? ExtendedPublicKey.ParseError == .privateKey {
                // Taken off the screen at once; nothing that can spend belongs here.
                addressText = ""
            }
            validationError = ScannedKey.message(for: error)
            return
        }

        if let owner = Wallet.owner(ofKey: key, in: allWallets) {
            validationError = "This key is already watched in “\(owner.name)”."
            return
        }

        isValidating = true
        checkedCount = 0
        let scan = await ScannedKey.scan(key) { checked in
            // Callbacks can land out of order; the count only goes up.
            Task { @MainActor in checkedCount = max(checkedCount, checked) }
        }
        isValidating = false
        // Only if the field still holds the key that was scanned.
        guard (try? ExtendedPublicKey(trimmedAddress)) == key else { return }
        scannedKey = scan
    }

    /// Saving never requires the network — an unfetched address simply picks up its
    /// balance on the next refresh.
    private func saveAddress() {
        guard canSave else { return }

        if let scannedKey {
            wallet.watch(scannedKey, among: allWallets)
            dismiss()
            return
        }

        let btcAddress = BitcoinAddress(address: trimmedAddress)
        if let previewBalance {
            btcAddress.apply(previewBalance)
        }
        // SwiftData maintains the inverse; setting both sides can duplicate the row.
        wallet.add(btcAddress)
        dismiss()
    }
}

#Preview {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try! ModelContainer(for: Wallet.self, BitcoinAddress.self, configurations: config)

    let wallet = Wallet(name: "Test Wallet")
    container.mainContext.insert(wallet)

    let viewModel = PortfolioViewModel()

    return AddAddressView(wallet: wallet)
        .modelContainer(container)
        .environment(viewModel)
}
