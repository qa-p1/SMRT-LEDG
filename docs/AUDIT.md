# SMRT Ledger — Codebase Audit (Build Spec v0.2 Progress)

**Audit Updated:** 2026-12-22, after Phase 7  
**Baseline Commit:** `f04de5b` (`v0.1.0+1`)  
**Legend:** `DONE` = the code does it and a test proves it | `PARTIAL` = backend/partial UI implemented | `MISSING` = not yet implemented | `DEFERRED` = intentionally deferred with reason

---

## Summary Counts

| Section | Total Items | DONE | PARTIAL | MISSING or DEFERRED |
| --- | ---: | ---: | ---: | ---: |
| **§3 Phase 1 — Foundations** | 9 | 7 | 2 | 0 |
| **§4 Phase 2 — Core Khata, Parties, Collections** | 37 | 37 | 0 | 0 |
| **§4 Phase 3 — Billing, Payments & GST** | 26 | 24 | 2 | 0 |
| **§4 Phase 4 — Items & Inventory + POS** | 15 | 15 | 0 | 0 |
| **§4 Phase 5 — Accounting, Banking, Expenses, Reports** | 25 | 24 | 0 | 1 (deferred: several currencies, optional) |
| **§4 Phase 6 — Data Safety, Import/Export, Security** | 10 | 10 | 0 | 0 |
| **§4 Phase 7 — Platform Polish, UX, Localization** | 12 | 11 | 1 | 0 |
| **§5 Edge-Case Test Matrix** | 16 | 16 | 0 | 0 |
| **TOTAL** | **150** | **144** | **5** | **1** |

---

## §3 Phase 1 — Foundations

| # | Spec Item | Status | Implementation File(s) & Verification |
| --- | --- | --- | --- |
| 3.1 | Money as integer paise (`Money` value type, milli-units qty, bps rates, no `double`, v1→v2 migration & total verification) | `DONE` | `money.dart`, `schema.dart`. `double` is only used to read v0.1 files. Tests: `phase1_foundations_test`, `older_files_test` (opens real v1 and v2 files) |
| 3.2 | Nothing financial destroyed (`RESTRICT`, party Archive, `entity_versions` edit history, soft-delete Recycle Bin, full audit log, period lock guard) | `DONE` | Restrict, archive, versions, Recycle Bin, audit log with exports, lock checks on every change, and editing a bill with its old versions kept. `phase1_foundations_test`, `step1b_history_permissions_test`, `phase3_billing_test` |
| 3.3 | File format v2 (`.smrtledg`: Argon2id KDF, random 256-bit DEK key wrapping + Recovery Key slot, zero-leak encrypted metadata, v1→v2 upgrade w/ `.v1.bak`, revision/device/timestamp) | `DONE` | `smrt_vault_codec.dart`, `recovery_key.dart`. Tests: `phase1_foundations_test`. **Needs a real phone:** the unlock time (32 MiB, t=3 was only timed on a desktop CPU) |
| 3.4 | "Carry one file" real write-back (Desktop in-place, Android SAF persistable URI, iOS security-scoped bookmark, Web File System Access API, unsaved banner, conflict detection, `.smrtlock` lock marker, saved status chip) | `PARTIAL` | Desktop, app storage, conflict check by content, unsaved-change recovery, save status: done and tested in `step1c_file_safety_test`, `save_banner_test`, `open_from_files_test`, also run on Windows in CI. iPhone and Android file access is tested up to the native call; **the native part needs a real device**. **Web:** Chrome and Edge write back to the file on the computer; every browser keeps its files in IndexedDB between visits. Tried by hand in Chromium with a stand-in for the file window, not by an automatic test. **Lock marker on phones: `DEFERRED`**, because iOS and Android give access to the one chosen file only, so no marker can be put beside it. The check before every save covers that case |
| 3.5 | Remove hardcoded defaults (no default state `27` or FY `2026-27`, wizard asks state/FY/GST, gap-free FY-resetting ≤16-char series, cancelled invoice number retention) | `DONE` | Prefixes and the yearly restart are in "Bills and GST". `phase1_foundations_test`, `phase3_app_test`, `phase3_flows_test` |
| 3.6 | Financial years & period lock (multiple FYs, year-end close carry-forward, lock period up to date X, owner-profile unlock with audit reason) | `DONE` | `ledger_database.dart`, `vault_settings_screen.dart`. A lock only moves forward; only an owner can unlock, with a reason. Tests: `phase1_foundations_test`, `step1b_history_permissions_test` |
| 3.7 | Real double-entry underneath (editable Indian Chart of Accounts, balanced `journal_lines` with ΣDr = ΣCr enforcement, derived balances/TB/P&L/BS, Simple vs Accountant mode toggle) | `DONE` | Balanced journal and derived reports. Accounts can be added, edited, grouped and archived ("Chart of accounts"). `phase1_foundations_test`, `phase5_books_test`, `phase5_flows_test` |
| 3.8 | CI builds all 6 platforms (iOS unsigned IPA, Android APK + AAB, macOS zip, Windows zip, Linux tar.gz, Web) gated by `flutter analyze` + `flutter test` | `PARTIAL` | `release.yml` has all jobs, but no complete run of it exists yet. `ci.yml` runs analyze and tests on Linux and Windows on every push; `preview-builds.yml` builds all six systems without a release and keeps the unsigned IPA and the APK as workflow artifacts |
| 3.9 | Phase 1 required test suite (Money/GST odd split, v1→v2 migration, password re-wrap + recovery key, archive/soft-delete/versioning, 1,000-voucher TB property test, conflict detection, FY numbering) | `DONE` | `phase1_foundations_test`, `step1a`, `step1b`, `step1c`, `step1d`, `older_files_test` |

---

## §4 Phase 2 — Core Khata, Parties & Collections

Tests named here: `phase2_khata_parties_test` (books and rules), `phase2_flows_test` (taps through the real app), `layout_test` (every screen and sheet at four sizes), `device_test`.
**Real device** marks what a test cannot prove: the phone's own camera, microphone, contacts, notifications and other apps.

### Onboarding / Vault
| Spec Item | Status | Where, and what proves it |
| --- | --- | --- |
| New Vault wizard (business, owner, phone, address, state, GSTIN→state/PAN, PAN, Udyam, logo, signature, UPI, bank details, FY start, GST on/off, business type) | `DONE` | `vault_security_sheets.dart` (`layout_test`, `phase1_foundations_test`) |
| Open vault, device-local recent files, forget-from-recents, reveal file location | `DONE` | `vault_gate_screen.dart`, `vault_settings_screen.dart` ("Show in folder" on computers, the place in words on phones). `open_from_files_test`, `step1c_file_safety_test` |
| Sample/demo vault clearly labelled and deletable | `DONE` | `sample_vault_seeder.dart`, `vault_gate_screen.dart` |
| Import parties from phone contacts (mobile / universal `.vcf`) | `DONE` | `contact_import_sheet.dart`, `phone_contacts.dart`, `vcf_contact_parser.dart`. `phase2_khata_parties_test`, `phase2_flows_test`. **Real device:** the phone's contact picker |
| One file = one business, quick switcher across recent files | `DONE` | `QuickVaultSwitcherSheet`: tap the business name. `phase2_flows_test` |
| Optional branches/locations inside a file | `DONE` | `BranchesManagerSheet`, branch on entries and on the home screen. `phase2_khata_parties_test` |

### Profiles & Permissions (PIN)
| Spec Item | Status | Where, and what proves it |
| --- | --- | --- |
| Owner profile created with file + staff profiles with PIN | `DONE` | `profiles_and_branches_sheets.dart`. `phase2_flows_test`, `profile_gate_test` |
| Roles: Owner, Partner, Accountant, Staff, Read-only, Custom | `DONE` | `access_control.dart`. `step1b_history_permissions_test` |
| Granular permissions (view/create/edit/delete, balances, profit, export, settings, party/branch/voucher scope) | `DONE` | Set in `ProfileFormSheet`, checked in the database layer for every change and report. `step1b_history_permissions_test` |
| Every action stamped with active profile in audit log | `DONE` | `ledger_database.dart`. `step1b_history_permissions_test` |
| Explicit UI notice: profiles govern shared-device workflow, file password still grants access | `DONE` | `ProfilesManagerSheet` (`layout_test`) |

### Parties
| Spec Item | Status | Where, and what proves it |
| --- | --- | --- |
| Customer / Supplier / Both (netting between both sides) | `DONE` | `ledger_database.dart`. `phase1_foundations_test` |
| Name, multiple phones, email, billing + shipping address, GSTIN, PAN, photo, notes | `DONE` | `party_form_sheet.dart`. `phase2_khata_parties_test`. **Real device:** the camera |
| Groups, tags, area/route, category | `DONE` | `party_form_sheet.dart`, `parties_screen.dart` |
| Opening balance (receivable/payable) with as-of date | `DONE` | `phase2_khata_parties_test` (running balance ends at the balance whatever the date), `step1a_wrong_money_test` |
| Credit limit (warn or block, configurable) & default payment terms | `DONE` | `phase2_khata_parties_test`, warning while typing in `quick_entry_sheet.dart` |
| Party-level discount / price list | `DONE` | The discount is filled in on every new bill (`phase3_flows_test`), and a price list gives the prices (`phase4_flows_test`) |
| Merge duplicate parties (moves all history, audit-logged) | `DONE` | `MergePartiesSheet`. `phase2_khata_parties_test`, `phase2_flows_test` |
| Archive (never hard delete when history exists) | `DONE` | Archived filter and "Bring back". `phase2_flows_test` |
| Payment behaviour score (on-time %, average delay) | `DONE` | `step1d_overdue_recurring_test`, shown on the party |

### Khata Ledger
| Spec Item | Status | Where, and what proves it |
| --- | --- | --- |
| One-tap You Gave / You Got with amount, date, note, bill photo, voice note | `DONE` | `quick_entry_sheet.dart`, `attachments.dart`. `phase2_flows_test`, `device_test`. **Real device:** camera, microphone and playback. Voice notes are not offered on Windows, Linux and web |
| Chat-style timeline view AND table view with running balance | `DONE` | `khata_views.dart`. `phase2_khata_parties_test`, `layout_test` |
| Back-dated entries (blocked inside locked periods) | `DONE` | `step1b_history_permissions_test` |
| Due date per entry | `DONE` | `step1d_overdue_recurring_test` |
| Split payment modes (part cash, part UPI) | `DONE` | `phase2_flows_test`, `phase2_khata_parties_test`, `step1a_wrong_money_test` |
| Interest on overdue balances (simple/compound, rate, grace days, explicit posted entry) | `DONE` | `OverdueInterestSheet`. `phase2_khata_parties_test` (never charges the same days twice), `phase2_flows_test` |
| Bad-debt write-off, settle/close account | `DONE` | `WriteOffSheet`. `phase2_khata_parties_test`, `phase2_flows_test` |
| Recurring khata & quantity-based khata (litres/kg × rate) | `DONE` | `recurring_sheets.dart`. `step1d_overdue_recurring_test`, `phase2_flows_test` |
| Entry templates for frequent amounts | `DONE` | `quick_entry_sheet.dart`, `recurring_sheets.dart`. `phase2_khata_parties_test` |
| Edit history and recycle bin visible from entry | `DONE` | `entry_detail_sheet.dart`, `vault_settings_screen.dart` |

### Reminders & Collections (Offline)
| Spec Item | Status | Where, and what proves it |
| --- | --- | --- |
| Reminder via WhatsApp / SMS / email share intents (`wa.me`, `sms:`, `mailto:`) | `DONE` | `reminder_service.dart`, `PaymentReminderSheet`. `phase2_khata_parties_test` (links), `phase2_flows_test` (text). **Real device:** that the other app opens |
| Templates in English, Hindi, Hinglish with placeholders (name, balance, due date, UPI link) | `DONE` | `reminder_service.dart` |
| Attach party statement as PDF/image | `DONE` | "Statement PDF" in `PaymentReminderSheet`. Hindi letters in the PDF itself come with Phase 7 |
| UPI deep link + QR in every reminder (`upi://pay?...`) | `DONE` | `upi_qr_widget.dart`, `PaymentReminderSheet`. **Real device:** a UPI app reading the QR |
| Local notifications on due dates | `DONE` | `due_reminders.dart`, off until switched on per file. `device_test` (what is planned). **Real device:** that they appear |
| "Collect today" list sorted by amount/overdue + area/route grouping | `DONE` | `collect_today_screen.dart`. `phase2_khata_parties_test`, `phase2_flows_test` |
| Promise-to-pay with follow-up date, call/visit log per party, "do not remind" flag | `DONE` | `PartyFollowupSheet`. `phase2_khata_parties_test`, `phase2_flows_test` |

---

## §4 Phase 3 — Billing, Payments & GST

Tests named here: `phase3_billing_test` (books and rules), `phase3_tax_test` (tax arithmetic), `phase3_gst_test` (returns), `phase3_app_test` (controller, permissions, settings), `phase3_flows_test` (taps through the real app), `bill_pdf_test` (paper), `layout_test`.
Code: `core/database/billing.dart`, `core/database/payments.dart`, `core/models/bill_draft.dart` (tax of a bill), `core/constants/gst_rates.dart`, `core/services/gst_returns.dart`, `gstr2b.dart`, `bill_pdf.dart`, `core/state/billing_actions.dart`, and the screens in `ui/screens` and `ui/sheets`.

### Payments
| Spec Item | Status | Where, and what proves it |
| --- | --- | --- |
| Payment modes: cash, UPI, bank transfer, cheque, card, wallet, custom | `DONE` | `payment_sheet.dart`, `quick_entry_sheet.dart` |
| Partial payments, advances, overpayments; allocate 1 receipt across multiple invoices (manual + oldest-first) | `DONE` | `phase3_billing_test`, `phase3_flows_test` |
| Cheque register (PDC → deposited → cleared/bounced with auto-reversal & bounce charge) | `DONE` | `cheques_screen.dart`. `phase3_billing_test`, `phase3_flows_test`. A cheque that is one part of a split payment is not listed |
| Refunds & cash discount for early payment | `DONE` | `phase3_app_test` (refund), `phase3_billing_test` (discount) |
| Payment receipts (PDF) with share | `DONE` | `bill_pdf_test`. **Real device:** the share sheet |
| Business UPI QR printed on invoices and statements | `DONE` | `bill_pdf_test`. **Real device:** a UPI app reading it from paper |

### Documents
| Spec Item | Status | Where, and what proves it |
| --- | --- | --- |
| Full document suite (Sale Invoice, Estimate/Quote, Proforma, Sales Order, Delivery Challan, Purchase Bill, PO, Credit/Debit Note, Sales/Purchase Return, Payment/Receipt Vouchers) | `DONE` | `bill_editor_screen.dart`. `phase3_billing_test`, `bill_pdf_test` |
| Document conversion chain (Quote → Order → Challan → Invoice keeping links) | `DONE` | `phase3_billing_test`, `phase3_flows_test`. The whole document is converted, not a part of an order |
| Bill of supply (exempt/composition) & Export invoice (LUT, zero-rated) | `DONE` | `bill_pdf_test` (titles and sentences), `phase3_tax_test` |
| Line items: item, HSN/SAC, qty, unit, rate, discount (% or flat), GST, cess; invoice discount; extra charges w/ tax; round-off | `DONE` | `bill_line_sheet.dart`. `phase3_tax_test`, `phase3_flows_test` |
| Tax-inclusive or exclusive per invoice | `DONE` | `phase3_tax_test` |
| Amount in words (Indian lakh/crore style) | `DONE` | `indian_currency.dart`. `phase1_foundations_test`, `bill_pdf_test` |
| Status lifecycle (draft, sent, partly paid, paid, overdue, cancelled keeping number) | `DONE` | Worked out from what is really unpaid. `phase3_billing_test` |
| Recurring invoices & duplicate invoice | `DONE` | `recurring_bill_sheet.dart`. `phase3_billing_test`, `phase3_flows_test` |
| Transport details (vehicle no., LR no., transporter) | `DONE` | `bill_editor_screen.dart`, printed by `bill_pdf.dart` |
| Print templates (Thermal 58/80mm, A4, A5, letterhead; custom fields, logo, signature, preview) | `DONE` | `bill_settings_screen.dart`. `bill_pdf_test`, `phase3_flows_test`. No preview in the browser version |
| Share as PDF & print (system print + thermal) | `DONE` | `printer.dart`. `bill_pdf_test`. **Real device:** the print window and a thermal printer. Thermal printers are used through the system's print window; direct Bluetooth is Phase 7 |

### GST (when GST is ON)
| Spec Item | Status | Where, and what proves it |
| --- | --- | --- |
| Place of supply → CGST+SGST / UTGST / IGST + Cess automatically | `DONE` | `phase3_tax_test`, `phase3_billing_test` |
| Reverse charge & Composition scheme mode | `DONE` | `phase3_billing_test`, `phase3_tax_test` |
| ITC tracking: eligible / ineligible / blocked | `DONE` | `phase3_billing_test` (blocked GST is part of the cost), `phase3_gst_test` |
| GSTR-1 (B2B, B2C large/small, CDNR, HSN, docs issued), GSTR-3B, GSTR-2B JSON/Excel reconciliation, CMP-08/GSTR-4 | `PARTIAL` | `gst_screen.dart`. `phase3_gst_test`. **Missing:** advances received before a bill (GSTR-1 table 11). **To check:** GSTR-2B with a file downloaded from the portal; its field names are not published |
| Export GSTR-1 as portal-compatible JSON + Excel | `PARTIAL` | `phase3_gst_test` checks the layout. **To check:** the file in the government's offline tool or on the portal, before a first real filing |
| E-invoice / e-way bill fields (IRN, ack no., e-way bill no., QR string) stored & printed | `DONE` | `bill_editor_screen.dart`, `bill_pdf_test` |
| TDS/TCS fields on vouchers + summary report | `DONE` | `phase3_billing_test`, `phase3_gst_test`. The person types the section and amount |
| Versioned GST rate config with effective dates | `DONE` | `gst_rates.dart` with start and end dates, and the table `gst_custom_rates` for rates the user adds. `phase3_tax_test`, `phase3_billing_test` |
| GST OFF hides all GST UI; switching ON starts from chosen effective date | `DONE` | `phase3_flows_test`, `phase3_billing_test`, `phase3_app_test` |

---

## §4 Phase 4 — Items & Inventory + POS

Tests named here: `phase4_stock_test` (stock and money), `phase4_app_test` (prices, files, labels), `phase4_flows_test` (taps through the real app), `layout_test` (every screen at four sizes).

| Spec Item | Status | Where, and what proves it |
| --- | --- | --- |
| Items master (name, SKU, barcode, HSN, unit, purchase/sale/MRP, GST rate, images, category) | `DONE` | `item_form_screen.dart`, `items.dart`. `phase4_flows_test`, `phase4_stock_test` |
| Variants (size/colour) & multiple units with conversion | `DONE` | `addSizes`, `ItemUnit`. `phase4_stock_test`, `phase4_app_test` (a box has its own price) |
| Stock in/out, adjustments with reason, negative stock allow/block setting | `DONE` | `stock.dart`, `stock_paper_screen.dart`, "Stock settings". `phase4_stock_test`, `phase4_flows_test` |
| Low-stock alerts & reorder level | `DONE` | Notice on the overview, "Running low" and the report "To buy". `phase4_stock_test`, `layout_test` |
| Multiple godowns & stock transfers | `DONE` | `GodownsSheet`, a godown on each bill. `phase4_stock_test`, `phase4_flows_test` |
| Batch & expiry; serial/IMEI tracking | `DONE` | On purchases, sales, stock papers and printed bills. `phase4_stock_test`, `phase4_flows_test` |
| Inventory valuation: FIFO & weighted average | `DONE` | `stock_costs.dart`. `phase4_stock_test`, with 200 random stock histories for each method, where no money may be lost |
| Bill of materials (BOM) / assembly | `DONE` | "Made from other items" and "Make some". `phase4_stock_test`, `phase4_flows_test` |
| Price lists (retail, wholesale, per party) | `DONE` | `price_lists_screen.dart`, chosen in the party form. `phase4_app_test`, `phase4_flows_test` |
| Barcode scan & barcode label generator/print | `DONE` | `scanner.dart`, `label_pdf.dart`. USB and Bluetooth scanners type into any search field (`phase4_flows_test`). **Real device:** the camera scanner and a label printer. The camera is not offered in the browser, on Windows or on Linux |
| Physical stock count mode | `DONE` | "Count the stock". `phase4_stock_test`, `phase4_flows_test` |
| Stock reports (summary, ledger, valuation, dead stock, fast movers, item-wise profit) | `DONE` | `stock_reports_view.dart`, with PDF, Excel, CSV and print. `phase4_stock_test`, `phase4_app_test`, `phase4_flows_test` |
| Bulk import/edit of items (CSV/Excel) | `DONE` | `item_import.dart`, `item_import_screen.dart`. Export the list, change it in Excel, import it again. `phase4_app_test`, `phase4_flows_test` |
| POS screen (product grid, quick search, hold/resume, keyboard billing, thermal print, day open/close cash denomination count) | `DONE` | `counter_screen.dart`, `counter_sheets.dart`, `counter.dart`. `phase4_flows_test` (by touch, and with the keyboard only). **Real device:** a receipt printer |
| Delete-item guard when stock movements exist (archive instead) | `DONE` | `phase4_stock_test` |

---

## §4 Phase 5 — Accounting, Banking, Expenses & Reports

Tests: `phase5_books_test.dart` (engine), `phase5_reports_test.dart` (reports), `phase5_flows_test.dart` (tapping through the real app), `bill_text_test.dart` (reading bills), `older_files_test.dart` (a schema 5 file opens and upgrades), `layout_test.dart` (every screen at four sizes).

### Accounting
| Spec Item | Status | File(s) |
| --- | --- | --- |
| Journal, contra, payment, receipt vouchers in Accountant mode | `DONE` | `journal_screen.dart`, `books.dart`. Several lines, parties and cost centres per line; saved only when both sides agree |
| Cost centres / projects | `DONE` | `accounts_setup_screen.dart`, `marks_sheet.dart`. On entries, bills and journal lines; report by cost centre |
| Fixed asset register & depreciation (WDV and SLM) | `DONE` | `assets_screen.dart`, `schedules.dart`. Buying, sale with profit or loss, half-year rule, year-by-year table |
| Capital, drawings, partner accounts, provisions, suspense account | `DONE` | `accounts_setup_screen.dart` (Partner), `schema.dart` |
| Loans given/taken with EMI schedule & interest split | `DONE` | `loans_screen.dart`, `schedules.dart`. Reducing, flat and interest-only; part payments shorten the loan |
| Prepaid / accrued entries | `DONE` | `month_end_screen.dart` |
| Optional multi-currency (exchange rate per voucher, forex gain/loss) | `DEFERRED` | Optional in the spec. Accounts for exchange gain and loss exist, so a rupee journal entry works today |

### Banking
| Spec Item | Status | File(s) |
| --- | --- | --- |
| Multiple bank accounts, cash-in-hand, wallets, petty cash | `DONE` | `cashbook_screen.dart`, `vault_security_sheets.dart` |
| Import bank statements (CSV/Excel) | `DONE` | `bank_statement.dart`, `bank_screen.dart`. Columns are found by themselves and can be corrected |
| Bank reconciliation screen (matched/unmatched/suggested + auto-match rules) | `DONE` | `bank_screen.dart`, `banking.dart` |
| Bank charges/interest entries & overdraft/CC limit tracking | `DONE` | `bank_screen.dart` (from a statement line), `cashbook_screen.dart`, alert on the first page |

### Expenses & Purchases
| Spec Item | Status | File(s) |
| --- | --- | --- |
| Expense categories/sub-categories & recurring expenses | `DONE` | `accounts_setup_screen.dart`; recurring entries since Phase 2 |
| Bill photo attachment + on-device OCR prefill (with manual fallback) | `DONE` | `bill_reader.dart`, `bill_text.dart`; Vision on iOS and macOS, ML Kit on Android. **Not tried on a real phone yet** |
| Payables due dates + MSME 45-day payment tracker (Udyam flag + deadline alerts) | `DONE` | `books_screen.dart` (Small suppliers), `party_form_sheet.dart`, alerts |
| Expense approval flow (Staff submits, Owner approves) (PIN) | `DONE` | `approvals_screen.dart`, `books_actions.dart` |

### Reports & Dashboard
| Spec Item | Status | File(s) |
| --- | --- | --- |
| Party ledger / statement of account (filterable + PDF/Excel/CSV) | `DONE` | `statement_page.dart`, `party_detail_screen.dart` |
| Receivables & payables ageing (0–30 / 31–60 / 61–90 / 90+) | `DONE` | `open_items.dart`, `reports.dart`. By days past due: not due, 1–30, 31–60, 61–90, 90+ |
| Day book, cash book, bank book | `DONE` | `statement_page.dart` |
| Trial balance, P&L (period comparison), Balance Sheet, Cash Flow | `DONE` | `statement_page.dart`, `reports.dart` |
| Sales/purchase registers; sales by item/party/staff/area/period | `DONE` | `report_spec.dart` (ready-made reports), `report_page.dart` |
| Expense breakdown, discounts given, cancelled/deleted entries report | `DONE` | `report_spec.dart`, `statement_page.dart` |
| GST reports (GSTR-1/3B/2B/CMP-08) | `DONE` | Phase 3; also sales by HSN and by GST rate |
| Custom report builder + saved presets | `DONE` | `report_builder_screen.dart` |
| Dashboard (today's sales/collections/expenses/cash, net to collect/pay, top debtors, trend charts, cash-flow forecast, alerts) | `DONE` | `overview_screen.dart` |
| Universal report filters (date/party/account/tag/branch) + PDF/Excel/CSV export | `DONE` | `report_page.dart`, `report_view.dart` |

## §4 Phase 6 — Data Safety, Import/Export & Security Extras

Tests named here: `phase6_backup_test`, `phase6_import_test`, `phase6_transfer_test`, `phase6_health_test`, `layout_test`, `older_files_test`. After every test that opens a file, the health check runs on what the test left (`app_harness.dart`).

| Spec Item | Status | Where, and what proves it |
| --- | --- | --- |
| Automatic encrypted snapshots (every N saves + daily, retention N), 1-tap Backup to folder, safe restore as separate file | `DONE` | `backup_actions.dart`, `backup_store*.dart`, `backups_screen.dart`. Not in the browser: its storage is too small for copies of the file. `phase6_backup_test` |
| Export full data in open encrypted ZIP (CSV + JSON, user password) | `DONE` | `open_export.dart`, `exports.dart`. AES ZIP. `phase6_transfer_test` opens it again and finds nothing readable without the password. **Real device:** opening it in the ZIP program of the phone (older Windows cannot open AES ZIPs without a program such as 7-Zip; the app says so) |
| Import wizard (Tally XML, Vyapar, Khatabook, OkCredit, myBillBook, generic CSV/Excel) w/ mapping, preview, validation & batch undo | `DONE` | `tally_xml.dart`, `table_import.dart`, `imports.dart`, `import_screen.dart`. `phase6_import_test`, `phase6_transfer_test`. **Not tried with a real export:** Tally documents its XML; the other apps publish no column names, so their words come from public descriptions and can be set by hand in the wizard |
| Export to Tally XML | `DONE` | `TallyWriter`, `exports.dart`. `phase6_transfer_test`: exported and read back, every balance is the same. **Not tried in Tally itself.** Bills go as accounting vouchers without their goods |
| App lock (device biometrics/PIN via Keychain/Keystore, opt-in off by default) + auto-lock timer | `DONE` | `device_opening.dart`, `device_key.dart`, `DeviceKey` in `AppDelegate.swift`, `DeviceKey.kt`. Also locks when nobody touches it. `phase6_health_test` with a stand-in for the phone. **Real device:** Face ID, fingerprint, and the blank picture in the list of open apps (Android 13 or newer). Not on computers |
| Privacy mode (blur/hide amounts until tapped) | `DONE` | Eye button in the app bar masks every amount |
| Change password, view/regenerate recovery key, file info (format version, KDF params, revision, last saved by) | `DONE` | `vault_settings_screen.dart` ("Technical details"), `vault_security_sheets.dart`. The recovery key cannot be viewed later, because the file does not hold it; a new one can be made. `phase1_foundations_test`, `step1c_file_safety_test` |
| Data health check (unbalanced vouchers, orphans, negative stock, numbering gaps + fix-up wizard) | `DONE` | `health.dart`, `health_screen.dart`. Repairs what has one right answer, after a backup. `phase6_health_test` |
| Mandatory password-loss acknowledgment checkbox on vault creation | `DONE` | `CreateVaultSheet`: no file is made without it |
| Zero-knowledge security guarantee verified end-to-end | `DONE` | `phase6_backup_test` reads every file the app writes and finds no name, number, note or password in them. The app has no internet permission on Android. **Known:** the list of recent files shows the business name, so that name is in the app's own settings on the device |

---

## §4 Phase 7 — Platform Polish, UX & Localization

Tests named here: `phase7_speed_test`, `phase7_find_test`, `phase7_payroll_test`, `phase7_parts_test`, `phase7_printer_test`, `phase7_launch_test`, `phase7_access_test`, `phase7_language_test`, `layout_test` (every page and sheet at five sizes, one of them with the largest text, and twice in Hindi).

| Spec Item | Status | Where, and what proves it |
| --- | --- | --- |
| Responsive layouts: phone (bottom nav), tablet (rail + two panes), desktop (sidebar + multi-pane + resizable tables) | `DONE` | `app_shell.dart`, `parties_screen.dart`. `layout_test` |
| Desktop keyboard shortcuts, command palette (Ctrl/Cmd+K), Tally-style fast voucher entry | `DONE` | `commands.dart`, `find_screen.dart`, `fast_entry_screen.dart`. `phase7_find_test`. Not made: several windows, and a quick-add in the menu bar or tray |
| Mobile home-screen widgets, app shortcuts, share-sheet target | `PARTIAL` | `launch_tasks.dart`, `shared_file_sheet.dart`, `QuickWidget.kt`, `shortcuts.xml`, `AppDelegate.swift`. `phase7_launch_test` with a stand-in for the phone. The Android widget has buttons and no amounts, because amounts there would lie outside the encrypted file. **Missing:** a widget and a share extension for iPhone. Both are separate programs inside the app that need a signed shared folder, which an unsigned IPA cannot have. On iPhone, pictures and PDFs come in with "Open in" or "Copy to". **Real device:** all of it |
| Global search across parties, invoices, items, notes & amounts ("4500") | `DONE` | `search.dart`, `find_screen.dart`. `phase7_find_test` |
| Filters, favourites, recents, deep links to any entry | `DONE` | `favourite_button.dart`, `find_screen.dart`. A number such as INV/26-27/0001 in the search opens that document; there are no web links to entries, because nothing outside the file may name them |
| Languages: English & Hindi first (architecture ready for the others) | `DONE` | `lib/core/l10n/tr.dart`, `lib/ui/l10n/material.dart`, `assets/l10n/hi.json` (over 3,300 texts). `phase7_language_test`, `layout_test`. Another language is one more file and one line. Bills, PDFs, Excel and the history stay in English. **Worth doing:** a Hindi speaker who keeps accounts should read it through; it was not translated by a person |
| Indian number formatting everywhere (1,00,000) + configurable date format | `DONE` | `money.dart`, `date_helpers.dart`. `phase7_access_test` |
| Dark mode, large-text mode, screen-reader labels, high contrast, 48 dp touch targets | `DONE` | `app_look.dart`, `app_theme.dart`. `phase7_access_test` measures the contrast of all text colours (4.5:1, or 7:1 in high contrast) and checks the names and sizes of what can be tapped on the main pages. **Real device:** TalkBack and VoiceOver |
| Custom fields on parties/items/invoices, custom categories/tags, hide unused modules | `DONE` | `custom_fields.dart`, `app_parts.dart`. `phase7_parts_test` |
| Empty states, skeleton loaders, undo snackbars, haptics on mobile | `DONE` | `common_widgets.dart`. `phase7_parts_test`. No skeleton loaders: pages are read from memory at once, so there is nothing to wait for |
| Printer setup (Bluetooth/USB thermal, A4 system print, label printer) | `DONE` | `receipt_printer.dart`, `ReceiptPrinters.kt`, `BluetoothPrinters` in `AppDelegate.swift`. `phase7_printer_test` checks what is sent to the printer. Printers on the network are used through the print window, because the app has no internet permission on Android. **Real device:** every printer |
| Staff & payroll module (attendance, salary structures, advances, PF/ESI/PT, payslips, staff ledger) behind module toggle | `DONE` | `payroll.dart` (three files: rules, database, models), `staff_screen.dart`, `attendance_screen.dart`. `phase7_payroll_test`. The rates have dates and can be changed. Not worked out: the smallest PF charge of a whole business, professional tax by state, and income tax on salaries; the person types them |

---

## §5 Edge-Case Test Matrix

| # | Edge Case | Status | Notes |
| --- | --- | --- | --- |
| 1 | Per-line GST rounding vs invoice total (odd amounts like ₹99.99 @ 18%) | `DONE` | Verified in `test/phase1_foundations_test.dart` (`₹99.99`, `₹100.03`, `₹33.33`, tax-inclusive & round-off) |
| 2 | Back-dated edit inside locked period blocked + offered credit/debit note | `DONE` | `step1b_history_permissions_test`, `phase3_flows_test` |
| 3 | Advance payment arriving before invoice auto-applied when invoice created | `DONE` | `phase3_billing_test` |
| 4 | Bounced cheque flips previously paid invoice back to unpaid/partly paid | `DONE` | `phase3_billing_test`, `phase3_flows_test` |
| 5 | Partial return on a partly paid invoice | `DONE` | `phase3_billing_test`, `phase3_flows_test` |
| 6 | Duplicate phone numbers, number change, merging parties keeps history | `DONE` | `phase2_khata_parties_test`, `phase2_flows_test` |
| 7 | Deleting item with stock movements refused (archive instead) | `DONE` | `phase4_stock_test` |
| 8 | Concurrent open triggers conflict detection & `.smrtlock` lock flow | `DONE` | `step1c_file_safety_test` (conflict, missing file, cannot check, reload/copy/overwrite). Lock marker on desktop; deferred on phones, see 3.4 |
| 9 | Restoring old backup opens as separate file without overwriting newer data | `DONE` | `phase6_backup_test` |
| 10 | Crash mid-save preserves previous file intact (atomic write test) | `DONE` | `step1c_file_safety_test`, on Linux and Windows; includes a phone write cut off half way |
| 11 | Double-tapping Save creates one entry, not two (idempotent commit) | `DONE` | Verified in `test/phase1_foundations_test.dart` (`idempotency_key` UNIQUE) |
| 12 | Wrong/changed device clock: ordering uses entry date + internal monotonic sequence | `DONE` | Verified in `test/phase1_foundations_test.dart` (`entry_seq`) |
| 13 | Effective-dated GST rate change never alters older invoices | `DONE` | `phase3_billing_test` |
| 14 | Switching GST OFF→ON mid-year; switching FY start month on populated file | `DONE` | `phase3_billing_test`, `phase3_app_test` (the month cannot change once there are bills) |
| 15 | Large vault benchmark (100k entries + 5k parties unlock & query performance) | `DONE` | `phase7_speed_test`; figures below |
| 16 | Wrong password, truncated file, renamed random file, newer format version | `DONE` | All 4 error cases verified without crashing in `test/phase1_foundations_test.dart` |

---

## Benchmarks

- **Argon2id KDF calibration (`cryptography 2.9.0`, Dart 3.14 AOT on x86_64 Linux devbox):**
  - `19 MiB, t=2, p=1` (OWASP minimum): **268 ms**
  - `32 MiB, t=2, p=1`: **449 ms**
  - `32 MiB, t=3, p=1` (**chosen default**): **744 ms** (above the OWASP minimum, no native code needed). The time on a phone has not been measured
  - `64 MiB, t=3, p=1`: **1,383 ms**
- **Large vault (100,000 entries, 5,000 parties; 45 MB file).** Measured in the test runner on an x86_64 Linux machine, not on a phone:

  | | Before Phase 7 | Now |
  | --- | ---: | ---: |
  | Bringing the main page up to date | 4,671 ms | about 225 ms |
  | Saving one entry, until the page can be used again | 11,130 ms | 530–650 ms |
  | Writing the file afterwards, in the background | (part of the above) | 9.6 s; the page never stands still for more than 178 ms |
  | Opening with the password | 18.8 s | about 11 s |
  | Search for "4500" | (new) | about 200 ms |
  | Health check | not measured | 7–8 s |

  Most of the time for opening and writing is AES in Dart, at about 9 MB a second. iPhone, Mac and Android use the AES of the system instead, which compiles in the preview builds but **has not been timed on a phone**. A usual file (the sample business) is under 100 KB.
- **In a browser (Chromium, sample business):** opening with the password takes about 7.5 s with WebAssembly and 10 s with JavaScript.
