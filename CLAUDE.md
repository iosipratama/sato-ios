# Sato — Claude Context

## What this app is

A minimalist, read-only Bitcoin wallet tracker for iPhone. Users create named wallets, add public Bitcoin addresses, and track BTC balance and optional fiat equivalent. Each wallet holds one or more on-chain addresses. No private keys. No transactions. No trading.

The app fetches live balances and price and displays them — nothing else.

**Core philosophy:** help people stack sats and *not* get shaken by volatility. The UI should feel calm, grounded, and intentional — not like a trading terminal.

The App Store name is "Sato: BTC Portfolio Tracker" from 1.1 (1.0 shipped as "Sato - Bitcoin Tracker"); names stop at 30 characters. The display name is Sato. The Xcode target, project folder, and bundle ID (`com.iosipratama.BitcoinTracker`) all still say Bitcoin Tracker. The bundle ID is registered with App Store Connect and must never change.


### ideal users
long-term Bitcoin holder. someone who bought and isn't selling. They don't want to trade, they don't watch the price obsessively, and they're actively turned off by the anxiety-inducing UI of most crypto apps. They probably keep their BTC in cold storage and just want a calm, occasional check-in.

- The quiet HODLer — has held for years, doesn't talk about it much, values privacy and restraint. The iA Writer aesthetic resonates because they think of Bitcoin more like a savings account than a speculative asset.
- The privacy-conscious user — appreciates that there's no account, no backend, nothing leaving their phone except to their own private iCloud. The read-only, address-paste model feels right to them.
- The minimalist / indie software person — uses apps like Things, iA Writer, Reeder. Has high standards for native iOS design and immediately uninstalls anything that feels bloated or gamified.
- The gift recipient / new holder — someone whose partner or friend convinced them to buy some Bitcoin. They're not deep in crypto culture and would be alienated by a typical exchange app. This one feels approachable and unintimidating.


### Screens
- Welcome — nine lines of copy shown once, before any balance appears
- Home — list of wallets
- Wallet Detail — wallet name, aggregated balance, list of addresses with individual balances, Recent activity (last 10 transactions)
- Add Wallet — a single flow covering the name, the first address, and its preview
- Wallet Customizer — symbol and accent colour for a wallet
- Settings — fiat currency selector, fiat show/hide, satoshi toggle, flip-to-hide, Face ID lock, hide in app switcher, theme (Automatic / Light / Dark), support links, API attribution, restore purchase
- Paywall — the one purchase, reachable only when adding a second wallet (Settings has Restore Purchase, not the paywall)
- Debug — DEBUG-only toggles (fake unlock, force paywall, force empty state)

## Architecture

- **SwiftUI + SwiftData** (no third-party dependencies; UIKit only where SwiftUI has no answer on iOS 18, such as `PrivacyCover` and the in-app Safari page)
- **Platform:** iPhone and iPad (`TARGETED_DEVICE_FAMILY = "1,2"`, app and widgets), iOS 18 and later, from 1.3. Home is a `NavigationSplitView`: wallet list in the sidebar, `WalletDetailView` in the detail column, a 2pt brand outline on the selected card. The sidebar is 360–440pt (ideal 400) and keeps the system sidebar toggle: `.toolbar(removing: .sidebarToggle)` makes iPadOS ignore the column width and fall back to 320, which wraps long wallet names. It collapses to the iPhone stack whenever the window is compact, so iPhone and narrow iPad windows share one navigation model; `HomeView.showsColumns` (the window's size class) decides selection behaviour. Wide content is held to a centred column with `readableWidth(_:)` — `.readableContent` (640) for cards, `.readableProse` (560) for Welcome, the Paywall and the big capsule button. Every iPhone is narrower than both, so these never change the iPhone layout. iPad App Store screenshots live in `app-ipad-pro-3gen-129` (13-inch)
- **Sync:** SwiftData mirrors to the user's private CloudKit database (`iCloud.com.iosipratama.BitcoinTracker`), always on, no toggle — iOS Settings › iCloud is the off switch. CloudKit rules apply to every model change: each attribute optional or defaulted, every relationship optional with an inverse, no `@Attribute(.unique)`. Production schema changes are additive only and must be deployed in CloudKit Console before each release that changes the models. `Wallet.addresses` is optional for this reason; read through `addressList`, append through `add(_:)`
- **Models:** `Wallet` (name, createdAt, optional symbol/accent raw strings, cascade → addresses, `freeLimit`, optional `extendedKey` + address type) and `BitcoinAddress` (address, `balanceSatoshis`, `pendingSatoshis`, lastUpdated, fetchError, optional `derivationChain`/`derivationIndex`). Supporting value types: `AddressBalance`, `Quote`, `FiatCurrency` (29 currencies), `WalletSymbol`, `WalletAccent`, `AppTheme`, `SupportLinks`, `SupportEnvironment`
- **Services:**
  - `BitcoinAPIService` — `actor`; fetches on-chain balance from Esplora-compatible explorers, mempool.space first, then btcscan.org, mempool.emzy.de and blockstream.info as fallbacks (some ISPs block one or more; the last to answer is tried first)
  - `PriceService` — `actor`; fetches BTC price via CoinGecko, 60-second in-memory cache
  - `StoreManager` — `@Observable @MainActor`; the only file that imports StoreKit. One non-consumable (`…​.plus`) lifts the wallet limit
  - `AppLock` — `@Observable @MainActor`; Face ID (device owner authentication) on launch and return from background, plus the app-switcher cover. `PrivacyCover` draws both in its own alert-level `UIWindow` so it sits above sheets
  - `ActivityStore` — `@Observable @MainActor`; Recent activity per wallet (last 10, netted across the wallet's addresses), cached in `Application Support/RecentActivity.json` rather than SwiftData so it stays off iCloud. Refetches when the balance changes or the cache is over two minutes old; a failed fetch keeps the cached list, and `prune(keeping:)` drops the history of deleted wallets
  - `ReviewPrompt` — decides whether the app has earned the right to ask for a review
  - `AddressScanner` — finds an extended key's used addresses (gap limit 20; a lighter lookahead on routine refreshes, the full gap at most daily, tracked on-device by `KeyScanLog`). Found addresses are stored as ordinary `BitcoinAddress` rows tagged with chain and index, so totals, activity and the widget read them unchanged; spent ones (`isSpentDerived`) are hidden and rechecked daily
- **Extended keys (xpub/ypub/zpub):** one per wallet, watch-only. `Derivation/` holds the hand-written crypto (secp256k1, RIPEMD-160, Base58Check, Bech32, BIP 32 public derivation); it's compiled into the app and the `SatoTests` target, which checks it against the BIP 32/44/49/84 vectors and runs on the Mac without the app (`bitrig test -scheme SatoTests`). Private, testnet and multisig keys are refused
- **ViewModel:** `PortfolioViewModel` drives the home screen. Balances refresh on launch, on pull, and on returning to the app when the last refresh is over five minutes old or failed (`isDueOnReturn`)
- **Views:** `RootView`, `WelcomeView`, `HomeView`, `WalletDetailView`, `AddWalletFlow`, `AddAddressView`, `WalletCustomizer`, `SettingsView`, `PaywallView`, `DebugView`
- **Helpers:** `AdaptiveRow` (two ends of a row, stacked at accessibility text sizes), `WalletCard`, `AnimatingNumber`, `ProminentCapsuleButton`, `SettingsRow`, `StaleStamp`, `webPage(_:)` (web pages open in the app; App Store and mail links use `openURL`)
- **Extensions:** `Color+Extensions` (adaptive palette — every token carries a light and a dark value via `Color(light:dark:)` — plus `cardRadius`/`rowRadius`), `Font+Extensions`, `Double+Bitcoin`

## Purchases

One non-consumable, "Sato Plus". `Wallet.freeLimit` is 1, so the paywall appears when adding a second wallet. Keep `StoreManager` as the only StoreKit surface: everything else asks `isUnlocked` or `canAddWallet(existing:)`. Any claim about how many wallets are free appears in three places that must agree — `Wallet.freeLimit`, the App Store description, and the in-app purchase description in `appStoreConnect/`.

## App Store Connect

The listing lives in `appStoreConnect/` and syncs through Bitrig. Edit those files, never the App Store Connect website — web edits surface as conflicts. Screenshot images under `assets/` are gitignored; only the manifests are committed. Sato Plus is priced in four purchasing-power tiers, set as Apple's equalized price for one US price per tier: high $12.99 (Switzerland, Norway, Denmark, Iceland, Luxembourg), normal $9.99 (the USA base; every unlisted storefront follows it), lower tier 1 $6.99 and lower tier 2 $3.99 (the manualPrices in the product's pricing.json). The amounts don't track exchange rates and want a review once a year.

## Git

Solo workflow, two long-lived branches (remote `origin` on GitHub): `main` is what has been released or submitted, `develop` is where work in progress collects for the next release.

- **Work** goes on a short-lived branch off `develop` (`feature/…`, `fix/…`), comes back through a pull request into `develop`, then the branch is deleted. Pull requests default to `main` on GitHub, so set the base to `develop`.
- **Releases:** merge `develop` into `main` when a version is ready to submit, and build and tag from `main`.
- **Push** `develop`, `main` and any new tags to GitHub at the end of every session: `git push origin develop main --follow-tags`.
- **Release tags.** Every App Store submission gets an annotated tag, per platform, at the commit that was built: `ios/1.0`, `ios/1.3`, `mac/1.0.3`, and so on. The message carries the date, e.g. `git tag -a ios/1.4 <commit> -m "Sato 1.4 (build 2) for iOS, uploaded 2026-12-01, submitted 2026-12-01"`. If the build is rejected and a new build is submitted, move the tag to the new build (`git tag -fa`, then `git push origin -f <tag>`) and say so in its message. The tagged commit is the last one before the upload; when the commits between the code that was built and that one only touched the listing, docs or the recorded build number, the message names the last code commit. Bitrig records the build number App Store Connect assigned in a "Record build N of X.Y" commit, sometimes just after the upload — when that commit is the only thing after the built code, tag it.
- **Hotfixes** for a critical bug in a released version: branch from its tag (`git switch -c hotfix/ios-1.1.1 ios/1.1`), bump `MARKETING_VERSION`, fix, submit, tag `ios/1.1.1` on the branch, merge the branch into `main` and `develop`, delete it, push.

## Key conventions

- Internal balances are always **satoshis** (`Int64`); convert to BTC only at display time
- `shortAddress` truncates to `first6...last6`
- Prefer editing existing files over creating new ones
- No comments unless the WHY is non-obvious
- No third-party packages — keep it dependency-free
- Text follows the iPhone's text size: `.font(.scaled(size:weight:))` from `Font+Extensions`, never `.font(.system(size:))`, which is only for symbols drawn inside a shape. Large must look exactly as designed; anything that changes for bigger text is conditional on `dynamicTypeSize`. Balances use `fittingTextSize()` so they step down rather than truncate, and rows stack at accessibility sizes
- iOS 26 is the reference design; iOS 18 is the floor because it runs on the same iPhones as iOS 17 (XR/XS and later), so going lower gains no devices. iOS 26 APIs (Liquid Glass, scroll edge effects) go behind `#available(iOS 26.0, *)` with a plain iOS 18 fallback that keeps the colour roles, e.g. `softScrollEdge(for:)` and `SheetConfirmButton`


### Design principles
- Two themes, one design. Dark came first and sets the structure: page is the deepest surface, cards lift off it, the inset panel drops back to the page tone. Light inverts the direction (paper page `F4F3F0`, white cards, paper inset) but keeps the structure.
- Theme is a setting (`PortfolioViewModel.theme`, default Automatic) applied once via `preferredColorScheme` at the app root. Never hard-code `.dark`, `.white` or `.black` in a view; every colour goes through a role in `Color+Extensions`.
- The accent `F7931A` and `onAccent` are the only colours that don't change with the theme.
