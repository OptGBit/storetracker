import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../data/app_database.dart';
import '../models/models.dart';
import '../services/app_settings_service.dart';
import '../services/visual_matcher_service.dart';
import '../utils/friendly_error.dart';
import 'scanner_screen.dart';

class ProductFormScreen extends StatefulWidget {
  final Product? existingProduct;
  final String? initialBarcode;
  final Uint8List? initialPhotoBytes;

  const ProductFormScreen({
    super.key,
    this.existingProduct,
    this.initialBarcode,
    this.initialPhotoBytes,
  });

  @override
  State<ProductFormScreen> createState() => _ProductFormScreenState();
}

class _ProductFormScreenState extends State<ProductFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _skuCtrl = TextEditingController();
  final _barcodeCtrl = TextEditingController();
  final _supplierCtrl = TextEditingController();
  final _qtyCtrl = TextEditingController(text: '0');
  final _minStockCtrl = TextEditingController(text: '5');
  final _costCtrl = TextEditingController(text: '0.00');
  final _retailCtrl = TextEditingController(text: '0.00');
  final _aisleCtrl = TextEditingController();
  final _shelfCtrl = TextEditingController();
  final _binCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();

  final _decimalFormatter =
      FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'));

  List<Category> _categories = const [];
  int? _selectedCategoryId;
  DateTime? _expirationDate;
  Uint8List? _photoBytes;
  bool _photoChanged = false;
  bool _saving = false;
  bool _isDirty = false;
  bool _allowPop = false;

  bool get _isEditing => widget.existingProduct != null;

  bool get _hasOptionalDetails {
    final p = widget.existingProduct;
    if (p == null) return false;
    return p.aisle.isNotEmpty ||
        p.shelf.isNotEmpty ||
        p.bin.isNotEmpty ||
        p.expirationDate != null ||
        p.notes.isNotEmpty;
  }

  @override
  void initState() {
    super.initState();
    final existing = widget.existingProduct;
    if (existing != null) {
      _nameCtrl.text = existing.name;
      _skuCtrl.text = existing.sku;
      _barcodeCtrl.text = existing.barcode ?? '';
      _supplierCtrl.text = existing.supplier;
      _qtyCtrl.text = '${existing.quantity}';
      _minStockCtrl.text = '${existing.minStock}';
      _costCtrl.text = existing.costPrice.toStringAsFixed(2);
      _retailCtrl.text = existing.retailPrice.toStringAsFixed(2);
      _aisleCtrl.text = existing.aisle;
      _shelfCtrl.text = existing.shelf;
      _binCtrl.text = existing.bin;
      _notesCtrl.text = existing.notes;
      _selectedCategoryId = existing.categoryId;
      _expirationDate = existing.expirationDate;
    } else {
      if (widget.initialBarcode != null) {
        _barcodeCtrl.text = widget.initialBarcode!;
      }
      if (widget.initialPhotoBytes != null) {
        _photoBytes = widget.initialPhotoBytes;
        _photoChanged = true;
      }
      final ts = DateTime.now()
          .millisecondsSinceEpoch
          .toRadixString(36)
          .toUpperCase();
      final rand = math.Random()
          .nextInt(0x1000)
          .toRadixString(16)
          .toUpperCase()
          .padLeft(3, '0');
      _skuCtrl.text = 'SKU-$ts-$rand';
    }
    _loadInitialData();
  }

  void _markDirty() {
    if (!_isDirty) {
      setState(() => _isDirty = true);
    }
  }

  Future<void> _loadInitialData() async {
    try {
      final cats = await AppDatabase.instance.getCategories();
      Uint8List? existingPhotoBytes;
      if (widget.existingProduct?.photoFilename != null) {
        try {
          existingPhotoBytes = await AppDatabase.instance
              .readProductPhotoBytes(widget.existingProduct!.photoFilename);
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _categories = cats;
        if (!_photoChanged) {
          _photoBytes ??= existingPhotoBytes;
        }
      });
    } catch (_) {
      // Categories list stays empty until retry/add category.
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _skuCtrl.dispose();
    _barcodeCtrl.dispose();
    _supplierCtrl.dispose();
    _qtyCtrl.dispose();
    _minStockCtrl.dispose();
    _costCtrl.dispose();
    _retailCtrl.dispose();
    _aisleCtrl.dispose();
    _shelfCtrl.dispose();
    _binCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _confirmDiscard() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard unsaved changes?'),
        content: const Text(
          'Your edits to this product have not been saved yet.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep Editing'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (discard == true && mounted) {
      setState(() => _allowPop = true);
      Navigator.of(context).pop();
    }
  }

  Future<void> _pickPhoto(ImageSource source) async {
    try {
      final picked = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1024,
        imageQuality: 85,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (mounted) {
        setState(() {
          _photoBytes = bytes;
          _photoChanged = true;
          _isDirty = true;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              friendlyError(e, 'Could not load the selected photo.'),
            ),
          ),
        );
      }
    }
  }

  Future<void> _addCategoryDialog() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => const _NewCategoryDialog(),
    );
    if (name != null && name.isNotEmpty) {
      try {
        final created = await AppDatabase.instance.getOrCreateCategory(name);
        final cats = await AppDatabase.instance.getCategories();
        if (mounted) {
          setState(() {
            _categories = cats;
            _selectedCategoryId = created.id;
            _isDirty = true;
          });
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(friendlyError(e, 'Could not add category.')),
            ),
          );
        }
      }
    }
  }

  String? _validateNonNegativeInt(String? value, String label) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return '$label is required';
    final parsed = int.tryParse(trimmed);
    if (parsed == null || parsed < 0) return 'Enter a whole number >= 0';
    return null;
  }

  String? _validateNonNegativeDouble(String? value, String label) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return '$label is required';
    final parsed = double.tryParse(trimmed);
    if (parsed == null || !parsed.isFinite || parsed < 0) {
      return 'Enter a valid number >= 0';
    }
    return null;
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);

    String? newlySavedPhotoFilename;
    try {
      String? photoFilename = widget.existingProduct?.photoFilename;
      Uint8List? savedPhotoBytes;

      if (_photoChanged && _photoBytes != null) {
        newlySavedPhotoFilename =
            await AppDatabase.instance.saveProductPhotoBytes(_photoBytes!);
        photoFilename = newlySavedPhotoFilename;
        savedPhotoBytes = _photoBytes;
      } else if (_photoChanged && _photoBytes == null) {
        photoFilename = null;
      }

      final now = DateTime.now();
      final product = Product(
        id: widget.existingProduct?.id,
        name: _nameCtrl.text.trim(),
        sku: _skuCtrl.text.trim(),
        barcode:
            _barcodeCtrl.text.trim().isEmpty ? null : _barcodeCtrl.text.trim(),
        categoryId: _selectedCategoryId,
        supplier: _supplierCtrl.text.trim(),
        quantity: int.parse(_qtyCtrl.text.trim()),
        minStock: int.parse(_minStockCtrl.text.trim()),
        costPrice: double.parse(_costCtrl.text.trim()),
        retailPrice: double.parse(_retailCtrl.text.trim()),
        aisle: _aisleCtrl.text.trim(),
        shelf: _shelfCtrl.text.trim(),
        bin: _binCtrl.text.trim(),
        expirationDate: _expirationDate,
        notes: _notesCtrl.text.trim(),
        photoFilename: photoFilename,
        createdAt: widget.existingProduct?.createdAt ?? now,
        updatedAt: now,
      );

      late final int productId;
      try {
        if (_isEditing) {
          await AppDatabase.instance.updateProduct(product);
          productId = product.id!;
        } else {
          productId = await AppDatabase.instance.insertProduct(product);
        }
      } catch (e) {
        // Clean up newly saved photo so failed DB writes don't orphan files.
        if (newlySavedPhotoFilename != null) {
          try {
            await AppDatabase.instance
                .deletePhotoFile(newlySavedPhotoFilename);
          } catch (_) {}
        }
        if (mounted) {
          final raw = e.toString();
          final msg = raw.contains('UNIQUE constraint failed: products.sku')
              ? 'A product with SKU "${product.sku}" already exists.'
              : raw.contains('UNIQUE constraint failed: products.barcode')
                  ? 'A product with barcode "${product.barcode}" already exists.'
                  : friendlyError(e, 'Could not save product.');
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(msg)));
        }
        return;
      }

      // Compute & persist on-device visual embedding post-commit; never block pop or
      // trigger duplicate inserts if indexing fails (findMatchesBytes auto-reindexes later).
      if (savedPhotoBytes != null) {
        try {
          await VisualMatcherService.instance.indexProductPhotoBytes(
            productId,
            savedPhotoBytes,
          );
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Product saved, but photo matching could not be updated. ${friendlyError(e, '')}'.trim(),
                ),
              ),
            );
          }
        }
      }

      if (mounted) {
        setState(() => _allowPop = true);
        Navigator.of(context).pop(productId);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyError(e, 'Could not save product.'))),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _sectionHeading(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 10),
      child: Text(
        title,
        style: Theme.of(context)
            .textTheme
            .titleMedium
            ?.copyWith(fontWeight: FontWeight.w600),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final validCategoryId = _categories.any((c) => c.id == _selectedCategoryId)
        ? _selectedCategoryId
        : null;

    return PopScope(
      canPop: !_saving && (!_isDirty || _allowPop),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_saving) {
          _confirmDiscard();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_isEditing ? 'Edit Product' : 'Add Product'),
        ),
        body: Form(
          key: _formKey,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 840),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
                children: [
                  // --- Section 1: Essentials ---
                  Semantics(
                    button: true,
                    label: _photoBytes != null
                        ? 'Change product photo'
                        : 'Take product photo for visual scan',
                    child: Material(
                      color: cs.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(16),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => _pickPhoto(ImageSource.camera),
                        child: SizedBox(
                          height: 180,
                          width: double.infinity,
                          child: _photoBytes != null
                              ? Image.memory(
                                  _photoBytes!,
                                  fit: BoxFit.cover,
                                  cacheWidth: 720,
                                  gaplessPlayback: true,
                                  errorBuilder: (_, __, ___) => Center(
                                    child: Icon(
                                      Icons.broken_image_outlined,
                                      size: 40,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                )
                              : Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(Icons.add_a_photo_outlined,
                                        size: 40, color: cs.primary),
                                    const SizedBox(height: 8),
                                    const Text(
                                      'Tap to add product photo (enables Visual Scan)',
                                    ),
                                  ],
                                ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 4,
                    children: [
                      TextButton.icon(
                        onPressed: () => _pickPhoto(ImageSource.camera),
                        icon: const Icon(Icons.photo_camera_outlined),
                        label: const Text('Camera'),
                      ),
                      TextButton.icon(
                        onPressed: () => _pickPhoto(ImageSource.gallery),
                        icon: const Icon(Icons.photo_library_outlined),
                        label: const Text('Gallery'),
                      ),
                      if (_photoBytes != null)
                        TextButton.icon(
                          onPressed: () => setState(() {
                            _photoBytes = null;
                            _photoChanged = true;
                            _isDirty = true;
                          }),
                          style: TextButton.styleFrom(
                            foregroundColor: cs.error,
                          ),
                          icon: const Icon(Icons.delete_outline),
                          label: const Text('Remove'),
                        ),
                    ],
                  ),

                  _sectionHeading(context, 'Essentials'),
                  TextFormField(
                    controller: _nameCtrl,
                    textInputAction: TextInputAction.next,
                    onChanged: (_) => _markDirty(),
                    decoration: const InputDecoration(
                      labelText: 'Product Name *',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? 'Name is required'
                        : null,
                  ),
                  const SizedBox(height: 12),

                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _skuCtrl,
                          textInputAction: TextInputAction.next,
                          onChanged: (_) => _markDirty(),
                          decoration: const InputDecoration(
                            labelText: 'SKU *',
                            border: OutlineInputBorder(),
                          ),
                          validator: (v) => (v == null || v.trim().isEmpty)
                              ? 'SKU required'
                              : null,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextFormField(
                          controller: _barcodeCtrl,
                          textInputAction: TextInputAction.next,
                          onChanged: (_) => _markDirty(),
                          decoration: InputDecoration(
                            labelText: 'Barcode / QR',
                            border: const OutlineInputBorder(),
                            suffixIcon: IconButton(
                              tooltip: 'Scan barcode',
                              icon: const Icon(Icons.qr_code_scanner),
                              onPressed: () async {
                                final code =
                                    await Navigator.of(context).push<String>(
                                  MaterialPageRoute(
                                    builder: (_) => const ScannerScreen(
                                        returnBarcodeOnly: true),
                                  ),
                                );
                                if (code != null && mounted) {
                                  _barcodeCtrl.text = code;
                                  _markDirty();
                                }
                              },
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _qtyCtrl,
                          keyboardType: TextInputType.number,
                          textInputAction: TextInputAction.next,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          onChanged: (_) => _markDirty(),
                          decoration: const InputDecoration(
                            labelText: 'Stock Quantity',
                            border: OutlineInputBorder(),
                          ),
                          validator: (v) =>
                              _validateNonNegativeInt(v, 'Quantity'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextFormField(
                          controller: _minStockCtrl,
                          keyboardType: TextInputType.number,
                          textInputAction: TextInputAction.next,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          onChanged: (_) => _markDirty(),
                          decoration: const InputDecoration(
                            labelText: 'Low-Stock Threshold',
                            border: OutlineInputBorder(),
                          ),
                          validator: (v) => _validateNonNegativeInt(
                              v, 'Low-stock threshold'),
                        ),
                      ),
                    ],
                  ),

                  // --- Section 2: Category & Pricing ---
                  _sectionHeading(context, 'Category & Pricing'),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<int?>(
                          key: ValueKey(validCategoryId),
                          initialValue: validCategoryId,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Category',
                            border: OutlineInputBorder(),
                          ),
                          items: [
                            const DropdownMenuItem(
                                value: null, child: Text('None')),
                            ..._categories.map(
                              (c) => DropdownMenuItem(
                                value: c.id,
                                child: Text(
                                  c.name,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                          onChanged: (v) => setState(() {
                            _selectedCategoryId = v;
                            _isDirty = true;
                          }),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filledTonal(
                        tooltip: 'Add new category',
                        onPressed: _addCategoryDialog,
                        icon: const Icon(Icons.add),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  TextFormField(
                    controller: _supplierCtrl,
                    textInputAction: TextInputAction.next,
                    onChanged: (_) => _markDirty(),
                    decoration: const InputDecoration(
                      labelText: 'Supplier',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),

                  ListenableBuilder(
                    listenable: AppSettingsService.instance,
                    builder: (context, _) {
                      final currencySymbol =
                          AppSettingsService.instance.currencySymbol;
                      return Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _costCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              textInputAction: TextInputAction.next,
                              inputFormatters: [_decimalFormatter],
                              onChanged: (_) => _markDirty(),
                              decoration: InputDecoration(
                                labelText: 'Cost Price',
                                prefixText: '$currencySymbol ',
                                border: const OutlineInputBorder(),
                              ),
                              validator: (v) =>
                                  _validateNonNegativeDouble(v, 'Cost price'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: _retailCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              textInputAction: TextInputAction.next,
                              inputFormatters: [_decimalFormatter],
                              onChanged: (_) => _markDirty(),
                              decoration: InputDecoration(
                                labelText: 'Retail Price',
                                prefixText: '$currencySymbol ',
                                border: const OutlineInputBorder(),
                              ),
                              validator: (v) =>
                                  _validateNonNegativeDouble(v, 'Retail price'),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 16),

                  // --- Section 3: Storage, Expiration & Notes ---
                  Card(
                    margin: EdgeInsets.zero,
                    clipBehavior: Clip.antiAlias,
                    child: ExpansionTile(
                      initiallyExpanded: _hasOptionalDetails,
                      title: Text(
                        'Storage, Expiration & Notes',
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        'Optional shelf location, expiry date, and notes',
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: cs.onSurfaceVariant),
                      ),
                      childrenPadding:
                          const EdgeInsets.fromLTRB(16, 4, 16, 16),
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: _aisleCtrl,
                                textInputAction: TextInputAction.next,
                                onChanged: (_) => _markDirty(),
                                decoration: const InputDecoration(
                                  labelText: 'Aisle',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextFormField(
                                controller: _shelfCtrl,
                                textInputAction: TextInputAction.next,
                                onChanged: (_) => _markDirty(),
                                decoration: const InputDecoration(
                                  labelText: 'Shelf',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextFormField(
                                controller: _binCtrl,
                                textInputAction: TextInputAction.next,
                                onChanged: (_) => _markDirty(),
                                decoration: const InputDecoration(
                                  labelText: 'Bin',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        ListTile(
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                            side: BorderSide(color: cs.outline),
                          ),
                          leading: const Icon(Icons.event_outlined),
                          title: Text(
                            _expirationDate == null
                                ? 'Expiration Date (Optional)'
                                : 'Expires: ${DateFormat('MMM d, y').format(_expirationDate!)}',
                          ),
                          trailing: _expirationDate != null
                              ? IconButton(
                                  tooltip: 'Clear expiration date',
                                  icon: const Icon(Icons.clear),
                                  onPressed: () => setState(() {
                                    _expirationDate = null;
                                    _isDirty = true;
                                  }),
                                )
                              : null,
                          onTap: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: _expirationDate ?? DateTime.now(),
                              firstDate: DateTime(2020),
                              lastDate: DateTime(2100),
                            );
                            if (picked != null && mounted) {
                              setState(() {
                                _expirationDate = picked;
                                _isDirty = true;
                              });
                            }
                          },
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _notesCtrl,
                          maxLines: 3,
                          textInputAction: TextInputAction.newline,
                          onChanged: (_) => _markDirty(),
                          decoration: const InputDecoration(
                            labelText: 'Notes / Description',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),

                  FilledButton.icon(
                    onPressed: _saving ? null : _save,
                    icon: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.save_outlined),
                    label: Text(
                      _isEditing ? 'Update Product' : 'Save Product',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NewCategoryDialog extends StatefulWidget {
  const _NewCategoryDialog();

  @override
  State<_NewCategoryDialog> createState() => _NewCategoryDialogState();
}

class _NewCategoryDialogState extends State<_NewCategoryDialog> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New Category'),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => Navigator.of(context).pop(_ctrl.text.trim()),
        decoration: const InputDecoration(hintText: 'e.g. Beverages'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
          child: const Text('Add'),
        ),
      ],
    );
  }
}
