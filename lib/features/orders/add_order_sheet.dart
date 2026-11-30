import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/product_model.dart';
import '../../state/app_state.dart';

class _OrderItemDraft {
  _OrderItemDraft({
    required this.name,
    required this.quantity,
    required this.unitPrice,
  });

  String name;
  int quantity;
  double unitPrice;

  double get lineTotal => unitPrice * quantity;
}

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
  final _productSearchCtrl = TextEditingController();
  final _customProductCtrl = TextEditingController();
  final _customPriceCtrl = TextEditingController();
  final _totalCtrl = TextEditingController();
  final _shippingCtrl = TextEditingController();
  final _villeTextCtrl = TextEditingController();
  final _zoneTextCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _commentCtrl = TextEditingController();

  final List<_OrderItemDraft> _items = [];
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
  bool _isExchange = false;
  bool _saving = false;
  DateTime _targetDate = DateTime.now();

  @override
  void initState() {
    super.initState();
    _targetDate = widget.initialTargetDate ?? DateTime.now();
    final defaultFee = widget.state.storeSettings?.fraisLivraison ?? 7.0;
    _shippingCtrl.text = defaultFee.toStringAsFixed(0);
    _loadDivisions();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _phone2Ctrl.dispose();
    _productSearchCtrl.dispose();
    _customProductCtrl.dispose();
    _customPriceCtrl.dispose();
    _totalCtrl.dispose();
    _shippingCtrl.dispose();
    _villeTextCtrl.dispose();
    _zoneTextCtrl.dispose();
    _addressCtrl.dispose();
    _commentCtrl.dispose();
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

  void _recalculateTotal() {
    if (_manualTotal) return;
    final sub = _items.fold<double>(0, (acc, e) => acc + e.lineTotal);
    final fee =
        double.tryParse(_shippingCtrl.text.trim().replaceAll(',', '.')) ?? 0;
    final total = sub + (sub > 0 ? fee : 0);
    _totalCtrl.text = total > 0 ? total.toStringAsFixed(2) : '';
  }

  Future<void> _addProductFromCatalog(ProductModel product) async {
    HapticFeedback.selectionClick();
    String label = product.nom;
    double price = product.price;

    // Si le produit a des variantes, proposer la sélection de variante (comme sur le Web!)
    if (product.variants.isNotEmpty) {
      final chosen = await showModalBottomSheet<ProductVariantModel>(
        context: context,
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Choisir variante — ${product.nom}',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: product.variants.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (_, i) {
                      final v = product.variants[i];
                      final vPrice = v.price > 0 ? v.price : product.price;
                      return ListTile(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: const BorderSide(color: XfyColors.border),
                        ),
                        title: Text(
                          v.label,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text('Stock : ${v.stock}'),
                        trailing: Text(
                          XfyFormatters.formatTnd(vPrice),
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            color: XfyColors.primaryVibrant,
                          ),
                        ),
                        onTap: () => Navigator.pop(ctx, v),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      if (chosen == null) return;
      label = '${product.nom} (${chosen.label})';
      price = chosen.price > 0 ? chosen.price : product.price;
    }

    setState(() {
      final idx = _items.indexWhere((e) => e.name == label);
      if (idx >= 0) {
        _items[idx].quantity++;
      } else {
        _items.add(
          _OrderItemDraft(
            name: label,
            quantity: 1,
            unitPrice: price,
          ),
        );
      }
      _recalculateTotal();
    });
  }

  void _addCustomLine() {
    final name = _customProductCtrl.text.trim();
    if (name.isEmpty) return;
    final price =
        double.tryParse(_customPriceCtrl.text.trim().replaceAll(',', '.')) ?? 0;
    HapticFeedback.selectionClick();
    setState(() {
      _items.add(_OrderItemDraft(name: name, quantity: 1, unitPrice: price));
      _customProductCtrl.clear();
      _customPriceCtrl.clear();
      _recalculateTotal();
    });
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    // Si l'utilisateur a tapé un produit libre sans appuyer sur "+", l'ajouter automatiquement
    if (_items.isEmpty && _customProductCtrl.text.trim().isNotEmpty) {
      _addCustomLine();
    }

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
      final fee =
          double.tryParse(_shippingCtrl.text.trim().replaceAll(',', '.')) ?? 0;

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
        exchange: _isExchange,
        targetDate: _targetDate,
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
    final q = _productSearchCtrl.text.trim().toLowerCase();
    final catalog = widget.state.products
        .where((p) => q.isEmpty || p.nom.toLowerCase().contains(q))
        .take(18)
        .toList();

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.92,
      minChildSize: 0.65,
      maxChildSize: 0.97,
      builder: (context, scrollCtrl) {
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
                padding: const EdgeInsets.fromLTRB(20, 12, 12, 10),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Nouvelle commande',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: XfyColors.ink,
                        ),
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
              Expanded(
                child: Form(
                  key: _formKey,
                  child: ListView(
                    controller: scrollCtrl,
                    padding: EdgeInsets.fromLTRB(
                      20,
                      14,
                      20,
                      MediaQuery.of(context).viewInsets.bottom + 24,
                    ),
                    children: [
                      // 1. Client
                      TextFormField(
                        controller: _nameCtrl,
                        textCapitalization: TextCapitalization.words,
                        decoration: const InputDecoration(
                          labelText: 'Nom du client *',
                          prefixIcon: Icon(Icons.person_outline_rounded),
                        ),
                        validator: (v) =>
                            (v == null || v.trim().isEmpty) ? 'Requis' : null,
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _phoneCtrl,
                              keyboardType: TextInputType.phone,
                              decoration: const InputDecoration(
                                labelText: 'Téléphone *',
                                prefixIcon: Icon(Icons.phone_outlined),
                              ),
                              validator: (v) => (v == null || v.trim().length < 8)
                                  ? '8 chiffres min'
                                  : null,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextFormField(
                              controller: _phone2Ctrl,
                              keyboardType: TextInputType.phone,
                              decoration: const InputDecoration(
                                labelText: 'Téléphone 2',
                              ),
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 16),

                      // 2. Produits (Multi-produits + Catalogue + Variantes)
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
                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: XfyColors.primarySoft.withValues(alpha: 0.45),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: XfyColors.primaryVibrant
                                    .withValues(alpha: 0.25),
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        item.name,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 13,
                                        ),
                                      ),
                                      Text(
                                        '${XfyFormatters.formatTnd(item.unitPrice)} × ${item.quantity} = ${XfyFormatters.formatTnd(item.lineTotal)}',
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          color: XfyColors.inkSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => setState(() {
                                    if (item.quantity > 1) {
                                      item.quantity--;
                                    } else {
                                      _items.removeAt(idx);
                                    }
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
                                    _recalculateTotal();
                                  }),
                                  icon: const Icon(
                                    Icons.add_circle_outline_rounded,
                                    size: 20,
                                    color: XfyColors.primaryVibrant,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }),
                        const SizedBox(height: 6),
                      ],

                      if (widget.state.products.isNotEmpty) ...[
                        TextField(
                          controller: _productSearchCtrl,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            hintText: 'Rechercher dans le catalogue...',
                            prefixIcon: Icon(Icons.search_rounded, size: 19),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 40,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: catalog.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 8),
                            itemBuilder: (_, i) {
                              final p = catalog[i];
                              return ActionChip(
                                backgroundColor: XfyColors.surface,
                                side: const BorderSide(color: XfyColors.border),
                                avatar: const Icon(
                                  Icons.add_rounded,
                                  size: 16,
                                  color: XfyColors.primaryVibrant,
                                ),
                                label: Text(
                                  '${p.nom} (${XfyFormatters.formatTnd(p.price)})',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                onPressed: () => _addProductFromCatalog(p),
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],

                      // Saisie libre d'un produit additionnel
                      Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: TextField(
                              controller: _customProductCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Ou produit libre',
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            flex: 2,
                            child: TextField(
                              controller: _customPriceCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              decoration: const InputDecoration(
                                labelText: 'Prix (DT)',
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          IconButton.filled(
                            style: IconButton.styleFrom(
                              backgroundColor: XfyColors.primaryVibrant,
                              foregroundColor: Colors.white,
                            ),
                            onPressed: _addCustomLine,
                            icon: const Icon(Icons.add_rounded, size: 20),
                          ),
                        ],
                      ),

                      const SizedBox(height: 14),

                      // 3. Frais livraison & Total
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _shippingCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              onChanged: (_) => setState(_recalculateTotal),
                              decoration: const InputDecoration(
                                labelText: 'Frais livraison (DT)',
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextFormField(
                              controller: _totalCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              onChanged: (_) => _manualTotal = true,
                              decoration: const InputDecoration(
                                labelText: 'Total (DT) *',
                              ),
                              validator: (v) {
                                final d = double.tryParse(
                                  (v ?? '').replaceAll(',', '.'),
                                );
                                if (d == null || d < 0) return 'Invalide';
                                return null;
                              },
                            ),
                          ),
                        ],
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
                        controller: _addressCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Adresse complète',
                          prefixIcon: Icon(Icons.home_outlined),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: _commentCtrl,
                        maxLines: 2,
                        decoration: const InputDecoration(
                          labelText: 'Commentaire / Note',
                          prefixIcon: Icon(Icons.notes_rounded),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'Commande d\'échange',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        value: _isExchange,
                        onChanged: (v) => setState(() => _isExchange = v),
                      ),
                      const SizedBox(height: 14),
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
    );
  }
}
