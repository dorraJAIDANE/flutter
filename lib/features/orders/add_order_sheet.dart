import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/product_model.dart';
import '../../state/app_state.dart';
import '../widgets/xfy_image.dart';
import 'product_picker_sheet.dart';

/// Tiroir complet d'ajout de commande multi-produits — 100 % aligné sur le Web XFY :
/// • Catalogue avec recherche + choix de variantes + quantités +/- + plusieurs produits
/// • Total automatique (sous-total + frais de livraison boutique) ou total manuel
/// • Gouvernorat -> Ville -> Zone officiels Tunisie (`/commande/divisions`, `/subdivisions`, `/zones`)
/// • Téléphone 1 & 2, Adresse, Commentaire, Date cible et option Échange
class AddOrderSheet extends StatefulWidget {
  const AddOrderSheet({
    super.key,
    required this.state,
    this.initialTargetDate,
  });

  final AppState state;
  final DateTime? initialTargetDate;

  @override
  State<AddOrderSheet> createState() => _AddOrderSheetState();
}

class _AddOrderSheetState extends State<AddOrderSheet> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _phone2Ctrl = TextEditingController();
  final _totalCtrl = TextEditingController();
  final _villeTextCtrl = TextEditingController();
  final _zoneTextCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _commentCtrl = TextEditingController();

  final _addressFocus = FocusNode();
  final _commentFocus = FocusNode();
  final _addressFieldKey = GlobalKey();
  final _commentFieldKey = GlobalKey();

  final List<OrderProductLineItem> _items = [];
  bool _loadingProducts = false;
  List<String> _divisions = const [];
  List<String> _cities = const [];
  List<String> _zones = const [];
  String? _selectedGov;
  String? _selectedVille;
  String? _selectedZone;
  bool _loadingDivisions = true;
  bool _loadingCities = false;
  bool _loadingZones = false;

  bool _manualTotal = false;
  bool _saving = false;
  double _totalOfferSavings = 0;
  bool _offerFreeShipping = false;

  @override
  void initState() {
    super.initState();
    _addressFocus.addListener(() => _ensureFieldVisible(_addressFieldKey));
    _commentFocus.addListener(() => _ensureFieldVisible(_commentFieldKey));
    _loadDivisions();
    if (widget.state.products.isEmpty) {
      _ensureProductsLoaded();
    }
  }

  void _ensureFieldVisible(GlobalKey fieldKey) {
    Future<void>.delayed(const Duration(milliseconds: 280), () {
      final ctx = fieldKey.currentContext;
      if (mounted && ctx != null && ctx.mounted) {
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.35,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _ensureProductsLoaded() async {
    setState(() => _loadingProducts = true);
    try {
      await widget.state.refreshProducts(silent: true);
    } finally {
      if (mounted) {
        setState(() {
          _loadingProducts = false;
          if (_items.isNotEmpty) _recalculateTotal();
        });
      }
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _phone2Ctrl.dispose();
    _totalCtrl.dispose();
    _villeTextCtrl.dispose();
    _zoneTextCtrl.dispose();
    _addressCtrl.dispose();
    _commentCtrl.dispose();
    _addressFocus.dispose();
    _commentFocus.dispose();
    super.dispose();
  }

  Future<void> _loadDivisions() async {
    final divs = await widget.state.api.getDivisions();
    if (!mounted) return;
    setState(() {
      _divisions = divs;
      _loadingDivisions = false;
      if (_divisions.isNotEmpty) {
        _selectedGov = _divisions.first;
      }
    });
    if (_selectedGov != null) {
      await _onGovChanged(_selectedGov);
    }
  }

  Future<void> _onGovChanged(String? gov) async {
    setState(() {
      _selectedGov = gov;
      _selectedVille = null;
      _selectedZone = null;
      _cities = const [];
      _zones = const [];
      _villeTextCtrl.clear();
      _zoneTextCtrl.clear();
    });
    if (gov == null || gov.isEmpty) return;
    setState(() => _loadingCities = true);
    final cities = await widget.state.api.getCities(gov);
    if (!mounted) return;
    setState(() {
      _cities = cities;
      _loadingCities = false;
      if (_cities.isNotEmpty) {
        _selectedVille = _cities.first;
        _villeTextCtrl.text = _cities.first;
      }
    });
    if (_selectedVille != null) {
      await _onVilleChanged(_selectedVille);
    }
  }

  Future<void> _onVilleChanged(String? ville) async {
    setState(() {
      _selectedVille = ville;
      _selectedZone = null;
      _zones = const [];
      _zoneTextCtrl.clear();
      if (ville != null) _villeTextCtrl.text = ville;
    });
    if (_selectedGov == null || ville == null || ville.isEmpty) return;
    setState(() => _loadingZones = true);
    final zones = await widget.state.api.getLocalities(_selectedGov!, ville);
    if (!mounted) return;
    setState(() {
      _zones = zones;
      _loadingZones = false;
      if (_zones.isNotEmpty) {
        _selectedZone = _zones.first;
        _zoneTextCtrl.text = _zones.first;
      }
    });
  }

  int _groupQuantityForProduct(int productId) {
    int sum = 0;
    for (final it in _items) {
      final prod =
          OrderBundlePricingHelper.resolveProduct(it, widget.state.products);
      if (prod?.id == productId) sum += it.quantity;
    }
    return sum;
  }

  void _applyBundleTierToLine(
    OrderProductLineItem item,
    ProductModel product,
    ProductBundleOfferModel bundle,
  ) {
    final targetTotal = bundle.totalUnits;
    final otherQty = _groupQuantityForProduct(product.id) - item.quantity;
    final neededQty = (targetTotal - otherQty).clamp(1, 999);
    setState(() {
      item.quantity = neededQty;
      _manualTotal = false;
      _recalculateTotal();
    });
  }

  double _defaultShippingFeeForItems() {
    if (_items.isEmpty) return 0;
    if (_offerFreeShipping) return 0;
    bool allFreeShipping = true;
    for (final item in _items) {
      final prod =
          OrderBundlePricingHelper.resolveProduct(item, widget.state.products);
      if (prod == null || !prod.livraisonGratuite) {
        allFreeShipping = false;
        break;
      }
    }
    if (allFreeShipping) return 0;
    return widget.state.storeSettings?.fraisLivraison ?? 7.0;
  }

  void _recalculateTotal() {
    final pricing = OrderBundlePricingHelper.applyBundleOffers(
      _items,
      widget.state.products,
    );
    _totalOfferSavings = pricing.totalSavings;
    _offerFreeShipping = pricing.freeShippingFromOffers;
    if (_manualTotal) return;
    final sub = pricing.subtotal;
    final fee = (pricing.freeShippingFromOffers || pricing.allProductsFreeShipping)
        ? 0.0
        : (widget.state.storeSettings?.fraisLivraison ?? 7.0);
    final total = sub + (sub > 0 ? fee : 0);
    _totalCtrl.text = total > 0 ? total.toStringAsFixed(2) : '';
  }

  Future<void> _openProductsMultiPicker() async {
    FocusScope.of(context).unfocus();
    HapticFeedback.selectionClick();
    final updated = await showOrderProductsMultiPickerSheet(
      context: context,
      state: widget.state,
      initialItems: _items,
      title: 'Produits de la commande',
    );
    if (updated == null || !mounted) return;
    setState(() {
      _items
        ..clear()
        ..addAll(updated);
      _manualTotal = false;
      _recalculateTotal();
    });
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    if (_items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: XfyColors.amber,
          content: Text('Ajoutez au moins un produit à la commande.'),
        ),
      );
      return;
    }

    setState(() => _saving = true);
    HapticFeedback.mediumImpact();

    try {
      final total =
          double.tryParse(_totalCtrl.text.trim().replaceAll(',', '.')) ??
              _items.fold<double>(0, (acc, e) => acc + e.lineTotal);
      final fee = _defaultShippingFeeForItems();
      final primaryImage = _items.first.imageUrl ??
          widget.state.resolveCatalogProductImage(_items.first.name);

      await widget.state.createFullOrder(
        clientName: _nameCtrl.text,
        phone: _phoneCtrl.text,
        phone2: _phone2Ctrl.text,
        items: _items
            .map((e) => (name: e.name, quantity: e.quantity, unitPrice: e.unitPrice))
            .toList(),
        total: total,
        fraisLivraison: fee,
        manualTotal: _manualTotal,
        gouvernorat: _selectedGov ?? 'Tunis',
        ville: _selectedVille ?? _villeTextCtrl.text.trim(),
        zone: _selectedZone ?? _zoneTextCtrl.text.trim(),
        adresse: _addressCtrl.text,
        commentaire: _commentCtrl.text,
        imageUrl: primaryImage,
        exchange: false,
        targetDate: widget.initialTargetDate,
      );
      if (!mounted) return;
      Navigator.pop(context, true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: XfyColors.emerald,
          content: Text('Nouvelle commande ajoutée !'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: XfyColors.rose, content: Text('Erreur : $e')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return AnimatedPadding(
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: bottomInset),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: bottomInset > 0 ? 0.96 : 0.92,
        minChildSize: 0.60,
        maxChildSize: 0.97,
        builder: (context, scrollCtrl) {
          return SafeArea(
            top: false,
            bottom: bottomInset == 0,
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
                  padding: const EdgeInsets.fromLTRB(20, 10, 10, 8),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Nouvelle commande',
                          style: TextStyle(
                            fontSize: 17.5,
                            fontWeight: FontWeight.w800,
                            color: XfyColors.ink,
                          ),
                        ),
                      ),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: XfyColors.primaryVibrant,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 38),
                          padding: const EdgeInsets.symmetric(horizontal: 13),
                        ),
                        onPressed: _saving ? null : _submit,
                        icon: _saving
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.check_rounded, size: 17),
                        label: Text(
                          _saving ? 'Envoi...' : 'Ajouter',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: Form(
                    key: _formKey,
                    child: ListView(
                      controller: scrollCtrl,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.manual,
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
                      children: [
                        // 1. Client
                        TextFormField(
                          controller: _nameCtrl,
                          textCapitalization: TextCapitalization.words,
                          scrollPadding:
                              const EdgeInsets.fromLTRB(20, 20, 20, 140),
                          decoration: const InputDecoration(
                            labelText: 'Nom du client *',
                            prefixIcon: Icon(Icons.person_outline_rounded),
                          ),
                          validator: (v) =>
                              (v == null || v.trim().isEmpty) ? 'Requis' : null,
                        ),
                        const SizedBox(height: 10),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: _phoneCtrl,
                                keyboardType: TextInputType.phone,
                                inputFormatters: const [
                                  TunisianPhoneInputFormatter(),
                                ],
                                scrollPadding:
                                    const EdgeInsets.fromLTRB(20, 20, 20, 140),
                                decoration: const InputDecoration(
                                  labelText: 'Téléphone *',
                                  hintText: '8 chiffres (ex: 29123456)',
                                  prefixIcon: Icon(Icons.phone_outlined),
                                ),
                                validator: (v) =>
                                    XfyFormatters.validateTunisianPhone(
                                  v,
                                  required: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextFormField(
                                controller: _phone2Ctrl,
                                keyboardType: TextInputType.phone,
                                inputFormatters: const [
                                  TunisianPhoneInputFormatter(),
                                ],
                                scrollPadding:
                                    const EdgeInsets.fromLTRB(20, 20, 20, 140),
                                decoration: const InputDecoration(
                                  labelText: 'Téléphone 2',
                                  hintText: '8 chiffres',
                                ),
                                validator: (v) =>
                                    XfyFormatters.validateTunisianPhone(
                                  v,
                                  required: false,
                                ),
                              ),
                            ),
                          ],
                        ),

                      const SizedBox(height: 16),

                      // 2. Produits (Liste déroulante avec photos + Variantes)
                      const Text(
                        'Produits de la commande',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: XfyColors.ink,
                        ),
                      ),
                      const SizedBox(height: 8),

                      if (_items.isNotEmpty) ...[
                        ..._items.asMap().entries.map((entry) {
                          final idx = entry.key;
                          final item = entry.value;
                          final thumb = item.imageUrl ??
                              widget.state
                                  .resolveCatalogProductImage(item.name);
                          final catalogProd =
                              OrderBundlePricingHelper.resolveProduct(
                            item,
                            widget.state.products,
                          );
                          final hasSavings = item.appliedSavings > 0.009;
                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            decoration: BoxDecoration(
                              color: item.appliedBundle != null
                                  ? const Color(0xFFECFDF5)
                                      .withValues(alpha: 0.55)
                                  : XfyColors.primarySoft
                                      .withValues(alpha: 0.45),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: item.appliedBundle != null
                                    ? XfyColors.emerald.withValues(alpha: 0.45)
                                    : XfyColors.primaryVibrant
                                        .withValues(alpha: 0.28),
                              ),
                            ),
                            child: Column(
                              children: [
                                InkWell(
                                  borderRadius: const BorderRadius.vertical(
                                    top: Radius.circular(14),
                                  ),
                                  onTap: _openProductsMultiPicker,
                                  child: Padding(
                                    padding: const EdgeInsets.all(10),
                                    child: Row(
                                      children: [
                                        Container(
                                          width: 44,
                                          height: 44,
                                          decoration: BoxDecoration(
                                            color: XfyColors.surface,
                                            borderRadius:
                                                BorderRadius.circular(10),
                                            border: Border.all(
                                              color: XfyColors.border,
                                            ),
                                          ),
                                          clipBehavior: Clip.antiAlias,
                                          child: XfySmartImage(
                                            source: thumb,
                                            width: 44,
                                            height: 44,
                                            fit: BoxFit.cover,
                                            placeholderIcon:
                                                Icons.inventory_2_outlined,
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                item.name,
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w800,
                                                  fontSize: 13.5,
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Wrap(
                                                spacing: 6,
                                                runSpacing: 2,
                                                crossAxisAlignment:
                                                    WrapCrossAlignment.center,
                                                children: [
                                                  if (hasSavings)
                                                    Text(
                                                      XfyFormatters.formatTnd(
                                                        item.regularLineTotal,
                                                      ),
                                                      style: const TextStyle(
                                                        fontSize: 11,
                                                        color:
                                                            XfyColors.inkMuted,
                                                        decoration: TextDecoration
                                                            .lineThrough,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                      ),
                                                    ),
                                                  Text(
                                                    '${XfyFormatters.formatTnd(item.unitPrice)} × ${item.quantity} = ${XfyFormatters.formatTnd(item.lineTotal)}',
                                                    style: TextStyle(
                                                      fontSize: 11.5,
                                                      color: hasSavings
                                                          ? const Color(
                                                              0xFF059669,
                                                            )
                                                          : XfyColors
                                                              .inkSecondary,
                                                      fontWeight: hasSavings
                                                          ? FontWeight.w800
                                                          : FontWeight.w600,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ],
                                          ),
                                        ),
                                        const Icon(
                                          Icons.keyboard_arrow_down_rounded,
                                          color: XfyColors.inkSecondary,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const Divider(height: 1),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 2,
                                  ),
                                  child: Row(
                                    children: [
                                      IconButton(
                                        visualDensity: VisualDensity.compact,
                                        onPressed: () => setState(() {
                                          if (item.quantity > 1) {
                                            item.quantity--;
                                          } else {
                                            _items.removeAt(idx);
                                          }
                                          _manualTotal = false;
                                          _recalculateTotal();
                                        }),
                                        icon: const Icon(
                                          Icons.remove_circle_outline_rounded,
                                          size: 20,
                                        ),
                                      ),
                                      Text(
                                        '${item.quantity}',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                      IconButton(
                                        visualDensity: VisualDensity.compact,
                                        onPressed: () => setState(() {
                                          item.quantity++;
                                          _manualTotal = false;
                                          _recalculateTotal();
                                        }),
                                        icon: const Icon(
                                          Icons.add_circle_outline_rounded,
                                          size: 20,
                                          color: XfyColors.primaryVibrant,
                                        ),
                                      ),
                                      const Spacer(),
                                      IconButton(
                                        visualDensity: VisualDensity.compact,
                                        tooltip: 'Retirer',
                                        onPressed: () => setState(() {
                                          _items.removeAt(idx);
                                          _manualTotal = false;
                                          _recalculateTotal();
                                        }),
                                        icon: const Icon(
                                          Icons.delete_outline_rounded,
                                          size: 19,
                                          color: XfyColors.rose,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (catalogProd != null &&
                                    catalogProd.hasActiveBundles)
                                  OrderLineBundleOfferBar(
                                    line: item,
                                    product: catalogProd,
                                    totalGroupQty:
                                        _groupQuantityForProduct(catalogProd.id),
                                    onSelectBundle: (bundle) =>
                                        _applyBundleTierToLine(
                                      item,
                                      catalogProd,
                                      bundle,
                                    ),
                                  ),
                              ],
                            ),
                          );
                        }),
                        const SizedBox(height: 4),
                      ],

                      Material(
                        color: _items.isEmpty
                            ? XfyColors.surface
                            : XfyColors.primarySoft.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(14),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: _openProductsMultiPicker,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 13,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: _items.isEmpty
                                    ? XfyColors.border
                                    : XfyColors.primaryVibrant
                                        .withValues(alpha: 0.45),
                                width: 1.2,
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  _items.isEmpty
                                      ? Icons.inventory_2_outlined
                                      : Icons.add_shopping_cart_rounded,
                                  size: 20,
                                  color: XfyColors.primaryVibrant,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    _items.isEmpty
                                        ? 'Sélectionner un ou plusieurs produits *'
                                        : 'Ajouter un ou plusieurs autres produits',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: _items.isEmpty
                                          ? XfyColors.inkSecondary
                                          : XfyColors.primaryDark,
                                    ),
                                  ),
                                ),
                                if (_loadingProducts)
                                  const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                else
                                  Icon(
                                    Icons.keyboard_arrow_down_rounded,
                                    color: _items.isEmpty
                                        ? XfyColors.inkSecondary
                                        : XfyColors.primaryVibrant,
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),

                      const SizedBox(height: 14),

                      // 3. Total (DT)
                      TextFormField(
                        controller: _totalCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        scrollPadding:
                            const EdgeInsets.fromLTRB(20, 20, 20, 140),
                        onChanged: (_) => _manualTotal = true,
                        decoration: InputDecoration(
                          labelText: 'Total (DT) *',
                          prefixIcon: const Icon(Icons.payments_outlined),
                          helperText: _items.isNotEmpty
                              ? 'Sous-total : ${XfyFormatters.formatTnd(_items.fold<double>(0, (s, l) => s + l.lineTotal))}'
                                  '${_totalOfferSavings > 0 ? ' (Économie -${XfyFormatters.formatTnd(_totalOfferSavings)})' : ''}'
                                  ' + Livraison : ${_defaultShippingFeeForItems() == 0 ? 'Gratuite' : XfyFormatters.formatTnd(_defaultShippingFeeForItems())}'
                              : null,
                          helperMaxLines: 2,
                        ),
                        validator: (v) {
                          final d = double.tryParse(
                            (v ?? '').replaceAll(',', '.'),
                          );
                          if (d == null || d < 0) return 'Invalide';
                          return null;
                        },
                      ),

                      const SizedBox(height: 14),

                      // 4. Localisation Tunisie officielle (Gouvernorat -> Ville -> Zone)
                      if (_loadingDivisions)
                        const LinearProgressIndicator()
                      else
                        DropdownButtonFormField<String>(
                          initialValue: _divisions.contains(_selectedGov)
                              ? _selectedGov
                              : null,
                          decoration: const InputDecoration(
                            labelText: 'Gouvernorat *',
                            prefixIcon: Icon(Icons.location_on_outlined),
                          ),
                          items: _divisions
                              .map((g) =>
                                  DropdownMenuItem(value: g, child: Text(g)))
                              .toList(),
                          onChanged: _onGovChanged,
                        ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: _loadingCities
                                ? const LinearProgressIndicator()
                                : _cities.isNotEmpty
                                    ? DropdownButtonFormField<String>(
                                        initialValue:
                                            _cities.contains(_selectedVille)
                                                ? _selectedVille
                                                : null,
                                        isExpanded: true,
                                        decoration: const InputDecoration(
                                          labelText: 'Ville / Délégation *',
                                        ),
                                        items: _cities
                                            .map((c) => DropdownMenuItem(
                                                  value: c,
                                                  child: Text(
                                                    c,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ))
                                            .toList(),
                                        onChanged: _onVilleChanged,
                                      )
                                    : TextFormField(
                                        controller: _villeTextCtrl,
                                        decoration: const InputDecoration(
                                          labelText: 'Ville *',
                                        ),
                                      ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _loadingZones
                                ? const LinearProgressIndicator()
                                : _zones.isNotEmpty
                                    ? DropdownButtonFormField<String>(
                                        initialValue:
                                            _zones.contains(_selectedZone)
                                                ? _selectedZone
                                                : null,
                                        isExpanded: true,
                                        decoration: const InputDecoration(
                                          labelText: 'Zone / Localité',
                                        ),
                                        items: _zones
                                            .map((z) => DropdownMenuItem(
                                                  value: z,
                                                  child: Text(
                                                    z,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ))
                                            .toList(),
                                        onChanged: (v) => setState(() {
                                          _selectedZone = v;
                                          _zoneTextCtrl.text = v ?? '';
                                        }),
                                      )
                                    : TextFormField(
                                        controller: _zoneTextCtrl,
                                        decoration: const InputDecoration(
                                          labelText: 'Zone',
                                        ),
                                      ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        key: _addressFieldKey,
                        controller: _addressCtrl,
                        focusNode: _addressFocus,
                        maxLines: 2,
                        minLines: 1,
                        scrollPadding:
                            const EdgeInsets.fromLTRB(20, 20, 20, 140),
                        decoration: const InputDecoration(
                          labelText: 'Adresse complète',
                          prefixIcon: Icon(Icons.home_outlined),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        key: _commentFieldKey,
                        controller: _commentCtrl,
                        focusNode: _commentFocus,
                        maxLines: 2,
                        minLines: 1,
                        scrollPadding:
                            const EdgeInsets.fromLTRB(20, 20, 20, 140),
                        decoration: const InputDecoration(
                          labelText: 'Commentaire / Note',
                          prefixIcon: Icon(Icons.notes_rounded),
                        ),
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: XfyColors.primaryVibrant,
                          foregroundColor: Colors.white,
                          minimumSize: const Size.fromHeight(50),
                        ),
                        onPressed: _saving ? null : _submit,
                        icon: _saving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.add_shopping_cart_rounded),
                        label: Text(
                          _saving
                              ? 'Enregistrement...'
                              : 'Ajouter la commande',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
      ),
    );
  }
}
