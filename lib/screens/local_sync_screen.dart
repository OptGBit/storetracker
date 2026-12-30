import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../services/local_sync_service.dart';
import '../utils/friendly_error.dart';
import 'scanner_screen.dart';

class LocalSyncScreen extends StatefulWidget {
  final VoidCallback onDataSynced;

  const LocalSyncScreen({super.key, required this.onDataSynced});

  @override
  State<LocalSyncScreen> createState() => _LocalSyncScreenState();
}

class _LocalSyncScreenState extends State<LocalSyncScreen> {
  final _hostCtrl = TextEditingController();
  final _pinCtrl = TextEditingController();
  final _timeFmt = DateFormat('h:mm:ss a');

  @override
  void initState() {
    super.initState();
    LocalSyncService.instance.setOnDataSynced(widget.onDataSynced);
  }

  @override
  void dispose() {
    LocalSyncService.instance.setOnDataSynced(null);
    _hostCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  Future<void> _toggleHost(bool enable) async {
    final sync = LocalSyncService.instance;
    try {
      if (enable) {
        await sync.startHost();
      } else {
        await sync.stopHost();
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(friendlyError(e, 'Could not start local sync host.')),
        ),
      );
    }
  }

  Future<void> _syncNow() async {
    final sync = LocalSyncService.instance;
    try {
      final stats = await sync.syncWithHost(
        hostAddress: _hostCtrl.text,
        pin: _pinCtrl.text,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Sync complete ($stats)')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e, 'Could not reach host device.'))),
      );
    }
  }

  Future<void> _scanPairingCode() async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => const ScannerScreen(returnBarcodeOnly: true),
      ),
    );
    if (!mounted || code == null) return;
    final parts = code.trim().split('|');
    if (parts.length == 3 && parts[0] == 'STORETRACKER') {
      setState(() {
        _hostCtrl.text = parts[1];
        _pinCtrl.text = parts[2];
      });
      await _syncNow();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Not a valid StoreTracker pairing code.')),
      );
    }
  }

  void _toggleAutoSync(bool enable) {
    final sync = LocalSyncService.instance;
    if (!enable) {
      sync.stopAutoSync();
      return;
    }
    if (_hostCtrl.text.trim().isEmpty || _pinCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter the host address and 6-digit PIN first.'),
        ),
      );
      return;
    }
    sync.startAutoSync(hostAddress: _hostCtrl.text, pin: _pinCtrl.text);
  }

  @override
  Widget build(BuildContext context) {
    final sync = LocalSyncService.instance;
    return Scaffold(
      appBar: AppBar(title: const Text('Multi-Device Sync')),
      body: ListenableBuilder(
        listenable: sync,
        builder: (context, _) {
          final cs = Theme.of(context).colorScheme;
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 840),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 48),
                children: [
                  Card(
                    child: ListTile(
                      leading: Icon(
                        sync.isHosting || sync.isAutoSyncEnabled
                            ? Icons.wifi_tethering
                            : Icons.sync_rounded,
                        color: cs.primary,
                      ),
                      title: const Text('100% Offline Local Wi-Fi Sync'),
                      subtitle: Text(
                        '${sync.lastMessage}'
                        '${sync.lastSyncedAt != null ? ' • Last: ${_timeFmt.format(sync.lastSyncedAt!)}' : ''}',
                      ),
                    ),
                  ),
                  if (!sync.isSupported) ...[
                    const SizedBox(height: 12),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          'Local Wi-Fi device-to-device sync is supported on the Android, iOS, and desktop apps. '
                          'Browsers cannot host a local sync server, so use CSV/ZIP backup here or install the APK on your phones.',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                    ),
                  ] else ...[
                    const SizedBox(height: 20),
                    Text(
                      'Host on This Device (Device 1)',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    Card(
                      child: Column(
                        children: [
                          SwitchListTile(
                            title: const Text('Host Local Sync Server'),
                            subtitle: const Text(
                              'Allow other StoreTracker devices on the same Wi-Fi or hotspot to sync',
                            ),
                            value: sync.isHosting,
                            onChanged: _toggleHost,
                          ),
                          if (sync.isHosting) ...[
                            const Divider(height: 1),
                            Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Host Address',
                                    style: Theme.of(context).textTheme.labelMedium,
                                  ),
                                  const SizedBox(height: 4),
                                  SelectableText(
                                    sync.hostAddresses.isEmpty
                                        ? 'Port ${sync.port} (no Wi-Fi IP found)'
                                        : '${sync.hostAddresses.first}:${sync.port}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleLarge
                                        ?.copyWith(
                                          fontWeight: FontWeight.bold,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    '6-Digit Pairing PIN',
                                    style: Theme.of(context).textTheme.labelMedium,
                                  ),
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      SelectableText(
                                        sync.hostPin,
                                        style: Theme.of(context)
                                            .textTheme
                                            .headlineMedium
                                            ?.copyWith(
                                              color: cs.primary,
                                              fontWeight: FontWeight.bold,
                                              letterSpacing: 4,
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                      ),
                                      const Spacer(),
                                      if (sync.pairingCode.isNotEmpty)
                                        IconButton(
                                          tooltip: 'Copy pairing code',
                                          icon: const Icon(Icons.copy_rounded),
                                          onPressed: () {
                                            Clipboard.setData(
                                              ClipboardData(
                                                text: sync.pairingCode,
                                              ),
                                            );
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(
                                              const SnackBar(
                                                content: Text(
                                                  'Pairing code copied',
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    'Sync requests completed: ${sync.hostSyncCount}',
                                    style: Theme.of(context).textTheme.bodySmall,
                                  ),
                                  if (sync.pairingCode.isNotEmpty) ...[
                                    const SizedBox(height: 16),
                                    Center(
                                      child: Column(
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.all(10),
                                            decoration: BoxDecoration(
                                              color: Colors.white,
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                              border: Border.all(
                                                color: cs.outlineVariant,
                                              ),
                                            ),
                                            child: QrImageView(
                                              data: sync.pairingCode,
                                              version: QrVersions.auto,
                                              size: 180,
                                              backgroundColor: Colors.white,
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          Text(
                                            'Scan this QR code from Device 2 to connect',
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall
                                                ?.copyWith(
                                                  color: cs.onSurfaceVariant,
                                                ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const Divider(height: 1),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Connected Devices (${sync.connectedDevices.length})',
                                    style: Theme.of(context).textTheme.titleSmall,
                                  ),
                                  const SizedBox(height: 6),
                                  if (sync.connectedDevices.isEmpty)
                                    Text(
                                      'Waiting for another device to sync...',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: cs.onSurfaceVariant,
                                          ),
                                    )
                                  else
                                    for (final dev in sync.connectedDevices)
                                      ListTile(
                                        contentPadding: EdgeInsets.zero,
                                        dense: true,
                                        leading: Icon(
                                          Icons.smartphone_rounded,
                                          color: cs.primary,
                                        ),
                                        title: Text(dev.name),
                                        subtitle: Text(
                                          '${dev.address} • ${_timeFmt.format(dev.lastSyncedAt)} • ${dev.syncCount} sync${dev.syncCount == 1 ? '' : 's'}',
                                        ),
                                      ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),
                    Text(
                      'Connect to Host (Device 2)',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            TextField(
                              controller: _hostCtrl,
                              keyboardType: TextInputType.url,
                              textInputAction: TextInputAction.next,
                              decoration: const InputDecoration(
                                labelText: 'Host IP & Port',
                                hintText: 'e.g. 192.168.1.10:8765',
                                prefixIcon: Icon(Icons.router_outlined),
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: _pinCtrl,
                              keyboardType: TextInputType.number,
                              maxLength: 6,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              decoration: const InputDecoration(
                                labelText: '6-Digit Pairing PIN',
                                prefixIcon: Icon(Icons.pin_outlined),
                                counterText: '',
                              ),
                            ),
                            const SizedBox(height: 14),
                            Row(
                              children: [
                                Expanded(
                                  child: FilledButton.icon(
                                    onPressed: sync.isSyncing ? null : _syncNow,
                                    icon: sync.isSyncing
                                        ? const SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(Icons.sync_rounded),
                                    label: Text(
                                      sync.isSyncing ? 'Syncing...' : 'Sync Now',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                OutlinedButton.icon(
                                  onPressed:
                                      sync.isSyncing ? null : _scanPairingCode,
                                  icon: const Icon(Icons.qr_code_scanner),
                                  label: const Text('Scan'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Auto-Sync Every 15 Seconds'),
                              subtitle: const Text(
                                'Keep prices, products, and stock updated automatically while open',
                              ),
                              value: sync.isAutoSyncEnabled,
                              onChanged: _toggleAutoSync,
                            ),
                            if (sync.connectedHost.isNotEmpty) ...[
                              const Divider(height: 1),
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                dense: true,
                                leading: Icon(
                                  Icons.link_rounded,
                                  color: cs.primary,
                                ),
                                title: Text(
                                  'Connected to ${sync.connectedHost}',
                                ),
                                subtitle: Text(
                                  sync.lastSyncedAt != null
                                      ? 'Last synced ${_timeFmt.format(sync.lastSyncedAt!)}'
                                      : 'Ready to sync',
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Card(
                      child: SwitchListTile(
                        title: const Text('Sync Product Photos'),
                        subtitle: const Text(
                          'Share product photos between devices over Wi-Fi (turn off for faster sync on older phones)',
                        ),
                        value: sync.syncPhotos,
                        onChanged: sync.setSyncPhotos,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Keep both phones on the same Wi-Fi. When you sync, newer edits win automatically and product photos are shared too.\n'
                      'Tip: If Wi-Fi won\'t connect, turn on Mobile Hotspot on one phone and connect the other to it.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
