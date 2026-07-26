import 'package:flutter/material.dart';

import 'app.dart';
import 'data/connection.dart';
import 'data/database.dart';
import 'services/occurrence_generator.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final database = AppDatabase(openConnection());
  await generateOccurrences(database);
  runApp(LockInApp(database: database));
}
