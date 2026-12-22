import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/payroll.dart';
import '../../core/state/ledger_controller.dart';
import '../../core/utils/date_helpers.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/page_frame.dart';
import '../widgets/sheet_parts.dart';

/// Who came on a day. One tap per person.
class AttendanceScreen extends StatefulWidget {
  const AttendanceScreen({super.key});

  static String hours(int minutes) => minutes % 60 == 0 ? '${minutes ~/ 60} h' : '${minutes ~/ 60} h ${minutes % 60} min';

  @override
  State<AttendanceScreen> createState() => _AttendanceScreenState();
}

class _AttendanceScreenState extends State<AttendanceScreen> {
  DateTime _day = DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);

  Color _color(BuildContext context, AttendanceMark m) {
    final c = context.colors;
    return switch (m) {
      AttendanceMark.present => c.credit,
      AttendanceMark.absent => c.debit,
      AttendanceMark.half => c.warning,
      AttendanceMark.leave || AttendanceMark.off => c.brand,
    };
  }

  Future<void> _overtime(LedgerController ctrl, String id, AttendanceMark mark, int minutes) async {
    final typed = await askForText(context,
        title: 'Overtime', label: 'Hours, such as 1.5', action: 'Save', start: minutes == 0 ? '' : (minutes / 60).toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), ''));
    if (typed == null || !mounted) return;
    final h = double.tryParse(typed.trim().isEmpty ? '0' : typed.trim().replaceAll(',', '.'));
    if (h == null || h < 0 || h > 24) return showSmrtSnack(context, 'Type the hours as a number, such as 1.5', isError: true);
    await runWithFeedback(context, () => ctrl.markAttendance({id: mark}, _day, extraMinutes: (h * 60).round()));
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final c = context.colors;
    final today = DateTime.now();
    final month = ctrl.attendance(_day);
    final people = [
      for (final s in ctrl.staff)
        if (!s.joinedOn.isAfter(_day) && !(s.leftOn?.isBefore(_day) ?? false)) s,
    ];
    final isToday = DateUtils.isSameDay(_day, today);
    final blank = [for (final s in people) if (month[s.id]?[_day.day] == null && s.weeklyOff != _day.weekday) s];
    void go(int by) => setState(() => _day = DateTime(_day.year, _day.month, _day.day + by));
    Future<void> mark(Map<String, AttendanceMark?> marks) => runWithFeedback(context, () => ctrl.markAttendance(marks, _day));

    return PageFrame(
      title: 'Attendance',
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(tooltip: 'Day before', onPressed: () => go(-1), icon: const Icon(LucideIcons.chevronLeft, size: 18)),
            TextButton(
              onPressed: () async {
                final d = await showDatePicker(context: context, initialDate: _day, firstDate: DateTime(2000), lastDate: today);
                if (d != null && mounted) setState(() => _day = d);
              },
              child: Text('${DateHelpers.weekday.format(_day)}, ${DateHelpers.shortDate.format(_day)}', style: Theme.of(context).textTheme.titleMedium),
            ),
            IconButton(tooltip: 'Day after', onPressed: isToday ? null : () => go(1), icon: const Icon(LucideIcons.chevronRight, size: 18)),
          ],
        ),
        const SizedBox(height: 8),
        if (blank.length > 1 && ctrl.canCreate)
          Center(
            child: OutlinedButton.icon(
              onPressed: () => mark({for (final s in blank) s.id: AttendanceMark.present}),
              icon: const Icon(LucideIcons.checkCheck, size: 16),
              label: Text(blank.length == people.length ? 'Everybody came' : 'The other ${blank.length} came'),
            ),
          ),
        const SizedBox(height: 8),
        if (people.isEmpty)
          const EmptyStateView(icon: LucideIcons.calendarCheck, title: 'Nobody works on this day', description: 'Add people under "Staff and pay".'),
        for (final s in people)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SmrtSurface(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(s.name, style: const TextStyle(fontWeight: FontWeight.w600))),
                      Text(_monthSoFar(month[s.id]), style: TextStyle(fontSize: 12, color: c.inkSecondary)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final m in AttendanceMark.values)
                        ChoiceChip(
                          label: Text(m.label),
                          selected: month[s.id]?[_day.day]?.mark == m,
                          showCheckmark: false,
                          selectedColor: _color(context, m).withValues(alpha: 0.16),
                          labelStyle: TextStyle(fontSize: 12.5, color: month[s.id]?[_day.day]?.mark == m ? _color(context, m) : c.inkSecondary),
                          onSelected: ctrl.canCreate ? (on) => mark({s.id: on ? m : null}) : null,
                        ),
                      if (month[s.id]?[_day.day] case final now? when s.plan.overtimePerHour.isPositive && now.mark != AttendanceMark.absent)
                        ActionChip(
                          avatar: const Icon(LucideIcons.timer, size: 14),
                          label: Text(now.extraMinutes == 0 ? 'Overtime' : AttendanceScreen.hours(now.extraMinutes), style: const TextStyle(fontSize: 12.5)),
                          onPressed: ctrl.canCreate ? () => _overtime(ctrl, s.id, now.mark, now.extraMinutes) : null,
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        Text(
          'Someone paid by the month is paid for a day without a mark. Someone paid by the day is not.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  String _monthSoFar(Map<int, ({AttendanceMark mark, int extraMinutes})>? marks) => [
        for (final m in AttendanceMark.values)
          if ((marks?.values.where((x) => x.mark == m).length ?? 0) case final n when n > 0) '$n ${m.label.toLowerCase()}',
      ].join(' · ');
}
