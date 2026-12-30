import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../data/app_database.dart';
import '../models/models.dart';
import '../services/visual_matcher_service.dart';
import 'scanner_screen.dart';

class ProductFormScreen extends StatefulWidget {
  final Product? existingProduct;
  final String? initialBarcode;
  final File? initialPhotoFile;

  const ProductFormScreen({
    super.key,
    this.existingProduct,
    this.initialBarcode,
    this.initialPhotoFile,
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

  List<Category> _categories = const [];
  int? _selectedCategoryId;
  DateTime? _expirationDate;
  File? _photoFile;
  bool _photoChanged = false;
  bool _saving = false;

  bool get _isEditing => widget.existingProduct != null;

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
      if (widget.initialPhotoFile != null) {
        _photoFile = widget.initialPhotoFile;
        _photoChanged = true;
      }
      final ts = DateTime.now().millisecondsSinceEpoch.toRadixString(36).toUpperCase();
      final rand = math.Random().nextInt(0x1000).toRadixString(16).toUpperCase().padLeft(3, '0');
      _skuCtrl.text = 'SKU-$ts-$rand';
    }
    _loadInitialData();
  }

  Future<void> _loadInitialData() async {
    final cats = await AppDatabase.instance.getCategories();
    File? existingPhoto;
    if (widget.existingProduct?.photoFilename != null) {
      existingPhoto = await AppDatabase.instance
          .resolvePhotoFile(widget.existingProduct!.photoFilename);
    }
    if (!mounted) return;
    setState(() {
      _categories = cats;
      _photoFile ??= existingPhoto;
    });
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

  Future<void> _pickPhoto(ImageSource source) async {
    try {
      final picked = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1024,
        imageQuality: 85,
      );
      if (picked != null && mounted) {
        setState(() {
          _photoFile = File(picked.path);
          _photoChanged = true;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not pick photo: $e')),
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
      final created = await AppDatabase.instance.getOrCreateCategory(name);
      final cats = await AppDatabase.instance.getCategories();
      if (mounted) {
        setState(() {
          _categories = cats;
          _selectedCategoryId = created.id;
        });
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
      File? savedPhotoFile;

      if (_photoChanged && _photoFile != null) {
        newlySavedPhotoFilename =
            await AppDatabase.instance.saveProductPhoto(_photoFile!);
        photoFilename = newlySavedPhotoFilename;
        savedPhotoFile =
            await AppDatabase.instance.resolvePhotoFile(photoFilename);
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
        // Clean up newly copied photo file so failed DB writes don't orphan files.
        if (newlySavedPhotoFilename != null) {
          try {
            final orphan = await AppDatabase.instance
                .resolvePhotoFile(newlySavedPhotoFilename);
            if (orphan != null && await orphan.exists()) {
              await orphan.delete();
            }
          } catch (_) {}
        }
        if (mounted) {
          final raw = e.toString();
          final msg = raw.contains('UNIQUE constraint failed: products.sku')
              ? 'A product with SKU "${product.sku}" already exists.'
              : raw.contains('UNIQUE constraint failed: products.barcode')
                  ? 'A product with barcode "${product.barcode}" already exists.'
                  : 'Could not save product: $e';
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(msg)));
        }
        return;
      }

      // Compute & persist on-device visual embedding post-commit; never block pop or
      // trigger duplicate inserts if indexing fails (findMatches auto-reindexes later).
      if (savedPhotoFile != null) {
        try {
          await VisualMatcherService.instance.indexProductPhoto(
            productId,
            savedPhotoFile,
          );
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Product saved, but visual indexing failed: $e'),
              ),
            );
          }
        }
      }

      if (mounted) Navigator.of(context).pop(productId);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save product: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final validCategoryId = _categories.any((c) => c.id == _selectedCategoryId)
        ? _selectedCategoryId
        : null;
    return Scaffold(
      appBar: AppBar(
        title: Text(_isEditing ? 'Edit Product' : 'Add Product'),
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Save'),
          ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
          children: [
            // Product photo picker
            GestureDetector(
              onTap: () => _pickPhoto(ImageSource.camera),
              child: Container(
                height: 180,
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(16),
                ),
                clipBehavior: Clip.antiAlias,
                child: _photoFile != null
                    ? Image.file(
                        _photoFile!,
                        fit: BoxFit.cover,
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
                              'Tap to take product photo (for Visual Scan)'),
                        ],
                      ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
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
              ],
            ),
            const SizedBox(height: 12),

            TextFormField(
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Product Name *',
                border: OutlineInputBorder(),
              ),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'Name is required' : null,
            ),
            const SizedBox(height: 12),

            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _skuCtrl,
                    decoration: const InputDecoration(
                      labelText: 'SKU *',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? 'SKU required' : null,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    controller: _barcodeCtrl,
                    decoration: InputDecoration(
                      labelText: 'Barcode / QR',
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        tooltip: 'Scan barcode',
                        icon: const Icon(Icons.qr_code_scanner),
                        onPressed: () async {
                          final code = await Navigator.of(context).push<String>(
                            MaterialPageRoute(
                              builder: (_) =>
                                  const ScannerScreen(returnBarcodeOnly: true),
                            ),
                          );
                          if (code != null && mounted) {
                            _barcodeCtrl.text = code;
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
                  child: DropdownButtonFormField<int?>(
                    key: ValueKey(validCategoryId),
                    initialValue: validCategoryId,
                    decoration: const InputDecoration(
                      labelText: 'Category',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem(value: null, child: Text('None')),
                      ..._categories.map(
                        (c) =>
                            DropdownMenuItem(value: c.id, child: Text(c.name)),
                      ),
                    ],
                    onChanged: (v) => setState(() => _selectedCategoryId = v),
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
              decoration: const InputDecoration(
                labelText: 'Supplier',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),

            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _qtyCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Stock Quantity',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) => _validateNonNegativeInt(v, 'Quantity'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    controller: _minStockCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Low-Stock Threshold',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) =>
                        _validateNonNegativeInt(v, 'Low-stock threshold'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _costCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Cost Price',
                      border: OutlineInputBorder(),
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
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Retail Price',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) =>
                        _validateNonNegativeDouble(v, 'Retail price'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _aisleCtrl,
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
              contentPadding: const EdgeInsets.symmetric(horizontal: 12),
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
                      icon: const Icon(Icons.clear),
                      onPressed: () => setState(() => _expirationDate = null),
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
                  setState(() => _expirationDate = picked);
                }
              },
            ),
            const SizedBox(height: 12),

            TextFormField(
              controller: _notesCtrl,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Notes / Description',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 20),

            FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: const Icon(Icons.save_outlined),
              label:
                  Text(_isEditing ? 'Update Product' : 'Save Product Offline'),
            ),
          ],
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
