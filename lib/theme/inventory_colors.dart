import 'package:material_ui/material_ui.dart';

/// Semantic stock-status colors tuned for WCAG AA contrast in Light & Dark themes.
@immutable
class InventoryColors extends ThemeExtension<InventoryColors> {
  final Color inStock;
  final Color inStockContainer;
  final Color lowStock;
  final Color lowStockContainer;
  final Color outOfStock;
  final Color outOfStockContainer;

  const InventoryColors({
    required this.inStock,
    required this.inStockContainer,
    required this.lowStock,
    required this.lowStockContainer,
    required this.outOfStock,
    required this.outOfStockContainer,
  });

  static const light = InventoryColors(
    inStock: Color(0xFF146C2E),
    inStockContainer: Color(0xFFE6F4EA),
    lowStock: Color(0xFF9A4D00),
    lowStockContainer: Color(0xFFFEF3E0),
    outOfStock: Color(0xFFB3261E),
    outOfStockContainer: Color(0xFFFCE8E6),
  );

  static const dark = InventoryColors(
    inStock: Color(0xFF81C995),
    inStockContainer: Color(0xFF133822),
    lowStock: Color(0xFFFDD663),
    lowStockContainer: Color(0xFF3E2A06),
    outOfStock: Color(0xFFF2B8B5),
    outOfStockContainer: Color(0xFF4A1412),
  );

  static InventoryColors of(BuildContext context) {
    return Theme.of(context).extension<InventoryColors>() ??
        (Theme.of(context).brightness == Brightness.dark ? dark : light);
  }

  @override
  InventoryColors copyWith({
    Color? inStock,
    Color? inStockContainer,
    Color? lowStock,
    Color? lowStockContainer,
    Color? outOfStock,
    Color? outOfStockContainer,
  }) {
    return InventoryColors(
      inStock: inStock ?? this.inStock,
      inStockContainer: inStockContainer ?? this.inStockContainer,
      lowStock: lowStock ?? this.lowStock,
      lowStockContainer: lowStockContainer ?? this.lowStockContainer,
      outOfStock: outOfStock ?? this.outOfStock,
      outOfStockContainer: outOfStockContainer ?? this.outOfStockContainer,
    );
  }

  @override
  InventoryColors lerp(ThemeExtension<InventoryColors>? other, double t) {
    if (other is! InventoryColors) return this;
    return InventoryColors(
      inStock: Color.lerp(inStock, other.inStock, t)!,
      inStockContainer:
          Color.lerp(inStockContainer, other.inStockContainer, t)!,
      lowStock: Color.lerp(lowStock, other.lowStock, t)!,
      lowStockContainer:
          Color.lerp(lowStockContainer, other.lowStockContainer, t)!,
      outOfStock: Color.lerp(outOfStock, other.outOfStock, t)!,
      outOfStockContainer:
          Color.lerp(outOfStockContainer, other.outOfStockContainer, t)!,
    );
  }
}
