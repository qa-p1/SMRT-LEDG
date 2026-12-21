# SMRT Ledger — Handoff & Continuation Guide (Build Spec v0.2)

**Last Updated:** 2026-12-21  
**Branch:** `goat/gifted-franklin-c7bvh3` (from `main` at `c7fdb4c`)  
**Current State:** **Phase 1 (`§3 Foundations`) 100% COMPLETE & TESTED** (`0f9e035`); **Phase 2 Backend / Schema / Services / Controller WIP COMPLETE & COMPILING** (committed as WIP right after Phase 1).

---

## 1. Completed & Verified Work

### Phase 1 — Foundations (`§3.1 – §3.9`) — **DONE (16/16 tests passing)**
- **Integer Money & Rounding (`§3.1`)**:
  - `lib/core/models/money.dart`: `Money` (integer paise), `QtyMilli` (milli-units, scale 3), `RateBps` (basis points, 18% = 1800), `BigInt` round-half-up arithmetic, string parser (zero `double`), per-line `calculateGst()` guaranteeing `cgst + sgst == totalTax` to the exact paisa, Indian lakh/crore formatter & Indian words converter.
  - `lib/core/database/schema.dart`: `migrateV1ToV2(db)` upgrades legacy v0.1 `REAL` vaults to Schema v2 integer paise + balanced `journal_lines`, verifies pre/post totals and every party balance to the exact paisa, and rolls back with `VaultMigrationException` on mismatch.
- **Non-Destructive Financial Architecture (`§3.2`)**:
  - `ON DELETE RESTRICT` across all financial foreign keys (zero financial `CASCADE`).
  - Hard-deleting parties with any history throws `FinancialIntegrityException`; archiving preserves full reports & history.
  - Edits create immutable snapshots in `entity_versions` (`Edited N× · view history` in `EntryDetailSheet`).
  - Deletes soft-delete into Recycle Bin (`deleted_at`, `deleted_by`, `delete_reason`) with 1-tap Restore and typed `"PURGE"` confirmation (still writes an audit row).
- **File Format v2 `.smrtledg` (`§3.3`)**:
  - `lib/core/crypto/smrt_vault_codec.dart` + `lib/core/crypto/recovery_key.dart`.
  - **KDF**: Argon2id default `32 MiB, t=3, p=1` (Dart AOT benchmark: **744 ms** on x86_64; see `docs/AUDIT.md` for full calibration table).
  - **Key Wrapping**: random 256-bit DEK wrapped in 96-byte slots (Slot 1 = Master Password, Slot 2 = 24-word 192-bit printable Recovery Key). `rewrapKeySlotsInPlace()` rotates password or recovery slot **without re-encrypting payload bytes** (verified bit-for-bit in tests).
  - **Zero-Leak Header**: business name, schema version, app version, revision counter, last-saved device, and timestamps live strictly inside the encrypted `"SMV2"` payload envelope.
  - **Backward Compatibility**: opens v1 PBKDF2 files in read-only mode and upgrades on user approval after saving `.v1.bak`.
- **Carry One File (`§3.4`)**:
  - `lib/core/storage/vault_file_store_io.dart`, `vault_file_store_web.dart`, `android/.../MainActivity.kt` (SAF persistable URI channel), `ios/Runner/AppDelegate.swift` (security-scoped bookmark channel).
  - Atomic temp-file write + flush + rename (`atomicWriteFile`), conflict detection (`VaultConflictException` + Reload/Save-Copy/Overwrite UI in `AppShell`), `.smrtlock` single-writer markers, live save status chip, and persistent "Unsaved to original — Export now" banner when write-back is unavailable.
- **Native `:memory:` SQLite Engine (`lib/core/storage/sqlite_engine_io.dart`)**:
  - Uses pure C-native `sqlite3.openInMemory()` while unlocked, and copies via synchronous C online backup (`_nativeDb.backup()` / `sqlite3.copyIntoMemory()`) to/from a short-lived RAM `InMemoryFileSystem` ONLY during serialize/deserialize (closed & zero-wiped synchronously in `finally`).
  - **Why this matters**: avoids `sqlite3 3.9.3` Dart FFI `InMemoryFileSystem` GC finalizer `SIGABRT: Native callbacks must be invoked on the mutator thread`, guarantees zero plaintext disk I/O, and delivers native C RAM speed for 100k+ row queries.
- **Dynamic FY, Series & Period Locks (`§3.5`, `§3.6`)**:
  - Zero hardcoded state (`27`) or FY (`2026-27`); dynamic `DateHelpers.financialYearForDate()`.
  - Gap-free FY-resetting ≤16-char series per voucher type (`INV/26-27/0001`); cancelled invoices permanently keep their number as `CANCELLED`.
  - Multiple FYs (`financial_years`), year-end close carry-forward, Owner-gated period lock (`PeriodLockedException`).
- **True Double-Entry Ledger (`§3.7`)**:
  - Editable Indian Chart of Accounts (`accounts`) + balanced `journal_lines` (`Σdebit_paise == Σcredit_paise` enforced in DB + tested across 1,000 randomized mixed vouchers).
  - Party balances, Trial Balance, P&L, and Balance Sheet derived strictly from `journal_lines`. Simple Khata vs Accountant Mode switch in `VaultSettingsScreen`.
- **6-Platform CI (`§3.8`)**:
  - `.github/workflows/release.yml` builds iOS unsigned `.ipa`, Android `.apk` + `.aab`, macOS `.zip`, Windows `.zip`, Linux `.tar.gz`, and Web `.zip`, gated by `flutter analyze --no-fatal-infos` + `flutter test`.

---

### Phase 2 — WIP Already Committed (Backend / Schema / Services / Controller)
All Phase 2 data layer, schema additions, business logic, and controller wiring are **implemented, analyzed, and compiling cleanly**:
- **Schema (`lib/core/database/schema.dart`)**:
  - Added tables: `branches`, `entry_attachments`, `entry_templates`, `recurring_khata`, `party_followups`.
  - Added idempotent `LedgerSchema.ensureColumn()` upgrades: `parties.photo_base64`, `vouchers.branch_id`, `vouchers.qty_milli`, `vouchers.unit`, `vouchers.rate_paise`, `invoices.branch_id`.
- **Models (`lib/core/models/vault_entities.dart`, `party.dart`, `ledger_entry.dart`)**:
  - Added `restrictedPartyIds` to `ProfilePermissions`; added `BranchRecord`, `EntryAttachment`, `EntryTemplate`, `RecurringKhataRule`, `PartyFollowup`, `PartyPaymentScore`, `CollectTodayItem`, `SplitPaymentPart`, `InterestCalculationResult`; added `photoBase64` on `Party`; added `branchId`, `quantity`, `unit`, `unitRate`, `attachmentCount` on `LedgerEntry`.
- **Database Extension (`lib/core/database/phase2_khata_ops.dart`)** + `lib/core/database/ledger_database.dart`:
  - Exposed modular public primitives on `LedgerDatabase` (`runInTransaction`, `newUuid`, `nextEntrySeq`, `systemAccountId`, `nextVoucherNumber`, `assertDateNotLocked`, `partyControlAccountId`, `postBalancedJournalLines`) so Phases 2–7 stay modular instead of bloating one file.
  - Implemented `assertPermission(...)`, Branches CRUD, encrypted-at-rest Attachments CRUD, Entry Templates CRUD, Recurring Khata CRUD + `postDueRecurringKhataRules()`, `addSplitPaymentEntry()` (multi-leg balanced `journal_lines`), exact `BigInt` `calculateOverdueInterest()` (simple + monthly compound + grace days) + `postOverdueInterestEntry()`, `postBadDebtWriteOff()`, `addPartyFollowup()` / `getPartyFollowups()`, `getCollectTodayList()` (route-grouped, overdue-sorted, excludes `doNotRemind`), `getPartyPaymentScore()`, `importPartiesFromContacts()`, `mergeParties()` (transfers vouchers, invoices, journal lines, follow-ups, recurring rules, and merges phone numbers), and credit-limit `'block'` enforcement in `addLedgerEntry()`.
- **Services & Widgets**:
  - `lib/core/services/vcf_contact_parser.dart`: cross-platform offline RFC 6350 vCard (`.vcf`) parser.
  - `lib/core/services/reminder_service.dart`: added `buildWhatsAppUri`, `buildSmsUri`, `buildMailtoUri`, due-date placeholders (English/Hindi/Hinglish), and custom template rendering.
  - `lib/ui/widgets/upi_qr_widget.dart`: pure offline vector QR widget (`package:qr`, works on all 6 platforms).
  - `pubspec.yaml`: added direct dependencies `crypto`, `qr`, `url_launcher`.
- **Controller (`lib/core/state/ledger_controller.dart`)**:
  - Wired all Phase 2 reactive snapshots (`branches`, `activeBranchId`, `entryTemplates`, `recurringRules`, `archivedParties`, `activePermissions`), permission checks on mutations, and all Phase 2 controller methods.

---

## 2. Exact Next Steps for the Next Model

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

## 3. Environment & Gotchas
- **Flutter SDK**: `3.50.0` / Dart `3.14.0`. Always run `flutter analyze --no-fatal-infos` (Flutter 3.50 emits a deprecation `info` on `package:flutter/material.dart`; `0 errors, 0 warnings` is clean).
- **Commit and push the working branch at every meaningful checkpoint.** Work happens in cloud sessions, so unpushed work can be lost. `.github/workflows/ci.yml` runs analyze and tests on every branch push. Do not merge to `main`, tag, or publish a release without asking the owner.
- **The build spec is `docs/SPEC.md`.**
- **Never build §6 server features** — they are tracked in `docs/LATER.md`.
- **Never leave dead UI buttons**; mark any genuinely platform-blocked extras explicitly as `DEFERRED` with reason in `docs/AUDIT.md`.
