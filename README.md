# SMRT Ledger (`v0.2.0-dev`)

**One encrypted file. Every business ledger. On every device. Zero accounts.**

SMRT Ledger is an offline-first, serverless, cross-platform khata & full double-entry accounting application crafted for Indian businesses. Your entire relational SQLite 3 database lives inside a **single portable, password-encrypted `.smrtledg` vault file** that only SMRT Ledger can read and unlock — carry it across **iOS, Android, macOS, Windows, Linux, and Web** with zero cloud accounts or vendor lock-in.

> **IMPORTANT — ZERO PASSWORD RESET:** There are no user accounts, cloud servers, or recovery backdoors. **If you lose both your vault password and your 24-word Recovery Key, the data inside `.smrtledg` cannot be recovered by anyone.** Always store your 24-word Recovery Key offline in a safe place.

---

## Documentation & Build Progress

- [`docs/AUDIT.md`](docs/AUDIT.md) — Complete Build Spec v0.2 implementation status & Argon2id benchmark measurements.
- [`docs/HANDOFF.md`](docs/HANDOFF.md) — Current implementation checkpoint & next steps (Phase 1 complete; Phase 2 backend/controller WIP ready for UI & tests).
- [`docs/LATER.md`](docs/LATER.md) — Server-dependent features intentionally excluded from this offline-first app.
- [`CHANGELOG.md`](CHANGELOG.md) — Phase-by-phase changelog.

---

## Implemented Architecture & Features

### 1. Single-File Encrypted Vault (`.smrtledg` Format v2)
- **Zero Plaintext on Disk**: Runs on pure C-native `:memory:` SQLite (native platforms) and in-memory WASM VFS (`web/sqlite3.wasm`), serialized via synchronous RAM transfer buffers and wiped on lock. Zero `.db`, `-wal`, `-shm`, or `-journal` files ever touch disk.
- **Format v2 Binary Spec (`SMRTLEDG v2`)**:
  - **KDF**: `Argon2id` (default `32 MiB, t=3, p=1` — ~744 ms on x86_64 Dart AOT, well above OWASP minimum).
  - **256-bit DEK Key Wrapping**: Random 256-bit Data Encryption Key wrapped in 96-byte slots (Master Password slot + optional 24-word 192-bit printable **Recovery Key** slot). Changing the master password re-wraps ONLY the 32-byte DEK slot without re-encrypting the SQLite payload.
  - **Zero-Leak Header**: Plaintext header holds only magic (`SMRTLEDG`), format version, KDF/cipher parameters, opaque 16-byte random File ID, payload nonce, and key slots. Business name, schema version, app version, revision counter, last-saved device, and timestamps live strictly inside the encrypted `SMV2` payload envelope.
  - **Backward Compatible**: Opens legacy `v1` (PBKDF2) vaults in read-only mode and upgrades to `v2` after saving an untouched `.v1.bak` copy.
- **Real Carry-One-File Write-Back**:
  - Desktop (macOS/Windows/Linux): atomic temp-file write + flush + rename next to original.
  - Android: Storage Access Framework (SAF) persistable URI write-back (`MainActivity.kt` channel).
  - iOS/iPadOS: security-scoped bookmark write-back (`AppDelegate.swift` channel).
  - Web: File System Access API / explicit unsaved-to-original export banner.
  - External modification conflict detection (`Reload theirs` / `Save mine as copy` / `Overwrite`) and `.smrtlock` single-writer lock markers.

### 2. Integer-Paise Double-Entry Accounting & Non-Destructive Integrity
- **Zero Floating-Point Drift**: All money stored strictly as integer **paise** (`Money`), quantities as **milli-units** (`QtyMilli`), and rates as **basis points** (`RateBps`, 18% = 1800) with `BigInt` round-half-up arithmetic.
- **True Double-Entry Ledger**: Editable Indian Chart of Accounts + balanced `journal_lines` (`ΣDr = ΣCr` enforced at DB commit). Party balances, Trial Balance, Profit & Loss, and Balance Sheet are derived strictly from `journal_lines`. Toggle between **Simple Khata Mode** and **Accountant Mode** on the same data.
- **Nothing Financial Destroyed**: `ON DELETE RESTRICT` across financial tables, party **Archive** (refuses hard delete when history exists), immutable `entity_versions` edit history, soft-delete **Recycle Bin** (restore or typed `"PURGE"` confirmation), Owner-gated **Period Locks**, multiple **Financial Years** with year-end close, and profile-stamped audit trails.

### 3. Indian Business Khata, GST ON/OFF & Financial Reports
- **Parties & Running Khata**: Customers, Suppliers, Dual parties with running balances, credit limit tracking (configurable warn/block), overdue alerts, party merging, and 1-tap **YOU GAVE (Dr)** / **YOU GOT (Cr)**.
- **Instant GST ON / OFF**: Per-line GST computation guaranteeing `CGST + SGST/UTGST == totalTax` even on odd-paisa amounts, auto intra-state vs inter-state detection (all 37 Indian States & UTs), GSTIN validation, FY-resetting gap-free ≤16-char invoice series (`INV/26-27/0001`), cancelled-number retention, and Tax Invoice / Bill of Supply PDF exports with embedded UPI QR.
- **Reports**: Daybook, Receivables/Payables Aging (`Current`, `1–30d`, `31–60d`, `61–90d`, `90+d`), Profit & Loss, Trial Balance, Balance Sheet, and GST Summary (GSTR-1/ITC/HSN) + PDF & CSV exports.
- **Phase 2 Backend WIP Ready**: Schema & ops for Branches, shared-device PIN Profiles & permissions, encrypted-at-rest attachments, Entry Templates, Recurring Khata, Split Payment modes, Simple/Compound Overdue Interest, Bad-Debt Write-Off, Call/Visit Follow-ups & Collect Today route queue, Payment Behaviour Score, offline vCard `.vcf` import, WhatsApp/SMS/Email URI builders, and offline vector UPI QR widget.

---

## Running Locally & Testing

```bash
flutter pub get
flutter analyze --no-fatal-infos
flutter test
flutter run
```

To explore immediately, tap **Try Sample Indian Business Vault** on the Lock Screen (demo password: `demo1234`).

## Multi-Platform CI Builds
`.github/workflows/release.yml` runs `flutter analyze --no-fatal-infos` and `flutter test`, then builds all 6 platforms:
- **iOS**: Unsigned `.ipa` (sideload via AltStore, SideStore, Sideloadly, TrollStore, or Xcode)
- **Android**: Release `.apk` + Play Store `.aab`
- **macOS**: `.app` bundle (`.zip`)
- **Windows**: x64 Release bundle (`.zip`)
- **Linux**: x64 GTK3 bundle (`.tar.gz`)
- **Web**: Static bundle with SQLite WASM (`.zip`)
