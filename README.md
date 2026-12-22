# SMRT Ledger

**One encrypted file. Every business ledger. On every device.**

SMRT Ledger is a khata, billing and accounting app for Indian businesses. It works without an account, without a server and without the internet. Everything you enter is in one `.smrtledg` file, locked with your password. You keep the file where you like and open it on iPhone, Android, Mac, Windows, Linux or in a browser.

> **There is no password reset.** If you lose both the password and the 24-word recovery key, nobody can open the file. Print the recovery key and keep it in a safe place.

## What it does

- **Khata:** customers and suppliers, "You gave" and "You got", due dates, reminders on WhatsApp with a UPI code, follow-ups, interest, repeating entries, photos and voice notes.
- **Bills:** sale and purchase bills, quotations, orders, challans, returns, credit and debit notes. Part payments, advances, cheques, discounts, TDS and TCS. On A4, A5, your letterhead or a receipt printer.
- **GST, on or off:** CGST, SGST, UTGST and IGST by place of supply, rates with start dates, GSTR-1 for the portal, GSTR-3B, CMP-08, and matching with GSTR-2B.
- **Items and stock:** batches, serial numbers, godowns, price lists, barcode labels, and a counter for quick sales.
- **Accounts:** real double entry underneath, bank statements, assets, loans, journals, year end, over 30 reports, and reports of your own.
- **Staff and pay:** attendance, advances, payslips with PF and ESI.
- **Moving in and out:** from Tally, Khatabook, OkCredit, Vyapar, myBillBook or any Excel or CSV list. Out to Tally, or as open tables in a ZIP with a password.
- **English and Hindi**, large text, high contrast, search for everything, keyboard shortcuts.

## How it keeps your books safe

- **Encrypted, always.** AES-256-GCM, with the key made from your password by Argon2id. The books are open only in memory; nothing readable is written to the disk. From outside, a file does not even show the name of the business. One exception: the list of recent files on your own device shows it.
- **Exact.** Money is counted in whole paise, never in fractions that drift.
- **Nothing disappears.** Entries are changed with their old version kept, and deleted into a Recycle Bin. Every change is in a history with the name of who made it.
- **Saved into your file.** The app writes back to the file you opened. If another device changed it meanwhile, you are asked which to keep. Encrypted backups are made by themselves.

## State of the project

Version 0.2.0 is built but not released. What is done, what is partly done and what proves it is in [`docs/AUDIT.md`](docs/AUDIT.md). Things that need a real phone or printer to confirm are marked there. What the app leaves out because it would need a server is in [`docs/LATER.md`](docs/LATER.md). Changes are in [`CHANGELOG.md`](CHANGELOG.md), and notes for whoever works on it next are in [`docs/HANDOFF.md`](docs/HANDOFF.md).

## Running it

Flutter 3.50 is needed.

```bash
flutter pub get
flutter analyze --no-fatal-infos
flutter test
flutter run
```

Choose "Try a sample business" on the first page to look around. Its password is `demo1234`.

## Builds

- `ci.yml` checks the code and runs all tests on Linux and Windows for every push.
- `preview-builds.yml` builds for all six systems and keeps the iPhone and Android apps as workflow artifacts. It never publishes.
- `release.yml` makes a release from a version tag.

The iPhone build is an unsigned `.ipa`. Install it with a sideloading tool such as AltStore or Sideloadly, or sign it yourself in Xcode.
