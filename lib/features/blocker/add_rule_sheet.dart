import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/database.dart';
import '../../repositories/blocking_rule_repository.dart';
import 'blocker_channel.dart';

/// CLAUDE.md's stated target, and what the sheet opens on.
const _defaultPackage = 'com.instagram.android';
const _defaultQuotaMinutes = 10;

/// Cached for the session. Encoding every launcher icon to PNG across the
/// platform channel is slow enough that doing it per rebuild is noticeable.
List<InstalledApp>? _appCache;

class AddRuleSheet extends StatefulWidget {
  const AddRuleSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const AddRuleSheet(),
    );
  }

  @override
  State<AddRuleSheet> createState() => _AddRuleSheetState();
}

class _AddRuleSheetState extends State<AddRuleSheet> {
  final _searchController = TextEditingController();
  final _quotaController =
      TextEditingController(text: '$_defaultQuotaMinutes');

  List<InstalledApp>? _apps;
  InstalledApp? _selected;
  QuotaWindow _window = QuotaWindow.hourly;
  String _search = '';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _loadApps();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _quotaController.dispose();
    super.dispose();
  }

  Future<void> _loadApps() async {
    final apps = _appCache ??= await BlockerChannel.installedApps();
    if (!mounted) return;
    setState(() {
      _apps = apps;
      _selected = apps.where((a) => a.packageName == _defaultPackage).firstOrNull;
    });
  }

  Future<void> _save() async {
    final app = _selected;
    final quota = int.tryParse(_quotaController.text.trim());
    if (app == null || quota == null || quota < 0) return;

    setState(() => _saving = true);
    await context.read<BlockingRuleRepository>().create(
          packageName: app.packageName,
          quotaMinutes: quota,
          window: _window,
        );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final apps = _apps;
    final filtered = apps == null
        ? const <InstalledApp>[]
        : apps
            .where((a) => a.label.toLowerCase().contains(_search.toLowerCase()))
            .toList();

    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Block an app', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _quotaController,
                  decoration: const InputDecoration(
                    labelText: 'Minutes allowed',
                  ),
                  keyboardType: TextInputType.number,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: SegmentedButton<QuotaWindow>(
                  segments: const [
                    ButtonSegment(
                      value: QuotaWindow.hourly,
                      label: Text('per hour'),
                    ),
                    ButtonSegment(
                      value: QuotaWindow.daily,
                      label: Text('per day'),
                    ),
                  ],
                  selected: {_window},
                  onSelectionChanged: (s) => setState(() => _window = s.first),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _searchController,
            decoration: const InputDecoration(
              labelText: 'Search apps',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (value) => setState(() => _search = value),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 280,
            child: apps == null
                ? const Center(child: CircularProgressIndicator())
                : filtered.isEmpty
                    ? const Center(child: Text('No apps match.'))
                    : ListView.builder(
                        itemCount: filtered.length,
                        itemBuilder: (context, index) {
                          final app = filtered[index];
                          final isSelected =
                              app.packageName == _selected?.packageName;
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            selected: isSelected,
                            onTap: () => setState(() => _selected = app),
                            leading: app.icon == null
                                ? const Icon(Icons.android)
                                : Image.memory(app.icon!, width: 32, height: 32),
                            title: Text(app.label),
                            trailing: isSelected
                                ? const Icon(Icons.check_circle)
                                : null,
                          );
                        },
                      ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Spacer(),
              FilledButton(
                onPressed: _selected == null || _saving ? null : _save,
                child: const Text('Add rule'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
