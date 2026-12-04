import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct AddWalletFlow: View {
    @Query private var allWallets: [Wallet]
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(StoreManager.self) private var store
    @Environment(\.scenePhase) private var scenePhase

    private enum Step {
        case paste, customize
    }

    @State private var step: Step = .paste
    @State private var detent: PresentationDetent = .height(380)

    @State private var address = ""
    @State private var checkedBalance: AddressBalance?
    @State private var isChecking = false
    @State private var errorMessage: String?
    @State private var rejectedAddress = ""
    @FocusState private var isAddressFocused: Bool
    @State private var pasteButtonGeneration = 0

    /// Set when what was pasted is an extended key rather than an address.
    @State private var scannedKey: ScannedKey?
    @State private var isScanningKey = false
    @State private var checkedCount = 0

    @State private var name = ""
    @State private var accent: WalletAccent = .blue
    @State private var symbol: WalletSymbol = .family
    @State private var goalEnabled = false
    @State private var goalText = ""

    init() {
        #if DEBUG
        if ScreenshotScene.current == .addWallet {
            // Set as the initial value so it shows as pasted without the
            // field's change handler taking it straight on to the next step.
            _address = State(initialValue: SampleWallet.pasteExample)
        }
        #endif
    }

    private var trimmedAddress: String {
        address.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A key is three times an address's length, so it steps down a size
    /// further and gets more lines rather than shrinking to fit.
    private var fieldFontSize: CGFloat {
        switch address.count {
        case 91...: 17
        case 45...: 22
        default: 26
        }
    }

    /// The limit is part of `canSave` rather than a guard inside `save()`, so
    /// the confirm button greys out instead of silently doing nothing.
    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && store.canAddWallet(existing: allWallets.count)
            && hasUsableGoal
    }

    /// A goal switched on but left blank would be dropped on save without
    /// saying so, so the confirm button waits for it.
    private var hasUsableGoal: Bool {
        !goalEnabled || Wallet.goalSatoshis(fromBTCText: goalText) != nil
    }

    var body: some View {
        Group {
            switch step {
            case .paste: pasteStep
            case .customize: customizeStep
            }
        }
        .fontDesign(.rounded)
        .background(.appBackground)
        .presentationDetents([.height(380), .fraction(0.96)], selection: $detent)
        .presentationBackground(.appBackground)
    }

    // MARK: - Paste

    private var pasteStep: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "Add wallet") { dismiss() }

            Spacer(minLength: 0)

            VStack(spacing: 12) {
                addressField

                if let errorMessage, rejectedAddress == address {
                    Text(errorMessage)
                        .font(.system(size: 14))
                        .foregroundStyle(.negative)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 28)

            Spacer(minLength: 0)

            pasteAction
                .padding(.bottom, 28)
        }
    }

    /// A field, not a label: people tap the grey prompt to paste into it before
    /// they look for the button. A whole address arriving in an empty field is a
    /// paste and goes straight on, like the button; anything else waits for
    /// Return, which a vertical field delivers as a newline rather than through
    /// onSubmit. Counting characters instead would mistake fast typing, whose
    /// keystrokes can land in one update, for a paste.
    private var addressField: some View {
        TextField("", text: $address, prompt: addressPrompt, axis: .vertical)
            .font(.system(size: fieldFontSize, weight: .semibold))
            .foregroundStyle(Custom.labelPrimary)
            .multilineTextAlignment(.center)
            .lineLimit(1...5)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .keyboardType(.asciiCapable)
            .submitLabel(.continue)
            .focused($isAddressFocused)
            .disabled(isChecking)
            .accessibilityLabel("Bitcoin address or extended public key")
            .onChange(of: address) { old, new in
                // `accept` writes the field too; by the time that change lands
                // it is either checking the address or has rejected it.
                guard !isChecking, new != rejectedAddress else { return }
                let submitted = new.contains(where: \.isNewline)
                let candidate = BitcoinAddress.extracted(from: new)
                let pasted = old.isEmpty
                    && (BitcoinAddress.isValidFormat(candidate) || ExtendedPublicKey.isExtendedKeyShaped(candidate))
                guard submitted || pasted else { return }
                Task { await accept(new) }
            }
    }

    private var addressPrompt: Text {
        Text("Paste an address or xpub")
            .foregroundStyle(Custom.labelQuaternary)
    }

    private var busyTitle: String {
        guard isScanningKey else { return "Checking" }
        return checkedCount == 0 ? "Scanning" : "Scanning · \(checkedCount) checked"
    }

    @ViewBuilder
    private var pasteAction: some View {
        if isChecking {
            CapsuleActionButton(title: busyTitle, isBusy: true) {}
        } else {
            // PasteButton rather than a styled button over UIPasteboard: the
            // system treats it as explicit consent, so it never raises the
            // "Allow Paste?" alert that a programmatic read triggers every time.
            //
            // Plain text, generic text and URLs: wallet apps copy a `bitcoin:`
            // link as a URL, and some apps put no plain-text flavour on the
            // clipboard at all. A String-only button stays greyed out for both.
            PasteButton(supportedContentTypes: [.utf8PlainText, .plainText, .text, .url]) { providers in
                Task { @MainActor in
                    guard let pasted = await Self.text(from: providers) else { return }
                    await accept(pasted)
                }
            }
            .buttonBorderShape(.capsule)
            .labelStyle(.titleAndIcon)
            .tint(.brand)
            // The button only learns what's on the clipboard when it appears,
            // so one that sat behind another app while something was copied
            // there would stay greyed out. Coming back rebuilds it.
            .id(pasteButtonGeneration)
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { pasteButtonGeneration += 1 }
            }
        }
    }

    // MARK: - Customize

    private var customizeStep: some View {
        VStack(spacing: 0) {
            SheetHeader(
                title: "Customize",
                subtitle: BitcoinAddress.shortened(trimmedAddress),
                onClose: { dismiss() },
                onConfirm: save,
                canConfirm: canSave
            )

            ScrollView {
                VStack(spacing: 6) {
                    if let scannedKey {
                        KeySummaryCard(scan: scannedKey) { type in
                            self.scannedKey?.addressType = type
                        }
                    }

                    WalletCustomizer(
                        name: $name,
                        accent: $accent,
                        symbol: $symbol,
                        goalEnabled: $goalEnabled,
                        goalText: $goalText
                    )
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    // MARK: - Actions

    private func accept(_ pasted: String) async {
        // An address never contains whitespace, so any there came from the
        // clipboard or the field's Return and can go.
        let candidate = BitcoinAddress.extracted(from: pasted.filter { !$0.isWhitespace })
        address = candidate
        isAddressFocused = false
        errorMessage = nil
        checkedBalance = nil
        scannedKey = nil

        guard !candidate.isEmpty else { return }

        if ExtendedPublicKey.isExtendedKeyShaped(candidate) {
            await acceptKey(candidate)
            return
        }

        guard BitcoinAddress.isValidFormat(candidate) else {
            // A key that lost characters on the way fails its checksum; saying
            // so beats calling it a bad address.
            let keyPrefixes = ["xpub", "ypub", "zpub", "xprv", "yprv", "zprv", "tpub", "upub", "vpub"]
            if keyPrefixes.contains(String(candidate.prefix(4))) {
                reject(candidate, "That key looks incomplete. Try copying it again.")
            } else {
                reject(candidate, "That doesn’t look like a Bitcoin address or key.")
            }
            return
        }

        if let owner = Wallet.owner(of: candidate, in: allWallets) {
            reject(candidate, "This address is already tracked in “\(owner.name)”.")
            return
        }

        isChecking = true
        defer { isChecking = false }

        do {
            checkedBalance = try await BitcoinAPIService.shared.fetchBalance(for: candidate)
        } catch APIError.invalidAddress {
            reject(candidate, "No such address on the Bitcoin network.")
            return
        } catch {
            // A transport failure is not a verdict on the address. Adding one
            // already works offline; the balance arrives on the next refresh.
            checkedBalance = nil
        }

        advanceToCustomize()
    }

    private func acceptKey(_ candidate: String) async {
        let key: ExtendedPublicKey
        do {
            key = try ExtendedPublicKey(candidate)
        } catch ExtendedPublicKey.ParseError.privateKey {
            // Taken off the screen at once; nothing that can spend belongs here.
            address = ""
            reject("", "That’s a private key, which can spend your bitcoin. Sato only needs the public one: an xpub, ypub or zpub.")
            return
        } catch ExtendedPublicKey.ParseError.testnet {
            reject(candidate, "That’s a testnet key. Sato watches real bitcoin only.")
            return
        } catch ExtendedPublicKey.ParseError.multisig {
            reject(candidate, "Multisig wallets aren’t supported yet.")
            return
        } catch {
            reject(candidate, "That doesn’t look like a Bitcoin address or key.")
            return
        }

        if let owner = Wallet.owner(ofKey: key, in: allWallets) {
            reject(candidate, "This key is already watched in “\(owner.name)”.")
            return
        }

        isChecking = true
        isScanningKey = true
        checkedCount = 0
        defer {
            isChecking = false
            isScanningKey = false
        }

        // An xpub with no history could be any type. Native SegWit is what
        // today's wallets make, so it's the starting guess the picker offers.
        let isTypeKnown = key.version != .xpub
        var scan = ScannedKey(
            key: key,
            addressType: isTypeKnown ? key.version.impliedAddressType : .nativeSegwit,
            isTypeKnown: isTypeKnown
        )
        do {
            if let detected = try await AddressScanner.detectAddressType(for: key) {
                scan.addressType = detected
                scan.isTypeKnown = true
            }
            scan.found = try await AddressScanner.scan(key, as: scan.addressType, gap: AddressScanner.fullGap) { checked in
                Task { @MainActor in checkedCount = checked }
            }
            scan.isComplete = true
        } catch {
            // As with an address, being offline is no verdict on the key: it
            // saves, and the first refresh does the scan.
        }

        scannedKey = scan
        advanceToCustomize()
    }

    private static func text(from providers: [NSItemProvider]) async -> String? {
        for provider in providers {
            if let string = try? await provider.loadTransferable(String.self) { return string }
            if let url = try? await provider.loadTransferable(URL.self) { return url.absoluteString }
        }
        return nil
    }

    /// Kept with the address it was about, so editing the field clears it
    /// without the edit having to be told apart from `accept` setting it.
    private func reject(_ candidate: String, _ message: String) {
        rejectedAddress = candidate
        errorMessage = message
    }

    private func advanceToCustomize() {
        symbol = Wallet.defaultSymbol(for: trimmedAddress)
        accent = Wallet.defaultAccent(for: trimmedAddress)
        withAnimation(.smooth) {
            step = .customize
            detent = .fraction(0.96)
        }
    }

    private func save() {
        guard canSave else { return }

        let wallet = Wallet(name: name.trimmingCharacters(in: .whitespacesAndNewlines))
        wallet.symbol = symbol
        wallet.accent = accent
        wallet.goalSatoshis = goalEnabled ? Wallet.goalSatoshis(fromBTCText: goalText) : nil

        if let scannedKey {
            wallet.watch(scannedKey.key, as: scannedKey.addressType)
            wallet.adopt(scannedKey.found, among: allWallets)
            if scannedKey.isComplete { KeyScanLog.recordFullScan(for: scannedKey.key) }
        } else {
            let btcAddress = BitcoinAddress(address: trimmedAddress)
            if let checkedBalance {
                btcAddress.apply(checkedBalance)
            }
            wallet.add(btcAddress)
        }

        modelContext.insert(wallet)
        dismiss()
    }
}

/// What a pasted key turned up, held until the wallet is saved.
struct ScannedKey {
    var key: ExtendedPublicKey
    var addressType: AddressType
    /// False for a plain xpub with no history in any form, where the person
    /// has to say which kind of addresses their wallet makes.
    var isTypeKnown: Bool
    var found: [AddressScanner.Found] = []
    /// False when the scan didn't finish, so the first refresh runs it in full.
    var isComplete = false

    var balance: AddressBalance {
        found.reduce(.zero) { running, item in
            AddressBalance(
                confirmedSatoshis: running.confirmedSatoshis + item.summary.balance.confirmedSatoshis,
                pendingSatoshis: running.pendingSatoshis + item.summary.balance.pendingSatoshis
            )
        }
    }
}

/// The key's findings above the customizer, in the same card shape.
private struct KeySummaryCard: View {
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

/// Editing an existing wallet's name, colour and symbol.
struct EditWalletView: View {
    @Bindable var wallet: Wallet
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var accent: WalletAccent = .blue
    @State private var symbol: WalletSymbol = .family
    @State private var goalEnabled = false
    @State private var goalText = ""

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!goalEnabled || Wallet.goalSatoshis(fromBTCText: goalText) != nil)
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(
                title: "Customize",
                onClose: { dismiss() },
                onConfirm: save,
                canConfirm: canSave
            )

            ScrollView {
                WalletCustomizer(
                    name: $name,
                    accent: $accent,
                    symbol: $symbol,
                    goalEnabled: $goalEnabled,
                    goalText: $goalText
                )
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .fontDesign(.rounded)
        .background(.appBackground)
        .presentationSizing(.fitted)
        .presentationBackground(.appBackground)
        .task {
            // Seeded once on appear: reading straight from the model would make
            // every keystroke a write.
            // Untransacted, the goal card would animate open the moment the
            // sheet appears, as though someone had just switched it on.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                name = wallet.name
                accent = wallet.accent
                symbol = wallet.symbol
                goalEnabled = wallet.hasGoal
                goalText = wallet.goalEditText
            }
        }
    }

    private func save() {
        guard canSave else { return }
        wallet.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        wallet.accent = accent
        wallet.symbol = symbol
        // Switching the goal off clears the target rather than parking it.
        wallet.goalSatoshis = goalEnabled ? Wallet.goalSatoshis(fromBTCText: goalText) : nil
        dismiss()
    }
}

private extension NSItemProvider {
    func loadTransferable<T: Transferable & Sendable>(_ type: T.Type) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            _ = loadTransferable(type: type) { continuation.resume(with: $0) }
        }
    }
}
