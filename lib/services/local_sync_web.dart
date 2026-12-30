import 'package:flutter/foundation.dart';

import 'local_sync_merge.dart';

class LocalSyncService extends ChangeNotifier {
  LocalSyncService._();
  static final LocalSyncService instance = LocalSyncService._();

  static const int defaultPort = 8765;

  bool get isSupported => false;
  bool get syncPhotos => true;
  void setSyncPhotos(bool enabled) {}
  bool get isHosting => false;
  bool get isAutoSyncEnabled => false;
  bool get isSyncing => false;
  List<String> get hostAddresses => const [];
  int get port => defaultPort;
  String get hostPin => '';
  DateTime? get lastSyncedAt => null;
  String get lastMessage => 'Available on Android, iOS, and desktop apps';
  int get hostSyncCount => 0;
  List<ConnectedSyncDevice> get connectedDevices => const [];
  String get connectedHost => '';
  String get pairingCode => '';

  void setOnDataSynced(VoidCallback? callback) {}

  Future<void> startHost({int port = defaultPort}) async {
    throw UnsupportedError(
      'Local Wi-Fi sync hosting is available on the Android, iOS, and desktop apps.',
    );
  }

  Future<void> stopHost() async {}

  Future<SyncMergeStats> syncWithHost({
    required String hostAddress,
    required String pin,
  }) async {
    throw UnsupportedError(
      'Local Wi-Fi sync is available on the Android, iOS, and desktop apps.',
    );
  }

  void startAutoSync({
    required String hostAddress,
    required String pin,
    Duration interval = const Duration(seconds: 15),
  }) {}

  void stopAutoSync() {}
}
