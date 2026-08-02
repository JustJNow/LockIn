import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Opens the app's Drift database from a file in the app-documents
/// directory, so data survives restarts and app updates.
QueryExecutor openConnection() {
  return LazyDatabase(() async {
    final dir = await getApplicationDocumentsDirectory();
    final file = File(p.join(dir.path, 'buzzee.sqlite'));
    return NativeDatabase.createInBackground(file);
  });
}
