import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../data/app_database.dart';
import '../models/models.dart';
import 'product_form_screen.dart';

class ProductDetailScreen extends StatefulWidget {
  final int productId;

  const ProductDetailScreen({super.key, required this.productId});

  @override
  State<ProductDetailScreen> createState() => _ProductDetailScreenState();
}

class _ProductDetailScreenState extends State<ProductDetailScreen> {
  final _currency = NumberFormat.simpleCurrency();
  final _dateTimeFmt = DateFormat('MMM d, y • h:mm a');
  final _dateFmt = DateFormat('MMM d, y');

  Product? _product;
  File? _photoFile;
  List<StockTransaction> _transactions = const [];
  bool _loading = true;
  bool _adjusting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final product =
          await AppDatabase.instance.getProductById(widget.productId);
      if (product == null) {
        if (mounted) Navigator.of(context).pop(true);
        return;
      }
      final photo =
          await AppDatabase.instance.resolvePhotoFile(product.photoFilename);
      final txs = await AppDatabase.instance.getTransactions(
        productId: widget.productId,
        limit: 15,
      );
      if (!mounted) return;
      setState(() {
        _product = product;
        _photoFile = photo;
        _transactions = txs;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Failed to load product: $e';
        _loading = false;
      });
    }
  }

  Future<void> _quickAdjust(int delta) async {
    final product = _product;
    if (product == null || _adjusting) return;
    if (delta < 0 && product.quantity == 0) return;

    setState(() => _adjusting = true);
    try {
      await HapticFeedback.lightImpact();
      await AppDatabase.instance.adjustStock(
        productId: product.id!,
        delta: delta,
        type: delta > 0 ? StockMovementType.restock : StockMovementType.sale,
        note: 'Quick ${delta > 0 ? '+' : ''}$delta adjustment',
      );
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Stock update failed: $e')),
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
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not log movement: $e')),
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
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Delete failed: $e')),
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
    final statusColor = switch (p.stockStatus) {
      StockStatus.outOfStock => cs.error,
      StockStatus.lowStock => Colors.orange.shade700,
      StockStatus.inStock => Colors.green.shade700,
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
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            // Product photo
            Container(
              height: 220,
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(16),
              ),
              clipBehavior: Clip.antiAlias,
              child: _photoFile != null
                  ? Image.file(
                      _photoFile!,
                      fit: BoxFit.cover,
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
                          style: Theme.of(context).textTheme.headlineSmall),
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
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                  backgroundColor: statusColor,
                  side: BorderSide.none,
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
                                  ?.copyWith(fontWeight: FontWeight.bold),
                            ),
                            Text(
                              'Units on hand (Min: ${p.minStock})',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                        IconButton.filled(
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
                    _InfoRow('Cost Price', _currency.format(p.costPrice)),
                    _InfoRow('Retail Price', _currency.format(p.retailPrice)),
                    _InfoRow(
                      'Total Stock Value',
                      _currency.format(p.inventoryValue),
                    ),
                    _InfoRow('Storage Location', p.formattedLocation),
                    if (p.expirationDate != null)
                      _InfoRow(
                        'Expiration Date',
                        '${_dateFmt.format(p.expirationDate!)}'
                            '${p.isExpired() ? ' (EXPIRED)' : p.isExpiringSoon() ? ' (Expiring Soon)' : ''}',
                        valueColor: p.isExpired()
                            ? cs.error
                            : p.isExpiringSoon()
                                ? Colors.orange.shade800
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
              for (final tx in _transactions)
                Card(
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: tx.delta >= 0
                          ? Colors.green.withValues(alpha: 0.15)
                          : cs.error.withValues(alpha: 0.15),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            '${tx.delta >= 0 ? '+' : ''}${tx.delta}',
                            maxLines: 1,
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: tx.delta >= 0
                                  ? Colors.green.shade800
                                  : cs.error,
                            ),
                          ),
                        ),
                      ),
                    ),
                    title: Text(
                      '${tx.type.label}  •  New Qty: ${tx.resultingQuantity}',
                    ),
                    subtitle: Text(
                      '${_dateTimeFmt.format(tx.createdAt)}'
                      '${tx.note.isNotEmpty ? '\n${tx.note}' : ''}',
                    ),
                  ),
                ),
          ],
        ),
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
                  ),
            ),
          ),
        ],
      ),
    );
  }
}
