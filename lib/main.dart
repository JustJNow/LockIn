import 'dart:async';

import 'package:flutter/material.dart';

import 'app.dart';
import 'data/connection.dart';
import 'data/database.dart';
import 'repositories/google_sync_repository.dart';
import 'repositories/supabase_sync_repository.dart';
import 'services/google/google_auth_service.dart';
import 'services/google/google_sync_service.dart';
import 'services/occurrence_generator.dart';
import 'services/supabase/supabase_auth_service.dart';
import 'services/supabase/supabase_sync_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final database = AppDatabase(openConnection());
  await generateOccurrences(database);

  final auth = GoogleAuthService();
  final sync = GoogleSyncService(
    database: database,
    repository: GoogleSyncRepository(database),
    auth: auth,
  );

  final supabaseAuth = SupabaseAuthService();
  final supabaseSync = SupabaseSyncService(
    database: database,
    repository: SupabaseSyncRepository(database),
    auth: supabaseAuth,
  );

  runApp(
    BuzzeeApp(
      database: database,
      auth: auth,
      sync: sync,
      supabaseAuth: supabaseAuth,
      supabaseSync: supabaseSync,
    ),
  );

  // Deliberately after runApp and deliberately not awaited. The app is
  // local-first: the first frame must not wait on a silent token refresh, and a
  // device that is offline, unconfigured or signed out simply carries on.
  unawaited(
    auth.initialize().then((_) => sync.start()).catchError((_) {}),
  );
  unawaited(
    supabaseAuth
        .initialize()
        .then((_) => supabaseSync.start())
        .catchError((_) {}),
  );
}
