# Changelog

All notable changes to **SMRT Ledger** are documented in this file.

## [0.2.0] - not released yet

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

### Phase 3 — Bills, payments and GST
- **Documents:** sale and purchase bills, quotations, proforma, orders, delivery challans, returns, credit and debit notes. A quotation can become an order, a challan and a bill, and each shows the others.
- **Bills** can be saved as a draft, changed (the old version is kept), copied, repeated every week, month, quarter or year, cancelled or returned in part. They take discounts, delivery and packing charges, cess, prices with tax included, transport and e-invoice details, and your own fields.
- **Paper:** A4, A5, your letterhead, and 58 and 80 mm receipt printers, with logo, signature, bank details and a UPI code. See a sample while choosing, then print or share.
- **Payments** go to the oldest bill or to the bills you choose. An advance settles the next bill by itself. Early-payment discount and TDS settle the rest of a bill. Receipts can be sent or printed.
- **Cheques:** a cheque for a later date counts only when deposited. A returned one makes the bill unpaid again and can add a charge.
- **GST:** CGST, SGST, UTGST or IGST from the place of supply, reverse charge, composition, exports, and rates that each have a start date. GSTR-1 for the portal and in Excel, GSTR-3B, CMP-08, matching with GSTR-2B, and a TDS and TCS list. It names what to put right before filing.
- **GST switched on later** starts on the day you choose and leaves older bills alone. Without GST the app does not mention it.
- The phone has five tabs: Overview, Parties, Bills, Cashbook and More.

**Fixed**
- A bill counts as paid from what was really paid, also after a payment is changed, deleted or returned.
- Cancelling a bill no longer has to cancel the money received for it.

### Phase 4 — Items, stock and the counter
- **Items** with photo, codes, category, sizes and colours, more than one unit (a box of 10 with its own price), MRP, and GST. Fill the list from your old bills, or from an Excel or CSV file.
- **Stock** changes with every bill, challan and return. Add or take away with a reason, count the shelves, move goods between godowns, and make goods from parts. A wrong stock paper can be cancelled.
- **Batches** with expiry dates and **serial numbers**, on bills and on paper.
- **Bills** know your items: price, GST, stock left, and what this customer paid last time. Price lists give a customer their own prices.
- **Counter:** tap, type or scan, then take cash (it says what to give back), UPI with a code, card, a split, or put it on the khata. Bills can be put aside. On a computer it works with the keyboard only. Open and close the day by counting notes and coins.
- **Reports:** in and out, what stock is worth, profit by item, best sellers, what does not sell, what to buy, what expires. As PDF, Excel, CSV or print.
- **Profit** now counts the goods that are left, by average cost or first in, first out.
- Barcode labels for A4 sheets and label printers. Items without a barcode get one.
- A setting for prices that include GST, as in most shops.

**Fixed**
- A message at the bottom no longer covers the buttons after a mistake is put right.
- The list at the side scrolls when the window is low.

### Phase 5 — Accounts, banking, expenses and reports
- **Bank statements:** import Excel or CSV, and the app finds the columns itself. Lines that surely fit an entry are matched; the rest become an entry in a few taps, and the app remembers what you chose. It shows what the bank should have next to what it says.
- **Assets** with yearly depreciation by either method, and profit or loss when sold. **Loans** taken or given, with instalments split into interest and loan. **Month end:** costs paid in advance or not billed yet count in the month they belong to.
- **Journal entries** with as many lines as needed, your own accounts and categories, partners, cost centres and tags.
- **Approvals:** staff can be made to ask before an expense above an amount you choose. It is in the books only after a yes.
- **A photo of a bill** fills in the amount, date and number on iPhone, Mac and Android. The photo is read on the device, and nothing is filled in until you tap "Use".
- **Small suppliers:** bills of micro and small enterprises with the last day to pay them.
- **Reports:** over 30 ready-made ones, a search, and your own reports with groups, columns and filters. Tap a line to see what is behind it. Profit and loss and the balance sheet can stand next to an earlier time. New: cash flow, sales and purchase registers, discounts, cancelled and deleted.
- **First page:** what needs a look today, today's figures, and the money expected in the next four weeks.
- Repeating expenses have a category, so rent is posted as rent.

**Fixed**
- The cashbook left out entries that moved money in another way than a payment, such as a journal.
- Goods bought or sold for cash without a bill count in the gross profit, not as a running cost or other income.
- The number of today's collections and expenses follows the money, not the kind of entry.
- Statements with two columns fit on a phone.

### Phase 6 — Backups, moving in and out, and opening the file
- **Backups by themselves:** before the first change of a day and every 20 changes, encrypted like the file. You choose how many are kept. A backup always opens as a separate file, so it never replaces anything.
- **A copy elsewhere:** "Back up to…" saves a dated copy to a folder or drive. After two weeks without one, the first page reminds you.
- **Move in** from Tally (XML), and from Khatabook, OkCredit, Vyapar, myBillBook or any Excel or CSV list. You see the totals and what is wrong with the file before anything is saved, and a whole import can be undone. The same lines are never taken twice.
- **Move out:** everything as tables, JSON and pictures in a ZIP with its own password, or as masters and vouchers for Tally.
- **Open with Face ID or a fingerprint** on phones, if you turn it on for a file. The password is asked for every two weeks.
- The file locks when nobody uses it, not only when you leave the app. The phone's list of open apps shows no picture of your books.
- **Health check:** looks for entries that do not balance, wrong totals, stock below zero, missing bill numbers and more, and repairs what it can after a backup.

**Fixed**
- Saving an entry no longer gets slower as the file grows.

### Phase 7 — Finding things, Hindi, staff, printers and speed
- **Hindi:** the whole app, chosen on the first page or in Settings. Bills, PDFs, Excel files and the history stay in English. Amounts typed with Hindi digits are understood.
- **Search everything** (Ctrl/Cmd+K): parties, bills, items, notes and amounts such as 4500, and everything the app can do. What you opened last and your favourites come first.
- **Keyboard:** shortcuts for every page and for saving, and "Many entries, quickly" for typing a day of entries without touching the mouse.
- **Staff and pay** (turn it on under Parts of the app): attendance, overtime, advances, payslips for a month at a time with PF, ESI and professional tax, and what is owed to each person and to the government. The rates have a start date and can be changed.
- **Your own fields** on parties and items, printed on bills if you like. **Hide the parts** you do not use; nothing in them is lost.
- **Receipt printers** by Bluetooth or cable, with paper cutting and the cash drawer.
- **Phone:** hold the app's icon for a quick entry. On Android there are also buttons for the home screen. Share a photo or PDF to the app to make an expense from it or add it to an entry.
- **Reading made easier:** four text sizes, high contrast, four ways to write dates, names for screen readers, and larger buttons.
- **Starting a business** asks for a name, a state and a password; everything else can wait.
- **Undo** for a moment after an entry is deleted.
- **In a browser** the file is kept between visits, and Chrome and Edge write back to the file on your computer. It starts faster.
- **Speed:** with 100,000 entries, saving one took 11 seconds before the page could be used again. It now takes about half a second, and the file is written in the background.

**Fixed**
- Button texts in Indian scripts were shown as empty boxes on computers without a font for them.
- The calendar takes dates as day/month/year.
- A mistyped GSTIN is pointed out by its last character, without stopping you.

## [0.1.0] - 2026-12-21
- Initial cross-platform Flutter release with encrypted `.smrtledg` v1 container (PBKDF2-HMAC-SHA256 + AES-256-GCM + GZip + in-memory SQLite 3 VFS), Party Khata, Cashbook, GST ON/OFF billing, PDF/CSV exports, and responsive mobile/tablet/desktop UI.
