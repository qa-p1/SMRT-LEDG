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

## [0.1.0] - 2026-12-21
- Initial cross-platform Flutter release with encrypted `.smrtledg` v1 container (PBKDF2-HMAC-SHA256 + AES-256-GCM + GZip + in-memory SQLite 3 VFS), Party Khata, Cashbook, GST ON/OFF billing, PDF/CSV exports, and responsive mobile/tablet/desktop UI.
