import 'package:sqlite3/common.dart';
import 'package:uuid/uuid.dart';

import '../constants/accounting_constants.dart';
import '../models/money.dart';
import '../utils/date_helpers.dart';
import 'ledger_database.dart';

/// Version history:
/// - 1: v0.1 (`REAL` money, `ledger_entries`)
/// - 2: integer paise, double-entry `journal_lines`
/// - 3: split-payment tender on journal lines, month-end anchor for recurring rules, attachments go to
///   the Recycle Bin, bill numbers unique per series (two suppliers may use the same number)
/// - 4: billing. One payment over several bills (`payment_links`), cheques, recurring bills, notes,
///   exports, TDS/TCS, extra GST rates, GSTR-2B lines, settings
/// - 5: items and stock. Items with other units, sizes, recipes and price lists; godowns, batches,
///   serial numbers, stock movements and stock papers; counter sales and the cash count of a day
/// - 6: cost centres, categories, assets, loans, costs over months, bank statements, approvals, reports
/// - 7: what a repeating entry is for
/// - 8: imports from other apps, which can be undone
///
/// Any change to the tables needs a new number here, a step in [LedgerSchema.prepareForUse] and a
/// test that opens a real file from the previous version (`test/older_files_test.dart`).
const int kLedgerSchemaVersion = 9;

/// Thrown when a file was last saved by a newer app. Opening it here could drop data, so it is refused.
class NewerSchemaException implements Exception {
  final int fileVersion;
  const NewerSchemaException(this.fileVersion);
  @override
  String toString() =>
      'This file was last saved by a newer version of SMRT Ledger. Update the app on this device to open it. The file has not been changed.';
}

class VaultMigrationException implements Exception {
  final String message;
  const VaultMigrationException(this.message);
  @override
  String toString() => message;
}

class LedgerSchema {
  static const Uuid _uuid = Uuid();

  /// Detects schema version of an opened SQLite database (`0` if empty, `1` for v0.1, `2` for v0.2).
  static int detectSchemaVersion(CommonDatabase db) {
    final tables = db
        .select("SELECT name FROM sqlite_master WHERE type='table';")
        .map((r) => r['name'] as String)
        .toSet();
    if (tables.isEmpty) return 0;
    if (tables.contains('vault_meta')) {
      final rows = db.select(
        "SELECT value FROM vault_meta WHERE key = 'schema_version';",
      );
      if (rows.isNotEmpty) {
        return int.tryParse(rows.first['value'] as String) ?? 1;
      }
    }
    if (tables.contains('journal_lines') && tables.contains('vouchers')) {
      return 2;
    }
    if (tables.contains('ledger_entries')) {
      return 1;
    }
    return 0;
  }

  /// Bill numbers are kept unique per series by [_createInvoiceNumberGuard], not by a column
  /// constraint: two suppliers may both send a bill numbered "101".
  static String _invoicesDdl(String table) => '''
      CREATE TABLE IF NOT EXISTS $table (
        id TEXT PRIMARY KEY,
        invoice_no TEXT NOT NULL,
        doc_type TEXT NOT NULL DEFAULT 'sale_invoice',
        status TEXT NOT NULL DEFAULT 'sent',
        source_doc_id TEXT REFERENCES invoices(id) ON DELETE RESTRICT,
        party_id TEXT NOT NULL REFERENCES parties(id) ON DELETE RESTRICT,
        invoice_date TEXT NOT NULL,
        due_date TEXT,
        fy_label TEXT NOT NULL DEFAULT '',
        place_of_supply_code TEXT NOT NULL DEFAULT '',
        gst_applied INTEGER NOT NULL DEFAULT 0,
        is_interstate INTEGER NOT NULL DEFAULT 0,
        is_union_territory INTEGER NOT NULL DEFAULT 0,
        is_reverse_charge INTEGER NOT NULL DEFAULT 0,
        is_composition INTEGER NOT NULL DEFAULT 0,
        is_export_lut INTEGER NOT NULL DEFAULT 0,
        is_tax_inclusive INTEGER NOT NULL DEFAULT 0,
        subtotal_paise INTEGER NOT NULL DEFAULT 0,
        discount_paise INTEGER NOT NULL DEFAULT 0,
        extra_charges_paise INTEGER NOT NULL DEFAULT 0,
        extra_charges_tax_paise INTEGER NOT NULL DEFAULT 0,
        taxable_paise INTEGER NOT NULL DEFAULT 0,
        cgst_paise INTEGER NOT NULL DEFAULT 0,
        sgst_paise INTEGER NOT NULL DEFAULT 0,
        igst_paise INTEGER NOT NULL DEFAULT 0,
        cess_paise INTEGER NOT NULL DEFAULT 0,
        round_off_paise INTEGER NOT NULL DEFAULT 0,
        grand_total_paise INTEGER NOT NULL DEFAULT 0,
        paid_paise INTEGER NOT NULL DEFAULT 0,
        payment_mode TEXT NOT NULL DEFAULT 'credit',
        account_id TEXT REFERENCES accounts(id) ON DELETE RESTRICT,
        irn TEXT NOT NULL DEFAULT '',
        ack_no TEXT NOT NULL DEFAULT '',
        eway_bill_no TEXT NOT NULL DEFAULT '',
        einvoice_qr TEXT NOT NULL DEFAULT '',
        vehicle_no TEXT NOT NULL DEFAULT '',
        lr_no TEXT NOT NULL DEFAULT '',
        transporter_name TEXT NOT NULL DEFAULT '',
        tds_paise INTEGER NOT NULL DEFAULT 0,
        tcs_paise INTEGER NOT NULL DEFAULT 0,
        notes TEXT NOT NULL DEFAULT '',
        ledger_entry_id TEXT,
        version INTEGER NOT NULL DEFAULT 1,
        deleted_at TEXT,
        deleted_by TEXT,
        delete_reason TEXT,
        cancel_reason TEXT,
        branch_id TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
    ''';

  static void _createInvoiceNumberGuard(CommonDatabase db) {
    db.execute('DROP TRIGGER IF EXISTS trg_invoice_no_unique;');
    db.execute('''
      CREATE TRIGGER trg_invoice_no_unique BEFORE INSERT ON invoices
      WHEN EXISTS (
        SELECT 1 FROM invoices i
        WHERE i.doc_type = NEW.doc_type AND i.invoice_no = NEW.invoice_no
          AND (NEW.doc_type != 'purchase_bill' OR (i.party_id = NEW.party_id AND i.fy_label = NEW.fy_label))
      )
      BEGIN
        SELECT RAISE(ABORT, 'This bill number is already used.');
      END;
    ''');
    db.execute('DROP TRIGGER IF EXISTS trg_invoice_no_unique_edit;');
    db.execute('''
      CREATE TRIGGER trg_invoice_no_unique_edit BEFORE UPDATE OF invoice_no ON invoices
      WHEN EXISTS (
        SELECT 1 FROM invoices i
        WHERE i.id != NEW.id AND i.doc_type = NEW.doc_type AND i.invoice_no = NEW.invoice_no
          AND (NEW.doc_type != 'purchase_bill' OR (i.party_id = NEW.party_id AND i.fy_label = NEW.fy_label))
      )
      BEGIN
        SELECT RAISE(ABORT, 'This bill number is already used.');
      END;
    ''');
  }

  /// Makes any opened database ready for this version of the app: creates, migrates or refuses it.
  static void prepareForUse(CommonDatabase db) {
    final version = detectSchemaVersion(db);
    if (version > kLedgerSchemaVersion) throw NewerSchemaException(version);
    if (version == 1) {
      migrateV1ToLatest(db);
      LedgerDatabase(db).finishUpgradeToV4();
      return;
    }
    if (version == 2) _migrateV2ToV3(db);
    if (version == 2 || version == 3) _migrateV3ToV4(db);
    if (version >= 2 && version <= 4) _upgrade(db, 5, _addV5);
    if (version >= 2 && version <= 5) _upgrade(db, 6, _addV6);
    if (version >= 2 && version <= 6) _upgrade(db, 7, _addV7);
    if (version >= 2 && version <= 7) _upgrade(db, 8, _addV8);
    if (version >= 2 && version <= 8) _upgrade(db, 9, _addV9);
    createLatest(db);
    if (version == 2 || version == 3) LedgerDatabase(db).finishUpgradeToV4();
  }

  static void _migrateV2ToV3(CommonDatabase db) {
    (int, int, int) totals() {
      final r = db.select(
        'SELECT COUNT(*) AS c, COALESCE(SUM(debit_paise), 0) AS d, COALESCE(SUM(credit_paise), 0) AS k FROM journal_lines;',
      ).first;
      return ((r['c'] as num).toInt(), (r['d'] as num).toInt(), (r['k'] as num).toInt());
    }

    final before = totals();
    db.execute('PRAGMA foreign_keys = OFF;');
    db.execute('BEGIN IMMEDIATE;');
    try {
      ensureColumn(db, 'invoices', 'branch_id', 'TEXT');
      final cols = db
          .select('PRAGMA table_info(invoices);')
          .map((r) => r['name'] as String)
          .join(', ');
      db.execute(_invoicesDdl('invoices_v3'));
      db.execute('INSERT INTO invoices_v3 ($cols) SELECT $cols FROM invoices;');
      db.execute('DROP TABLE invoices;');
      db.execute('ALTER TABLE invoices_v3 RENAME TO invoices;');

      _addV3Columns(db);
      db.execute(
        "UPDATE recurring_khata SET anchor_day = CAST(substr(next_run_date, 9, 2) AS INTEGER) WHERE anchor_day IS NULL;",
      );
      // Split legs used to be described only in the line text, e.g. "UPI leg (UTR9)".
      for (final mode in PaymentMode.values) {
        db.execute(
          'UPDATE journal_lines SET payment_mode = ? WHERE payment_mode IS NULL AND party_id IS NULL AND narration LIKE ?;',
          [mode.value, '${mode.label} leg%'],
        );
      }
      db.execute('''
        UPDATE journal_lines
        SET reference_no = substr(narration, instr(narration, ' leg (') + 6, length(narration) - instr(narration, ' leg (') - 6)
        WHERE payment_mode IS NOT NULL AND instr(narration, ' leg (') > 0;
      ''');
      // The posted opening vouchers are the truth. Merges used to leave the stored figure behind.
      db.execute('''
        UPDATE parties SET
          opening_balance_paise = COALESCE((
            SELECT SUM(v.debit_paise - v.credit_paise) FROM vouchers v
            WHERE v.party_id = parties.id AND v.voucher_type = 'opening' AND v.deleted_at IS NULL AND v.status != 'cancelled'
          ), 0),
          opening_balance_date = (
            SELECT v.entry_date FROM vouchers v
            WHERE v.party_id = parties.id AND v.voucher_type = 'opening' AND v.deleted_at IS NULL AND v.status != 'cancelled'
            ORDER BY v.entry_seq ASC LIMIT 1
          );
      ''');
      if (db.select('PRAGMA foreign_key_check;').isNotEmpty || totals() != before) {
        throw const VaultMigrationException(
          'The file could not be upgraded because its records do not line up. It has not been changed.',
        );
      }
      db.execute(
        "INSERT OR REPLACE INTO vault_meta(key, value) VALUES ('schema_version', '3');",
      );
      db.execute('COMMIT;');
    } catch (e) {
      try {
        db.execute('ROLLBACK;');
      } catch (_) {}
      if (e is VaultMigrationException) rethrow;
      throw VaultMigrationException('The file could not be upgraded: $e. It has not been changed.');
    } finally {
      db.execute('PRAGMA foreign_keys = ON;');
    }
  }

  /// Only adds things, so there is nothing to compare before and after except that it all worked.
  static void _migrateV3ToV4(CommonDatabase db) {
    db.execute('BEGIN IMMEDIATE;');
    try {
      _addV4(db);
      // An account the user made may already have one of the new built-in codes.
      for (final code in _v4AccountCodes) {
        db.execute("UPDATE accounts SET code = code || '-U' WHERE code = ? AND is_system = 0;", [code]);
      }
      seedDefaultChartOfAccounts(db);
      _linkPaymentsToTheirBills(db);
      db.execute("INSERT OR REPLACE INTO vault_meta(key, value) VALUES ('schema_version', '4');");
      db.execute('COMMIT;');
    } catch (e) {
      try {
        db.execute('ROLLBACK;');
      } catch (_) {}
      throw VaultMigrationException('The file could not be upgraded: $e. It has not been changed.');
    }
  }

  /// Brings a file to [version], or leaves it as it was.
  static void _upgrade(CommonDatabase db, int version, void Function(CommonDatabase) add) {
    db.execute('BEGIN IMMEDIATE;');
    try {
      add(db);
      db.execute("INSERT OR REPLACE INTO vault_meta(key, value) VALUES ('schema_version', '$version');");
      db.execute('COMMIT;');
    } catch (e) {
      try {
        db.execute('ROLLBACK;');
      } catch (_) {}
      throw VaultMigrationException('The file could not be upgraded: $e. It has not been changed.');
    }
  }

  /// Phase 7: fields the person makes up, favourites, and staff with their attendance and pay.
  static void _addV9(CommonDatabase db) {
    const text = "TEXT NOT NULL DEFAULT ''";
    const zero = 'INTEGER NOT NULL DEFAULT 0';
    // The old index was chosen for "not deleted", which is nearly every entry, and made every list slow.
    db.execute('DROP INDEX IF EXISTS idx_vouchers_deleted;');
    db.execute('CREATE INDEX IF NOT EXISTS idx_vouchers_bin ON vouchers(deleted_at) WHERE deleted_at IS NOT NULL;');
    db.execute('''
      CREATE TABLE IF NOT EXISTS custom_fields (
        id TEXT PRIMARY KEY,
        record_kind TEXT NOT NULL,
        name TEXT NOT NULL,
        field_kind TEXT NOT NULL DEFAULT 'text',
        choices $text,
        on_paper $zero,
        position $zero,
        is_archived $zero,
        created_at TEXT NOT NULL
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS custom_values (
        field_id TEXT NOT NULL REFERENCES custom_fields(id) ON DELETE RESTRICT,
        record_id TEXT NOT NULL,
        value TEXT NOT NULL,
        PRIMARY KEY (field_id, record_id)
      );
    ''');
    db.execute('CREATE INDEX IF NOT EXISTS idx_custom_values_record ON custom_values(record_id);');
    db.execute('''
      CREATE TABLE IF NOT EXISTS favourites (
        kind TEXT NOT NULL, record_id TEXT NOT NULL, created_at TEXT NOT NULL, PRIMARY KEY (kind, record_id)
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS staff (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        phone $text,
        job $text,
        joined_on TEXT NOT NULL,
        left_on TEXT,
        weekly_off $zero,
        pay_to $text,
        pf_no $text,
        esi_no $text,
        note $text,
        is_archived $zero,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
    ''');
    // What a person earns, from a day on. An older slip keeps what it was made with.
    db.execute('''
      CREATE TABLE IF NOT EXISTS staff_pay (
        staff_id TEXT NOT NULL REFERENCES staff(id) ON DELETE RESTRICT,
        from_day TEXT NOT NULL,
        plan_json TEXT NOT NULL,
        PRIMARY KEY (staff_id, from_day)
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS attendance (
        staff_id TEXT NOT NULL REFERENCES staff(id) ON DELETE RESTRICT,
        day TEXT NOT NULL,
        mark TEXT NOT NULL,
        extra_minutes $zero,
        note $text,
        PRIMARY KEY (staff_id, day)
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS payslips (
        id TEXT PRIMARY KEY,
        staff_id TEXT NOT NULL REFERENCES staff(id) ON DELETE RESTRICT,
        month TEXT NOT NULL,
        voucher_id TEXT NOT NULL REFERENCES vouchers(id) ON DELETE RESTRICT,
        slip_json TEXT NOT NULL,
        created_at TEXT NOT NULL
      );
    ''');
    ensureColumn(db, 'vouchers', 'staff_id', 'TEXT');
    db.execute('CREATE INDEX IF NOT EXISTS idx_vouchers_staff ON vouchers(staff_id) WHERE staff_id IS NOT NULL;');
    for (final code in const ['2620', '2621', '5112']) {
      db.execute("UPDATE accounts SET code = code || 'U' WHERE code = ? AND is_system = 0;", [code]);
    }
  }

  /// Phase 6: which import brought a row, so that the whole of it can be undone.
  static void _addV8(CommonDatabase db) {
    db.execute('''
      CREATE TABLE IF NOT EXISTS import_batches (
        id TEXT PRIMARY KEY,
        made_at TEXT NOT NULL,
        made_by TEXT NOT NULL DEFAULT '',
        source TEXT NOT NULL,
        file_name TEXT NOT NULL DEFAULT '',
        file_hash TEXT NOT NULL DEFAULT '',
        parties INTEGER NOT NULL DEFAULT 0,
        accounts INTEGER NOT NULL DEFAULT 0,
        items INTEGER NOT NULL DEFAULT 0,
        entries INTEGER NOT NULL DEFAULT 0,
        undone_at TEXT
      );
    ''');
    for (final t in const ['vouchers', 'parties', 'accounts', 'items', 'stock_papers']) {
      ensureColumn(db, t, 'import_batch', 'TEXT');
    }
    db.execute('CREATE INDEX IF NOT EXISTS idx_vouchers_import ON vouchers(import_batch) WHERE import_batch IS NOT NULL;');
  }

  /// A repeating expense says what it is for, so that rent is posted as rent.
  static void _addV7(CommonDatabase db) =>
      ensureColumn(db, 'recurring_khata', 'category', "TEXT NOT NULL DEFAULT ''");

  /// Phase 5: cost centres, categories, fixed assets, loans, costs spread over months, bank
  /// statements, entries waiting for approval, and saved reports.
  static void _addV6(CommonDatabase db) {
    const text = "TEXT NOT NULL DEFAULT ''";
    const zero = 'INTEGER NOT NULL DEFAULT 0';
    ensureColumn(db, 'vouchers', 'cost_centre_id', 'TEXT');
    ensureColumn(db, 'vouchers', 'tags', text);
    // Set on entries another part of the app made, such as "loan:<id>". They are changed there.
    ensureColumn(db, 'vouchers', 'made_for', 'TEXT');
    // Entries whose lines the person typed: the standard posting must not replace them.
    ensureColumn(db, 'vouchers', 'has_own_lines', zero);
    ensureColumn(db, 'journal_lines', 'cost_centre_id', 'TEXT');
    ensureColumn(db, 'invoices', 'cost_centre_id', 'TEXT');
    ensureColumn(db, 'invoices', 'tags', text);
    ensureColumn(db, 'invoices', 'currency_code', text);
    ensureColumn(db, 'invoices', 'fx_rate_micro', zero);
    ensureColumn(db, 'parties', 'msme_kind', text);
    ensureColumn(db, 'parties', 'msme_agreement', zero);
    ensureColumn(db, 'parties', 'currency_code', text);
    db.execute('CREATE INDEX IF NOT EXISTS idx_vouchers_made_for ON vouchers(made_for);');
    // An account the person gave one of the codes this version starts to use keeps its entries under
    // another code. Otherwise the app would post to it.
    for (final code in const ['1590', '2610', '2700', '4104', '4105', '5109', '5110', '5111']) {
      db.execute("UPDATE accounts SET code = code || 'U' WHERE code = ? AND is_system = 0;", [code]);
    }
    db.execute('''
      CREATE TABLE IF NOT EXISTS cost_centres (
        id TEXT PRIMARY KEY, name TEXT NOT NULL, is_archived $zero, created_at TEXT NOT NULL
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS categories (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        parent_id TEXT REFERENCES categories(id) ON DELETE RESTRICT,
        kind TEXT NOT NULL DEFAULT 'expense',
        account_id TEXT REFERENCES accounts(id) ON DELETE RESTRICT,
        is_archived $zero,
        created_at TEXT NOT NULL
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS fixed_assets (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        kind $text,
        account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE RESTRICT,
        bought_on TEXT NOT NULL,
        used_from TEXT NOT NULL,
        cost_paise INTEGER NOT NULL,
        scrap_paise $zero,
        method TEXT NOT NULL DEFAULT 'wdv',
        rate_bps $zero,
        half_year_rule $zero,
        opening_written_off_paise $zero,
        opening_on TEXT,
        sold_on TEXT,
        sold_for_paise $zero,
        serial_no $text,
        place $text,
        notes $text,
        is_deleted $zero,
        created_at TEXT NOT NULL
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS loans (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        is_taken INTEGER NOT NULL,
        account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE RESTRICT,
        money_account_id TEXT REFERENCES accounts(id) ON DELETE RESTRICT,
        principal_paise INTEGER NOT NULL,
        rate_bps $zero,
        method TEXT NOT NULL DEFAULT 'reducing',
        months INTEGER NOT NULL,
        emi_paise INTEGER NOT NULL,
        started_on TEXT NOT NULL,
        first_due TEXT NOT NULL,
        paid_before $zero,
        notes $text,
        is_closed $zero,
        is_deleted $zero,
        created_at TEXT NOT NULL
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS spread_costs (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        kind TEXT NOT NULL,
        category TEXT NOT NULL,
        total_paise INTEGER NOT NULL,
        first_month TEXT NOT NULL,
        months INTEGER NOT NULL DEFAULT 1,
        party_id TEXT REFERENCES parties(id) ON DELETE RESTRICT,
        is_stopped $zero,
        is_deleted $zero,
        created_at TEXT NOT NULL
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS bank_lines (
        id TEXT PRIMARY KEY,
        seq INTEGER NOT NULL,
        account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE RESTRICT,
        batch_id TEXT NOT NULL,
        day TEXT NOT NULL,
        description $text,
        reference $text,
        amount_paise INTEGER NOT NULL,
        balance_paise INTEGER,
        is_ignored $zero,
        created_at TEXT NOT NULL
      );
    ''');
    db.execute('CREATE INDEX IF NOT EXISTS idx_bank_lines ON bank_lines(account_id, day);');
    db.execute('''
      CREATE TABLE IF NOT EXISTS bank_matches (
        line_id TEXT NOT NULL REFERENCES bank_lines(id) ON DELETE RESTRICT,
        voucher_id TEXT NOT NULL REFERENCES vouchers(id) ON DELETE RESTRICT,
        account_id TEXT NOT NULL,
        amount_paise INTEGER NOT NULL,
        PRIMARY KEY (voucher_id, account_id)
      );
    ''');
    db.execute('CREATE INDEX IF NOT EXISTS idx_bank_matches ON bank_matches(line_id);');
    db.execute('''
      CREATE TABLE IF NOT EXISTS bank_rules (
        id TEXT PRIMARY KEY,
        words TEXT NOT NULL,
        is_deposit INTEGER NOT NULL,
        party_id TEXT REFERENCES parties(id) ON DELETE RESTRICT,
        category $text,
        created_at TEXT NOT NULL
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS pending_expenses (
        id TEXT PRIMARY KEY,
        amount_paise INTEGER NOT NULL,
        day TEXT NOT NULL,
        category $text,
        narration $text,
        details_json TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'waiting',
        answer $text,
        asked_by_id TEXT,
        asked_by $text,
        answered_by $text,
        voucher_id TEXT REFERENCES vouchers(id) ON DELETE RESTRICT,
        created_at TEXT NOT NULL,
        answered_at TEXT
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS saved_reports (
        id TEXT PRIMARY KEY, name TEXT NOT NULL, spec_json TEXT NOT NULL, created_at TEXT NOT NULL
      );
    ''');
  }

  /// Phase 4: items and stock. Bills made before this know no items, so they do not touch the stock.
  static void _addV5(CommonDatabase db) {
    const text = "TEXT NOT NULL DEFAULT ''";
    const zero = 'INTEGER NOT NULL DEFAULT 0';
    db.execute('''
      CREATE TABLE IF NOT EXISTS items (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        sku $text,
        barcode $text,
        hsn_sac $text,
        is_service $zero,
        category $text,
        unit TEXT NOT NULL DEFAULT 'PCS',
        purchase_price_paise $zero,
        sale_price_paise $zero,
        mrp_paise $zero,
        gst_rate_bps $zero,
        cess_rate_bps $zero,
        cess_per_unit_paise $zero,
        tax_kind TEXT NOT NULL DEFAULT 'taxable',
        description $text,
        tracks_stock INTEGER NOT NULL DEFAULT 1,
        tracks_batches $zero,
        tracks_serials $zero,
        reorder_level_milli $zero,
        reorder_qty_milli $zero,
        group_id TEXT REFERENCES items(id) ON DELETE RESTRICT,
        variant $text,
        is_group $zero,
        recipe_makes_milli INTEGER NOT NULL DEFAULT 1000,
        recipe_extra_paise $zero,
        image_base64 $text,
        is_archived $zero,
        version INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS item_units (
        item_id TEXT NOT NULL REFERENCES items(id) ON DELETE RESTRICT,
        unit TEXT NOT NULL,
        holds_milli INTEGER NOT NULL CHECK (holds_milli > 0),
        barcode $text,
        sale_price_paise INTEGER,
        PRIMARY KEY (item_id, unit)
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS item_parts (
        item_id TEXT NOT NULL REFERENCES items(id) ON DELETE RESTRICT,
        part_id TEXT NOT NULL REFERENCES items(id) ON DELETE RESTRICT,
        qty_milli INTEGER NOT NULL CHECK (qty_milli > 0),
        PRIMARY KEY (item_id, part_id)
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS price_lists (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        adjust_bps $zero,
        created_at TEXT NOT NULL
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS price_list_items (
        list_id TEXT NOT NULL REFERENCES price_lists(id) ON DELETE RESTRICT,
        item_id TEXT NOT NULL REFERENCES items(id) ON DELETE RESTRICT,
        price_paise INTEGER NOT NULL,
        PRIMARY KEY (list_id, item_id)
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS godowns (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        address $text,
        is_default $zero,
        is_archived $zero,
        created_at TEXT NOT NULL
      );
    ''');
    db.execute('''
      INSERT INTO godowns (id, name, is_default, created_at)
      SELECT 'main', 'Main store', 1, '${DateTime.now().toIso8601String()}'
      WHERE NOT EXISTS (SELECT 1 FROM godowns);
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS item_batches (
        id TEXT PRIMARY KEY,
        item_id TEXT NOT NULL REFERENCES items(id) ON DELETE RESTRICT,
        batch_no TEXT NOT NULL,
        expiry_date TEXT,
        created_at TEXT NOT NULL,
        UNIQUE (item_id, batch_no)
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS stock_papers (
        id TEXT PRIMARY KEY,
        doc_no TEXT NOT NULL UNIQUE,
        kind TEXT NOT NULL,
        paper_date TEXT NOT NULL,
        godown_id TEXT NOT NULL REFERENCES godowns(id) ON DELETE RESTRICT,
        to_godown_id TEXT REFERENCES godowns(id) ON DELETE RESTRICT,
        reason $text,
        lines_json TEXT NOT NULL,
        extra_paise $zero,
        is_cancelled $zero,
        created_by $text,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS stock_moves (
        id TEXT PRIMARY KEY,
        seq INTEGER NOT NULL,
        item_id TEXT NOT NULL REFERENCES items(id) ON DELETE RESTRICT,
        godown_id TEXT NOT NULL REFERENCES godowns(id) ON DELETE RESTRICT,
        batch_id TEXT REFERENCES item_batches(id) ON DELETE RESTRICT,
        day TEXT NOT NULL,
        kind TEXT NOT NULL,
        qty_milli INTEGER NOT NULL CHECK (qty_milli != 0),
        cost_paise INTEGER,
        invoice_id TEXT REFERENCES invoices(id) ON DELETE RESTRICT,
        source_invoice_id TEXT,
        paper_id TEXT REFERENCES stock_papers(id) ON DELETE RESTRICT
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS stock_serials (
        move_id TEXT NOT NULL REFERENCES stock_moves(id) ON DELETE RESTRICT,
        item_id TEXT NOT NULL,
        serial TEXT NOT NULL,
        PRIMARY KEY (move_id, serial)
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS counter_days (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE RESTRICT,
        opened_at TEXT NOT NULL,
        opened_by $text,
        opening_paise $zero,
        opening_count_json TEXT NOT NULL DEFAULT '{}',
        closed_at TEXT,
        closed_by $text,
        closing_paise INTEGER,
        closing_count_json TEXT NOT NULL DEFAULT '{}',
        expected_paise INTEGER,
        difference_voucher_id TEXT REFERENCES vouchers(id) ON DELETE SET NULL,
        summary_json TEXT NOT NULL DEFAULT '{}',
        note $text
      );
    ''');
    ensureColumn(db, 'parties', 'price_list_id', 'TEXT REFERENCES price_lists(id) ON DELETE SET NULL');
    ensureColumn(db, 'invoices', 'godown_id', 'TEXT REFERENCES godowns(id) ON DELETE RESTRICT');
    ensureColumn(db, 'invoices', 'is_counter_sale', zero);
    ensureColumn(db, 'invoice_items', 'main_qty_milli', 'INTEGER');
    ensureColumn(db, 'invoice_items', 'batch_no', text);
    ensureColumn(db, 'invoice_items', 'batch_expiry', 'TEXT');
    ensureColumn(db, 'invoice_items', 'serials', text);
    for (final index in const [
      'idx_items_name ON items(name COLLATE NOCASE)',
      'idx_items_barcode ON items(barcode)',
      'idx_item_units_barcode ON item_units(barcode)',
      'idx_items_group ON items(group_id)',
      'idx_stock_moves_item ON stock_moves(item_id, godown_id, batch_id, qty_milli)',
      'idx_stock_moves_day ON stock_moves(day)',
      'idx_stock_moves_invoice ON stock_moves(invoice_id)',
      'idx_stock_moves_paper ON stock_moves(paper_id)',
      'idx_stock_serials ON stock_serials(item_id, serial)',
      'idx_invoice_items_item ON invoice_items(item_id)',
      'idx_invoices_source ON invoices(source_doc_id)',
    ]) {
      db.execute('CREATE INDEX IF NOT EXISTS $index;');
    }
  }

  static const _v4AccountCodes = [
    SystemAccountCodes.tdsReceivable,
    SystemAccountCodes.tcsReceivable,
    SystemAccountCodes.tcsPayable,
    SystemAccountCodes.reverseChargePayable,
  ];

  /// Before version 4 a payment could belong to one bill only, named on the payment itself.
  static void _linkPaymentsToTheirBills(CommonDatabase db) {
    db.execute('''
      INSERT INTO payment_links (id, voucher_id, invoice_id, amount_paise)
      SELECT v.id || '-link', v.id, v.invoice_id, v.amount_paise FROM vouchers v
      WHERE v.invoice_id IS NOT NULL AND v.voucher_type IN ('you_got', 'you_gave')
        AND NOT EXISTS (SELECT 1 FROM payment_links l WHERE l.voucher_id = v.id);
    ''');
  }

  static void _addV4(CommonDatabase db) {
    const text = "TEXT NOT NULL DEFAULT ''";
    const zero = 'INTEGER NOT NULL DEFAULT 0';
    for (final (column, definition) in const [
      ('supply_kind', "TEXT NOT NULL DEFAULT 'regular'"),
      ('itc_status', "TEXT NOT NULL DEFAULT 'eligible'"),
      ('discount_bps', zero),
      ('against_no', text),
      ('against_date', 'TEXT'),
      ('reason', text),
      ('tcs_bps', zero),
      ('tds_bps', zero),
      ('tax_section', text),
      ('port_code', text),
      ('shipping_bill_no', text),
      ('shipping_bill_date', 'TEXT'),
      ('shipping_address', text),
      ('custom_fields_json', "TEXT NOT NULL DEFAULT '{}'"),
      ('early_discount_bps', zero),
      ('early_discount_days', zero),
      ('idempotency_key', 'TEXT'),
    ]) {
      ensureColumn(db, 'invoices', column, definition);
    }
    ensureColumn(db, 'invoice_items', 'description', text);
    ensureColumn(db, 'invoice_items', 'bill_discount_paise', zero);
    ensureColumn(db, 'invoice_items', 'cess_per_unit_paise', zero);
    ensureColumn(db, 'invoice_items', 'tax_kind', "TEXT NOT NULL DEFAULT 'taxable'");
    ensureColumn(db, 'invoice_items', 'is_charge', zero);
    // The entry this one undoes (a returned cheque), and what TDS was worked out on.
    ensureColumn(db, 'vouchers', 'reverses_id', 'TEXT REFERENCES vouchers(id) ON DELETE RESTRICT');
    ensureColumn(db, 'vouchers', 'tax_section', text);
    ensureColumn(db, 'vouchers', 'tax_rate_bps', zero);
    ensureColumn(db, 'vouchers', 'tax_base_paise', zero);

    db.execute('''
      CREATE TABLE IF NOT EXISTS payment_links (
        id TEXT PRIMARY KEY,
        voucher_id TEXT NOT NULL REFERENCES vouchers(id) ON DELETE RESTRICT,
        invoice_id TEXT NOT NULL REFERENCES invoices(id) ON DELETE RESTRICT,
        amount_paise INTEGER NOT NULL CHECK (amount_paise > 0),
        UNIQUE (voucher_id, invoice_id)
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS cheques (
        id TEXT PRIMARY KEY,
        is_received INTEGER NOT NULL,
        party_id TEXT NOT NULL REFERENCES parties(id) ON DELETE RESTRICT,
        voucher_id TEXT REFERENCES vouchers(id) ON DELETE RESTRICT,
        cheque_no TEXT NOT NULL DEFAULT '',
        bank_name TEXT NOT NULL DEFAULT '',
        amount_paise INTEGER NOT NULL CHECK (amount_paise > 0),
        cheque_date TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'in_hand',
        status_date TEXT NOT NULL,
        account_id TEXT REFERENCES accounts(id) ON DELETE RESTRICT,
        links_json TEXT NOT NULL DEFAULT '[]',
        note TEXT NOT NULL DEFAULT '',
        branch_id TEXT,
        created_at TEXT NOT NULL
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS recurring_bills (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        party_id TEXT NOT NULL REFERENCES parties(id) ON DELETE RESTRICT,
        draft_json TEXT NOT NULL,
        frequency TEXT NOT NULL DEFAULT 'monthly',
        next_run_date TEXT NOT NULL,
        anchor_day INTEGER NOT NULL,
        end_date TEXT,
        due_days INTEGER NOT NULL DEFAULT 0,
        is_active INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS gst_custom_rates (
        id TEXT PRIMARY KEY,
        rate_bps INTEGER NOT NULL CHECK (rate_bps BETWEEN 0 AND 10000),
        valid_from TEXT NOT NULL,
        valid_until TEXT
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS gstr2b_lines (
        id TEXT PRIMARY KEY,
        period TEXT NOT NULL,
        kind TEXT NOT NULL DEFAULT 'invoice',
        supplier_gstin TEXT NOT NULL,
        supplier_name TEXT NOT NULL DEFAULT '',
        doc_no TEXT NOT NULL,
        doc_date TEXT NOT NULL,
        total_paise INTEGER NOT NULL DEFAULT 0,
        taxable_paise INTEGER NOT NULL DEFAULT 0,
        cgst_paise INTEGER NOT NULL DEFAULT 0,
        sgst_paise INTEGER NOT NULL DEFAULT 0,
        igst_paise INTEGER NOT NULL DEFAULT 0,
        cess_paise INTEGER NOT NULL DEFAULT 0,
        itc_available INTEGER NOT NULL DEFAULT 1,
        reverse_charge INTEGER NOT NULL DEFAULT 0
      );
    ''');
    db.execute('CREATE TABLE IF NOT EXISTS app_settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);');
    db.execute('CREATE UNIQUE INDEX IF NOT EXISTS idx_invoices_idempotency ON invoices(idempotency_key);');
    db.execute('CREATE INDEX IF NOT EXISTS idx_payment_links_invoice ON payment_links(invoice_id);');
    db.execute('CREATE INDEX IF NOT EXISTS idx_vouchers_reverses ON vouchers(reverses_id);');
    db.execute('CREATE INDEX IF NOT EXISTS idx_vouchers_invoice ON vouchers(invoice_id);');
    db.execute('CREATE INDEX IF NOT EXISTS idx_invoices_type_date ON invoices(doc_type, invoice_date DESC);');
    db.execute('CREATE INDEX IF NOT EXISTS idx_gstr2b_period ON gstr2b_lines(period, supplier_gstin);');
  }

  static void _addV3Columns(CommonDatabase db) {
    ensureColumn(db, 'journal_lines', 'payment_mode', 'TEXT');
    ensureColumn(db, 'journal_lines', 'reference_no', "TEXT NOT NULL DEFAULT ''");
    ensureColumn(db, 'recurring_khata', 'anchor_day', 'INTEGER');
    ensureColumn(db, 'recurring_khata', 'end_date', 'TEXT');
    ensureColumn(db, 'recurring_khata', 'payment_mode', "TEXT NOT NULL DEFAULT 'credit'");
    ensureColumn(db, 'recurring_khata', 'account_id', 'TEXT');
    ensureColumn(db, 'entry_attachments', 'deleted_at', 'TEXT');
    ensureColumn(db, 'entry_attachments', 'deleted_by', 'TEXT');
    ensureColumn(db, 'parties', 'merged_into_id', 'TEXT');
  }

  /// Creates all tables of the current schema (strict INTEGER paise/milli-units/bps,
  /// ON DELETE RESTRICT everywhere on financial data, real double-entry `journal_lines`).
  static void createLatest(CommonDatabase db) {
    db.execute('PRAGMA foreign_keys = ON;');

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
        state_code TEXT NOT NULL DEFAULT '',
        gstin TEXT NOT NULL DEFAULT '',
        pan TEXT NOT NULL DEFAULT '',
        udyam_no TEXT NOT NULL DEFAULT '',
        upi_id TEXT NOT NULL DEFAULT '',
        bank_name TEXT NOT NULL DEFAULT '',
        bank_account_no TEXT NOT NULL DEFAULT '',
        bank_ifsc TEXT NOT NULL DEFAULT '',
        logo_base64 TEXT NOT NULL DEFAULT '',
        signature_base64 TEXT NOT NULL DEFAULT '',
        business_type TEXT NOT NULL DEFAULT 'wholesale',
        accounting_mode TEXT NOT NULL DEFAULT 'simple',
        gst_enabled INTEGER NOT NULL DEFAULT 1,
        gst_effective_date TEXT,
        composition_scheme INTEGER NOT NULL DEFAULT 0,
        currency_symbol TEXT NOT NULL DEFAULT '₹',
        indian_numbering INTEGER NOT NULL DEFAULT 1,
        date_format TEXT NOT NULL DEFAULT 'dd MMM yyyy',
        fy_start_month INTEGER NOT NULL DEFAULT 4,
        financial_year TEXT NOT NULL,
        period_locked_until TEXT,
        invoice_prefix TEXT NOT NULL DEFAULT 'INV',
        purchase_prefix TEXT NOT NULL DEFAULT 'PUR',
        payment_prefix TEXT NOT NULL DEFAULT 'PMT',
        receipt_prefix TEXT NOT NULL DEFAULT 'RCP',
        reset_series_per_fy INTEGER NOT NULL DEFAULT 1,
        allow_negative_stock INTEGER NOT NULL DEFAULT 1,
        inventory_enabled INTEGER NOT NULL DEFAULT 1,
        payroll_enabled INTEGER NOT NULL DEFAULT 0,
        multi_currency_enabled INTEGER NOT NULL DEFAULT 0,
        terms_and_notes TEXT NOT NULL DEFAULT 'Thank you for your business.',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS profiles (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        role TEXT NOT NULL DEFAULT 'owner',
        pin_hash TEXT NOT NULL DEFAULT '',
        pin_salt TEXT NOT NULL DEFAULT '',
        permissions_json TEXT NOT NULL DEFAULT '{}',
        is_active INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS financial_years (
        id TEXT PRIMARY KEY,
        label TEXT NOT NULL UNIQUE,
        start_date TEXT NOT NULL,
        end_date TEXT NOT NULL,
        is_closed INTEGER NOT NULL DEFAULT 0,
        closed_at TEXT,
        closed_by_profile_id TEXT REFERENCES profiles(id) ON DELETE RESTRICT
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS voucher_series (
        id TEXT PRIMARY KEY,
        voucher_type TEXT NOT NULL,
        fy_label TEXT NOT NULL,
        prefix TEXT NOT NULL,
        next_seq INTEGER NOT NULL DEFAULT 1,
        UNIQUE(voucher_type, fy_label)
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS accounts (
        id TEXT PRIMARY KEY,
        code TEXT NOT NULL UNIQUE,
        name TEXT NOT NULL,
        account_group TEXT NOT NULL,
        sub_group TEXT NOT NULL DEFAULT '',
        normal_side TEXT NOT NULL DEFAULT 'debit',
        is_system INTEGER NOT NULL DEFAULT 0,
        payment_account_type TEXT,
        account_number TEXT NOT NULL DEFAULT '',
        ifsc_code TEXT NOT NULL DEFAULT '',
        upi_id TEXT NOT NULL DEFAULT '',
        overdraft_limit_paise INTEGER NOT NULL DEFAULT 0,
        opening_balance_paise INTEGER NOT NULL DEFAULT 0,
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
        secondary_phones TEXT NOT NULL DEFAULT '',
        email TEXT NOT NULL DEFAULT '',
        billing_address TEXT NOT NULL DEFAULT '',
        shipping_address TEXT NOT NULL DEFAULT '',
        city TEXT NOT NULL DEFAULT '',
        state_code TEXT NOT NULL DEFAULT '',
        gstin TEXT NOT NULL DEFAULT '',
        pan TEXT NOT NULL DEFAULT '',
        udyam_no TEXT NOT NULL DEFAULT '',
        is_msme INTEGER NOT NULL DEFAULT 0,
        opening_balance_paise INTEGER NOT NULL DEFAULT 0,
        opening_balance_date TEXT,
        credit_limit_paise INTEGER NOT NULL DEFAULT 0,
        credit_limit_action TEXT NOT NULL DEFAULT 'warn',
        credit_days INTEGER NOT NULL DEFAULT 30,
        discount_bps INTEGER NOT NULL DEFAULT 0,
        party_group TEXT NOT NULL DEFAULT '',
        tags TEXT NOT NULL DEFAULT '',
        area_route TEXT NOT NULL DEFAULT '',
        category TEXT NOT NULL DEFAULT 'General',
        notes TEXT NOT NULL DEFAULT '',
        do_not_remind INTEGER NOT NULL DEFAULT 0,
        is_archived INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
    ''');

    db.execute(_invoicesDdl('invoices'));

    db.execute('''
      CREATE TABLE IF NOT EXISTS invoice_items (
        id TEXT PRIMARY KEY,
        invoice_id TEXT NOT NULL REFERENCES invoices(id) ON DELETE RESTRICT,
        sort_order INTEGER NOT NULL DEFAULT 0,
        item_id TEXT,
        item_name TEXT NOT NULL,
        hsn_sac TEXT NOT NULL DEFAULT '',
        quantity_milli INTEGER NOT NULL DEFAULT 1000,
        unit TEXT NOT NULL DEFAULT 'PCS',
        unit_price_paise INTEGER NOT NULL DEFAULT 0,
        discount_bps INTEGER NOT NULL DEFAULT 0,
        discount_flat_paise INTEGER NOT NULL DEFAULT 0,
        gst_rate_bps INTEGER NOT NULL DEFAULT 0,
        cess_rate_bps INTEGER NOT NULL DEFAULT 0,
        taxable_paise INTEGER NOT NULL DEFAULT 0,
        cgst_paise INTEGER NOT NULL DEFAULT 0,
        sgst_paise INTEGER NOT NULL DEFAULT 0,
        igst_paise INTEGER NOT NULL DEFAULT 0,
        cess_paise INTEGER NOT NULL DEFAULT 0,
        line_total_paise INTEGER NOT NULL DEFAULT 0
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS vouchers (
        id TEXT PRIMARY KEY,
        entry_seq INTEGER NOT NULL DEFAULT 0,
        idempotency_key TEXT UNIQUE,
        voucher_no TEXT NOT NULL,
        voucher_type TEXT NOT NULL,
        fy_label TEXT NOT NULL DEFAULT '',
        entry_date TEXT NOT NULL,
        due_date TEXT,
        party_id TEXT REFERENCES parties(id) ON DELETE RESTRICT,
        account_id TEXT REFERENCES accounts(id) ON DELETE RESTRICT,
        to_account_id TEXT REFERENCES accounts(id) ON DELETE RESTRICT,
        debit_paise INTEGER NOT NULL DEFAULT 0,
        credit_paise INTEGER NOT NULL DEFAULT 0,
        amount_paise INTEGER NOT NULL DEFAULT 0,
        taxable_paise INTEGER NOT NULL DEFAULT 0,
        cgst_paise INTEGER NOT NULL DEFAULT 0,
        sgst_paise INTEGER NOT NULL DEFAULT 0,
        igst_paise INTEGER NOT NULL DEFAULT 0,
        cess_paise INTEGER NOT NULL DEFAULT 0,
        gst_rate_bps INTEGER NOT NULL DEFAULT 0,
        is_interstate INTEGER NOT NULL DEFAULT 0,
        gst_applied INTEGER NOT NULL DEFAULT 0,
        payment_mode TEXT NOT NULL DEFAULT 'cash',
        reference_no TEXT NOT NULL DEFAULT '',
        category TEXT NOT NULL DEFAULT 'General',
        narration TEXT NOT NULL DEFAULT '',
        invoice_id TEXT REFERENCES invoices(id) ON DELETE RESTRICT,
        status TEXT NOT NULL DEFAULT 'active',
        version INTEGER NOT NULL DEFAULT 1,
        created_by_profile_id TEXT REFERENCES profiles(id) ON DELETE RESTRICT,
        deleted_at TEXT,
        deleted_by TEXT,
        delete_reason TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS journal_lines (
        id TEXT PRIMARY KEY,
        voucher_id TEXT NOT NULL REFERENCES vouchers(id) ON DELETE RESTRICT,
        account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE RESTRICT,
        party_id TEXT REFERENCES parties(id) ON DELETE RESTRICT,
        debit_paise INTEGER NOT NULL DEFAULT 0 CHECK (debit_paise >= 0),
        credit_paise INTEGER NOT NULL DEFAULT 0 CHECK (credit_paise >= 0),
        narration TEXT NOT NULL DEFAULT '',
        CHECK (NOT (debit_paise > 0 AND credit_paise > 0))
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS entity_versions (
        id TEXT PRIMARY KEY,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        version INTEGER NOT NULL,
        snapshot_json TEXT NOT NULL,
        changed_at TEXT NOT NULL,
        changed_by_profile_id TEXT,
        changed_by_name TEXT NOT NULL DEFAULT 'Owner',
        reason TEXT NOT NULL DEFAULT ''
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS audit_logs (
        id TEXT PRIMARY KEY,
        event_type TEXT NOT NULL,
        summary TEXT NOT NULL,
        entity_type TEXT,
        entity_id TEXT,
        profile_id TEXT,
        profile_name TEXT NOT NULL DEFAULT 'Owner',
        old_values_json TEXT,
        new_values_json TEXT,
        created_at TEXT NOT NULL
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS branches (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        code TEXT NOT NULL DEFAULT '',
        address TEXT NOT NULL DEFAULT '',
        state_code TEXT NOT NULL DEFAULT '',
        is_default INTEGER NOT NULL DEFAULT 0,
        is_archived INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS entry_attachments (
        id TEXT PRIMARY KEY,
        voucher_id TEXT NOT NULL REFERENCES vouchers(id) ON DELETE RESTRICT,
        file_name TEXT NOT NULL,
        mime_type TEXT NOT NULL DEFAULT 'application/octet-stream',
        attachment_type TEXT NOT NULL DEFAULT 'photo',
        data_base64 TEXT NOT NULL,
        size_bytes INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS entry_templates (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        voucher_type TEXT NOT NULL,
        amount_paise INTEGER NOT NULL DEFAULT 0,
        payment_mode TEXT NOT NULL DEFAULT 'cash',
        category TEXT NOT NULL DEFAULT 'General',
        narration TEXT NOT NULL DEFAULT '',
        qty_milli INTEGER,
        rate_paise INTEGER,
        unit TEXT NOT NULL DEFAULT 'PCS',
        created_at TEXT NOT NULL
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS recurring_khata (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        party_id TEXT REFERENCES parties(id) ON DELETE RESTRICT,
        voucher_type TEXT NOT NULL DEFAULT 'you_gave',
        amount_paise INTEGER NOT NULL DEFAULT 0,
        qty_milli INTEGER,
        rate_paise INTEGER,
        unit TEXT NOT NULL DEFAULT 'PCS',
        frequency TEXT NOT NULL DEFAULT 'daily',
        next_run_date TEXT NOT NULL,
        narration TEXT NOT NULL DEFAULT '',
        is_active INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS party_followups (
        id TEXT PRIMARY KEY,
        party_id TEXT NOT NULL REFERENCES parties(id) ON DELETE RESTRICT,
        log_type TEXT NOT NULL DEFAULT 'call',
        note TEXT NOT NULL DEFAULT '',
        promise_amount_paise INTEGER NOT NULL DEFAULT 0,
        follow_up_date TEXT,
        created_by_profile TEXT NOT NULL DEFAULT 'Owner',
        created_at TEXT NOT NULL
      );
    ''');

    // Safe additive column upgrades for existing v2 vaults
    ensureColumn(db, 'parties', 'photo_base64', "TEXT NOT NULL DEFAULT ''");
    ensureColumn(db, 'vouchers', 'branch_id', 'TEXT');
    ensureColumn(db, 'vouchers', 'qty_milli', 'INTEGER');
    ensureColumn(db, 'vouchers', 'unit', "TEXT NOT NULL DEFAULT ''");
    ensureColumn(db, 'vouchers', 'rate_paise', 'INTEGER');
    _addV3Columns(db);
    _addV4(db);
    _addV5(db);
    _addV6(db);
    _addV7(db);
    _addV8(db);
    _addV9(db);
    _createInvoiceNumberGuard(db);

    // Performance indexes (tuned for 100k+ vouchers & 5k+ parties §5 #15)
    db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vouchers_party_date ON vouchers(party_id, entry_date, entry_seq);',
    );
    db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vouchers_date_seq ON vouchers(entry_date DESC, entry_seq DESC);',
    );
    // The next free number is looked up for every entry.
    db.execute('DROP INDEX IF EXISTS idx_vouchers_type;');
    db.execute('CREATE INDEX IF NOT EXISTS idx_vouchers_type_no ON vouchers(voucher_type, voucher_no);');
    db.execute('CREATE INDEX IF NOT EXISTS idx_invoices_type_no ON invoices(doc_type, invoice_no);');
    db.execute(
      'CREATE INDEX IF NOT EXISTS idx_vouchers_account ON vouchers(account_id);',
    );
    db.execute(
      'CREATE INDEX IF NOT EXISTS idx_jlines_voucher ON journal_lines(voucher_id);',
    );
    db.execute(
      'CREATE INDEX IF NOT EXISTS idx_jlines_account ON journal_lines(account_id);',
    );
    db.execute(
      'CREATE INDEX IF NOT EXISTS idx_jlines_party ON journal_lines(party_id);',
    );
    db.execute(
      'CREATE INDEX IF NOT EXISTS idx_invoices_party ON invoices(party_id, invoice_date DESC);',
    );
    db.execute(
      'CREATE INDEX IF NOT EXISTS idx_invoice_items_inv ON invoice_items(invoice_id);',
    );
    db.execute(
      'CREATE INDEX IF NOT EXISTS idx_versions_entity ON entity_versions(entity_type, entity_id, version DESC);',
    );
    db.execute(
      'CREATE INDEX IF NOT EXISTS idx_audit_created ON audit_logs(created_at DESC);',
    );
    db.execute(
      'CREATE INDEX IF NOT EXISTS idx_attachments_voucher ON entry_attachments(voucher_id);',
    );
    db.execute(
      'CREATE INDEX IF NOT EXISTS idx_followups_party ON party_followups(party_id, created_at DESC);',
    );

    db.execute(
      "INSERT OR REPLACE INTO vault_meta(key, value) VALUES ('schema_version', ?), ('app_version', '0.2.0');",
      ['$kLedgerSchemaVersion'],
    );
  }

  /// Idempotently adds a column to an existing table if not already present.
  static void ensureColumn(
    CommonDatabase db,
    String table,
    String column,
    String definition,
  ) {
    final cols = db
        .select('PRAGMA table_info($table);')
        .map((r) => r['name'] as String)
        .toSet();
    if (!cols.contains(column)) {
      db.execute('ALTER TABLE $table ADD COLUMN $column $definition;');
    }
  }

  /// Seeds the default editable Indian Chart of Accounts (§3.7).
  static void seedDefaultChartOfAccounts(CommonDatabase db, {String? nowIso}) {
    final now = nowIso ?? DateTime.now().toIso8601String();
    final defaults = <(String code, String name, AccountGroup grp, String sub)>[
      (SystemAccountCodes.sundryDebtors, 'Sundry Debtors', AccountGroup.assets, 'Current Assets'),
      (SystemAccountCodes.inputCgst, 'Input CGST (ITC)', AccountGroup.assets, 'Duties & Taxes'),
      (SystemAccountCodes.inputSgst, 'Input SGST / UTGST (ITC)', AccountGroup.assets, 'Duties & Taxes'),
      (SystemAccountCodes.inputIgst, 'Input IGST (ITC)', AccountGroup.assets, 'Duties & Taxes'),
      (SystemAccountCodes.inputCess, 'Input GST Cess (ITC)', AccountGroup.assets, 'Duties & Taxes'),
      (SystemAccountCodes.tdsReceivable, 'TDS Receivable', AccountGroup.assets, 'Duties & Taxes'),
      (SystemAccountCodes.tcsReceivable, 'TCS Receivable', AccountGroup.assets, 'Duties & Taxes'),
      (SystemAccountCodes.inventoryAsset, 'Stock / Inventory', AccountGroup.assets, 'Current Assets'),
      (SystemAccountCodes.fixedAssets, 'Fixed Assets', AccountGroup.assets, 'Fixed Assets'),
      (SystemAccountCodes.accumulatedDepreciation, 'Depreciation Written Off So Far', AccountGroup.assets, 'Fixed Assets'),
      (SystemAccountCodes.loansGiven, 'Loans & Advances Given', AccountGroup.assets, 'Current Assets'),
      (SystemAccountCodes.prepaidExpenses, 'Prepaid Expenses', AccountGroup.assets, 'Current Assets'),
      (SystemAccountCodes.sundryCreditors, 'Sundry Creditors', AccountGroup.liabilities, 'Current Liabilities'),
      (SystemAccountCodes.outputCgst, 'Output CGST Payable', AccountGroup.liabilities, 'Duties & Taxes'),
      (SystemAccountCodes.outputSgst, 'Output SGST / UTGST Payable', AccountGroup.liabilities, 'Duties & Taxes'),
      (SystemAccountCodes.outputIgst, 'Output IGST Payable', AccountGroup.liabilities, 'Duties & Taxes'),
      (SystemAccountCodes.outputCess, 'Output GST Cess Payable', AccountGroup.liabilities, 'Duties & Taxes'),
      (SystemAccountCodes.tdsPayable, 'TDS / TCS Payable', AccountGroup.liabilities, 'Duties & Taxes'),
      (SystemAccountCodes.tcsPayable, 'TCS Payable', AccountGroup.liabilities, 'Duties & Taxes'),
      (SystemAccountCodes.reverseChargePayable, 'GST Payable, Reverse Charge', AccountGroup.liabilities, 'Duties & Taxes'),
      (SystemAccountCodes.loansTaken, 'Loans & Borrowings', AccountGroup.liabilities, 'Loans'),
      (SystemAccountCodes.accruedExpenses, 'Accrued Expenses', AccountGroup.liabilities, 'Current Liabilities'),
      (SystemAccountCodes.salaryPayable, 'Salary Owed to Staff', AccountGroup.liabilities, 'Current Liabilities'),
      (SystemAccountCodes.staffDuesPayable, 'PF, ESI and Professional Tax to Pay', AccountGroup.liabilities, 'Current Liabilities'),
      (SystemAccountCodes.incomeInAdvance, 'Income Received in Advance', AccountGroup.liabilities, 'Current Liabilities'),
      (SystemAccountCodes.provisions, 'Provisions', AccountGroup.liabilities, 'Current Liabilities'),
      (SystemAccountCodes.capital, 'Capital Account', AccountGroup.equity, 'Capital'),
      (SystemAccountCodes.openingBalanceEquity, 'Opening Balance Equity', AccountGroup.equity, 'Capital'),
      (SystemAccountCodes.drawings, 'Owner Drawings', AccountGroup.equity, 'Capital'),
      (SystemAccountCodes.retainedEarnings, 'Retained Earnings', AccountGroup.equity, 'Capital'),
      (SystemAccountCodes.suspense, 'Suspense Account', AccountGroup.equity, 'Suspense'),
      (SystemAccountCodes.sales, 'Sales Account', AccountGroup.income, 'Direct Income'),
      (SystemAccountCodes.salesReturn, 'Sales Returns & Allowances', AccountGroup.income, 'Direct Income'),
      (SystemAccountCodes.directIncome, 'Direct / Cash Income', AccountGroup.income, 'Indirect Income'),
      (SystemAccountCodes.interestIncome, 'Interest Income', AccountGroup.income, 'Indirect Income'),
      (SystemAccountCodes.roundOffIncome, 'Round-Off Income', AccountGroup.income, 'Indirect Income'),
      (SystemAccountCodes.discountReceived, 'Discount Received', AccountGroup.income, 'Indirect Income'),
      (SystemAccountCodes.assetProfit, 'Profit on Sale of Assets', AccountGroup.income, 'Indirect Income'),
      (SystemAccountCodes.currencyGain, 'Exchange Rate Gain', AccountGroup.income, 'Indirect Income'),
      (SystemAccountCodes.purchases, 'Purchase Account', AccountGroup.expenses, 'Direct Expenses'),
      (SystemAccountCodes.purchaseReturn, 'Purchase Returns', AccountGroup.expenses, 'Direct Expenses'),
      (SystemAccountCodes.operatingExpenses, 'Operating Expenses', AccountGroup.expenses, 'Indirect Expenses'),
      (SystemAccountCodes.rentAndUtilities, 'Rent & Utilities', AccountGroup.expenses, 'Indirect Expenses'),
      (SystemAccountCodes.salariesAndWages, 'Staff Salary & Wages', AccountGroup.expenses, 'Indirect Expenses'),
      (SystemAccountCodes.transportAndFreight, 'Transport & Freight', AccountGroup.expenses, 'Indirect Expenses'),
      (SystemAccountCodes.bankCharges, 'Bank Charges & Fees', AccountGroup.expenses, 'Indirect Expenses'),
      (SystemAccountCodes.depreciationExpense, 'Depreciation Expense', AccountGroup.expenses, 'Indirect Expenses'),
      (SystemAccountCodes.badDebtsExpense, 'Bad Debts Written Off', AccountGroup.expenses, 'Indirect Expenses'),
      (SystemAccountCodes.roundOffExpense, 'Round-Off Expense', AccountGroup.expenses, 'Indirect Expenses'),
      (SystemAccountCodes.discountAllowed, 'Discount Allowed', AccountGroup.expenses, 'Indirect Expenses'),
      (SystemAccountCodes.assetLoss, 'Loss on Sale of Assets', AccountGroup.expenses, 'Indirect Expenses'),
      (SystemAccountCodes.interestPaid, 'Interest Paid', AccountGroup.expenses, 'Indirect Expenses'),
      (SystemAccountCodes.staffSocialSecurity, 'Employer PF and ESI', AccountGroup.expenses, 'Indirect Expenses'),
      (SystemAccountCodes.currencyLoss, 'Exchange Rate Loss', AccountGroup.expenses, 'Indirect Expenses'),
    ];

    for (final a in defaults) {
      db.execute(
        '''
        INSERT OR IGNORE INTO accounts (
          id, code, name, account_group, sub_group, normal_side, is_system, created_at
        ) VALUES (?, ?, ?, ?, ?, ?, 1, ?);
        ''',
        [_uuid.v4(), a.$1, a.$2, a.$3.label, a.$4, a.$3.normalSide, now],
      );
    }
  }

  /// Carries v0.1 numbering over, so the next number follows the last one used in each series.
  static void _continueV1Numbering(CommonDatabase db, Map<String, Object?> v1Profile) {
    final next = <(String type, String fy), (int seq, String prefix)>{};
    void atLeast(String type, String fy, String prefix, int seq) {
      final cur = next[(type, fy)];
      if (cur == null || seq > cur.$1) next[(type, fy)] = (seq, prefix);
    }

    final numbered = RegExp(r'^([^/]+)/(\d{2})-(\d{2})/(\d+)$');
    for (final v in db.select("SELECT voucher_no, voucher_type FROM vouchers WHERE voucher_type != 'opening';")) {
      final m = numbered.firstMatch((v['voucher_no'] as String?) ?? '');
      if (m == null) continue;
      atLeast(v['voucher_type'] as String, '20${m[2]}-${m[3]}', m[1]!, int.parse(m[4]!) + 1);
    }
    // The stored counters also cover numbers whose entry was deleted in v0.1.
    final fy = v1Profile['financial_year'] as String?;
    if (fy != null) {
      final inv = (v1Profile['next_invoice_seq'] as num?)?.toInt() ?? 1;
      final pur = (v1Profile['next_purchase_seq'] as num?)?.toInt() ?? 1;
      if (inv > 1) atLeast('sale_invoice', fy, (v1Profile['invoice_prefix'] as String?) ?? 'INV', inv);
      if (pur > 1) atLeast('purchase_bill', fy, (v1Profile['purchase_prefix'] as String?) ?? 'PUR', pur);
    }
    for (final e in next.entries) {
      db.execute(
        'INSERT OR REPLACE INTO voucher_series (id, voucher_type, fy_label, prefix, next_seq) VALUES (?, ?, ?, ?, ?);',
        [_uuid.v4(), e.key.$1, e.key.$2, e.value.$2, e.value.$1],
      );
    }
  }

  /// Migrates a legacy v1 SQLite database (`REAL` money, `ledger_entries`) to Schema v2
  /// (`INTEGER` paise, double-entry `journal_lines`), verifying total Debits, Credits,
  /// Party net balances, and Account balances match before & after to the exact paisa (§3.1).
  ///
  /// Throws [VaultMigrationException] and rolls back completely on ANY discrepancy.
  static void migrateV1ToLatest(CommonDatabase db) {
    final version = detectSchemaVersion(db);
    if (version != 1) {
      throw VaultMigrationException('Cannot migrate unsupported schema version $version.');
    }

    db.execute('PRAGMA foreign_keys = OFF;');
    db.execute('BEGIN IMMEDIATE;');
    try {
      // 1. Capture pre-migration ground-truth totals in integer paise using round(x * 100)
      final preParties = db.select('SELECT * FROM parties;');
      final preEntries = db.select('SELECT * FROM ledger_entries ORDER BY entry_date ASC, created_at ASC;');
      final preAccounts = db.select('SELECT * FROM payment_accounts;');
      final preInvoices = db.select('SELECT * FROM invoices;');
      final preInvoiceItems = db.select('SELECT * FROM invoice_items;');
      final preProfileRows = db.select('SELECT * FROM business_profile WHERE id = 1;');
      final preAudit = db.select('SELECT * FROM audit_logs;');

      final expectedPartyNetPaise = <String, int>{};
      for (final p in preParties) {
        final pid = p['id'] as String;
        expectedPartyNetPaise[pid] = Money.fromLegacyDouble(
          ((p['opening_balance'] as num?) ?? 0).toDouble(),
        ).paise;
      }
      var expectedTotalDrPaise = 0;
      var expectedTotalCrPaise = 0;
      for (final e in preEntries) {
        final dr = Money.fromLegacyDouble(((e['debit_amount'] as num?) ?? 0).toDouble()).paise;
        final cr = Money.fromLegacyDouble(((e['credit_amount'] as num?) ?? 0).toDouble()).paise;
        expectedTotalDrPaise += dr;
        expectedTotalCrPaise += cr;
        final pid = e['party_id'] as String?;
        if (pid != null && expectedPartyNetPaise.containsKey(pid)) {
          expectedPartyNetPaise[pid] = expectedPartyNetPaise[pid]! + dr - cr;
        }
      }

      final expectedAccountPaise = <String, int>{
        for (final a in preAccounts)
          a['id'] as String:
              Money.fromLegacyDouble(((a['opening_balance'] as num?) ?? 0).toDouble()).paise,
      };
      void bump(Object? accountId, int paise) {
        if (accountId is String && expectedAccountPaise.containsKey(accountId)) {
          expectedAccountPaise[accountId] = expectedAccountPaise[accountId]! + paise;
        }
      }

      for (final e in preEntries) {
        final amt = Money.fromLegacyDouble(((e['amount'] as num?) ?? 0).toDouble()).paise;
        switch (e['voucher_type']) {
          case 'you_got' || 'cash_in':
            bump(e['account_id'], amt);
          case 'you_gave' || 'cash_out':
            bump(e['account_id'], -amt);
          case 'contra':
            bump(e['account_id'], -amt);
            bump(e['to_account_id'], amt);
        }
      }

      // 2. Rename legacy tables out of the way
      for (final t in [
        'business_profile',
        'payment_accounts',
        'parties',
        'invoices',
        'invoice_items',
        'ledger_entries',
        'audit_logs',
      ]) {
        db.execute('ALTER TABLE $t RENAME TO _v1_$t;');
      }

      // 3. Create the current tables + default Chart of Accounts. v0.1 did not stop two bills from
      // sharing a number, so the number guard goes on only after the old bills are in.
      createLatest(db);
      db.execute('DROP TRIGGER IF EXISTS trg_invoice_no_unique;');
      final now = DateTime.now().toIso8601String();
      seedDefaultChartOfAccounts(db, nowIso: now);

      String sysAcctId(String code) =>
          db.select('SELECT id FROM accounts WHERE code = ?;', [code]).first['id'] as String;

      // 4. Migrate business_profile
      String fyLabel = DateHelpers.currentFinancialYear();
      if (preProfileRows.isNotEmpty) {
        final r = preProfileRows.first;
        fyLabel = (r['financial_year'] as String?) ?? fyLabel;
        db.execute(
          '''
          INSERT INTO business_profile (
            id, business_name, owner_name, phone, email, address, city, state_code,
            gstin, pan, upi_id, gst_enabled, currency_symbol, indian_numbering,
            fy_start_month, financial_year, invoice_prefix, purchase_prefix,
            payment_prefix, receipt_prefix, terms_and_notes, created_at, updated_at
          ) VALUES (1, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 4, ?, ?, ?, ?, ?, ?, ?, ?);
          ''',
          [
            r['business_name'],
            r['owner_name'] ?? '',
            r['phone'] ?? '',
            r['email'] ?? '',
            r['address'] ?? '',
            r['city'] ?? '',
            r['state_code'] ?? '',
            r['gstin'] ?? '',
            r['pan'] ?? '',
            r['upi_id'] ?? '',
            r['gst_enabled'] ?? 1,
            r['currency_symbol'] ?? '₹',
            r['indian_numbering'] ?? 1,
            fyLabel,
            r['invoice_prefix'] ?? 'INV',
            r['purchase_prefix'] ?? 'PUR',
            r['payment_prefix'] ?? 'PMT',
            r['receipt_prefix'] ?? 'RCP',
            r['terms_and_notes'] ?? '',
            r['created_at'] ?? now,
            now,
          ],
        );
      }

      // Seed default Owner profile & active FY
      final ownerId = _uuid.v4();
      final ownerName = preProfileRows.isNotEmpty &&
              ((preProfileRows.first['owner_name'] as String?) ?? '').isNotEmpty
          ? preProfileRows.first['owner_name'] as String
          : 'Owner';
      db.execute(
        '''
        INSERT INTO profiles (id, name, role, permissions_json, is_active, created_at)
        VALUES (?, ?, 'owner', '{}', 1, ?);
        ''',
        [ownerId, ownerName, now],
      );
      final fyBounds = DateHelpers.financialYearBounds(fyLabel);
      db.execute(
        '''
        INSERT OR IGNORE INTO financial_years (id, label, start_date, end_date, is_closed)
        VALUES (?, ?, ?, ?, 0);
        ''',
        [_uuid.v4(), fyLabel, fyBounds.$1.toIso8601String(), fyBounds.$2.toIso8601String()],
      );

      // 5. Migrate payment_accounts into `accounts` + opening balance journal vouchers
      var seq = 0;
      var acctCodeNum = 1010;
      final openEqId = sysAcctId(SystemAccountCodes.openingBalanceEquity);
      for (final a in preAccounts) {
        final aid = a['id'] as String;
        final openPaise = Money.fromLegacyDouble(((a['opening_balance'] as num?) ?? 0).toDouble()).paise;
        final aType = (a['account_type'] as String?) ?? 'cash';
        final code = '${acctCodeNum++}';
        db.execute(
          '''
          INSERT INTO accounts (
            id, code, name, account_group, sub_group, normal_side, is_system,
            payment_account_type, account_number, ifsc_code, upi_id,
            opening_balance_paise, is_default, is_archived, created_at
          ) VALUES (?, ?, ?, 'Assets', 'Cash & Bank', 'debit', 0, ?, ?, ?, ?, ?, ?, ?, ?);
          ''',
          [
            aid,
            code,
            a['name'],
            aType,
            a['account_number'] ?? '',
            a['ifsc_code'] ?? '',
            a['upi_id'] ?? '',
            openPaise,
            a['is_default'] ?? 0,
            a['is_archived'] ?? 0,
            a['created_at'] ?? now,
          ],
        );

        if (openPaise != 0) {
          final vid = _uuid.v4();
          seq++;
          final absP = openPaise.abs();
          db.execute(
            '''
            INSERT INTO vouchers (
              id, entry_seq, voucher_no, voucher_type, fy_label, entry_date,
              account_id, debit_paise, credit_paise, amount_paise,
              narration, created_by_profile_id, created_at, updated_at
            ) VALUES (?, ?, ?, 'opening', ?, ?, ?, ?, ?, ?, 'Opening balance migrated from v1', ?, ?, ?);
            ''',
            [
              vid, seq, 'OPN-A-$seq', fyLabel, a['created_at'] ?? now,
              aid, openPaise > 0 ? absP : 0, openPaise < 0 ? absP : 0, absP,
              ownerId, now, now,
            ],
          );
          db.execute(
            'INSERT INTO journal_lines (id, voucher_id, account_id, debit_paise, credit_paise) VALUES (?, ?, ?, ?, ?);',
            [_uuid.v4(), vid, aid, openPaise > 0 ? absP : 0, openPaise < 0 ? absP : 0],
          );
          db.execute(
            'INSERT INTO journal_lines (id, voucher_id, account_id, debit_paise, credit_paise) VALUES (?, ?, ?, ?, ?);',
            [_uuid.v4(), vid, openEqId, openPaise < 0 ? absP : 0, openPaise > 0 ? absP : 0],
          );
        }
      }

      // 6. Migrate parties + party opening balances via journal_lines
      final debtorsId = sysAcctId(SystemAccountCodes.sundryDebtors);
      final creditorsId = sysAcctId(SystemAccountCodes.sundryCreditors);
      final partyTypes = <String, String>{};
      for (final p in preParties) {
        final pid = p['id'] as String;
        final pType = (p['party_type'] as String?) ?? 'customer';
        partyTypes[pid] = pType;
        final openPaise = Money.fromLegacyDouble(((p['opening_balance'] as num?) ?? 0).toDouble()).paise;
        final limitPaise = Money.fromLegacyDouble(((p['credit_limit'] as num?) ?? 0).toDouble()).paise;
        db.execute(
          '''
          INSERT INTO parties (
            id, name, party_type, phone, email, billing_address, city, state_code,
            gstin, pan, opening_balance_paise, credit_limit_paise, credit_days,
            category, notes, is_archived, created_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
          ''',
          [
            pid,
            p['name'],
            pType,
            p['phone'] ?? '',
            p['email'] ?? '',
            p['address'] ?? '',
            p['city'] ?? '',
            p['state_code'] ?? '',
            p['gstin'] ?? '',
            p['pan'] ?? '',
            openPaise,
            limitPaise,
            p['credit_days'] ?? 30,
            p['category'] ?? 'General',
            p['notes'] ?? '',
            p['is_archived'] ?? 0,
            p['created_at'] ?? now,
            p['updated_at'] ?? now,
          ],
        );

        if (openPaise != 0) {
          final vid = _uuid.v4();
          seq++;
          final absP = openPaise.abs();
          final ctrlAcct = pType == 'supplier' ? creditorsId : debtorsId;
          db.execute(
            '''
            INSERT INTO vouchers (
              id, entry_seq, voucher_no, voucher_type, fy_label, entry_date,
              party_id, debit_paise, credit_paise, amount_paise,
              narration, created_by_profile_id, created_at, updated_at
            ) VALUES (?, ?, ?, 'opening', ?, ?, ?, ?, ?, ?, 'Opening balance b/f', ?, ?, ?);
            ''',
            [
              vid, seq, 'OPN-P-$seq', fyLabel, p['created_at'] ?? now,
              pid, openPaise > 0 ? absP : 0, openPaise < 0 ? absP : 0, absP,
              ownerId, now, now,
            ],
          );
          db.execute(
            'INSERT INTO journal_lines (id, voucher_id, account_id, party_id, debit_paise, credit_paise) VALUES (?, ?, ?, ?, ?, ?);',
            [_uuid.v4(), vid, ctrlAcct, pid, openPaise > 0 ? absP : 0, openPaise < 0 ? absP : 0],
          );
          db.execute(
            'INSERT INTO journal_lines (id, voucher_id, account_id, debit_paise, credit_paise) VALUES (?, ?, ?, ?, ?);',
            [_uuid.v4(), vid, openEqId, openPaise < 0 ? absP : 0, openPaise > 0 ? absP : 0],
          );
        }
      }

      // 7. Migrate invoices & invoice_items
      for (final inv in preInvoices) {
        final d = DateTime.tryParse((inv['invoice_date'] as String?) ?? '') ?? DateTime.now();
        final invFy = DateHelpers.financialYearForDate(d);
        final grand = Money.fromLegacyDouble(((inv['grand_total'] as num?) ?? 0).toDouble()).paise;
        final paid = Money.fromLegacyDouble(((inv['paid_amount'] as num?) ?? 0).toDouble()).paise;
        final status = paid >= grand && grand > 0
            ? 'paid'
            : (paid > 0 ? 'partly_paid' : 'sent');
        db.execute(
          '''
          INSERT INTO invoices (
            id, invoice_no, doc_type, status, party_id, invoice_date, due_date,
            fy_label, place_of_supply_code, gst_applied, is_interstate, is_tax_inclusive,
            subtotal_paise, discount_paise, taxable_paise,
            cgst_paise, sgst_paise, igst_paise, cess_paise, round_off_paise,
            grand_total_paise, paid_paise, payment_mode, account_id, notes,
            ledger_entry_id, created_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
          ''',
          [
            inv['id'],
            inv['invoice_no'],
            inv['invoice_type'],
            status,
            inv['party_id'],
            inv['invoice_date'],
            inv['due_date'],
            invFy,
            inv['place_of_supply_code'] ?? '',
            inv['gst_applied'] ?? 0,
            inv['is_interstate'] ?? 0,
            inv['is_tax_inclusive'] ?? 0,
            Money.fromLegacyDouble(((inv['subtotal'] as num?) ?? 0).toDouble()).paise,
            Money.fromLegacyDouble(((inv['discount_amount'] as num?) ?? 0).toDouble()).paise,
            Money.fromLegacyDouble(((inv['taxable_amount'] as num?) ?? 0).toDouble()).paise,
            Money.fromLegacyDouble(((inv['cgst_total'] as num?) ?? 0).toDouble()).paise,
            Money.fromLegacyDouble(((inv['sgst_total'] as num?) ?? 0).toDouble()).paise,
            Money.fromLegacyDouble(((inv['igst_total'] as num?) ?? 0).toDouble()).paise,
            Money.fromLegacyDouble(((inv['cess_total'] as num?) ?? 0).toDouble()).paise,
            Money.fromLegacyDouble(((inv['round_off'] as num?) ?? 0).toDouble()).paise,
            grand,
            paid,
            inv['payment_mode'] ?? 'credit',
            inv['account_id'],
            inv['notes'] ?? '',
            inv['ledger_entry_id'],
            inv['created_at'] ?? now,
            inv['updated_at'] ?? now,
          ],
        );
      }

      for (final it in preInvoiceItems) {
        db.execute(
          '''
          INSERT INTO invoice_items (
            id, invoice_id, sort_order, item_name, hsn_sac, quantity_milli, unit,
            unit_price_paise, discount_bps, gst_rate_bps, cess_rate_bps,
            taxable_paise, cgst_paise, sgst_paise, igst_paise, cess_paise, line_total_paise
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
          ''',
          [
            it['id'],
            it['invoice_id'],
            it['sort_order'] ?? 0,
            it['item_name'],
            it['hsn_sac'] ?? '',
            QtyMilli.fromLegacyDouble(((it['quantity'] as num?) ?? 1).toDouble()).milli,
            it['unit'] ?? 'PCS',
            Money.fromLegacyDouble(((it['unit_price'] as num?) ?? 0).toDouble()).paise,
            RateBps.fromLegacyPercent(((it['discount_percent'] as num?) ?? 0).toDouble()).bps,
            RateBps.fromLegacyPercent(((it['gst_rate'] as num?) ?? 0).toDouble()).bps,
            RateBps.fromLegacyPercent(((it['cess_rate'] as num?) ?? 0).toDouble()).bps,
            Money.fromLegacyDouble(((it['taxable_value'] as num?) ?? 0).toDouble()).paise,
            Money.fromLegacyDouble(((it['cgst_amount'] as num?) ?? 0).toDouble()).paise,
            Money.fromLegacyDouble(((it['sgst_amount'] as num?) ?? 0).toDouble()).paise,
            Money.fromLegacyDouble(((it['igst_amount'] as num?) ?? 0).toDouble()).paise,
            Money.fromLegacyDouble(((it['cess_amount'] as num?) ?? 0).toDouble()).paise,
            Money.fromLegacyDouble(((it['line_total'] as num?) ?? 0).toDouble()).paise,
          ],
        );
      }

      // 8. Migrate ledger_entries -> vouchers + balanced double-entry journal_lines
      final salesId = sysAcctId(SystemAccountCodes.sales);
      final purchasesId = sysAcctId(SystemAccountCodes.purchases);
      final directIncId = sysAcctId(SystemAccountCodes.directIncome);
      final opExpId = sysAcctId(SystemAccountCodes.operatingExpenses);
      final outCgstId = sysAcctId(SystemAccountCodes.outputCgst);
      final outSgstId = sysAcctId(SystemAccountCodes.outputSgst);
      final outIgstId = sysAcctId(SystemAccountCodes.outputIgst);
      final outCessId = sysAcctId(SystemAccountCodes.outputCess);
      final inCgstId = sysAcctId(SystemAccountCodes.inputCgst);
      final inSgstId = sysAcctId(SystemAccountCodes.inputSgst);
      final inIgstId = sysAcctId(SystemAccountCodes.inputIgst);
      final inCessId = sysAcctId(SystemAccountCodes.inputCess);
      final roundIncId = sysAcctId(SystemAccountCodes.roundOffIncome);
      final roundExpId = sysAcctId(SystemAccountCodes.roundOffExpense);
      final suspenseId = sysAcctId(SystemAccountCodes.suspense);

      for (final e in preEntries) {
        final vid = e['id'] as String;
        seq++;
        final vType = VoucherType.fromValue(e['voucher_type'] as String?);
        final dr = Money.fromLegacyDouble(((e['debit_amount'] as num?) ?? 0).toDouble()).paise;
        final cr = Money.fromLegacyDouble(((e['credit_amount'] as num?) ?? 0).toDouble()).paise;
        final amt = Money.fromLegacyDouble(((e['amount'] as num?) ?? 0).toDouble()).paise;
        final taxable = Money.fromLegacyDouble(((e['taxable_amount'] as num?) ?? 0).toDouble()).paise;
        final cgst = Money.fromLegacyDouble(((e['cgst_amount'] as num?) ?? 0).toDouble()).paise;
        final sgst = Money.fromLegacyDouble(((e['sgst_amount'] as num?) ?? 0).toDouble()).paise;
        final igst = Money.fromLegacyDouble(((e['igst_amount'] as num?) ?? 0).toDouble()).paise;
        final cess = Money.fromLegacyDouble(((e['cess_amount'] as num?) ?? 0).toDouble()).paise;
        final pid = e['party_id'] as String?;
        // v0.1 never counted an entry without an account in any cash balance, so it must not land in cash.
        final aid = (e['account_id'] as String?) ?? suspenseId;
        final toAid = e['to_account_id'] as String?;
        final d = DateTime.tryParse((e['entry_date'] as String?) ?? '') ?? DateTime.now();
        final vFy = DateHelpers.financialYearForDate(d);

        db.execute(
          '''
          INSERT INTO vouchers (
            id, entry_seq, voucher_no, voucher_type, fy_label, entry_date, due_date,
            party_id, account_id, to_account_id, debit_paise, credit_paise, amount_paise,
            taxable_paise, cgst_paise, sgst_paise, igst_paise, cess_paise,
            gst_rate_bps, is_interstate, gst_applied, payment_mode, reference_no,
            category, narration, invoice_id, created_by_profile_id, created_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
          ''',
          [
            vid, seq, e['voucher_no'], vType.value, vFy, e['entry_date'], e['due_date'],
            pid, e['account_id'], toAid, dr, cr, amt,
            taxable, cgst, sgst, igst, cess,
            RateBps.fromLegacyPercent(((e['gst_rate'] as num?) ?? 0).toDouble()).bps,
            e['is_interstate'] ?? 0, e['gst_applied'] ?? 0,
            e['payment_mode'] ?? 'cash', e['reference_no'] ?? '',
            e['category'] ?? 'General', e['narration'] ?? '',
            e['invoice_id'], ownerId, e['created_at'] ?? now, e['updated_at'] ?? now,
          ],
        );

        final partyCtrlAcct = (pid != null && partyTypes[pid] == 'supplier')
            ? creditorsId
            : debtorsId;

        void post(String acct, int dP, int cP, {String? pId}) {
          if (dP == 0 && cP == 0) return;
          db.execute(
            'INSERT INTO journal_lines (id, voucher_id, account_id, party_id, debit_paise, credit_paise) VALUES (?, ?, ?, ?, ?, ?);',
            [_uuid.v4(), vid, acct, pId, dP, cP],
          );
        }

        switch (vType) {
          case VoucherType.saleInvoice:
            post(partyCtrlAcct, amt, 0, pId: pid);
            final sumCredit = taxable + cgst + sgst + igst + cess;
            post(salesId, 0, taxable > 0 ? taxable : amt);
            if (taxable > 0) {
              post(outCgstId, 0, cgst);
              post(outSgstId, 0, sgst);
              post(outIgstId, 0, igst);
              post(outCessId, 0, cess);
              final diff = amt - sumCredit;
              if (diff > 0) post(roundIncId, 0, diff);
              if (diff < 0) post(roundExpId, -diff, 0);
            }
          case VoucherType.purchaseBill:
            post(partyCtrlAcct, 0, amt, pId: pid);
            final sumDebit = taxable + cgst + sgst + igst + cess;
            post(purchasesId, taxable > 0 ? taxable : amt, 0);
            if (taxable > 0) {
              post(inCgstId, cgst, 0);
              post(inSgstId, sgst, 0);
              post(inIgstId, igst, 0);
              post(inCessId, cess, 0);
              final diff = amt - sumDebit;
              if (diff > 0) post(roundExpId, diff, 0);
              if (diff < 0) post(roundIncId, 0, -diff);
            }
          case VoucherType.youGave:
            post(partyCtrlAcct, amt, 0, pId: pid);
            post(aid, 0, amt);
          case VoucherType.youGot:
            post(aid, amt, 0);
            post(partyCtrlAcct, 0, amt, pId: pid);
          case VoucherType.cashIn:
            post(aid, amt, 0);
            post(directIncId, 0, amt);
          case VoucherType.cashOut:
            post(opExpId, amt, 0);
            post(aid, 0, amt);
          case VoucherType.contra:
            post(toAid ?? aid, amt, 0);
            post(aid, 0, amt);
          case VoucherType.debitNote:
            post(partyCtrlAcct, amt, 0, pId: pid);
            post(sysAcctId(SystemAccountCodes.purchaseReturn), 0, amt);
          case VoucherType.creditNote:
            post(sysAcctId(SystemAccountCodes.salesReturn), amt, 0);
            post(partyCtrlAcct, 0, amt, pId: pid);
          default:
            if (dr > 0) {
              post(pid != null ? partyCtrlAcct : opExpId, dr, 0, pId: pid);
              post(aid, 0, dr);
            } else if (cr > 0) {
              post(aid, cr, 0);
              post(pid != null ? partyCtrlAcct : directIncId, 0, cr, pId: pid);
            }
        }
      }

      // 9. Migrate audit_logs
      for (final a in preAudit) {
        db.execute(
          '''
          INSERT INTO audit_logs (id, event_type, summary, entity_type, entity_id, profile_name, created_at)
          VALUES (?, ?, ?, ?, ?, 'Owner', ?);
          ''',
          [a['id'], a['event_type'], a['summary'], a['entity_type'], a['entity_id'], a['created_at']],
        );
      }

      db.execute(
        "INSERT OR REPLACE INTO vault_meta(key, value) VALUES ('next_entry_seq', ?);",
        ['${seq + 1}'],
      );
      _continueV1Numbering(db, preProfileRows.isEmpty ? const {} : preProfileRows.first);
      _createInvoiceNumberGuard(db);
      db.execute('''
        UPDATE parties SET opening_balance_date = (
          SELECT v.entry_date FROM vouchers v WHERE v.party_id = parties.id AND v.voucher_type = 'opening' LIMIT 1
        );
      ''');

      // 10. STRICT VERIFICATION (§3.1): Refuse migration if ANY total or party balance differs!
      final postDr = ((db.select(
        "SELECT COALESCE(SUM(debit_paise), 0) AS s FROM vouchers WHERE voucher_type != 'opening';",
      ).first['s'] as num)).toInt();
      final postCr = ((db.select(
        "SELECT COALESCE(SUM(credit_paise), 0) AS s FROM vouchers WHERE voucher_type != 'opening';",
      ).first['s'] as num)).toInt();

      if (postDr != expectedTotalDrPaise || postCr != expectedTotalCrPaise) {
        throw VaultMigrationException(
          'Migration verification failed: voucher totals mismatch (pre Dr=$expectedTotalDrPaise/Cr=$expectedTotalCrPaise vs post Dr=$postDr/Cr=$postCr). Original v1 file left untouched.',
        );
      }

      // Verify double-entry sum(debit) == sum(credit) across ALL journal_lines
      final jlTotals = db.select(
        'SELECT COALESCE(SUM(debit_paise), 0) AS dr, COALESCE(SUM(credit_paise), 0) AS cr FROM journal_lines;',
      ).first;
      if (((jlTotals['dr'] as num)).toInt() != ((jlTotals['cr'] as num)).toInt()) {
        throw const VaultMigrationException(
          'Migration verification failed: journal lines are unbalanced.',
        );
      }

      // Verify every single party net balance matches pre-migration rounded paise!
      for (final entry in expectedPartyNetPaise.entries) {
        final actual = ((db.select(
          'SELECT COALESCE(SUM(debit_paise - credit_paise), 0) AS net FROM journal_lines WHERE party_id = ?;',
          [entry.key],
        ).first['net'] as num)).toInt();
        if (actual != entry.value) {
          throw VaultMigrationException(
            'Migration verification failed for party ${entry.key}: expected ${entry.value} paise, got $actual paise.',
          );
        }
      }

      // v0.1 had one more truth to keep: each cash/bank balance.
      for (final entry in expectedAccountPaise.entries) {
        final actual = ((db.select(
          'SELECT COALESCE(SUM(debit_paise - credit_paise), 0) AS net FROM journal_lines WHERE account_id = ?;',
          [entry.key],
        ).first['net'] as num)).toInt();
        if (actual != entry.value) {
          throw VaultMigrationException(
            'Migration verification failed for account ${entry.key}: expected ${entry.value} paise, got $actual paise.',
          );
        }
      }

      _linkPaymentsToTheirBills(db);

      // 11. Drop temporary renamed v1 tables & record migration audit event
      for (final t in [
        'audit_logs',
        'ledger_entries',
        'invoice_items',
        'invoices',
        'parties',
        'payment_accounts',
        'business_profile',
      ]) {
        db.execute('DROP TABLE IF EXISTS _v1_$t;');
      }

      db.execute(
        '''
        INSERT INTO audit_logs (id, event_type, summary, profile_id, profile_name, created_at)
        VALUES (?, 'SCHEMA_MIGRATED', 'Migrated vault database from v1 (REAL) to v$kLedgerSchemaVersion (integer paise + double-entry); all totals verified.', ?, ?, ?);
        ''',
        [_uuid.v4(), ownerId, ownerName, now],
      );

      db.execute('COMMIT;');
      db.execute('PRAGMA foreign_keys = ON;');
    } catch (e) {
      try {
        db.execute('ROLLBACK;');
      } catch (_) {}
      db.execute('PRAGMA foreign_keys = ON;');
      if (e is VaultMigrationException) rethrow;
      throw VaultMigrationException('v1 → v2 migration failed: $e');
    }
  }
}
