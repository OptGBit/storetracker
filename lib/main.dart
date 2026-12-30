import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'screens/calculator_screen.dart';
import 'screens/dashboard_screen.dart';
import 'screens/inventory_list_screen.dart';
import 'screens/pin_lock_screen.dart';
import 'screens/product_form_screen.dart';
import 'screens/scanner_screen.dart';
import 'screens/settings_screen.dart';
import 'services/app_settings_service.dart';
import 'services/visual_matcher_service.dart';
import 'theme/inventory_colors.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppSettingsService.instance.load();
  // Warm up visual matcher after first frame so cold start stays instant on older phones.
  unawaited(VisualMatcherService.instance.initialize());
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
  Future<bool> didPopRoute() async {
    if (_locked && AppSettingsService.instance.isPinEnabled) {
      return true;
    }
    return super.didPopRoute();
  }

  ThemeData _buildTheme(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final cs = ColorScheme.fromSeed(
      seedColor: isDark ? const Color(0xFF289672) : const Color(0xFF1E6F5C),
      brightness: brightness,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: cs,
      cardTheme: CardThemeData(
        elevation: 0,
        margin: const EdgeInsets.symmetric(vertical: 4),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: cs.surfaceContainerHigh,
        contentTextStyle: TextStyle(color: cs.onSurface),
        actionTextColor: cs.primary,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: cs.outlineVariant),
        ),
      ),
      extensions: [isDark ? InventoryColors.dark : InventoryColors.light],
    );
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
        theme: _buildTheme(Brightness.light),
        darkTheme: _buildTheme(Brightness.dark),
        home: const StoreTrackerShell(),
        builder: (context, child) {
          final isLocked = _locked && settings.isPinEnabled;
          return Stack(
            children: [
              if (child != null)
                ExcludeFocus(
                  excluding: isLocked,
                  child: ExcludeSemantics(
                    excluding: isLocked,
                    child: AbsorbPointer(
                      absorbing: isLocked,
                      child: child,
                    ),
                  ),
                ),
              if (isLocked)
                Positioned.fill(
                  child: PinLockScreen(
                    onUnlocked: () => setState(() => _locked = false),
                  ),
                ),
            ],
          );
        },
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
  final _shellStackKey = GlobalKey();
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

  Future<void> _openAddProduct() async {
    final id = await Navigator.of(context).push<int>(
      MaterialPageRoute(builder: (_) => const ProductFormScreen()),
    );
    if (id != null && mounted) {
      _refreshAll();
    }
  }

  void _onSelectTab(int i) {
    setState(() => _tabIndex = i);
    if (i == 0) _dashboardKey.currentState?.refresh();
    if (i == 1) _inventoryKey.currentState?.refresh();
  }

  @override
  Widget build(BuildContext context) {
    const titles = ['Dashboard', 'Inventory', 'Calculator', 'Settings'];
    final content = IndexedStack(
      key: _shellStackKey,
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
        const CalculatorScreen(showAppBar: false),
        SettingsScreen(onDataRestored: _refreshAll),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 600;
        return Scaffold(
          appBar: AppBar(
            title: Text(titles[_tabIndex]),
            actions: [
              if (_tabIndex == 0 || _tabIndex == 1)
                IconButton(
                  tooltip: 'Add product',
                  icon: const Icon(Icons.add),
                  onPressed: _openAddProduct,
                ),
            ],
          ),
          body: isWide
              ? Row(
                  children: [
                    NavigationRail(
                      selectedIndex: _tabIndex,
                      onDestinationSelected: _onSelectTab,
                      labelType: NavigationRailLabelType.all,
                      destinations: const [
                        NavigationRailDestination(
                          icon: Icon(Icons.dashboard_outlined),
                          selectedIcon: Icon(Icons.dashboard),
                          label: Text('Dashboard'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.inventory_2_outlined),
                          selectedIcon: Icon(Icons.inventory_2),
                          label: Text('Inventory'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.calculate_outlined),
                          selectedIcon: Icon(Icons.calculate),
                          label: Text('Calculator'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.settings_outlined),
                          selectedIcon: Icon(Icons.settings),
                          label: Text('Settings'),
                        ),
                      ],
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(child: content),
                  ],
                )
              : content,
          floatingActionButton: (_tabIndex == 0 || _tabIndex == 1)
              ? FloatingActionButton.extended(
                  onPressed: _openScanner,
                  icon: const Icon(Icons.qr_code_scanner),
                  label: const Text('Scan'),
                )
              : null,
          bottomNavigationBar: isWide
              ? null
              : NavigationBar(
                  selectedIndex: _tabIndex,
                  onDestinationSelected: _onSelectTab,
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
                      icon: Icon(Icons.calculate_outlined),
                      selectedIcon: Icon(Icons.calculate),
                      label: 'Calculator',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.settings_outlined),
                      selectedIcon: Icon(Icons.settings),
                      label: 'Settings',
                    ),
                  ],
                ),
        );
      },
    );
  }
}
