import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../data/database.dart';
import '../repositories/category_repository.dart';

class CategoriesCubit extends Cubit<List<Category>> {
  CategoriesCubit(CategoryRepository repository) : super(const []) {
    _subscription = repository.watchAll().listen(emit);
  }

  late final StreamSubscription<List<Category>> _subscription;

  @override
  Future<void> close() {
    _subscription.cancel();
    return super.close();
  }
}
