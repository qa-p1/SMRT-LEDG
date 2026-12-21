import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/business_profile.dart';
import '../models/ledger_entry.dart';
import '../models/money.dart';
import '../models/party.dart';
import '../models/report_models.dart';
import '../utils/date_helpers.dart';
import 'bill_pdf.dart';

class PdfExportService {
  static pw.Font? _regularFont;
  static pw.Font? _boldFont;

  static Future<pw.ThemeData> theme() async {
    try {
      _regularFont ??= pw.Font.ttf(
        await rootBundle.load('assets/fonts/NotoSans-Regular.ttf'),
      );
      _boldFont ??= pw.Font.ttf(
        await rootBundle.load('assets/fonts/NotoSans-Bold.ttf'),
      );
      return pw.ThemeData.withFont(base: _regularFont!, bold: _boldFont!);
    } catch (_) {
      return pw.ThemeData.base();
    }
  }

  static final _brandTeal = PdfColor.fromHex('#0F3D3E');
  static final _emerald = PdfColor.fromHex('#0D7A5F');
  static final _crimson = PdfColor.fromHex('#C83E3B');
  static final _muted = PdfColor.fromHex('#5A6562');
  static final _border = PdfColor.fromHex('#DCDAD0');
  static final _tint = PdfColor.fromHex('#F6F5F1');

  static Future<Uint8List> generatePartyStatementPdf({
    required BusinessProfile business,
    required PartySummary partySummary,
    required List<RunningLedgerRow> rows,
  }) async {
    final theme = await PdfExportService.theme();
    final pdf = pw.Document(theme: theme);
    final party = partySummary.party;
    final chronological = rows.reversed.toList();

    String fmt(Money v) => v.format(
          symbol: business.currencySymbol,
          indianGrouping: business.indianNumbering,
        );

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        footer: (context) => pw.Container(
          alignment: pw.Alignment.centerRight,
          padding: const pw.EdgeInsets.only(top: 8),
          decoration: pw.BoxDecoration(
            border: pw.Border(top: pw.BorderSide(color: _border, width: 0.6)),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                'Made with SMRT Ledger',
                style: pw.TextStyle(fontSize: 8, color: _muted),
              ),
              pw.Text(
                'Page ${context.pageNumber} of ${context.pagesCount}',
                style: pw.TextStyle(fontSize: 8, color: _muted),
              ),
            ],
          ),
        ),
        build: (context) => [
          pw.Container(
            padding: const pw.EdgeInsets.all(16),
            decoration: pw.BoxDecoration(
              color: _brandTeal,
              borderRadius: pw.BorderRadius.circular(8),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      business.businessName,
                      style: pw.TextStyle(
                        color: PdfColors.white,
                        fontSize: 16,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    if (business.address.isNotEmpty || business.city.isNotEmpty)
                      pw.Text(
                        [business.address, business.city]
                            .where((e) => e.isNotEmpty)
                            .join(', '),
                        style: const pw.TextStyle(
                          color: PdfColors.grey200,
                          fontSize: 9,
                        ),
                      ),
                    if (business.gstEnabled && business.gstin.isNotEmpty)
                      pw.Text(
                        'GSTIN: ${business.gstin}',
                        style: const pw.TextStyle(
                          color: PdfColors.grey200,
                          fontSize: 9,
                        ),
                      ),
                  ],
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(
                      'PARTY LEDGER STATEMENT',
                      style: pw.TextStyle(
                        color: PdfColors.white,
                        fontSize: 11,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    pw.SizedBox(height: 2),
                    pw.Text(
                      'As of ${DateHelpers.shortDate.format(DateTime.now())}',
                      style: const pw.TextStyle(
                        color: PdfColors.grey200,
                        fontSize: 9,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 14),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                flex: 3,
                child: pw.Container(
                  padding: const pw.EdgeInsets.all(10),
                  decoration: pw.BoxDecoration(
                    color: _tint,
                    borderRadius: pw.BorderRadius.circular(6),
                    border: pw.Border.all(color: _border, width: 0.6),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'PARTY ACCOUNT',
                        style: pw.TextStyle(
                          fontSize: 7.5,
                          color: _muted,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.SizedBox(height: 3),
                      pw.Text(
                        party.name,
                        style: pw.TextStyle(
                          fontSize: 12,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      if (party.phone.isNotEmpty)
                        pw.Text('Phone: ${party.phone}',
                            style: const pw.TextStyle(fontSize: 9)),
                      if (party.city.isNotEmpty)
                        pw.Text(
                          '${party.city}${party.state != null ? ", ${party.state!.name}" : ""}',
                          style: const pw.TextStyle(fontSize: 9),
                        ),
                      if (business.gstEnabled && party.gstin.isNotEmpty)
                        pw.Text('GSTIN: ${party.gstin}',
                            style: const pw.TextStyle(fontSize: 9)),
                    ],
                  ),
                ),
              ),
              pw.SizedBox(width: 10),
              pw.Expanded(
                flex: 4,
                child: pw.Container(
                  padding: const pw.EdgeInsets.all(10),
                  decoration: pw.BoxDecoration(
                    borderRadius: pw.BorderRadius.circular(6),
                    border: pw.Border.all(color: _border, width: 0.6),
                  ),
                  child: pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      _statBox('Total Debit (Dr)', fmt(partySummary.totalDebit),
                          _crimson),
                      _statBox('Total Credit (Cr)',
                          fmt(partySummary.totalCredit), _emerald),
                      _statBox(
                        partySummary.isReceivable
                            ? 'Closing (To Collect)'
                            : partySummary.isPayable
                                ? 'Closing (To Pay)'
                                : 'Closing (Settled)',
                        fmt(partySummary.netBalance.abs()),
                        partySummary.isReceivable
                            ? _emerald
                            : partySummary.isPayable
                                ? _crimson
                                : _brandTeal,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 14),
          pw.TableHelper.fromTextArray(
            border: pw.TableBorder.all(color: _border, width: 0.5),
            headerDecoration: pw.BoxDecoration(color: _tint),
            headerStyle: pw.TextStyle(
              fontWeight: pw.FontWeight.bold,
              fontSize: 8.5,
              color: _brandTeal,
            ),
            cellStyle: const pw.TextStyle(fontSize: 8.5),
            cellPadding:
                const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
            headers: [
              'Date',
              'Voucher',
              'Particulars',
              'Debit (Dr)',
              'Credit (Cr)',
              'Balance',
            ],
            data: [
              if (!party.openingBalance.isZero)
                [
                  DateHelpers.shortDate
                      .format(party.openingBalanceDate ?? party.createdAt),
                  'OPENING',
                  'Opening Balance b/f',
                  party.openingBalance.isPositive
                      ? fmt(party.openingBalance)
                      : '-',
                  party.openingBalance.isNegative
                      ? fmt(party.openingBalance.abs())
                      : '-',
                  '${fmt(party.openingBalance.abs())} ${party.openingBalance.isNegative ? "Cr" : "Dr"}',
                ],
              for (final row in chronological)
                [
                  DateHelpers.shortDate.format(row.entry.entryDate),
                  row.entry.voucherNo,
                  '${row.entry.voucherType.label} (${row.entry.paymentMode.label})'
                      '${row.entry.narration.isNotEmpty ? " · ${row.entry.narration}" : ""}',
                  row.entry.debitAmount.isPositive
                      ? fmt(row.entry.debitAmount)
                      : '-',
                  row.entry.creditAmount.isPositive
                      ? fmt(row.entry.creditAmount)
                      : '-',
                  '${fmt(row.runningBalance.abs())} ${row.runningBalance.isNegative ? "Cr" : "Dr"}',
                ],
            ],
          ),
          if (business.upiId.isNotEmpty && business.currencySymbol == '₹' && partySummary.isReceivable) ...[
            pw.SizedBox(height: 14),
            pw.Row(
              children: [
                BillPdf.qr(
                  upiLink(business, amount: partySummary.netBalance, note: 'Payment to ${business.businessName}'),
                  70,
                ),
                pw.SizedBox(width: 10),
                pw.Text(
                  'Scan to pay ${fmt(partySummary.netBalance)} by UPI\n${business.upiId}',
                  style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
                ),
              ],
            ),
          ],
        ],
      ),
    );

    return pdf.save();
  }

  static Future<Uint8List> generateOutstandingPdf({
    required BusinessProfile business,
    required List<AgingRow> receivables,
    required List<AgingRow> payables,
  }) async {
    final theme = await PdfExportService.theme();
    final pdf = pw.Document(theme: theme);
    String fmt(Money v) => v.format(
          symbol: business.currencySymbol,
          indianGrouping: business.indianNumbering,
        );

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (context) => [
          pw.Text(
            '${business.businessName} — Party Outstanding & Aging Report',
            style: pw.TextStyle(
              fontSize: 15,
              fontWeight: pw.FontWeight.bold,
              color: _brandTeal,
            ),
          ),
          pw.Text(
            'Generated on ${DateHelpers.dateTime.format(DateTime.now())}',
            style: pw.TextStyle(fontSize: 8.5, color: _muted),
          ),
          pw.SizedBox(height: 14),
          pw.Text(
            'RECEIVABLES (TO COLLECT)',
            style: pw.TextStyle(
              fontSize: 10,
              fontWeight: pw.FontWeight.bold,
              color: _emerald,
            ),
          ),
          pw.SizedBox(height: 6),
          pw.TableHelper.fromTextArray(
            border: pw.TableBorder.all(color: _border, width: 0.5),
            headerDecoration: pw.BoxDecoration(color: _tint),
            headerStyle:
                pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold),
            cellStyle: const pw.TextStyle(fontSize: 8.5),
            headers: ['Party', 'Current', '1–30d', '31–60d', '61–90d', '90+d', 'Total'],
            data: receivables
                .map(
                  (r) => [
                    r.partySummary.party.name,
                    fmt(r.currentAmount),
                    fmt(r.days1To30),
                    fmt(r.days31To60),
                    fmt(r.days61To90),
                    fmt(r.days90Plus),
                    fmt(r.partySummary.netBalance.abs()),
                  ],
                )
                .toList(),
          ),
          pw.SizedBox(height: 16),
          pw.Text(
            'PAYABLES (TO GIVE)',
            style: pw.TextStyle(
              fontSize: 10,
              fontWeight: pw.FontWeight.bold,
              color: _crimson,
            ),
          ),
          pw.SizedBox(height: 6),
          pw.TableHelper.fromTextArray(
            border: pw.TableBorder.all(color: _border, width: 0.5),
            headerDecoration: pw.BoxDecoration(color: _tint),
            headerStyle:
                pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold),
            cellStyle: const pw.TextStyle(fontSize: 8.5),
            headers: ['Party', 'Current', '1–30d', '31–60d', '61–90d', '90+d', 'Total'],
            data: payables
                .map(
                  (r) => [
                    r.partySummary.party.name,
                    fmt(r.currentAmount),
                    fmt(r.days1To30),
                    fmt(r.days31To60),
                    fmt(r.days61To90),
                    fmt(r.days90Plus),
                    fmt(r.partySummary.netBalance.abs()),
                  ],
                )
                .toList(),
          ),
        ],
      ),
    );
    return pdf.save();
  }

  static pw.Widget _statBox(String label, String value, PdfColor accent) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(label, style: pw.TextStyle(fontSize: 7.5, color: _muted)),
        pw.SizedBox(height: 2),
        pw.Text(
          value,
          style: pw.TextStyle(
            fontSize: 10,
            fontWeight: pw.FontWeight.bold,
            color: accent,
          ),
        ),
      ],
    );
  }
}
