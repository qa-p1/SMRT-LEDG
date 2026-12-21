# SMRT Ledger (`v0.1.0`)

**One encrypted file. Every business ledger. On every device.**

SMRT Ledger is an offline-first, cross-platform accounting & party khata application crafted for Indian businesses. Your entire relational SQLite 3 database lives inside a **single portable, password-encrypted `.smrtledg` vault file** that only SMRT Ledger can read and unlock — carry it across **iOS, Android, macOS, Windows, Linux, and Web** with zero cloud lock-in.

---

## Key Features

### 1. Single Source of Truth Encrypted Vault (`.smrtledg`)
- **Real SQLite 3 Inside**: Full relational schema with foreign keys, ACID transactions, indexes, and audit logging.
- **Zero Plaintext on Disk**: Runs inside an in-memory SQLite VFS on both native (FFI) and Web (`sqlite3.wasm`). Plaintext database bytes never touch disk and are zero-wiped from RAM when locked.
- **Authenticated Encryption (`SMRTLEDG v1`)**:
  - `PBKDF2-HMAC-SHA256` (100,000 iterations, 256-bit CSPRNG salt)
  - `AES-256-GCM` with fresh 96-bit CSPRNG nonce on every save + AAD-bound container header + GZip compression
  - 1-bit tamper detection & master password rotation
- **Carry Anywhere**: Export/share your `.smrtledg` file via AirDrop, iOS Files, WhatsApp, Drive, or USB and continue seamlessly on any OS.

### 2. Indian Business Khatabook & Party Balances
- **Customers, Suppliers, and Dual Parties** with smart filtering (`To Collect`, `To Pay`, `Overdue`, `Settled`) and sorting.
- **Running Balance Khata Statements** showing chronological `You Gave (Dr)` and `You Got (Cr)` columns plus live closing balance.
- **Credit Limit & Overdue Tracking** with utilization bars and 1-tap **English / Hinglish WhatsApp & UPI Payment Reminders**.
- **1-Tap Balance Settlement** & full **Party Statement PDF Export**.

### 3. Instant GST ON / OFF Mode & Itemized Billing
- Toggle **GST ON / OFF** anytime from the top bar or Vault Settings (historical GST records are never lost when toggling OFF).
- **Multi-Item Sale Invoices & Purchase Bills**:
  - Automatic **Intra-State (`CGST + SGST`)** vs **Inter-State (`IGST`)** tax calculation based on Business State & Party State (all 37 Indian States & UTs with GST State Codes `01–38`).
  - GSTIN format validation with auto state-code & PAN extraction.
  - Standard Indian GST slabs (`0%`, `5%`, `12%`, `18%`, `28%`), HSN/SAC codes, discounts, Tax Inclusive/Exclusive toggle, auto Round-Off, **Amount in Indian Words**, and instant full/partial payment posting.
  - Professional **Tax Invoice / Bill of Supply PDF** export with ₹ support.

### 4. Cashbook, Bank Book & Full Financial Reports
- **Cashbook & Bank Register**: Track multiple Cash, Bank, and UPI accounts with `Cash In`, `Cash Out`, and `Contra` (Cash ↔ Bank) transfers.
- **Daybook**: Searchable chronological voucher register with CSV export.
- **Aging & Outstanding Report**: `Current`, `1–30d`, `31–60d`, and `60+d` buckets for Receivables & Payables + PDF export.
- **Profit & Loss Statement**: Sales, Other Income, Purchases, Operating Expenses, Category breakdown, and Net Margin.
- **Trial Balance**: Verified double-entry Debit/Credit balance sheet.
- **GST Summary (GSTR-1 & ITC)**: B2B vs B2C taxable split, CGST/SGST/IGST breakup, Input Tax Credit (ITC), Net GST Payable, and HSN-wise summary + CSV export.

---

## Running Locally

```bash
flutter pub get
flutter test
flutter run
```

To explore immediately without entering data, tap **Try Sample Indian Business Vault** on the Lock Screen (demo password: `demo1234`).

## Releases & Sideloading iOS `.ipa`
Tagged releases (including draft `v0.1.0`) automatically build:
- **iOS Unsigned `.ipa`** (`SMRT-Ledger-iOS-unsigned.ipa`) — ready for sideloading via AltStore, SideStore, Sideloadly, TrollStore, or Xcode
- **Android Release `.apk`** (`SMRT-Ledger-Android.apk`)
- **macOS App** (`SMRT-Ledger-macOS.zip`)
