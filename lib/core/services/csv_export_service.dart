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
      'Party Name,Type,Phone,City,State Code,GSTIN,Opening Balance,Total Debit (Dr),Total Credit (Cr),Net Balance,Status,Credit Limit,Area/Route',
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
          p.openingBalance.toInputString(),
          s.totalDebit.toInputString(),
          s.totalCredit.toInputString(),
          s.netBalance.toInputString(),
          status,
          p.creditLimit.toInputString(),
          p.areaRoute,
        ].map(_esc).join(','),
      );
    }
    return Uint8List.fromList(utf8.encode(buf.toString()));
  }

  static Uint8List exportDaybookCsv(List<LedgerEntry> entries) {
    final buf = StringBuffer();
    buf.writeln(
      'Date,Voucher No,Type,FY,Party,Account,Payment Mode,Debit (Dr),Credit (Cr),Taxable,CGST,SGST,IGST,Cess,Category,Reference,Narration,Version',
    );
    for (final e in entries) {
      buf.writeln(
        [
          DateHelpers.isoDate.format(e.entryDate),
          e.voucherNo,
          e.voucherType.label,
          e.fyLabel,
          e.partyName ?? '',
          e.accountName ?? '',
          e.paymentMode.label,
          e.debitAmount.toInputString(),
          e.creditAmount.toInputString(),
          e.taxableAmount.toInputString(),
          e.cgstAmount.toInputString(),
          e.sgstAmount.toInputString(),
          e.igstAmount.toInputString(),
          e.cessAmount.toInputString(),
          e.category,
          e.referenceNo,
          e.narration,
          'v${e.version}',
        ].map(_esc).join(','),
      );
    }
    return Uint8List.fromList(utf8.encode(buf.toString()));
  }

  static Uint8List exportGstSummaryCsv(GstSummaryReport report) {
    final buf = StringBuffer();
    buf.writeln(
      'Section,GST Rate %,Invoices,Taxable Value,CGST,SGST/UTGST,IGST,Cess,Total Tax',
    );
    for (final b in report.outwardRateBuckets) {
      buf.writeln(
        [
          'Outward (GSTR-1)',
          b.rate.format(),
          b.invoiceCount,
          b.taxableValue.toInputString(),
          b.cgst.toInputString(),
          b.sgst.toInputString(),
          b.igst.toInputString(),
          b.cess.toInputString(),
          b.totalTax.toInputString(),
        ].map(_esc).join(','),
      );
    }
    for (final b in report.inwardRateBuckets) {
      buf.writeln(
        [
          'Inward ITC (GSTR-2)',
          b.rate.format(),
          b.invoiceCount,
          b.taxableValue.toInputString(),
          b.cgst.toInputString(),
          b.sgst.toInputString(),
          b.igst.toInputString(),
          b.cess.toInputString(),
          b.totalTax.toInputString(),
        ].map(_esc).join(','),
      );
    }
    buf.writeln('');
    buf.writeln('HSN/SAC,Qty,Unit,Taxable Value,CGST,SGST,IGST,Cess,Total Tax');
    for (final h in report.hsnRows) {
      buf.writeln(
        [
          h.hsnSac,
          h.quantity.format(),
          h.unit,
          h.taxableValue.toInputString(),
          h.cgst.toInputString(),
          h.sgst.toInputString(),
          h.igst.toInputString(),
          h.cess.toInputString(),
          h.totalTax.toInputString(),
        ].map(_esc).join(','),
      );
    }
    return Uint8List.fromList(utf8.encode(buf.toString()));
  }
}
