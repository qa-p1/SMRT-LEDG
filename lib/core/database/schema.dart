import 'package:sqlite3/common.dart';

const int kLedgerSchemaVersion = 1;

class LedgerSchema {
  static void initialize(CommonDatabase db) {
    db.execute('''
      CREATE TABLE IF NOT EXISTS vault_meta (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS business_profile (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        business_name TEXT NOT NULL,
        owner_name TEXT NOT NULL DEFAULT '',
        phone TEXT NOT NULL DEFAULT '',
        email TEXT NOT NULL DEFAULT '',
        address TEXT NOT NULL DEFAULT '',
        city TEXT NOT NULL DEFAULT '',
        state_code TEXT NOT NULL DEFAULT '27',
        gstin TEXT NOT NULL DEFAULT '',
        pan TEXT NOT NULL DEFAULT '',
        upi_id TEXT NOT NULL DEFAULT '',
        gst_enabled INTEGER NOT NULL DEFAULT 1,
        currency_symbol TEXT NOT NULL DEFAULT '₹',
        indian_numbering INTEGER NOT NULL DEFAULT 1,
        financial_year TEXT NOT NULL DEFAULT '2026-27',
        invoice_prefix TEXT NOT NULL DEFAULT 'INV',
        purchase_prefix TEXT NOT NULL DEFAULT 'PUR',
        payment_prefix TEXT NOT NULL DEFAULT 'PMT',
        receipt_prefix TEXT NOT NULL DEFAULT 'RCP',
        next_invoice_seq INTEGER NOT NULL DEFAULT 1,
        next_purchase_seq INTEGER NOT NULL DEFAULT 1,
        next_payment_seq INTEGER NOT NULL DEFAULT 1,
        next_receipt_seq INTEGER NOT NULL DEFAULT 1,
        terms_and_notes TEXT NOT NULL DEFAULT 'Thank you for your business.',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS payment_accounts (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        account_type TEXT NOT NULL DEFAULT 'cash',
        account_number TEXT NOT NULL DEFAULT '',
        ifsc_code TEXT NOT NULL DEFAULT '',
        upi_id TEXT NOT NULL DEFAULT '',
        opening_balance REAL NOT NULL DEFAULT 0,
        is_default INTEGER NOT NULL DEFAULT 0,
        is_archived INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS parties (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        party_type TEXT NOT NULL DEFAULT 'customer',
        phone TEXT NOT NULL DEFAULT '',
        email TEXT NOT NULL DEFAULT '',
        address TEXT NOT NULL DEFAULT '',
        city TEXT NOT NULL DEFAULT '',
        state_code TEXT NOT NULL DEFAULT '27',
        gstin TEXT NOT NULL DEFAULT '',
        pan TEXT NOT NULL DEFAULT '',
        opening_balance REAL NOT NULL DEFAULT 0,
        credit_limit REAL NOT NULL DEFAULT 0,
        credit_days INTEGER NOT NULL DEFAULT 30,
        category TEXT NOT NULL DEFAULT 'General',
        notes TEXT NOT NULL DEFAULT '',
        is_archived INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS invoices (
        id TEXT PRIMARY KEY,
        invoice_no TEXT NOT NULL,
        invoice_type TEXT NOT NULL,
        party_id TEXT NOT NULL REFERENCES parties(id) ON DELETE CASCADE,
        invoice_date TEXT NOT NULL,
        due_date TEXT,
        place_of_supply_code TEXT NOT NULL DEFAULT '27',
        gst_applied INTEGER NOT NULL DEFAULT 0,
        is_interstate INTEGER NOT NULL DEFAULT 0,
        is_tax_inclusive INTEGER NOT NULL DEFAULT 0,
        subtotal REAL NOT NULL DEFAULT 0,
        discount_amount REAL NOT NULL DEFAULT 0,
        taxable_amount REAL NOT NULL DEFAULT 0,
        cgst_total REAL NOT NULL DEFAULT 0,
        sgst_total REAL NOT NULL DEFAULT 0,
        igst_total REAL NOT NULL DEFAULT 0,
        cess_total REAL NOT NULL DEFAULT 0,
        round_off REAL NOT NULL DEFAULT 0,
        grand_total REAL NOT NULL DEFAULT 0,
        paid_amount REAL NOT NULL DEFAULT 0,
        payment_mode TEXT NOT NULL DEFAULT 'credit',
        account_id TEXT REFERENCES payment_accounts(id) ON DELETE SET NULL,
        notes TEXT NOT NULL DEFAULT '',
        ledger_entry_id TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS invoice_items (
        id TEXT PRIMARY KEY,
        invoice_id TEXT NOT NULL REFERENCES invoices(id) ON DELETE CASCADE,
        sort_order INTEGER NOT NULL DEFAULT 0,
        item_name TEXT NOT NULL,
        hsn_sac TEXT NOT NULL DEFAULT '',
        quantity REAL NOT NULL DEFAULT 1,
        unit TEXT NOT NULL DEFAULT 'PCS',
        unit_price REAL NOT NULL DEFAULT 0,
        discount_percent REAL NOT NULL DEFAULT 0,
        gst_rate REAL NOT NULL DEFAULT 0,
        cess_rate REAL NOT NULL DEFAULT 0,
        taxable_value REAL NOT NULL DEFAULT 0,
        cgst_amount REAL NOT NULL DEFAULT 0,
        sgst_amount REAL NOT NULL DEFAULT 0,
        igst_amount REAL NOT NULL DEFAULT 0,
        cess_amount REAL NOT NULL DEFAULT 0,
        line_total REAL NOT NULL DEFAULT 0
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS ledger_entries (
        id TEXT PRIMARY KEY,
        voucher_no TEXT NOT NULL,
        voucher_type TEXT NOT NULL,
        entry_date TEXT NOT NULL,
        due_date TEXT,
        party_id TEXT REFERENCES parties(id) ON DELETE CASCADE,
        account_id TEXT REFERENCES payment_accounts(id) ON DELETE SET NULL,
        to_account_id TEXT REFERENCES payment_accounts(id) ON DELETE SET NULL,
        debit_amount REAL NOT NULL DEFAULT 0,
        credit_amount REAL NOT NULL DEFAULT 0,
        amount REAL NOT NULL DEFAULT 0,
        taxable_amount REAL NOT NULL DEFAULT 0,
        cgst_amount REAL NOT NULL DEFAULT 0,
        sgst_amount REAL NOT NULL DEFAULT 0,
        igst_amount REAL NOT NULL DEFAULT 0,
        cess_amount REAL NOT NULL DEFAULT 0,
        gst_rate REAL NOT NULL DEFAULT 0,
        is_interstate INTEGER NOT NULL DEFAULT 0,
        gst_applied INTEGER NOT NULL DEFAULT 0,
        payment_mode TEXT NOT NULL DEFAULT 'cash',
        reference_no TEXT NOT NULL DEFAULT '',
        category TEXT NOT NULL DEFAULT 'General',
        narration TEXT NOT NULL DEFAULT '',
        invoice_id TEXT REFERENCES invoices(id) ON DELETE CASCADE,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS audit_logs (
        id TEXT PRIMARY KEY,
        event_type TEXT NOT NULL,
        summary TEXT NOT NULL,
        entity_type TEXT,
        entity_id TEXT,
        created_at TEXT NOT NULL
      );
    ''');

    db.execute(
      'CREATE INDEX IF NOT EXISTS idx_entries_party_date ON ledger_entries(party_id, entry_date);',
    );
    db.execute(
      'CREATE INDEX IF NOT EXISTS idx_entries_date ON ledger_entries(entry_date DESC);',
    );
    db.execute(
      'CREATE INDEX IF NOT EXISTS idx_entries_account ON ledger_entries(account_id);',
    );
    db.execute(
      'CREATE INDEX IF NOT EXISTS idx_entries_type ON ledger_entries(voucher_type);',
    );
    db.execute(
      'CREATE INDEX IF NOT EXISTS idx_invoices_party ON invoices(party_id, invoice_date DESC);',
    );
    db.execute(
      'CREATE INDEX IF NOT EXISTS idx_invoice_items_inv ON invoice_items(invoice_id);',
    );

    db.execute(
      "INSERT OR REPLACE INTO vault_meta(key, value) VALUES ('schema_version', ?), ('app_version', '0.1.0');",
      ['$kLedgerSchemaVersion'],
    );
  }
}
