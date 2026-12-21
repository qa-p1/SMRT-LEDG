# SMRT Ledger: handoff

**Branch:** `goat/gifted-franklin-c7bvh3` (from `main` at `c7fdb4c`). Spec: `docs/SPEC.md`. Status per item: `docs/AUDIT.md`.

**State:** step 1 (16 bug fixes in the foundations) is done, each with a test that failed on the old code. Phase 2 screens are next.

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
| "Not saved" and conflict messages | `lib/ui/widgets/save_status_banner.dart` |

### How to add a change to the books
Write it in the database layer inside `runInTransaction` (it can be nested), record an audit event, and call it from the controller through `_commitMutation(access, action)`. `access` says which permission it needs and which parties, vouchers or bills it touches; the period lock and profile limits are checked from that. Never save directly: `_commitMutation` does it, and a failed save must not throw, because the change is already in the book and the user would enter it twice.

### Tests
- `test/support/app_harness.dart` opens a real encrypted vault in a temporary folder, switches profiles, and has `FakePhoneFiles`, which stands in for iCloud Drive or an Android provider.
- `test/layout_test.dart` opens every screen and sheet at four sizes and fails on any overflow. Add new sheets to it. To look at them: `SMRT_SHOTS=/some/folder flutter test test/layout_test.dart --update-goldens`.
- In widget tests, wait until `!ctrl.isSaving` before the test ends, or closing the file hangs.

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

---

## 3. What is left

### Finish Phase 2 (UI + Tests → commit `phase 2: ...`)
1. **Create Phase 2 UI Sheets**:
   - `lib/ui/sheets/profiles_and_branches_sheets.dart`:
     - `ProfilesManagerSheet` (Owner + Staff/Partner/Accountant/Read-only/Custom PIN profiles, granular permission toggles, **explicit shared-device security notice** per §4 Phase 2, PIN switcher).
     - `BranchesManagerSheet` (CRUD + active branch filter).
     - `QuickVaultSwitcherSheet` (switch across recent `.smrtledg` files from the app bar).
   - `lib/ui/sheets/khata_tools_sheets.dart`:
     - `CollectTodaySheet` (route-grouped overdue list, Promise-to-Pay / Call-Visit log quick actions).
     - `PartyFollowupSheet` (log Call/Visit/WhatsApp/Promise-to-Pay + view history).
     - `OverdueInterestSheet` (simple vs monthly compound calculator + explicit Post Interest Entry).
     - `MergePartiesSheet` (select duplicate party to merge into target).
     - `RecurringAndTemplatesSheet` (manage recurring rules, 1-tap Post Due, manage entry templates).
2. **Wire Phase 2 into Existing Screens/Sheets**:
   - `PartyFormSheet`: expose `secondaryPhones`, `shippingAddress`, `partyGroup`, `openingBalanceDate`, `creditLimitAction` (`warn`/`block`), `discountRate`, party photo picker.
   - `QuickEntrySheet`: add Entry Template chips, Qty × Rate toggle, Split Payment toggle (Cash + UPI/Bank), bill photo / voice file attachment picker, branch dropdown.
   - `PartyDetailScreen`: add **Chat-style timeline vs Running Table view toggle**, Payment Behaviour Score badge, Merge / Overdue Interest / Bad-Debt Write-Off / Call-Visit Follow-up menu actions, attachment indicator.
   - `PartiesScreen`: add Archived Parties filter + unarchive, "Collect Today" button, Import Contacts (`.vcf`) button.
   - `PaymentReminderSheet` (`vault_security_sheets.dart`): embed `OfflineQrCodeWidget` for UPI link, direct `wa.me` / `sms:` / `mailto:` buttons via `url_launcher`, and "Share with Statement PDF" button via `SharePlus`.
   - `AppShell` & `VaultSettingsScreen`: add active Operator Profile switcher + Quick Vault Switcher + Logo/Signature image pickers + Manage Profiles & Branches cards.
   - `EntryDetailSheet`: display & preview/delete `entry_attachments`.
3. **Write `test/phase2_khata_parties_test.dart`**:
   - §5 #6: duplicate phone numbers, phone number change, merging parties keeps all history & Trial Balance balanced.
   - Profiles PIN verification & permission enforcement.
   - Credit limit `block` vs `warn`.
   - Split payment multi-leg balanced journal lines.
   - Simple & compound overdue interest with grace days + explicit posting + bad-debt write-off.
   - Quantity-based khata, recurring khata posting, templates, attachments, Collect Today ordering & `doNotRemind`, payment score, `.vcf` import.
4. Run `flutter analyze --no-fatal-infos && flutter test`, update `docs/AUDIT.md` & `CHANGELOG.md`, commit `phase 2: ...`.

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
