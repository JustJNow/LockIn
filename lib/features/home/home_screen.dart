import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../cubit/categories_cubit.dart';
import '../../cubit/scheduled_today_cubit.dart';
import '../../cubit/today_habits_cubit.dart';
import '../../cubit/todos_cubit.dart';
import '../../data/database.dart';
import '../../repositories/habit_repository.dart';
import '../../repositories/todo_repository.dart';
import '../../theme/palette.dart';
import '../habits/add_habit_sheet.dart';
import '../settings/settings_screen.dart';
import '../habits/streak_badge.dart';
import '../todos/add_todo_sheet.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Home'),
        actions: [
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => SettingsScreen.open(context),
          ),
        ],
      ),
      body: BlocBuilder<ScheduledTodayCubit, List<CalendarBlock>>(
        builder: (context, scheduled) {
          return BlocBuilder<TodosCubit, List<Todo>>(
            builder: (context, todos) {
              return BlocBuilder<TodayHabitsCubit, List<HabitOccurrenceEntry>>(
                builder: (context, habitOccurrences) {
                  return BlocBuilder<CategoriesCubit, List<Category>>(
                    builder: (context, categories) {
                      return ListView(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                        children: [
                          Text('Scheduled',
                              style: Theme.of(context).textTheme.titleMedium),
                          const SizedBox(height: 8),
                          if (scheduled.isEmpty)
                            const Text(
                              'Nothing scheduled yet.',
                              style: TextStyle(color: Colors.grey),
                            )
                          else
                            for (final block in scheduled)
                              _ScheduledBlockTile(block: block),
                          const SizedBox(height: 24),
                          Text('Habits',
                              style: Theme.of(context).textTheme.titleMedium),
                          const SizedBox(height: 8),
                          if (habitOccurrences.isEmpty)
                            const Text(
                              'No habits today.',
                              style: TextStyle(color: Colors.grey),
                            )
                          else
                            for (final item in habitOccurrences)
                              _HabitTile(
                                habit: item.habit,
                                occurrence: item.occurrence,
                                category: _findCategory(
                                    categories, item.habit.categoryId),
                              ),
                          const SizedBox(height: 24),
                          Text('Unscheduled',
                              style: Theme.of(context).textTheme.titleMedium),
                          const SizedBox(height: 8),
                          if (todos.isEmpty)
                            const Text(
                              'Nothing unscheduled.',
                              style: TextStyle(color: Colors.grey),
                            )
                          else
                            for (final todo in todos)
                              _TodoTile(
                                todo: todo,
                                category:
                                    _findCategory(categories, todo.categoryId),
                              ),
                        ],
                      );
                    },
                  );
                },
              );
            },
          );
        },
      ),
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          FloatingActionButton.extended(
            heroTag: 'add_habit',
            onPressed: () => AddHabitSheet.show(context),
            icon: const Icon(Icons.repeat),
            label: const Text('Add Habit'),
          ),
          const SizedBox(height: 12),
          FloatingActionButton.extended(
            heroTag: 'add_todo',
            onPressed: () => AddTodoSheet.show(context),
            icon: const Icon(Icons.add),
            label: const Text('Add Todo'),
          ),
        ],
      ),
    );
  }

  static Category? _findCategory(List<Category> categories, String? id) {
    if (id == null) return null;
    for (final category in categories) {
      if (category.id == id) return category;
    }
    return null;
  }
}

class _HabitTile extends StatelessWidget {
  const _HabitTile({
    required this.habit,
    required this.occurrence,
    required this.category,
  });

  final Habit habit;
  final HabitOccurrence occurrence;
  final Category? category;

  @override
  Widget build(BuildContext context) {
    final tone =
        paletteTone(category?.paletteKey, Theme.of(context).brightness);
    final isDone = occurrence.status == OccurrenceStatus.done;
    final isSkipped = occurrence.status == OccurrenceStatus.skipped;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      color: tone.fill,
      child: ListTile(
        onTap: () => AddHabitSheet.show(context, existing: habit),
        leading: Checkbox(
          value: isDone,
          onChanged: (checked) => context.read<HabitRepository>().setOccurrenceStatus(
                occurrence.id,
                (checked ?? false)
                    ? OccurrenceStatus.done
                    : OccurrenceStatus.pending,
              ),
        ),
        title: Text(habit.title),
        subtitle: Text(
          isSkipped
              ? 'Skipped'
              : category == null
                  ? '${habit.durationMinutes} min'
                  : '${habit.durationMinutes} min • ${category!.name}',
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            StreakBadge(habitId: habit.id),
            IconButton(
              icon: Icon(isSkipped ? Icons.undo : Icons.remove_circle_outline),
              tooltip: isSkipped ? 'Unskip' : 'Skip',
              onPressed: () => context.read<HabitRepository>().setOccurrenceStatus(
                    occurrence.id,
                    isSkipped
                        ? OccurrenceStatus.pending
                        : OccurrenceStatus.skipped,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TodoTile extends StatelessWidget {
  const _TodoTile({required this.todo, required this.category});

  final Todo todo;
  final Category? category;

  @override
  Widget build(BuildContext context) {
    final tone = paletteTone(category?.paletteKey, Theme.of(context).brightness);
    final isDone = todo.completedAt != null;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      color: tone.fill,
      child: ListTile(
        onTap: () => AddTodoSheet.show(context, existing: todo),
        leading: Checkbox(
          value: isDone,
          onChanged: (checked) => context
              .read<TodoRepository>()
              .setCompleted(todo.id, checked ?? false),
        ),
        title: Text(
          todo.title,
          style: TextStyle(
            decoration: isDone ? TextDecoration.lineThrough : null,
          ),
        ),
        subtitle: Text(
          category == null
              ? '${todo.durationMinutes} min'
              : '${todo.durationMinutes} min • ${category!.name}',
        ),
      ),
    );
  }
}

class _ScheduledBlockTile extends StatelessWidget {
  const _ScheduledBlockTile({required this.block});

  final CalendarBlock block;

  @override
  Widget build(BuildContext context) {
    final tone = paletteTone(block.paletteKey, Theme.of(context).brightness);
    final isGoogle = block.source == BlockSource.google;
    final timeRange =
        '${_formatTime(block.startUtc)} – ${_formatTime(block.endUtc)}';

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      color: isGoogle ? null : tone.fill,
      child: ListTile(
        leading: isGoogle
            ? const Icon(Icons.event, color: Colors.grey)
            : Checkbox(
                value: block.isDone,
                onChanged: (checked) => _toggle(context, checked ?? false),
              ),
        title: Text(
          block.title,
          style: TextStyle(
            decoration: block.isDone ? TextDecoration.lineThrough : null,
          ),
        ),
        subtitle: Text(
          block.categoryName == null
              ? timeRange
              : '$timeRange • ${block.categoryName}',
        ),
        trailing: block.habitId != null
            ? StreakBadge(habitId: block.habitId!)
            : null,
      ),
    );
  }

  void _toggle(BuildContext context, bool checked) {
    if (block.todoId != null) {
      context.read<TodoRepository>().setCompleted(block.todoId!, checked);
    } else if (block.habitOccurrenceId != null) {
      context.read<HabitRepository>().setOccurrenceStatus(
            block.habitOccurrenceId!,
            checked ? OccurrenceStatus.done : OccurrenceStatus.pending,
          );
    }
  }

  String _formatTime(DateTime utc) {
    final local = utc.toLocal();
    final hour24 = local.hour;
    final period = hour24 < 12 ? 'AM' : 'PM';
    final hour = hour24 % 12 == 0 ? 12 : hour24 % 12;
    final minute = local.minute.toString().padLeft(2, '0');
    return '$hour:$minute $period';
  }
}
