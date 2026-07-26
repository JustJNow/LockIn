import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../cubit/categories_cubit.dart';
import '../../data/database.dart';
import '../../repositories/category_repository.dart';
import '../../theme/palette.dart';

/// Category selector for the todo creation flow. Categories are curated
/// palette swatches, never an arbitrary color wheel — see the palette note
/// in database.dart.
class CategoryPicker extends StatelessWidget {
  const CategoryPicker({
    super.key,
    required this.selectedId,
    required this.onSelect,
  });

  final String? selectedId;
  final ValueChanged<String?> onSelect;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<CategoriesCubit, List<Category>>(
      builder: (context, categories) {
        final brightness = Theme.of(context).brightness;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              label: const Text('Unassigned'),
              selected: selectedId == null,
              onSelected: (_) => onSelect(null),
            ),
            for (final category in categories)
              InputChip(
                label: Text(category.name),
                avatar: CircleAvatar(
                  backgroundColor:
                      paletteTone(category.paletteKey, brightness).accent,
                ),
                selected: category.id == selectedId,
                onSelected: (_) => onSelect(category.id),
                onDeleted: () => _confirmDelete(context, category),
                deleteIcon: const Icon(Icons.close, size: 16),
              ),
            ActionChip(
              avatar: const Icon(Icons.add, size: 16),
              label: const Text('New'),
              onPressed: () => _createCategory(context),
            ),
          ],
        );
      },
    );
  }

  Future<void> _createCategory(BuildContext context) async {
    final categoryRepository = context.read<CategoryRepository>();
    final nameController = TextEditingController();
    String chosenKey = kPalette.keys.first;

    final created = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setState) => AlertDialog(
          title: const Text('New category'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: nameController,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Name'),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in kPalette.values)
                    GestureDetector(
                      onTap: () => setState(() => chosenKey = entry.key),
                      child: CircleAvatar(
                        radius: 16,
                        backgroundColor: entry.light.accent,
                        child: chosenKey == entry.key
                            ? const Icon(Icons.check,
                                color: Colors.white, size: 16)
                            : null,
                      ),
                    ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );

    final name = nameController.text.trim();
    if (created == true && name.isNotEmpty) {
      await categoryRepository.create(name: name, paletteKey: chosenKey);
    }
  }

  Future<void> _confirmDelete(BuildContext context, Category category) async {
    final categoryRepository = context.read<CategoryRepository>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Delete "${category.name}"?'),
        content: const Text(
          'Todos and habits in this category become unassigned. '
          'They are not deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      if (selectedId == category.id) onSelect(null);
      await categoryRepository.softDelete(category.id);
    }
  }
}
