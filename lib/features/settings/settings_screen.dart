import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../services/google/google_auth_service.dart';
import '../../services/supabase/supabase_auth_service.dart';
import '../../services/supabase/supabase_sync_service.dart';
import 'google_account_sheet.dart';

/// One home for both accounts.
///
/// The Google section stays in [GoogleAccountSheet] and is opened from here
/// rather than inlined: that sheet is already wired and verified, and copying
/// it would be churn for no behavioural gain. The Calendar app bar keeps its
/// own sync/refresh button — that is a per-screen action, not account
/// management.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  static Future<void> open(BuildContext context) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: const [
          _GoogleTile(),
          Divider(height: 1),
          _SupabaseSection(),
        ],
      ),
    );
  }
}

class _GoogleTile extends StatelessWidget {
  const _GoogleTile();

  @override
  Widget build(BuildContext context) {
    final auth = context.read<GoogleAuthService>();

    return StreamBuilder<GoogleAccountState>(
      stream: auth.stateChanges,
      initialData: auth.state,
      builder: (context, snapshot) {
        final state = snapshot.data ?? const GoogleAccountState.disconnected();
        return ListTile(
          leading: const Icon(Icons.calendar_month_outlined),
          title: const Text('Google Calendar'),
          subtitle: Text(
            !auth.isConfigured
                ? 'No client ID in this build'
                : state.authorized
                    ? '${state.email} · two-way sync on'
                    : 'Not connected',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => GoogleAccountSheet.show(context),
        );
      },
    );
  }
}

class _SupabaseSection extends StatefulWidget {
  const _SupabaseSection();

  @override
  State<_SupabaseSection> createState() => _SupabaseSectionState();
}

class _SupabaseSectionState extends State<_SupabaseSection> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _busy = false;
  String? _notice;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _run(Future<bool> Function() action, String successNotice) async {
    setState(() {
      _busy = true;
      _notice = null;
    });
    final ok = await action();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _notice = ok ? successNotice : null;
    });
    if (ok) await context.read<SupabaseSyncService>().syncNow();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.read<SupabaseAuthService>();
    final sync = context.read<SupabaseSyncService>();
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Backup & sync', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            'Everything works offline. This keeps a copy on the server so a '
            'lost phone is not a lost history.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          if (!auth.isConfigured)
            Text(
              'No Supabase project in this build. Add SUPABASE_URL and '
              'SUPABASE_ANON_KEY to env.json and run with '
              '--dart-define-from-file=env.json.',
              style: theme.textTheme.bodySmall,
            )
          else
            StreamBuilder<SupabaseAccountState>(
              stream: auth.stateChanges,
              initialData: auth.state,
              builder: (context, snapshot) {
                final state =
                    snapshot.data ?? const SupabaseAccountState.signedOut();
                return state.signedIn
                    ? _signedIn(context, auth, sync, state)
                    : _signedOut(context, auth, theme);
              },
            ),
        ],
      ),
    );
  }

  Widget _signedIn(
    BuildContext context,
    SupabaseAuthService auth,
    SupabaseSyncService sync,
    SupabaseAccountState state,
  ) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.cloud_done_outlined,
              color: theme.colorScheme.primary),
          title: Text(state.email ?? 'Signed in'),
          subtitle: StreamBuilder<SupabaseSyncStatus>(
            stream: sync.statusChanges,
            initialData: sync.status,
            builder: (context, snapshot) {
              final status = snapshot.data!;
              if (status.lastError != null) {
                return Text(
                  status.lastError!,
                  style: TextStyle(color: theme.colorScheme.error),
                );
              }
              if (status.syncing) return const Text('Syncing…');
              return Text(
                status.lastSyncedAt == null
                    ? 'Not synced yet.'
                    : 'Last synced ${_relative(status.lastSyncedAt!)}.',
              );
            },
          ),
        ),
        Row(
          children: [
            TextButton.icon(
              onPressed: _busy
                  ? null
                  : () async {
                      setState(() => _busy = true);
                      await auth.signOut();
                      if (mounted) setState(() => _busy = false);
                    },
              icon: const Icon(Icons.logout),
              label: const Text('Sign out'),
            ),
            const Spacer(),
            FilledButton.icon(
              onPressed: _busy ? null : sync.syncNow,
              icon: const Icon(Icons.sync),
              label: const Text('Sync now'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _signedOut(
    BuildContext context,
    SupabaseAuthService auth,
    ThemeData theme,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _emailController,
          decoration: const InputDecoration(labelText: 'Email'),
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _passwordController,
          decoration: const InputDecoration(labelText: 'Password'),
          obscureText: true,
        ),
        if (auth.lastError != null) ...[
          const SizedBox(height: 8),
          Text(
            auth.lastError!,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.error),
          ),
        ],
        if (_notice != null) ...[
          const SizedBox(height: 8),
          Text(_notice!, style: theme.textTheme.bodySmall),
        ],
        const SizedBox(height: 12),
        if (_busy)
          const Center(child: CircularProgressIndicator())
        else
          Row(
            children: [
              TextButton(
                onPressed: () => _run(
                  () => auth.signUp(
                    email: _emailController.text.trim(),
                    password: _passwordController.text,
                  ),
                  // Supabase confirms email by default, so a successful sign-up
                  // does not mean a session — say so rather than looking broken.
                  'Account created. Check your email to confirm, then sign in.',
                ),
                child: const Text('Create account'),
              ),
              const Spacer(),
              FilledButton(
                onPressed: () => _run(
                  () => auth.signIn(
                    email: _emailController.text.trim(),
                    password: _passwordController.text,
                  ),
                  'Signed in.',
                ),
                child: const Text('Sign in'),
              ),
            ],
          ),
      ],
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
