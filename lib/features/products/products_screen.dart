import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../../core/l10n/app_l10n.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/product_model.dart';
import '../../state/app_state.dart';
import 'add_product_sheet.dart';
import 'stock_edit_sheet.dart';

class ProductsScreen extends StatefulWidget {
  const ProductsScreen({super.key, required this.state});

  final AppState state;

  @override
  State<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends State<ProductsScreen> {
  final _searchCtrl = TextEditingController();
  String _stockFilter = 'all'; // all | in | low | out | visible | hidden
  final Set<int> _togglingVisibilityIds = {};

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _toggleProductVisibility(ProductModel product) async {
    if (_togglingVisibilityIds.contains(product.id)) return;
    HapticFeedback.selectionClick();
    setState(() => _togglingVisibilityIds.add(product.id));
    final target = !product.visible;
    try {
      final finalVisible =
          await widget.state.updateProductVisibility(product, target);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppL10n.t(
              finalVisible ? 'product_shown_toast' : 'product_hidden_toast',
            ),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: XfyColors.rose,
          content: Text('Erreur : $e'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _togglingVisibilityIds.remove(product.id));
      }
    }
  }

  List<ProductModel> _filtered(List<ProductModel> all) {
    final q = _searchCtrl.text.trim().toLowerCase();
    return all.where((p) {
      if (_stockFilter == 'in' && p.isOutOfStock) return false;
      if (_stockFilter == 'low' && !p.isLowStock) return false;
      if (_stockFilter == 'out' && !p.isOutOfStock) return false;
      if (_stockFilter == 'visible' && !p.visible) return false;
      if (_stockFilter == 'hidden' && p.visible) return false;
      if (q.isEmpty) return true;
      return p.nom.toLowerCase().contains(q) ||
          (p.sku ?? '').toLowerCase().contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final all = widget.state.products;
    final visible = _filtered(all);
    final outCount = all.where((p) => p.isOutOfStock).length;
    final lowCount = all.where((p) => p.isLowStock).length;
    final shownCount = all.where((p) => p.visible).length;
    final hiddenCount = all.where((p) => !p.visible).length;

    return Scaffold(
      backgroundColor: XfyColors.canvas,
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          children: [
            Flexible(
              child: Text(
                AppL10n.t('products_title'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: XfyColors.primarySoft,
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                '${visible.length}',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: XfyColors.primary,
                ),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: AppL10n.t('refresh'),
            onPressed: () => widget.state.refreshProducts(),
            icon: const Icon(Icons.refresh_rounded),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: XfyColors.primaryVibrant,
                foregroundColor: Colors.white,
                elevation: 0,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
                minimumSize: const Size(0, 36),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(11),
                ),
              ),
              onPressed: () {
                HapticFeedback.lightImpact();
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => AddProductScreen(state: widget.state),
                  ),
                );
              },
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(
                AppL10n.t('products_new'),
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            color: XfyColors.surface,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: AppL10n.t('products_search_hint'),
                prefixIcon: const Icon(
                  Icons.search_rounded,
                  size: 20,
                  color: XfyColors.inkSecondary,
                ),
                suffixIcon: _searchCtrl.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() {});
                        },
                      )
                    : null,
                fillColor: XfyColors.canvas,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
          Container(
            color: XfyColors.surface,
            padding: const EdgeInsets.only(bottom: 12),
            child: SizedBox(
              height: 34,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  _StockFilterChip(
                    label: AppL10n.t('products_all', {'n': '${all.length}'}),
                    selected: _stockFilter == 'all',
                    onTap: () => setState(() => _stockFilter = 'all'),
                  ),
                  _StockFilterChip(
                    label: AppL10n.t('products_in_stock'),
                    selected: _stockFilter == 'in',
                    color: XfyColors.emerald,
                    onTap: () => setState(() => _stockFilter = 'in'),
                  ),
                  _StockFilterChip(
                    label: AppL10n.t('products_low_stock', {'n': '$lowCount'}),
                    selected: _stockFilter == 'low',
                    color: XfyColors.amber,
                    onTap: () => setState(() => _stockFilter = 'low'),
                  ),
                  _StockFilterChip(
                    label: AppL10n.t('products_out_stock', {'n': '$outCount'}),
                    selected: _stockFilter == 'out',
                    color: XfyColors.rose,
                    onTap: () => setState(() => _stockFilter = 'out'),
                  ),
                  _StockFilterChip(
                    label: AppL10n.t(
                      'products_visible_filter',
                      {'n': '$shownCount'},
                    ),
                    selected: _stockFilter == 'visible',
                    color: XfyColors.teal,
                    onTap: () => setState(() => _stockFilter = 'visible'),
                  ),
                  _StockFilterChip(
                    label: AppL10n.t(
                      'products_hidden_filter',
                      {'n': '$hiddenCount'},
                    ),
                    selected: _stockFilter == 'hidden',
                    color: XfyColors.inkSecondary,
                    onTap: () => setState(() => _stockFilter = 'hidden'),
                  ),
                ],
              ),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: RefreshIndicator(
              color: XfyColors.primary,
              onRefresh: () => widget.state.refreshProducts(),
              child: widget.state.isProductsLoading && all.isEmpty
                  ? const Center(
                      child: CircularProgressIndicator(color: XfyColors.primary),
                    )
                  : widget.state.productsError != null && all.isEmpty
                      ? ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.all(28),
                          children: [
                            const SizedBox(height: 60),
                            const Icon(
                              Icons.wifi_off_rounded,
                              size: 48,
                              color: XfyColors.rose,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              AppL10n.t('products_load_error'),
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: XfyColors.ink,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              widget.state.productsError!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 13,
                                color: XfyColors.inkSecondary,
                              ),
                            ),
                            const SizedBox(height: 16),
                            Center(
                              child: FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(160, 44),
                                ),
                                onPressed: () => widget.state.refreshProducts(),
                                icon: const Icon(Icons.refresh_rounded, size: 18),
                                label: Text(AppL10n.t('retry')),
                              ),
                            ),
                          ],
                        )
                      : visible.isEmpty
                      ? ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: [
                            const SizedBox(height: 90),
                            const Icon(
                              Icons.inventory_2_outlined,
                              size: 48,
                              color: XfyColors.inkMuted,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              AppL10n.t('products_empty'),
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: XfyColors.ink,
                              ),
                            ),
                          ],
                        )
                      : ListView.separated(
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          physics: const AlwaysScrollableScrollPhysics(
                            parent: BouncingScrollPhysics(),
                          ),
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 92),
                          itemCount: visible.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 10),
                          itemBuilder: (context, index) {
                            final product = visible[index];
                            return _ProductCard(
                              product: product,
                              isTogglingVisibility:
                                  _togglingVisibilityIds.contains(product.id),
                              onToggleVisibility: () =>
                                  _toggleProductVisibility(product),
                              onTap: () {
                                HapticFeedback.selectionClick();
                                showModalBottomSheet(
                                  context: context,
                                  isScrollControlled: true,
                                  builder: (_) => StockEditSheet(
                                    state: widget.state,
                                    product: product,
                                  ),
                                );
                              },
                            );
                          },
                        ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StockFilterChip extends StatelessWidget {
  const _StockFilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.color,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final bg = color ?? XfyColors.primaryVibrant;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? bg : XfyColors.canvas,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: selected ? bg : XfyColors.border),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: selected ? Colors.white : XfyColors.inkSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _ProductCard extends StatelessWidget {
  const _ProductCard({
    required this.product,
    required this.onTap,
    required this.onToggleVisibility,
    this.isTogglingVisibility = false,
  });

  final ProductModel product;
  final VoidCallback onTap;
  final VoidCallback onToggleVisibility;
  final bool isTogglingVisibility;

  @override
  Widget build(BuildContext context) {
    final Color stockColor;
    final Color stockBg;
    final String stockLabel;

    if (product.isOutOfStock) {
      stockColor = XfyColors.rose;
      stockBg = XfyColors.roseSoft;
      stockLabel = AppL10n.t('stock_out');
    } else if (product.isLowStock) {
      stockColor = XfyColors.amber;
      stockBg = XfyColors.amberSoft;
      stockLabel = AppL10n.t('stock_in_count', {'n': '${product.totalStock}'});
    } else {
      stockColor = XfyColors.emerald;
      stockBg = XfyColors.emeraldSoft;
      stockLabel = AppL10n.t('stock_in_count', {'n': '${product.totalStock}'});
    }

    return RepaintBoundary(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: XfyColors.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: XfyColors.border),
          ),
          child: Row(
            children: [
              Opacity(
                opacity: product.visible ? 1.0 : 0.55,
                child: Container(
                  width: 66,
                  height: 66,
                  decoration: BoxDecoration(
                    color: XfyColors.canvas,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: XfyColors.border),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: product.resolvedImageUrl != null
                      ? Image.network(
                          product.resolvedImageUrl!,
                          fit: BoxFit.cover,
                          cacheWidth: 180,
                          cacheHeight: 180,
                          filterQuality: FilterQuality.low,
                          errorBuilder: (_, _, _) => const Icon(
                            Icons.image_outlined,
                            color: XfyColors.inkMuted,
                          ),
                        )
                      : const Icon(Icons.image_outlined,
                          color: XfyColors.inkMuted),
                ),
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    product.nom,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: XfyColors.ink,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Text(
                        XfyFormatters.formatTnd(product.price),
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: XfyColors.primary,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      if (product.compareAtPrice != null &&
                          product.compareAtPrice! > product.price) ...[
                        const SizedBox(width: 6),
                        Text(
                          XfyFormatters.formatTnd(product.compareAtPrice),
                          style: const TextStyle(
                            fontSize: 12,
                            color: XfyColors.inkMuted,
                            decoration: TextDecoration.lineThrough,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: stockBg,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          stockLabel,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: stockColor,
                          ),
                        ),
                      ),
                      GestureDetector(
                        onTap: isTogglingVisibility ? null : onToggleVisibility,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: product.visible
                                ? XfyColors.emeraldSoft
                                : const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(99),
                            border: Border.all(
                              color: product.visible
                                  ? XfyColors.emerald.withValues(alpha: 0.35)
                                  : XfyColors.border,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (isTogglingVisibility)
                                SizedBox(
                                  width: 10,
                                  height: 10,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 1.6,
                                    color: product.visible
                                        ? XfyColors.emerald
                                        : XfyColors.inkSecondary,
                                  ),
                                )
                              else
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: product.visible
                                        ? XfyColors.emerald
                                        : XfyColors.inkMuted,
                                  ),
                                ),
                              const SizedBox(width: 4),
                              Text(
                                AppL10n.t(
                                  product.visible
                                      ? 'product_visible'
                                      : 'product_hidden',
                                ),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: product.visible
                                      ? XfyColors.emerald
                                      : XfyColors.inkSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (product.variants.isNotEmpty)
                        Text(
                          '${product.variants.length} variantes',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: XfyColors.inkSecondary,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.tune_rounded,
              size: 20,
              color: XfyColors.inkMuted,
            ),
          ],
        ),
      ),
      ),
    );
  }
}
