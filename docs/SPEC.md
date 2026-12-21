# SMRT Ledger — Build Spec v0.2

You are continuing **SMRT Ledger** (`qa-p1/SMRT-LEDG`, Flutter, currently v0.1.0, ~15.6k lines).
This file is the single source of truth for what the app must be. Read all of it before writing code.

---

## 0. What the app is (never drift from this)

- A **khata + full accounting ledger for Indian businesses**, on every platform: Android, iOS, macOS, Windows, Linux, Web.
- **The database is ONE portable file** (`.smrtledg`). You carry the file to any device, unlock it with its password, and continue. Or you create a new one.
- **The file is encrypted by default** and only SMRT Ledger can open it, with the file's password.
- **There are NO accounts.** No sign-in, sign-up, OTP, email login, Google/Apple login, cloud account, or "continue as guest". Never add any. The only lock is the file password (plus an optional device PIN/biometric to re-open a recently unlocked file).
- **GST can be turned ON or OFF** per file (business), and per invoice where it makes sense.
- **Offline-first and serverless.** Nothing requires a backend. A feature that truly needs a server goes in §6 "Not in this app", not half-built.

---

## 1. Keep what already works (do NOT rewrite)

- The `.smrtledg` container idea: encrypted, compressed SQLite blob, authenticated header, fresh nonce per save, key wiped on lock, atomic temp-write + rename. **Upgrade it (§3.3), don't replace it.**
- The SQLite database lives **in memory only** while unlocked (in-memory VFS). Plaintext must never touch disk: no temp `.db`, no `-wal`/`-shm`/`-journal` files, no plaintext cache.
- The vault gate: "New Vault" / "Open .smrtledg" / recent files.
- Existing tests must keep passing (update them only where §3 changes the behavior they check).
- The visual language (PlusJakartaSans / JetBrainsMono, theme). You may polish it, not throw it away.

---

## 2. Workflow — follow in this order

1. **Audit first. No code yet.** Write `docs/AUDIT.md`: every feature in §4 and every fix in §3 marked `DONE` / `PARTIAL` / `MISSING`, with the file(s) where it lives. Then show me the summary counts.
2. **Phase 1 = §3 (foundations).** Until §3 passes, nothing else matters. It changes the schema and the file format, and it's far cheaper to do now, before real data exists.
3. Then **Phases 2 → 7** from §4, in order. After each phase:
   - Every test is green (`flutter test`), plus the new tests for that phase.
   - `flutter analyze` has zero errors.
   - Update `docs/AUDIT.md` and `CHANGELOG.md`.
   - Commit with message `phase N: <summary>`.
4. Never leave a feature half-wired. A visible button that does nothing is a bug. If it's not done, don't show it.
5. Don't rename or reformat unrelated code. Keep diffs focused.
6. At the end, bump the version to `0.2.0`, update the README feature list from the final `AUDIT.md`, and make sure CI builds every platform (§3.8).

---

## 3. Phase 1 — Foundations (must fix first)

### 3.1 Money as integers (CRITICAL)
- Every money column is currently `REAL`. Switch them **all** to `INTEGER` **paise**: balances, amounts, tax, totals, opening balances, credit limits, prices.
- Quantities: `INTEGER` milli-units (scale 3). Rates (GST %, discount %, interest %): `INTEGER` basis points (18% = 1800).
- No `double` anywhere in money math in Dart. Make a `Money` value type (int paise) with add/sub/multiply-by-rate and an explicit rounding mode (round half up, to paise), plus a formatter (₹, lakh/crore).
- GST is computed **per line**, then summed; invoice round-off goes in its own field. Document this in code.
- Migration: on opening a v1 file, convert `REAL` → paise with `round(x * 100)`, verify totals before and after, and refuse to save if they don't match (show an error, keep the original file untouched).

### 3.2 Nothing financial is ever destroyed
- Remove every `ON DELETE CASCADE` that touches financial data. Use `RESTRICT`.
- A **party** with any entry, invoice or non-zero balance can't be hard-deleted. Offer **Archive** instead (hidden from lists, still in reports and history).
- **Editing** an entry or invoice creates a new version. Keep the full history (`entity_versions` table: entity, id, version, JSON snapshot, changed_at, changed_by_profile, reason). Reports use the latest version. The detail screen shows "Edited 2× · view history".
- **Deleting** an entry or invoice is a **soft delete** (`deleted_at`, `deleted_by`, `delete_reason`) into a **Recycle Bin** you can restore from. Hard purge only from the Recycle Bin, with a typed confirmation, and it still leaves an audit row.
- The audit log records every create, update, delete, restore, lock/unlock, password change, export, import and period lock: who (profile), when, what, and old→new values for key fields.
- Once a period is locked (§3.6), entries in it are read-only. Corrections go through a credit/debit note or a reversal dated today.

### 3.3 File format v2 (`.smrtledg`)
- **KDF:** replace PBKDF2-100k with **Argon2id** (well above OWASP's minimum of 19 MiB / t=2 / p=1; target about 64 MiB, t=3, p=1). Store the parameters in the header. Calibrate to about 0.5–1 s on a mid-range Android phone. If pure-Dart Argon2id is far too slow on mobile, use a native implementation (e.g. the Rust `argon2` crate via `flutter_rust_bridge`). Benchmark it and note the result in `docs/AUDIT.md`.
- **Key wrapping:** generate a random 256-bit **data key** that encrypts the payload. The password-derived key only **wraps** the data key. Benefits:
  - Changing the password = re-wrapping 32 bytes. The payload isn't re-encrypted.
  - An optional **Recovery Key** (shown once as 24 words or a long code, printable) wraps the same data key, as a second slot.
- **Header leaks nothing.** Move the business name, app version and timestamps **inside** the encrypted payload. The plaintext header holds only: magic, format version, KDF id + params, salts, nonces, wrapped-key slots, and a random file ID. The open screen shows the name only after unlock, or from the user's local recent-files list (stored on that device, never in the file header).
- **Backward compatible:** v2 still opens v1 files and upgrades them on the next save, after an explicit "Upgrade file format?" prompt that keeps a `.v1.bak` copy.
- Store a **revision counter**, the **last-saved device name** and a **last-saved timestamp** inside the encrypted payload.

### 3.4 "Carry one file" must actually work
v0.1 copies an opened file into the app sandbox on iOS/Android, so edits go to the copy and the user's real file goes stale. Fix this:
- **Desktop (Win/Mac/Linux):** edit the original file in place (atomic write next to it).
- **Android:** open through the Storage Access Framework with a **persistable URI permission** and write back to that same URI.
- **iOS/iPadOS:** open via the document picker with a **security-scoped bookmark**, and write back to the original (Files, iCloud Drive, etc.).
- **Web:** File System Access API where available; otherwise download/upload with a clear "Download updated file" banner after changes.
- If write-back is impossible on some platform or provider, **say so in the UI**, and keep a persistent "Unsaved to original — Export now" banner until it's done.
- **Conflict detection:** remember the file's size + modified time (and the revision after unlock) at open. Before every save, re-check. If the file changed elsewhere, show:
  - "Reload theirs"
  - "Save mine as a copy"
  - "Overwrite (theirs is lost)"
- **Single-writer warning:** while a file is open, write a small encrypted-free lock marker (`<file>.smrtlock`: device name + timestamp, no data). When another device opens it, show "Open on <device> since <time> — open read-only / take over". Stale locks (>12 h) can be cleared.
- Save after every committed action (as now), plus on lock/background/close. Show a status chip: `Saved · 2s ago` / `Saving…` / `Not saved to original`.

### 3.5 Remove hardcoded defaults
- No default state `27` and no default FY `2026-27`. The New Vault wizard asks for state (from GSTIN if given), FY start (April default) and GST on/off. Compute the current FY from today's date.
- Invoice/voucher numbering: separate series per voucher type, **reset per financial year** (configurable), prefix + FY tag (e.g. `INV/26-27/0001`). Numbers are unique, gap-free, and ≤16 characters (GST rule). Cancelled invoices keep their number, marked CANCELLED. They're never reused.

### 3.6 Financial years and period lock
- Multiple FYs in one file. Year-end close carries balances forward.
- **Lock period up to date X** (e.g. after filing GST). Unlocking needs the owner profile + a reason, and it's audit-logged.

### 3.7 Real double-entry underneath
- Add a **chart of accounts** (default Indian template: Capital, Sundry Debtors, Sundry Creditors, Cash, Bank, Sales, Purchases, Duties & Taxes → GST Output/Input CGST/SGST/IGST/Cess, Expenses groups, Fixed Assets, Loans, Suspense, etc.). It's editable, with groups and sub-groups.
- Every voucher (khata entry, invoice, payment, receipt, contra, journal, expense, credit/debit note) posts **balanced journal lines** (`journal_lines`: voucher_id, account_id, party_id?, debit_paise, credit_paise). Enforce Σdebit = Σcredit in the DB layer and in a test.
- Party balances, trial balance, P&L and balance sheet are **derived from journal lines**, never stored as running totals.
- **Simple mode** (khata UI, hides accounting words) and **Accountant mode** (vouchers, ledgers, groups), as a toggle on the same data.

### 3.8 CI
- Add **Linux** and **Windows** builds, plus a **Web** build, to `.github/workflows/release.yml` next to the iOS (unsigned IPA), Android APK and macOS jobs.
- Run `flutter analyze` + `flutter test` as a required job before the builds.

### 3.9 Phase 1 required tests
- Money: 0.1 + 0.2 style cases; GST split on odd amounts (e.g. ₹99.99 at 18% intra-state, where CGST + SGST must equal the total tax exactly); round-off.
- v1 → v2 migration: totals identical, v1 backup kept, wrong password rejected, tampered byte rejected (GCM).
- Password change doesn't re-encrypt the payload, and the old password fails afterwards. The recovery key unlocks.
- Deleting a party with entries is refused. A soft-deleted entry is excluded from balances, and restoring it brings it back. An edit keeps version history.
- Trial balance is balanced after a randomized batch of 1,000 mixed vouchers (property-style test).
- Conflict detection triggers when the file changes on disk between open and save.
- Invoice numbering: FY reset, no gaps, no reuse after cancel, max 16 chars.

---

## 4. Features (Phases 2–7)

Legend: everything listed is **in scope**. `(PIN)` = works via local profiles inside the file. `(offline)` = must work with no internet.

### Phase 2 — Core khata, parties, collections

**Onboarding / vault**
- [ ] New Vault wizard: business name, owner, phone, address, state, GSTIN (auto-fills state + PAN), PAN, Udyam, logo, signature, UPI ID, bank details, FY start, GST on/off, business type (sets defaults: kirana, wholesale, services, manufacturing, freelancer)
- [ ] Open vault, recent files (stored on the device only), forget-from-recents, reveal file location
- [ ] Sample/demo vault that is clearly labelled and can be deleted
- [ ] Import parties from phone contacts (mobile)
- [ ] One file = one business. Multiple businesses = multiple files, with a quick switcher across recent files
- [ ] Optional branches/locations inside a file

**Profiles & permissions (PIN)**
- [ ] Owner profile is created with the file. The owner can add staff profiles, each with its own PIN
- [ ] Roles: Owner, Partner, Accountant, Staff, Read-only, Custom
- [ ] Permissions: view/create/edit/delete, see balances, see profit, export, change settings, restrict to certain parties/branches/voucher types
- [ ] Every action is stamped with the profile in the audit log
- [ ] Make it explicit in the UI that profiles control *who does what on a shared device*. Anyone holding the file password can still open the file

**Parties**
- [ ] Customer / Supplier / Both (netting between the two sides)
- [ ] Name, multiple phones, email, billing + shipping address, GSTIN (validated, state auto-detected), PAN, photo, notes
- [ ] Groups, tags, area/route, category
- [ ] Opening balance (receivable or payable) with as-of date
- [ ] Credit limit (warn or block, configurable) and default payment terms (credit days)
- [ ] Party-level discount / price list
- [ ] Merge duplicate parties (moves all history, audit-logged)
- [ ] Archive (never hard delete when history exists)
- [ ] Payment behaviour score (on-time %, average delay)

**Khata ledger**
- [ ] One-tap **You Gave / You Got**, with amount, date, note, bill photo and voice note
- [ ] Chat-style timeline view **and** table view, with running balance
- [ ] Back-dated entries (blocked inside locked periods)
- [ ] Due date per entry
- [ ] Split payment modes (part cash, part UPI)
- [ ] Interest on overdue balances (simple/compound, rate, grace days), as an explicit posted entry, never silently applied
- [ ] Bad-debt write-off, settle/close account
- [ ] Recurring khata (e.g. daily milk), quantity-based khata (litres/kg × rate)
- [ ] Entry templates for frequent amounts
- [ ] Edit history and recycle bin (§3.2) visible from the entry

**Reminders & collections (offline)**
- [ ] Reminder via **WhatsApp / SMS / email share intents** (`wa.me` / `sms:` / `mailto:` with prefilled text). No server and no automated sending
- [ ] Message templates in English, Hindi and Hinglish (more later), with placeholders (name, balance, due date, UPI link)
- [ ] Attach the party statement as PDF/image
- [ ] UPI deep link + QR in every reminder (`upi://pay?pa=…&pn=…&am=…&tn=…`)
- [ ] Local notifications on due dates (on device)
- [ ] "Collect today" list sorted by amount/overdue days; area/route grouping for field collection
- [ ] Promise-to-pay with follow-up date; call/visit log per party; "do not remind" flag

### Phase 3 — Billing, payments & GST

**Payments**
- [ ] Modes: cash, UPI, bank transfer, cheque, card, wallet, custom
- [ ] Partial payments, advances, overpayments; one receipt applied across several invoices (manual + auto oldest-first)
- [ ] Cheque register: post-dated → deposited → cleared/bounced. A bounce reverses the receipt automatically and can add a charge
- [ ] Refunds; cash discount for early payment
- [ ] Payment receipts (PDF) with share
- [ ] Business UPI QR printed on invoices and statements

**Documents**
- [ ] Sales invoice, estimate/quotation, proforma, sales order, delivery challan, purchase bill, purchase order, credit note, debit note, sales return, purchase return, payment/receipt vouchers
- [ ] Convert quote → order → challan → invoice (keeping links between them)
- [ ] Bill of supply (exempt or composition), export invoice (LUT, zero-rated)
- [ ] Line items: item, HSN/SAC, qty, unit, rate, discount (% or flat), GST rate, cess; invoice-level discount; extra charges (shipping/packing) with their own tax; round-off
- [ ] Tax-inclusive or exclusive pricing per invoice
- [ ] Amount in words (Indian lakh/crore style)
- [ ] Status: draft, sent, partly paid, paid, overdue, cancelled (a cancelled invoice keeps its number)
- [ ] Recurring invoices; duplicate invoice
- [ ] Transport details (vehicle no., LR no., transporter)
- [ ] Templates: thermal 58/80 mm, A4, A5, letterhead; custom fields, terms, logo, signature/stamp; template preview
- [ ] Share as PDF via WhatsApp/email/system share; print (system print + thermal)

**GST (when GST is ON)**
- [ ] Place of supply → CGST+SGST or IGST automatically (UTGST for UTs); cess
- [ ] Reverse charge; composition scheme mode (bill of supply, no tax collected)
- [ ] ITC tracking: eligible / ineligible / blocked
- [ ] Reports/exports: GSTR-1 (B2B, B2C large/small, CDNR, HSN summary, docs issued), GSTR-3B summary, purchase register for GSTR-2B matching (import the 2B JSON/Excel and reconcile), CMP-08/GSTR-4 data for composition dealers
- [ ] Export GSTR-1 as portal-compatible JSON + Excel
- [ ] E-invoice / e-way bill: **store the fields** (IRN, ack no., e-way bill no., QR string) and print them. Generating them needs a GSP API, so that's in §6
- [ ] TDS/TCS fields on vouchers + summary report
- [ ] GST rates come from versioned config with effective dates. Never hardcode them, and never rewrite old invoices when rates change
- [ ] When GST is OFF: hide every GST field, report and column. Switching ON later starts GST from a chosen date

### Phase 4 — Items & inventory
- [ ] Items: name, SKU, barcode, HSN, unit, purchase/sale/MRP price, GST rate, images, category
- [ ] Variants (size/colour); multiple units with conversion (box = 12 pcs)
- [ ] Stock in/out, adjustments with a reason; negative stock allowed or blocked (setting)
- [ ] Low-stock alerts, reorder level
- [ ] Multiple godowns + transfers
- [ ] Batch & expiry; serial/IMEI tracking
- [ ] Valuation: FIFO and weighted average
- [ ] Bill of materials / assembly
- [ ] Price lists (retail, wholesale, per party)
- [ ] Barcode scan (camera on mobile, USB/Bluetooth scanner on desktop); generate and print barcode labels
- [ ] Physical stock count mode
- [ ] Reports: stock summary, stock ledger, valuation, dead stock, fast movers, item-wise profit
- [ ] Bulk import/edit of items (CSV/Excel)
- [ ] **POS screen:** product grid, quick search, hold/resume bills, keyboard-only billing on desktop, thermal print, day open/close with cash count by denomination

### Phase 5 — Accounting, banking, expenses, reports

**Accounting** (on top of §3.7)
- [ ] Journal, contra, payment and receipt vouchers in Accountant mode
- [ ] Cost centres / projects
- [ ] Depreciation on fixed assets (WDV and SLM) + fixed asset register
- [ ] Capital, drawings, partner accounts; provisions; suspense account
- [ ] Loans given/taken with EMI schedule and interest split
- [ ] Prepaid/accrued entries
- [ ] Multi-currency (exchange rate per voucher, forex gain/loss) is optional, behind a setting

**Banking**
- [ ] Multiple bank accounts, cash-in-hand, wallets, petty cash
- [ ] Import bank statements (CSV/Excel first, PDF later)
- [ ] Reconciliation screen: matched / unmatched / suggested, with auto-match rules (amount + date window + reference/UTR)
- [ ] Bank charges and interest entries; overdraft/CC limit tracking

**Expenses & purchases**
- [ ] Expense categories/sub-categories; recurring expenses (rent, subscriptions)
- [ ] Bill photo attachment; OCR to prefill (on-device where possible, e.g. ML Kit on mobile, otherwise a manual-entry fallback)
- [ ] Payables with due dates; **MSME supplier 45-day payment tracker** (flag Udyam-registered suppliers and warn before the deadline)
- [ ] Expense approval flow (Staff submits, Owner approves) (PIN)

**Reports** (every report filterable by date/party/account/tag/branch, and exportable to PDF/Excel/CSV)
- [ ] Party ledger / statement of account
- [ ] Receivables & payables ageing (0–30 / 31–60 / 61–90 / 90+)
- [ ] Day book, cash book, bank book
- [ ] Trial balance, P&L (period comparison), balance sheet, cash flow
- [ ] Sales/purchase registers; sales by item/party/staff/area/period
- [ ] Expense breakdown, discounts given, cancelled/deleted entries report
- [ ] GST reports (Phase 3)
- [ ] Custom report builder (columns, filters, grouping) + saved presets
- [ ] **Dashboard:** today's sales, collections, expenses, cash in hand; net to collect / net to pay; top debtors; trend charts; cash-flow forecast from due dates; alerts (overdue, low stock, credit-limit breach, GST due dates)

### Phase 6 — Data safety, import/export, security extras
- [ ] **Backups:** automatic encrypted snapshots on every Nth save and daily (keep last N, configurable) in app storage; one-tap "Backup to…" any folder the OS exposes (iCloud Drive, Google Drive via Files/SAF, USB, etc.); restore from a snapshot (opens as a separate file, never overwrites silently)
- [ ] **Export full data** in an open format (encrypted ZIP of CSV + JSON, password chosen at export), so the user is never locked in
- [ ] **Import** from Tally (XML), Vyapar, Khatabook, OkCredit, myBillBook exports, and generic Excel/CSV, through a wizard with field mapping + preview + validation + undo of the whole import
- [ ] Export to Tally XML
- [ ] App lock: re-open a recently unlocked file with device biometrics/PIN (the key is stored in Keychain/Keystore, behind a setting, off by default). Auto-lock timer
- [ ] **Privacy mode:** hide all amounts until tapped (for when someone else is looking at the screen)
- [ ] Change password, view/regenerate recovery key, file info (format version, KDF params, revision, last saved by)
- [ ] Data health check: unbalanced vouchers, orphan rows, negative stock, gaps in numbering, with a fix-up wizard
- [ ] Clear warning at file creation: **lose the password + recovery key = the data is gone. There is no reset.** The user must tick a box to confirm

### Phase 7 — Platform polish, UX, localization
- [ ] Responsive layouts: phone (bottom nav), tablet (rail + two panes), desktop (sidebar + multi-pane + resizable tables)
- [ ] Desktop: keyboard shortcuts for everything, command palette (Ctrl/Cmd+K), Tally-style fast voucher entry, multiple windows if feasible, tray quick-add (optional)
- [ ] Mobile: home-screen widgets (net to collect, quick You Gave/You Got), app shortcuts, share-sheet target to attach bills
- [ ] Global search across parties, invoices, items, notes and **amounts** ("4500")
- [ ] Filters, favourites, recents, deep links to any entry
- [ ] Languages: English, Hindi first; architecture ready for Marathi, Gujarati, Tamil, Telugu, Bengali, Punjabi, Kannada (ARB/intl). Entry in regional scripts
- [ ] Indian number formatting everywhere (1,00,000); date format setting
- [ ] Dark mode, large-text mode, screen-reader labels, high contrast, 48 dp touch targets
- [ ] Custom fields on parties/items/invoices; custom categories/tags; hide unused modules (e.g. inventory off)
- [ ] Empty states, skeleton loaders, undo snackbars, haptics on mobile
- [ ] Printer setup: Bluetooth/USB thermal, A4 system print, label printer
- [ ] Staff & payroll module (attendance, salary structures, advances, PF/ESI/PT fields, payslips, staff ledger) behind a module toggle

---

## 5. Edge cases — each one needs a test

- [ ] Rounding: per-line GST vs invoice total. One rule, documented, tested with awkward amounts
- [ ] A back-dated edit inside a locked period is blocked; the user is offered a credit/debit note
- [ ] A payment that arrives before its invoice (advance) is applied when the invoice is created
- [ ] A bounced cheque after the invoice was marked paid flips the invoice back to unpaid/partly paid
- [ ] A partial return on a partly paid invoice
- [ ] Two parties with the same phone number; a party changes their number; merging parties keeps history
- [ ] Deleting an item with stock movements is refused (archive instead)
- [ ] The same file opened on two devices triggers the conflict and lock flows (§3.4)
- [ ] Restoring an old backup opens as a separate file and never silently replaces newer data
- [ ] A crash mid-save leaves the previous file intact (atomic write test)
- [ ] Double-tapping Save creates one entry, not two (idempotent commit)
- [ ] The device clock is wrong or changed: ordering uses entry date + an internal sequence, not wall clock
- [ ] A GST rate change with an effective date never alters older invoices
- [ ] Switching GST OFF → ON mid-year; switching the FY start month on a file that already has data (blocked or migrated with a warning)
- [ ] Very large file: 100k entries + 5k parties must open, search and scroll smoothly on a mid-range Android phone. Measure unlock + load time and record it in `docs/AUDIT.md`
- [ ] Wrong password, truncated file, random file renamed to `.smrtledg`, and a file from a newer app version each give a clear message and never crash

---

## 6. Not in this app (needs a server). Don't build, don't fake

- User accounts, sign-in, cloud sync service (carrying the file replaces it)
- Online customer/supplier portal; a two-way ledger shared between two businesses
- Payment-gateway links and webhook auto-matching (UPI deep links + QR are in scope)
- Automated WhatsApp Business API / bulk SMS sending (share intents are in scope)
- Direct GST filing via a GSP, live IRN / e-way bill generation (storing and printing the fields is in scope)
- Account Aggregator bank feeds
- Public REST API/webhooks
- AI features that need a cloud model (on-device ones can come later)

If any of these comes up, add it to `docs/LATER.md` and move on.

---

## 7. Definition of done for v0.2.0

- Every item in §3 passes its tests.
- `docs/AUDIT.md` shows §4 and §5 items as DONE, or explicitly deferred with a reason (no silent gaps).
- `flutter analyze` is clean and `flutter test` is green in CI.
- CI produces: unsigned iOS `.ipa`, Android `.apk` (+ `.aab`), macOS `.zip`, Windows `.zip`/installer, Linux bundle (`.tar.gz`, AppImage if feasible), Web build.
- The README lists the real feature set, generated from the final audit, plus the file format spec (§3.3) and the "lose the password = lose the data" warning.
- Finish with a short report: what changed, what was deferred and why, the measured unlock/load times, and any risks you see.
