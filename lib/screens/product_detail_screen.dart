import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../data/app_database.dart';
import '../models/models.dart';
import '../services/app_settings_service.dart';
import '../theme/inventory_colors.dart';
import '../utils/friendly_error.dart';
import 'product_form_screen.dart';

class ProductDetailScreen extends StatefulWidget {
  final int productId;

  const ProductDetailScreen({super.key, required this.productId});

  @override
  State<ProductDetailScreen> createState() => _ProductDetailScreenState();
}

class _ProductDetailScreenState extends State<ProductDetailScreen> {
  final _dateTimeFmt = DateFormat('MMM d, y • h:mm a');
  final _dateFmt = DateFormat('MMM d, y');

  Product? _product;
  Uint8List? _photoBytes;
  List<StockTransaction> _transactions = const [];
  bool _loading = true;
  bool _adjusting = false;
  String? _error;
  ScaffoldMessengerState? _messenger;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.maybeOf(context);
  }

  @override
  void dispose() {
    _messenger?.hideCurrentSnackBar();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final product =
          await AppDatabase.instance.getProductById(widget.productId);
      if (product == null) {
        if (mounted) Navigator.of(context).pop(true);
        return;
      }
      final photoBytes = await AppDatabase.instance
          .readProductPhotoBytes(product.photoFilename);
      final txs = await AppDatabase.instance.getTransactions(
        productId: widget.productId,
        limit: 15,
      );
      if (!mounted) return;
      setState(() {
        _product = product;
        _photoBytes = photoBytes;
        _transactions = txs;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = friendlyError(e, 'Could not load product details.');
        _loading = false;
      });
    }
  }

  Future<void> _quickAdjust(int delta, {bool showUndo = true}) async {
    final product = _product;
    if (product == null || _adjusting) return;
    if (delta < 0 && product.quantity == 0) return;

    setState(() => _adjusting = true);
    try {
      await HapticFeedback.lightImpact();
      final beforeQty = product.quantity;
      final updated = await AppDatabase.instance.adjustStock(
        productId: product.id!,
        delta: delta,
        type: delta > 0 ? StockMovementType.restock : StockMovementType.sale,
        note: 'Quick ${delta > 0 ? '+' : ''}$delta adjustment',
      );
      final appliedDelta = updated.quantity - beforeQty;
      await _load();
      if (mounted && showUndo && appliedDelta != 0) {
        final messenger = _messenger ?? ScaffoldMessenger.maybeOf(context);
        messenger?.hideCurrentSnackBar();
        messenger?.showSnackBar(
          SnackBar(
            content: Text(
              'Stock adjusted (${appliedDelta > 0 ? '+$appliedDelta' : '$appliedDelta'})',
            ),
            duration: const Duration(seconds: 3),
            action: SnackBarAction(
              label: 'Undo',
              onPressed: () {
                if (!mounted) return;
                _quickAdjust(-appliedDelta, showUndo: false);
              },
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        (_messenger ?? ScaffoldMessenger.maybeOf(context))?.showSnackBar(
          SnackBar(
            content: Text(friendlyError(e, 'Could not update stock.')),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _adjusting = false);
    }
  }

  Future<void> _openMovementDialog() async {
    final product = _product;
    if (product == null || _adjusting) return;

    final result = await showModalBottomSheet<
        ({StockMovementType type, int delta, String note})>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _StockMovementSheet(),
    );

    if (result == null || !mounted) return;
    setState(() => _adjusting = true);
    try {
      await HapticFeedback.mediumImpact();
      await AppDatabase.instance.adjustStock(
        productId: product.id!,
        delta: result.delta,
        type: result.type,
        note: result.note,
      );
      await _load();
      if (mounted) {
        final sign = result.delta > 0 ? '+' : '';
        final messenger = _messenger ?? ScaffoldMessenger.maybeOf(context);
        messenger?.hideCurrentSnackBar();
        messenger?.showSnackBar(
          SnackBar(
            content: Text(
              'Logged ${result.type.label} ($sign${result.delta})',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        (_messenger ?? ScaffoldMessenger.maybeOf(context))?.showSnackBar(
          SnackBar(
            content: Text(friendlyError(e, 'Could not log stock movement.')),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _adjusting = false);
    }
  }

  Future<void> _confirmDelete() async {
    final product = _product;
    if (product == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Product?'),
        content: Text(
          'Delete "${product.name}" and its local photo and stock history? This cannot be undone.',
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
    if (ok == true) {
      try {
        await AppDatabase.instance.deleteProduct(product.id!);
        if (mounted) Navigator.of(context).pop(true);
      } catch (e) {
        if (mounted) {
          (_messenger ?? ScaffoldMessenger.maybeOf(context))?.showSnackBar(
            SnackBar(
              content: Text(friendlyError(e, 'Could not delete product.')),
            ),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (_loading && _product == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_product == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Product Details')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline_rounded, size: 48, color: cs.error),
                const SizedBox(height: 12),
                Text(
                  _error ?? 'Could not load product.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () {
                    setState(() {
                      _loading = true;
                      _error = null;
                    });
                    _load();
                  },
                  icon: const Icon(Icons.refresh),
                  label: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final p = _product!;
    final invColors = InventoryColors.of(context);
    final (statusColor, statusBg) = switch (p.stockStatus) {
      StockStatus.outOfStock => (
          invColors.outOfStock,
          invColors.outOfStockContainer,
        ),
      StockStatus.lowStock => (
          invColors.lowStock,
          invColors.lowStockContainer,
        ),
      StockStatus.inStock => (
          invColors.inStock,
          invColors.inStockContainer,
        ),
    };
    final statusLabel = switch (p.stockStatus) {
      StockStatus.outOfStock => 'Out of Stock',
      StockStatus.lowStock => 'Low Stock (Min ${p.minStock})',
      StockStatus.inStock => 'In Stock',
    };

    return Scaffold(
      appBar: AppBar(
        title: Text(p.name, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Edit product',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () async {
              final changed = await Navigator.of(context).push<int>(
                MaterialPageRoute(
                  builder: (_) => ProductFormScreen(existingProduct: p),
                ),
              );
              if (changed != null) await _load();
            },
          ),
          IconButton(
            tooltip: 'Delete product',
            icon: const Icon(Icons.delete_outline),
            onPressed: _confirmDelete,
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: AppSettingsService.instance,
        builder: (context, _) {
          final settings = AppSettingsService.instance;
          return RefreshIndicator(
            onRefresh: _load,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 840),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                  children: [
                    // Product photo (enlarged hero view for scanned/found items)
                    Container(
                      height: 280,
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: _photoBytes != null
                          ? Image.memory(
                              _photoBytes!,
                              fit: BoxFit.cover,
                              cacheWidth: 960,
                              gaplessPlayback: true,
                              errorBuilder: (_, __, ___) => Icon(
                                Icons.inventory_2_outlined,
                                size: 64,
                                color: cs.onSurfaceVariant,
                              ),
                            )
                          : Icon(Icons.inventory_2_outlined,
                              size: 64, color: cs.onSurfaceVariant),
                    ),
                    const SizedBox(height: 16),

                    // Header & stock status
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(p.name,
                                  style: Theme.of(context)
                                      .textTheme
                                      .headlineSmall),
                              const SizedBox(height: 4),
                              Text(
                                'SKU: ${p.sku}${p.barcode != null ? '  •  Barcode: ${p.barcode}' : ''}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Chip(
                          label: Text(
                            statusLabel,
                            style: TextStyle(
                              color: statusColor,
                              fontWeight: FontWeight.w600,
                              fontSize: 12,
                            ),
                          ),
                          backgroundColor: statusBg,
                          side: BorderSide.none,
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    // Prominent hero Retail Price callout
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            settings.formatCurrency(p.retailPrice),
                            maxLines: 1,
                            style: Theme.of(context)
                                .textTheme
                                .headlineMedium
                                ?.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: cs.primary,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                          ),
                        ),
                        Text(
                          'Retail Price',
                          style:
                              Theme.of(context).textTheme.bodySmall?.copyWith(
                                    color: cs.onSurfaceVariant,
                                  ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

            // Quick +/- stock stepper card (one-handed friendly)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        IconButton.filledTonal(
                          tooltip: 'Decrease stock',
                          iconSize: 32,
                          onPressed: !_adjusting && p.quantity > 0
                              ? () => _quickAdjust(-1)
                              : null,
                          icon: const Icon(Icons.remove),
                        ),
                        Column(
                          children: [
                            Text(
                              '${p.quantity}',
                              style: Theme.of(context)
                                  .textTheme
                                  .displaySmall
                                  ?.copyWith(
                                    fontWeight: FontWeight.bold,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                            ),
                            Text(
                              'Units on hand (Min: ${p.minStock})',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                        IconButton.filled(
                          tooltip: 'Increase stock',
                          iconSize: 32,
                          onPressed: !_adjusting ? () => _quickAdjust(1) : null,
                          icon: const Icon(Icons.add),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: !_adjusting ? _openMovementDialog : null,
                        icon: const Icon(Icons.swap_vert),
                        label: const Text('Log Stock In / Out Movement'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),

            // Pricing & metadata card
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    _InfoRow('Category', p.categoryName ?? 'Uncategorized'),
                    _InfoRow('Supplier',
                        p.supplier.isEmpty ? 'Not specified' : p.supplier),
                    _InfoRow('Cost Price', settings.formatCurrency(p.costPrice)),
                    _InfoRow(
                        'Retail Price', settings.formatCurrency(p.retailPrice)),
                    _InfoRow(
                      'Unit Profit',
                      settings.formatCurrency(p.unitProfit),
                      valueColor: p.unitProfit < 0
                          ? invColors.outOfStock
                          : invColors.inStock,
                    ),
                    _InfoRow(
                      'Total Stock Value',
                      settings.formatCurrency(p.inventoryValue),
                    ),
                    _InfoRow('Storage Location', p.formattedLocation),
                    if (p.expirationDate != null)
                      _InfoRow(
                        'Expiration Date',
                        '${_dateFmt.format(p.expirationDate!)}'
                            '${p.isExpired() ? ' (EXPIRED)' : p.isExpiringSoon() ? ' (Expiring Soon)' : ''}',
                        valueColor: p.isExpired()
                            ? invColors.outOfStock
                            : p.isExpiringSoon()
                                ? invColors.lowStock
                                : null,
                      ),
                    _InfoRow('Last Updated', _dateTimeFmt.format(p.updatedAt)),
                    if (p.notes.isNotEmpty) ...[
                      const Divider(height: 20),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Notes',
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(p.notes),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Recent stock movements
            Text('Recent Stock History',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            if (_transactions.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('No stock movements logged yet.'),
                ),
              )
            else
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (var i = 0; i < _transactions.length; i++) ...[
                      if (i > 0) const Divider(height: 1),
                      ListTile(
                        leading: CircleAvatar(
                          backgroundColor: _transactions[i].delta >= 0
                              ? invColors.inStockContainer
                              : invColors.outOfStockContainer,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                '${_transactions[i].delta >= 0 ? '+' : ''}${_transactions[i].delta}',
                                maxLines: 1,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                  color: _transactions[i].delta >= 0
                                      ? invColors.inStock
                                      : invColors.outOfStock,
                                ),
                              ),
                            ),
                          ),
                        ),
                        title: Text(
                          '${_transactions[i].type.label}  •  New Qty: ${_transactions[i].resultingQuantity}',
                        ),
                        subtitle: Text(
                          '${_dateTimeFmt.format(_transactions[i].createdAt)}'
                          '${_transactions[i].note.isNotEmpty ? '\n${_transactions[i].note}' : ''}',
                        ),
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
        },
      ),
    );
  }
}

class _StockMovementSheet extends StatefulWidget {
  const _StockMovementSheet();

  @override
  State<_StockMovementSheet> createState() => _StockMovementSheetState();
}

class _StockMovementSheetState extends State<_StockMovementSheet> {
  final _qtyCtrl = TextEditingController(text: '1');
  final _noteCtrl = TextEditingController();
  StockMovementType _selectedType = StockMovementType.restock;
  bool _isPositive = true;
  String? _errorText;

  @override
  void dispose() {
    _qtyCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final rawQty = int.tryParse(_qtyCtrl.text.trim());
    if (rawQty == null || rawQty <= 0) {
      setState(() => _errorText = 'Enter a whole number greater than 0');
      return;
    }
    final delta = _isPositive ? rawQty : -rawQty;
    Navigator.of(context).pop((
      type: _selectedType,
      delta: delta,
      note: _noteCtrl.text.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        4,
        20,
        MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Log Stock Movement',
              style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: StockMovementType.values.map((t) {
              return ChoiceChip(
                label: Text(t.label),
                selected: _selectedType == t,
                onSelected: (_) => setState(() {
                  _selectedType = t;
                  _isPositive = t.isDefaultPositive;
                }),
              );
            }).toList(),
          ),
          if (_selectedType == StockMovementType.adjustment) ...[
            const SizedBox(height: 12),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: true, label: Text('Add (+)')),
                ButtonSegment(value: false, label: Text('Remove (-)')),
              ],
              selected: {_isPositive},
              onSelectionChanged: (s) => setState(() => _isPositive = s.first),
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _qtyCtrl,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              labelText: _isPositive ? 'Quantity to Add' : 'Quantity to Remove',
              errorText: _errorText,
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) {
              if (_errorText != null) setState(() => _errorText = null);
            },
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _noteCtrl,
            decoration: const InputDecoration(
              labelText: 'Note (optional)',
              hintText: 'Invoice #, reason, transfer destination...',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _submit,
            child: const Text('Save Movement'),
          ),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  final Color? valueColor;

  const _InfoRow(this.label, this.value, {this.valueColor});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: valueColor,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
            ),
          ),
        ],
      ),
    );
  }
}
