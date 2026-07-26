import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../data/database.dart';
import '../repositories/todo_repository.dart';

/// Unscheduled, incomplete todos — the Home screen's "Unscheduled" section.
class TodosCubit extends Cubit<List<Todo>> {
  TodosCubit(TodoRepository repository) : super(const []) {
    _subscription = repository.watchUnscheduled().listen(emit);
  }

  late final StreamSubscription<List<Todo>> _subscription;

  @override
  Future<void> close() {
    _subscription.cancel();
    return super.close();
  }
}
