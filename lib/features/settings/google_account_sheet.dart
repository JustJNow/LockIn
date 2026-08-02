import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../services/google/google_auth_service.dart';
import '../../services/google/google_sync_service.dart';

/// Connect / disconnect the Google account and see when sync last ran.
///
/// Reached from the account button in the Calendar app bar rather than a
/// settings tab — it is the only screen the integration affects.
class GoogleAccountSheet extends StatefulWidget {
  const GoogleAccountSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => const GoogleAccountSheet(),
    );
  }

  @override
  State<GoogleAccountSheet> createState() => _GoogleAccountSheetState();
}

class _GoogleAccountSheetState extends State<GoogleAccountSheet> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.read<GoogleAuthService>();
    final sync = context.read<GoogleSyncService>();
    final theme = Theme.of(context);

    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: StreamBuilder<GoogleAccountState>(
        stream: auth.stateChanges,
        initialData: auth.state,
        builder: (context, snapshot) {
          final state = snapshot.data ?? const GoogleAccountState.disconnected();

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Google Calendar', style: theme.textTheme.titleLarge),
              const SizedBox(height: 16),
              if (!auth.isConfigured)
                _Notice(
                  icon: Icons.info_outline,
                  text: 'No client ID in this build. Copy env.example.json to '
                      'env.json, add your web OAuth client ID, and run with '
                      '--dart-define-from-file=env.json.',
                )
              else ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    state.authorized
                        ? Icons.cloud_done_outlined
                        : Icons.cloud_off_outlined,
                    color: state.authorized ? theme.colorScheme.primary : null,
                  ),
                  title: Text(state.email ?? 'Not connected'),
                  subtitle: Text(
                    switch ((state.signedIn, state.authorized)) {
                      (false, _) =>
                        'Your calendar events will appear on the grid, and '
                            'anything you schedule is pushed back to Google.',
                      (true, false) => 'Signed in, but calendar access was not '
                          'granted. Reconnect to grant it.',
                      (true, true) => 'Two-way sync is on.',
                    },
                  ),
                ),
                StreamBuilder<GoogleSyncStatus>(
                  stream: sync.statusChanges,
                  initialData: sync.status,
                  builder: (context, statusSnapshot) {
                    final status = statusSnapshot.data!;
                    if (status.lastError != null) {
                      return _Notice(
                        icon: Icons.error_outline,
                        text: status.lastError!,
                        color: theme.colorScheme.error,
                      );
                    }
                    if (!state.authorized) return const SizedBox.shrink();
                    return _Notice(
                      icon: Icons.schedule,
                      text: status.lastSyncedAt == null
                          ? 'Not synced yet.'
                          : 'Last synced ${_relative(status.lastSyncedAt!)}.',
                    );
                  },
                ),
                if (auth.lastError != null) ...[
                  const SizedBox(height: 8),
                  _Notice(
                    icon: Icons.error_outline,
                    text: auth.lastError!,
                    color: theme.colorScheme.error,
                  ),
                ],
                const SizedBox(height: 16),
                if (_busy)
                  const Center(child: CircularProgressIndicator())
                else if (state.authorized)
                  Row(
                    children: [
                      TextButton.icon(
                        onPressed: () => _run(auth.disconnect),
                        icon: const Icon(Icons.logout),
                        label: const Text('Disconnect'),
                      ),
                      const Spacer(),
                      FilledButton.icon(
                        onPressed: () => _run(sync.syncNow),
                        icon: const Icon(Icons.sync),
                        label: const Text('Sync now'),
                      ),
                    ],
                  )
                else
                  FilledButton.icon(
                    onPressed: () => _run(() async {
                      if (await auth.connect()) await sync.syncNow();
                    }),
                    icon: const Icon(Icons.link),
                    label: Text(
                      state.signedIn ? 'Grant calendar access' : 'Connect',
                    ),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }

  String _relative(DateTime when) {
    final elapsed = DateTime.now().difference(when);
    if (elapsed.inMinutes < 1) return 'just now';
    if (elapsed.inMinutes < 60) return '${elapsed.inMinutes}m ago';
    if (elapsed.inHours < 24) return '${elapsed.inHours}h ago';
    return '${elapsed.inDays}d ago';
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.text, this.color});

  final IconData icon;
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context)
        .textTheme
        .bodySmall
        ?.copyWith(color: color ?? Theme.of(context).hintColor);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: style?.color),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: style)),
        ],
      ),
    );
  }
}
