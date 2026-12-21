# SMRT Ledger: handoff

**Branch:** `goat/gifted-franklin-c7bvh3` (from `main` at `c7fdb4c`). Spec: `docs/SPEC.md`. Status per item: `docs/AUDIT.md`.

**State:** step 1 (16 bug fixes) and Phase 2 (khata, parties, collections) are done. Phase 3 (billing, payments, GST) is next.

---

## 1. Where things are

| What | File |
| --- | --- |
| Rules for who may do what | `lib/core/database/access_control.dart` |
| What is still unpaid, for every overdue figure | `lib/core/database/open_items.dart` |
| Entries, bills, parties, versions, Recycle Bin | `lib/core/database/ledger_database.dart` |
| Khata tools: recurring, templates, follow-ups, interest | `lib/core/database/phase2_khata_ops.dart` |
| Tables and upgrades of older files | `lib/core/database/schema.dart` |
| Reading and writing the file on each platform | `lib/core/storage/vault_file_store*.dart`, `AppDelegate.swift`, `MainActivity.kt` |
| Open file, saving, locking | `lib/core/state/ledger_controller.dart` |
| Camera, voice, contacts, phone notifications | `lib/core/device/` |
| Building blocks for sheets (header, notes, dates, party picker, attachments) | `lib/ui/widgets/sheet_parts.dart`, `party_picker.dart`, `attachments.dart` |
| "Not saved" and conflict messages | `lib/ui/widgets/save_status_banner.dart` |

### How to add a change to the books
Write it in the database layer inside `runInTransaction` (it can be nested), record an audit event, and call it from the controller through `_commitMutation(access, action)`. `access` says which permission it needs and which parties, vouchers or bills it touches; the period lock and profile limits are checked from that. Never save directly: `_commitMutation` does it, and a failed save must not throw, because the change is already in the book and the user would enter it twice.

### Tests
- `test/support/app_harness.dart` opens a real encrypted vault in a temporary folder, switches profiles, and has `FakePhoneFiles`, which stands in for iCloud Drive or an Android provider.
- `test/layout_test.dart` opens every screen and sheet at four sizes and fails on any overflow. Add new sheets to it. To look at them: `SMRT_SHOTS=/some/folder flutter test test/layout_test.dart --update-goldens`.
- `test/phase2_flows_test.dart` taps through the real app. A save finishes in real time, not in the test's pretend time, so after a tap that saves use its `tapAndWait`; otherwise the test hangs.

---

## 2. Decisions

**Money**
- A party's lines always sit in the control account of its type (Debtors or Creditors). Changing the type moves them.
- Merging two parties with different GSTINs is refused.
- A split payment can be edited, but its parts must add up to the total.
- A bill number must be unique per series. Two suppliers may use the same number.
- Payments settle the bill they were recorded against, then the oldest items. No due date means entry date plus the party's credit days.
- Cancelling a bill also cancels the payment recorded with it. Phase 3 should offer to keep it as an advance.
- Opening balances are vouchers with versions and the period lock. They cannot go to the Recycle Bin; set the amount to zero instead.
- A payment recorded with a bill can be deleted on its own.

**Profiles**
- With more than one profile, every owner needs a PIN. At least one owner always remains.
- Opening a file with several profiles, or an owner PIN, asks who is using it.
- After 5 wrong PINs there is a wait that doubles each time.
- A forgotten owner PIN can only be reset with the recovery key, because everyone who uses the file knows its password.
- Permissions: bank and ledger accounts need *edit*; delete, restore and cancel need *delete*; purge needs *delete* and *settings*; bad debt needs *create* and *edit*. Password, recovery key, unlocking a period and closing a year are for owners.
- Profiles organise a shared device. They do not encrypt data between users: anyone with the file password can read the file with other tools.

**Files**
- The period lock only moves forward. Only an owner can unlock, with a reason.
- Before each save the file's content is compared, not its size and date, which providers get wrong.
- Changes that cannot be saved are kept encrypted in the app's private folder (`SMRT_Unsaved`) and finished on the next open.
- Opening a file does not write to it, so looking at it on one device cannot make a conflict on another.
- Old files are upgraded in memory and written with the first real change.
- The macOS app is not sandboxed. A sandboxed app cannot write a temporary file beside the chosen one.
- No lock marker for files picked on a phone: the system gives access to that one file only.

**Recurring entries**
- All missed dates are posted, with their own dates. If one date of a rule cannot be posted (for example, the period is locked), none of that rule is.

**Khata**
- Goods or services given or taken without money go to Sales or Purchases (with GST accounts when GST applies). Entries made by older versions stay in Suspense until they are edited.
- The opening balance always comes first in a running balance, whatever its date.
- Interest never charges the same days twice, and is refused if what is owed changed since it was worked out.
- A payment made after a promise settles it for "Collect today", whatever the amount.
- Merging archives the duplicate; it is never deleted.
- Journal, interest and bad debt are not kinds in the quick entry form. Debit and credit notes are there in Accountant mode only.

**Phone features**
- A photo is made smaller (longest side 1600) and kept only in the encrypted file. The picker's temporary copy is deleted at once. PDFs may be up to 5 MB, because every save encrypts the whole file.
- Voice notes work on iPhone, Android and Mac, up to 2 minutes, recorded and played in memory. The recorder on the other systems needs a file on disk.
- Contacts come from the system's picker, so the app never sees the whole address book. Other systems use a `.vcf` file.
- Notifications are off until switched on for a file, and hold no names, amounts or business name, because they are stored outside the encrypted file.

**Words on screen**
- Plain words: "Settings", "Lock", "business", "file". Technical details are in one place at the bottom of the file card in Settings.
- The GST label was removed from the phone's top bar; GST is switched in Settings.

---

## 3. What is left

### Remaining Phases (in order per Build Spec §2)
- **Phase 3 — Billing, Payments & GST** (multi-invoice allocation & advance auto-apply §5 #3, Cheque register with bounce auto-reversal §5 #4, full document suite & conversion chain, partial return on partly paid invoice §5 #5, thermal 58/80mm + A4 + A5 PDF templates, GSTR-1 portal JSON + GSTR-3B + GSTR-2B reconciliation + CMP-08, effective-dated GST rates §5 #13, TDS/TCS, GST OFF→ON & FY start-month guard §5 #14).
- **Phase 4 — Items, Inventory & POS** (items, variants, multi-unit conversion, stock movements + negative-stock guard, low-stock alerts, godowns & transfers, batch/expiry/serial, FIFO & weighted average valuation, BOM, price lists, barcode scan/labels, physical count, stock reports, bulk CSV import, POS screen with hold/resume & cash denomination count, item-delete guard §5 #7).
- **Phase 5 — Accounting, Banking, Expenses & Reports** (multi-line Accountant vouchers, cost centres, fixed asset register & WDV/SLM depreciation, loans & EMI, prepaid/accrued, optional multi-currency, bank CSV import & auto-match reconciliation, expense categories/recurring/approval flow, MSME 45-day tracker, sales/purchase registers, period-comparison P&L, Cash Flow statement, custom report builder + presets, dashboard cash-flow forecast).
- **Phase 6 — Data Safety, Import/Export & Security Extras** (automatic rolling encrypted snapshots + restore as separate file §5 #9, open encrypted ZIP export of CSV+JSON, Import wizard for Tally XML/Vyapar/Khatabook/OkCredit/myBillBook/CSV with batch undo, Tally XML export, opt-in biometric/PIN unlock helper, Data Health Check & fix-up wizard).
- **Phase 7 — Platform Polish, UX, Localization, Benchmark & v0.2.0 Release** (desktop keyboard shortcuts & Ctrl/Cmd+K command palette, global search including amounts, English + Hindi ARB/intl architecture, large-text/high-contrast/a11y, custom fields & module toggles, printer setup, optional Staff & Payroll module, **100k entries + 5k parties benchmark §5 #15** recorded in `docs/AUDIT.md`, bump `pubspec.yaml` to `0.2.0+2`, regenerate `README.md` from final audit).

---

## 4. Working notes
- Flutter 3.50.0, Dart 3.14.0. `flutter analyze --no-fatal-infos`: zero errors and warnings is clean.
- Commit and push at every checkpoint. `ci.yml` runs analyze and tests on Linux and Windows. `preview-builds.yml` makes an unsigned IPA and an APK when native code or `.github/preview-build` changes; it never publishes.
- Do not merge to `main`, tag or publish a release without asking the owner.
- Any table change needs a new schema version, an upgrade step and a test that opens an older file (`test/older_files_test.dart`).
- While unlocked the database is a native `:memory:` one, copied in and out through a short-lived in-memory file system. Keep it that way: it avoids a crash in the sqlite3 package's finalizer and never touches the disk.
- Server features (§6) go to `docs/LATER.md`. No dead buttons.
