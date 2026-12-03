import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/product_model.dart';
import '../../state/app_state.dart';
import '../widgets/xfy_image.dart';

/// Résultat renvoyé lorsqu'un produit (et éventuellement une variante)
/// est sélectionné depuis la liste déroulante des produits avec photos.
class OrderProductSelection {
  const OrderProductSelection({
    required this.name,
    required this.unitPrice,
    required this.product,
    this.variant,
    this.imageUrl,
  });

  final String name;
  final double unitPrice;
  final ProductModel product;
  final ProductVariantModel? variant;
  final String? imageUrl;
}

/// Ouvre la liste déroulante (avec recherche + photos des produits + variantes)
/// pour choisir un produit du catalogue de la boutique.
Future<OrderProductSelection?> showOrderProductPickerSheet({
  required BuildContext context,
  required AppState state,
  String? currentProductName,
  String title = 'Choisir un produit',
}) {
  return showModalBottomSheet<OrderProductSelection>(
    context: context,
    isScrollControlled: true,
    backgroundColor: XfyColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => _OrderProductPickerSheet(
      state: state,
      currentProductName: currentProductName,
      title: title,
    ),
  );
}

class _OrderProductPickerSheet extends StatefulWidget {
  const _OrderProductPickerSheet({
    required this.state,
    required this.title,
    this.currentProductName,
  });

  final AppState state;
  final String title;
  final String? currentProductName;

  @override
  State<_OrderProductPickerSheet> createState() =>
      _OrderProductPickerSheetState();
}

class _OrderProductPickerSheetState extends State<_OrderProductPickerSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  ProductModel? _variantStepProduct;
  bool _loadingCatalog = false;

  @override
  void initState() {
    super.initState();
    if (widget.state.products.isEmpty) {
      _reloadCatalog();
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _reloadCatalog() async {
    if (_loadingCatalog) return;
    setState(() => _loadingCatalog = true);
    try {
      await widget.state.refreshProducts(silent: true);
    } finally {
      if (mounted) setState(() => _loadingCatalog = false);
    }
  }

  bool _isCurrentlySelected(ProductModel p) {
    final cur = widget.currentProductName?.trim();
    if (cur == null || cur.isEmpty) return false;
    final normCur = XfyFormatters.stripAccents(cur);
    final normName = XfyFormatters.stripAccents(p.nom.trim());
    if (normName.isEmpty) return false;
    return normCur == normName || normCur.startsWith('$normName (');
  }

  bool _isVariantSelected(ProductModel p, ProductVariantModel v) {
    final cur = widget.currentProductName?.trim();
    if (cur == null || cur.isEmpty) return false;
    final normCur = XfyFormatters.stripAccents(cur);
    final expected = XfyFormatters.stripAccents('${p.nom} (${v.label})');
    return normCur == expected;
  }

  void _onTapProduct(ProductModel product) {
    HapticFeedback.selectionClick();
    if (product.variants.isNotEmpty) {
      FocusScope.of(context).unfocus();
      setState(() => _variantStepProduct = product);
      return;
    }
    Navigator.pop(
      context,
      OrderProductSelection(
        name: product.nom,
        unitPrice: product.price,
        product: product,
        imageUrl: product.resolvedImageUrl,
      ),
    );
  }

  void _onTapVariant(ProductModel product, ProductVariantModel variant) {
    HapticFeedback.selectionClick();
    final price = variant.price > 0 ? variant.price : product.price;
    Navigator.pop(
      context,
      OrderProductSelection(
        name: '${product.nom} (${variant.label})',
        unitPrice: price,
        product: product,
        variant: variant,
        imageUrl: variant.resolvedImageUrl ?? product.resolvedImageUrl,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final products = widget.state.products;
    final q = XfyFormatters.stripAccents(_searchCtrl.text.trim());
    final filtered = q.isEmpty
        ? products
        : products.where((p) {
            final nameNorm = XfyFormatters.stripAccents(p.nom);
            final skuNorm = XfyFormatters.stripAccents(p.sku ?? '');
            return nameNorm.contains(q) || skuNorm.contains(q);
          }).toList();

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      minChildSize: 0.48,
      maxChildSize: 0.94,
      builder: (context, scrollCtrl) {
        final variantProd = _variantStepProduct;
        return SafeArea(
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: XfyColors.border,
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 10, 8),
                child: Row(
                  children: [
                    if (variantProd != null)
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: () =>
                            setState(() => _variantStepProduct = null),
                        icon: const Icon(Icons.arrow_back_rounded),
                        tooltip: 'Retour aux produits',
                      )
                    else
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: XfyColors.primarySoft,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.inventory_2_rounded,
                          color: XfyColors.primaryVibrant,
                          size: 19,
                        ),
                      ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            variantProd != null
                                ? 'Choisir une variante'
                                : widget.title,
                            style: const TextStyle(
                              fontSize: 16.5,
                              fontWeight: FontWeight.w800,
                              color: XfyColors.ink,
                            ),
                          ),
                          Text(
                            variantProd != null
                                ? variantProd.nom
                                : '${filtered.length} produit(s) disponible(s)',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: XfyColors.inkSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              if (variantProd == null) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      hintText: 'Rechercher un produit ou SKU...',
                      prefixIcon: const Icon(Icons.search_rounded, size: 20),
                      isDense: true,
                      suffixIcon: _searchCtrl.text.isNotEmpty
                          ? IconButton(
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() {});
                              },
                              icon: const Icon(Icons.close_rounded, size: 18),
                            )
                          : null,
                    ),
                  ),
                ),
              ],
              const Divider(height: 1),
              Expanded(
                child: variantProd != null
                    ? _buildVariantsList(variantProd, scrollCtrl)
                    : _buildProductsList(filtered, scrollCtrl),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildProductsList(
    List<ProductModel> filtered,
    ScrollController scrollCtrl,
  ) {
    if (_loadingCatalog && widget.state.products.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(strokeWidth: 2.5),
              SizedBox(height: 12),
              Text(
                'Chargement des produits...',
                style: TextStyle(color: XfyColors.inkSecondary),
              ),
            ],
          ),
        ),
      );
    }

    if (widget.state.products.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.inventory_2_outlined,
                size: 44,
                color: XfyColors.inkMuted,
              ),
              const SizedBox(height: 10),
              const Text(
                'Aucun produit dans le catalogue.',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: XfyColors.ink,
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _reloadCatalog,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Actualiser'),
              ),
            ],
          ),
        ),
      );
    }

    if (filtered.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Aucun produit trouvé pour « ${_searchCtrl.text.trim()} »',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: XfyColors.inkSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );
    }

    return ListView.separated(
      controller: scrollCtrl,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      itemCount: filtered.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final product = filtered[i];
        final selected = _isCurrentlySelected(product);
        final outOfStock = product.isOutOfStock;

        return Material(
          color: selected
              ? XfyColors.primarySoft.withValues(alpha: 0.55)
              : XfyColors.surface,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => _onTapProduct(product),
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: selected ? XfyColors.primaryVibrant : XfyColors.border,
                  width: selected ? 1.5 : 1,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: XfyColors.canvas,
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: XfyColors.border),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: XfySmartImage(
                      source: product.resolvedImageUrl,
                      width: 52,
                      height: 52,
                      fit: BoxFit.cover,
                      placeholderIcon: Icons.inventory_2_outlined,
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
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: XfyColors.ink,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              XfyFormatters.formatTnd(product.price),
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: XfyColors.primaryVibrant,
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: outOfStock
                                    ? XfyColors.roseSoft
                                    : XfyColors.emeraldSoft,
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: Text(
                                outOfStock
                                    ? 'Rupture'
                                    : 'Stock : ${product.totalStock}',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: outOfStock
                                      ? XfyColors.rose
                                      : XfyColors.emerald,
                                ),
                              ),
                            ),
                            if (product.variants.isNotEmpty)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: XfyColors.primarySoft,
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Text(
                                  '${product.variants.length} variante(s)',
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: XfyColors.primaryDark,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (product.variants.isNotEmpty)
                    const Icon(
                      Icons.chevron_right_rounded,
                      color: XfyColors.inkSecondary,
                    )
                  else if (selected)
                    const Icon(
                      Icons.check_circle_rounded,
                      color: XfyColors.primaryVibrant,
                      size: 22,
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildVariantsList(
    ProductModel product,
    ScrollController scrollCtrl,
  ) {
    return ListView.separated(
      controller: scrollCtrl,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
      itemCount: product.variants.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final v = product.variants[i];
        final vPrice = v.price > 0 ? v.price : product.price;
        final vImg = v.resolvedImageUrl ?? product.resolvedImageUrl;
        final selected = _isVariantSelected(product, v);
        final outOfStock = v.stock <= 0;

        return Material(
          color: selected
              ? XfyColors.primarySoft.withValues(alpha: 0.55)
              : XfyColors.surface,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => _onTapVariant(product, v),
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: selected ? XfyColors.primaryVibrant : XfyColors.border,
                  width: selected ? 1.5 : 1,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: XfyColors.canvas,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: XfyColors.border),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: XfySmartImage(
                      source: vImg,
                      width: 48,
                      height: 48,
                      fit: BoxFit.cover,
                      placeholderIcon: Icons.style_outlined,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          v.label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: XfyColors.ink,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            Text(
                              XfyFormatters.formatTnd(vPrice),
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: XfyColors.primaryVibrant,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: outOfStock
                                    ? XfyColors.roseSoft
                                    : XfyColors.emeraldSoft,
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: Text(
                                outOfStock ? 'Rupture' : 'Stock : ${v.stock}',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: outOfStock
                                      ? XfyColors.rose
                                      : XfyColors.emerald,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (selected)
                    const Icon(
                      Icons.check_circle_rounded,
                      color: XfyColors.primaryVibrant,
                      size: 22,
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
