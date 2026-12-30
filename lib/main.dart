import 'package:flutter/material.dart';

import 'screens/dashboard_screen.dart';
import 'screens/inventory_list_screen.dart';
import 'screens/pin_lock_screen.dart';
import 'screens/scanner_screen.dart';
import 'screens/settings_screen.dart';
import 'services/app_settings_service.dart';
import 'services/visual_matcher_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppSettingsService.instance.load();
  await VisualMatcherService.instance.initialize();
  runApp(const StoreTrackerApp());
}

class StoreTrackerApp extends StatefulWidget {
  const StoreTrackerApp({super.key});

  @override
  State<StoreTrackerApp> createState() => _StoreTrackerAppState();
}

class _StoreTrackerAppState extends State<StoreTrackerApp>
    with WidgetsBindingObserver {
  late bool _locked = AppSettingsService.instance.isPinEnabled;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if ((state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden) &&
        AppSettingsService.instance.isPinEnabled &&
        !_locked) {
      setState(() => _locked = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = AppSettingsService.instance;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => MaterialApp(
        title: 'StoreTracker Offline',
        debugShowCheckedModeBanner: false,
        themeMode: settings.themeMode,
        theme: ThemeData(
          useMaterial3: true,
          colorSchemeSeed: const Color(0xFF1E6F5C),
          brightness: Brightness.light,
        ),
        darkTheme: ThemeData(
          useMaterial3: true,
          colorSchemeSeed: const Color(0xFF289672),
          brightness: Brightness.dark,
        ),
        home: const StoreTrackerShell(),
        builder: (context, child) => Stack(
          children: [
            if (child != null) child,
            if (_locked && settings.isPinEnabled)
              Positioned.fill(
                child: PinLockScreen(
                  onUnlocked: () => setState(() => _locked = false),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class StoreTrackerShell extends StatefulWidget {
  const StoreTrackerShell({super.key});

  @override
  State<StoreTrackerShell> createState() => _StoreTrackerShellState();
}

class _StoreTrackerShellState extends State<StoreTrackerShell> {
  final _dashboardKey = GlobalKey<DashboardScreenState>();
  final _inventoryKey = GlobalKey<InventoryListScreenState>();
  int _tabIndex = 0;

  void _refreshAll() {
    _dashboardKey.currentState?.refresh();
    _inventoryKey.currentState?.refresh();
  }

  Future<void> _openScanner() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const ScannerScreen()),
    );
    if (!mounted) return;
    _refreshAll();
  }

  @override
  Widget build(BuildContext context) {
    const titles = ['Dashboard', 'Inventory', 'Settings'];
    return Scaffold(
      appBar: AppBar(title: Text(titles[_tabIndex])),
      body: IndexedStack(
        index: _tabIndex,
        children: [
          DashboardScreen(
            key: _dashboardKey,
            onJumpToInventory: (filter) {
              setState(() => _tabIndex = 1);
              _inventoryKey.currentState
                  ?.applyStockFilter(filter, clearOtherFilters: true);
            },
          ),
          InventoryListScreen(key: _inventoryKey),
          SettingsScreen(onDataRestored: _refreshAll),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openScanner,
        icon: const Icon(Icons.qr_code_scanner),
        label: const Text('Scan'),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) {
          setState(() => _tabIndex = i);
          if (i == 0) _dashboardKey.currentState?.refresh();
          if (i == 1) _inventoryKey.currentState?.refresh();
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.dashboard_outlined),
            selectedIcon: Icon(Icons.dashboard),
            label: 'Dashboard',
          ),
          NavigationDestination(
            icon: Icon(Icons.inventory_2_outlined),
            selectedIcon: Icon(Icons.inventory_2),
            label: 'Inventory',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings),
            label: 'Settings',
          ),
        ],
      ),
    );
  }
}
