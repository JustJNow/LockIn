import 'package:flutter/material.dart';

import 'app.dart';
import 'data/connection.dart';
import 'data/database.dart';

void main() {
  runApp(LockInApp(database: AppDatabase(openConnection())));
}
