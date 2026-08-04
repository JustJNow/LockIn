import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../cubit/blocking_rules_cubit.dart';
import '../../data/database.dart';
import '../../repositories/blocking_rule_repository.dart';
import '../../services/blocker/usage_sync.dart';
import 'add_rule_sheet.dart';
import 'blocker_channel.dart';

/// Quota rules, today's usage, and the permission checklist.
///
/// Permissions are all Settings flips rather than runtime dialogs, so the
/// checklist has to say what actually breaks without each — a row that just
/// says "not granted" gives no reason to go and fix it.
class BlockerScreen extends StatefulWidget {
  const BlockerScreen({super.key});

  @override
  State<BlockerScreen> createState() => _BlockerScreenState();
}

class _BlockerScreenState extends State<BlockerScreen>
    with WidgetsBindingObserver {
  BlockerPermissions _permissions = const BlockerPermissions.unknown();
  Map<String, String> _labels = const {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
    _loadLabels();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Permissions are granted in Settings, so returning to the app is the only
    // moment we can learn one changed.
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final permissions = await BlockerChannel.permissions();
    if (mounted) setState(() => _permissions = permissions);
  }

  Future<void> _loadLabels() async {
    final apps = await BlockerChannel.installedApps();
    if (!mounted) return;
    setState(() => _labels = {for (final a in apps) a.packageName: a.label});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Blocker')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => AddRuleSheet.show(context),
        icon: const Icon(Icons.add),
        label: const Text('Block an app'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          _PermissionChecklist(
            permissions: _permissions,
            onChanged: _refresh,
          ),
          const SizedBox(height: 24),
          Text('Rules', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          _RuleList(labels: _labels),
        ],
      ),
    );
  }
}

class _PermissionChecklist extends StatelessWidget {
  const _PermissionChecklist({required this.permissions, required this.onChanged});

  final BlockerPermissions permissions;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (permissions.allGranted) {
      return Row(
        children: [
          Icon(Icons.verified_user, color: theme.colorScheme.primary, size: 20),
          const SizedBox(width: 8),
          const Expanded(child: Text('All permissions granted.')),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Permissions', style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        if (!permissions.canBlock)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              'Blocking is off until accessibility and the overlay are both on.',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.error),
            ),
          ),
        _PermissionTile(
          granted: permissions.accessibility,
          title: 'Accessibility service',
          consequence: 'Buzzee cannot tell which app is open, so nothing is '
              'blocked. It reads only package names, never screen content.',
          action: 'Open accessibility settings',
          onPressed: () async {
            await BlockerChannel.openAccessibilitySettings();
            onChanged();
          },
        ),
        _PermissionTile(
          granted: permissions.overlay,
          title: 'Display over other apps',
          consequence: 'The block screen cannot be drawn, so a used-up quota '
              'does nothing.',
          action: 'Open overlay settings',
          onPressed: () async {
            await BlockerChannel.openOverlaySettings();
            onChanged();
          },
        ),
        _PermissionTile(
          granted: permissions.usageStats,
          title: 'Usage access',
          consequence: 'Usage cannot be rebuilt after a restart, so every '
              'reboot hands back a fresh quota.',
          action: 'Open usage access settings',
          onPressed: () async {
            await BlockerChannel.openUsageAccessSettings();
            onChanged();
          },
        ),
        _PermissionTile(
          granted: permissions.batteryExempt,
          title: 'Ignore battery optimisation',
          consequence: 'Android may kill the service, and blocking then stops '
              'silently — you only notice by not being blocked.',
          action: 'Request exemption',
          onPressed: () async {
            await BlockerChannel.requestBatteryExemption();
            onChanged();
          },
        ),
      ],
    );
  }
}

class _PermissionTile extends StatelessWidget {
  const _PermissionTile({
    required this.granted,
    required this.title,
    required this.consequence,
    required this.action,
    required this.onPressed,
  });

  final bool granted;
  final String title;
  final String consequence;
  final String action;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            granted ? Icons.check_circle : Icons.radio_button_unchecked,
            size: 20,
            color: granted ? theme.colorScheme.primary : theme.hintColor,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.bodyMedium),
                if (!granted) ...[
                  Text(consequence, style: theme.textTheme.bodySmall),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: onPressed,
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(0, 32),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(action),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RuleList extends StatelessWidget {
  const _RuleList({required this.labels});

  final Map<String, String> labels;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<BlockingRulesCubit, List<BlockingRule>>(
      builder: (context, rules) {
        if (rules.isEmpty) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('No rules yet.', style: TextStyle(color: Colors.grey)),
          );
        }

        return StreamBuilder<Map<String, int>>(
          stream: context.read<UsageSync>().watchTodaySeconds(),
          builder: (context, snapshot) {
            final usage = snapshot.data ?? const <String, int>{};
            return Column(
              children: [
                for (final rule in rules)
                  _RuleTile(
                    rule: rule,
                    label: labels[rule.packageName] ?? rule.packageName,
                    secondsToday: usage[rule.packageName] ?? 0,
                  ),
              ],
            );
          },
        );
      },
    );
  }
}

class _RuleTile extends StatelessWidget {
  const _RuleTile({
    required this.rule,
    required this.label,
    required this.secondsToday,
  });

  final BlockingRule rule;
  final String label;
  final int secondsToday;

  @override
  Widget build(BuildContext context) {
    final repository = context.read<BlockingRuleRepository>();
    final per = rule.window == QuotaWindow.hourly ? 'hour' : 'day';
    final minutesToday = (secondsToday / 60).floor();

    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label),
      subtitle: Text(
        '${rule.quotaMinutes} min per $per  ·  $minutesToday min used today',
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Switch(
            value: rule.enabled,
            onChanged: (value) => repository.setEnabled(rule.id, value),
          ),
          IconButton(
            tooltip: 'Remove rule',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => repository.delete(rule.id),
          ),
        ],
      ),
    );
  }
}
