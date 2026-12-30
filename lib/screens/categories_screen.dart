import 'package:material_ui/material_ui.dart';

import '../data/app_database.dart';
import '../models/models.dart';
import '../utils/friendly_error.dart';

class CategoriesScreen extends StatefulWidget {
  const CategoriesScreen({super.key});

  @override
  State<CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends State<CategoriesScreen> {
  List<Category> _categories = const [];
  Map<int, int> _productCounts = const {};
  bool _loading = true;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final categories = await AppDatabase.instance.getCategories();
      final products = await AppDatabase.instance.getProducts();
      final counts = <int, int>{};
      for (final p in products) {
        final cid = p.categoryId;
        if (cid != null) counts[cid] = (counts[cid] ?? 0) + 1;
      }
      if (!mounted) return;
      setState(() {
        _categories = categories;
        _productCounts = counts;
        _loading = false;
        _errorText = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorText = friendlyError(e, 'Could not load categories.');
      });
    }
  }

  Future<void> _addCategory() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => const _CategoryNameDialog(title: 'Add Category'),
    );
    if (name == null || !mounted) return;
    try {
      await AppDatabase.instance.getOrCreateCategory(name);
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Category "$name" ready')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e, 'Could not add category.'))),
      );
    }
  }

  Future<void> _renameCategory(Category category) async {
    final id = category.id;
    if (id == null) return;
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _CategoryNameDialog(
        title: 'Rename Category',
        initialValue: category.name,
      ),
    );
    if (name == null || name == category.name || !mounted) return;
    try {
      await AppDatabase.instance.renameCategory(id, name);
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Renamed to "$name"')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e, 'Could not rename category.'))),
      );
    }
  }

  Future<void> _deleteCategory(Category category) async {
    final id = category.id;
    if (id == null) return;
    final count = _productCounts[id] ?? 0;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Category?'),
        content: Text(
          count > 0
              ? 'Delete "${category.name}"? $count product${count == 1 ? '' : 's'} will become Uncategorized (none will be deleted).'
              : 'Delete "${category.name}"?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await AppDatabase.instance.deleteCategory(id);
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e, 'Could not delete category.'))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Manage Categories')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addCategory,
        icon: const Icon(Icons.add),
        label: const Text('Add Category'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _errorText != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_errorText!),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _load,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Retry'),
                      ),
                    ],
                  ),
                )
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 840),
                    child: _categories.isEmpty
                        ? Center(
                            child: Text(
                              'No categories yet. Tap "Add Category" to create one.',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodyMedium
                                  ?.copyWith(color: cs.onSurfaceVariant),
                            ),
                          )
                        : ListView(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
                            children: [
                              Card(
                                clipBehavior: Clip.antiAlias,
                                child: Column(
                                  children: [
                                    for (var i = 0;
                                        i < _categories.length;
                                        i++) ...[
                                      if (i > 0) const Divider(height: 1),
                                      Builder(
                                        builder: (context) {
                                          final cat = _categories[i];
                                          final count =
                                              _productCounts[cat.id] ?? 0;
                                          return ListTile(
                                            leading: const Icon(
                                              Icons.label_outline_rounded,
                                            ),
                                            title: Text(cat.name),
                                            subtitle: Text(
                                              '$count product${count == 1 ? '' : 's'}',
                                            ),
                                            trailing: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                IconButton(
                                                  tooltip: 'Rename category',
                                                  icon: const Icon(
                                                    Icons.edit_outlined,
                                                  ),
                                                  onPressed: () =>
                                                      _renameCategory(cat),
                                                ),
                                                IconButton(
                                                  tooltip: 'Delete category',
                                                  icon: const Icon(
                                                    Icons.delete_outline,
                                                  ),
                                                  onPressed: () =>
                                                      _deleteCategory(cat),
                                                ),
                                              ],
                                            ),
                                          );
                                        },
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
    );
  }
}

class _CategoryNameDialog extends StatefulWidget {
  final String title;
  final String initialValue;

  const _CategoryNameDialog({required this.title, this.initialValue = ''});

  @override
  State<_CategoryNameDialog> createState() => _CategoryNameDialogState();
}

class _CategoryNameDialogState extends State<_CategoryNameDialog> {
  late final _ctrl = TextEditingController(text: widget.initialValue);
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final trimmed = _ctrl.text.trim();
    if (trimmed.isEmpty) {
      setState(() => _error = 'Enter a category name');
      return;
    }
    Navigator.of(context).pop(trimmed);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        decoration: InputDecoration(
          labelText: 'Category Name',
          hintText: 'e.g. Canned Goods, Hygiene, School Supplies',
          errorText: _error,
          border: const OutlineInputBorder(),
        ),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
