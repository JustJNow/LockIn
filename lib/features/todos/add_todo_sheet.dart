import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/database.dart';
import '../../repositories/todo_repository.dart';
import '../categories/category_picker.dart';

class AddTodoSheet extends StatefulWidget {
  const AddTodoSheet({super.key, this.existing});

  final Todo? existing;

  static Future<void> show(BuildContext context, {Todo? existing}) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => AddTodoSheet(existing: existing),
    );
  }

  @override
  State<AddTodoSheet> createState() => _AddTodoSheetState();
}

class _AddTodoSheetState extends State<AddTodoSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _titleController;
  late final TextEditingController _notesController;
  late final TextEditingController _durationController;
  String? _categoryId;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _titleController = TextEditingController(text: existing?.title ?? '');
    _notesController = TextEditingController(text: existing?.notes ?? '');
    _durationController =
        TextEditingController(text: existing?.durationMinutes.toString());
    _categoryId = existing?.categoryId;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _notesController.dispose();
    _durationController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    final repository = context.read<TodoRepository>();
    final title = _titleController.text.trim();
    final notes = _notesController.text.trim();
    final duration = int.parse(_durationController.text.trim());

    if (widget.existing == null) {
      await repository.create(
        title: title,
        notes: notes.isEmpty ? null : notes,
        durationMinutes: duration,
        categoryId: _categoryId,
      );
    } else {
      await repository.update(
        widget.existing!.id,
        title: title,
        notes: notes.isEmpty ? null : notes,
        durationMinutes: duration,
        categoryId: _categoryId,
      );
    }

    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _delete() async {
    await context.read<TodoRepository>().softDelete(widget.existing!.id);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.existing != null;
    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              isEditing ? 'Edit todo' : 'New todo',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _titleController,
              decoration: const InputDecoration(labelText: 'Title'),
              validator: (value) => (value == null || value.trim().isEmpty)
                  ? 'Title is required'
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _notesController,
              decoration: const InputDecoration(labelText: 'Notes (optional)'),
              maxLines: 3,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _durationController,
              decoration:
                  const InputDecoration(labelText: 'Duration (minutes)'),
              keyboardType: TextInputType.number,
              validator: (value) {
                final minutes = int.tryParse(value ?? '');
                if (minutes == null || minutes <= 0) {
                  return 'Enter a duration in minutes';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            CategoryPicker(
              selectedId: _categoryId,
              onSelect: (id) => setState(() => _categoryId = id),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                if (isEditing)
                  TextButton(onPressed: _delete, child: const Text('Delete')),
                const Spacer(),
                FilledButton(
                  onPressed: _submit,
                  child: Text(isEditing ? 'Save' : 'Add'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
