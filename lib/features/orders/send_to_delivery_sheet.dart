import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/order_model.dart';
import '../../data/models/product_model.dart';
import '../../state/app_state.dart';
import '../widgets/xfy_image.dart';
import 'product_picker_sheet.dart';

/// Feuille complète pour compléter les champs manquants d'une commande
/// (Nom, Téléphone, Gouvernorat/Ville/Zone officiels XFY, Adresse, Produit, Total, Échange)
/// puis enregistrer et expédier directement à la société de livraison choisie.
class SendToDeliverySheet extends StatefulWidget {
  const SendToDeliverySheet({
    super.key,
    required this.state,
    required this.order,
    this.dispatchMode = true,
    this.initialCarrier,
  });

  final AppState state;
  final OrderModel order;
  final bool dispatchMode;
  final String? initialCarrier;

  @override
  State<SendToDeliverySheet> createState() => _SendToDeliverySheetState();
}

class _SendToDeliverySheetState extends State<SendToDeliverySheet> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _nameCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _phone2Ctrl;
  late final TextEditingController _totalCtrl;
  late final TextEditingController _addressCtrl;
  late final TextEditingController _villeTextCtrl;
  late final TextEditingController _zoneTextCtrl;
  late final TextEditingController _commentCtrl;

  final _addressFocus = FocusNode();
  final _commentFocus = FocusNode();
  final _addressFieldKey = GlobalKey();
  final _commentFieldKey = GlobalKey();

  final List<OrderProductLineItem> _productLines = [];
  bool _productsModified = false;
  bool _loadingProducts = false;
  bool _totalManuallyEdited = false;
  double _totalOfferSavings = 0;
  double? _effectiveShippingFee;

  List<String> _divisions = [];
  List<String> _cities = [];
  List<String> _zones = [];

  String? _selectedGov;
  String? _selectedVille;
  String? _selectedZone;
  bool _loadingDivisions = true;
  bool _loadingCities = false;
  bool _loadingZones = false;

  late final bool _isExchange;
  String? _selectedCarrier;
  bool _submitting = false;
  String? _errorMsg;

  bool get _isAllLocked => widget.order.isLockedForEdit;
  bool get _isClientLocked => widget.order.isClientAndAddressLocked;

  @override
  void initState() {
    super.initState();
    final o = widget.order;
    _nameCtrl = TextEditingController(
      text: _cleanInitial(o.nom),
    );
    _phoneCtrl = TextEditingController(text: _cleanInitial(o.phoneNumber));
    _phone2Ctrl = TextEditingController(text: _cleanInitial(o.phone2));
    _initProductLines(o);
    _isExchange = o.isExchangeOrder;
    _totalManuallyEdited = o.manualTotal;
    _totalCtrl = TextEditingController(
      text: (o.effectiveTotal > 0 || o.manualTotal || _isExchange)
          ? o.effectiveTotal.toStringAsFixed(2)
          : '',
    );
    _addressCtrl = TextEditingController(text: _cleanInitial(o.adresse));
    _villeTextCtrl = TextEditingController(text: _cleanInitial(o.ville));
    _zoneTextCtrl = TextEditingController(text: _cleanInitial(o.zone));
    _commentCtrl = TextEditingController(text: _cleanInitial(o.commentaire));
    _addressFocus.addListener(() => _ensureFieldVisible(_addressFieldKey));
    _commentFocus.addListener(() => _ensureFieldVisible(_commentFieldKey));

    _selectedGov = _cleanInitial(o.gouvernorat).isEmpty
        ? null
        : _cleanInitial(o.gouvernorat);
    _selectedVille =
        _cleanInitial(o.ville).isEmpty ? null : _cleanInitial(o.ville);
    _selectedZone =
        _cleanInitial(o.zone).isEmpty ? null : _cleanInitial(o.zone);

    final carriers = widget.state.deliveryCompanies;
    if (widget.initialCarrier != null &&
        carriers.contains(widget.initialCarrier)) {
      _selectedCarrier = widget.initialCarrier;
    } else if (o.deliveryCompany != null &&
        carriers.any((c) =>
            c.toLowerCase() == o.deliveryCompany!.toLowerCase().trim())) {
      _selectedCarrier = carriers.firstWhere(
        (c) => c.toLowerCase() == o.deliveryCompany!.toLowerCase().trim(),
      );
    } else if (carriers.isNotEmpty) {
      _selectedCarrier = carriers.first;
    }

    _loadInitialGeography();
    if (widget.state.products.isEmpty) {
      _ensureProductsLoaded();
    }
  }

  void _initProductLines(OrderModel o) {
    _productLines.clear();
    final parsed = o.parsedLineItems;
    for (final item in parsed) {
      final cleanedName = _cleanInitial(item.name);
      if (cleanedName.isEmpty) continue;
      final match = widget.state.resolveCatalogImageMatch(cleanedName);
      final img = match.imageUrl;
      final catalogBasePrice = (match.variant != null && match.variant!.price > 0)
          ? match.variant!.price
          : ((match.product != null && match.product!.price > 0)
              ? match.product!.price
              : _resolveCatalogPriceForLine(cleanedName));
      var unitPrice = item.unitPrice;
      if (unitPrice <= 0) {
        unitPrice = catalogBasePrice ?? 0;
      }
      _productLines.add(
        OrderProductLineItem(
          name: cleanedName,
          quantity: item.quantity > 0 ? item.quantity : 1,
          unitPrice: unitPrice,
          baseUnitPrice: catalogBasePrice ?? unitPrice,
          productId: match.product?.id,
          imageUrl: img,
        ),
      );
    }
  }

  Future<void> _ensureProductsLoaded() async {
    setState(() => _loadingProducts = true);
    try {
      await widget.state.refreshProducts(silent: true);
    } finally {
      if (mounted) {
        for (final line in _productLines) {
          final match = widget.state.resolveCatalogImageMatch(line.name);
          line.imageUrl ??= match.imageUrl;
          line.productId ??= match.product?.id;
          final catalogBase = (match.variant != null && match.variant!.price > 0)
              ? match.variant!.price
              : ((match.product != null && match.product!.price > 0)
                  ? match.product!.price
                  : _resolveCatalogPriceForLine(line.name));
          if (catalogBase != null && catalogBase > 0) {
            line.baseUnitPrice = catalogBase;
          }
          if (line.unitPrice <= 0) {
            line.unitPrice = catalogBase ?? 0;
          }
        }
        setState(() => _loadingProducts = false);
      }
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

  String? _resolveImageForLine(String rawName) {
    return widget.state.resolveCatalogProductImage(rawName);
  }

  double? _resolveCatalogPriceForLine(String rawName) {
    final norm = XfyFormatters.stripAccents(rawName.trim());
    if (norm.isEmpty) return null;
    for (final p in widget.state.products) {
      final pNorm = XfyFormatters.stripAccents(p.nom.trim());
      if (pNorm == norm) return p.price;
      for (final v in p.variants) {
        final vNorm = XfyFormatters.stripAccents('${p.nom} (${v.label})');
        if (vNorm == norm) return v.price > 0 ? v.price : p.price;
      }
    }
    return null;
  }

  int _groupQuantityForProduct(int productId) {
    int sum = 0;
    for (final l in _productLines) {
      final prod =
          OrderBundlePricingHelper.resolveProduct(l, widget.state.products);
      if (prod?.id == productId) sum += l.quantity;
    }
    return sum;
  }

  double get _currentShippingFee =>
      _effectiveShippingFee ??
      widget.order.fraisLivraison ??
      widget.state.storeSettings?.fraisLivraison ??
      7.0;

  void _applyBundleTierToLine(
    OrderProductLineItem line,
    ProductModel product,
    ProductBundleOfferModel bundle,
  ) {
    if (_isAllLocked) return;
    final targetTotal = bundle.totalUnits;
    final otherQty = _groupQuantityForProduct(product.id) - line.quantity;
    final neededQty = (targetTotal - otherQty).clamp(1, 999);
    setState(() {
      line.quantity = neededQty;
      _productsModified = true;
      _recalculateTotalFromProducts();
    });
  }

  void _recalculateTotalFromProducts() {
    final pricing = OrderBundlePricingHelper.applyBundleOffers(
      _productLines,
      widget.state.products,
    );
    _totalOfferSavings = pricing.totalSavings;
    final defaultShipping = widget.order.fraisLivraison ??
        widget.state.storeSettings?.fraisLivraison ??
        7.0;
    final shipping =
        (pricing.freeShippingFromOffers || pricing.allProductsFreeShipping)
            ? 0.0
            : defaultShipping;
    _effectiveShippingFee = shipping;
    if (_isExchange) return;
    final sub = pricing.subtotal;
    if (sub > 0) {
      _totalManuallyEdited = false;
      _totalCtrl.text = (sub + shipping).toStringAsFixed(2);
    }
  }

  Future<void> _openProductsMultiPicker() async {
    if (_isAllLocked) return;
    FocusScope.of(context).unfocus();
    HapticFeedback.selectionClick();
    final updated = await showOrderProductsMultiPickerSheet(
      context: context,
      state: widget.state,
      initialItems: _productLines,
      title: 'Produits de la commande',
    );
    if (updated == null || !mounted) return;
    setState(() {
      _productsModified = true;
      _productLines
        ..clear()
        ..addAll(updated);
      _recalculateTotalFromProducts();
    });
  }

  String _cleanInitial(String? raw) {
    final s = (raw ?? '').trim();
    if (s.isEmpty ||
        s.toLowerCase() == 'null' ||
        s.toLowerCase() == 'non spécifié' ||
        s.toLowerCase() == 'non specifie') {
      return '';
    }
    return s;
  }

  String? _matchInList(List<String> list, String? target) {
    if (target == null || target.trim().isEmpty) return null;
    final norm = XfyFormatters.stripAccents(target.trim());
    for (final item in list) {
      if (XfyFormatters.stripAccents(item.trim()) == norm) {
        return item;
      }
    }
    return null;
  }

  Future<void> _loadInitialGeography() async {
    setState(() => _loadingDivisions = true);
    final divs = await widget.state.api.getDivisions();
    if (!mounted) return;

    final matchedGov = _matchInList(divs, _selectedGov);
    final finalDivs = [...divs];
    if (_selectedGov != null && matchedGov == null) {
      finalDivs.insert(0, _selectedGov!);
    }

    setState(() {
      _divisions = finalDivs;
      _selectedGov = matchedGov ?? _selectedGov;
      _loadingDivisions = false;
    });

    if (_selectedGov != null && _selectedGov!.isNotEmpty) {
      await _loadCitiesFor(_selectedGov!, keepCurrentSelection: true);
    }
  }

  Future<void> _loadCitiesFor(
    String gov, {
    bool keepCurrentSelection = false,
  }) async {
    setState(() {
      _loadingCities = true;
      if (!keepCurrentSelection) {
        _cities = [];
        _zones = [];
        _selectedVille = null;
        _selectedZone = null;
        _villeTextCtrl.clear();
        _zoneTextCtrl.clear();
      }
    });

    final fetched = await widget.state.api.getCities(gov);
    if (!mounted) return;

    final list = [...fetched];
    String? matchedVille;
    if (keepCurrentSelection && _selectedVille != null) {
      matchedVille = _matchInList(list, _selectedVille);
      if (matchedVille == null && list.isNotEmpty) {
        list.insert(0, _selectedVille!);
        matchedVille = _selectedVille;
      }
    }

    setState(() {
      _cities = list;
      _selectedVille = matchedVille ?? (keepCurrentSelection ? _selectedVille : null);
      if (_selectedVille != null) {
        _villeTextCtrl.text = _selectedVille!;
      }
      _loadingCities = false;
    });

    if (_selectedVille != null && _selectedVille!.isNotEmpty) {
      await _loadZonesFor(
        gov,
        _selectedVille!,
        keepCurrentSelection: keepCurrentSelection,
      );
    }
  }

  Future<void> _loadZonesFor(
    String gov,
    String ville, {
    bool keepCurrentSelection = false,
  }) async {
    setState(() {
      _loadingZones = true;
      if (!keepCurrentSelection) {
        _zones = [];
        _selectedZone = null;
        _zoneTextCtrl.clear();
      }
    });

    final fetched = await widget.state.api.getLocalities(gov, ville);
    if (!mounted) return;

    final list = [...fetched];
    String? matchedZone;
    if (keepCurrentSelection && _selectedZone != null) {
      matchedZone = _matchInList(list, _selectedZone);
      if (matchedZone == null && list.isNotEmpty) {
        list.insert(0, _selectedZone!);
        matchedZone = _selectedZone;
      }
    }

    setState(() {
      _zones = list;
      _selectedZone = matchedZone ?? (keepCurrentSelection ? _selectedZone : null);
      if (_selectedZone != null) {
        _zoneTextCtrl.text = _selectedZone!;
      }
      _loadingZones = false;
    });
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _phone2Ctrl.dispose();
    _totalCtrl.dispose();
    _addressCtrl.dispose();
    _villeTextCtrl.dispose();
    _zoneTextCtrl.dispose();
    _commentCtrl.dispose();
    _addressFocus.dispose();
    _commentFocus.dispose();
    super.dispose();
  }

  OrderModel _buildEditedOrder() {
    final total =
        double.tryParse(_totalCtrl.text.trim().replaceAll(',', '.')) ??
            widget.order.effectiveTotal;
    final villeVal =
        _cities.isNotEmpty ? (_selectedVille ?? '') : _villeTextCtrl.text.trim();
    final zoneVal =
        _zones.isNotEmpty ? (_selectedZone ?? '') : _zoneTextCtrl.text.trim();

    final produitStr = _productLines.map((e) => e.name).join('; ');
    final quantiteStr = _productLines.isEmpty
        ? '1'
        : _productLines.map((e) => '${e.quantity}').join('; ');
    final prixStr = _productsModified && _productLines.isNotEmpty
        ? _productLines.map((e) => e.unitPrice.toStringAsFixed(2)).join('; ')
        : widget.order.prix;

    if (_isAllLocked) {
      return widget.order;
    }

    final totalChangedFromOriginal =
        (total - widget.order.effectiveTotal).abs() > 0.001;
    final isManualTotal =
        _totalManuallyEdited || (!_productsModified && totalChangedFromOriginal);

    final normalizedPhone =
        XfyFormatters.normalizeTunisianPhone(_phoneCtrl.text);
    final normalizedPhone2 =
        XfyFormatters.normalizeTunisianPhone(_phone2Ctrl.text);
    final updatedPrimaryImg = _productsModified && _productLines.isNotEmpty
        ? (_productLines.first.imageUrl ??
            _resolveImageForLine(_productLines.first.name))
        : null;

    return widget.order.copyWith(
      nom: _isClientLocked ? widget.order.nom : _nameCtrl.text.trim(),
      phoneNumber: _isClientLocked
          ? widget.order.phoneNumber
          : (normalizedPhone.isNotEmpty
              ? normalizedPhone
              : _phoneCtrl.text.trim()),
      phone2: _isClientLocked
          ? widget.order.phone2
          : (normalizedPhone2.isEmpty ? null : normalizedPhone2),
      produit: produitStr,
      quantite: quantiteStr,
      prix: prixStr,
      total: total,
      manualTotal: isManualTotal,
      fraisLivraison:
          _productsModified && _effectiveShippingFee != null
              ? _effectiveShippingFee
              : widget.order.fraisLivraison,
      image: updatedPrimaryImg,
      gouvernorat:
          _isClientLocked ? widget.order.gouvernorat : (_selectedGov ?? '').trim(),
      ville: _isClientLocked ? widget.order.ville : villeVal,
      zone: _isClientLocked ? widget.order.zone : zoneVal,
      adresse:
          _isClientLocked ? widget.order.adresse : _addressCtrl.text.trim(),
      commentaire: _isClientLocked
          ? widget.order.commentaire
          : _commentCtrl.text.trim(),
      exchange: _isExchange,
    );
  }

  List<String> _liveMissingFields() => _buildEditedOrder().missingDeliveryFields;

  Future<void> _submit({required bool andDispatch}) async {
    setState(() => _errorMsg = null);
    if (!andDispatch && _isAllLocked) {
      setState(() {
        _errorMsg = widget.order.editLockReason ??
            'Cette commande ne peut plus être modifiée.';
      });
      return;
    }
    if (andDispatch && widget.order.hasBordereau) {
      setState(() {
        _errorMsg = 'Cette commande existe déjà chez la société de livraison.';
      });
      return;
    }
    if (!_isAllLocked && !_formKey.currentState!.validate()) return;

    final edited = _buildEditedOrder();
    if (andDispatch) {
      if (_selectedCarrier == null || _selectedCarrier!.isEmpty) {
        setState(() {
          _errorMsg =
              'Aucune société de livraison configurée pour cette boutique.';
        });
        return;
      }
      if (!_isExchange && _zones.isNotEmpty && (edited.zone ?? '').trim().isEmpty) {
        final key = _selectedCarrier!.toLowerCase();
        if (key.contains('navex') || key.contains('jax')) {
          setState(() {
            _errorMsg =
                'Veuillez sélectionner la Zone / Localité requise pour ${OrderModel.formatCarrierLabel(_selectedCarrier!)}.';
          });
          return;
        }
      }
    }

    HapticFeedback.mediumImpact();
    setState(() => _submitting = true);
    try {
      if (andDispatch) {
        final res = await widget.state.saveAndSendOrderToCarrier(
          edited,
          _selectedCarrier!,
        );
        if (!mounted) return;
        Navigator.pop<({OrderModel order, String message})>(
          context,
          (order: res.order, message: res.message),
        );
      } else {
        final saved = await widget.state.updateOrderDetails(edited);
        if (!mounted) return;
        Navigator.pop<({OrderModel order, String message})>(
          context,
          (order: saved, message: 'Commande ${saved.displayCode} enregistrée'),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorMsg = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final carriers = widget.state.deliveryCompanies;
    final missing = _liveMissingFields();
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return AnimatedPadding(
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: bottomInset),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: bottomInset > 0 ? 0.96 : 0.92,
        minChildSize: 0.60,
        maxChildSize: 0.96,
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
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        gradient: XfyColors.statsGradient,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        widget.dispatchMode
                            ? Icons.local_shipping_rounded
                            : Icons.edit_note_rounded,
                        color: Colors.white,
                        size: 21,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.dispatchMode
                                ? 'Expédier la commande ${widget.order.displayCode}'
                                : 'Modifier la commande ${widget.order.displayCode}',
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: XfyColors.ink,
                            ),
                          ),
                          Text(
                            widget.dispatchMode
                                ? 'Complétez les champs manquants puis envoyez au transporteur'
                                : 'Mettez à jour les coordonnées et détails',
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
              const Divider(height: 1),
              // Barre d'action FIXE EN HAUT (toujours visible sans devoir défiler en bas !)
              if ((widget.dispatchMode && carriers.isNotEmpty) || !_isAllLocked)
                Container(
                  color: XfyColors.surface,
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.dispatchMode && carriers.isNotEmpty)
                        Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: XfyColors.primaryVibrant,
                                  foregroundColor: Colors.white,
                                  minimumSize: const Size(0, 44),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                ),
                                onPressed: _submitting
                                    ? null
                                    : () => _submit(andDispatch: true),
                                icon: _submitting
                                    ? const SizedBox(
                                        width: 17,
                                        height: 17,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2.2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.local_shipping_rounded,
                                        size: 18,
                                      ),
                                label: Text(
                                  _submitting
                                      ? 'Envoi...'
                                      : 'Envoyer (${OrderModel.formatCarrierLabel(_selectedCarrier ?? carriers.first)})',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ),
                            if (!_isAllLocked) ...[
                              const SizedBox(width: 8),
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 44),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                ),
                                onPressed: _submitting
                                    ? null
                                    : () => _submit(andDispatch: false),
                                icon: const Icon(Icons.save_outlined, size: 17),
                                label: const Text(
                                  'Enregistrer',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        )
                      else if (!_isAllLocked)
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: XfyColors.primaryVibrant,
                            foregroundColor: Colors.white,
                            minimumSize: const Size.fromHeight(44),
                          ),
                          onPressed: _submitting
                              ? null
                              : () => _submit(andDispatch: false),
                          icon: _submitting
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.save_rounded, size: 19),
                          label: Text(
                            _submitting
                                ? 'Enregistrement...'
                                : 'Enregistrer les modifications',
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      if (_errorMsg != null) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: XfyColors.roseSoft,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: XfyColors.rose.withValues(alpha: 0.35),
                            ),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.error_outline_rounded,
                                color: XfyColors.rose,
                                size: 17,
                              ),
                              const SizedBox(width: 7),
                              Expanded(
                                child: Text(
                                  _errorMsg!,
                                  style: const TextStyle(
                                    color: XfyColors.rose,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              if ((widget.dispatchMode && carriers.isNotEmpty) || !_isAllLocked)
                const Divider(height: 1),
              Expanded(
                child: Form(
                  key: _formKey,
                  onChanged: () => setState(() {}),
                  child: ListView(
                    controller: scrollCtrl,
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.manual,
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
                    children: [
                      // Indicateur dynamique champs manquants / prêt
                      if (widget.dispatchMode)
                        Container(
                          margin: const EdgeInsets.only(bottom: 14),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: missing.isEmpty
                                ? XfyColors.emeraldSoft
                                : XfyColors.amberSoft,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: (missing.isEmpty
                                      ? XfyColors.emerald
                                      : XfyColors.amber)
                                  .withValues(alpha: 0.35),
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                missing.isEmpty
                                    ? Icons.check_circle_rounded
                                    : Icons.warning_amber_rounded,
                                size: 19,
                                color: missing.isEmpty
                                    ? XfyColors.emerald
                                    : XfyColors.amber,
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Text(
                                  missing.isEmpty
                                      ? 'Tous les champs obligatoires sont complets. Prêt pour l\'envoi !'
                                      : 'Champs à compléter : ${missing.join(', ')}',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: missing.isEmpty
                                        ? XfyColors.emerald
                                        : const Color(0xFF92400E),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),

                      // Choix de la société de livraison
                      if (widget.dispatchMode) ...[
                        const Text(
                          'Société de livraison',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: XfyColors.ink,
                          ),
                        ),
                        const SizedBox(height: 8),
                        if (carriers.isEmpty)
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: XfyColors.roseSoft,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Text(
                              'Aucune société de livraison configurée sur votre boutique. Connectez votre transporteur (First, Navex, Intigo, JAX...) depuis le panel Web XFY.',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: XfyColors.rose,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          )
                        else
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: carriers.map((carrier) {
                              final selected = _selectedCarrier == carrier;
                              return ChoiceChip(
                                selected: selected,
                                showCheckmark: true,
                                checkmarkColor: Colors.white,
                                avatar: Icon(
                                  Icons.local_shipping_rounded,
                                  size: 16,
                                  color: selected
                                      ? Colors.white
                                      : XfyColors.primaryVibrant,
                                ),
                                label: Text(
                                  OrderModel.formatCarrierLabel(carrier),
                                ),
                                selectedColor: XfyColors.primaryVibrant,
                                backgroundColor: XfyColors.primarySoft,
                                labelStyle: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  color: selected
                                      ? Colors.white
                                      : XfyColors.primaryDark,
                                ),
                                onSelected: (_) =>
                                    setState(() => _selectedCarrier = carrier),
                              );
                            }).toList(),
                          ),
                        const SizedBox(height: 16),
                      ],

                      // Bandeau verrouillage (commande déjà expédiée ou statut verrouillé)
                      if (_isAllLocked)
                        Container(
                          margin: const EdgeInsets.only(bottom: 14),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: XfyColors.roseSoft,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: XfyColors.rose.withValues(alpha: 0.35),
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(
                                Icons.lock_outline_rounded,
                                size: 19,
                                color: XfyColors.rose,
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Text(
                                  widget.order.editLockReason ??
                                      'Modification bloquée comme sur le Web.',
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: XfyColors.rose,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        )
                      else if (_isExchange)
                        Container(
                          margin: const EdgeInsets.only(bottom: 14),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: XfyColors.amberSoft,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: XfyColors.amber.withValues(alpha: 0.45),
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(
                                Icons.swap_horiz_rounded,
                                size: 20,
                                color: Color(0xFFB45309),
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      widget.order.oldBordereau != null &&
                                              widget.order.oldBordereau!
                                                  .trim()
                                                  .isNotEmpty
                                          ? 'Commande d\'Échange (Ancien bordereau : ${widget.order.oldBordereau})'
                                          : 'Commande d\'Échange',
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF92400E),
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    const Text(
                                      'Comme sur le Web, les coordonnées client, l\'adresse et le commentaire sont verrouillés. Modifiez uniquement les produits, quantités et le total COD (0 DT autorisé).',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF92400E),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),

                      // Informations client
                      Row(
                        children: [
                          const Text(
                            'Client',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              color: XfyColors.ink,
                            ),
                          ),
                          if (_isClientLocked) ...[
                            const SizedBox(width: 6),
                            const Icon(
                              Icons.lock_outline_rounded,
                              size: 14,
                              color: XfyColors.inkMuted,
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 8),
                      TextFormField(
                        controller: _nameCtrl,
                        enabled: !_isClientLocked,
                        textCapitalization: TextCapitalization.words,
                        decoration: const InputDecoration(
                          labelText: 'Nom complet du client *',
                          prefixIcon: Icon(Icons.person_outline_rounded, size: 20),
                        ),
                        validator: (v) =>
                            (!_isClientLocked && (v == null || v.trim().isEmpty))
                                ? 'Nom requis'
                                : null,
                      ),
                      const SizedBox(height: 10),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _phoneCtrl,
                              enabled: !_isClientLocked,
                              keyboardType: TextInputType.phone,
                              inputFormatters: const [
                                TunisianPhoneInputFormatter(),
                              ],
                              scrollPadding:
                                  const EdgeInsets.fromLTRB(20, 20, 20, 140),
                              decoration: const InputDecoration(
                                labelText: 'Téléphone *',
                                hintText: '8 chiffres (ex: 29123456)',
                                prefixIcon: Icon(Icons.phone_outlined, size: 20),
                              ),
                              validator: (v) {
                                if (_isClientLocked) return null;
                                return XfyFormatters.validateTunisianPhone(
                                  v,
                                  required: true,
                                );
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextFormField(
                              controller: _phone2Ctrl,
                              enabled: !_isClientLocked,
                              keyboardType: TextInputType.phone,
                              inputFormatters: const [
                                TunisianPhoneInputFormatter(),
                              ],
                              scrollPadding:
                                  const EdgeInsets.fromLTRB(20, 20, 20, 140),
                              decoration: const InputDecoration(
                                labelText: 'Tél. 2 (optionnel)',
                                hintText: '8 chiffres',
                                prefixIcon:
                                    Icon(Icons.phone_forwarded_outlined, size: 19),
                              ),
                              validator: (v) {
                                if (_isClientLocked) return null;
                                return XfyFormatters.validateTunisianPhone(
                                  v,
                                  required: false,
                                );
                              },
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 16),
                      Row(
                        children: [
                          const Text(
                            'Adresse de livraison',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              color: XfyColors.ink,
                            ),
                          ),
                          if (_isClientLocked) ...[
                            const SizedBox(width: 6),
                            const Icon(
                              Icons.lock_outline_rounded,
                              size: 14,
                              color: XfyColors.inkMuted,
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 8),

                      // Gouvernorat (officiel /commande/divisions)
                      DropdownButtonFormField<String>(
                        initialValue: _divisions.contains(_selectedGov)
                            ? _selectedGov
                            : null,
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText: 'Gouvernorat *',
                          prefixIcon: const Icon(Icons.map_outlined, size: 20),
                          suffixIcon: _loadingDivisions
                              ? const Padding(
                                  padding: EdgeInsets.all(12),
                                  child: SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  ),
                                )
                              : null,
                        ),
                        items: _divisions
                            .map((g) => DropdownMenuItem(
                                  value: g,
                                  child: Text(g, overflow: TextOverflow.ellipsis),
                                ))
                            .toList(),
                        onChanged: _isClientLocked
                            ? null
                            : (v) {
                                if (v == null || v == _selectedGov) return;
                                setState(() => _selectedGov = v);
                                _loadCitiesFor(v);
                              },
                        validator: (v) =>
                            (!_isClientLocked &&
                                    !_isExchange &&
                                    (v == null || v.trim().isEmpty))
                                ? 'Gouvernorat requis'
                                : null,
                      ),
                      const SizedBox(height: 10),

                      // Ville / Délégation (/commande/subdivisions/{gov})
                      if (_cities.isNotEmpty)
                        DropdownButtonFormField<String>(
                          key: ValueKey('city_$_selectedGov'),
                          initialValue: _cities.contains(_selectedVille)
                              ? _selectedVille
                              : null,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: 'Ville / Délégation *',
                            prefixIcon: const Icon(
                              Icons.location_city_outlined,
                              size: 20,
                            ),
                            suffixIcon: _loadingCities
                                ? const Padding(
                                    padding: EdgeInsets.all(12),
                                    child: SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2),
                                    ),
                                  )
                                : null,
                          ),
                          items: _cities
                              .map((c) => DropdownMenuItem(
                                    value: c,
                                    child:
                                        Text(c, overflow: TextOverflow.ellipsis),
                                  ))
                              .toList(),
                          onChanged: _isClientLocked
                              ? null
                              : (v) {
                                  if (v == null || v == _selectedVille) return;
                                  setState(() {
                                    _selectedVille = v;
                                    _villeTextCtrl.text = v;
                                  });
                                  if (_selectedGov != null) {
                                    _loadZonesFor(_selectedGov!, v);
                                  }
                                },
                          validator: (v) =>
                              (!_isClientLocked &&
                                      !_isExchange &&
                                      (v == null || v.trim().isEmpty))
                                  ? 'Ville requise'
                                  : null,
                        )
                      else
                        TextFormField(
                          controller: _villeTextCtrl,
                          enabled: !_isClientLocked,
                          decoration: InputDecoration(
                            labelText: 'Ville / Délégation *',
                            prefixIcon: const Icon(
                              Icons.location_city_outlined,
                              size: 20,
                            ),
                            suffixIcon: _loadingCities
                                ? const Padding(
                                    padding: EdgeInsets.all(12),
                                    child: SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2),
                                    ),
                                  )
                                : null,
                          ),
                          validator: (v) =>
                              (!_isClientLocked &&
                                      !_isExchange &&
                                      (v == null || v.trim().isEmpty))
                                  ? 'Ville requise'
                                  : null,
                        ),
                      const SizedBox(height: 10),

                      // Zone / Localité (/commande/zones/{gov}/{ville})
                      if (_zones.isNotEmpty)
                        DropdownButtonFormField<String>(
                          key: ValueKey('zone_${_selectedGov}_$_selectedVille'),
                          initialValue: _zones.contains(_selectedZone)
                              ? _selectedZone
                              : null,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: 'Zone / Localité',
                            prefixIcon:
                                const Icon(Icons.explore_outlined, size: 20),
                            suffixIcon: _loadingZones
                                ? const Padding(
                                    padding: EdgeInsets.all(12),
                                    child: SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2),
                                    ),
                                  )
                                : null,
                          ),
                          items: _zones
                              .map((z) => DropdownMenuItem(
                                    value: z,
                                    child:
                                        Text(z, overflow: TextOverflow.ellipsis),
                                  ))
                              .toList(),
                          onChanged: _isClientLocked
                              ? null
                              : (v) {
                                  setState(() {
                                    _selectedZone = v;
                                    _zoneTextCtrl.text = v ?? '';
                                  });
                                },
                        )
                      else
                        TextFormField(
                          controller: _zoneTextCtrl,
                          enabled: !_isClientLocked,
                          decoration: const InputDecoration(
                            labelText: 'Zone / Localité (optionnel)',
                            prefixIcon: Icon(Icons.explore_outlined, size: 20),
                          ),
                        ),
                      const SizedBox(height: 10),

                      TextFormField(
                        key: _addressFieldKey,
                        controller: _addressCtrl,
                        focusNode: _addressFocus,
                        enabled: !_isClientLocked,
                        maxLines: 2,
                        minLines: 1,
                        scrollPadding:
                            const EdgeInsets.fromLTRB(20, 20, 20, 140),
                        decoration: const InputDecoration(
                          labelText: 'Adresse complète *',
                          hintText: 'Rue, immeuble, repère...',
                          prefixIcon: Icon(Icons.home_outlined, size: 20),
                        ),
                        validator: (v) =>
                            (!_isClientLocked &&
                                    !_isExchange &&
                                    (v == null || v.trim().isEmpty))
                                ? 'Adresse requise'
                                : null,
                      ),

                      const SizedBox(height: 16),
                      const Text(
                        'Colis & Montant',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: XfyColors.ink,
                        ),
                      ),
                      const SizedBox(height: 8),
                      FormField<List<OrderProductLineItem>>(
                        initialValue: _productLines,
                        validator: (_) => _productLines.isEmpty
                            ? 'Veuillez sélectionner au moins un produit'
                            : null,
                        builder: (field) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (_productLines.isNotEmpty) ...[
                                ..._productLines.asMap().entries.map((entry) {
                                  final idx = entry.key;
                                  final line = entry.value;
                                  final thumb = line.imageUrl ??
                                      _resolveImageForLine(line.name);
                                  final catalogProd =
                                      OrderBundlePricingHelper.resolveProduct(
                                    line,
                                    widget.state.products,
                                  );
                                  final hasSavings = line.appliedSavings > 0.009;
                                  return Container(
                                    margin: const EdgeInsets.only(bottom: 8),
                                    decoration: BoxDecoration(
                                      color: line.appliedBundle != null
                                          ? const Color(0xFFECFDF5)
                                              .withValues(alpha: 0.45)
                                          : XfyColors.surface,
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: line.appliedBundle != null
                                            ? XfyColors.emerald
                                                .withValues(alpha: 0.45)
                                            : XfyColors.border,
                                      ),
                                    ),
                                    child: Column(
                                      children: [
                                        InkWell(
                                          borderRadius:
                                              const BorderRadius.vertical(
                                            top: Radius.circular(14),
                                          ),
                                          onTap: _isAllLocked
                                              ? null
                                              : () async {
                                                  await _openProductsMultiPicker();
                                                  field.didChange(
                                                    List.of(_productLines),
                                                  );
                                                },
                                          child: Padding(
                                            padding: const EdgeInsets.all(10),
                                            child: Row(
                                              children: [
                                                Container(
                                                  width: 44,
                                                  height: 44,
                                                  decoration: BoxDecoration(
                                                    color: XfyColors.canvas,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                      10,
                                                    ),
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
                                                    placeholderIcon: Icons
                                                        .inventory_2_outlined,
                                                  ),
                                                ),
                                                const SizedBox(width: 10),
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      Text(
                                                        line.name,
                                                        maxLines: 2,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: const TextStyle(
                                                          fontSize: 13.5,
                                                          fontWeight:
                                                              FontWeight.w800,
                                                          color: XfyColors.ink,
                                                        ),
                                                      ),
                                                      const SizedBox(height: 2),
                                                      Wrap(
                                                        spacing: 6,
                                                        runSpacing: 2,
                                                        crossAxisAlignment:
                                                            WrapCrossAlignment
                                                                .center,
                                                        children: [
                                                          if (hasSavings)
                                                            Text(
                                                              XfyFormatters
                                                                  .formatTnd(
                                                                line.regularLineTotal,
                                                              ),
                                                              style:
                                                                  const TextStyle(
                                                                fontSize: 11,
                                                                color: XfyColors
                                                                    .inkMuted,
                                                                decoration:
                                                                    TextDecoration
                                                                        .lineThrough,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w600,
                                                              ),
                                                            ),
                                                          Text(
                                                            line.unitPrice > 0
                                                                ? XfyFormatters
                                                                    .formatTnd(
                                                                    line.unitPrice,
                                                                  )
                                                                : 'Appuyer pour modifier',
                                                            style: TextStyle(
                                                              fontSize: 11.5,
                                                              color: hasSavings
                                                                  ? const Color(
                                                                      0xFF059669,
                                                                    )
                                                                  : XfyColors
                                                                      .inkSecondary,
                                                              fontWeight:
                                                                  hasSavings
                                                                      ? FontWeight
                                                                          .w800
                                                                      : FontWeight
                                                                          .w600,
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                if (!_isAllLocked)
                                                  const Icon(
                                                    Icons
                                                        .keyboard_arrow_down_rounded,
                                                    color:
                                                        XfyColors.inkSecondary,
                                                  )
                                                else
                                                  const Icon(
                                                    Icons.lock_outline_rounded,
                                                    size: 16,
                                                    color: XfyColors.inkMuted,
                                                  ),
                                              ],
                                            ),
                                          ),
                                        ),
                                        const Divider(height: 1),
                                        Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 4,
                                          ),
                                          child: Row(
                                            children: [
                                              const Text(
                                                'Quantité',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w700,
                                                  color:
                                                      XfyColors.inkSecondary,
                                                ),
                                              ),
                                              const SizedBox(width: 6),
                                              IconButton(
                                                visualDensity:
                                                    VisualDensity.compact,
                                                onPressed: (!_isAllLocked &&
                                                        line.quantity > 1)
                                                    ? () {
                                                        HapticFeedback
                                                            .selectionClick();
                                                        setState(() {
                                                          line.quantity--;
                                                          _productsModified =
                                                              true;
                                                          _recalculateTotalFromProducts();
                                                        });
                                                      }
                                                    : null,
                                                icon: const Icon(
                                                  Icons
                                                      .remove_circle_outline_rounded,
                                                  size: 20,
                                                ),
                                              ),
                                              Text(
                                                '${line.quantity}',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w800,
                                                  fontSize: 14,
                                                ),
                                              ),
                                              IconButton(
                                                visualDensity:
                                                    VisualDensity.compact,
                                                onPressed: _isAllLocked
                                                    ? null
                                                    : () {
                                                        HapticFeedback
                                                            .selectionClick();
                                                        setState(() {
                                                          line.quantity++;
                                                          _productsModified =
                                                              true;
                                                          _recalculateTotalFromProducts();
                                                        });
                                                      },
                                                icon: Icon(
                                                  Icons
                                                      .add_circle_outline_rounded,
                                                  size: 20,
                                                  color: _isAllLocked
                                                      ? XfyColors.inkMuted
                                                      : XfyColors
                                                          .primaryVibrant,
                                                ),
                                              ),
                                              const Spacer(),
                                              if (line.unitPrice > 0)
                                                Text(
                                                  XfyFormatters.formatTnd(
                                                    line.lineTotal,
                                                  ),
                                                  style: TextStyle(
                                                    fontSize: 12.5,
                                                    fontWeight: FontWeight.w800,
                                                    color: hasSavings
                                                        ? const Color(0xFF059669)
                                                        : XfyColors
                                                            .primaryVibrant,
                                                  ),
                                                ),
                                              if (!_isAllLocked)
                                                IconButton(
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  tooltip: 'Retirer',
                                                  onPressed: () {
                                                    HapticFeedback
                                                        .selectionClick();
                                                    setState(() {
                                                      _productLines
                                                          .removeAt(idx);
                                                      _productsModified = true;
                                                      _recalculateTotalFromProducts();
                                                    });
                                                    field.didChange(
                                                      List.of(_productLines),
                                                    );
                                                  },
                                                  icon: const Icon(
                                                    Icons
                                                        .delete_outline_rounded,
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
                                            line: line,
                                            product: catalogProd,
                                            totalGroupQty:
                                                _groupQuantityForProduct(
                                              catalogProd.id,
                                            ),
                                            readOnly: _isAllLocked,
                                            onSelectBundle: (bundle) =>
                                                _applyBundleTierToLine(
                                              line,
                                              catalogProd,
                                              bundle,
                                            ),
                                          ),
                                      ],
                                    ),
                                  );
                                }),
                              ],
                              if (!_isAllLocked)
                                Material(
                                  color: _productLines.isEmpty
                                    ? XfyColors.surface
                                    : XfyColors.primarySoft
                                        .withValues(alpha: 0.65),
                                borderRadius: BorderRadius.circular(14),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(14),
                                  onTap: () async {
                                    await _openProductsMultiPicker();
                                    field.didChange(List.of(_productLines));
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 13,
                                    ),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: field.hasError
                                            ? XfyColors.rose
                                            : _productLines.isEmpty
                                                ? XfyColors.border
                                                : XfyColors.primaryVibrant
                                                    .withValues(alpha: 0.45),
                                        width: field.hasError ? 1.5 : 1.2,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          _productLines.isEmpty
                                              ? Icons.inventory_2_outlined
                                              : Icons
                                                  .add_shopping_cart_rounded,
                                          size: 20,
                                          color: XfyColors.primaryVibrant,
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            _productLines.isEmpty
                                                ? 'Sélectionner un ou plusieurs produits *'
                                                : 'Ajouter un ou plusieurs autres produits',
                                            style: TextStyle(
                                              fontSize: 13.5,
                                              color: _productLines.isEmpty
                                                  ? XfyColors.inkSecondary
                                                  : XfyColors.primaryDark,
                                              fontWeight: FontWeight.w800,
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
                                            color: _productLines.isEmpty
                                                ? XfyColors.inkSecondary
                                                : XfyColors.primaryVibrant,
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              if (field.hasError)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    left: 12,
                                    top: 4,
                                  ),
                                  child: Text(
                                    field.errorText!,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: XfyColors.rose,
                                    ),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: _totalCtrl,
                        enabled: !_isAllLocked,
                        scrollPadding:
                            const EdgeInsets.fromLTRB(20, 20, 20, 140),
                        onChanged: (_) => _totalManuallyEdited = true,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: _isExchange
                              ? 'Total COD Échange (DT) *'
                              : 'Total COD (DT) *',
                          prefixIcon:
                              const Icon(Icons.payments_outlined, size: 20),
                          helperText: _isExchange
                              ? 'Différence à encaisser au client (0 DT possible pour un échange gratuit)'
                              : (_productLines.isNotEmpty
                                  ? 'Sous-total : ${XfyFormatters.formatTnd(_productLines.fold<double>(0, (s, l) => s + l.lineTotal))}'
                                      '${_totalOfferSavings > 0 ? ' (Économie -${XfyFormatters.formatTnd(_totalOfferSavings)})' : ''}'
                                      ' + Livraison : ${_currentShippingFee == 0 ? 'Gratuite' : XfyFormatters.formatTnd(_currentShippingFee)}'
                                  : null),
                          helperMaxLines: 2,
                        ),
                        validator: (v) {
                          final val = double.tryParse(
                            (v ?? '').trim().replaceAll(',', '.'),
                          );
                          if (val == null || (_isExchange ? val < 0 : val <= 0)) {
                            return _isExchange
                                ? 'Montant >= 0 requis'
                                : 'Montant > 0 requis';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        key: _commentFieldKey,
                        controller: _commentCtrl,
                        focusNode: _commentFocus,
                        enabled: !_isClientLocked,
                        maxLines: 2,
                        minLines: 1,
                        scrollPadding:
                            const EdgeInsets.fromLTRB(20, 20, 20, 140),
                        decoration: InputDecoration(
                          labelText: _isClientLocked
                              ? 'Commentaire livreur (verrouillé)'
                              : 'Commentaire livreur (optionnel)',
                          prefixIcon: const Icon(Icons.notes_rounded, size: 20),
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
