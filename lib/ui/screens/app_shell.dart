import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/state/ledger_controller.dart';
import '../sheets/invoice_builder_sheet.dart';
import '../sheets/quick_entry_sheet.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import 'cashbook_screen.dart';
import 'overview_screen.dart';
import 'parties_screen.dart';
import 'party_detail_screen.dart';
import 'reports_screen.dart';
import 'vault_settings_screen.dart';

class _NavItem {
  final String label;
  final IconData icon;
  const _NavItem(this.label, this.icon);
}

const _kNavItems = [
  _NavItem('Overview', LucideIcons.layoutDashboard),
  _NavItem('Parties', LucideIcons.users),
  _NavItem('Cashbook', LucideIcons.wallet),
  _NavItem('Reports', LucideIcons.chartColumn),
  _NavItem('Vault', LucideIcons.shieldCheck),
];

/// Adaptive Cross-Platform Shell:
/// - Desktop (>= 1080px): Persistent Sidebar + Top Command Bar
/// - Tablet  (720..1079px): NavigationRail + Top Bar
/// - Mobile  (< 720px): Clean AppBar + Docked Bottom Navigation + Quick FAB
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _tabIndex = 0;
  String? _jumpPartyId;

  void _switchTab(int index) {
    setState(() => _tabIndex = index);
  }

  void _openPartyFromOverview(String partyId) {
    if (MediaQuery.sizeOf(context).width >= 860) {
      setState(() {
        _jumpPartyId = partyId;
        _tabIndex = 1;
      });
    } else {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => PartyDetailScreen(partyId: partyId)),
      );
    }
  }

  Widget _buildActiveScreen() {
    switch (_tabIndex) {
      case 0:
        return OverviewScreen(
          onSwitchTab: _switchTab,
          onOpenParty: _openPartyFromOverview,
        );
      case 1:
        return PartiesScreen(initialSelectedPartyId: _jumpPartyId);
      case 2:
        return const CashbookScreen();
      case 3:
        return const ReportsScreen();
      case 4:
        return const VaultSettingsScreen();
      default:
        return OverviewScreen(
          onSwitchTab: _switchTab,
          onOpenParty: _openPartyFromOverview,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final width = MediaQuery.sizeOf(context).width;
    final isDesktop = width >= 1080;
    final isTablet = width >= 720 && width < 1080;

    if (isDesktop) {
      return Scaffold(
        backgroundColor: c.canvas,
        body: Row(
          children: [
            _buildDesktopSidebar(context, ctrl),
            VerticalDivider(width: 1, color: c.border),
            Expanded(
              child: Column(
                children: [
                  _buildTopBar(context, ctrl, showTitle: false),
                  const Divider(height: 1),
                  Expanded(child: _buildActiveScreen()),
                ],
              ),
            ),
          ],
        ),
      );
    }

    if (isTablet) {
      return Scaffold(
        backgroundColor: c.canvas,
        body: Row(
          children: [
            NavigationRail(
              backgroundColor: c.surface,
              selectedIndex: _tabIndex,
              onDestinationSelected: _switchTab,
              labelType: NavigationRailLabelType.all,
              leading: const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: SmrtBrandMark(size: 38, borderRadius: 10),
              ),
              destinations: _kNavItems
                  .map(
                    (n) => NavigationRailDestination(
                      icon: Icon(n.icon, size: 20),
                      label: Text(n.label),
                    ),
                  )
                  .toList(),
            ),
            VerticalDivider(width: 1, color: c.border),
            Expanded(
              child: Column(
                children: [
                  _buildTopBar(context, ctrl, showTitle: true),
                  const Divider(height: 1),
                  Expanded(child: _buildActiveScreen()),
                ],
              ),
            ),
          ],
        ),
      );
    }

    // Mobile Shell (iOS / Android)
    return Scaffold(
      backgroundColor: c.canvas,
      appBar: AppBar(
        backgroundColor: c.surface,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 14,
        title: Row(
          children: [
            const SmrtBrandMark(size: 30, borderRadius: 8),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    ctrl.profile.businessName,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    _kNavItems[_tabIndex].label,
                    style: TextStyle(fontSize: 11, color: c.inkMuted),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          GstModePill(
            enabled: ctrl.gstEnabled,
            onTap: () => _toggleGstWithFeedback(context, ctrl),
          ),
          IconButton(
            tooltip: 'Lock Vault',
            onPressed: () => ctrl.lockVault(),
            icon: Icon(LucideIcons.lock, size: 18, color: c.inkSecondary),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: c.border),
        ),
      ),
      body: _buildActiveScreen(),
      floatingActionButton: (_tabIndex == 0 || _tabIndex == 1 || _tabIndex == 2)
          ? FloatingActionButton.extended(
              backgroundColor: c.brand,
              foregroundColor: c.brandOn,
              elevation: 2,
              onPressed: () => showSmrtSheet(
                context: context,
                builder: (_) => QuickEntrySheet(
                  initialType: _tabIndex == 2
                      ? VoucherType.cashOut
                      : VoucherType.youGave,
                ),
              ),
              icon: const Icon(LucideIcons.plus, size: 18),
              label: const Text('Entry'),
            )
          : null,
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: c.surface,
          border: Border(top: BorderSide(color: c.border)),
        ),
        child: NavigationBar(
          height: 64,
          backgroundColor: c.surface,
          indicatorColor: c.brandSoft,
          selectedIndex: _tabIndex,
          onDestinationSelected: _switchTab,
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          destinations: _kNavItems
              .map(
                (n) => NavigationDestination(
                  icon: Icon(n.icon, size: 20, color: c.inkSecondary),
                  selectedIcon: Icon(n.icon, size: 20, color: c.brand),
                  label: n.label,
                ),
              )
              .toList(),
        ),
      ),
    );
  }

  Widget _buildDesktopSidebar(BuildContext context, LedgerController ctrl) {
    final c = context.colors;
    return Container(
      width: 256,
      color: c.surface,
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SmrtBrandMark(size: 38, borderRadius: 10),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'SMRT Ledger',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                      ),
                    ),
                    Text(
                      'Encrypted SQLite v0.1.0',
                      style: SmrtTheme.mono(size: 10, color: c.inkMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),

          // Primary Quick Entry Button
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () => showSmrtSheet(
                context: context,
                builder: (_) => const QuickEntrySheet(),
              ),
              icon: const Icon(LucideIcons.plus, size: 17),
              label: const Text('New Ledger Entry'),
            ),
          ),
          const SizedBox(height: 18),

          // Navigation Links
          ...List.generate(_kNavItems.length, (idx) {
            final item = _kNavItems[idx];
            final active = _tabIndex == idx;
            return Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Material(
                color: active ? c.brandSoft : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => _switchTab(idx),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          item.icon,
                          size: 18,
                          color: active ? c.brand : c.inkSecondary,
                        ),
                        const SizedBox(width: 11),
                        Text(
                          item.label,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight:
                                active ? FontWeight.w700 : FontWeight.w500,
                            color: active ? c.brand : c.inkPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }),

          const Spacer(),

          // Active Vault Security Footer Card
          SmrtSurface(
            color: c.surfaceElevated,
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(LucideIcons.lockKeyhole, size: 14, color: c.credit),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        ctrl.activeVaultRef?.fileName ?? 'vault.smrtledg',
                        style: SmrtTheme.mono(size: 11, color: c.inkPrimary),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'AES-256-GCM · Auto-saved',
                  style: TextStyle(fontSize: 11, color: c.inkMuted),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                    ),
                    onPressed: () => ctrl.lockVault(),
                    icon: const Icon(LucideIcons.lock, size: 14),
                    label: const Text('Lock Vault'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar(
    BuildContext context,
    LedgerController ctrl, {
    required bool showTitle,
  }) {
    final c = context.colors;
    return Container(
      height: 58,
      color: c.surface,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        children: [
          Text(
            showTitle
                ? '${ctrl.profile.businessName} · ${_kNavItems[_tabIndex].label}'
                : _kNavItems[_tabIndex].label,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const Spacer(),
          GstModePill(
            enabled: ctrl.gstEnabled,
            onTap: () => _toggleGstWithFeedback(context, ctrl),
          ),
          const SizedBox(width: 10),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
            onPressed: () => showSmrtSheet(
              context: context,
              maxDialogWidth: 680,
              builder: (_) => const InvoiceBuilderSheet(),
            ),
            icon: const Icon(LucideIcons.filePlus, size: 15),
            label: Text(ctrl.gstEnabled ? 'GST Bill' : 'New Bill'),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Toggle Light / Dark Theme',
            onPressed: () => ctrl.setThemeMode(
              Theme.of(context).brightness == Brightness.dark
                  ? ThemeMode.light
                  : ThemeMode.dark,
            ),
            icon: Icon(
              Theme.of(context).brightness == Brightness.dark
                  ? LucideIcons.sun
                  : LucideIcons.moon,
              size: 18,
              color: c.inkSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleGstWithFeedback(
    BuildContext context,
    LedgerController ctrl,
  ) async {
    final next = !ctrl.gstEnabled;
    await ctrl.toggleGstMode(next);
    if (context.mounted) {
      showSmrtSnack(
        context,
        next
            ? 'GST Mode ON — GSTIN, HSN & CGST/SGST/IGST enabled.'
            : 'GST Mode OFF — Switched to simple Non-GST Khata mode.',
      );
    }
  }
}
