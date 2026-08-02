import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../services/google/google_auth_service.dart';
import '../../services/google/google_sync_service.dart';
import '../../utils/local_date.dart';
import '../settings/google_account_sheet.dart';
import 'all_day_strip.dart';
import 'day_grid.dart';
import 'tray.dart';

const _weekdayLabels = ['Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su'];
const _monthLabels = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];

/// The scheduling surface: a weekday-strip date picker over a single-day
/// grid, with the unscheduled tray docked at the bottom of this screen (not
/// Home) so a drag can survive the whole gesture.
class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key});

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  late DateTime _selectedDate;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selectedDate = DateTime(now.year, now.month, now.day);
  }

  void _selectDate(DateTime date) => setState(() => _selectedDate = date);

  void _changeDay(int delta) =>
      setState(() => _selectedDate = _selectedDate.add(Duration(days: delta)));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          '${_monthLabels[_selectedDate.month - 1]} ${_selectedDate.day}, ${_selectedDate.year}',
        ),
        actions: const [_GoogleActions()],
      ),
      body: Column(
        children: [
          _WeekdayStrip(selectedDate: _selectedDate, onSelect: _selectDate),
          const Divider(height: 1),
          AllDayStrip(date: _selectedDate),
          Expanded(
            child: GestureDetector(
              onHorizontalDragEnd: (details) {
                final velocity = details.primaryVelocity ?? 0;
                if (velocity < -250) {
                  _changeDay(1);
                } else if (velocity > 250) {
                  _changeDay(-1);
                }
              },
              child: DayGrid(date: _selectedDate),
            ),
          ),
          Tray(date: _selectedDate),
        ],
      ),
    );
  }
}

/// Sync status and account access, in the app bar.
///
/// A refresh button rather than pull-to-refresh: the grid is already a
/// scroll view inside a whole-grid `DragTarget` inside the day-swipe detector,
/// and a fourth vertical gesture would compete with drag-to-schedule. Same
/// polling trigger, no gesture arena to lose.
class _GoogleActions extends StatelessWidget {
  const _GoogleActions();

  @override
  Widget build(BuildContext context) {
    final auth = context.read<GoogleAuthService>();
    if (!auth.isConfigured) return const SizedBox.shrink();

    final sync = context.read<GoogleSyncService>();

    return StreamBuilder<GoogleAccountState>(
      stream: auth.stateChanges,
      initialData: auth.state,
      builder: (context, accountSnapshot) {
        final connected = accountSnapshot.data?.authorized ?? false;

        return StreamBuilder<GoogleSyncStatus>(
          stream: sync.statusChanges,
          initialData: sync.status,
          builder: (context, syncSnapshot) {
            final status = syncSnapshot.data!;
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (connected)
                  if (status.syncing)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 16),
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  else
                    IconButton(
                      tooltip: 'Sync with Google Calendar',
                      icon: const Icon(Icons.sync),
                      onPressed: sync.syncNow,
                    ),
                IconButton(
                  tooltip: 'Google account',
                  icon: Icon(
                    status.lastError != null
                        ? Icons.sync_problem
                        : connected
                            ? Icons.account_circle
                            : Icons.account_circle_outlined,
                    color: status.lastError != null
                        ? Theme.of(context).colorScheme.error
                        : null,
                  ),
                  onPressed: () => GoogleAccountSheet.show(context),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _WeekdayStrip extends StatelessWidget {
  const _WeekdayStrip({required this.selectedDate, required this.onSelect});

  final DateTime selectedDate;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context) {
    final monday = selectedDate
        .subtract(Duration(days: selectedDate.weekday - DateTime.monday));

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          for (var i = 0; i < 7; i++)
            Expanded(child: _dayCell(context, monday.add(Duration(days: i)))),
        ],
      ),
    );
  }

  Widget _dayCell(BuildContext context, DateTime day) {
    final isSelected = isSameDay(day, selectedDate);
    final isToday = isSameDay(day, DateTime.now());
    final colorScheme = Theme.of(context).colorScheme;

    return InkWell(
      onTap: () => onSelect(DateTime(day.year, day.month, day.day)),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 2),
        padding: const EdgeInsets.symmetric(vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? colorScheme.primaryContainer : null,
          borderRadius: BorderRadius.circular(8),
          border: (isToday && !isSelected)
              ? Border.all(color: colorScheme.primary)
              : null,
        ),
        child: Column(
          children: [
            Text(_weekdayLabels[day.weekday - DateTime.monday],
                style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 2),
            Text('${day.day}',
                style: const TextStyle(fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }
}
