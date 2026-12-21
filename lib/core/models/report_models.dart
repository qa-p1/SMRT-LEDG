import 'party.dart';

class MonthlyCashflowPoint {
  final String monthLabel; // e.g. "Oct"
  final int year;
  final int month;
  final double inflow;
  final double outflow;

  const MonthlyCashflowPoint({
    required this.monthLabel,
    required this.year,
    required this.month,
    required this.inflow,
    required this.outflow,
  });
}

class DashboardStats {
  final double totalReceivable;
  final double totalPayable;
  final int receivablePartyCount;
  final int payablePartyCount;
  final int totalPartyCount;
  final double totalCashAndBank;
  final double monthInflow;
  final double monthOutflow;
  final double monthSales;
  final double monthPurchases;
  final double outputGstThisMonth;
  final double inputGstThisMonth;
  final List<MonthlyCashflowPoint> cashflowHistory;
  final List<PartySummary> overdueParties;

  const DashboardStats({
    required this.totalReceivable,
    required this.totalPayable,
    required this.receivablePartyCount,
    required this.payablePartyCount,
    required this.totalPartyCount,
    required this.totalCashAndBank,
    required this.monthInflow,
    required this.monthOutflow,
    required this.monthSales,
    required this.monthPurchases,
    required this.outputGstThisMonth,
    required this.inputGstThisMonth,
    required this.cashflowHistory,
    required this.overdueParties,
  });

  double get netPosition => totalReceivable - totalPayable;
  double get netMonthCashflow => monthInflow - monthOutflow;
  double get netGstPayable => outputGstThisMonth - inputGstThisMonth;
}

class TrialBalanceRow {
  final String accountName;
  final String groupName; // Assets, Liabilities, Income, Expenses, Parties
  final double debit;
  final double credit;

  const TrialBalanceRow({
    required this.accountName,
    required this.groupName,
    required this.debit,
    required this.credit,
  });
}

class TrialBalanceReport {
  final List<TrialBalanceRow> rows;
  final double totalDebit;
  final double totalCredit;

  const TrialBalanceReport({
    required this.rows,
    required this.totalDebit,
    required this.totalCredit,
  });

  bool get isBalanced => (totalDebit - totalCredit).abs() < 0.05;
}

class ProfitAndLossReport {
  final double totalSales;
  final double otherIncome;
  final double totalPurchases;
  final double operatingExpenses;
  final Map<String, double> expenseByCategory;
  final Map<String, double> incomeByCategory;

  const ProfitAndLossReport({
    required this.totalSales,
    required this.otherIncome,
    required this.totalPurchases,
    required this.operatingExpenses,
    required this.expenseByCategory,
    required this.incomeByCategory,
  });

  double get totalIncome => totalSales + otherIncome;
  double get totalExpenses => totalPurchases + operatingExpenses;
  double get grossProfit => totalSales - totalPurchases;
  double get netProfit => totalIncome - totalExpenses;
  double get netMarginPercent =>
      totalIncome > 0 ? (netProfit / totalIncome) * 100 : 0;
}

class GstRateBucket {
  final double rate;
  final double taxableValue;
  final double cgst;
  final double sgst;
  final double igst;
  final double cess;
  final int invoiceCount;

  const GstRateBucket({
    required this.rate,
    required this.taxableValue,
    required this.cgst,
    required this.sgst,
    required this.igst,
    required this.cess,
    required this.invoiceCount,
  });

  double get totalTax => cgst + sgst + igst + cess;
}

class HsnSummaryRow {
  final String hsnSac;
  final double quantity;
  final String unit;
  final double taxableValue;
  final double cgst;
  final double sgst;
  final double igst;
  final double cess;

  const HsnSummaryRow({
    required this.hsnSac,
    required this.quantity,
    required this.unit,
    required this.taxableValue,
    required this.cgst,
    required this.sgst,
    required this.igst,
    required this.cess,
  });

  double get totalTax => cgst + sgst + igst + cess;
}

class GstSummaryReport {
  // Outward Supplies (GSTR-1 Style)
  final double outwardTaxable;
  final double outwardCgst;
  final double outwardSgst;
  final double outwardIgst;
  final double outwardCess;
  final double b2bTaxable;
  final double b2cTaxable;
  final int outwardInvoiceCount;

  // Inward Supplies / ITC (GSTR-2 Style)
  final double inwardTaxable;
  final double inwardCgst;
  final double inwardSgst;
  final double inwardIgst;
  final double inwardCess;
  final int inwardInvoiceCount;

  final List<GstRateBucket> outwardRateBuckets;
  final List<GstRateBucket> inwardRateBuckets;
  final List<HsnSummaryRow> hsnRows;

  const GstSummaryReport({
    required this.outwardTaxable,
    required this.outwardCgst,
    required this.outwardSgst,
    required this.outwardIgst,
    required this.outwardCess,
    required this.b2bTaxable,
    required this.b2cTaxable,
    required this.outwardInvoiceCount,
    required this.inwardTaxable,
    required this.inwardCgst,
    required this.inwardSgst,
    required this.inwardIgst,
    required this.inwardCess,
    required this.inwardInvoiceCount,
    required this.outwardRateBuckets,
    required this.inwardRateBuckets,
    required this.hsnRows,
  });

  double get totalOutputTax =>
      outwardCgst + outwardSgst + outwardIgst + outwardCess;
  double get totalInputTax =>
      inwardCgst + inwardSgst + inwardIgst + inwardCess;
  double get netGstPayable => totalOutputTax - totalInputTax;
}

class AgingRow {
  final PartySummary partySummary;
  final double currentAmount;
  final double days1To30;
  final double days31To60;
  final double days60Plus;
  final int maxOverdueDays;

  const AgingRow({
    required this.partySummary,
    required this.currentAmount,
    required this.days1To30,
    required this.days31To60,
    required this.days60Plus,
    required this.maxOverdueDays,
  });
}

class AuditLogEntry {
  final String id;
  final String eventType;
  final String summary;
  final String? entityType;
  final String? entityId;
  final DateTime createdAt;

  const AuditLogEntry({
    required this.id,
    required this.eventType,
    required this.summary,
    this.entityType,
    this.entityId,
    required this.createdAt,
  });

  factory AuditLogEntry.fromRow(Map<String, Object?> row) {
    return AuditLogEntry(
      id: row['id'] as String,
      eventType: (row['event_type'] as String?) ?? 'INFO',
      summary: (row['summary'] as String?) ?? '',
      entityType: row['entity_type'] as String?,
      entityId: row['entity_id'] as String?,
      createdAt: DateTime.tryParse((row['created_at'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}
