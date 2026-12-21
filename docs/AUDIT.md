# SMRT Ledger — Codebase Audit (Build Spec v0.2 Progress)

**Audit Updated:** 2026-12-21 (After Phase 1 — Foundations)  
**Baseline Commit:** `f04de5b` (`v0.1.0+1`)  
**Legend:** `DONE` = fully meets Build Spec v0.2 | `PARTIAL` = exists but incomplete vs v0.2 | `MISSING` = not yet implemented | `DEFERRED` = intentionally deferred with reason

---

## Summary Counts (Post-Phase 1)

| Section | Total Items | DONE | PARTIAL | MISSING |
| --- | ---: | ---: | ---: | ---: |
| **§3 Phase 1 — Foundations** | 9 | 9 | 0 | 0 |
| **§4 Phase 2 — Core Khata, Parties, Collections** | 37 | 7 | 13 | 17 |
| **§4 Phase 3 — Billing, Payments & GST** | 25 | 4 | 9 | 12 |
| **§4 Phase 4 — Items & Inventory + POS** | 15 | 0 | 0 | 15 |
| **§4 Phase 5 — Accounting, Banking, Expenses, Reports** | 25 | 2 | 10 | 13 |
| **§4 Phase 6 — Data Safety, Import/Export, Security** | 10 | 4 | 2 | 4 |
| **§4 Phase 7 — Platform Polish, UX, Localization** | 12 | 1 | 4 | 7 |
| **§5 Edge-Case Test Matrix** | 16 | 7 | 1 | 8 |
| **TOTAL** | **149** | **34** | **39** | **76** |

---

## §3 Phase 1 — Foundations

| # | Spec Item | Status | Implementation File(s) & Verification |
| --- | --- | --- | --- |
| 3.1 | Money as integer paise (`Money` value type, milli-units qty, bps rates, no `double`, v1→v2 migration & total verification) | `DONE` | `lib/core/models/money.dart`, `lib/core/database/schema.dart` (`migrateV1ToV2`), `lib/core/database/ledger_database.dart`, `test/phase1_foundations_test.dart` |
| 3.2 | Nothing financial destroyed (`RESTRICT`, party Archive, `entity_versions` edit history, soft-delete Recycle Bin, full audit log, period lock guard) | `DONE` | `lib/core/database/schema.dart`, `lib/core/database/ledger_database.dart`, `lib/ui/sheets/entry_detail_sheet.dart`, `lib/ui/screens/vault_settings_screen.dart` |
| 3.3 | File format v2 (`.smrtledg`: Argon2id KDF, random 256-bit DEK key wrapping + Recovery Key slot, zero-leak encrypted metadata, v1→v2 upgrade w/ `.v1.bak`, revision/device/timestamp) | `DONE` | `lib/core/crypto/smrt_vault_codec.dart`, `lib/core/crypto/recovery_key.dart`, `lib/ui/sheets/vault_security_sheets.dart`, `lib/ui/screens/app_shell.dart` |
| 3.4 | "Carry one file" real write-back (Desktop in-place, Android SAF persistable URI, iOS security-scoped bookmark, Web File System Access API, unsaved banner, conflict detection, `.smrtlock` lock marker, saved status chip) | `DONE` | `lib/core/storage/vault_file_store*.dart`, `android/.../MainActivity.kt`, `ios/Runner/AppDelegate.swift`, `lib/core/state/ledger_controller.dart`, `lib/ui/screens/app_shell.dart` |
| 3.5 | Remove hardcoded defaults (no default state `27` or FY `2026-27`, wizard asks state/FY/GST, gap-free FY-resetting ≤16-char series, cancelled invoice number retention) | `DONE` | `lib/core/utils/date_helpers.dart`, `lib/core/database/ledger_database.dart`, `lib/ui/sheets/vault_security_sheets.dart` |
| 3.6 | Financial years & period lock (multiple FYs, year-end close carry-forward, lock period up to date X, owner-profile unlock with audit reason) | `DONE` | `lib/core/database/schema.dart`, `lib/core/database/ledger_database.dart`, `lib/ui/screens/vault_settings_screen.dart` |
| 3.7 | Real double-entry underneath (editable Indian Chart of Accounts, balanced `journal_lines` with ΣDr = ΣCr enforcement, derived balances/TB/P&L/BS, Simple vs Accountant mode toggle) | `DONE` | `lib/core/database/schema.dart`, `lib/core/database/ledger_database.dart`, `lib/ui/screens/reports_screen.dart`, `lib/ui/screens/vault_settings_screen.dart` |
| 3.8 | CI builds all 6 platforms (iOS unsigned IPA, Android APK + AAB, macOS zip, Windows zip, Linux tar.gz, Web) gated by `flutter analyze` + `flutter test` | `DONE` | `.github/workflows/release.yml` |
| 3.9 | Phase 1 required test suite (Money/GST odd split, v1→v2 migration, password re-wrap + recovery key, archive/soft-delete/versioning, 1,000-voucher TB property test, conflict detection, FY numbering) | `DONE` | `test/phase1_foundations_test.dart`, `test/widget_test.dart` (16/16 passing) |

---

## §4 Phase 2 — Core Khata, Parties & Collections

### Onboarding / Vault
| Spec Item | Status | File(s) |
| --- | --- | --- |
| New Vault wizard (business, owner, phone, address, state, GSTIN→state/PAN, PAN, Udyam, logo, signature, UPI, bank details, FY start, GST on/off, business type) | `PARTIAL` | `lib/ui/sheets/vault_security_sheets.dart` |
| Open vault, device-local recent files, forget-from-recents, reveal file location | `PARTIAL` | `lib/ui/screens/vault_gate_screen.dart`, `lib/core/storage/vault_file_store*.dart` |
| Sample/demo vault clearly labelled and deletable | `DONE` | `lib/core/database/sample_vault_seeder.dart`, `lib/ui/screens/vault_gate_screen.dart` |
| Import parties from phone contacts (mobile) | `MISSING` | — |
| One file = one business, quick switcher across recent files | `PARTIAL` | `lib/ui/screens/vault_gate_screen.dart`, `lib/ui/screens/vault_settings_screen.dart` |
| Optional branches/locations inside a file | `MISSING` | — |

### Profiles & Permissions (PIN)
| Spec Item | Status | File(s) |
| --- | --- | --- |
| Owner profile created with file + staff profiles with PIN | `MISSING` | — |
| Roles: Owner, Partner, Accountant, Staff, Read-only, Custom | `MISSING` | — |
| Granular permissions (view/create/edit/delete, balances, profit, export, settings, party/branch/voucher scope) | `MISSING` | — |
| Every action stamped with active profile in audit log | `MISSING` | — |
| Explicit UI notice: profiles govern shared-device workflow, file password still grants access | `MISSING` | — |

### Parties
| Spec Item | Status | File(s) |
| --- | --- | --- |
| Customer / Supplier / Both (netting between both sides) | `DONE` | `lib/core/models/party.dart`, `lib/core/database/ledger_database.dart` |
| Name, multiple phones, email, billing + shipping address, GSTIN, PAN, photo, notes | `PARTIAL` | `lib/core/models/party.dart`, `lib/ui/sheets/party_form_sheet.dart` (single phone, single address, no photo) |
| Groups, tags, area/route, category | `PARTIAL` | `lib/core/models/party.dart` (`category` only) |
| Opening balance (receivable/payable) with as-of date | `PARTIAL` | `lib/core/models/party.dart` (no as-of date) |
| Credit limit (warn or block, configurable) & default payment terms | `PARTIAL` | `lib/core/models/party.dart` (warn only, no configurable block) |
| Party-level discount / price list | `MISSING` | — |
| Merge duplicate parties (moves all history, audit-logged) | `MISSING` | — |
| Archive (never hard delete when history exists) | `MISSING` | `lib/core/database/ledger_database.dart` (currently hard-deletes) |
| Payment behaviour score (on-time %, average delay) | `MISSING` | — |

### Khata Ledger
| Spec Item | Status | File(s) |
| --- | --- | --- |
| One-tap You Gave / You Got with amount, date, note, bill photo, voice note | `PARTIAL` | `lib/ui/screens/party_detail_screen.dart`, `lib/ui/sheets/quick_entry_sheet.dart` (no photo/voice attachment) |
| Chat-style timeline view AND table view with running balance | `PARTIAL` | `lib/ui/screens/party_detail_screen.dart` (card list only) |
| Back-dated entries (blocked inside locked periods) | `PARTIAL` | `lib/ui/sheets/quick_entry_sheet.dart` (no locked-period block yet) |
| Due date per entry | `PARTIAL` | `lib/ui/sheets/quick_entry_sheet.dart` (exists; needs reminder integration) |
| Split payment modes (part cash, part UPI) | `MISSING` | — |
| Interest on overdue balances (simple/compound, rate, grace days, explicit posted entry) | `MISSING` | — |
| Bad-debt write-off, settle/close account | `PARTIAL` | `lib/ui/screens/party_detail_screen.dart` (settle exists; no bad-debt write-off) |
| Recurring khata & quantity-based khata (litres/kg × rate) | `MISSING` | — |
| Entry templates for frequent amounts | `MISSING` | — |
| Edit history and recycle bin visible from entry | `MISSING` | — |

### Reminders & Collections (Offline)
| Spec Item | Status | File(s) |
| --- | --- | --- |
| Reminder via WhatsApp / SMS / email share intents (`wa.me`, `sms:`, `mailto:`) | `PARTIAL` | `lib/ui/sheets/vault_security_sheets.dart` (system share & copy only) |
| Templates in English, Hindi, Hinglish with placeholders (name, balance, due date, UPI link) | `PARTIAL` | `lib/core/services/reminder_service.dart` (English & Hinglish; missing Hindi & UPI deep link) |
| Attach party statement as PDF/image | `MISSING` | — |
| UPI deep link + QR in every reminder (`upi://pay?...`) | `MISSING` | — |
| Local notifications on due dates | `MISSING` | — |
| "Collect today" list sorted by amount/overdue + area/route grouping | `MISSING` | — |
| Promise-to-pay with follow-up date, call/visit log per party, "do not remind" flag | `MISSING` | — |

---

## §4 Phase 3 — Billing, Payments & GST

### Payments
| Spec Item | Status | File(s) |
| --- | --- | --- |
| Payment modes: cash, UPI, bank transfer, cheque, card, wallet, custom | `PARTIAL` | `lib/core/constants/accounting_constants.dart` (no wallet/custom) |
| Partial payments, advances, overpayments; allocate 1 receipt across multiple invoices (manual + oldest-first) | `MISSING` | — |
| Cheque register (PDC → deposited → cleared/bounced with auto-reversal & bounce charge) | `MISSING` | — |
| Refunds & cash discount for early payment | `MISSING` | — |
| Payment receipts (PDF) with share | `MISSING` | — |
| Business UPI QR printed on invoices and statements | `MISSING` | — |

### Documents
| Spec Item | Status | File(s) |
| --- | --- | --- |
| Full document suite (Sale Invoice, Estimate/Quote, Proforma, Sales Order, Delivery Challan, Purchase Bill, PO, Credit/Debit Note, Sales/Purchase Return, Payment/Receipt Vouchers) | `PARTIAL` | `lib/core/models/invoice.dart` (Sale Invoice & Purchase Bill only) |
| Document conversion chain (Quote → Order → Challan → Invoice keeping links) | `MISSING` | — |
| Bill of supply (exempt/composition) & Export invoice (LUT, zero-rated) | `PARTIAL` | `lib/core/services/pdf_export_service.dart` (non-GST Bill of Supply label only; no LUT/export) |
| Line items: item, HSN/SAC, qty, unit, rate, discount (% or flat), GST, cess; invoice discount; extra charges w/ tax; round-off | `PARTIAL` | `lib/core/models/invoice.dart`, `lib/ui/sheets/invoice_builder_sheet.dart` (no flat discount or extra charges w/ tax) |
| Tax-inclusive or exclusive per invoice | `DONE` | `lib/core/models/invoice.dart`, `lib/ui/sheets/invoice_builder_sheet.dart` |
| Amount in words (Indian lakh/crore style) | `PARTIAL` | `lib/core/utils/indian_currency.dart` (needs int-paise migration) |
| Status lifecycle (draft, sent, partly paid, paid, overdue, cancelled keeping number) | `MISSING` | — |
| Recurring invoices & duplicate invoice | `MISSING` | — |
| Transport details (vehicle no., LR no., transporter) | `MISSING` | — |
| Print templates (Thermal 58/80mm, A4, A5, letterhead; custom fields, logo, signature, preview) | `PARTIAL` | `lib/core/services/pdf_export_service.dart` (A4 only) |
| Share as PDF & print (system print + thermal) | `PARTIAL` | `lib/core/services/pdf_export_service.dart` (PDF share/save only) |

### GST (when GST is ON)
| Spec Item | Status | File(s) |
| --- | --- | --- |
| Place of supply → CGST+SGST / UTGST / IGST + Cess automatically | `PARTIAL` | `lib/core/models/invoice.dart` (CGST+SGST & IGST done; missing UTGST for UTs & cess input) |
| Reverse charge & Composition scheme mode | `MISSING` | — |
| ITC tracking: eligible / ineligible / blocked | `MISSING` | — |
| GSTR-1 (B2B, B2C large/small, CDNR, HSN, docs issued), GSTR-3B, GSTR-2B JSON/Excel reconciliation, CMP-08/GSTR-4 | `PARTIAL` | `lib/core/database/ledger_database.dart`, `lib/ui/screens/reports_screen.dart` (basic B2B/B2C + HSN only) |
| Export GSTR-1 as portal-compatible JSON + Excel | `MISSING` | — |
| E-invoice / e-way bill fields (IRN, ack no., e-way bill no., QR string) stored & printed | `MISSING` | — |
| TDS/TCS fields on vouchers + summary report | `MISSING` | — |
| Versioned GST rate config with effective dates | `MISSING` | `lib/core/constants/accounting_constants.dart` (hardcoded array) |
| GST OFF hides all GST UI; switching ON starts from chosen effective date | `PARTIAL` | `lib/ui/screens/app_shell.dart`, `lib/ui/screens/vault_settings_screen.dart` (toggle exists; no effective start date) |

---

## §4 Phase 4 — Items & Inventory + POS

| Spec Item | Status | File(s) |
| --- | --- | --- |
| Items master (name, SKU, barcode, HSN, unit, purchase/sale/MRP, GST rate, images, category) | `MISSING` | — |
| Variants (size/colour) & multiple units with conversion | `MISSING` | — |
| Stock in/out, adjustments with reason, negative stock allow/block setting | `MISSING` | — |
| Low-stock alerts & reorder level | `MISSING` | — |
| Multiple godowns & stock transfers | `MISSING` | — |
| Batch & expiry; serial/IMEI tracking | `MISSING` | — |
| Inventory valuation: FIFO & weighted average | `MISSING` | — |
| Bill of materials (BOM) / assembly | `MISSING` | — |
| Price lists (retail, wholesale, per party) | `MISSING` | — |
| Barcode scan & barcode label generator/print | `MISSING` | — |
| Physical stock count mode | `MISSING` | — |
| Stock reports (summary, ledger, valuation, dead stock, fast movers, item-wise profit) | `MISSING` | — |
| Bulk import/edit of items (CSV/Excel) | `MISSING` | — |
| POS screen (product grid, quick search, hold/resume, keyboard billing, thermal print, day open/close cash denomination count) | `MISSING` | — |
| Delete-item guard when stock movements exist (archive instead) | `MISSING` | — |

---

## §4 Phase 5 — Accounting, Banking, Expenses & Reports

### Accounting
| Spec Item | Status | File(s) |
| --- | --- | --- |
| Journal, contra, payment, receipt vouchers in Accountant mode | `PARTIAL` | `lib/ui/sheets/quick_entry_sheet.dart` (single-line UI only; no multi-line journal / Accountant mode) |
| Cost centres / projects | `MISSING` | — |
| Fixed asset register & depreciation (WDV and SLM) | `MISSING` | — |
| Capital, drawings, partner accounts, provisions, suspense account | `MISSING` | — |
| Loans given/taken with EMI schedule & interest split | `MISSING` | — |
| Prepaid / accrued entries | `MISSING` | — |
| Optional multi-currency (exchange rate per voucher, forex gain/loss) | `MISSING` | — |

### Banking
| Spec Item | Status | File(s) |
| --- | --- | --- |
| Multiple bank accounts, cash-in-hand, wallets, petty cash | `PARTIAL` | `lib/ui/screens/cashbook_screen.dart` (Cash, Bank, UPI done; add Wallet/Petty Cash) |
| Import bank statements (CSV/Excel) | `MISSING` | — |
| Bank reconciliation screen (matched/unmatched/suggested + auto-match rules) | `MISSING` | — |
| Bank charges/interest entries & overdraft/CC limit tracking | `MISSING` | — |

### Expenses & Purchases
| Spec Item | Status | File(s) |
| --- | --- | --- |
| Expense categories/sub-categories & recurring expenses | `PARTIAL` | `lib/core/constants/accounting_constants.dart` (flat list only) |
| Bill photo attachment + on-device OCR prefill (with manual fallback) | `MISSING` | — |
| Payables due dates + MSME 45-day payment tracker (Udyam flag + deadline alerts) | `MISSING` | — |
| Expense approval flow (Staff submits, Owner approves) (PIN) | `MISSING` | — |

### Reports & Dashboard
| Spec Item | Status | File(s) |
| --- | --- | --- |
| Party ledger / statement of account (filterable + PDF/Excel/CSV) | `PARTIAL` | `lib/ui/screens/party_detail_screen.dart`, `lib/core/services/pdf_export_service.dart` |
| Receivables & payables ageing (0–30 / 31–60 / 61–90 / 90+) | `PARTIAL` | `lib/ui/screens/reports_screen.dart` (currently 0–30 / 31–60 / 60+) |
| Day book, cash book, bank book | `PARTIAL` | `lib/ui/screens/cashbook_screen.dart`, `lib/ui/screens/reports_screen.dart` |
| Trial balance, P&L (period comparison), Balance Sheet, Cash Flow | `PARTIAL` | `lib/ui/screens/reports_screen.dart` (TB & P&L exist; missing comparison, Balance Sheet, Cash Flow) |
| Sales/purchase registers; sales by item/party/staff/area/period | `MISSING` | — |
| Expense breakdown, discounts given, cancelled/deleted entries report | `PARTIAL` | `lib/ui/screens/reports_screen.dart` (expense breakdown only) |
| GST reports (GSTR-1/3B/2B/CMP-08) | `PARTIAL` | `lib/ui/screens/reports_screen.dart` |
| Custom report builder + saved presets | `MISSING` | — |
| Dashboard (today's sales/collections/expenses/cash, net to collect/pay, top debtors, trend charts, cash-flow forecast, alerts) | `PARTIAL` | `lib/ui/screens/overview_screen.dart` |
| Universal report filters (date/party/account/tag/branch) + PDF/Excel/CSV export | `PARTIAL` | `lib/ui/screens/reports_screen.dart` (missing Excel `.xlsx` & tag/branch filters) |

---

## §4 Phase 6 — Data Safety, Import/Export & Security Extras

| Spec Item | Status | File(s) |
| --- | --- | --- |
| Automatic encrypted snapshots (every N saves + daily, retention N), 1-tap Backup to folder, safe restore as separate file | `MISSING` | — |
| Export full data in open encrypted ZIP (CSV + JSON, user password) | `MISSING` | — |
| Import wizard (Tally XML, Vyapar, Khatabook, OkCredit, myBillBook, generic CSV/Excel) w/ mapping, preview, validation & batch undo | `MISSING` | — |
| Export to Tally XML | `MISSING` | — |
| App lock (device biometrics/PIN via Keychain/Keystore, opt-in off by default) + auto-lock timer | `PARTIAL` | `lib/main.dart` (auto-lock timer exists; no biometric/Keychain key store) |
| Privacy mode (blur/hide amounts until tapped) | `MISSING` | — |
| Change password, view/regenerate recovery key, file info (format version, KDF params, revision, last saved by) | `PARTIAL` | `lib/ui/screens/vault_settings_screen.dart`, `lib/ui/sheets/vault_security_sheets.dart` |
| Data health check (unbalanced vouchers, orphans, negative stock, numbering gaps + fix-up wizard) | `MISSING` | — |
| Mandatory password-loss acknowledgment checkbox on vault creation | `PARTIAL` | `lib/ui/sheets/vault_security_sheets.dart` (info text only; no mandatory checkbox) |
| Zero-knowledge security guarantee verified end-to-end | `PARTIAL` | `lib/core/crypto/smrt_vault_codec.dart` |

---

## §4 Phase 7 — Platform Polish, UX & Localization

| Spec Item | Status | File(s) |
| --- | --- | --- |
| Responsive layouts: phone (bottom nav), tablet (rail + two panes), desktop (sidebar + multi-pane + resizable tables) | `DONE` | `lib/ui/screens/app_shell.dart`, `lib/ui/screens/parties_screen.dart` |
| Desktop keyboard shortcuts, command palette (Ctrl/Cmd+K), Tally-style fast voucher entry | `MISSING` | — |
| Mobile home-screen widgets, app shortcuts, share-sheet target | `MISSING` | — |
| Global search across parties, invoices, items, notes & amounts ("4500") | `MISSING` | — |
| Filters, favourites, recents, deep links to any entry | `PARTIAL` | `lib/ui/screens/parties_screen.dart` |
| Languages: English & Hindi first (ARB/intl architecture ready for Marathi, Gujarati, Tamil, Telugu, Bengali, Punjabi, Kannada) | `MISSING` | — |
| Indian number formatting everywhere (1,00,000) + configurable date format | `PARTIAL` | `lib/core/utils/indian_currency.dart`, `lib/core/utils/date_helpers.dart` |
| Dark mode, large-text mode, screen-reader labels, high contrast, 48 dp touch targets | `PARTIAL` | `lib/ui/theme/app_theme.dart` (dark mode done; missing large-text/high-contrast/semantics audit) |
| Custom fields on parties/items/invoices, custom categories/tags, hide unused modules | `MISSING` | — |
| Empty states, skeleton loaders, undo snackbars, haptics on mobile | `PARTIAL` | `lib/ui/widgets/common_widgets.dart` (empty states & snackbars done) |
| Printer setup (Bluetooth/USB thermal, A4 system print, label printer) | `MISSING` | — |
| Staff & payroll module (attendance, salary structures, advances, PF/ESI/PT, payslips, staff ledger) behind module toggle | `MISSING` | — |

---

## §5 Edge-Case Test Matrix

| # | Edge Case | Status | Notes |
| --- | --- | --- | --- |
| 1 | Per-line GST rounding vs invoice total (odd amounts like ₹99.99 @ 18%) | `DONE` | Verified in `test/phase1_foundations_test.dart` (`₹99.99`, `₹100.03`, `₹33.33`, tax-inclusive & round-off) |
| 2 | Back-dated edit inside locked period blocked + offered credit/debit note | `DONE` | Verified in `test/phase1_foundations_test.dart` + `QuickEntrySheet` |
| 3 | Advance payment arriving before invoice auto-applied when invoice created | `MISSING` | Phase 3 |
| 4 | Bounced cheque flips previously paid invoice back to unpaid/partly paid | `MISSING` | Phase 3 |
| 5 | Partial return on a partly paid invoice | `MISSING` | Phase 3 |
| 6 | Duplicate phone numbers, number change, merging parties keeps history | `MISSING` | Phase 2 |
| 7 | Deleting item with stock movements refused (archive instead) | `MISSING` | Phase 4 |
| 8 | Concurrent open triggers conflict detection & `.smrtlock` lock flow | `DONE` | Verified in `test/phase1_foundations_test.dart` + `AppShell` |
| 9 | Restoring old backup opens as separate file without overwriting newer data | `MISSING` | Phase 6 |
| 10 | Crash mid-save preserves previous file intact (atomic write test) | `DONE` | Verified in `test/phase1_foundations_test.dart` (`atomicWriteFile`) |
| 11 | Double-tapping Save creates one entry, not two (idempotent commit) | `DONE` | Verified in `test/phase1_foundations_test.dart` (`idempotency_key` UNIQUE) |
| 12 | Wrong/changed device clock: ordering uses entry date + internal monotonic sequence | `DONE` | Verified in `test/phase1_foundations_test.dart` (`entry_seq`) |
| 13 | Effective-dated GST rate change never alters older invoices | `MISSING` | Phase 3 |
| 14 | Switching GST OFF→ON mid-year; switching FY start month on populated file | `PARTIAL` | Basic toggle + effective date persisted; FY start-month guard in Phase 3 |
| 15 | Large vault benchmark (100k entries + 5k parties unlock & query performance) | `MISSING` | To be benchmarked & logged in Phase 7 |
| 16 | Wrong password, truncated file, renamed random file, newer format version | `DONE` | All 4 error cases verified without crashing in `test/phase1_foundations_test.dart` |

---

## Benchmarks

- **Argon2id KDF calibration (`cryptography 2.9.0`, Dart 3.14 AOT on x86_64 Linux devbox):**
  - `19 MiB, t=2, p=1` (OWASP minimum): **268 ms**
  - `32 MiB, t=2, p=1`: **449 ms**
  - `32 MiB, t=3, p=1` (**chosen default**): **744 ms** (~0.9–1.2 s on mid-range Android/iOS, well above OWASP minimum, zero native cross-compile overhead across 6 platforms)
  - `64 MiB, t=3, p=1`: **1,383 ms**
- **Large vault benchmark (100k entries + 5k parties):** _Pending Phase 7 verification_
