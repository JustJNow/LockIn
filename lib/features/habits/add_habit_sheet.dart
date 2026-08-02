import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/database.dart';
import '../../repositories/habit_repository.dart';
import '../categories/category_picker.dart';
import 'rrule_presets.dart';

const _weekdayLabels = ['Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su'];

class AddHabitSheet extends StatefulWidget {
  const AddHabitSheet({super.key, this.existing});

  final Habit? existing;

  static Future<void> show(BuildContext context, {Habit? existing}) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => AddHabitSheet(existing: existing),
    );
  }

  @override
  State<AddHabitSheet> createState() => _AddHabitSheetState();
}

class _AddHabitSheetState extends State<AddHabitSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _titleController;
  late final TextEditingController _durationController;
  String? _categoryId;
  bool _daily = true;
  Set<int> _weekdays = {};
  bool _active = true;
  bool _showDaysError = false;
  TimeOfDay? _defaultTime;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _titleController = TextEditingController(text: existing?.title ?? '');
    _durationController =
        TextEditingController(text: existing?.durationMinutes.toString());
    _categoryId = existing?.categoryId;
    _active = existing?.active ?? true;
    final minutes = existing?.defaultTimeMinutes;
    if (minutes != null) {
      _defaultTime = TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60);
    }
    if (existing != null) {
      final preset = parseRrulePreset(existing.rrule);
      _daily = preset.daily;
      _weekdays = {...preset.weekdays};
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _durationController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final formValid = _formKey.currentState!.validate();
    final daysValid = _daily || _weekdays.isNotEmpty;
    setState(() => _showDaysError = !daysValid);
    if (!formValid || !daysValid) return;

    final repository = context.read<HabitRepository>();
    final title = _titleController.text.trim();
    final duration = int.parse(_durationController.text.trim());
    final rrule = buildRrulePreset(daily: _daily, weekdays: _weekdays);
    final time = _defaultTime;
    final defaultTimeMinutes =
        time == null ? null : time.hour * 60 + time.minute;

    if (widget.existing == null) {
      await repository.create(
        title: title,
        durationMinutes: duration,
        rrule: rrule,
        defaultTimeMinutes: defaultTimeMinutes,
        categoryId: _categoryId,
      );
    } else {
      await repository.update(
        widget.existing!.id,
        title: title,
        durationMinutes: duration,
        rrule: rrule,
        defaultTimeMinutes: defaultTimeMinutes,
        categoryId: _categoryId,
        active: _active,
      );
    }

    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _pickDefaultTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _defaultTime ?? const TimeOfDay(hour: 8, minute: 0),
    );
    if (picked != null) setState(() => _defaultTime = picked);
  }

  Future<void> _delete() async {
    await context.read<HabitRepository>().softDelete(widget.existing!.id);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.existing != null;
    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              isEditing ? 'Edit habit' : 'New habit',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _titleController,
              decoration: const InputDecoration(labelText: 'Title'),
              validator: (value) => (value == null || value.trim().isEmpty)
                  ? 'Title is required'
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _durationController,
              decoration:
                  const InputDecoration(labelText: 'Duration (minutes)'),
              keyboardType: TextInputType.number,
              validator: (value) {
                final minutes = int.tryParse(value ?? '');
                if (minutes == null || minutes <= 0) {
                  return 'Enter a duration in minutes';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            Text('Repeats', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 8),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: true, label: Text('Every day')),
                ButtonSegment(value: false, label: Text('Specific days')),
              ],
              selected: {_daily},
              onSelectionChanged: (selection) => setState(() {
                _daily = selection.first;
                _showDaysError = false;
              }),
            ),
            if (!_daily) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var i = 0; i < 7; i++)
                    FilterChip(
                      label: Text(_weekdayLabels[i]),
                      selected: _weekdays.contains(i),
                      onSelected: (selected) => setState(() {
                        if (selected) {
                          _weekdays.add(i);
                        } else {
                          _weekdays.remove(i);
                        }
                        _showDaysError = false;
                      }),
                    ),
                ],
              ),
              if (_showDaysError) ...[
                const SizedBox(height: 4),
                Text(
                  'Pick at least one day',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
            const SizedBox(height: 16),
            Text('Default time', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _pickDefaultTime,
                    icon: const Icon(Icons.schedule, size: 18),
                    label: Text(
                      _defaultTime == null
                          ? 'Not set — goes to the tray'
                          : _defaultTime!.format(context),
                    ),
                  ),
                ),
                if (_defaultTime != null)
                  IconButton(
                    tooltip: 'Clear default time',
                    icon: const Icon(Icons.clear),
                    onPressed: () => setState(() => _defaultTime = null),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              _defaultTime == null
                  ? 'Occurrences appear in the calendar tray to be dragged onto the grid.'
                  : 'Upcoming occurrences are placed on the grid automatically. '
                      'Ones you have already moved stay put.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            CategoryPicker(
              selectedId: _categoryId,
              onSelect: (id) => setState(() => _categoryId = id),
            ),
            if (isEditing) ...[
              const SizedBox(height: 4),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Active'),
                subtitle:
                    const Text('Paused habits stop generating new occurrences.'),
                value: _active,
                onChanged: (value) => setState(() => _active = value),
              ),
            ],
            const SizedBox(height: 20),
            Row(
              children: [
                if (isEditing)
                  TextButton(onPressed: _delete, child: const Text('Delete')),
                const Spacer(),
                FilledButton(
                  onPressed: _submit,
                  child: Text(isEditing ? 'Save' : 'Add'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
