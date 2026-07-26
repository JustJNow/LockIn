import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../cubit/categories_cubit.dart';
import '../../cubit/todos_cubit.dart';
import '../../data/database.dart';
import '../../repositories/todo_repository.dart';
import '../../theme/palette.dart';
import '../todos/add_todo_sheet.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Home')),
      body: BlocBuilder<TodosCubit, List<Todo>>(
        builder: (context, todos) {
          return BlocBuilder<CategoriesCubit, List<Category>>(
            builder: (context, categories) {
              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                children: [
                  Text('Scheduled',
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  const Text(
                    'Nothing scheduled yet.',
                    style: TextStyle(color: Colors.grey),
                  ),
                  const SizedBox(height: 24),
                  Text('Unscheduled',
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  if (todos.isEmpty)
                    const Text(
                      'Nothing unscheduled.',
                      style: TextStyle(color: Colors.grey),
                    )
                  else
                    for (final todo in todos)
                      _TodoTile(
                        todo: todo,
                        category: _findCategory(categories, todo.categoryId),
                      ),
                ],
              );
            },
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => AddTodoSheet.show(context),
        icon: const Icon(Icons.add),
        label: const Text('Add Todo'),
      ),
    );
  }

  static Category? _findCategory(List<Category> categories, String? id) {
    if (id == null) return null;
    for (final category in categories) {
      if (category.id == id) return category;
    }
    return null;
  }
}

class _TodoTile extends StatelessWidget {
  const _TodoTile({required this.todo, required this.category});

  final Todo todo;
  final Category? category;

  @override
  Widget build(BuildContext context) {
    final tone = paletteTone(category?.paletteKey, Theme.of(context).brightness);
    final isDone = todo.completedAt != null;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      color: tone.fill,
      child: ListTile(
        onTap: () => AddTodoSheet.show(context, existing: todo),
        leading: Checkbox(
          value: isDone,
          onChanged: (checked) => context
              .read<TodoRepository>()
              .setCompleted(todo.id, checked ?? false),
        ),
        title: Text(
          todo.title,
          style: TextStyle(
            decoration: isDone ? TextDecoration.lineThrough : null,
          ),
        ),
        subtitle: Text(
          category == null
              ? '${todo.durationMinutes} min'
              : '${todo.durationMinutes} min • ${category!.name}',
        ),
      ),
    );
  }
}
