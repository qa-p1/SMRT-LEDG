import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/constants/accounting_constants.dart';
import '../../core/state/ledger_controller.dart';
import '../sheets/invoice_builder_sheet.dart';
import '../sheets/quick_entry_sheet.dart';
import '../sheets/vault_security_sheets.dart';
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

/// Adaptive Cross-Platform Shell with live Save Status chip, Unsaved-to-Original banner,
/// v1→v2 Upgrade prompt, Conflict Resolution dialog, and Privacy Mode toggle (§3.3, §3.4).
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

  Widget _buildStatusBanners(BuildContext context, LedgerController ctrl) {
    final c = context.colors;
    final banners = <Widget>[];

    // 1. Legacy v1 → v2 Upgrade Banner (§3.3)
    if (ctrl.needsV1FormatUpgrade) {
      banners.add(
        Container(
          width: double.infinity,
          color: c.brassSoft,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              Icon(LucideIcons.arrowUpCircle, size: 17, color: c.brass),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Legacy v1 vault opened in read-only mode. Upgrade to v2 (Argon2id + integer paise)? A .v1.bak backup is preserved.',
                  style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: c.inkPrimary),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: c.brass,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
                onPressed: () async {
                  try {
                    final (bakPath, phrase) = await ctrl.approveV1ToV2Upgrade();
                    if (context.mounted) {
                      showSmrtSnack(context, 'Upgraded to v2! Backup saved: $bakPath');
                      await showSmrtSheet(
                        context: context,
                        maxDialogWidth: 540,
                        builder: (_) => RecoveryKeyRevealSheet(
                          recoveryPhrase: phrase,
                          vaultName: ctrl.profile.businessName,
                        ),
                      );
                    }
                  } catch (e) {
                    if (context.mounted) {
                      showSmrtSnack(context, 'Upgrade failed: $e', isError: true);
                    }
                  }
                },
                child: const Text('Upgrade to v2'),
              ),
            ],
          ),
        ),
      );
    }

    // 2. External Conflict Banner (§3.4)
    if (ctrl.pendingConflict != null) {
      banners.add(
        Container(
          width: double.infinity,
          color: c.debitSoft,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              Icon(LucideIcons.triangleAlert, size: 17, color: c.debit),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  ctrl.pendingConflict!.message,
                  style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: c.debit),
                ),
              ),
              TextButton(
                onPressed: () async {
                  await ctrl.resolveConflictSaveAsCopy();
                  if (context.mounted) {
                    showSmrtSnack(context, 'Saved your version as a new copy.');
                  }
                },
                child: const Text('Save Copy'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: c.debit,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
                onPressed: () async {
                  await ctrl.resolveConflictOverwrite();
                  if (context.mounted) {
                    showSmrtSnack(context, 'Overwrote external file.');
                  }
                },
                child: const Text('Overwrite'),
              ),
            ],
          ),
        ),
      );
    }

    // 3. Persistent "Not saved to original" Banner (§3.4)
    if (ctrl.hasPendingExportToOriginal && !ctrl.needsV1FormatUpgrade) {
      banners.add(
        Container(
          width: double.infinity,
          color: c.warningSoft,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Icon(LucideIcons.cloudOff, size: 15, color: c.warning),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Unsaved to original file on this platform — export to carry updated .smrtledg.',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: c.warning,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => runWithFeedback(context, ctrl.exportEncryptedVaultCopy),
                child: const Text('Export Now'),
              ),
            ],
          ),
        ),
      );
    }

    if (banners.isEmpty) return const SizedBox.shrink();
    return Column(mainAxisSize: MainAxisSize.min, children: banners);
  }

  Widget _buildSaveStatusChip(BuildContext context, LedgerController ctrl) {
    final c = context.colors;
    switch (ctrl.saveStatus) {
      case VaultSaveStatus.saving:
        return StatusTag(
          label: 'Saving…',
          fg: c.brand,
          bg: c.brandSoft,
          icon: LucideIcons.loader,
        );
      case VaultSaveStatus.readOnly:
        return StatusTag(
          label: 'Read-Only',
          fg: c.warning,
          bg: c.warningSoft,
          icon: LucideIcons.eye,
        );
      case VaultSaveStatus.unsavedToOriginal:
        return StatusTag(
          label: 'Export Needed',
          fg: c.warning,
          bg: c.warningSoft,
          icon: LucideIcons.download,
        );
      case VaultSaveStatus.conflict:
        return StatusTag(
          label: 'Conflict!',
          fg: c.debit,
          bg: c.debitSoft,
          icon: LucideIcons.triangleAlert,
        );
      case VaultSaveStatus.saved:
        final rev = ctrl.vaultMeta?.revision ?? 1;
        return StatusTag(
          label: 'Saved · r$rev',
          fg: c.credit,
          bg: c.creditSoft,
          icon: LucideIcons.check,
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
                  _buildStatusBanners(context, ctrl),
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
                  _buildStatusBanners(context, ctrl),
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
            onTap: ctrl.canManageSettings
                ? () => _toggleGstWithFeedback(context, ctrl)
                : null,
          ),
          IconButton(
            tooltip: ctrl.privacyMode ? 'Show Amounts' : 'Privacy Mode',
            onPressed: ctrl.togglePrivacyMode,
            icon: Icon(
              ctrl.privacyMode ? LucideIcons.eyeOff : LucideIcons.eye,
              size: 18,
              color: ctrl.privacyMode ? c.brass : c.inkSecondary,
            ),
          ),
          if (ctrl.profiles.length > 1)
            IconButton(
              tooltip: 'Switch profile',
              onPressed: ctrl.leaveProfile,
              icon: Icon(LucideIcons.users, size: 18, color: c.inkSecondary),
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
      body: Column(
        children: [
          _buildStatusBanners(context, ctrl),
          Expanded(child: _buildActiveScreen()),
        ],
      ),
      floatingActionButton: ctrl.canCreate && _tabIndex <= 2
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
                      'Argon2id SQLite v0.2.0',
                      style: SmrtTheme.mono(size: 10, color: c.inkMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),

          if (ctrl.canCreate) SizedBox(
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
                const SizedBox(height: 6),
                _buildSaveStatusChip(context, ctrl),
                if (ctrl.profiles.length > 1) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Using now: ${ctrl.activeProfile?.name ?? ""}',
                          style: Theme.of(context).textTheme.bodySmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Switch profile',
                        onPressed: ctrl.leaveProfile,
                        icon: Icon(LucideIcons.users, size: 16, color: c.inkSecondary),
                      ),
                    ],
                  ),
                ],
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
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    showTitle
                        ? '${ctrl.profile.businessName} · ${_kNavItems[_tabIndex].label}'
                        : _kNavItems[_tabIndex].label,
                    style: Theme.of(context).textTheme.titleMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 12),
                _buildSaveStatusChip(context, ctrl),
                const SizedBox(width: 12),
              ],
            ),
          ),
          StatusTag(
            label: ctrl.accountingMode.label,
            fg: c.inkSecondary,
            bg: c.surfaceSubtle,
          ),
          const SizedBox(width: 8),
          GstModePill(
            enabled: ctrl.gstEnabled,
            onTap: ctrl.canManageSettings
                ? () => _toggleGstWithFeedback(context, ctrl)
                : null,
          ),
          const SizedBox(width: 8),
          if (ctrl.canCreate) OutlinedButton.icon(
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
          const SizedBox(width: 6),
          IconButton(
            tooltip: ctrl.privacyMode ? 'Show Amounts' : 'Privacy Mode (Hide Amounts)',
            onPressed: ctrl.togglePrivacyMode,
            icon: Icon(
              ctrl.privacyMode ? LucideIcons.eyeOff : LucideIcons.eye,
              size: 18,
              color: ctrl.privacyMode ? c.brass : c.inkSecondary,
            ),
          ),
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
    await runWithFeedback(
      context,
      () => ctrl.toggleGstMode(next),
      success: next
          ? 'GST Mode ON — GSTIN, HSN & CGST/SGST/UTGST/IGST enabled.'
          : 'GST Mode OFF — Switched to simple Non-GST Khata mode.',
    );
  }
}
