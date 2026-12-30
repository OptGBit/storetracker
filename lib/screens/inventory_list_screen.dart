import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../data/app_database.dart';
import '../models/models.dart';
import 'product_detail_screen.dart';
import 'product_form_screen.dart';

class InventoryListScreen extends StatefulWidget {
  const InventoryListScreen({super.key});

  @override
  State<InventoryListScreen> createState() => InventoryListScreenState();
}

class InventoryListScreenState extends State<InventoryListScreen> {
  final _searchCtrl = TextEditingController();
  Timer? _searchDebounce;
  int _refreshSeq = 0;

  List<Product> _products = const [];
  Map<int, File?> _photoFiles = const {};
  List<Category> _categories = const [];
  List<String> _suppliers = const [];
  String _stockFilter = 'all';
  int? _categoryId;
  String? _supplier;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void applyStockFilter(String filter, {bool clearOtherFilters = false}) {
    _searchDebounce?.cancel();
    setState(() {
      _stockFilter = filter;
      if (clearOtherFilters) {
        _searchCtrl.clear();
        _categoryId = null;
        _supplier = null;
      }
    });
    refresh();
  }

  void _onSearchChanged(String _) {
    setState(() {});
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 250), refresh);
  }

  Future<void> refresh() async {
    final seq = ++_refreshSeq;
    try {
      final categories = await AppDatabase.instance.getCategories();
      final suppliers = await AppDatabase.instance.getSuppliers();

      var nextCategoryId = _categoryId;
      var nextSupplier = _supplier;
      if (nextCategoryId != null &&
          !categories.any((c) => c.id == nextCategoryId)) {
        nextCategoryId = null;
      }
      if (nextSupplier != null && !suppliers.contains(nextSupplier)) {
        nextSupplier = null;
      }

      final products = await AppDatabase.instance.getProducts(
        query: _searchCtrl.text,
        categoryId: nextCategoryId,
        supplier: nextSupplier,
        stockFilter: _stockFilter,
      );

      final photoFiles = <int, File?>{};
      for (final prod in products) {
        if (prod.id != null && prod.photoFilename != null) {
          photoFiles[prod.id!] =
              await AppDatabase.instance.resolvePhotoFile(prod.photoFilename);
        }
      }

      if (!mounted || seq != _refreshSeq) return;
      setState(() {
        _categories = categories;
        _suppliers = suppliers;
        _categoryId = nextCategoryId;
        _supplier = nextSupplier;
        _products = products;
        _photoFiles = photoFiles;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || seq != _refreshSeq) return;
      setState(() {
        _error = 'Failed to load inventory: $e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final safeCategoryId =
        _categories.any((c) => c.id == _categoryId) ? _categoryId : null;
    final safeSupplier = _suppliers.contains(_supplier) ? _supplier : null;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: SearchBar(
            controller: _searchCtrl,
            hintText: 'Search name, SKU, or barcode...',
            leading: const Icon(Icons.search),
            trailing: [
              if (_searchCtrl.text.isNotEmpty)
                IconButton(
                  icon: const Icon(Icons.clear),
                  onPressed: () {
                    _searchDebounce?.cancel();
                    _searchCtrl.clear();
                    setState(() {});
                    refresh();
                  },
                ),
            ],
            onChanged: _onSearchChanged,
          ),
        ),

        // Stock status filter chips
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              for (final entry in const [
                ('all', 'All'),
                ('low', 'Low Stock'),
                ('out', 'Out of Stock'),
                ('expiring', 'Expiring'),
              ])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FilterChip(
                    label: Text(entry.$2),
                    selected: _stockFilter == entry.$1,
                    onSelected: (_) => applyStockFilter(entry.$1),
                  ),
                ),
            ],
          ),
        ),

        // Category & Supplier dropdown filters
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<int?>(
                  key: ValueKey(safeCategoryId),
                  initialValue: safeCategoryId,
                  isExpanded: true,
                  isDense: true,
                  decoration: const InputDecoration(
                    labelText: 'Category',
                    border: OutlineInputBorder(),
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('All', overflow: TextOverflow.ellipsis),
                    ),
                    ..._categories.map(
                      (c) => DropdownMenuItem(
                        value: c.id,
                        child: Text(c.name, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                  ],
                  onChanged: (v) {
                    setState(() => _categoryId = v);
                    refresh();
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButtonFormField<String?>(
                  key: ValueKey(safeSupplier),
                  initialValue: safeSupplier,
                  isExpanded: true,
                  isDense: true,
                  decoration: const InputDecoration(
                    labelText: 'Supplier',
                    border: OutlineInputBorder(),
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('All', overflow: TextOverflow.ellipsis),
                    ),
                    ..._suppliers.map(
                      (s) => DropdownMenuItem(
                        value: s,
                        child: Text(s, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                  ],
                  onChanged: (v) {
                    setState(() => _supplier = v);
                    refresh();
                  },
                ),
              ),
            ],
          ),
        ),

        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null && _products.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.error_outline_rounded,
                                size: 48, color: cs.error),
                            const SizedBox(height: 12),
                            Text(_error!, textAlign: TextAlign.center),
                            const SizedBox(height: 12),
                            FilledButton.icon(
                              onPressed: () {
                                setState(() {
                                  _loading = true;
                                  _error = null;
                                });
                                refresh();
                              },
                              icon: const Icon(Icons.refresh),
                              label: const Text('Retry'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : _products.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.inventory_2_outlined,
                                  size: 56, color: cs.onSurfaceVariant),
                              const SizedBox(height: 8),
                              const Text('No matching products found.'),
                              const SizedBox(height: 12),
                              FilledButton.icon(
                                onPressed: () async {
                                  final id =
                                      await Navigator.of(context).push<int>(
                                    MaterialPageRoute(
                                        builder: (_) =>
                                            const ProductFormScreen()),
                                  );
                                  if (id != null) await refresh();
                                },
                                icon: const Icon(Icons.add),
                                label: const Text('Add Product'),
                              ),
                            ],
                          ),
                        )
                      : RefreshIndicator(
                          onRefresh: refresh,
                          child: ListView.builder(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                            itemCount: _products.length,
                            itemBuilder: (ctx, i) => _ProductTile(
                              product: _products[i],
                              photoFile: _photoFiles[_products[i].id],
                              onTap: () async {
                                await Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => ProductDetailScreen(
                                      productId: _products[i].id!,
                                    ),
                                  ),
                                );
                                await refresh();
                              },
                            ),
                          ),
                        ),
        ),
      ],
    );
  }
}

class _ProductTile extends StatelessWidget {
  final Product product;
  final File? photoFile;
  final VoidCallback onTap;

  const _ProductTile({
    required this.product,
    required this.photoFile,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final badgeColor = switch (product.stockStatus) {
      StockStatus.outOfStock => cs.error,
      StockStatus.lowStock => Colors.orange.shade700,
      StockStatus.inStock => Colors.green.shade700,
    };

    Widget placeholder() => Container(
          color: cs.surfaceContainerHighest,
          child: const Icon(Icons.inventory_2_outlined),
        );

    return Card(
      child: ListTile(
        onTap: onTap,
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: 48,
            height: 48,
            child: photoFile != null
                ? Image.file(
                    photoFile!,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => placeholder(),
                  )
                : placeholder(),
          ),
        ),
        title: Text(product.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          'SKU: ${product.sku} • ${product.formattedLocation}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: badgeColor.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            '${product.quantity}',
            style: TextStyle(fontWeight: FontWeight.bold, color: badgeColor),
          ),
        ),
      ),
    );
  }
}
