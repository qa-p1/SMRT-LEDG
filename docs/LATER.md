# SMRT Ledger — Out of Scope / Later (Server-Required Features)

Per Build Spec v0.2 §6, SMRT Ledger is strictly **offline-first, serverless, and account-free**. The following capabilities require a backend server or third-party cloud API integration and are intentionally not built or faked in v0.2.0:

1. **User accounts, sign-in, and cloud sync service** — carrying the single encrypted `.smrtledg` file across OS file providers (iCloud Drive, Google Drive via Files/SAF, AirDrop, USB) replaces cloud sync.
2. **Online customer/supplier portal & two-way shared business ledger** — requires a multi-tenant server.
3. **Payment-gateway links & webhook auto-matching** — offline `upi://pay` deep links and static/dynamic UPI QR codes are implemented in v0.2 instead.
4. **Automated WhatsApp Business API / bulk SMS sending** — offline share intents (`wa.me`, `sms:`, `mailto:`, system share sheet) are implemented in v0.2 instead.
5. **Direct GST portal filing via GSP & live IRN / e-Way Bill generation** — storing and printing IRN, Ack No., e-Way Bill No., and signed QR strings, plus portal-compatible GSTR-1 JSON export, are implemented in v0.2 instead.
6. **Account Aggregator (AA) live bank feeds** — offline CSV/Excel bank statement import and reconciliation are implemented in v0.2 instead.
7. **Public REST API / webhooks** — local desktop/mobile app only.
8. **Cloud AI features** — on-device heuristics and OCR fallbacks only.
