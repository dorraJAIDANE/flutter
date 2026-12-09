import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/product_model.dart';
import '../../state/app_state.dart';
import '../widgets/xfy_image.dart';

/// Ligne produit sélectionnée dans une commande (création ou modification).
class OrderProductLineItem {
  OrderProductLineItem({
    required this.name,
    required this.quantity,
    required this.unitPrice,
    this.imageUrl,
  });

  String name;
  int quantity;
  double unitPrice;
  String? imageUrl;

  double get lineTotal => unitPrice * quantity;

  OrderProductLineItem copy() => OrderProductLineItem(
        name: name,
        quantity: quantity,
        unitPrice: unitPrice,
        imageUrl: imageUrl,
      );
}

/// Ouvre la liste déroulante multi-produits (avec photos, recherche, variantes
/// et quantités +/-) permettant de sélectionner un ou plusieurs produits
/// pour la même commande en une seule fois.
Future<List<OrderProductLineItem>?> showOrderProductsMultiPickerSheet({
  required BuildContext context,
  required AppState state,
  required List<OrderProductLineItem> initialItems,
  String title = 'Sélectionner les produits',
}) {
  return showModalBottomSheet<List<OrderProductLineItem>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: XfyColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => _OrderProductsMultiPickerSheet(
      state: state,
      initialItems: initialItems,
      title: title,
    ),
  );
}

class _OrderProductsMultiPickerSheet extends StatefulWidget {
  const _OrderProductsMultiPickerSheet({
    required this.state,
    required this.initialItems,
    required this.title,
  });

  final AppState state;
  final List<OrderProductLineItem> initialItems;
  final String title;

  @override
  State<_OrderProductsMultiPickerSheet> createState() =>
      _OrderProductsMultiPickerSheetState();
}

class _OrderProductsMultiPickerSheetState
    extends State<_OrderProductsMultiPickerSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  late List<OrderProductLineItem> _selected;
  ProductModel? _variantStepProduct;
  bool _loadingCatalog = false;

  @override
  void initState() {
    super.initState();
    _selected = widget.initialItems.map((e) => e.copy()).toList();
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

  int _findSelectedIndex(String name) {
    final norm = XfyFormatters.stripAccents(name.trim());
    return _selected.indexWhere(
      (item) => XfyFormatters.stripAccents(item.name.trim()) == norm,
    );
  }

  int _selectedVariantUnitsFor(ProductModel product) {
    final prefix = XfyFormatters.stripAccents('${product.nom.trim()} (');
    final exactName = XfyFormatters.stripAccents(product.nom.trim());
    int total = 0;
    for (final item in _selected) {
      final norm = XfyFormatters.stripAccents(item.name.trim());
      if (norm == exactName || norm.startsWith(prefix)) {
        total += item.quantity;
      }
    }
    return total;
  }

  void _addOrIncrement({
    required String name,
    required double unitPrice,
    String? imageUrl,
  }) {
    HapticFeedback.selectionClick();
    setState(() {
      final idx = _findSelectedIndex(name);
      if (idx >= 0) {
        _selected[idx].quantity++;
        _selected[idx].imageUrl ??= imageUrl;
        if (_selected[idx].unitPrice <= 0 && unitPrice > 0) {
          _selected[idx].unitPrice = unitPrice;
        }
      } else {
        _selected.add(
          OrderProductLineItem(
            name: name,
            quantity: 1,
            unitPrice: unitPrice,
            imageUrl: imageUrl,
          ),
        );
      }
    });
  }

  void _decrementOrRemove(String name) {
    HapticFeedback.selectionClick();
    setState(() {
      final idx = _findSelectedIndex(name);
      if (idx < 0) return;
      if (_selected[idx].quantity > 1) {
        _selected[idx].quantity--;
      } else {
        _selected.removeAt(idx);
      }
    });
  }

  void _removeAt(int idx) {
    HapticFeedback.selectionClick();
    setState(() {
      if (idx >= 0 && idx < _selected.length) {
        _selected.removeAt(idx);
      }
    });
  }

  int get _totalUnits => _selected.fold<int>(0, (acc, e) => acc + e.quantity);
  double get _subTotal =>
      _selected.fold<double>(0, (acc, e) => acc + e.lineTotal);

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
      initialChildSize: 0.85,
      minChildSize: 0.55,
      maxChildSize: 0.96,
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
                                ? 'Choisir variante(s)'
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
                                : 'Appuyez sur + pour ajouter un ou plusieurs produits',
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
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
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
              if (_selected.isNotEmpty) ...[
                SizedBox(
                  height: 44,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: _selected.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (_, idx) {
                      final item = _selected[idx];
                      final thumb = item.imageUrl ??
                          widget.state.resolveCatalogProductImage(item.name);
                      return Container(
                        padding: const EdgeInsets.fromLTRB(6, 4, 4, 4),
                        decoration: BoxDecoration(
                          color: XfyColors.primarySoft,
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(
                            color: XfyColors.primaryVibrant
                                .withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ClipOval(
                              child: SizedBox(
                                width: 26,
                                height: 26,
                                child: XfySmartImage(
                                  source: thumb,
                                  width: 26,
                                  height: 26,
                                  fit: BoxFit.cover,
                                  placeholderIcon: Icons.inventory_2_outlined,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 140),
                              child: Text(
                                '${item.name} ×${item.quantity}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: XfyColors.primaryDark,
                                ),
                              ),
                            ),
                            const SizedBox(width: 2),
                            InkWell(
                              borderRadius: BorderRadius.circular(99),
                              onTap: () => _removeAt(idx),
                              child: const Padding(
                                padding: EdgeInsets.all(3),
                                child: Icon(
                                  Icons.close_rounded,
                                  size: 15,
                                  color: XfyColors.primaryDark,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 8),
              ],
              const Divider(height: 1),
              Expanded(
                child: variantProd != null
                    ? _buildVariantsList(variantProd, scrollCtrl)
                    : _buildProductsList(filtered, scrollCtrl),
              ),
              const Divider(height: 1),
              Container(
                color: XfyColors.surface,
                padding: EdgeInsets.fromLTRB(
                  16,
                  10,
                  16,
                  MediaQuery.of(context).viewInsets.bottom + 12,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _selected.isEmpty
                                ? 'Aucun produit sélectionné'
                                : '${_selected.length} produit(s) • $_totalUnits art.',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: XfyColors.ink,
                            ),
                          ),
                          if (_subTotal > 0)
                            Text(
                              'Sous-total : ${XfyFormatters.formatTnd(_subTotal)}',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: XfyColors.primaryVibrant,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: XfyColors.primaryVibrant,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(126, 46),
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                      ),
                      onPressed: _selected.isEmpty
                          ? null
                          : () {
                              HapticFeedback.mediumImpact();
                              Navigator.pop(context, _selected);
                            },
                      icon: const Icon(Icons.check_rounded, size: 19),
                      label: Text(
                        _selected.isEmpty
                            ? 'Valider'
                            : 'Valider (${_selected.length})',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                ),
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
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      itemCount: filtered.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final product = filtered[i];
        final hasVariants = product.variants.isNotEmpty;
        final exactIdx = hasVariants ? -1 : _findSelectedIndex(product.nom);
        final selectedQty = hasVariants
            ? _selectedVariantUnitsFor(product)
            : (exactIdx >= 0 ? _selected[exactIdx].quantity : 0);
        final isSelected = selectedQty > 0;
        final outOfStock = product.isOutOfStock;

        return Material(
          color: isSelected
              ? XfyColors.primarySoft.withValues(alpha: 0.52)
              : XfyColors.surface,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () {
              if (hasVariants) {
                FocusScope.of(context).unfocus();
                HapticFeedback.selectionClick();
                setState(() => _variantStepProduct = product);
              } else {
                _addOrIncrement(
                  name: product.nom,
                  unitPrice: product.price,
                  imageUrl: product.resolvedImageUrl,
                );
              }
            },
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color:
                      isSelected ? XfyColors.primaryVibrant : XfyColors.border,
                  width: isSelected ? 1.5 : 1,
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
                  const SizedBox(width: 11),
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
                                fontSize: 12.5,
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
                            if (hasVariants)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? XfyColors.primaryVibrant
                                      : XfyColors.primarySoft,
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Text(
                                  isSelected
                                      ? '$selectedQty choisi(s) • Variantes'
                                      : '${product.variants.length} variante(s)',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: isSelected
                                        ? Colors.white
                                        : XfyColors.primaryDark,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (hasVariants)
                    const Icon(
                      Icons.chevron_right_rounded,
                      color: XfyColors.inkSecondary,
                    )
                  else if (isSelected)
                    _buildInlineStepper(
                      qty: selectedQty,
                      onMinus: () => _decrementOrRemove(product.nom),
                      onPlus: () => _addOrIncrement(
                        name: product.nom,
                        unitPrice: product.price,
                        imageUrl: product.resolvedImageUrl,
                      ),
                    )
                  else
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: XfyColors.primarySoft,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.add_rounded,
                            size: 16,
                            color: XfyColors.primaryVibrant,
                          ),
                          SizedBox(width: 2),
                          Text(
                            'Ajouter',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: XfyColors.primaryVibrant,
                            ),
                          ),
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

  Widget _buildVariantsList(
    ProductModel product,
    ScrollController scrollCtrl,
  ) {
    return ListView.separated(
      controller: scrollCtrl,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      itemCount: product.variants.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final v = product.variants[i];
        final vPrice = v.price > 0 ? v.price : product.price;
        final vImg = v.resolvedImageUrl ?? product.resolvedImageUrl;
        final fullName = '${product.nom} (${v.label})';
        final idx = _findSelectedIndex(fullName);
        final qty = idx >= 0 ? _selected[idx].quantity : 0;
        final isSelected = qty > 0;
        final outOfStock = v.stock <= 0;

        return Material(
          color: isSelected
              ? XfyColors.primarySoft.withValues(alpha: 0.52)
              : XfyColors.surface,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => _addOrIncrement(
              name: fullName,
              unitPrice: vPrice,
              imageUrl: vImg,
            ),
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color:
                      isSelected ? XfyColors.primaryVibrant : XfyColors.border,
                  width: isSelected ? 1.5 : 1,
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
                  const SizedBox(width: 11),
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
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              XfyFormatters.formatTnd(vPrice),
                              style: const TextStyle(
                                fontSize: 12.5,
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
                  const SizedBox(width: 6),
                  if (isSelected)
                    _buildInlineStepper(
                      qty: qty,
                      onMinus: () => _decrementOrRemove(fullName),
                      onPlus: () => _addOrIncrement(
                        name: fullName,
                        unitPrice: vPrice,
                        imageUrl: vImg,
                      ),
                    )
                  else
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: XfyColors.primarySoft,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.add_rounded,
                            size: 16,
                            color: XfyColors.primaryVibrant,
                          ),
                          SizedBox(width: 2),
                          Text(
                            'Ajouter',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: XfyColors.primaryVibrant,
                            ),
                          ),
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

  Widget _buildInlineStepper({
    required int qty,
    required VoidCallback onMinus,
    required VoidCallback onPlus,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: XfyColors.surface,
        borderRadius: BorderRadius.circular(99),
        border: Border.all(
          color: XfyColors.primaryVibrant.withValues(alpha: 0.4),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(99),
            onTap: onMinus,
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Icon(
                qty == 1 ? Icons.delete_outline_rounded : Icons.remove_rounded,
                size: 16,
                color: qty == 1 ? XfyColors.rose : XfyColors.ink,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(
              '$qty',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: XfyColors.ink,
              ),
            ),
          ),
          InkWell(
            borderRadius: BorderRadius.circular(99),
            onTap: onPlus,
            child: const Padding(
              padding: EdgeInsets.all(6),
              child: Icon(
                Icons.add_rounded,
                size: 16,
                color: XfyColors.primaryVibrant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
