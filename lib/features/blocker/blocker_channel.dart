import 'dart:convert';

import 'package:flutter/services.dart';

/// Which of the blocker's four Settings-granted permissions are in place.
class BlockerPermissions {
  const BlockerPermissions({
    required this.usageStats,
    required this.overlay,
    required this.accessibility,
    required this.batteryExempt,
  });

  const BlockerPermissions.unknown()
      : usageStats = false,
        overlay = false,
        accessibility = false,
        batteryExempt = false;

  /// Rebuilds usage after the service restarts.
  final bool usageStats;

  /// Draws the block screen.
  final bool overlay;

  /// Detects the foreground app at all.
  final bool accessibility;

  /// Keeps the service alive under Doze and OEM battery managers.
  final bool batteryExempt;

  /// The two without which nothing blocks at all.
  bool get canBlock => accessibility && overlay;

  bool get allGranted =>
      usageStats && overlay && accessibility && batteryExempt;
}

/// One launchable app, for the rule picker.
class InstalledApp {
  const InstalledApp({
    required this.packageName,
    required this.label,
    required this.icon,
  });

  final String packageName;
  final String label;
  final Uint8List? icon;
}

/// A usage bucket drained from the native store.
class DrainedUsage {
  const DrainedUsage({
    required this.packageName,
    required this.windowStartMillis,
    required this.seconds,
  });

  final String packageName;
  final int windowStartMillis;
  final int seconds;
}

/// Dart side of the `buzzee/blocker` platform channel.
///
/// The native service owns live quota state because it has to keep working
/// while no Dart isolate exists. This is the only seam between the two: Flutter
/// pushes rules down, and drains accumulated usage back up.
class BlockerChannel {
  const BlockerChannel._();

  static const _channel = MethodChannel('buzzee/blocker');

  static Future<BlockerPermissions> permissions() async {
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>('permissions');
      if (result == null) return const BlockerPermissions.unknown();
      return BlockerPermissions(
        usageStats: result['usageStats'] == true,
        overlay: result['overlay'] == true,
        accessibility: result['accessibility'] == true,
        batteryExempt: result['batteryExempt'] == true,
      );
    } on PlatformException {
      return const BlockerPermissions.unknown();
    } on MissingPluginException {
      // Non-Android host (tests, desktop). Treat as "nothing granted" rather
      // than crashing a screen the user can still read.
      return const BlockerPermissions.unknown();
    }
  }

  static Future<void> openUsageAccessSettings() => _invoke('openUsageAccessSettings');
  static Future<void> openOverlaySettings() => _invoke('openOverlaySettings');
  static Future<void> openAccessibilitySettings() => _invoke('openAccessibilitySettings');
  static Future<void> requestBatteryExemption() => _invoke('requestBatteryExemption');

  static Future<List<InstalledApp>> installedApps() async {
    try {
      final result = await _channel.invokeListMethod<Map<Object?, Object?>>('installedApps');
      if (result == null) return const [];
      return [
        for (final item in result)
          InstalledApp(
            packageName: item['packageName'] as String? ?? '',
            label: item['label'] as String? ?? '',
            icon: item['icon'] as Uint8List?,
          ),
      ]..removeWhere((app) => app.packageName.isEmpty);
    } on PlatformException {
      return const [];
    } on MissingPluginException {
      return const [];
    }
  }

  /// Replaces the native rule cache. Called after every rule mutation so the
  /// cache can never disagree with Drift.
  static Future<void> syncRules(List<Map<String, Object?>> rules) =>
      _invoke('syncRules', jsonEncode(rules));

  /// Returns accumulated usage. Native keeps the *current* window's counter —
  /// clearing it would hand back a fresh quota every time the app is opened —
  /// so callers must upsert on `(packageName, windowStart)`, not add.
  static Future<List<DrainedUsage>> drainUsage() async {
    try {
      final raw = await _channel.invokeMethod<String>('drainUsage');
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw) as List<dynamic>;
      return [
        for (final item in decoded.cast<Map<String, dynamic>>())
          DrainedUsage(
            packageName: item['packageName'] as String,
            windowStartMillis: (item['windowStartMillis'] as num).toInt(),
            seconds: (item['seconds'] as num).toInt(),
          ),
      ];
    } on PlatformException {
      return const [];
    } on MissingPluginException {
      return const [];
    }
  }

  static Future<void> _invoke(String method, [Object? arguments]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on PlatformException {
      // Nothing the user can do about a failed Settings intent.
    } on MissingPluginException {
      // Non-Android host.
    }
  }
}
