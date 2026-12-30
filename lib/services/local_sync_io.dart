import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'local_sync_merge.dart';

class LocalSyncService extends ChangeNotifier {
  LocalSyncService._();
  static final LocalSyncService instance = LocalSyncService._();

  static const int defaultPort = 8765;
  static const int _maxPayloadBytes = 25 * 1024 * 1024;

  bool _syncPhotos = true;
  bool get syncPhotos => _syncPhotos;
  void setSyncPhotos(bool enabled) {
    _syncPhotos = enabled;
    notifyListeners();
  }

  HttpServer? _server;
  Timer? _autoSyncTimer;
  VoidCallback? _onDataSynced;

  bool get isSupported => true;
  bool get isHosting => _server != null;
  bool get isAutoSyncEnabled => _autoSyncTimer != null;

  bool _isSyncing = false;
  bool get isSyncing => _isSyncing;

  List<String> _hostAddresses = const [];
  List<String> get hostAddresses => _hostAddresses;

  int _port = defaultPort;
  int get port => _port;

  String _hostPin = '';
  String get hostPin => _hostPin;

  DateTime? _lastSyncedAt;
  DateTime? get lastSyncedAt => _lastSyncedAt;

  String _lastMessage = 'Idle';
  String get lastMessage => _lastMessage;

  int _hostSyncCount = 0;
  int get hostSyncCount => _hostSyncCount;

  final Map<String, ConnectedSyncDevice> _connectedDevices = {};
  List<ConnectedSyncDevice> get connectedDevices {
    final list = _connectedDevices.values.toList();
    list.sort((a, b) => b.lastSyncedAt.compareTo(a.lastSyncedAt));
    return list;
  }

  String _connectedHost = '';
  String get connectedHost => _connectedHost;

  void setOnDataSynced(VoidCallback? callback) {
    _onDataSynced = callback;
  }

  String _generatePin() {
    final rng = Random.secure();
    return (100000 + rng.nextInt(900000)).toString();
  }

  Future<List<String>> _getLocalIpv4Addresses() async {
    final addresses = <String>[];
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback && !addresses.contains(addr.address)) {
            addresses.add(addr.address);
          }
        }
      }
    } catch (_) {
      // Ignore interface enumeration errors.
    }
    return addresses;
  }

  /// Starts a local Wi-Fi / hotspot HTTP sync server protected by a 6-digit PIN.
  Future<void> startHost({int port = defaultPort}) async {
    await stopHost();
    final pin = _generatePin();
    final server = await HttpServer.bind(InternetAddress.anyIPv4, port);
    _server = server;
    _port = server.port;
    _hostPin = pin;
    _hostAddresses = await _getLocalIpv4Addresses();
    _hostSyncCount = 0;
    _connectedDevices.clear();
    _lastMessage = _hostAddresses.isEmpty
        ? 'Hosting on port $_port (connect to Wi-Fi or hotspot)'
        : 'Hosting at ${_hostAddresses.first}:$_port';
    notifyListeners();

    unawaited(_serveRequests(server));
  }

  Future<void> _serveRequests(HttpServer server) async {
    await for (final req in server) {
      try {
        if (req.uri.path == '/health' && req.method == 'GET') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'app': 'storetracker', 'status': 'ok'}));
          await req.response.close();
          continue;
        }

        if (req.uri.path == '/sync' && req.method == 'POST') {
          final pin = req.headers.value('x-sync-pin') ?? '';
          if (pin != _hostPin || _hostPin.isEmpty) {
            req.response
              ..statusCode = HttpStatus.unauthorized
              ..headers.contentType = ContentType.json
              ..write(jsonEncode({'error': 'Invalid pairing PIN'}));
            await req.response.close();
            continue;
          }

          final bodyBytes = await _readBoundedBody(req);
          if (bodyBytes == null) {
            req.response
              ..statusCode = HttpStatus.requestEntityTooLarge
              ..headers.contentType = ContentType.json
              ..write(jsonEncode({'error': 'Sync payload too large'}));
            await req.response.close();
            continue;
          }

          final incoming =
              jsonDecode(utf8.decode(bodyBytes)) as Map<String, dynamic>;
          final stats = await mergeSyncPayloadIntoDb(incoming);
          final responsePayload =
              await exportDbSyncPayload(includePhotos: _syncPhotos);

          final remoteAddr =
              req.connectionInfo?.remoteAddress.address ?? 'Unknown IP';
          final rawName = req.headers.value('x-device-name')?.trim() ?? '';
          final deviceName = rawName.isNotEmpty ? rawName : remoteAddr;
          final now = DateTime.now();
          final prev = _connectedDevices[remoteAddr];
          _connectedDevices[remoteAddr] = ConnectedSyncDevice(
            name: deviceName,
            address: remoteAddr,
            lastSyncedAt: now,
            syncCount: (prev?.syncCount ?? 0) + 1,
          );

          _hostSyncCount++;
          _lastSyncedAt = now;
          _lastMessage = '$deviceName synced (${stats.toString()})';
          notifyListeners();
          _onDataSynced?.call();

          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode(responsePayload));
          await req.response.close();
          continue;
        }

        req.response
          ..statusCode = HttpStatus.notFound
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'error': 'Not found'}));
        await req.response.close();
      } catch (e) {
        try {
          req.response
            ..statusCode = HttpStatus.badRequest
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'error': 'Invalid sync request'}));
          await req.response.close();
        } catch (_) {
          // Ignore already-closed response.
        }
      }
    }
  }

  Future<List<int>?> _readBoundedBody(HttpRequest req) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in req) {
      if (builder.length + chunk.length > _maxPayloadBytes) {
        return null;
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  Future<void> stopHost() async {
    final server = _server;
    _server = null;
    _hostPin = '';
    _hostAddresses = const [];
    _connectedDevices.clear();
    if (server != null) {
      await server.close(force: true);
    }
    _lastMessage = 'Host stopped';
    notifyListeners();
  }

  /// Two-way sync with a hosting device on the same local Wi-Fi / hotspot.
  Future<SyncMergeStats> syncWithHost({
    required String hostAddress,
    required String pin,
  }) async {
    if (_isSyncing) {
      throw StateError('A sync is already in progress.');
    }
    var normalized = hostAddress.trim().replaceAll(RegExp(r'/+$'), '');
    if (normalized.isEmpty) {
      throw const FormatException('Enter the host IP and port (e.g. 192.168.1.10:8765).');
    }
    final cleanPin = pin.trim();
    if (cleanPin.isEmpty) {
      throw const FormatException('Enter the 6-digit pairing PIN shown on the host device.');
    }

    final uriStr =
        normalized.startsWith('http://') || normalized.startsWith('https://')
            ? '$normalized/sync'
            : 'http://$normalized/sync';
    final uri = Uri.parse(uriStr);
    if (uri.host.isEmpty) {
      throw const FormatException('Enter a valid host IP and port (e.g. 192.168.1.10:8765).');
    }

    _isSyncing = true;
    _lastMessage = 'Syncing with ${uri.host}:${uri.port}...';
    notifyListeners();

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final localPayload =
          await exportDbSyncPayload(includePhotos: _syncPhotos);
      final req = await client.postUrl(uri);
      req.headers.contentType = ContentType.json;
      req.headers.set('x-sync-pin', cleanPin);
      final localName = Platform.localHostname.trim();
      req.headers.set(
        'x-device-name',
        localName.isNotEmpty ? localName : Platform.operatingSystem,
      );
      req.add(utf8.encode(jsonEncode(localPayload)));

      final res = await req.close().timeout(const Duration(seconds: 15));
      final body = await res.transform(utf8.decoder).join();

      if (res.statusCode == HttpStatus.unauthorized) {
        throw StateError('Incorrect pairing PIN.');
      }
      if (res.statusCode != HttpStatus.ok) {
        throw StateError('Host rejected sync (HTTP ${res.statusCode}).');
      }

      final remotePayload = jsonDecode(body) as Map<String, dynamic>;
      final stats = await mergeSyncPayloadIntoDb(remotePayload);

      _connectedHost = '${uri.host}:${uri.port}';
      _lastSyncedAt = DateTime.now();
      _lastMessage = 'Synced with $_connectedHost (${stats.toString()})';
      _onDataSynced?.call();
      return stats;
    } catch (e) {
      _lastMessage = 'Sync failed';
      rethrow;
    } finally {
      client.close(force: true);
      _isSyncing = false;
      notifyListeners();
    }
  }

  void startAutoSync({
    required String hostAddress,
    required String pin,
    Duration interval = const Duration(seconds: 15),
  }) {
    stopAutoSync();
    _autoSyncTimer = Timer.periodic(interval, (_) async {
      if (_isSyncing) return;
      try {
        await syncWithHost(hostAddress: hostAddress, pin: pin);
      } catch (_) {
        // Silent retry on next interval; status already updated.
      }
    });
    notifyListeners();
  }

  void stopAutoSync() {
    _autoSyncTimer?.cancel();
    _autoSyncTimer = null;
    notifyListeners();
  }

  String get pairingCode {
    if (!isHosting || _hostAddresses.isEmpty) return '';
    return 'STORETRACKER|${_hostAddresses.first}:$_port|$_hostPin';
  }
}
