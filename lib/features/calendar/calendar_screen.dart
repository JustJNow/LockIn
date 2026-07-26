import 'package:flutter/material.dart';

import '../../utils/local_date.dart';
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
      ),
      body: Column(
        children: [
          _WeekdayStrip(selectedDate: _selectedDate, onSelect: _selectDate),
          const Divider(height: 1),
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
