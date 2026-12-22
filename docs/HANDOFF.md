# SMRT Ledger: handoff

**Branch:** `goat/gifted-franklin-c7bvh3` (from `main` at `c7fdb4c`). Spec: `docs/SPEC.md`. Status per item: `docs/AUDIT.md`.

**State:** step 1 (16 bug fixes), Phase 2 (khata, parties, collections), Phase 3 (bills, payments, GST), Phase 4 (items, stock, counter), Phase 5 (accounts, banking, expenses, reports) and Phase 6 (backups, import and export, opening with the phone's lock, health check) and Phase 7 (search, shortcuts, Hindi, accessibility, own fields, printers, staff and pay, speed) are done. The version is 0.2.0+2. It is not merged, tagged or released: that needs the owner's word.

---

## 1. Where things are

| What | File |
| --- | --- |
| Rules for who may do what | `lib/core/database/access_control.dart` |
| What is still unpaid, for every overdue figure | `lib/core/database/open_items.dart` |
| Entries, bills, parties, versions, Recycle Bin | `lib/core/database/ledger_database.dart` |
| Khata tools: recurring, templates, follow-ups, interest | `lib/core/database/phase2_khata_ops.dart` |
| Bills; payments, cheques, recurring bills | `lib/core/database/billing.dart`; `payments.dart`. Called through `lib/core/state/billing_actions.dart` |
| Tax of one bill (no database) | `BillTotals` in `lib/core/models/bill_draft.dart` |
| GST returns | `lib/core/services/gst_returns.dart`, `gstr2b.dart` |
| Bills on paper, print window | `lib/core/services/bill_pdf.dart`, `lib/core/device/printer.dart` |
| Full-page forms, bill tiles | `lib/ui/widgets/page_frame.dart`, `bill_widgets.dart` |
| Items, price lists, godowns | `lib/core/database/items.dart`, called through `lib/core/state/stock_actions.dart` |
| Stock and what it cost | `lib/core/database/stock.dart`, `lib/core/services/stock_costs.dart` |
| Counter sales and the day | `lib/core/database/counter.dart`, `lib/ui/screens/counter_*.dart` |
| Journals, assets, loans, month end, approvals, small suppliers | `lib/core/database/books.dart`, called through `lib/core/state/books_actions.dart`; the arithmetic without a database is in `lib/core/services/schedules.dart` |
| Bank statements | `lib/core/services/bank_statement.dart` (reading a file), `lib/core/database/banking.dart` (matching) |
| Reports, forecast, alerts | `lib/core/database/reports.dart`; a report is a `ReportSpec` (`report_spec.dart`), also the ready-made ones |
| Reading a photographed bill | `lib/core/device/bill_reader.dart` (the device), `lib/core/services/bill_text.dart` (what the text means) |
| Any report as a table, PDF, Excel or CSV | `ReportTable` in `report_table.dart`, `report_export.dart`, `lib/ui/widgets/report_view.dart` |
| Backups, and opening one | `lib/core/state/backup_actions.dart`, `lib/core/storage/backup_store*.dart` |
| Importing | `tally_xml.dart` and `table_import.dart` read a file into an `ImportData` (`import_data.dart`); `lib/core/database/imports.dart` saves and undoes it |
| Taking everything out | `lib/core/database/exports.dart`, `lib/core/services/open_export.dart`, `TallyWriter` in `tally_xml.dart` |
| Opening with the phone's lock | `lib/core/state/device_opening.dart`, `lib/core/device/device_key.dart`, `DeviceKey` in `AppDelegate.swift`, `DeviceKey.kt` |
| Health check | `lib/core/database/health.dart` |
| Running balances and totals kept up to date with each entry | `lib/core/database/running_totals.dart` |
| Search, commands, shortcuts | `lib/core/database/search.dart`, `lib/ui/commands.dart`, `lib/ui/screens/find_screen.dart`, `fast_entry_screen.dart` |
| Hindi, and any other language | `lib/core/l10n/tr.dart`, `assets/l10n/*.json`, `lib/ui/l10n/material.dart` |
| Text size, contrast, language of this device | `lib/core/models/app_look.dart` |
| Parts that can be hidden; fields of one's own | `lib/core/state/app_parts.dart`, `lib/core/database/custom_fields.dart` |
| Staff and pay | `lib/core/services/payroll.dart` (rules), `lib/core/database/payroll.dart`, `lib/ui/screens/staff_screen.dart` |
| Receipt printers | `lib/core/device/receipt_printer.dart`, `ReceiptPrinters.kt`, `BluetoothPrinters` in `AppDelegate.swift` |
| Home-screen shortcuts, shared files | `lib/core/device/launch_tasks.dart`, `QuickWidget.kt`, `lib/ui/sheets/shared_file_sheet.dart` |
| Files in the browser | `lib/core/storage/web_files.dart`, `vault_file_store_web.dart` |
| Tables and upgrades of older files | `lib/core/database/schema.dart` |
| Reading and writing the file on each platform | `lib/core/storage/vault_file_store*.dart`, `AppDelegate.swift`, `MainActivity.kt` |
| Open file, saving, locking | `lib/core/state/ledger_controller.dart` |
| Camera, voice, contacts, phone notifications | `lib/core/device/` |
| Building blocks for sheets (header, notes, dates, party picker, attachments) | `lib/ui/widgets/sheet_parts.dart`, `party_picker.dart`, `attachments.dart` |
| "Not saved" and conflict messages | `lib/ui/widgets/save_status_banner.dart` |

### How to add a change to the books
Write it in the database layer inside `runInTransaction` (it can be nested), record an audit event, and call it from the controller through `_commitMutation(access, action)`. `access` says which permission it needs and which parties, vouchers or bills it touches; the period lock and profile limits are checked from that. Never save directly: `_commitMutation` does it, and a failed save must not throw, because the change is already in the book and the user would enter it twice.

### How to add a text or a language
Write the text in English in the page, and add it to `assets/l10n/hi.json`. Pages import `lib/ui/l10n/material.dart` in place of Flutter's material, and its `Text`, `InputDecoration` and tooltips look the text up when they are shown. `{0}`, `{1}` stand for values. Use `PlainText` for what people typed (names, notes) and for the recovery words. Outside a widget use `tr('…')`. A new language is a line in `AppLanguage` and its own JSON file. `test/phase7_language_test.dart` fails when a fixed text has no translation; to list everything that stayed in English on all pages, run the Hindi sizes of `layout_test.dart` with `SMRT_MISSING=/some/file`.

### Tests
- `test/support/app_harness.dart` opens a real encrypted vault in a temporary folder, switches profiles, and has `FakePhoneFiles`, which stands in for iCloud Drive or an Android provider.
- `test/layout_test.dart` opens every screen and sheet at five sizes, and twice in Hindi, and fails on any overflow. Add new sheets to it. To look at them: `SMRT_SHOTS=/some/folder flutter test test/layout_test.dart --update-goldens`.
- `test/bill_pdf_test.dart` makes a bill on every paper. To look at them: `SMRT_PDFS=/some/folder flutter test test/bill_pdf_test.dart`.
- Never leave an endless animation on a screen the tests open: `pumpAndSettle` waits for it.
- `test/phase2_flows_test.dart`, `phase3_flows_test.dart`, `phase4_flows_test.dart`, `phase5_flows_test.dart` and the `phase6_*` tests tap through the real app. A save finishes in real time, not in the test's pretend time, so after a tap that saves use its `tapAndWait`; otherwise the test hangs.

---

## 2. Decisions

**Money**
- A party's lines always sit in the control account of its type (Debtors or Creditors). Changing the type moves them.
- Merging two parties with different GSTINs is refused.
- A split payment can be edited, but its parts must add up to the total.
- A bill number must be unique per series. Two suppliers may use the same number.
- Payments settle the bill they were recorded against, then the oldest items. No due date means entry date plus the party's credit days.
- Cancelling a bill keeps the money received for it as an advance, unless told otherwise.
- Opening balances are vouchers with versions and the period lock. They cannot go to the Recycle Bin; set the amount to zero instead.
- A payment recorded with a bill can be deleted on its own.

**Bills**
- Paid and unpaid are worked out again after every change, from what is still open. "Overdue" is worked out when shown.
- A discount for early payment and TDS are entries of their own, linked to the bills they settle.
- A changed bill keeps its number and its old versions. A change is refused in a locked period, across financial years, and when the bill has an e-invoice number; a credit note is offered instead.
- A draft has no number, so a deleted draft leaves no gap. A cancelled bill keeps its number.
- Returns against a bill cannot add up to more than the bill. A bill with a live return cannot be cancelled or deleted first.
- A post-dated cheque is not in the books until it is deposited. A returned cheque is an opposite entry; both stay visible.
- A cheque that is one part of a split payment is not in the cheque list.
- An order is converted as a whole. Partly delivered orders are not tracked.
- Bill settings are one row in `app_settings`, so they needed no table change.
- Prefixes are 1 to 4 letters and unique per kind of document, to fit the 16 characters GST allows.
- A sale without GST prints "INVOICE". Bill of supply, export and reverse-charge sentences follow the GST rules.
- Printing uses the `printing` package and the system's print window. The browser version has no sample picture, because the package would load a viewer from the internet.

**GST**
- Rates, limits and forms were looked up in December 2026: notifications 9/2025 and 19/2025 for rates (0, 5, 18, 40 and the special ones), and one lakh rupees for listing interstate bills without a GSTIN one by one. Rates live in `lib/core/constants/gst_rates.dart` with start and end dates; add a period, never change one. Rates the user adds are in the table `gst_custom_rates`.
- A new file with GST has it on every date. Switched on later, it starts on the chosen day.
- Whether a purchase is interstate follows the supplier's state.
- Under reverse charge the tax is owed to the government, not the supplier. Blocked credit is part of the cost. A composition dealer charges no GST and claims none.
- A recurring bill stops with a message if its GST rate has ended, instead of charging the wrong tax.
- In GSTR-3B, sales under reverse charge are shown apart. Credit is used in the order of section 49.
- GSTR-2B looks back 12 months, because suppliers report late.
- The portal's JSON layouts for GSTR-1 and GSTR-2B are not officially published. They follow the offline tool. Test one file there before a first real filing.
- Advances received before a bill (GSTR-1 table 11) are not reported. Since November 2017 this matters for services only.
- The person types the TDS and TCS section and amount, because these rules change often. With GST off, the TDS and TCS list shows in Accountant mode only.

**Items and stock**
- Stock is never typed over. It is the sum of what bills and stock papers did, and is worked out again when one of them changes.
- A challan takes the goods out on its day. The bill made from it does not take them out twice, also when only a part is billed. Credit and debit notes move no goods; returns do.
- Within one day, goods come in before they go out, because people often enter the purchase after the sale. A purchase entered later puts the cost of earlier sales right.
- Stock is not posted to the journal. Profit and the balance sheet add it when shown. Opening stock counts as the owner's capital, not as profit.
- The cost of goods has the freight on the purchase in it, and GST that cannot be claimed.
- Average cost is the default; first in, first out is a setting. Changing it changes earlier profits too, and the app says so.
- Selling more than there is gives a warning. A setting refuses it.
- A stock paper is cancelled and made again, not edited.
- When no batch is chosen, the one that expires first is used.
- The unit, batches and serial numbers of an item cannot change once it has stock.
- Items made from old bills: with stock, old bills are left out, because what was there before them is not in the file; enter what is there now. Without stock, old sales count in the reports.
- Barcodes made by the app are EAN-13 numbers that start with 2, the range kept for use inside a shop.
- The camera scanner is off in the browser, on Windows and on Linux. The Android app asks for no internet permission, although the scanner library wants it.

**Counter**
- Sales without a name go to one party, "Cash customer". It cannot buy on credit.
- A bill put aside is a draft: no number, no stock, no money. An unfinished bill is put aside by itself when the file locks or the person changes.
- Closing the day compares the counted cash with the opening amount plus all cash since. The difference can be booked as an expense or income.

**Accounts**
- An entry with its own lines is changed only in the journal editor. Entries made for an asset, a loan or a cost spread over months are changed only there. Removing one of those takes all its entries out, and it can be brought back.
- The Accounts pages need the right to see balances and profit, and a profile that is not limited to some parties or branches.
- Approval is off until the owner sets an amount. People who may approve never have to ask. Journals and repeating expenses follow the same limit.
- Depreciation is posted per asset and financial year from Month end. The suggested rates come from secondary sources and can be changed; the app says to check them with an accountant.
- Each loan has its own account. For a flat loan that was running before the file, interest is the instalment minus the loan's equal share.
- Small suppliers: only micro and small enterprises, not traders. 15 days without a written agreement, otherwise the agreed day, at most 45 days.
- GST due dates are those in force in December 2026 and live in `gst_dates.dart`.
- "Sales & Services" for cash in goes to Sales, and "Goods & Inventory" for cash out to Purchases, for entries made from now on. Older entries stay where they were posted.
- Entries of older repeating rules have no category until one is chosen.
- Several currencies are deferred. The spec calls them optional, and GST returns need rupees anyway. Gain or loss can be booked with a journal entry.

**Bank and photos**
- A bank match goes away when the entry is cancelled or deleted, or moves another amount on that account.
- A statement line that is imported again is recognised by day, amount, text, reference and balance.
- A photographed bill is read with Vision (Apple) or ML Kit (Android, with the model inside the app). Without a clear total nothing is suggested. A GSTIN counts only when its check digit fits.

**Reports**
- Returns and credit notes count as less in sales and purchases.
- The old GST summary was removed, because it ignored credit notes. GST returns and the sales reports by HSN and rate replace it.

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
- Journal, interest and bad debt are not kinds in the quick entry form. Credit and debit notes are documents of their own, made from a bill or from Bills.

**Backups and other programs**
- Backups are kept by the number inside the file, so a file and a copy opened from its backup share them. They have the password the file had then. None in the browser, where there is no room.
- A failed backup never stops a save; it is shown on the Backups page.
- An import never changes what is in the file already. A party, account or item with the same name is used as it is, and its opening balance is not touched.
- A list of "gave" and "got" changes only what parties owe, unless the person chooses otherwise: the other side is Opening Balance Equity. The other app knew nothing about cash, so cash and profit would come out wrong.
- Bills from Tally become entries, not bills: their GST was filed from Tally. Orders, delivery notes and stock journals are left out, and the wizard says so.
- Undoing moves the entries to the Recycle Bin and archives what else the import brought. The next import of the same file uses the archived records again.
- Imported entries carry `import_batch` (schema 8), and an `idempotency_key` made from their contents, so overlapping exports do not double.
- The app cannot send a file to Tally directly and does not try: import the two XML files there.
- The key kept for Face ID or a fingerprint is the one that encrypts the contents, not the password. A changed password turns this off.
- The health check repairs only what has one right answer. An unbalanced entry gets a line in Suspense, never a guess.

**Phone features**
- A photo is made smaller (longest side 1600) and kept only in the encrypted file. The picker's temporary copy is deleted at once. PDFs may be up to 5 MB, because every save encrypts the whole file.
- Voice notes work on iPhone, Android and Mac, up to 2 minutes, recorded and played in memory. The recorder on the other systems needs a file on disk.
- Contacts come from the system's picker, so the app never sees the whole address book. Other systems use a `.vcf` file.
- Notifications are off until switched on for a file, and hold no names, amounts or business name, because they are stored outside the encrypted file.

**Phase 7**
- Language, text size and contrast belong to the device; the date format and the hidden parts belong to the file.
- Texts are translated where they are shown, not where they are made. So a file made in Hindi reads the same for an accountant who uses English, and nothing in the file depends on the language.
- The Android widget shows buttons and no amounts: amounts on the home screen would be readable without the password.
- Receipt printers are found by Bluetooth or cable. Network printers go through the print window, so that the app never needs internet permission on Android.
- Hiding a part never deletes what is in it. "Staff and pay" is hidden until somebody turns it on.
- Payslips are entries like any other: wages, PF, ESI and tax go to their accounts, and a payslip is taken back, not changed.
- PF, ESI and pension rates have a start date, like GST rates. September 2026 is split by days, because the PF ceiling went from 15,000 to 25,000 on the 17th.
- In a browser the file is kept in IndexedDB, or written back to the computer's own file where the browser can (Chrome, Edge).
- While a large file is being written, the app can be used. A change made meanwhile is saved right after.

**Words on screen**
- Plain words: "Settings", "Lock", "business", "file". Technical details are in one place at the bottom of the file card in Settings.
- The GST label was removed from the phone's top bar; GST is switched in Settings.

---

## 3. What is left

**Only a real device can confirm** Face ID and fingerprints, writing back to iCloud Drive and Google Drive, receipt printers, the camera, voice notes, the Android widget and shortcuts, sharing into the app, screen readers, and the speed on a phone. The builds compile for all six systems; nobody has held them yet.

**Not made, and why**
- A home-screen widget and a share extension on iPhone: separate programs that need a signed shared folder, which an unsigned IPA cannot have.
- Several currencies (optional in the spec), several windows and a tray icon.
- Advances received for services in GSTR-1 (table 11); see `docs/AUDIT.md`.
- More Indian languages: the way is ready, each needs a translator. The Hindi should be read through by somebody who keeps accounts in Hindi.
- Bills and PDFs in Hindi: the PDF library cannot join Devanagari letters correctly.

**Before a release:** ask the owner; then merge, tag `v0.2.0` and let `release.yml` run. The rates of PF, ESI and GST in the app were looked up in December 2026.

---

## 4. Working notes
- Flutter 3.50.0, Dart 3.14.0. `flutter analyze --no-fatal-infos`: zero errors and warnings is clean.
- Commit and push at every checkpoint. `ci.yml` runs analyze and tests on Linux and Windows. `preview-builds.yml` makes an unsigned IPA and an APK when native code or `.github/preview-build` changes; it never publishes.
- Do not merge to `main`, tag or publish a release without asking the owner.
- Any table change needs a new schema version, an upgrade step and a test that opens an older file (`test/older_files_test.dart`).
- While unlocked the database is a native `:memory:` one, copied in and out through a short-lived in-memory file system. Keep it that way: it avoids a crash in the sqlite3 package's finalizer and never touches the disk.
- Server features (§6) go to `docs/LATER.md`. No dead buttons.
