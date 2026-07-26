import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../data/database.dart';
import '../repositories/scheduled_block_repository.dart';

/// Today's scheduled blocks for the Home screen's "Scheduled" section.
class ScheduledTodayCubit extends Cubit<List<CalendarBlock>> {
  ScheduledTodayCubit(ScheduledBlockRepository repository) : super(const []) {
    _subscription = repository.watchDay(DateTime.now()).listen(emit);
  }

  late final StreamSubscription<List<CalendarBlock>> _subscription;

  @override
  Future<void> close() {
    _subscription.cancel();
    return super.close();
  }
}
