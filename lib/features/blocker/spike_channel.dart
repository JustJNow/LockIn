import 'package:flutter/services.dart';

/// PHASE 2.5 SPIKE — THROWAWAY. Talks to SpikeForegroundDetector.kt, which
/// only logs detections (`adb logcat -s BlockerSpike`) — nothing here reads
/// or writes BlockingRules/AppUsageSamples. Phase 6 replaces this with the
/// real blocker's platform channel, not an extension of this one.
class BlockerSpikeChannel {
  static const _channel = MethodChannel('lockin/blocker_spike');

  static Future<bool> hasUsageAccess() async {
    final result = await _channel.invokeMethod<bool>('hasUsageAccess');
    return result ?? false;
  }

  static Future<void> openUsageAccessSettings() =>
      _channel.invokeMethod('openUsageAccessSettings');

  static Future<void> startSpike() => _channel.invokeMethod('startSpike');

  static Future<void> stopSpike() => _channel.invokeMethod('stopSpike');
}
