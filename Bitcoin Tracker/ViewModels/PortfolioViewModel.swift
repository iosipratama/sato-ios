import Foundation
import SwiftData
import SwiftUI

@Observable
@MainActor
final class PortfolioViewModel {
    private enum Key {
        static let currency = "selectedCurrency"
        static let showFiat = "showFiat"
        static let showSatoshi = "showSatoshi"
        static let flipToHide = "flipToHideBalance"
        static let theme = "appTheme"
    }

    /// Public explorer APIs throttle aggressive clients, and a throttled response
    /// surfaces as an error badge on a wallet row. Stay well under.
    private static let maxConcurrentFetches = 4

    var isLoading = false
    var priceError: String?
    /// True when the last refresh reached nothing. Drives a quiet staleness
    /// marker beside the "Updated" stamp — the reason itself is not shown,
    /// because a stale figure is still a true one.
    var lastRefreshFailed = false

    /// How long to wait before the one quiet retry. Most transport failures are
    /// transient, so the calmest fix is the one nobody sees.
    private static let retryDelay = Duration.seconds(3)

    /// Long enough that hopping between apps to copy an address stays quiet.
    private static let returnRefreshInterval: TimeInterval = 5 * 60

    private var lastRefreshStarted: Date?

    /// Whether coming back to the app should fetch again. A failed refresh is
    /// retried on any return, so its stamp doesn't outlive the bad connection.
    /// False before the first refresh, which belongs to the launch.
    var isDueOnReturn: Bool {
        guard let lastRefreshStarted else { return false }
        return lastRefreshFailed || lastRefreshStarted.addingTimeInterval(Self.returnRefreshInterval) < .now
    }

    var prices: [String: Double] = [:]

    var selectedCurrency: FiatCurrency {
        didSet {
            guard selectedCurrency != oldValue else { return }
            UserDefaults.standard.set(selectedCurrency.rawValue, forKey: Key.currency)
        }
    }

    var showFiat: Bool {
        didSet {
            guard showFiat != oldValue else { return }
            UserDefaults.standard.set(showFiat, forKey: Key.showFiat)
        }
    }

    /// Denominate in satoshis rather than BTC. Below a whole coin a sats figure
    /// is easier to read than eight decimal places.
    var showSatoshi: Bool {
        didSet {
            guard showSatoshi != oldValue else { return }
            UserDefaults.standard.set(showSatoshi, forKey: Key.showSatoshi)
        }
    }

    /// Turn the phone face down and the figures become asterisks; turn it face
    /// down again to bring them back. Off by default: a balance that vanishes
    /// unasked reads as a bug.
    var flipToHideBalance: Bool {
        didSet {
            guard flipToHideBalance != oldValue else { return }
            UserDefaults.standard.set(flipToHideBalance, forKey: Key.flipToHide)

            if flipToHideBalance {
                flipDetector.start()
            } else {
                flipDetector.stop()
                balancesHidden = false
            }
        }
    }

    /// Applied once, at the root of the scene. Lives beside the other display
    /// settings rather than in `@AppStorage` so the Settings row and the app
    /// entry point read the same value through the same object.
    var theme: AppTheme {
        didSet {
            guard theme != oldValue else { return }
            UserDefaults.standard.set(theme.rawValue, forKey: Key.theme)
        }
    }

    /// Latched by the flip rather than mirroring the orientation, so a covered
    /// balance stays covered once the phone is picked back up. Never persisted:
    /// a launch always starts with the figures showing.
    private(set) var balancesHidden = false

    #if DEBUG
    /// Wins over the real thing, so the masking can be checked on a simulator,
    /// which has no orientation to report.
    var forcesHiddenBalances = false

    /// The latest gravity sample and what the detector made of it, live, for
    /// the debug screen.
    private(set) var flipReadout = "not monitoring"
    #endif

    /// The one question the formatters ask.
    var hidesBalances: Bool {
        #if DEBUG
        if forcesHiddenBalances { return true }
        #endif
        return balancesHidden
    }

    var isMonitoringFlip: Bool { flipDetector.isMonitoring }

    private let flipDetector = FlipDetector()

    init() {
        let defaults = UserDefaults.standard
        selectedCurrency = Self.launchCurrency(in: defaults)
        showFiat = defaults.object(forKey: Key.showFiat) as? Bool ?? true
        showSatoshi = defaults.object(forKey: Key.showSatoshi) as? Bool ?? false
        flipToHideBalance = defaults.bool(forKey: Key.flipToHide)
        theme = defaults.string(forKey: Key.theme)
            .flatMap(AppTheme.init(rawValue:)) ?? .automatic

        flipDetector.onFlip = { [weak self] in
            self?.balancesHidden.toggle()
        }

        #if DEBUG
        flipDetector.onSample = { [weak self] gravityZ, isFaceDown in
            let z = gravityZ.formatted(.number.precision(.fractionLength(2)).sign(strategy: .always()))
            self?.flipReadout = "z \(z) · \(isFaceDown ? "face down" : "not face down")"
        }
        #endif
    }

    /// The saved currency, or the one to start with when none is saved.
    private static func launchCurrency(in defaults: UserDefaults) -> FiatCurrency {
        #if DEBUG
        // App Store screenshots are in dollars whatever the simulator's region
        // or saved currency.
        if ScreenshotScene.current != nil { return .usd }
        #endif

        if let saved = defaults.string(forKey: Key.currency).flatMap(FiatCurrency.init(rawValue:)) {
            return saved
        }

        // Up to 1.4 a currency was saved only when someone changed it, so
        // anyone past Welcome with none saved has been seeing dollars.
        let isExistingUser = defaults.bool(forKey: AppStorageKey.hasCompletedWelcome)
        return isExistingUser ? .usd : FiatCurrency.starting(for: .current)
    }

    /// Saves the starting currency, so it doesn't follow the phone when its
    /// region changes. Called once the app is on screen rather than from
    /// `init`: iCloud can launch it in the background before the first unlock
    /// after a restart, when saved settings may read as empty, and saving a
    /// guess then would replace the currency someone picked.
    func saveStartingCurrency() {
        #if DEBUG
        if ScreenshotScene.current != nil { return }
        #endif

        let defaults = UserDefaults.standard
        let currency = Self.launchCurrency(in: defaults)
        if selectedCurrency != currency { selectedCurrency = currency }
        if defaults.string(forKey: Key.currency) != currency.rawValue {
            defaults.set(currency.rawValue, forKey: Key.currency)
        }
    }

    // MARK: - Flip to hide

    /// Driven by the scene phase: nothing reads the accelerometer while the app
    /// is in the background or behind a locked screen.
    func startFlipMonitoring() {
        guard flipToHideBalance else { return }
        flipDetector.start()
    }

    func stopFlipMonitoring() {
        flipDetector.stop()

        #if DEBUG
        flipReadout = "not monitoring"
        #endif
    }

    // MARK: - Formatting

    /// Every figure on screen goes through here, and so does every figure in the
    /// widget. Rebuilt on each read rather than stored: it is five words wide,
    /// and a stored copy is one more thing that can fall out of step with the
    /// settings it mirrors.
    var formatter: BalanceFormatter {
        BalanceFormatter(
            currency: selectedCurrency,
            showSatoshi: showSatoshi,
            showFiat: showFiat,
            price: currentPrice,
            hidesBalances: hidesBalances
        )
    }

    var currentPrice: Double {
        prices[selectedCurrency.apiKey] ?? 0
    }

    /// False when the price fetch failed or hasn't landed yet. Without this check a
    /// failed fetch renders every holding as "$0.00", which reads as "your bitcoin is gone".
    var isFiatAvailable: Bool { formatter.isFiatAvailable }

    var showsFiatValues: Bool { formatter.showsFiatValues }

    func fiatValue(btc: Double) -> Double { formatter.fiatValue(btc: btc) }

    func formattedBTC(_ value: Double) -> String { formatter.formattedBTC(value) }

    /// The bare figure, without a unit. The card draws the unit itself so it can
    /// style it separately.
    func formattedAmount(btc: Double) -> String { formatter.formattedAmount(btc: btc) }

    /// ₿ leads a BTC figure; a sats figure is trailed by its unit instead, since
    /// ₿ denotes whole coins and would be wrong in front of a satoshi count.
    var amountPrefix: String? { formatter.amountPrefix }
    var amountSuffix: String? { formatter.amountSuffix }

    func formattedPending(_ satoshis: Int64) -> String { formatter.formattedPending(satoshis) }

    /// Keeps the cents, for the add-address balance preview where the exact
    /// figure is being confirmed.
    func formattedFiat(_ value: Double) -> String { formatter.formattedFiat(value) }

    /// Whole currency units, used wherever a balance is displayed.
    func formattedFiatWhole(_ value: Double) -> String { formatter.formattedFiatWhole(value) }

    func formattedGoalAmount(btc: Double) -> String { formatter.formattedGoalAmount(btc: btc) }
    func formattedGoalBTC(_ value: Double) -> String { formatter.formattedGoalBTC(value) }
    func formattedGoalPercent(_ progress: Double) -> String { formatter.formattedGoalPercent(progress) }

    func refreshPrices() async {
        do {
            prices = try await PriceService.shared.fetchPrices()
            priceError = nil
        } catch {
            priceError = error.localizedDescription
        }
    }

    func refreshBalances(wallets: [Wallet]) async {
        guard !isLoading else { return }
        isLoading = true
        lastRefreshStarted = .now
        defer { isLoading = false }

        await refreshPrices()

        // Started once balances are in, so its requests don't share the
        // explorer's patience with them, and not awaited, like the retry
        // below: a key's scan can run to dozens of requests, and
        // pull-to-refresh would hold its spinner for all of them. What it
        // finds arrives with its balance already applied.
        defer {
            if !isDiscovering, wallets.contains(where: \.hasExtendedKey) {
                Task { [weak self] in await self?.discoverAddresses(in: wallets) }
            }
        }

        let addresses = wallets.flatMap(\.addressList).filter(Self.isDue)
        guard !addresses.isEmpty else {
            lastRefreshFailed = false
            return
        }

        let stillFailing = await apply(to: addresses)
        lastRefreshFailed = stillFailing.count == addresses.count

        guard !stillFailing.isEmpty else { return }

        // Deliberately not awaited: `.refreshable` holds its spinner for as long
        // as this call runs, so retrying inline would make every pull-to-refresh
        // feel three seconds slower.
        Task { [weak self] in
            try? await Task.sleep(for: Self.retryDelay)
            await self?.retryQuietly(stillFailing)
        }
    }

    // MARK: - Extended keys

    /// How long a key's spent addresses, and the full twenty-address lookahead,
    /// go between checks.
    private static let fullScanInterval: TimeInterval = 24 * 60 * 60

    private static func isDue(_ address: BitcoinAddress) -> Bool {
        guard address.isSpentDerived, let updated = address.lastUpdated else { return true }
        return updated.addingTimeInterval(fullScanInterval) < .now
    }

    private var isDiscovering = false

    /// Looks past each key's last used address for new ones. Quiet on failure:
    /// the addresses already found still refresh, and the next pull tries again.
    private func discoverAddresses(in wallets: [Wallet]) async {
        guard !isDiscovering else { return }
        isDiscovering = true
        defer { isDiscovering = false }

        for wallet in wallets where !wallet.isDeleted && wallet.hasExtendedKey {
            wallet.removeDuplicateAddresses()

            guard let key = wallet.parsedKey, var type = wallet.keyAddressType else { continue }
            let isFullScan = KeyScanLog.isFullScanDue(for: key, interval: Self.fullScanInterval)

            do {
                // A plain xpub saved before anything was found may carry a
                // guessed type. Once history appears in some form, that wins.
                if isFullScan, key.version == .xpub, wallet.derivedAddresses.isEmpty,
                   let detected = try await AddressScanner.detectAddressType(for: key),
                   detected != type, wallet.isWatching(key, as: type) {
                    wallet.keyAddressType = detected
                    type = detected
                }

                var found = try await AddressScanner.scan(
                    key,
                    as: type,
                    receiveFrom: wallet.nextIndex(on: .receive, key: key),
                    changeFrom: wallet.nextIndex(on: .change, key: key),
                    gap: isFullScan ? AddressScanner.fullGap : AddressScanner.routineGap
                )
                if isFullScan {
                    for chain in AddressScanner.Chain.allCases {
                        found += try await AddressScanner.check(
                            key, as: type, chain: chain, indices: wallet.holes(on: chain, key: key)
                        )
                    }
                }

                // The scan took a while; the key may have been stopped or the
                // wallet deleted since it began, and other wallets may have
                // gained addresses that mustn't be counted twice.
                guard wallet.isWatching(key, as: type) else { continue }
                let current = (try? wallet.modelContext?.fetch(FetchDescriptor<Wallet>())) ?? wallets
                wallet.adopt(found, key: key, among: current)
                if isFullScan { KeyScanLog.recordFullScan(for: key) }
            } catch {
                continue
            }
        }
    }

    /// Fetches the given addresses and writes the results back, returning those
    /// that still failed.
    @discardableResult
    private func apply(to addresses: [BitcoinAddress]) async -> [BitcoinAddress] {
        let unique = Array(Set(addresses.map(\.address)))
        guard !unique.isEmpty else { return [] }

        let results = await Self.fetchBalances(for: unique)

        var failed: [BitcoinAddress] = []
        for address in addresses {
            switch results[address.address] {
            case .balance(let balance):
                address.apply(balance)
            case .failure(let message):
                address.fetchError = message
                failed.append(address)
            case nil:
                break
            }
        }
        return failed
    }

    /// A single second attempt. The stamp means nothing could be reached, so
    /// one answer is enough to clear it, as in `refreshBalances`; a retry that
    /// fails outright changes nothing and adds no further noise.
    private func retryQuietly(_ addresses: [BitcoinAddress]) async {
        let stillFailing = await apply(to: addresses)
        if stillFailing.count < addresses.count {
            lastRefreshFailed = false
        }
    }

    private enum BalanceFetch: Sendable {
        case balance(AddressBalance)
        case failure(String)
    }

    private nonisolated static func fetchBalances(for addresses: [String]) async -> [String: BalanceFetch] {
        await withTaskGroup(of: (String, BalanceFetch).self) { group in
            var results: [String: BalanceFetch] = [:]
            var next = 0

            func enqueue() {
                guard next < addresses.count else { return }
                let address = addresses[next]
                next += 1
                group.addTask {
                    do {
                        let balance = try await BitcoinAPIService.shared.fetchBalance(for: address)
                        return (address, .balance(balance))
                    } catch {
                        return (address, .failure(error.localizedDescription))
                    }
                }
            }

            for _ in 0..<min(maxConcurrentFetches, addresses.count) { enqueue() }

            while let (address, result) = await group.next() {
                results[address] = result
                enqueue()
            }

            return results
        }
    }
}
