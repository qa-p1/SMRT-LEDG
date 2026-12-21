import 'money.dart';
import 'party.dart';

class MonthlyCashflowPoint {
  final String monthLabel;
  final int year;
  final int month;
  final Money inflow;
  final Money outflow;

  const MonthlyCashflowPoint({
    required this.monthLabel,
    required this.year,
    required this.month,
    required this.inflow,
    required this.outflow,
  });
}

class DashboardStats {
  final Money totalReceivable;
  final Money totalPayable;
  final int receivablePartyCount;
  final int payablePartyCount;
  final int totalPartyCount;
  final Money totalCashAndBank;
  final Money monthInflow;
  final Money monthOutflow;
  final Money monthSales;
  final Money monthPurchases;
  final Money todaySales;
  final Money todayCollections;
  final Money todayExpenses;
  final Money outputGstThisMonth;
  final Money inputGstThisMonth;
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
    this.todaySales = Money.zero,
    this.todayCollections = Money.zero,
    this.todayExpenses = Money.zero,
    required this.outputGstThisMonth,
    required this.inputGstThisMonth,
    required this.cashflowHistory,
    required this.overdueParties,
  });

  Money get netPosition => totalReceivable - totalPayable;
  Money get netMonthCashflow => monthInflow - monthOutflow;
  Money get netGstPayable => outputGstThisMonth - inputGstThisMonth;
}

class TrialBalanceRow {
  final String accountCode;
  final String accountName;
  final String groupName;
  final Money debit;
  final Money credit;

  const TrialBalanceRow({
    this.accountCode = '',
    required this.accountName,
    required this.groupName,
    required this.debit,
    required this.credit,
  });
}

class TrialBalanceReport {
  final List<TrialBalanceRow> rows;
  final Money totalDebit;
  final Money totalCredit;

  const TrialBalanceReport({
    required this.rows,
    required this.totalDebit,
    required this.totalCredit,
  });

  /// Exact integer zero-drift check: ΣDebit == ΣCredit to the exact paisa!
  bool get isBalanced => totalDebit.paise == totalCredit.paise;
}

class ProfitAndLossReport {
  /// The value of the goods there at the start and at the end. Zero without stock.
  final Money openingStock;
  final Money closingStock;
  final Money totalSales;
  final Money otherIncome;
  final Money totalPurchases;
  final Money operatingExpenses;
  final Map<String, Money> expenseByCategory;
  final Map<String, Money> incomeByCategory;

  const ProfitAndLossReport({
    this.openingStock = Money.zero,
    this.closingStock = Money.zero,
    required this.totalSales,
    required this.otherIncome,
    required this.totalPurchases,
    required this.operatingExpenses,
    required this.expenseByCategory,
    required this.incomeByCategory,
  });

  Money get totalIncome => totalSales + otherIncome;

  /// What the goods that were sold had cost.
  Money get costOfGoods => openingStock + totalPurchases - closingStock;
  Money get totalExpenses => costOfGoods + operatingExpenses;
  Money get grossProfit => totalSales - costOfGoods;
  Money get netProfit => totalIncome - totalExpenses;

  /// Net margin in basis points (e.g. 2550 = 25.50%).
  RateBps get netMarginBps {
    if (totalIncome.paise <= 0) return RateBps.zero;
    final bps = Money.roundHalfUpBigInt(
      BigInt.from(netProfit.paise) * BigInt.from(10000),
      BigInt.from(totalIncome.paise),
    );
    return RateBps(bps);
  }
}

class BalanceSheetRow {
  final String name;
  final String subGroup;
  final Money amount;

  const BalanceSheetRow({
    required this.name,
    required this.subGroup,
    required this.amount,
  });
}

class BalanceSheetReport {
  final List<BalanceSheetRow> assets;
  final List<BalanceSheetRow> liabilities;
  final List<BalanceSheetRow> equity;
  final Money netProfitOrLoss;
  final Money totalAssets;
  final Money totalLiabilitiesAndEquity;

  const BalanceSheetReport({
    required this.assets,
    required this.liabilities,
    required this.equity,
    required this.netProfitOrLoss,
    required this.totalAssets,
    required this.totalLiabilitiesAndEquity,
  });

  bool get isBalanced => totalAssets.paise == totalLiabilitiesAndEquity.paise;
}

class GstRateBucket {
  final RateBps rate;
  final Money taxableValue;
  final Money cgst;
  final Money sgst;
  final Money igst;
  final Money cess;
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

  Money get totalTax => cgst + sgst + igst + cess;
}

class HsnSummaryRow {
  final String hsnSac;
  final QtyMilli quantity;
  final String unit;
  final Money taxableValue;
  final Money cgst;
  final Money sgst;
  final Money igst;
  final Money cess;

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

  Money get totalTax => cgst + sgst + igst + cess;
}

class GstSummaryReport {
  final Money outwardTaxable;
  final Money outwardCgst;
  final Money outwardSgst;
  final Money outwardIgst;
  final Money outwardCess;
  final Money b2bTaxable;
  final Money b2cTaxable;
  final int outwardInvoiceCount;

  final Money inwardTaxable;
  final Money inwardCgst;
  final Money inwardSgst;
  final Money inwardIgst;
  final Money inwardCess;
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

  Money get totalOutputTax =>
      outwardCgst + outwardSgst + outwardIgst + outwardCess;
  Money get totalInputTax =>
      inwardCgst + inwardSgst + inwardIgst + inwardCess;
  Money get netGstPayable => totalOutputTax - totalInputTax;
}

class AgingRow {
  final PartySummary partySummary;
  final Money currentAmount;
  final Money days1To30;
  final Money days31To60;
  final Money days61To90;
  final Money days90Plus;
  final int maxOverdueDays;

  const AgingRow({
    required this.partySummary,
    required this.currentAmount,
    required this.days1To30,
    required this.days31To60,
    required this.days61To90,
    required this.days90Plus,
    required this.maxOverdueDays,
  });
}

class AuditLogEntry {
  final String id;
  final String eventType;
  final String summary;
  final String? entityType;
  final String? entityId;
  final String? profileId;
  final String profileName;
  final String? oldValuesJson;
  final String? newValuesJson;
  final DateTime createdAt;

  const AuditLogEntry({
    required this.id,
    required this.eventType,
    required this.summary,
    this.entityType,
    this.entityId,
    this.profileId,
    this.profileName = 'Owner',
    this.oldValuesJson,
    this.newValuesJson,
    required this.createdAt,
  });

  factory AuditLogEntry.fromRow(Map<String, Object?> row) {
    return AuditLogEntry(
      id: row['id'] as String,
      eventType: (row['event_type'] as String?) ?? 'INFO',
      summary: (row['summary'] as String?) ?? '',
      entityType: row['entity_type'] as String?,
      entityId: row['entity_id'] as String?,
      profileId: row['profile_id'] as String?,
      profileName: (row['profile_name'] as String?) ?? 'Owner',
      oldValuesJson: row['old_values_json'] as String?,
      newValuesJson: row['new_values_json'] as String?,
      createdAt: DateTime.tryParse((row['created_at'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}

/// One line of the TDS and TCS summary.
class TaxAtSourceRow {
  /// 'tds_receivable' (kept back from us), 'tds_payable' (kept back by us), 'tcs_payable' or
  /// 'tcs_receivable'.
  final String kind;
  final String partyName;
  final String pan;
  final String document;
  final DateTime date;
  final String section;
  final RateBps rate;
  final Money base;
  final Money tax;

  const TaxAtSourceRow({
    required this.kind,
    required this.partyName,
    required this.pan,
    required this.document,
    required this.date,
    required this.section,
    required this.rate,
    required this.base,
    required this.tax,
  });
}
