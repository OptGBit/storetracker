import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../data/app_database.dart';
import '../models/models.dart';
import 'product_detail_screen.dart';
import 'product_form_screen.dart';

class DashboardScreen extends StatefulWidget {
  final void Function(String stockFilter) onJumpToInventory;

  const DashboardScreen({super.key, required this.onJumpToInventory});

  @override
  State<DashboardScreen> createState() => DashboardScreenState();
}

class DashboardScreenState extends State<DashboardScreen> {
  final _currency = NumberFormat.compactSimpleCurrency();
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
        _error = 'Failed to load dashboard: $e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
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

    return RefreshIndicator(
      onRefresh: refresh,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: [
          // Offline badge + Quick Add button
          Row(
            children: [
              Chip(
                avatar: Icon(Icons.offline_pin, size: 18, color: cs.primary),
                label: const Text('100% Offline Local DB'),
              ),
              const Spacer(),
              FilledButton.tonalIcon(
                onPressed: () async {
                  final id = await Navigator.of(context).push<int>(
                    MaterialPageRoute(
                        builder: (_) => const ProductFormScreen()),
                  );
                  if (id != null) await refresh();
                },
                icon: const Icon(Icons.add),
                label: const Text('Add Item'),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // 2x2 Summary Cards
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 1.45,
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
                value: _currency.format(s.totalCostValue),
                subtitle: 'Retail ${_currency.format(s.totalRetailValue)}',
                icon: Icons.attach_money_rounded,
                color: Colors.teal,
                onTap: () => widget.onJumpToInventory('all'),
              ),
              _MetricCard(
                title: 'Low Stock',
                value: '${s.lowStockCount}',
                subtitle: 'At or below min',
                icon: Icons.warning_amber_rounded,
                color: Colors.orange.shade700,
                onTap: () => widget.onJumpToInventory('low'),
              ),
              _MetricCard(
                title: 'Out of Stock',
                value: '${s.outOfStockCount}',
                subtitle: 'Needs restock',
                icon: Icons.error_outline_rounded,
                color: cs.error,
                onTap: () => widget.onJumpToInventory('out'),
              ),
            ],
          ),
          const SizedBox(height: 20),

          // Recent stock movements
          Text('Recent Stock Movements',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (_recentMoves.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                    'No stock movements yet. Scan or add a product to start.'),
              ),
            )
          else
            for (final tx in _recentMoves)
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
                  title: Text(tx.productName ?? 'Product #${tx.productId}'),
                  subtitle: Text(
                    '${tx.type.label} • Now ${tx.resultingQuantity} • ${_timeFmt.format(tx.createdAt)}',
                  ),
                  onTap: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) =>
                            ProductDetailScreen(productId: tx.productId),
                      ),
                    );
                    await refresh();
                  },
                ),
              ),
          const SizedBox(height: 20),

          // Recent scans
          Text('Recent Scans', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (_recentScans.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child:
                    Text('No scans recorded yet. Tap the Scan button below.'),
              ),
            )
          else
            for (final scan in _recentScans)
              Card(
                child: ListTile(
                  leading: Icon(
                    scan.scanMode == 'barcode'
                        ? Icons.qr_code_scanner
                        : Icons.image_search_rounded,
                    color: scan.matched ? cs.primary : cs.error,
                  ),
                  title: Text(
                    scan.productName ??
                        (scan.matched ? 'Matched Item' : 'Unmatched Scan'),
                  ),
                  subtitle: Text(
                    '${scan.rawValue} • ${_timeFmt.format(scan.createdAt)}',
                  ),
                  onTap: scan.productId == null
                      ? null
                      : () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => ProductDetailScreen(
                                  productId: scan.productId!),
                            ),
                          );
                          await refresh();
                        },
                ),
              ),
        ],
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  final String title;
  final String value;
  final String subtitle;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _MetricCard({
    required this.title,
    required this.value,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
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
                  style: Theme.of(context)
                      .textTheme
                      .headlineSmall
                      ?.copyWith(fontWeight: FontWeight.bold),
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
