import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'cubit/blocking_rules_cubit.dart';
import 'cubit/categories_cubit.dart';
import 'cubit/scheduled_today_cubit.dart';
import 'cubit/today_habits_cubit.dart';
import 'cubit/todos_cubit.dart';
import 'data/database.dart';
import 'features/blocker/blocker_screen.dart';
import 'features/calendar/calendar_screen.dart';
import 'features/home/home_screen.dart';
import 'repositories/blocking_rule_repository.dart';
import 'repositories/category_repository.dart';
import 'repositories/habit_repository.dart';
import 'repositories/scheduled_block_repository.dart';
import 'repositories/todo_repository.dart';
import 'services/blocker/usage_sync.dart';
import 'services/google/google_auth_service.dart';
import 'services/google/google_sync_service.dart';
import 'services/supabase/supabase_auth_service.dart';
import 'services/supabase/supabase_sync_service.dart';

class BuzzeeApp extends StatelessWidget {
  const BuzzeeApp({
    super.key,
    required this.database,
    required this.auth,
    required this.sync,
    required this.supabaseAuth,
    required this.supabaseSync,
  });

  final AppDatabase database;
  final GoogleAuthService auth;
  final GoogleSyncService sync;
  final SupabaseAuthService supabaseAuth;
  final SupabaseSyncService supabaseSync;

  @override
  Widget build(BuildContext context) {
    return MultiRepositoryProvider(
      providers: [
        RepositoryProvider<AppDatabase>.value(value: database),
        // Provided even when unconfigured. Every consumer checks
        // GoogleAuthService.isConfigured, so the widget tree stays identical
        // with and without credentials.
        RepositoryProvider<GoogleAuthService>.value(value: auth),
        RepositoryProvider<GoogleSyncService>.value(value: sync),
        RepositoryProvider<SupabaseAuthService>.value(value: supabaseAuth),
        RepositoryProvider<SupabaseSyncService>.value(value: supabaseSync),
        RepositoryProvider<CategoryRepository>(
          create: (context) => CategoryRepository(context.read<AppDatabase>()),
        ),
        RepositoryProvider<TodoRepository>(
          create: (context) => TodoRepository(context.read<AppDatabase>()),
        ),
        RepositoryProvider<HabitRepository>(
          create: (context) => HabitRepository(context.read<AppDatabase>()),
        ),
        RepositoryProvider<ScheduledBlockRepository>(
          create: (context) =>
              ScheduledBlockRepository(context.read<AppDatabase>()),
        ),
        RepositoryProvider<BlockingRuleRepository>(
          create: (context) =>
              BlockingRuleRepository(context.read<AppDatabase>()),
        ),
        RepositoryProvider<UsageSync>(
          create: (context) => UsageSync(context.read<AppDatabase>()),
        ),
      ],
      child: MultiBlocProvider(
        providers: [
          BlocProvider<BlockingRulesCubit>(
            create: (context) =>
                BlockingRulesCubit(context.read<BlockingRuleRepository>()),
          ),
          BlocProvider<CategoriesCubit>(
            create: (context) =>
                CategoriesCubit(context.read<CategoryRepository>()),
          ),
          BlocProvider<TodosCubit>(
            create: (context) => TodosCubit(context.read<TodoRepository>()),
          ),
          BlocProvider<TodayHabitsCubit>(
            create: (context) =>
                TodayHabitsCubit(context.read<HabitRepository>()),
          ),
          BlocProvider<ScheduledTodayCubit>(
            create: (context) => ScheduledTodayCubit(
              context.read<ScheduledBlockRepository>(),
            ),
          ),
        ],
        child: MaterialApp(
          title: 'Buzzee',
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
          ),
          darkTheme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: Colors.deepPurple,
              brightness: Brightness.dark,
            ),
          ),
          home: const AppShell(),
        ),
      ),
    );
  }
}

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  int _index = 0;

  static const _screens = [
    HomeScreen(),
    CalendarScreen(),
    BlockerScreen(),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Re-push on every launch so a reinstall, a cleared app cache or a dropped
    // channel message recovers without the user having to edit a rule.
    unawaited(context.read<BlockingRuleRepository>().pushToNative());
    unawaited(context.read<UsageSync>().drain());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The native service accrues usage while Buzzee is closed; coming back is
    // when we collect it.
    if (state == AppLifecycleState.resumed) {
      unawaited(context.read<UsageSync>().drain());
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(index: _index, children: _screens),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (index) => setState(() => _index = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(Icons.calendar_today_outlined),
            selectedIcon: Icon(Icons.calendar_today),
            label: 'Calendar',
          ),
          NavigationDestination(
            icon: Icon(Icons.shield_outlined),
            selectedIcon: Icon(Icons.shield),
            label: 'Blocker',
          ),
        ],
      ),
    );
  }
}
