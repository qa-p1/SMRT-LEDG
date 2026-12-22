import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/money.dart';
import '../../core/models/report_models.dart';
import '../theme/app_theme.dart';

/// Clean hairline-bordered surface container without clutter or over-nesting.
class SmrtSurface extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final BorderRadius? borderRadius;
  final VoidCallback? onTap;

  const SmrtSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.color,
    this.borderRadius,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final radius = borderRadius ?? BorderRadius.circular(14);
    final content = Padding(padding: padding, child: child);
    // A Material, so that the ink of buttons and list rows inside it is drawn on top of its colour.
    return Material(
      color: color ?? c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: c.border),
      ),
      child: onTap == null
          ? content
          : InkWell(onTap: onTap, borderRadius: radius, child: content),
    );
  }
}

/// Executive KPI Metric Card with crisp tabular currency figures.
class MetricCard extends StatelessWidget {
  final String label;
  final String value;
  final String? subtitle;
  final IconData icon;
  final Color? accentColor;
  final Color? accentSoft;
  final VoidCallback? onTap;

  const MetricCard({
    super.key,
    required this.label,
    required this.value,
    this.subtitle,
    required this.icon,
    this.accentColor,
    this.accentSoft,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final accent = accentColor ?? c.brand;
    final soft = accentSoft ?? c.brandSoft;

    return SmrtSurface(
      onTap: onTap,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: soft,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(icon, size: 17, color: accent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: c.inkSecondary,
                      ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Fixed height, so cards side by side line up when a long amount is scaled down.
          SizedBox(
            height: 28,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                style: SmrtTheme.numeric(
                  size: 22,
                  weight: FontWeight.w700,
                  color: accentColor ?? c.inkPrimary,
                  letterSpacing: -0.6,
                ),
              ),
            ),
          ),
          if (subtitle != null && subtitle!.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              subtitle!,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontSize: 11.5,
                    color: c.inkMuted,
                  ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }
}

/// Interactive GST ON / OFF status badge.
class GstModePill extends StatelessWidget {
  final bool enabled;
  final VoidCallback? onTap;

  const GstModePill({super.key, required this.enabled, this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fg = enabled ? c.credit : c.inkSecondary;
    final bg = enabled ? c.creditSoft : c.surfaceSubtle;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: enabled ? c.credit.withValues(alpha: 0.35) : c.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: enabled ? c.credit : c.inkMuted,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              enabled ? 'GST ON' : 'GST OFF',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: fg,
                letterSpacing: 0.3,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact pill for Receivable / Payable / Settled / Voucher tags.
class StatusTag extends StatelessWidget {
  final String label;
  final Color fg;
  final Color bg;
  final IconData? icon;

  const StatusTag({
    super.key,
    required this.label,
    required this.fg,
    required this.bg,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 11, color: fg),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

/// Crisp Party Avatar with editorial warm-slate / teal-derived tones.
class PartyAvatar extends StatelessWidget {
  final String initials;
  final String seed;
  final double size;
  final String photoBase64;

  const PartyAvatar({
    super.key,
    required this.initials,
    required this.seed,
    this.size = 42,
    this.photoBase64 = '',
  });

  // Decoding for every frame of a long list would be slow and make the pictures flicker.
  static final _photos = <String, Uint8List>{};

  static void forgetPhotos() => _photos.clear();

  static Uint8List _photo(String base64) {
    if (_photos.length > 200) _photos.clear();
    return _photos[base64] ??= base64Decode(base64);
  }

  static const _palettes = [
    (Color(0xFF0F3D3E), Color(0xFFE3EFEF)),
    (Color(0xFF8C5319), Color(0xFFFBF1E4)),
    (Color(0xFF1F5B48), Color(0xFFE4F4EE)),
    (Color(0xFF3E4C63), Color(0xFFE9EDF4)),
    (Color(0xFF7B3B3A), Color(0xFFF9EBEB)),
    (Color(0xFF4B5636), Color(0xFFEDF2E4)),
  ];

  @override
  Widget build(BuildContext context) {
    final idx = seed.codeUnits.fold(0, (a, b) => a + b) % _palettes.length;
    final pair = _palettes[idx];
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (photoBase64.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.28),
        child: Image.memory(
          _photo(photoBase64),
          width: size,
          height: size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          excludeFromSemantics: true,
        ),
      );
    }
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: isDark ? pair.$1.withValues(alpha: 0.35) : pair.$2,
        borderRadius: BorderRadius.circular(size * 0.28),
        border: Border.all(
          color: pair.$1.withValues(alpha: isDark ? 0.5 : 0.14),
        ),
      ),
      child: Text(
        initials,
        style: TextStyle(
          fontSize: size * 0.36,
          fontWeight: FontWeight.w700,
          color: isDark ? Colors.white.withValues(alpha: 0.92) : pair.$1,
        ),
      ),
    );
  }
}

/// Brand mark displaying the bundled custom app icon cleanly.
class SmrtBrandMark extends StatelessWidget {
  final double size;
  final double borderRadius;

  const SmrtBrandMark({super.key, this.size = 40, this.borderRadius = 10});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: Image.asset(
        'assets/images/app_icon.png',
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => Container(
          width: size,
          height: size,
          color: context.colors.brand,
          child: Icon(
            LucideIcons.shieldCheck,
            color: context.colors.brass,
            size: size * 0.55,
          ),
        ),
      ),
    );
  }
}

/// Section Header with optional trailing action.
class SectionHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? trailing;

  const SectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              if (subtitle != null)
                Text(subtitle!, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
        if (trailing != null) trailing!,
      ],
    );
  }
}

/// Empty state placeholder with clear primary call-to-action.
class EmptyStateView extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;
  final String? actionLabel;
  final VoidCallback? onAction;

  /// A second way to begin.
  final String? otherLabel;
  final VoidCallback? onOther;

  const EmptyStateView({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    this.actionLabel,
    this.onAction,
    this.otherLabel,
    this.onOther,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: c.surfaceSubtle,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(icon, size: 26, color: c.inkSecondary),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              style: Theme.of(context).textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340),
              child: Text(
                description,
                style: Theme.of(context).textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: onAction,
                icon: const Icon(LucideIcons.plus, size: 16),
                label: Text(actionLabel!),
              ),
            ],
            if (otherLabel != null && onOther != null) ...[
              const SizedBox(height: 6),
              TextButton(onPressed: onOther, child: Text(otherLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}

/// Shown in place of something the profile in use may not see.
class RestrictedView extends StatelessWidget {
  final String what;
  const RestrictedView({super.key, required this.what});

  @override
  Widget build(BuildContext context) => EmptyStateView(
        icon: LucideIcons.lockKeyhole,
        title: '$what hidden',
        description:
            'This profile does not have permission to see this. An owner can change that under Settings → People.',
      );
}

/// Runs [action] and tells the user how it went: [success], or else the text it returned, or the
/// reason it failed. Returns whether it worked.
Future<bool> runWithFeedback(
  BuildContext context,
  Future<dynamic> Function() action, {
  String? success,
}) async {
  try {
    final result = await action();
    final message = success ?? (result is String ? result : null);
    if (message != null && context.mounted) showSmrtSnack(context, message);
    return true;
  } catch (e) {
    if (context.mounted) showSmrtSnack(context, '$e', isError: true);
    return false;
  }
}

/// Clean custom-painted 6-month Cashflow Bar Chart (Inflow vs Outflow, integer paise).
class CashflowBarChart extends StatelessWidget {
  final List<MonthlyCashflowPoint> points;
  final String Function(Money) formatAmount;

  const CashflowBarChart({
    super.key,
    required this.points,
    required this.formatAmount,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final maxPaise = points.fold<int>(
      100,
      (m, p) => math.max(m, math.max(p.inflow.paise, p.outflow.paise)),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 6,
          children: [
            _legendDot(c.credit, 'Inflow (Got / Cash In)'),
            _legendDot(c.debit, 'Outflow (Gave / Cash Out)'),
          ],
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: 156,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: points.map((p) {
              final inRatio = (p.inflow.paise / maxPaise).clamp(0.0, 1.0);
              final outRatio = (p.outflow.paise / maxPaise).clamp(0.0, 1.0);
              return Expanded(
                child: Tooltip(
                  message:
                      '${p.monthLabel} ${p.year}\nIn: ${formatAmount(p.inflow)}\nOut: ${formatAmount(p.outflow)}',
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            _bar(
                              ratio: inRatio,
                              color: c.credit,
                              trackColor: c.surfaceSubtle,
                            ),
                            const SizedBox(width: 4),
                            _bar(
                              ratio: outRatio,
                              color: c.debit.withValues(alpha: 0.85),
                              trackColor: c.surfaceSubtle,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        p.monthLabel,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: c.inkSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        ),
      ],
    );
  }

  Widget _bar({
    required double ratio,
    required Color color,
    required Color trackColor,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxH = constraints.maxHeight;
        final barH = ratio == 0 ? 4.0 : math.max(8.0, maxH * ratio);
        return Container(
          width: 12,
          height: maxH,
          alignment: Alignment.bottomCenter,
          decoration: BoxDecoration(
            color: trackColor.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(6),
          ),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 350),
            curve: Curves.easeOutCubic,
            width: 12,
            height: barH,
            decoration: BoxDecoration(
              color: ratio == 0 ? trackColor : color,
              borderRadius: BorderRadius.circular(6),
            ),
          ),
        );
      },
    );
  }

  Widget _legendDot(Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(fontSize: 12)),
      ],
    );
  }
}

/// Shows a sleek bottom sheet on Mobile and a refined centered dialog on Tablet/Desktop.
Future<T?> showSmrtSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double maxDialogWidth = 560,
}) {
  final isWide = MediaQuery.sizeOf(context).width >= 720;
  if (isWide) {
    return showDialog<T>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: ctx.colors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: ctx.colors.border),
        ),
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: maxDialogWidth,
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.9,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: builder(ctx),
          ),
        ),
      ),
    );
  }

  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.colors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(ctx).height * 0.92,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: ctx.colors.borderStrong,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Flexible(child: builder(ctx)),
          ],
        ),
      ),
    ),
  );
}

/// Two short lines at the end of a row. A row gives them a fixed height, so with large text they
/// become a little smaller instead of being cut off.
class EndLines extends StatelessWidget {
  final List<Widget> children;
  const EndLines({super.key, required this.children});

  @override
  Widget build(BuildContext context) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerRight,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: children,
        ),
      );
}

/// Says what happened, with a light tap of the phone. [undo] takes it back.
void showSmrtSnack(BuildContext context, String message, {bool isError = false, Future<void> Function()? undo}) {
  isError ? HapticFeedback.mediumImpact() : HapticFeedback.lightImpact();
  final scaffold = ScaffoldMessenger.of(context);
  scaffold
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        persist: false,
        duration: Duration(seconds: undo == null ? 4 : 8),
        action: undo == null
            ? null
            : SnackBarAction(
                label: 'Undo',
                onPressed: () async {
                  try {
                    await undo();
                  } catch (e) {
                    if (scaffold.mounted) showSmrtSnack(scaffold.context, '$e', isError: true);
                  }
                },
              ),
        content: Row(
          children: [
            Icon(
              isError ? LucideIcons.circleAlert : LucideIcons.circleCheck,
              size: 17,
              color: isError ? const Color(0xFFF87171) : const Color(0xFF34D399),
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(message)),
          ],
        ),
      ),
    );
}
