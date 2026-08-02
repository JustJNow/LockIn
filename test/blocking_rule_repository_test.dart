import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:buzzee/data/database.dart';
import 'package:buzzee/repositories/blocking_rule_repository.dart';

/// Captures what the repository pushes to the native rule cache.
class _RuleSpy {
  _RuleSpy() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'syncRules') {
        pushes.add(
          (jsonDecode(call.arguments as String) as List<dynamic>)
              .cast<Map<String, dynamic>>(),
        );
      }
      return null;
    });
  }

  static const _channel = MethodChannel('buzzee/blocker');
  final pushes = <List<Map<String, dynamic>>>[];

  List<Map<String, dynamic>> get last => pushes.last;

  void dispose() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late BlockingRuleRepository repo;
  late _RuleSpy spy;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = BlockingRuleRepository(db);
    spy = _RuleSpy();
  });

  tearDown(() async {
    spy.dispose();
    await db.close();
  });

  Future<void> addInstagram({int minutes = 10}) => repo.create(
        packageName: 'com.instagram.android',
        quotaMinutes: minutes,
        window: QuotaWindow.hourly,
      );

  test('creating a rule stores it and pushes it to native', () async {
    await addInstagram();

    final rules = await repo.all();
    expect(rules, hasLength(1));
    expect(rules.single.packageName, 'com.instagram.android');
    expect(rules.single.quotaMinutes, 10);
    expect(rules.single.window, QuotaWindow.hourly);
    expect(rules.single.enabled, isTrue);

    expect(spy.last, hasLength(1));
    expect(spy.last.single['packageName'], 'com.instagram.android');
    expect(spy.last.single['quotaMinutes'], 10);
    expect(spy.last.single['window'], 'hourly');
    expect(spy.last.single['enabled'], true);
  });

  test('re-adding the same app and window updates rather than duplicating',
      () async {
    // The table has a unique key on (packageName, window); without the upsert
    // this would throw and the sheet would look broken.
    await addInstagram(minutes: 10);
    await addInstagram(minutes: 25);

    final rules = await repo.all();
    expect(rules, hasLength(1));
    expect(rules.single.quotaMinutes, 25);
  });

  test('the same app can have both an hourly and a daily rule', () async {
    await addInstagram();
    await repo.create(
      packageName: 'com.instagram.android',
      quotaMinutes: 60,
      window: QuotaWindow.daily,
    );

    expect(await repo.all(), hasLength(2));
  });

  test('disabling a rule keeps it but marks it disabled for native', () async {
    await addInstagram();
    final id = (await repo.all()).single.id;

    await repo.setEnabled(id, false);

    expect((await repo.all()).single.enabled, isFalse);
    expect(spy.last.single['enabled'], false);
  });

  test('changing the quota pushes the new value', () async {
    await addInstagram();
    final id = (await repo.all()).single.id;

    await repo.setQuota(id, 45);

    expect((await repo.all()).single.quotaMinutes, 45);
    expect(spy.last.single['quotaMinutes'], 45);
  });

  test('deleting a rule removes it and pushes the shortened set', () async {
    // blocking_rules is local-only with no SyncMeta, so a hard delete is
    // correct here — the tombstone invariant governs syncable tables.
    await addInstagram();
    final id = (await repo.all()).single.id;

    await repo.delete(id);

    expect(await repo.all(), isEmpty);
    expect(spy.last, isEmpty);
  });

  test('every mutation re-pushes the whole set, so a dropped message heals',
      () async {
    await addInstagram();
    await repo.create(
      packageName: 'com.android.chrome',
      quotaMinutes: 30,
      window: QuotaWindow.daily,
    );

    expect(spy.last, hasLength(2));
    expect(
      spy.last.map((r) => r['packageName']).toSet(),
      {'com.instagram.android', 'com.android.chrome'},
    );
  });

  test('pushToNative can be called standalone on app start', () async {
    await addInstagram();
    spy.pushes.clear();

    await repo.pushToNative();

    expect(spy.pushes, hasLength(1));
    expect(spy.last, hasLength(1));
  });

  test('watchAll emits rule changes', () async {
    final emissions = <int>[];
    final sub = repo.watchAll().listen((rules) => emissions.add(rules.length));

    await addInstagram();
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(emissions.last, 1);
    await sub.cancel();
  });
}
