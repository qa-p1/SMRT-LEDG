# SMRT Ledger — Codebase Audit (Build Spec v0.2 Progress)

**Audit Updated:** 2026-12-21, after step 1 (16 bug fixes) and a re-check of §3 against the code  
**Baseline Commit:** `f04de5b` (`v0.1.0+1`)  
**Legend:** `DONE` = the code does it and a test proves it | `PARTIAL` = backend/partial UI implemented | `MISSING` = not yet implemented | `DEFERRED` = intentionally deferred with reason

---

## Summary Counts

| Section | Total Items | DONE | PARTIAL | MISSING |
| --- | ---: | ---: | ---: | ---: |
| **§3 Phase 1 — Foundations** | 9 | 4 | 5 | 0 |
| **§4 Phase 2 — Core Khata, Parties, Collections** | 37 | 8 | 27 | 2 |
| **§4 Phase 3 — Billing, Payments & GST** | 26 | 1 | 10 | 15 |
| **§4 Phase 4 — Items & Inventory + POS** | 15 | 0 | 0 | 15 |
| **§4 Phase 5 — Accounting, Banking, Expenses, Reports** | 25 | 1 | 10 | 14 |
| **§4 Phase 6 — Data Safety, Import/Export, Security** | 10 | 1 | 4 | 5 |
| **§4 Phase 7 — Platform Polish, UX, Localization** | 12 | 1 | 4 | 7 |
| **§5 Edge-Case Test Matrix** | 16 | 6 | 2 | 8 |
| **TOTAL** | **150** | **22** | **62** | **66** |

---

## §3 Phase 1 — Foundations

| # | Spec Item | Status | Implementation File(s) & Verification |
| --- | --- | --- | --- |
| 3.1 | Money as integer paise (`Money` value type, milli-units qty, bps rates, no `double`, v1→v2 migration & total verification) | `DONE` | `money.dart`, `schema.dart`. `double` is only used to read v0.1 files. Tests: `phase1_foundations_test`, `older_files_test` (opens real v1 and v2 files) |
| 3.2 | Nothing financial destroyed (`RESTRICT`, party Archive, `entity_versions` edit history, soft-delete Recycle Bin, full audit log, period lock guard) | `PARTIAL` | Restrict, archive, versions, Recycle Bin, audit log with exports, lock checks on every change: done and tested in `phase1_foundations_test`, `step1b_history_permissions_test`. **Missing:** editing a bill (only cancel and create again), planned with Phase 3 billing |
| 3.3 | File format v2 (`.smrtledg`: Argon2id KDF, random 256-bit DEK key wrapping + Recovery Key slot, zero-leak encrypted metadata, v1→v2 upgrade w/ `.v1.bak`, revision/device/timestamp) | `DONE` | `smrt_vault_codec.dart`, `recovery_key.dart`. Tests: `phase1_foundations_test`. **Needs a real phone:** the unlock time (32 MiB, t=3 was only timed on a desktop CPU) |
| 3.4 | "Carry one file" real write-back (Desktop in-place, Android SAF persistable URI, iOS security-scoped bookmark, Web File System Access API, unsaved banner, conflict detection, `.smrtlock` lock marker, saved status chip) | `PARTIAL` | Desktop, app storage, conflict check by content, unsaved-change recovery, save status: done and tested in `step1c_file_safety_test`, `save_banner_test`, `open_from_files_test`, also run on Windows in CI. iPhone and Android file access is tested up to the native call; **the native part needs a real device**. **Web:** download/upload with a banner; writing back through the browser File System Access API is not built (Phase 7). **Lock marker on phones: `DEFERRED`**, because iOS and Android give access to the one chosen file only, so no marker can be put beside it. The check before every save covers that case |
| 3.5 | Remove hardcoded defaults (no default state `27` or FY `2026-27`, wizard asks state/FY/GST, gap-free FY-resetting ≤16-char series, cancelled invoice number retention) | `PARTIAL` | Defaults, wizard and numbering done and tested. **Missing:** a setting for prefix and yearly reset (stored, no UI), planned with Phase 3 |
| 3.6 | Financial years & period lock (multiple FYs, year-end close carry-forward, lock period up to date X, owner-profile unlock with audit reason) | `DONE` | `ledger_database.dart`, `vault_settings_screen.dart`. A lock only moves forward; only an owner can unlock, with a reason. Tests: `phase1_foundations_test`, `step1b_history_permissions_test` |
| 3.7 | Real double-entry underneath (editable Indian Chart of Accounts, balanced `journal_lines` with ΣDr = ΣCr enforcement, derived balances/TB/P&L/BS, Simple vs Accountant mode toggle) | `PARTIAL` | Balanced journal and derived reports done and tested. Accounts can be added. **Missing:** editing, archiving and sub-grouping accounts (Phase 5) |
| 3.8 | CI builds all 6 platforms (iOS unsigned IPA, Android APK + AAB, macOS zip, Windows zip, Linux tar.gz, Web) gated by `flutter analyze` + `flutter test` | `PARTIAL` | `release.yml` has all jobs, but no complete run of it exists yet. `ci.yml` runs analyze and tests on Linux and Windows on every push; `preview-builds.yml` makes an unsigned IPA and an APK without a release |
| 3.9 | Phase 1 required test suite (Money/GST odd split, v1→v2 migration, password re-wrap + recovery key, archive/soft-delete/versioning, 1,000-voucher TB property test, conflict detection, FY numbering) | `DONE` | `phase1_foundations_test`, `step1a`, `step1b`, `step1c`, `step1d`, `older_files_test` |

---

## §4 Phase 2 — Core Khata, Parties & Collections

### Onboarding / Vault
| Spec Item | Status | File(s) |
| --- | --- | --- |
| New Vault wizard (business, owner, phone, address, state, GSTIN→state/PAN, PAN, Udyam, logo, signature, UPI, bank details, FY start, GST on/off, business type) | `PARTIAL` | `lib/ui/sheets/vault_security_sheets.dart` (missing logo/signature picker UI) |
| Open vault, device-local recent files, forget-from-recents, reveal file location | `PARTIAL` | `vault_gate_screen.dart`, opens files tapped in Files or a file manager (`open_from_files_test`). **Missing:** reveal file location |
| Sample/demo vault clearly labelled and deletable | `DONE` | `lib/core/database/sample_vault_seeder.dart`, `lib/ui/screens/vault_gate_screen.dart` |
| Import parties from phone contacts (mobile / universal `.vcf`) | `PARTIAL` | `lib/core/services/vcf_contact_parser.dart`, `lib/core/database/phase2_khata_ops.dart` (backend done; needs UI trigger) |
| One file = one business, quick switcher across recent files | `PARTIAL` | `lib/ui/screens/vault_gate_screen.dart` (needs in-app quick switcher sheet) |
| Optional branches/locations inside a file | `PARTIAL` | `lib/core/database/schema.dart`, `phase2_khata_ops.dart`, `ledger_controller.dart` (backend done; needs UI sheet) |

### Profiles & Permissions (PIN)
| Spec Item | Status | File(s) |
| --- | --- | --- |
| Owner profile created with file + staff profiles with PIN | `PARTIAL` | Rules, PIN lockout and the "who is using this file" screen done and tested (`step1b…`, `profile_gate_test`); needs Manager UI |
| Roles: Owner, Partner, Accountant, Staff, Read-only, Custom | `PARTIAL` | `lib/core/constants/accounting_constants.dart`, `lib/core/models/vault_entities.dart` (backend done; needs UI) |
| Granular permissions (view/create/edit/delete, balances, profit, export, settings, party/branch/voucher scope) | `PARTIAL` | Checked in the database layer for every change and report, and hidden in the UI (`access_control.dart`, `step1b…`); needs UI to set them |
| Every action stamped with active profile in audit log | `DONE` | `lib/core/database/ledger_database.dart`, `lib/ui/screens/vault_settings_screen.dart` |
| Explicit UI notice: profiles govern shared-device workflow, file password still grants access | `MISSING` | To be added in `ProfilesManagerSheet` |

### Parties
| Spec Item | Status | File(s) |
| --- | --- | --- |
| Customer / Supplier / Both (netting between both sides) | `DONE` | `lib/core/models/party.dart`, `lib/core/database/ledger_database.dart` |
| Name, multiple phones, email, billing + shipping address, GSTIN, PAN, photo, notes | `PARTIAL` | `lib/core/models/party.dart`, `ledger_database.dart` (schema/model done; expose secondary phones/shipping/photo in `PartyFormSheet`) |
| Groups, tags, area/route, category | `PARTIAL` | `lib/core/models/party.dart`, `lib/ui/sheets/party_form_sheet.dart` (expose `partyGroup`) |
| Opening balance (receivable/payable) with as-of date | `PARTIAL` | `lib/core/models/party.dart`, `ledger_database.dart` (expose as-of date picker in `PartyFormSheet`) |
| Credit limit (warn or block, configurable) & default payment terms | `PARTIAL` | `lib/core/database/ledger_database.dart` (enforced in DB; expose warn/block toggle in `PartyFormSheet`) |
| Party-level discount / price list | `PARTIAL` | `lib/core/models/party.dart` (`discountRate` persisted; expose in `PartyFormSheet`) |
| Merge duplicate parties (moves all history, audit-logged) | `PARTIAL` | `lib/core/database/ledger_database.dart` (`mergeParties` complete; needs UI sheet & §5 #6 test) |
| Archive (never hard delete when history exists) | `DONE` | `lib/core/database/ledger_database.dart`, `lib/ui/screens/party_detail_screen.dart` |
| Payment behaviour score (on-time %, average delay) | `PARTIAL` | Corrected in step 1D (`step1d_overdue_recurring_test`); needs badge on `PartyDetailScreen` |

### Khata Ledger
| Spec Item | Status | File(s) |
| --- | --- | --- |
| One-tap You Gave / You Got with amount, date, note, bill photo, voice note | `PARTIAL` | `entry_attachments` table & ops done (`phase2_khata_ops.dart`); wire file/photo/voice picker in `QuickEntrySheet` & preview in `EntryDetailSheet` |
| Chat-style timeline view AND table view with running balance | `PARTIAL` | `lib/ui/screens/party_detail_screen.dart` (card timeline done; add chat bubble & running table toggle) |
| Back-dated entries (blocked inside locked periods) | `DONE` | `lib/core/database/ledger_database.dart`, `lib/ui/sheets/quick_entry_sheet.dart` |
| Due date per entry | `DONE` | `lib/ui/sheets/quick_entry_sheet.dart`, `lib/core/database/ledger_database.dart` |
| Split payment modes (part cash, part UPI) | `PARTIAL` | `phase2_khata_ops.dart` (`addSplitPaymentEntry` done; wire UI in `QuickEntrySheet`) |
| Interest on overdue balances (simple/compound, rate, grace days, explicit posted entry) | `PARTIAL` | What is overdue is now correct (`open_items.dart`); needs UI sheet |
| Bad-debt write-off, settle/close account | `PARTIAL` | `phase2_khata_ops.dart` (`postBadDebtWriteOff` done; add action on `PartyDetailScreen`) |
| Recurring khata & quantity-based khata (litres/kg × rate) | `PARTIAL` | Corrected in step 1D: month ends, catch-up, no double posting (`step1d…`); needs UI |
| Entry templates for frequent amounts | `PARTIAL` | `schema.dart`, `phase2_khata_ops.dart`, `ledger_controller.dart` (backend done; needs UI chips) |
| Edit history and recycle bin visible from entry | `DONE` | `lib/ui/sheets/entry_detail_sheet.dart`, `lib/ui/screens/vault_settings_screen.dart` |

### Reminders & Collections (Offline)
| Spec Item | Status | File(s) |
| --- | --- | --- |
| Reminder via WhatsApp / SMS / email share intents (`wa.me`, `sms:`, `mailto:`) | `PARTIAL` | `lib/core/services/reminder_service.dart` + `url_launcher` added; wire intent buttons in `PaymentReminderSheet` |
| Templates in English, Hindi, Hinglish with placeholders (name, balance, due date, UPI link) | `DONE` | `lib/core/services/reminder_service.dart` |
| Attach party statement as PDF/image | `PARTIAL` | `ledger_controller.dart` (`buildPartyStatementPdfBytes` done; wire in `PaymentReminderSheet`) |
| UPI deep link + QR in every reminder (`upi://pay?...`) | `PARTIAL` | `lib/ui/widgets/upi_qr_widget.dart` + `reminder_service.dart` done; render inside `PaymentReminderSheet` |
| Local notifications on due dates | `MISSING` | Needs due-today local alert banner (or OS local notification plugin) |
| "Collect today" list sorted by amount/overdue + area/route grouping | `PARTIAL` | Overdue days corrected in step 1D; needs UI sheet |
| Promise-to-pay with follow-up date, call/visit log per party, "do not remind" flag | `PARTIAL` | `party_followups` table & ops done (`phase2_khata_ops.dart`); needs UI sheet |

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
| Receivables & payables ageing (0–30 / 31–60 / 61–90 / 90+) | `DONE` | `open_items.dart`, `reports_screen.dart`. Buckets by days past due: not due, 1–30, 31–60, 61–90, 90+ (`step1d…`) |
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
| Privacy mode (blur/hide amounts until tapped) | `DONE` | Eye button in the app bar masks every amount |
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
| 2 | Back-dated edit inside locked period blocked + offered credit/debit note | `PARTIAL` | Blocking is tested. The credit/debit note offer needs credit notes (Phase 3) |
| 3 | Advance payment arriving before invoice auto-applied when invoice created | `MISSING` | Phase 3 |
| 4 | Bounced cheque flips previously paid invoice back to unpaid/partly paid | `MISSING` | Phase 3 |
| 5 | Partial return on a partly paid invoice | `MISSING` | Phase 3 |
| 6 | Duplicate phone numbers, number change, merging parties keeps history | `MISSING` | Phase 2 |
| 7 | Deleting item with stock movements refused (archive instead) | `MISSING` | Phase 4 |
| 8 | Concurrent open triggers conflict detection & `.smrtlock` lock flow | `DONE` | `step1c_file_safety_test` (conflict, missing file, cannot check, reload/copy/overwrite). Lock marker on desktop; deferred on phones, see 3.4 |
| 9 | Restoring old backup opens as separate file without overwriting newer data | `MISSING` | Phase 6 |
| 10 | Crash mid-save preserves previous file intact (atomic write test) | `DONE` | `step1c_file_safety_test`, on Linux and Windows; includes a phone write cut off half way |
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
  - `32 MiB, t=3, p=1` (**chosen default**): **744 ms** (above the OWASP minimum, no native code needed). The time on a phone has not been measured
  - `64 MiB, t=3, p=1`: **1,383 ms**
- **Large vault benchmark (100k entries + 5k parties):** _Pending Phase 7 verification_
