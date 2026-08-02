import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../data/database.dart';
import '../repositories/blocking_rule_repository.dart';

/// Every quota rule, for the Blocker tab.
class BlockingRulesCubit extends Cubit<List<BlockingRule>> {
  BlockingRulesCubit(BlockingRuleRepository repository) : super(const []) {
    _subscription = repository.watchAll().listen(emit);
  }

  late final StreamSubscription<List<BlockingRule>> _subscription;

  @override
  Future<void> close() {
    _subscription.cancel();
    return super.close();
  }
}
