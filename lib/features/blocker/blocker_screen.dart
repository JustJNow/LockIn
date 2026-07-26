import 'package:flutter/material.dart';

import 'spike_channel.dart';

/// PHASE 2.5 SPIKE UI — throwaway. Confirms UsageStatsManager polling
/// detects foreground-app changes before Phase 6 builds the real blocker.
/// Detections are logged, not shown here — check `adb logcat -s BlockerSpike`.
class BlockerScreen extends StatefulWidget {
  const BlockerScreen({super.key});

  @override
  State<BlockerScreen> createState() => _BlockerScreenState();
}

class _BlockerScreenState extends State<BlockerScreen>
    with WidgetsBindingObserver {
  bool? _hasAccess;
  bool _spikeRunning = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshAccess();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshAccess();
  }

  Future<void> _refreshAccess() async {
    final hasAccess = await BlockerSpikeChannel.hasUsageAccess();
    if (mounted) setState(() => _hasAccess = hasAccess);
  }

  @override
  Widget build(BuildContext context) {
    final hasAccess = _hasAccess;
    return Scaffold(
      appBar: AppBar(title: const Text('Blocker')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Phase 2.5 spike — de-risking UsageStatsManager polling '
              'before the real blocker (Phase 6). Detections are logged, '
              'not shown here: adb logcat -s BlockerSpike',
              style: TextStyle(color: Colors.grey),
            ),
            const SizedBox(height: 24),
            if (hasAccess == null)
              const Center(child: CircularProgressIndicator())
            else ...[
              Row(
                children: [
                  Icon(
                    hasAccess ? Icons.check_circle : Icons.cancel,
                    color: hasAccess ? Colors.green : Colors.red,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    hasAccess
                        ? 'Usage access granted'
                        : 'Usage access not granted',
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (!hasAccess)
                FilledButton(
                  onPressed: BlockerSpikeChannel.openUsageAccessSettings,
                  child: const Text('Open Usage Access Settings'),
                )
              else ...[
                FilledButton(
                  onPressed: _spikeRunning
                      ? null
                      : () async {
                          await BlockerSpikeChannel.startSpike();
                          if (mounted) setState(() => _spikeRunning = true);
                        },
                  child: const Text('Start spike'),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: !_spikeRunning
                      ? null
                      : () async {
                          await BlockerSpikeChannel.stopSpike();
                          if (mounted) setState(() => _spikeRunning = false);
                        },
                  child: const Text('Stop spike'),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
