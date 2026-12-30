# StoreTracker — 100% Offline Inventory App Architecture

## 1. Recommended Offline-First Tech Stack & Architecture

| Layer | Choice | Why |
|---|---|---|
| **Framework** | Flutter (Android & iOS) | Single codebase, native ARM performance, zero web-server dependency. |
| **Local Database** | `sqflite` (SQLite) | Battle-tested relational storage, atomic transactions, indexed search, single-file backup, zero codegen required. |
| **Barcode / QR Scanner** | `mobile_scanner` | Uses bundled ML Kit Barcode Scanning (Android) and Apple Vision (iOS) — 100% offline, real-time UPC, EAN-13, Code 128, QR support. |
| **Visual Product Scanner** | `tflite_flutter` + `image` | Runs a bundled MobileNetV3-Small feature-vector `.tflite` model on-device to extract embeddings and match via cosine similarity. |
| **Image Storage** | Local app documents dir (`path_provider`) | Product photos live in `<appDocs>/product_images/` and are referenced by relative filename so ZIP backup/restore is portable. |
| **Backup & Export** | `archive` + `file_picker` + `share_plus` | Exports RFC-4180 CSV reports and full ZIP backups (SQLite DB + `product_images/`) to local storage / SD card. |
| **App Lock & Preferences** | `shared_preferences` + `crypto` | Salted SHA-256 PIN lock and Dark/Light/System theme stored locally. |

### Architecture Overview

```text
UI Layer (lib/screens/)
  ├── DashboardScreen      -> Summary metrics, low-stock alerts, recent activity
  ├── InventoryListScreen  -> Search (name/SKU/barcode), category/supplier/status filters
  ├── ScannerScreen        -> Dual-mode: Barcode/QR (live camera) & Visual AI (photo match)
  ├── ProductDetailScreen  -> Quick +/- stock, movement logger, metadata, edit/delete
  ├── ProductFormScreen    -> Add/Edit product + local photo + auto-embedding generation
  ├── SettingsScreen       -> Theme, PIN lock, CSV export, ZIP backup & restore
  └── PinLockScreen        -> Optional local passcode gate

Service Layer (lib/services/)
  ├── VisualMatcherService -> TFLite embedding extraction + L2-norm cosine similarity search
  ├── BackupExportService  -> CSV export, ZIP backup (DB + images), safe ZIP restore
  └── AppSettingsService   -> ThemeMode + salted SHA-256 PIN verification

Data Layer (lib/data/ & lib/models/)
  ├── AppDatabase          -> SQLite schema, migrations, atomic stock transactions, queries
  └── models.dart          -> Product, Category, ProductEmbedding, StockTransaction, VisualMatch
```

### Local Image Similarity Matching Pipeline
1. **Enrollment (on Add/Edit Product photo):**
   - Photo is saved to `<appDocs>/product_images/prod_<microseconds><ext>`.
   - `VisualMatcherService.extractEmbedding(file)` resizes the image to `224x224`, normalizes RGB pixels to `[-1, 1]`, and runs the bundled TFLite model (`assets/models/mobilenet_v3_embedder.tflite`) to produce a float32 feature vector.
   - The vector is L2-normalized (`||v|| = 1`) and stored as a compact `BLOB` (`Float32List` bytes) in `product_embeddings`.
   - *Fallback:* If the `.tflite` model file has not been placed in `assets/models/` yet, the service falls back to a deterministic 128-dim local RGB + spatial-grid perceptual descriptor so visual matching still functions offline during development.
2. **Matching (on Visual Scan):**
   - Extract the query image's L2-normalized embedding `q`.
   - Load stored product embeddings from SQLite (for 10,000 products × 1024 dims × 4 bytes ≈ 40 MB; for typical small-business catalogs of 100–5,000 items, linear dot-product scan takes < 15 ms in Dart).
   - Compute cosine similarity `dot(q, e)` (since both vectors are L2-normalized).
   - Return top matches above threshold (`0.72` for TFLite, `0.80` for fallback descriptor). If no match exceeds the threshold, prompt **Add as New Product** with the captured photo pre-filled.

---

## 2. Local SQLite Database Schema

Defined in `lib/data/app_database.dart`:

```sql
PRAGMA foreign_keys = ON;

CREATE TABLE categories (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL UNIQUE
);

CREATE TABLE products (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL,
  sku TEXT NOT NULL UNIQUE,
  barcode TEXT UNIQUE,
  category_id INTEGER REFERENCES categories(id) ON DELETE SET NULL,
  supplier TEXT NOT NULL DEFAULT '',
  quantity INTEGER NOT NULL DEFAULT 0,
  min_stock INTEGER NOT NULL DEFAULT 5,
  cost_price REAL NOT NULL DEFAULT 0.0,
  retail_price REAL NOT NULL DEFAULT 0.0,
  aisle TEXT NOT NULL DEFAULT '',
  shelf TEXT NOT NULL DEFAULT '',
  bin TEXT NOT NULL DEFAULT '',
  expiration_date TEXT,                -- ISO-8601 date (YYYY-MM-DD), nullable
  notes TEXT NOT NULL DEFAULT '',
  photo_filename TEXT,                 -- Relative filename inside product_images/
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

CREATE TABLE product_embeddings (
  product_id INTEGER PRIMARY KEY REFERENCES products(id) ON DELETE CASCADE,
  model_id TEXT NOT NULL,              -- e.g. 'mobilenet_v3_small' or 'local_color_grid_v1'
  dimensions INTEGER NOT NULL,
  vector BLOB NOT NULL,                -- Packed little-endian Float32List (L2-normalized)
  updated_at TEXT NOT NULL
);

CREATE TABLE stock_transactions (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  product_id INTEGER NOT NULL REFERENCES products(id) ON DELETE CASCADE,
  delta INTEGER NOT NULL,              -- Positive for Stock In, negative for Stock Out
  resulting_quantity INTEGER NOT NULL,
  type TEXT NOT NULL,                  -- restock | sale | damaged | transfer | adjustment
  note TEXT NOT NULL DEFAULT '',
  created_at TEXT NOT NULL
);

CREATE TABLE scan_history (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  product_id INTEGER REFERENCES products(id) ON DELETE SET NULL,
  scan_mode TEXT NOT NULL,             -- barcode | visual
  raw_value TEXT NOT NULL,             -- Barcode string or confidence summary
  matched INTEGER NOT NULL DEFAULT 0,  -- 1 = found, 0 = not found
  created_at TEXT NOT NULL
);

CREATE INDEX idx_products_barcode ON products(barcode);
CREATE INDEX idx_products_sku ON products(sku);
CREATE INDEX idx_products_name ON products(name);
CREATE INDEX idx_products_category ON products(category_id);
CREATE INDEX idx_stock_tx_product ON stock_transactions(product_id, created_at DESC);
CREATE INDEX idx_scan_history_created ON scan_history(created_at DESC);
```

---

## 3. Screen-by-Screen User Flow

1. **PIN Lock Screen (`PinLockScreen`)** *(optional, shown on launch if enabled in Settings)*
   - 4–6 digit keypad -> verifies salted SHA-256 hash -> unlocks main shell.
2. **Main Shell (`StoreTrackerShell`)**
   - Bottom navigation bar: **Dashboard** | **Inventory** | **Settings**.
   - Prominent center/right **Scan** Floating Action Button reachable with one thumb.
3. **Dashboard (`DashboardScreen`)**
   - 2×2 KPI summary cards: **Total Products**, **Inventory Value**, **Low Stock**, **Out of Stock**.
   - Tapping Low Stock / Out of Stock jumps straight to Inventory filtered by that status.
   - Recent Stock Movements & Scan History feed.
4. **Dual Offline Scanner (`ScannerScreen`)**
   - Segmented toggle at top: **Barcode / QR** | **Visual AI**.
   - *Barcode mode:* Live camera viewfinder + torch button. On detection: haptic pulse, log to `scan_history`, lookup `products.barcode`.
     - Found -> navigate immediately to `ProductDetailScreen`.
     - Not found -> show modal bottom sheet with scanned code + **"Add as New Product"** button (pre-fills `barcode`).
   - *Visual mode:* Capture product photo -> run on-device embedding extraction -> cosine similarity search.
     - Top match found -> show match card(s) with % confidence; tap to open `ProductDetailScreen`.
     - No confident match -> **"Add as New Product"** with captured photo pre-filled.
5. **Product Details (`ProductDetailScreen`)**
   - Hero local photo, name, SKU, barcode, stock status pill.
   - Large one-handed `-` and `+` buttons for instant stock adjustments (writes atomic `stock_transactions` entry + haptic feedback).
   - **"Log Stock Movement"** button for Restock / Sale / Damaged / Transfer with custom quantity & notes.
   - Details card: Category, Supplier, Cost & Retail Price (with unit margin), Storage Location (`Aisle / Shelf / Bin`), Expiration Date (highlighted if expiring/expired), Notes, Last Updated timestamp.
   - Recent transactions for this item + Edit / Delete actions.
6. **Add / Edit Product (`ProductFormScreen`)**
   - Capture or pick local photo (automatically saves to `product_images/` and computes/stores its embedding).
   - Fields for Name, SKU, Barcode (with inline scan button), Category, Supplier, Quantity, Min Stock Threshold, Cost Price, Retail Price, Aisle/Shelf/Bin, Expiration Date, Notes.
7. **Inventory List (`InventoryListScreen`)**
   - Live search bar (Name, SKU, Barcode) + filter chips (All, Low Stock, Out of Stock, Expiring) + Category/Supplier filter sheet.
8. **Settings & Backup (`SettingsScreen`)**
   - Theme selector (System / Light / Dark).
   - Local PIN lock toggle & change PIN.
   - **Export CSV** -> generates local `.csv` file and opens native save/share sheet.
   - **Create Full Backup (ZIP)** -> bundles `storetracker.db` + `product_images/` into a timestamped `.zip`.
   - **Restore from Backup (ZIP)** -> validates archive, replaces local DB + images, reloads app state.

---

## 4. Setup & Running Locally

1. Ensure Flutter 3.35+ (Dart >= 3.9) is installed.
2. Run `flutter create . --platforms=android,ios` in this folder if platform runner directories (`android/`, `ios/`) are not yet generated.
3. Add camera permissions:
   - **Android (`android/app/src/main/AndroidManifest.xml`):** `<uses-permission android:name="android.permission.CAMERA" />`
   - **iOS (`ios/Runner/Info.plist`):** `NSCameraUsageDescription` and `NSPhotoLibraryUsageDescription`.
4. *(Optional for ML visual matching)* Drop a MobileNetV3 feature-vector model at `assets/models/mobilenet_v3_embedder.tflite` (input `1x224x224x3` float32, output `1xN` float32). Without it, the built-in local visual descriptor runs automatically.
5. Run `flutter pub get`, `flutter test`, and `flutter run`.
