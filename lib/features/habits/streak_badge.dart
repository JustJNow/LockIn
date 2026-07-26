import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../repositories/habit_repository.dart';

/// Derived, never stored — recomputed on every build via
/// [HabitRepository.currentStreak]. The parent list already rebuilds
/// whenever this habit's occurrences change, so a fresh future here is
/// enough to keep it current.
class StreakBadge extends StatelessWidget {
  const StreakBadge({super.key, required this.habitId});

  final String habitId;

  @override
  Widget build(BuildContext context) {
    final repository = context.read<HabitRepository>();
    return FutureBuilder<int>(
      future: repository.currentStreak(habitId),
      builder: (context, snapshot) {
        final streak = snapshot.data ?? 0;
        if (streak <= 0) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            '🔥 $streak',
            style: Theme.of(context).textTheme.labelLarge,
          ),
        );
      },
    );
  }
}
