import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../data/app_database.dart';
import '../models/models.dart';
import '../services/app_settings_service.dart';
import '../theme/inventory_colors.dart';
import '../utils/friendly_error.dart';
import 'product_detail_screen.dart';
import 'product_form_screen.dart';

enum _InventorySort {
  updated('Recently Updated'),
  name('Name (A–Z)'),
  stockLow('Stock: Low → High'),
  valueHigh('Value: High → Low');

  const _InventorySort(this.label);
  final String label;
}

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
  Map<int, Uint8List?> _photoBytes = const {};
  List<Category> _categories = const [];
  List<String> _suppliers = const [];
  String _stockFilter = 'all';
  int? _categoryId;
  String? _supplier;
  _InventorySort _sort = _InventorySort.updated;
  bool _loading = true;
  String? _error;

  bool get _hasActiveFilters =>
      _searchCtrl.text.trim().isNotEmpty ||
      _stockFilter != 'all' ||
      _categoryId != null ||
      _supplier != null;

  void _resetFilters() {
    _searchDebounce?.cancel();
    setState(() {
      _searchCtrl.clear();
      _stockFilter = 'all';
      _categoryId = null;
      _supplier = null;
    });
    refresh();
  }

  List<Product> _sortedProducts() {
    final list = List<Product>.of(_products);
    switch (_sort) {
      case _InventorySort.updated:
        list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      case _InventorySort.name:
        list.sort(
            (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      case _InventorySort.stockLow:
        list.sort((a, b) {
          final cmp = a.quantity.compareTo(b.quantity);
          return cmp != 0
              ? cmp
              : a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
      case _InventorySort.valueHigh:
        list.sort((a, b) {
          final cmp = b.inventoryValue.compareTo(a.inventoryValue);
          return cmp != 0
              ? cmp
              : a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
    }
    return list;
  }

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

      final photoBytes = <int, Uint8List?>{};
      for (final prod in products) {
        if (prod.id != null && prod.photoFilename != null) {
          photoBytes[prod.id!] = await AppDatabase.instance
              .readProductPhotoBytes(prod.photoFilename);
        }
      }

      if (!mounted || seq != _refreshSeq) return;
      setState(() {
        _categories = categories;
        _suppliers = suppliers;
        _categoryId = nextCategoryId;
        _supplier = nextSupplier;
        _products = products;
        _photoBytes = photoBytes;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || seq != _refreshSeq) return;
      setState(() {
        _error = friendlyError(
          e,
          'Could not load inventory. Please try again.',
        );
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
    final sorted = _sortedProducts();
    return ListenableBuilder(
      listenable: AppSettingsService.instance,
      builder: (context, _) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 840),
          child: Column(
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
              if (_hasActiveFilters)
                ActionChip(
                  avatar: const Icon(Icons.close, size: 16),
                  label: const Text('Clear'),
                  onPressed: _resetFilters,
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

        // Result count + sort control
        if (!_loading && _error == null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 12, 4),
            child: Row(
              children: [
                Text(
                  '${sorted.length} product${sorted.length == 1 ? '' : 's'}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
                const Spacer(),
                PopupMenuButton<_InventorySort>(
                  initialValue: _sort,
                  tooltip: 'Sort products',
                  onSelected: (v) => setState(() => _sort = v),
                  itemBuilder: (ctx) => _InventorySort.values
                      .map(
                        (s) => PopupMenuItem(
                          value: s,
                          child: Row(
                            children: [
                              if (s == _sort)
                                Icon(Icons.check, size: 18, color: cs.primary)
                              else
                                const SizedBox(width: 18),
                              const SizedBox(width: 8),
                              Text(s.label),
                            ],
                          ),
                        ),
                      )
                      .toList(),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.sort, size: 18, color: cs.primary),
                        const SizedBox(width: 4),
                        Text(
                          _sort.label,
                          style: Theme.of(context)
                              .textTheme
                              .labelMedium
                              ?.copyWith(color: cs.primary),
                        ),
                      ],
                    ),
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
                  : sorted.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.inventory_2_outlined,
                                    size: 56, color: cs.onSurfaceVariant),
                                const SizedBox(height: 8),
                                Text(
                                  _hasActiveFilters
                                      ? 'No products match the current filters.'
                                      : 'Your inventory is empty.',
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 12),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  alignment: WrapAlignment.center,
                                  children: [
                                    if (_hasActiveFilters)
                                      FilledButton.icon(
                                        onPressed: _resetFilters,
                                        icon: const Icon(Icons.filter_alt_off),
                                        label: const Text('Reset Filters'),
                                      ),
                                    if (_hasActiveFilters)
                                      OutlinedButton.icon(
                                        onPressed: () async {
                                          final id = await Navigator.of(context)
                                              .push<int>(
                                            MaterialPageRoute(
                                                builder: (_) =>
                                                    const ProductFormScreen()),
                                          );
                                          if (id != null) await refresh();
                                        },
                                        icon: const Icon(Icons.add),
                                        label: const Text('Add Product'),
                                      )
                                    else
                                      FilledButton.icon(
                                        onPressed: () async {
                                          final id = await Navigator.of(context)
                                              .push<int>(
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
                              ],
                            ),
                          ),
                        )
                      : RefreshIndicator(
                          onRefresh: refresh,
                          child: ListView.separated(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                            itemCount: sorted.length,
                            separatorBuilder: (_, __) =>
                                const Divider(height: 1, indent: 76),
                            itemBuilder: (context, i) {
                              final item = sorted[i];
                              final isFirst = i == 0;
                              final isLast = i == sorted.length - 1;
                              return Material(
                                color: cs.surfaceContainerLow,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.vertical(
                                    top: isFirst
                                        ? const Radius.circular(14)
                                        : Radius.zero,
                                    bottom: isLast
                                        ? const Radius.circular(14)
                                        : Radius.zero,
                                  ),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: _ProductTile(
                                  product: item,
                                  photoBytes: _photoBytes[item.id],
                                  formattedPrice: AppSettingsService.instance
                                      .formatCurrency(item.retailPrice),
                                  onTap: () async {
                                    await Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) => ProductDetailScreen(
                                          productId: item.id!,
                                        ),
                                      ),
                                    );
                                    await refresh();
                                  },
                                ),
                              );
                            },
                          ),
                        ),
        ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProductTile extends StatelessWidget {
  final Product product;
  final Uint8List? photoBytes;
  final String formattedPrice;
  final VoidCallback onTap;

  const _ProductTile({
    required this.product,
    required this.photoBytes,
    required this.formattedPrice,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final invColors = InventoryColors.of(context);
    final (badgeColor, badgeBg, statusIcon, statusText) =
        switch (product.stockStatus) {
      StockStatus.outOfStock => (
          invColors.outOfStock,
          invColors.outOfStockContainer,
          Icons.error_outline,
          'Out',
        ),
      StockStatus.lowStock => (
          invColors.lowStock,
          invColors.lowStockContainer,
          Icons.warning_amber_rounded,
          'Low',
        ),
      StockStatus.inStock => (
          invColors.inStock,
          invColors.inStockContainer,
          Icons.check_circle_outline,
          'In stock',
        ),
    };

    Widget placeholder() => Container(
          color: cs.surfaceContainerHighest,
          child: const Icon(Icons.inventory_2_outlined),
        );

    return ListTile(
      onTap: onTap,
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: 48,
          height: 48,
          child: photoBytes != null
              ? Image.memory(
                  photoBytes!,
                  fit: BoxFit.cover,
                  cacheWidth: 144,
                  cacheHeight: 144,
                  gaplessPlayback: true,
                  errorBuilder: (_, __, ___) => placeholder(),
                )
              : placeholder(),
        ),
      ),
      title: Text(product.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        '$formattedPrice • SKU: ${product.sku} • ${product.formattedLocation}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Semantics(
        label: '$statusText, ${product.quantity} units',
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: badgeBg,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(statusIcon, size: 15, color: badgeColor),
              const SizedBox(width: 4),
              Text(
                product.stockStatus == StockStatus.outOfStock
                    ? 'Out'
                    : product.stockStatus == StockStatus.lowStock
                        ? '${product.quantity} Low'
                        : '${product.quantity}',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: badgeColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
