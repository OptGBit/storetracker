import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../data/app_database.dart';
import '../models/models.dart';
import '../services/app_settings_service.dart';
import '../theme/inventory_colors.dart';
import '../utils/friendly_error.dart';
import 'product_detail_screen.dart';
import 'product_form_screen.dart';
import 'scanner_screen.dart';

class DashboardScreen extends StatefulWidget {
  final void Function(String stockFilter) onJumpToInventory;

  const DashboardScreen({super.key, required this.onJumpToInventory});

  @override
  State<DashboardScreen> createState() => DashboardScreenState();
}

class DashboardScreenState extends State<DashboardScreen> {
  final _timeFmt = DateFormat('MMM d, h:mm a');

  DashboardSummary? _summary;
  List<StockTransaction> _recentMoves = const [];
  List<ScanHistoryEntry> _recentScans = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    try {
      final summary = await AppDatabase.instance.getDashboardSummary();
      final moves = await AppDatabase.instance.getTransactions(limit: 8);
      final scans = await AppDatabase.instance.getRecentScans(limit: 8);
      if (!mounted) return;
      setState(() {
        _summary = summary;
        _recentMoves = moves;
        _recentScans = scans;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = friendlyError(
          e,
          'Could not load dashboard data. Please try again.',
        );
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final invColors = InventoryColors.of(context);
    if (_loading && _summary == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_summary == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline_rounded, size: 48, color: cs.error),
              const SizedBox(height: 12),
              Text(
                _error ?? 'Could not load dashboard data.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () {
                  setState(() {
                    _loading = true;
                    _error = null;
                  });
                  refresh();
                },
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }
    final s = _summary!;

    return ListenableBuilder(
      listenable: AppSettingsService.instance,
      builder: (context, _) {
        final settings = AppSettingsService.instance;
        return RefreshIndicator(
          onRefresh: refresh,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 840),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
                children: [
                  // Offline status chip
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Chip(
                      avatar:
                          Icon(Icons.offline_pin, size: 18, color: cs.primary),
                      label: const Text('Offline Ready'),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Responsive summary cards (2x2 on compact, 4x1 on wide)
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final isWide = constraints.maxWidth >= 600;
                      return GridView(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: isWide ? 4 : 2,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          mainAxisExtent: 124,
                        ),
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        children: [
                          _MetricCard(
                            title: 'Total Products',
                            value: '${s.totalProducts}',
                            subtitle: '${s.totalUnits} total units',
                            icon: Icons.inventory_2_outlined,
                            color: cs.primary,
                            onTap: () => widget.onJumpToInventory('all'),
                          ),
                          _MetricCard(
                            title: 'Inventory Value',
                            value:
                                settings.formatCompactCurrency(s.totalCostValue),
                            subtitle:
                                'Retail ${settings.formatCompactCurrency(s.totalRetailValue)}',
                            icon: Icons.attach_money_rounded,
                            color: invColors.inStock,
                            onTap: () => widget.onJumpToInventory('all'),
                          ),
                      _MetricCard(
                        title: 'Low Stock',
                        value: '${s.lowStockCount}',
                        subtitle: 'At or below min',
                        icon: Icons.warning_amber_rounded,
                        color: invColors.lowStock,
                        backgroundColor: s.lowStockCount > 0
                            ? invColors.lowStockContainer
                            : null,
                        onTap: () => widget.onJumpToInventory('low'),
                      ),
                      _MetricCard(
                        title: 'Out of Stock',
                        value: '${s.outOfStockCount}',
                        subtitle: 'Needs restock',
                        icon: Icons.error_outline_rounded,
                        color: invColors.outOfStock,
                        backgroundColor: s.outOfStockCount > 0
                            ? invColors.outOfStockContainer
                            : null,
                        onTap: () => widget.onJumpToInventory('out'),
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 20),

              // Recent stock movements
              Text('Recent Stock Movements',
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              if (_recentMoves.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'No stock movements yet. Add your first product to start tracking stock.',
                        ),
                        const SizedBox(height: 12),
                        FilledButton.tonalIcon(
                          onPressed: () async {
                            final id = await Navigator.of(context).push<int>(
                              MaterialPageRoute(
                                  builder: (_) => const ProductFormScreen()),
                            );
                            if (id != null) await refresh();
                          },
                          icon: const Icon(Icons.add),
                          label: const Text('Add Product'),
                        ),
                      ],
                    ),
                  ),
                )
              else
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      for (var i = 0; i < _recentMoves.length; i++) ...[
                        if (i > 0) const Divider(height: 1),
                        ListTile(
                          leading: CircleAvatar(
                            backgroundColor: _recentMoves[i].delta >= 0
                                ? invColors.inStockContainer
                                : invColors.outOfStockContainer,
                            child: Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 4),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  '${_recentMoves[i].delta >= 0 ? '+' : ''}${_recentMoves[i].delta}',
                                  maxLines: 1,
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                    color: _recentMoves[i].delta >= 0
                                        ? invColors.inStock
                                        : invColors.outOfStock,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          title: Text(
                            _recentMoves[i].productName ??
                                'Product #${_recentMoves[i].productId}',
                          ),
                          subtitle: Text(
                            '${_recentMoves[i].type.label} • Now ${_recentMoves[i].resultingQuantity} • ${_timeFmt.format(_recentMoves[i].createdAt)}',
                          ),
                          onTap: () async {
                            await Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => ProductDetailScreen(
                                  productId: _recentMoves[i].productId,
                                ),
                              ),
                            );
                            await refresh();
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              const SizedBox(height: 20),

              // Recent scans
              Text('Recent Scans',
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              if (_recentScans.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'No scans recorded yet. Scan a barcode or product photo to look up stock.',
                        ),
                        const SizedBox(height: 12),
                        FilledButton.tonalIcon(
                          onPressed: () async {
                            await Navigator.of(context).push(
                              MaterialPageRoute(
                                  builder: (_) => const ScannerScreen()),
                            );
                            await refresh();
                          },
                          icon: const Icon(Icons.qr_code_scanner),
                          label: const Text('Open Scanner'),
                        ),
                      ],
                    ),
                  ),
                )
              else
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      for (var i = 0; i < _recentScans.length; i++) ...[
                        if (i > 0) const Divider(height: 1),
                        ListTile(
                          leading: Icon(
                            _recentScans[i].scanMode == 'barcode'
                                ? Icons.qr_code_scanner
                                : Icons.image_search_rounded,
                            color: _recentScans[i].matched
                                ? cs.primary
                                : invColors.outOfStock,
                          ),
                          title: Text(
                            _recentScans[i].productName ??
                                (_recentScans[i].matched
                                    ? 'Matched Item'
                                    : 'Unmatched Scan'),
                          ),
                          subtitle: Text(
                            '${_recentScans[i].rawValue} • ${_timeFmt.format(_recentScans[i].createdAt)}',
                          ),
                          onTap: _recentScans[i].productId == null
                              ? null
                              : () async {
                                  await Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => ProductDetailScreen(
                                        productId: _recentScans[i].productId!,
                                      ),
                                    ),
                                  );
                                  await refresh();
                                },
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
    );
  }
}

class _MetricCard extends StatelessWidget {
  final String title;
  final String value;
  final String subtitle;
  final IconData icon;
  final Color color;
  final Color? backgroundColor;
  final VoidCallback onTap;

  const _MetricCard({
    required this.title,
    required this.value,
    required this.subtitle,
    required this.icon,
    required this.color,
    this.backgroundColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      color: backgroundColor,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(icon, color: color, size: 20),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.labelMedium,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value,
                  maxLines: 1,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
              ),
              Text(
                subtitle,
                style: Theme.of(context).textTheme.bodySmall,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
