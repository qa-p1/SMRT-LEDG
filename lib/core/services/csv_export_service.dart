import 'dart:convert';
import 'dart:typed_data';

import '../models/ledger_entry.dart';
import '../models/party.dart';
import '../models/report_models.dart';
import '../utils/date_helpers.dart';

class CsvExportService {
  static String _esc(Object? value) {
    final s = (value ?? '').toString();
    if (s.contains(',') || s.contains('"') || s.contains('\n')) {
      return '"${s.replaceAll('"', '""')}"';
    }
    return s;
  }

  static Uint8List exportPartiesCsv(List<PartySummary> parties) {
    final buf = StringBuffer();
    buf.writeln(
      'Party Name,Type,Phone,City,State Code,GSTIN,Opening Balance,Total Debit (Dr),Total Credit (Cr),Net Balance,Status,Credit Limit',
    );
    for (final s in parties) {
      final p = s.party;
      final status = s.isReceivable
          ? 'To Collect (Dr)'
          : s.isPayable
              ? 'To Pay (Cr)'
              : 'Settled';
      buf.writeln(
        [
          p.name,
          p.partyType.label,
          p.phone,
          p.city,
          p.stateCode,
          p.gstin,
          p.openingBalance.toStringAsFixed(2),
          s.totalDebit.toStringAsFixed(2),
          s.totalCredit.toStringAsFixed(2),
          s.netBalance.toStringAsFixed(2),
          status,
          p.creditLimit.toStringAsFixed(2),
        ].map(_esc).join(','),
      );
    }
    return Uint8List.fromList(utf8.encode(buf.toString()));
  }

  static Uint8List exportDaybookCsv(List<LedgerEntry> entries) {
    final buf = StringBuffer();
    buf.writeln(
      'Date,Voucher No,Type,Party,Account,Payment Mode,Debit (Dr),Credit (Cr),Taxable,CGST,SGST,IGST,Category,Reference,Narration',
    );
    for (final e in entries) {
      buf.writeln(
        [
          DateHelpers.isoDate.format(e.entryDate),
          e.voucherNo,
          e.voucherType.label,
          e.partyName ?? '',
          e.accountName ?? '',
          e.paymentMode.label,
          e.debitAmount.toStringAsFixed(2),
          e.creditAmount.toStringAsFixed(2),
          e.taxableAmount.toStringAsFixed(2),
          e.cgstAmount.toStringAsFixed(2),
          e.sgstAmount.toStringAsFixed(2),
          e.igstAmount.toStringAsFixed(2),
          e.category,
          e.referenceNo,
          e.narration,
        ].map(_esc).join(','),
      );
    }
    return Uint8List.fromList(utf8.encode(buf.toString()));
  }

  static Uint8List exportGstSummaryCsv(GstSummaryReport report) {
    final buf = StringBuffer();
    buf.writeln('Section,GST Rate %,Invoices,Taxable Value,CGST,SGST,IGST,Cess,Total Tax');
    for (final b in report.outwardRateBuckets) {
      buf.writeln(
        [
          'Outward (GSTR-1)',
          '${b.rate.toStringAsFixed(1)}%',
          b.invoiceCount,
          b.taxableValue.toStringAsFixed(2),
          b.cgst.toStringAsFixed(2),
          b.sgst.toStringAsFixed(2),
          b.igst.toStringAsFixed(2),
          b.cess.toStringAsFixed(2),
          b.totalTax.toStringAsFixed(2),
        ].map(_esc).join(','),
      );
    }
    for (final b in report.inwardRateBuckets) {
      buf.writeln(
        [
          'Inward ITC (GSTR-2)',
          '${b.rate.toStringAsFixed(1)}%',
          b.invoiceCount,
          b.taxableValue.toStringAsFixed(2),
          b.cgst.toStringAsFixed(2),
          b.sgst.toStringAsFixed(2),
          b.igst.toStringAsFixed(2),
          b.cess.toStringAsFixed(2),
          b.totalTax.toStringAsFixed(2),
        ].map(_esc).join(','),
      );
    }
    buf.writeln('');
    buf.writeln('HSN/SAC,Qty,Unit,Taxable Value,CGST,SGST,IGST,Total Tax');
    for (final h in report.hsnRows) {
      buf.writeln(
        [
          h.hsnSac,
          h.quantity,
          h.unit,
          h.taxableValue.toStringAsFixed(2),
          h.cgst.toStringAsFixed(2),
          h.sgst.toStringAsFixed(2),
          h.igst.toStringAsFixed(2),
          h.totalTax.toStringAsFixed(2),
        ].map(_esc).join(','),
      );
    }
    return Uint8List.fromList(utf8.encode(buf.toString()));
  }
}
