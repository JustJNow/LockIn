import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../repositories/habit_repository.dart';

class TodayHabitsCubit extends Cubit<List<HabitOccurrenceEntry>> {
  TodayHabitsCubit(HabitRepository repository) : super(const []) {
    _subscription = repository.watchToday().listen(emit);
  }

  late final StreamSubscription<List<HabitOccurrenceEntry>> _subscription;

  @override
  Future<void> close() {
    _subscription.cancel();
    return super.close();
  }
}
