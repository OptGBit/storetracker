# StoreTracker

**100% offline, local-first product inventory tracker built with Flutter** — zero internet required, zero cloud servers, and zero external APIs. Every product, photo, scan log, stock movement, and visual fingerprint stays entirely on your device.

---

## Core Features

### 100% Offline Dual Scanning
- **Real-Time Barcode & QR Scanner:** On-device scanning for UPC, EAN-13, Code 128, QR, and more with camera permission/error recovery.
- **Quick Count Bulk-Scan Mode:** Optional toggle in Barcode mode that opens a fast bottom sheet with a large product photo, bold retail price, `-1` / `+1` stock steppers with haptic feedback, **Details**, and **Next Scan** for rapid shelf counts.
- **On-Device Visual AI Product Matching:** Snap or pick a product photo to find the closest matches in your catalog using on-device TFLite MobileNetV3 embeddings (with an automatic built-in 128-dim pure-Dart visual fallback when no `.tflite` model is bundled or on Web).
- **Instant New-Product Fallback:** Unknown barcodes or unmatched photos offer a 1-tap **Add as New Product** flow with the scanned barcode or captured photo pre-filled.

### Product & Stock Management
- **Full Product CRUD with Local Photos:** Add, edit, replace, or remove product photos stored locally alongside your catalog.
- **One-Handed Stock Stepper & Movement Logging:** Oversized `-` / `+` buttons with haptic feedback and Undo `SnackBar`, plus full Stock In / Stock Out movement history (*Restock*, *Sale*, *Damaged*, *Transfer*, *Adjustment*).
- **Warehouse & Pricing Details:** Track SKU, barcode, category, supplier, storage location (*Aisle / Shelf / Bin*), optional expiration alerts, cost price, retail price, and computed unit profit margin.

### Dashboard, Search & Filtering
- **Actionable KPI Dashboard:** At-a-glance cards for **Total Products**, **Inventory Value**, **Low Stock**, and **Out of Stock** (tapping alert cards jumps straight into pre-filtered Inventory), plus recent stock movements and scan history.
- **Fast Search, Filters & Sorting:** Search by product name, SKU, or barcode; filter by stock status, category, or supplier with 1-tap **Clear** / **Reset Filters**; sort by *Recently Updated*, *Name (A–Z)*, *Stock Low → High*, or *Value High → Low*.

### Multi-Currency, Export, Backup & Security
- **16 Selectable Currencies:** Live currency switching (`USD`, `PHP`, `EUR`, `GBP`, `JPY`, `CAD`, `AUD`, `SGD`, `INR`, `KRW`, `CNY`, `MYR`, `IDR`, `THB`, `VND`, `AED`) across all screens.
- **Local Export & Full ZIP Backup/Restore:** RFC-4180 formula-safe CSV export and full offline ZIP backup/restore bundling your database and product photos.
- **Adaptive Themes & Layout:** Light, Dark, and System themes with WCAG AA semantic status colors, plus responsive phone (`NavigationBar`) and tablet/desktop (`NavigationRail`) layouts.
- **Optional Local PIN Lock:** Offline salted HMAC-SHA256 PIN lock with progressive lockout cooldown and back-button protection.

---

## Tech Stack

| Layer | Technology |
|---|---|
| Framework | Flutter (`>=3.35.0`, Dart `>=3.9.0`) |
| Local Storage | SQLite (`sqflite`) on Android/mobile · `SharedPreferences` (`localStorage`) JSON store on Web |
| Barcode Scanning | `mobile_scanner` (on-device ML Kit / camera) |
| Visual Matching | `tflite_flutter` (optional MobileNetV3 `.tflite`) + pure-Dart 128-dim visual descriptor fallback (`image`) |
| Export & Backup | `archive` (ZIP), `share_plus`, `file_picker` |

---

## Getting Started

### Prerequisites
- Flutter SDK `>=3.35.0` (Dart `>=3.9.0`)
- Android SDK (API 36) + JDK 21 for Android builds, or Google Chrome for Web

### Run Locally
```bash
# Install dependencies
flutter pub get

# Run unit tests
flutter test

# Run on Chrome (Web)
flutter run -d chrome

# Run on a connected Android device or emulator
flutter run -d android

# Build a debug Android APK locally
flutter build apk --debug
```

### Download Pre-Built Android APK (GitHub Actions)
Every push to `main` automatically runs tests and builds a debug APK via `.github/workflows/android-apk.yml`:
1. Open the **Actions** tab in this repository.
2. Select the latest successful **Build Android Debug APK** workflow run.
3. Download the **`storetracker-debug-apk`** artifact under **Artifacts** and install `app-debug.apk` on your Android device.

---

## Documentation
- [Architecture & Data Model](ARCHITECTURE.md)
- [Changelog & Release Notes](CHANGELOG.md)
