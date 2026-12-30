import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../services/app_settings_service.dart';
import '../services/backup_export_service.dart';
import '../services/visual_matcher_service.dart';
import '../utils/friendly_error.dart';
import 'categories_screen.dart';
import 'local_sync_screen.dart';

class SettingsScreen extends StatefulWidget {
  final VoidCallback onDataRestored;

  const SettingsScreen({super.key, required this.onDataRestored});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _busy = false;

  Rect? _shareOrigin() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  Future<void> _exportCsv() async {
    final origin = _shareOrigin();
    setState(() => _busy = true);
    try {
      final exported = await BackupExportService.instance
          .exportInventoryCsv(sharePositionOrigin: origin);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Exported CSV: $exported')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyError(e, 'Could not export CSV.'))),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createBackupZip() async {
    final origin = _shareOrigin();
    setState(() => _busy = true);
    try {
      final backup = await BackupExportService.instance
          .createFullBackupZip(sharePositionOrigin: origin);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Backup saved: $backup')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyError(e, 'Could not create backup.'))),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreBackupZip() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['zip'],
        withData: true,
      );
      final files = picked?.files;
      if (files == null || files.isEmpty || !mounted) return;
      final bytes = files.first.bytes;
      if (bytes == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not read the selected backup ZIP file.'),
          ),
        );
        return;
      }

      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Restore Local Backup?'),
          content: const Text(
            'This replaces your current local inventory database and product photos with the selected ZIP backup.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Restore'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;

      await BackupExportService.instance.restoreFromBackupZipBytes(bytes);
      if (!mounted) return;
      widget.onDataRestored();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Backup restored successfully!')),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(friendlyError(e, 'Could not restore backup.')),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _verifyCurrentPin() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => const _VerifyPinDialog(),
    );
    return ok == true;
  }

  Future<void> _configurePin() async {
    final pin = await showDialog<String>(
      context: context,
      builder: (_) => const _ConfigurePinDialog(),
    );
    if (pin != null) {
      await AppSettingsService.instance.setPin(pin);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Local PIN lock enabled')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = AppSettingsService.instance;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 840),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 48),
            children: [
          if (_busy) const LinearProgressIndicator(),
          const SizedBox(height: 8),
          Text('Appearance', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          SegmentedButton<ThemeMode>(
            segments: const [
              ButtonSegment(value: ThemeMode.system, label: Text('System')),
              ButtonSegment(value: ThemeMode.light, label: Text('Light')),
              ButtonSegment(value: ThemeMode.dark, label: Text('Dark')),
            ],
            selected: {settings.themeMode},
            onSelectionChanged: (s) => settings.setThemeMode(s.first),
          ),
          const SizedBox(height: 24),
          Text('Currency', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: DropdownButtonFormField<String>(
                key: ValueKey(settings.currencyCode),
                initialValue: settings.currencyCode,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Display Currency',
                  prefixIcon: Icon(Icons.payments_outlined),
                ),
                items: AppSettingsService.supportedCurrencies
                    .map(
                      (c) => DropdownMenuItem<String>(
                        value: c.code,
                        child: Text(
                          '${c.code} (${c.symbol.trim()}) — ${c.name}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (code) {
                  if (code != null) {
                    settings.setCurrencyCode(code);
                  }
                },
              ),
            ),
          ),
          const SizedBox(height: 24),
          Text('Security', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Card(
            child: SwitchListTile(
              title: const Text('Local PIN Lock'),
              subtitle: Text(
                settings.isPinEnabled
                    ? 'PIN required when opening or resuming the app'
                    : 'Require a 4–6 digit PIN on app launch',
              ),
              value: settings.isPinEnabled,
              onChanged: (enable) async {
                if (enable) {
                  await _configurePin();
                } else {
                  final verified = await _verifyCurrentPin();
                  if (verified && mounted) {
                    await settings.clearPin();
                  }
                }
              },
            ),
          ),
          if (settings.isPinEnabled)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () async {
                  final verified = await _verifyCurrentPin();
                  if (verified && mounted) {
                    await _configurePin();
                  }
                },
                icon: const Icon(Icons.pin_outlined),
                label: const Text('Change PIN'),
              ),
            ),
          const SizedBox(height: 20),
          Text('Catalog', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.label_outline_rounded),
              title: const Text('Manage Categories'),
              subtitle: const Text(
                'Add, rename, or remove categories (Canned Goods, Hygiene, School Supplies, etc.)',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const CategoriesScreen(),
                  ),
                );
                if (mounted) widget.onDataRestored();
              },
            ),
          ),
          const SizedBox(height: 20),
          Text('Multi-Device Sync',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.devices_rounded),
              title: const Text('Local Wi-Fi Sync'),
              subtitle: const Text(
                'Connect two devices on the same Wi-Fi or hotspot to sync products, prices, and stock offline',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => LocalSyncScreen(
                      onDataSynced: widget.onDataRestored,
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 20),
          Text('Export & Local Backup',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.table_chart_outlined),
                  title: const Text('Export Inventory to CSV'),
                  subtitle:
                      const Text('Save or share local spreadsheet report'),
                  onTap: _busy ? null : _exportCsv,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.archive_outlined),
                  title: const Text('Create Full Local Backup (ZIP)'),
                  subtitle: const Text(
                    'Saves all products, stock history, and photos in one ZIP file',
                  ),
                  onTap: _busy ? null : _createBackupZip,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.restore_page_outlined),
                  title: const Text('Restore from Backup (ZIP)'),
                  subtitle: const Text('Import a previously exported ZIP file'),
                  onTap: _busy ? null : _restoreBackupZip,
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              'Note: Browser backups restore in a browser; mobile backups restore on mobile devices.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
          ),
          const SizedBox(height: 20),
          Card(
            child: ListTile(
              leading: const Icon(Icons.image_search_outlined),
              title: const Text('Visual Product Matching'),
              subtitle: Text(
                VisualMatcherService.instance.isUsingTflite
                    ? 'Enhanced offline neural matching active'
                    : 'Standard offline visual matching active',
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

class _VerifyPinDialog extends StatefulWidget {
  const _VerifyPinDialog();

  @override
  State<_VerifyPinDialog> createState() => _VerifyPinDialogState();
}

class _VerifyPinDialogState extends State<_VerifyPinDialog> {
  final _ctrl = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final pin = _ctrl.text.trim();
    if (AppSettingsService.instance.verifyPin(pin)) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _error = 'Incorrect PIN');
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Verify Current PIN'),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        obscureText: true,
        maxLength: 6,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(
          hintText: 'Enter current PIN',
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
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Verify'),
        ),
      ],
    );
  }
}

class _ConfigurePinDialog extends StatefulWidget {
  const _ConfigurePinDialog();

  @override
  State<_ConfigurePinDialog> createState() => _ConfigurePinDialogState();
}

class _ConfigurePinDialogState extends State<_ConfigurePinDialog> {
  final _pinCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _pinCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final pin = _pinCtrl.text.trim();
    final confirm = _confirmCtrl.text.trim();
    if (!RegExp(r'^\d{4,6}$').hasMatch(pin)) {
      setState(() => _error = 'PIN must be 4 to 6 digits');
      return;
    }
    if (pin != confirm) {
      setState(() => _error = 'PINs do not match');
      return;
    }
    Navigator.of(context).pop(pin);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Set Local PIN (4–6 digits)'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _pinCtrl,
            autofocus: true,
            obscureText: true,
            maxLength: 6,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'New PIN',
              hintText: 'Enter 4 to 6 digits',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _confirmCtrl,
            obscureText: true,
            maxLength: 6,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: 'Confirm PIN',
              hintText: 'Re-enter PIN',
              errorText: _error,
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Save PIN'),
        ),
      ],
    );
  }
}
