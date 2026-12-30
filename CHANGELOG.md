# Changelog

All notable changes to **StoreTracker** are documented in this file.

> **Versioning Policy:** Feature / major updates increment the minor version (`1.x.0`), and bug-fix releases increment the patch version (`1.x.1`, `1.x.2`, ...).

## [1.11.5] - 2026-12-30

### Fixed (Thorough Multi-Pass Bug Audit)
- **Eliminated Duplicate Haptic & Scan-History Spam:** Moved the 3.5s same-barcode cooldown in **Add to Calc** before `HapticFeedback`, database lookup, and `logScan` so holding a barcode in view stays quiet and never floods `scan_history`.
- **Visual Camera Release Before `Take Photo` / Navigation:** Unmounted `LiveVisualScanner` whenever a manual photo capture (`_matchingVisual`) or child route (`_cameraPausedForRoute`) is active so Android never experiences two cameras fighting over hardware or background frame polling.
- **Safe `CameraController` & Top Undo Toast Disposal:** Caught transient CameraX `dispose()` races in `LiveVisualScanner` and guarded `OverlayEntry.remove()` in `showTopUndoToast` against rapid route pops.
- **Reset Zoom Label on Camera Retry:** `_retryCamera()` now resets the `1× / 2×` zoom indicator back to `1×` to match the new camera controller.

## [1.11.4] - 2026-12-30

### Improved (Barcode Scanner Accuracy)
- **Focused `scanWindow` Framing:** Restricted barcode detection strictly to the centered frame box so stray barcodes on nearby shelf items aren't scanned accidentally.
- **720p HD Camera Resolution:** Set `cameraResolution: Size(1280, 720)` and `detectionTimeoutMs: 250` on `MobileScannerController` for sharper decoding of small/dense EAN-13 & UPC barcodes.
- **One-Tap `1× / 2×` Zoom Toggle:** Added a quick zoom button inside the barcode viewfinder to help read tiny barcodes on cans, bottles, or medicine packs.

## [1.11.3] - 2026-12-30

### Fixed / Improved
- **Smarter Duplicate-Scan Protection in `Add to Calc`:** Holding the same barcode in front of the camera now applies a **3.5s cooldown** so items aren't added repeatedly by accident, while switching to a **different** barcode still scans almost instantly (**0.45s**).
- **More Accurate Live Visual Scanning:** Upgraded the live visual viewfinder from `ResolutionPreset.low` to `ResolutionPreset.medium` for sharper color/packaging detail, raised live auto-match threshold to **≥80%**, and required **2 consecutive matching frames** on the same product to prevent false positives while moving the camera.

## [1.11.2] - 2026-12-30

### Fixed
- **Stuck White Bottom Bar on Calculator After Scanning:** Replaced the **Add to Calc** bottom `SnackBar` in `ScannerScreen` (which could stay stuck over the Calculator keypad on Android and linger after closing the scanner) with the compact, theme-matched **top Undo popup** (`showTopUndoToast`, 2.2s auto-dismiss, immediately cleared when leaving the scanner).
- **Theme-Matched Floating SnackBars:** Added a global `SnackBarThemeData` matching Light/Dark themes so no screen flashes a bright white bottom bar in Dark Mode.

## [1.11.1] - 2026-12-30

### Polished (UX Critique Refinements)
- **Shared Top Undo Popup (`top_undo_toast.dart`):** Extracted the compact, theme-matched floating top Undo popup and reused it across both **Calculator** (single-item remove AND **Clear All** checkout restore) and **Product Detail** (quick `-1` / `+1` stock adjustments).
- **Clear All Undo Protection:** Tapping **Clear All** on the Calculator now restores the entire scanned items list if you tap **Undo** within 3 seconds.
- **Plain-Language Local Sync Tip:** Simplified the sync helper text and added a Mobile Hotspot tip for Wi-Fi networks that block device-to-device connections.

## [1.11.0] - 2026-12-30

### Added
- **Live Point-to-Scan Visual Mode (`camera` plugin):** Switching to **Visual Scan** now opens a live low-resolution viewfinder right inside the app that automatically checks frames every ~1.8 seconds in the background — just point the camera at a product with a saved photo to match it without tapping the shutter (includes a **Pause / Resume** button; **Take Photo** and **From Gallery** remain available below).

## [1.10.0] - 2026-12-30

### Improved (Scanning & Visual Detection)
- **Upgraded Visual Product Matcher (`local_color_grid_v2`):** Center-crops the middle 75% of photos to reduce background clutter and applies exposure/brightness normalization across the 4×4 spatial grid so products match reliably across dimmer and brighter lighting. Existing product photos auto-reindex on the next visual scan.
- **Expanded Barcode Format Support:** Added `DataMatrix` and `PDF417` support alongside UPC, EAN, Code 128, Code 39, and QR codes.
- **Match Confidence Labels:** Visual Match result cards now label matches as **Strong** (≥90%), **Good** (≥82%), or exact percentage.

## [1.9.0] - 2026-12-30

### Added
- **QR Code Pairing for Local Wi-Fi Sync:** Device 1 (Host) now displays a scannable QR code (`qr_flutter`) right below the Host Address & Pairing PIN — Device 2 simply taps **Scan** to connect and sync automatically.
- **Compact Top Undo Popup:** Removing an item from the **Calculator** scanned items list now shows a small, theme-matched floating Undo popup at the top of the screen instead of a bottom SnackBar (auto-dismisses after 3 seconds).

## [1.8.2] - 2026-12-30

### Fixed (System Bug Audit)
- **Calculator Manual Input After Scanning:** Fixed a bug where typing a fresh number or pressing `C` after scanning items appended onto the cart total (e.g. `50` → `505`). Now operators (`+`, `−`, `×`, `÷`, `%`, `±`, `⌫`, `=`) seed from the scanned total, while digits and `C` start cleanly.
- **Calculator Undo `ScaffoldMessenger` Safety:** Captured `ScaffoldMessengerState` before displaying the item-removal SnackBar so tapping **Undo** still restores the item safely even after switching tabs.
- **Local Sync Callback Leak:** Cleared `LocalSyncService.instance.setOnDataSynced(null)` in `LocalSyncScreen.dispose()` to prevent holding references to disposed screens.
- **Local Sync Host URL Validation:** Stripped trailing slashes from host addresses (preventing `//sync` 404 errors) and validated `uri.host` is non-empty.
- **Remote Sync Photo Extension Sanitization:** Validated incoming `ext` against `^\.[a-z0-9]{1,5}$` (defaulting to `.jpg`) in `local_sync_merge.dart` to block path-traversal filenames from untrusted payloads.

## [1.8.1] - 2026-12-30

### Fixed / Improved
- **Remove Single Scanned Item (Swipe / Delete + Undo):** On the **Calculator** scanned items list, you can now swipe left or tap the trash icon to remove a single item with an **Undo** toast (restoring exact quantity and price).
- **One-Tap Undo on Scan Toast:** When **Add to Calc** scans a product (including accidental double-scans), the confirmation toast now includes an **Undo** button to immediately decrement/remove that scan without hitting **Clear All**.

## [1.8.0] - 2026-12-30

### Added
- **Manage Categories Screen (`Settings → Catalog → Manage Categories`):** Add, rename, and delete product categories with live product counts, duplicate/empty validation, and safe delete (products in a deleted category become Uncategorized without deleting any items).
- **New Starter Store Categories:** Added **Canned Goods**, **Hygiene**, and **School Supplies** to the default categories list on both SQLite and Web storage.
- **Database & Test Support:** Added `renameCategory()` and `deleteCategory()` in both `app_database_io.dart` and `app_database_web.dart` with unit test coverage.

## [1.7.0] - 2026-12-30

### Added
- **Scanner-to-Calculator Integration (`Scan to Add` / `Add to Calc`):**
  - **Auto-Add on Scan:** Scanning a product barcode automatically looks up its retail price and adds it to the calculator's running total (via shared `ScanCartService`).
  - **Scanned Items List:** Displays a scrollable list right inside the **Calculator** tab with each product's name, unit price, quantity, line total, and `-` / `+` quantity controls (re-scanning the same item increments its quantity automatically).
  - **Clear All Button:** Resets the entire scanned items list and calculator total back to `0.00` for the next session.
  - **Audio, Haptic & Toast Feedback:** Plays a short confirmation sound (`SystemSound.click`), triggers haptic feedback, and shows a quick toast with the item name, price, quantity, and updated total.

## [1.6.0] - 2026-12-30

### Added
- **Connected Devices & Host Status on Local Wi-Fi Sync:**
  - **Host (Device 1)** now lists every connected/synced device with its device name (`X-Device-Name`), IP address, last sync timestamp, and sync count.
  - **Client (Device 2)** now displays the active **Connected to `<host:port>`** status and last synced time directly inside the sync card.

## [1.5.1] - 2026-12-30

### Fixed / Improved
- **Calculator in Main Navigation Bar:** Moved **Calculator** directly into the primary bottom navigation bar and side `NavigationRail` (**Dashboard** | **Inventory** | **Calculator** | **Settings**) so it is big, labeled, and easy to find for older users; removed the small AppBar icon and hid the `Scan` FAB on the Calculator tab so the keypad is completely unobstructed.

## [1.5.0] - 2026-12-30

### Added
- **Photo Sync over Local Wi-Fi (`Settings → Local Wi-Fi Sync`):** Added a **Sync Product Photos** toggle (on by default) so product images sync bidirectionally between devices along with product details, prices, and stock (up to 512 KB per photo, 25 MB max payload, with automatic backfill for products missing a photo locally).
- **Built-in Store Calculator:** Added a fast, one-handed Calculator screen (`Calculator` icon in the top bar) displaying the active currency symbol, live expression preview, percentage (`%`), sign toggle (`±`), backspace, and safe division-by-zero handling.
- **Unit Tests:** Added `CalculatorEngine` and photo-payload sync tests (`14/14` tests passing).

## [1.4.0] - 2026-12-30

### Improved (Performance for Older / Low-RAM Phones)
- **Lazy Virtualized Inventory List:** Replaced eager `ListView` + `Column` row rendering in `InventoryListScreen` with `ListView.separated` so scrolling stays smooth even with large catalogs on low-RAM devices.
- **Downsampled Image Memory Decoding (`cacheWidth` / `cacheHeight`):** Added `cacheWidth`/`cacheHeight` and `gaplessPlayback: true` to all `Image.memory` widgets across Inventory thumbnails (`144×144`), Visual Match thumbnails (`204×204`), Quick Count & Form previews (`720px`), and Product Detail hero (`960px`) to drastically cut RAM/GPU bitmap overhead.
- **Non-Blocking Instant Cold Start:** Moved `VisualMatcherService.initialize()` out of the blocking pre-`runApp()` startup path in `main.dart` so older CPUs render the first screen immediately.
- **Off-Main-Thread Visual Matching:** Moved pure-Dart image decoding, EXIF orientation baking, and local descriptor extraction into a background isolate via `compute()` so visual scanning never freezes the UI thread.

## [1.3.0] - 2026-12-30

### Added
- **100% Offline Multi-Device Local Wi-Fi Sync (`Settings → Multi-Device Sync → Local Wi-Fi Sync`):** Host a PIN-protected local HTTP sync server directly on Device 1 (no internet or cloud server required) and sync bidirectionally from Device 2 over the same Wi-Fi network or phone hotspot.
  - Supports **Sync Now**, **Scan Pairing Code**, and optional **Auto-Sync Every 15 Seconds**.
  - Last-Write-Wins merge by SKU (`updated_at`) keeps product prices, names, categories, stock levels, locations, expiration dates, and notes synchronized without ID collisions or destructive overwrites.
  - Protected by a random 6-digit pairing PIN (`X-Sync-Pin` header) and bounded request size (10 MB max).
- **Android Local Network Permissions:** Added `INTERNET`, `ACCESS_NETWORK_STATE`, and `usesCleartextTraffic="true"` to `android/app/src/main/AndroidManifest.xml` for local LAN HTTP syncing in release builds.
- **Sync Merge Unit Tests:** Added tests for `buildSyncPayload` and `planSyncMerge` (new item insertion, newer-timestamp price updates, stale-timestamp protection, and category syncing).

## [1.2.0] - 2026-12-30

### Added
- **Persistent Android Release Signing:** Configured `android/app/build.gradle.kts` to sign release builds using a persistent keystore via `android/key.properties` (and GitHub Actions secrets in CI) so future APKs install directly over existing installations without uninstalling or losing local data.
- **Automated Versioned GitHub Releases & Changelogs:** Updated `.github/workflows/android-apk.yml` to run `flutter analyze` and `flutter test`, build a smaller signed release APK with an auto-incrementing `--build-number`, and automatically publish a versioned GitHub Release (`v<version>-b<build>`) attaching the renamed signed APK and full changelog notes on every push to `main`.

### Fixed
- **Flutter 3.50 `material_ui` Migration & Zero Analyzer Issues:** Migrated to Flutter 3.50's `material_ui: ^1.1.0` package (`flutter analyze`: `No issues found!`).
- **Deterministic Web Transaction & Scan Sorting:** Added an `id` descending tie-breaker to `getTransactions` and `getRecentScans` in `app_database_web.dart` to prevent same-millisecond ordering flakes on fast Linux runners.

## [1.1.0] - 2026-12-30

### Added
- **Full Flutter Web / Browser Support:** Offline browser persistence via `SharedPreferences` (`localStorage`) JSON store with starter categories, base64 photo storage (auto-downscaled/JPEG-compressed to stay within browser quota), pure-Dart Web CSV/ZIP backup & restore, and conditional `tflite_flutter` / `dart:io` isolation so `flutter build web` compiles cleanly alongside Android.
- **Multi-Currency Support (16 Currencies):** Added `AppCurrency` and a Settings currency selector (`USD`, `PHP`, `EUR`, `GBP`, `JPY`, `CAD`, `AUD`, `SGD`, `INR`, `KRW`, `CNY`, `MYR`, `IDR`, `THB`, `VND`, `AED`) with persisted selection and reactive formatting (`formatCurrency`, `formatCompactCurrency`) across Dashboard, Inventory, Product Detail, Product Form, and Scanner.
- **Prominent Scanned Item Photo & Price Display:** Enlarged product hero photo (`280px` on Product Detail, `160px` full-width in Quick Count sheet, `68×68` in Visual Match cards) and highlighted **Retail Price** in large, bold, primary-colored tabular typography.
- **Quick Count Bulk-Scan Mode:** Added an optional **Quick Count** toggle in Barcode Scanner mode that opens a fast bottom sheet with product photo, price, live `-1` / `+1` steppers with haptic feedback, **Details**, and **Next Scan**.
- **Remove Photo Action:** Added a **Remove** button on Product Form to clear existing product photos and clean up stored images and visual embeddings on both Web and native.
- **Responsive Adaptive Layout:** Switched to `NavigationRail` at `width >= 600` (with preserved tab state) and centered `maxWidth: 840` layouts across screens.
- **Semantic Light/Dark Status Tokens:** Introduced `ThemeExtension<InventoryColors>` with WCAG AA verified light and dark tokens for In Stock, Low Stock, and Out of Stock states.
- **Plain-Language Error Handling:** Added `friendlyError()` helper so users never see raw Dart/SQLite/storage exception strings in SnackBars or error states.
- **Expanded Unit Tests:** Grew `test/inventory_core_test.dart` to **12/12 passing tests**, covering Web `AppDatabase` parity, photo removal + embedding cleanup, Web ZIP restore validation & corrupt-snapshot rollback, `friendlyError()`, and 2-decimal/0-decimal/non-finite currency formatting.

### UX & Polish Improvements
- **Structured 3-Section Product Form:** Grouped fields into *Essentials*, *Category & Pricing*, and a collapsible *Storage, Expiration & Notes* `ExpansionTile`, removed the duplicate AppBar Save button, added numeric `FilteringTextInputFormatter`s, `TextInputAction.next` chaining, localized currency `prefixText`, accessible `InkWell` + `Semantics` photo picker, and a dirty-form `PopScope` discard guard.
- **Camera Error Recovery:** Added `MobileScanner.errorBuilder` with direct **Retry Camera** and **Switch to Visual Scan** recovery actions, plus 1-line photo-enrollment guidance in Visual Scan mode.
- **Inventory & Detail Refinements:** Replaced color-only stock badges with icon + text semantic pills, added result counts, client-side sort menu (*Recently Updated*, *Name*, *Stock Low → High*, *Value High → Low*), compact **Clear** / **Reset Filters** CTAs, single-card grouped lists with `Divider`, retail price in Inventory tiles, **Unit Profit** in Product Detail, Undo `SnackBar` on quick `-1`/`+1` adjustments, movement save confirmation toast, and stepper `tooltip`s.
- **Store-Staff Copy & Accessibility:** Removed developer jargon across Dashboard, Settings, and Scanner; added `tooltip`s and `Semantics(liveRegion: true)` on `PinLockScreen`.

### Bug Fixes
- **Scanner Camera Retry Lifecycle:** Fixed `MobileScannerController` use-after-dispose crash in `_retryCamera()` by swapping the new controller in `setState()` first and disposing the old controller in `addPostFrameCallback` with `mounted` and identity guards before calling `start()`.
- **Scanner Mode-Switch & Visual Match Refresh:** Wrapped `start()`/`stop()` mode switches in `try/catch` and refreshed/removed Visual Match cards when returning from an edited or deleted product.
- **PIN Lock Security & Back Button:** Blocked hardware Back via `didPopRoute()` and `PopScope(canPop: false)` and isolated underlying widgets with `ExcludeFocus`, `ExcludeSemantics`, and `AbsorbPointer` while locked.
- **Backup ZIP Resource Safety:** Wrapped `ZipFileEncoder` writes in `try/finally { encoder.close(); }` in `backup_io.dart` to prevent file-handle leaks on error; added cross-platform Web vs mobile ZIP mismatch validation and non-UTF8 JSON handling.
- **Web Store Atomicity & Photo Normalization:** Moved `mutate()` inside `try` in `_mutateAndPersist` so partial in-memory mutations roll back on failure, normalized empty/whitespace `photoFilename` to `null`, added monotonic `_photoSeq` filename suffixes, and ensured stale `product_embeddings` are deleted on photo removal or replacement.
- **Currency & Math Guards:** Guarded `NaN`/`Infinity` in `formatCurrency`, `formatCompactCurrency`, `l2Normalize`, and `cosineSimilarity`; verified `prefs.setString` succeeds before mutating in-memory currency state.
- **Visual Matcher Resilience:** Guarded empty/corrupt image bytes in `img.decodeImage` and isolated per-item photo read failures during catalog re-indexing.
- **UI Edge Cases:** Preserved `IndexedStack` state across `NavigationBar`/`NavigationRail` breakpoints via `GlobalKey`, prevented Retail Price hero `Row` overflow with `Wrap` + `FittedBox`, fixed exact `appliedDelta` Undo calculation, stabilized Dashboard summary grid height (`mainAxisExtent: 124`), added `PopScope` `!_saving` guard and async error handling in Product Form, added missing `mounted` check in Settings PIN clear, mapped `categories.name` UNIQUE errors in `friendlyError()`, and added deterministic alphabetical tie-breakers to Inventory sorts.

## [1.0.0] - 2026-12-30

### Added
- Initial release of **StoreTracker** — 100% offline, local-first Flutter product inventory tracker with on-device barcode & visual product scanning, SQLite storage, stock movement history, PIN lock, CSV export, ZIP backup/restore, Android runner with AGP 9 compatibility, and GitHub Actions Android APK build workflow.
