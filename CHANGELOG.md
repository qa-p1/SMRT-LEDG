# Changelog

All notable changes to **SMRT Ledger** are documented in this file.

## [0.2.0] - In Progress

### Baseline Audit
- Added `docs/AUDIT.md` auditing all 149 requirements across Build Spec v0.2 (§3 Foundations, §4 Phases 2–7, §5 Edge-Case Matrix).
- Added `docs/LATER.md` documenting serverless / out-of-scope features (§6).

### Phase 1 — Foundations
- **Exact Integer Paise Arithmetic (§3.1):** Replaced all `REAL`/`double` financial storage & math with integer `Money` (paise), `QtyMilli` (milli-units), and `RateBps` (basis points) using `BigInt` round-half-up arithmetic, per-line GST calculation guaranteeing `CGST + SGST == totalGst`, and verified v1→v2 schema migration with rollback on mismatch.
- **Non-Destructive Financial Architecture (§3.2):** Replaced financial `ON DELETE CASCADE` with `RESTRICT`, added party archiving, immutable `entity_versions` history, soft-delete Recycle Bin with restore & typed-confirmation purge, and profile-stamped audit trails.
- **File Format v2 (`.smrtledg`) (§3.3):** Upgraded container to Argon2id (`32 MiB, t=3, p=1`), random 256-bit DEK key wrapping (in-place password rotation without payload re-encryption), 24-word Recovery Key slot, zero-leak encrypted payload metadata envelope (`revision`, `lastSavedDevice`, `lastSavedAt`), and backward-compatible v1 unlock with `.v1.bak` upgrade backup.
- **Real Carry-One-File Write-Back (§3.4):** Added native Android SAF persistable URI channel, iOS security-scoped bookmark channel, desktop atomic temp-write + rename, Web File System Access API / unsaved export banner, external modification conflict detection & resolution flow, `.smrtlock` single-writer markers, and live save status chip.
- **Dynamic FY, Series & Period Locks (§3.5–§3.6):** Removed hardcoded state/FY defaults, added FY-resetting gap-free ≤16-char voucher series with cancelled-number retention, multiple Financial Years with year-end close, and Owner-gated period locks.
- **True Double-Entry Ledger (§3.7):** Seeded editable Indian Chart of Accounts and enforced balanced `journal_lines` (`ΣDr = ΣCr`) on every voucher, deriving party balances, Trial Balance, P&L, and Balance Sheet strictly from journal lines, with Simple Khata vs Accountant Mode toggle.
- **Native `:memory:` SQLite Engine:** Switched native platforms to C `:memory:` with synchronous RAM VFS backup/restore for zero disk writes and zero GC finalizer crashes.
- **6-Platform CI (§3.8) & Foundation Tests (§3.9):** Expanded `.github/workflows/release.yml` to build iOS unsigned `.ipa`, Android `.apk` + `.aab`, macOS `.zip`, Windows `.zip`, Linux `.tar.gz`, and Web `.zip` gated by `flutter analyze` + `flutter test` (16/16 passing including 1,000-voucher randomized property test).

### Step 1 — Corrections to the foundations
**Money**
- Editing a party, bank account or ledger account no longer changes its opening balance or other fields by accident. Changing a party's type moves its balance to the right account.
- Editing a split payment keeps its parts, and merging parties keeps every amount.
- Bill numbers are unique per series. Files from newer app versions are refused with a clear message.

**History, locks and permissions**
- The period lock, version history and profile permissions now cover every change, including restore, purge, cancel and opening balances.
- Staff cannot raise their own role, the last owner cannot be removed, and balances and profit are hidden from profiles that may not see them.
- A file used by several people asks who is using it.
- Exports are in the audit log.

**Saving**
- The original file is never deleted before the new one is in place, on any platform.
- A failed save says "Not saved" and offers to try again or export. The change is kept on the device and finished the next time the file opens.
- If the file changed elsewhere, is missing, or cannot be checked, the app asks: reload theirs, save mine as a copy, or overwrite.
- Tapping a `.smrtledg` file in Files opens it in the app.

**Collections**
- "Overdue" counts only what is really unpaid, oldest first, and includes opening balances.
- Recurring entries keep their month-end day, catch up on missed dates and never post twice.

**Screens**
- Fixed overflowing and cut-off text on phones and tablets. A test now opens every screen at four sizes.

### Phase 2 — Core Khata, Parties & Collections (WIP — Backend, Schema & Services Ready)
- Extended Schema v2 with `branches`, `entry_attachments`, `entry_templates`, `recurring_khata`, and `party_followups` tables plus idempotent column upgrades (`parties.photo_base64`, `vouchers.branch_id/qty_milli/unit/rate_paise`, `invoices.branch_id`).
- Added modular database extension `lib/core/database/phase2_khata_ops.dart` implementing shared-device profile permission enforcement, branches, encrypted attachments, templates, recurring khata posting, split-payment balanced multi-leg vouchers, simple/compound overdue interest calculation & explicit posting, bad-debt write-off, party follow-ups & Collect Today route queue, payment behaviour scoring, and vCard contact import.
- Enhanced `mergeParties` to preserve distinct phone numbers and transfer follow-ups & recurring rules; enforced configurable party credit-limit blocking in `addLedgerEntry`.
- Added offline vCard parser (`vcf_contact_parser.dart`), WhatsApp/SMS/Email URI intent builders & Hindi/English/Hinglish due-date reminders (`reminder_service.dart`), offline vector UPI QR widget (`upi_qr_widget.dart`), and `LedgerController` wiring.
- Added `docs/HANDOFF.md` for continuation (Phase 2 UI sheets + Phase 2 tests, followed by Phases 3–7).

## [0.1.0] - 2026-12-21
- Initial cross-platform Flutter release with encrypted `.smrtledg` v1 container (PBKDF2-HMAC-SHA256 + AES-256-GCM + GZip + in-memory SQLite 3 VFS), Party Khata, Cashbook, GST ON/OFF billing, PDF/CSV exports, and responsive mobile/tablet/desktop UI.

### Phase 2 — Khata, parties and collections
- **Adding an entry** takes goods by quantity × rate, part cash and part UPI, a photo, a PDF or a voice note, a branch, and saved templates. It warns while typing when a credit limit is passed.
- **A party's khata** is a chat-style timeline or a table. The party shows how late it is, how reliably it pays and its last promise.
- **Collecting:** a "Collect today" list by area, promises and call notes, interest on late payment, bad-debt write-off, and reminders by WhatsApp, SMS or email with a UPI code and the statement.
- **Recurring entries** such as daily milk are added with one tap when due.
- **People and branches** can be managed in the app, with a PIN and permissions for each person.
- **Switch business** by tapping its name. Parties can be added from the phone's contacts, merged, archived and brought back.
- Reminders on the phone when payments are due, off until you switch them on. They show no names or amounts.
- Goods given or taken on credit count as sales and purchases, and cash entries with GST count that GST.

**Fixed**
- The running balance ends at the party's balance even when the old balance is dated after some entries.
- Restoring a bill no longer brings back a payment that was deleted on its own at the same moment.
- Technical words were replaced with plain ones throughout.
