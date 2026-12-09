import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/order_model.dart';
import '../../state/app_state.dart';
import '../widgets/status_badge.dart';
import '../widgets/xfy_image.dart';
import 'order_web_tools.dart';
import 'send_to_delivery_sheet.dart';

class OrderDetailSheet extends StatefulWidget {
  const OrderDetailSheet({
    super.key,
    required this.state,
    required this.order,
  });

  final AppState state;
  final OrderModel order;

  @override
  State<OrderDetailSheet> createState() => _OrderDetailSheetState();
}

class _OrderDetailSheetState extends State<OrderDetailSheet> {
  late OrderModel _order;
  late TextEditingController _commentCtrl;
  final FocusNode _commentFocus = FocusNode();
  final GlobalKey _commentFieldKey = GlobalKey();
  bool _isSaving = false;
  bool _isRefreshingCarrier = false;

  /// Images résolues par nom de produit/variante (catalogue local priorisant la variante + fallback API `/produits/nom`).
  final Map<String, String> _productImages = {};

  @override
  void initState() {
    super.initState();
    _order = widget.order;
    _commentCtrl = TextEditingController(text: _order.commentaire ?? '');
    _commentFocus.addListener(_onCommentFocusChanged);
    _resolveProductImages();
    if (_order.hasBordereau) {
      _refreshCarrierStatus(silent: true);
    }
  }

  void _onCommentFocusChanged() {
    if (!_commentFocus.hasFocus) return;
    Future<void>.delayed(const Duration(milliseconds: 280), () {
      final ctx = _commentFieldKey.currentContext;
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

  @override
  void dispose() {
    _commentFocus.removeListener(_onCommentFocusChanged);
    _commentFocus.dispose();
    _commentCtrl.dispose();
    super.dispose();
  }

  Future<void> _resolveProductImages() async {
    if (widget.state.products.isEmpty) {
      try {
        await widget.state.refreshProducts(silent: true);
      } catch (_) {}
    }
    if (!mounted) return;

    final items = _order.parsedLineItems;
    final storeId = _order.storeId ?? widget.state.selectedStore?.id ?? 0;

    for (final item in items) {
      final match = widget.state.resolveCatalogImageMatch(item.name);
      if (match.imageUrl != null) {
        _productImages[item.name] = match.imageUrl!;
      } else if (storeId > 0) {
        final fetched = await widget.state.api
            .getProductImageByName(item.name, storeId);
        if (fetched != null && mounted) {
          setState(() => _productImages[item.name] = fetched);
        }
      }
    }
    if (mounted && _productImages.isNotEmpty) {
      setState(() {});
    }
  }

  Future<void> _refreshCarrierStatus({bool silent = false}) async {
    if (_isRefreshingCarrier || !_order.hasBordereau) return;
    if (!silent) {
      HapticFeedback.selectionClick();
    }
    setState(() => _isRefreshingCarrier = true);
    try {
      final updated = await widget.state.refreshOrderCarrierStatus(_order);
      if (!mounted) return;
      setState(() => _order = updated);
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              updated.hasCarrierStatus
                  ? 'Suivi livraison : ${updated.carrierStatusLabel}'
                  : 'Statut transporteur vérifié',
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted || silent) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: XfyColors.rose, content: Text('Erreur : $e')),
      );
    } finally {
      if (mounted) setState(() => _isRefreshingCarrier = false);
    }
  }

  void _syncOrderFromState() {
    for (final o in widget.state.orders) {
      if (o.id == _order.id) {
        if (mounted) {
          setState(() {
            _order = o;
            _commentCtrl.text = _order.commentaire ?? '';
          });
        }
        return;
      }
    }
  }

  Future<void> _updateStatus(String newStatus) async {
    if (_isSaving || newStatus == _order.normalizedStatus) return;
    if (!_order.isStatusOptionAllowed(newStatus)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: XfyColors.amber,
          content: Text(
            _order.hasBordereau
                ? 'Impossible de repasser une commande déjà expédiée en « ${XfyFormatters.statusMeta(newStatus).label} ».'
                : 'Le statut de cette commande est verrouillé.',
          ),
        ),
      );
      return;
    }
    HapticFeedback.selectionClick();

    // Exact Web confirmation lors du passage à Encaissée (compte comme livrée dans les stats)
    if (newStatus == 'encaissee') {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Confirmer l\'encaissement ?'),
          content: Text(
            'Passer la commande ${_order.displayCode} en "Encaissée" ? Elle sera comptabilisée comme livrée dans vos statistiques.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF059669),
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Confirmer'),
            ),
          ],
        ),
      );
      if (confirm != true || !mounted) return;
    }

    // Exact Web confirmation & annulation transporteur (Navex, First, X-Delivery, Cosmos) si bordereau existant
    bool cancelAtCarrier = false;
    if (newStatus == 'annulee' && _order.hasBordereau) {
      final carrierName = _order.formattedCarrierName ?? 'la société de livraison';
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Annuler la commande & le colis ?'),
          content: Text(
            'Cette commande a un bordereau (${_order.numeroBordereau}). L\'annulation va également annuler le colis auprès de $carrierName si supporté.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Retour'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: XfyColors.rose),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Confirmer l\'annulation'),
            ),
          ],
        ),
      );
      if (confirm != true || !mounted) return;
      cancelAtCarrier = true;
    }

    setState(() => _isSaving = true);
    try {
      final OrderModel updated;
      if (cancelAtCarrier) {
        updated = await widget.state.cancelOrderWithCarrier(_order);
      } else {
        updated = await widget.state.updateOrderStatus(
          _order,
          newStatus,
          newComment: _commentCtrl.text.trim(),
        );
      }
      if (!mounted) return;
      setState(() => _order = updated);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            cancelAtCarrier
                ? 'Commande ${_order.displayCode} annulée (transporteur notifié)'
                : 'Statut mis à jour : ${XfyFormatters.statusMeta(newStatus).label}',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: XfyColors.rose, content: Text('Erreur : $e')),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _saveComment() async {
    if (_order.isClientAndAddressLocked) return;
    setState(() => _isSaving = true);
    try {
      final updated = await widget.state.updateOrderStatus(
        _order,
        _order.normalizedStatus,
        newComment: _commentCtrl.text.trim(),
      );
      if (!mounted) return;
      setState(() => _order = updated);
      FocusScope.of(context).unfocus();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Note enregistrée')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: XfyColors.rose, content: Text('Erreur : $e')),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _openDeliveryOrEditSheet({
    required bool dispatchMode,
    String? initialCarrier,
  }) async {
    if (dispatchMode && _order.hasBordereau) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: XfyColors.amber,
          content: Text(
            'Cette commande existe déjà chez la société de livraison.',
          ),
        ),
      );
      return;
    }
    if (!dispatchMode && _order.isLockedForEdit) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: XfyColors.amber,
          content: Text(
            _order.editLockReason ??
                'Cette commande ne peut plus être modifiée.',
          ),
        ),
      );
      return;
    }
    HapticFeedback.selectionClick();
    final result =
        await showModalBottomSheet<({OrderModel order, String message})>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => SendToDeliverySheet(
        state: widget.state,
        order: _order,
        dispatchMode: dispatchMode,
        initialCarrier: initialCarrier,
      ),
    );
    if (result != null && mounted) {
      setState(() {
        _order = result.order;
        _commentCtrl.text = _order.commentaire ?? '';
      });
      _resolveProductImages();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: XfyColors.emerald,
          content: Text(result.message),
        ),
      );
    }
  }

  Future<void> _confirmDelete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Supprimer la commande ?'),
        content: Text(
          'Voulez-vous vraiment supprimer la commande ${_order.displayCode} de ${_order.nom} ?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: XfyColors.rose,
              minimumSize: const Size(0, 42),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.state.deleteOrder(_order);
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Commande ${_order.displayCode} supprimée')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: XfyColors.rose, content: Text('Erreur : $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final carriers = widget.state.deliveryCompanies;
    final missingFields = _order.missingDeliveryFields;
    final lineItems = _order.parsedLineItems;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    // N'afficher la tuile "Capture commande" séparée que si c'est une vraie capture client
    // (ou si aucune image produit/variante n'a été résolue), afin d'éviter les doublons
    // et de ne jamais afficher la photo générale d'un produit à côté de la variante choisie.
    final captureSrc = _order.captureSource;
    final isRealCapture = AppState.isCustomerCaptureSource(_order);
    final showCaptureTile = captureSrc != null &&
        (_productImages.isEmpty ||
            (isRealCapture && !_productImages.values.contains(captureSrc)));
    final hasAnyMedia = showCaptureTile || _productImages.isNotEmpty;

    return AnimatedPadding(
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: bottomInset),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: bottomInset > 0 ? 0.94 : 0.88,
        minChildSize: 0.55,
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
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              if (_order.parsedColor != null) ...[
                                Container(
                                  width: 12,
                                  height: 12,
                                  margin: const EdgeInsets.only(right: 7),
                                  decoration: BoxDecoration(
                                    color: _order.parsedColor,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: Colors.black.withValues(alpha: 0.18),
                                    ),
                                  ),
                                ),
                              ],
                              Flexible(
                                child: Text(
                                  'Commande ${_order.displayCode}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 18.5,
                                    fontWeight: FontWeight.w800,
                                    color: XfyColors.ink,
                                    letterSpacing: -0.3,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                _order.shortDateLabel,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: XfyColors.inkSecondary,
                                ),
                              ),
                              OrderEmitterBadge(order: _order, compact: true),
                            ],
                          ),
                        ],
                      ),
                    ),
                    StatusBadge(
                      status: _order.normalizedStatus,
                    ),
                    if (!_order.isLockedForEdit)
                      IconButton(
                        tooltip: _order.isExchangeOrder
                            ? 'Modifier produit / total'
                            : 'Modifier',
                        onPressed: () =>
                            _openDeliveryOrEditSheet(dispatchMode: false),
                        icon: const Icon(
                          Icons.edit_outlined,
                          size: 21,
                          color: XfyColors.primaryVibrant,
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
                child: ListView(
                  controller: scrollCtrl,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.manual,
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
                  children: [
                    // 1. Suivi Société de Livraison (statut transporteur + bordereau + refresh live)
                    if (_order.hasBordereau || _order.hasCarrierStatus) ...[
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: XfyColors.primarySoft.withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: XfyColors.primaryVibrant
                                .withValues(alpha: 0.25),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.local_shipping_rounded,
                                  size: 18,
                                  color: XfyColors.primaryVibrant,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Suivi société de livraison${_order.formattedCarrierName != null ? ' (${_order.formattedCarrierName})' : ''}',
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: XfyColors.primaryDark,
                                    ),
                                  ),
                                ),
                                if (_order.hasBordereau)
                                  TextButton.icon(
                                    style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      foregroundColor: XfyColors.primaryVibrant,
                                    ),
                                    onPressed: _isRefreshingCarrier
                                        ? null
                                        : () => _refreshCarrierStatus(),
                                    icon: _isRefreshingCarrier
                                        ? const SizedBox(
                                            width: 14,
                                            height: 14,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(
                                            Icons.sync_rounded,
                                            size: 17,
                                          ),
                                    label: const Text(
                                      'Actualiser',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (_order.hasCarrierStatus)
                                  CarrierStatusPill(
                                    carrierStatus: _order.carrierStatusLabel!,
                                    carrierName: _order.formattedCarrierName,
                                  )
                                else
                                  const CarrierStatusPill(
                                    carrierStatus: 'En attente de synchronisation',
                                  ),
                                if (_order.hasBordereau)
                                  GestureDetector(
                                    onTap: () {
                                      Clipboard.setData(
                                        ClipboardData(
                                          text: _order.numeroBordereau!,
                                        ),
                                      );
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        const SnackBar(
                                          content: Text('N° Bordereau copié'),
                                        ),
                                      );
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 9,
                                        vertical: 5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: XfyColors.surface,
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: XfyColors.border,
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            Icons.qr_code_2_rounded,
                                            size: 14,
                                            color: XfyColors.indigo,
                                          ),
                                          const SizedBox(width: 5),
                                          Text(
                                            _order.numeroBordereau!,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w800,
                                              color: XfyColors.indigo,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],

                    // 2. Capture d'écran & Images des produits (zoom plein écran au tap)
                    if (hasAnyMedia) ...[
                      const Text(
                        'Capture & Photos des produits',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: XfyColors.ink,
                        ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 118,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          children: [
                            if (showCaptureTile)
                              _MediaPreviewTile(
                                source: captureSrc,
                                label: 'Capture commande',
                                badge: 'Capture',
                                badgeColor: const Color(0xFFFF6600),
                                onTap: () => showXfyImageLightbox(
                                  context,
                                  source: captureSrc,
                                  title: 'Capture • Commande ${_order.displayCode}',
                                  subtitle: _order.nom,
                                ),
                              ),
                            ...lineItems
                                .where((item) =>
                                    _productImages.containsKey(item.name))
                                .map((item) {
                              final src = _productImages[item.name]!;
                              return _MediaPreviewTile(
                                source: src,
                                label: item.name,
                                badge: '×${item.quantity}',
                                badgeColor: XfyColors.primaryVibrant,
                                onTap: () => showXfyImageLightbox(
                                  context,
                                  source: src,
                                  title: item.name,
                                  subtitle:
                                      'Qté : ${item.quantity}${item.unitPrice > 0 ? ' • ${XfyFormatters.formatTnd(item.unitPrice)}' : ''}',
                                ),
                              );
                            }),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],

                    // 3. Client & Call / WhatsApp
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: XfyColors.canvas,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: XfyColors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              CircleAvatar(
                                backgroundColor: XfyColors.primarySoft,
                                foregroundColor: XfyColors.primary,
                                child: Text(
                                  _order.nom.isNotEmpty
                                      ? _order.nom[0].toUpperCase()
                                      : 'C',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w800),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _order.nom,
                                      style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w800,
                                        color: XfyColors.ink,
                                      ),
                                    ),
                                    if (_order.phoneNumber.isNotEmpty)
                                      GestureDetector(
                                        onTap: () {
                                          Clipboard.setData(
                                            ClipboardData(
                                                text: _order.phoneNumber),
                                          );
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(
                                            const SnackBar(
                                              content: Text('Numéro copié'),
                                            ),
                                          );
                                        },
                                        child: Text(
                                          _order.phone2 != null &&
                                                  _order.phone2!.isNotEmpty
                                              ? '${_order.phoneNumber} • ${_order.phone2}'
                                              : _order.phoneNumber,
                                          style: const TextStyle(
                                            fontSize: 13.5,
                                            color: XfyColors.inkSecondary,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: FilledButton.icon(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: XfyColors.primaryBlue,
                                    minimumSize: const Size(0, 44),
                                  ),
                                  onPressed: _order.phoneNumber.isEmpty
                                      ? null
                                      : () => XfyFormatters.launchPhoneCall(
                                            _order.phoneNumber,
                                          ),
                                  icon: const Icon(Icons.call_rounded, size: 18),
                                  label: const Text('Appeler'),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: FilledButton.icon(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: const Color(0xFF16A34A),
                                    minimumSize: const Size(0, 44),
                                  ),
                                  onPressed: _order.phoneNumber.isEmpty
                                      ? null
                                      : () => showQuickMessagesSheet(
                                            context,
                                            widget.state,
                                            _order,
                                          ),
                                  icon: const Icon(Icons.chat_rounded, size: 18),
                                  label: const Text('WhatsApp'),
                                ),
                              ),
                            ],
                          ),
                          if (_order.clientAlertMessage != null) ...[
                            const SizedBox(height: 10),
                            Builder(
                              builder: (_) {
                                final risky = (_order.clientReturnedOrders ?? 0) >
                                        0 ||
                                    (_order.clientCancelledOrders ?? 0) > 0;
                                return Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: risky
                                        ? XfyColors.roseSoft
                                        : XfyColors.emeraldSoft,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: (risky
                                              ? XfyColors.rose
                                              : XfyColors.emerald)
                                          .withValues(alpha: 0.35),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        risky
                                            ? Icons.warning_amber_rounded
                                            : Icons.verified_user_outlined,
                                        size: 16,
                                        color: risky
                                            ? XfyColors.rose
                                            : XfyColors.emerald,
                                      ),
                                      const SizedBox(width: 7),
                                      Expanded(
                                        child: Text(
                                          _order.clientAlertMessage!,
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: risky
                                                ? XfyColors.rose
                                                : const Color(0xFF065F46),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ],
                        ],
                      ),
                    ),

                    const SizedBox(height: 12),

                    // 3b. Outils Web Commande (Couleur en premier, puis Déplacer, Échange, Bordereau, Pickup First)
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _DetailToolChip(
                          icon: Icons.palette_outlined,
                          label: 'Couleur',
                          color: const Color(0xFF7C3AED),
                          swatchColor: _order.parsedColor,
                          onTap: () async {
                            final changed = await showColorPaletteSheet(
                              context,
                              widget.state,
                              [_order],
                            );
                            if (changed) _syncOrderFromState();
                          },
                        ),
                        _DetailToolChip(
                          icon: Icons.event_repeat_rounded,
                          label: 'Déplacer',
                          color: XfyColors.primaryVibrant,
                          onTap: () async {
                            final moved = await showMoveOrdersDateSheet(
                              context,
                              widget.state,
                              [_order],
                            );
                            if (moved != null) _syncOrderFromState();
                          },
                        ),
                        _DetailToolChip(
                          icon: Icons.swap_horiz_rounded,
                          label: _order.isExchangeOrder
                              ? 'Échange ✓'
                              : 'Marquer Échange',
                          color: const Color(0xFFD97706),
                          onTap: () async {
                            final res = await showExchangeActionsSheet(
                              context,
                              widget.state,
                              [_order],
                            );
                            if (!mounted) return;
                            if (res.createdExchange != null) {
                              setState(() {
                                _order = res.createdExchange!;
                                _commentCtrl.text = _order.commentaire ?? '';
                              });
                              _resolveProductImages();
                            } else if (res.changed) {
                              _syncOrderFromState();
                            }
                          },
                        ),
                        if (_order.hasBordereau)
                          _DetailToolChip(
                            icon: Icons.picture_as_pdf_outlined,
                            label: 'Bordereau',
                            color: const Color(0xFF0284C7),
                            onTap: () => OrderWebTools.downloadAndShareBordereaux(
                              context,
                              widget.state,
                              [_order],
                            ),
                          ),
                        if (_order.hasBordereau &&
                            (_order.deliveryCompany ?? '')
                                .toLowerCase()
                                .contains('first'))
                          _DetailToolChip(
                            icon: Icons.local_shipping_outlined,
                            label: 'Pickup First',
                            color: const Color(0xFF059669),
                            onTap: () => OrderWebTools.createAndPrintFirstPickup(
                              context,
                              widget.state,
                              [_order],
                            ),
                          ),
                      ],
                    ),

                    const SizedBox(height: 14),

                    // 4. Expédier à la société de livraison (avec détection champs manquants)
                    if (_order.canDispatchToCarrier) ...[
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: missingFields.isNotEmpty
                              ? XfyColors.amberSoft.withValues(alpha: 0.7)
                              : XfyColors.indigoSoft.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: (missingFields.isNotEmpty
                                    ? XfyColors.amber
                                    : XfyColors.indigo)
                                .withValues(alpha: 0.35),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  missingFields.isNotEmpty
                                      ? Icons.edit_location_alt_rounded
                                      : Icons.local_shipping_rounded,
                                  size: 20,
                                  color: missingFields.isNotEmpty
                                      ? XfyColors.amber
                                      : XfyColors.indigo,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    missingFields.isNotEmpty
                                        ? 'Champs manquants avant expédition'
                                        : 'Prêt à envoyer à la société de livraison',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: missingFields.isNotEmpty
                                          ? const Color(0xFF92400E)
                                          : XfyColors.indigo,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (missingFields.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                'À compléter : ${missingFields.join(' • ')}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF92400E),
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: XfyColors.primaryVibrant,
                                  foregroundColor: Colors.white,
                                  minimumSize: const Size.fromHeight(46),
                                ),
                                onPressed: () => _openDeliveryOrEditSheet(
                                  dispatchMode: true,
                                ),
                                icon: const Icon(
                                  Icons.send_rounded,
                                  size: 18,
                                ),
                                label: Text(
                                  missingFields.isNotEmpty
                                      ? 'Compléter & Envoyer au transporteur'
                                      : (carriers.length == 1
                                          ? 'Vérifier & Envoyer à ${OrderModel.formatCarrierLabel(carriers.first)}'
                                          : 'Envoyer à la société de livraison'),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],

                    // 5. Details Card
                    _DetailSection(
                      title: 'Détails & Livraison',
                      onEdit: _order.isLockedForEdit
                          ? null
                          : () => _openDeliveryOrEditSheet(dispatchMode: false),
                      editLabel: _order.isExchangeOrder
                          ? 'Modifier produit / total'
                          : 'Modifier',
                      lockedBadge: _order.isLockedForEdit
                          ? (_order.hasBordereau
                              ? 'Expédiée • Verrouillée'
                              : 'Verrouillée')
                          : null,
                      children: [
                        if (_order.hasBordereau)
                          Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: XfyColors.canvas,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: XfyColors.border),
                            ),
                            child: const Row(
                              children: [
                                Icon(
                                  Icons.lock_outline_rounded,
                                  size: 15,
                                  color: XfyColors.inkSecondary,
                                ),
                                SizedBox(width: 7),
                                Expanded(
                                  child: Text(
                                    'Déjà envoyée à la société de livraison — modification verrouillée comme sur le Web.',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: XfyColors.inkSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          )
                        else if (_order.isExchangeOrder)
                          Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: XfyColors.amberSoft,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: XfyColors.amber.withValues(alpha: 0.4),
                              ),
                            ),
                            child: const Row(
                              children: [
                                Icon(
                                  Icons.swap_horiz_rounded,
                                  size: 16,
                                  color: Color(0xFFB45309),
                                ),
                                SizedBox(width: 7),
                                Expanded(
                                  child: Text(
                                    'Commande d\'Échange : client et adresse verrouillés ; seuls les produits, quantités et le total COD sont modifiables.',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF92400E),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        _DetailRow(
                          label: 'Créée par',
                          value: _order.displayEmitter,
                        ),
                        _DetailRow(
                          label: 'Produit(s)',
                          value: _order.produit ?? 'Non renseigné',
                        ),
                        if (_order.quantite != null &&
                            _order.quantite!.isNotEmpty)
                          _DetailRow(label: 'Quantité', value: _order.quantite!),
                        _DetailRow(
                          label: 'Total',
                          value: XfyFormatters.formatTnd(_order.effectiveTotal),
                          bold: true,
                        ),
                        if (_order.fraisLivraison != null &&
                            _order.fraisLivraison! > 0)
                          _DetailRow(
                            label: 'Frais de livraison',
                            value:
                                XfyFormatters.formatTnd(_order.fraisLivraison),
                          ),
                        _DetailRow(
                          label: 'Localisation',
                          value: _order.locationLabel,
                        ),
                        if (_order.adresse != null &&
                            _order.adresse!.trim().isNotEmpty)
                          _DetailRow(label: 'Adresse', value: _order.adresse!),
                        if (_order.exchange)
                          const _DetailRow(
                            label: 'Type colis',
                            value: 'Échange',
                          ),
                        if (_order.oldBordereau != null &&
                            _order.oldBordereau!.trim().isNotEmpty)
                          _DetailRow(
                            label: 'Ancien bordereau',
                            value: _order.oldBordereau!,
                            copyable: true,
                          ),
                        if (_order.exchangePrice != null)
                          _DetailRow(
                            label: 'Prix échange',
                            value:
                                XfyFormatters.formatTnd(_order.exchangePrice),
                          ),
                        if (_order.exchangeComment != null &&
                            _order.exchangeComment!.trim().isNotEmpty)
                          _DetailRow(
                            label: 'Note échange',
                            value: _order.exchangeComment!,
                          ),
                        if (_order.hasBordereau)
                          _DetailRow(
                            label: 'N° Bordereau',
                            value: _order.numeroBordereau!,
                            copyable: true,
                          ),
                        if (_order.formattedCarrierName != null)
                          _DetailRow(
                            label: 'Transporteur',
                            value: _order.formattedCarrierName!,
                          ),
                        if (_order.hasCarrierStatus)
                          _DetailRow(
                            label: 'Statut livraison',
                            value: _order.carrierStatusLabel!,
                          ),
                      ],
                    ),

                    const SizedBox(height: 18),

                    // 6. Change Status Pills (exact Web XFY statutOptions)
                    const Text(
                      'Changer le statut XFY',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: XfyColors.ink,
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (_order.isStatusChangeLocked) ...[
                      Row(
                        children: [
                          StatusBadge(
                            status: _order.isCancelledLikeWeb
                                ? 'annulee'
                                : _order.normalizedStatus,
                          ),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              'Statut verrouillé comme sur le Web.',
                              style: TextStyle(
                                fontSize: 12,
                                color: XfyColors.inkSecondary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ] else ...[
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: XfyFormatters.selectableStatuses.map((meta) {
                          final active = _order.normalizedStatus == meta.key;
                          final allowed = _order.isStatusOptionAllowed(meta.key);
                          return Opacity(
                            opacity: allowed ? 1.0 : 0.35,
                            child: ChoiceChip(
                              selected: active,
                              showCheckmark: false,
                              avatar: Icon(
                                meta.icon,
                                size: 16,
                                color: active ? Colors.white : meta.color,
                              ),
                              label: Text(meta.label),
                              selectedColor: meta.color,
                              backgroundColor: meta.bgColor,
                              side: BorderSide(
                                color:
                                    active ? meta.color : Colors.transparent,
                              ),
                              labelStyle: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: active ? Colors.white : meta.color,
                              ),
                              onSelected: (_isSaving || !allowed)
                                  ? null
                                  : (_) => _updateStatus(meta.key),
                            ),
                          );
                        }).toList(),
                      ),
                      if (_order.hasBordereau) ...[
                        const SizedBox(height: 6),
                        const Text(
                          'Commande expédiée : retour en « En cours » ou « Pas de réponse » désactivé.',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: XfyColors.inkSecondary,
                          ),
                        ),
                      ],
                    ],

                    const SizedBox(height: 20),

                    // 7. Comment / Note
                    Row(
                      children: [
                        const Text(
                          'Note interne / Commentaire',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: XfyColors.ink,
                          ),
                        ),
                        if (_order.isClientAndAddressLocked) ...[
                          const SizedBox(width: 6),
                          const Icon(
                            Icons.lock_outline_rounded,
                            size: 15,
                            color: XfyColors.inkMuted,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      key: _commentFieldKey,
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _commentCtrl,
                            focusNode: _commentFocus,
                            enabled: !_order.isClientAndAddressLocked,
                            maxLines: 2,
                            minLines: 1,
                            scrollPadding:
                                const EdgeInsets.fromLTRB(20, 20, 20, 140),
                            decoration: InputDecoration(
                              hintText: _order.isClientAndAddressLocked
                                  ? 'Commentaire verrouillé'
                                  : 'Ajouter une note (ex: rappeler à 14h)...',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(
                          style: IconButton.styleFrom(
                            backgroundColor: XfyColors.primary,
                            foregroundColor: Colors.white,
                            fixedSize: const Size(48, 48),
                          ),
                          onPressed:
                              (_isSaving || _order.isClientAndAddressLocked)
                                  ? null
                                  : _saveComment,
                          icon: const Icon(Icons.check_rounded),
                        ),
                      ],
                    ),

                    if (!_order.hasBordereau) ...[
                      const SizedBox(height: 24),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: XfyColors.rose,
                        ),
                        onPressed: _confirmDelete,
                        icon: const Icon(Icons.delete_outline_rounded, size: 19),
                        label: const Text(
                          'Supprimer cette commande',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ],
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

class _MediaPreviewTile extends StatelessWidget {
  const _MediaPreviewTile({
    required this.source,
    required this.label,
    required this.badge,
    required this.badgeColor,
    required this.onTap,
  });

  final String source;
  final String label;
  final String badge;
  final Color badgeColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 10),
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 104,
          decoration: BoxDecoration(
            color: XfyColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: XfyColors.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    XfySmartImage(
                      source: source,
                      fit: BoxFit.cover,
                      cacheWidth: 240,
                      cacheHeight: 240,
                    ),
                    Positioned(
                      top: 5,
                      left: 5,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: badgeColor.withValues(alpha: 0.92),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          badge,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      right: 4,
                      bottom: 4,
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.52),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Icon(
                          Icons.zoom_in_rounded,
                          size: 13,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: XfyColors.ink,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DetailSection extends StatelessWidget {
  const _DetailSection({
    required this.title,
    required this.children,
    this.onEdit,
    this.editLabel = 'Modifier',
    this.lockedBadge,
  });

  final String title;
  final List<Widget> children;
  final VoidCallback? onEdit;
  final String editLabel;
  final String? lockedBadge;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: XfyColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: XfyColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: XfyColors.inkSecondary,
                  ),
                ),
              ),
              if (onEdit != null)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: XfyColors.primaryVibrant,
                  ),
                  onPressed: onEdit,
                  icon: const Icon(Icons.edit_outlined, size: 15),
                  label: Text(
                    editLabel,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                )
              else if (lockedBadge != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: XfyColors.canvas,
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(color: XfyColors.border),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.lock_outline_rounded,
                        size: 12,
                        color: XfyColors.inkSecondary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        lockedBadge!,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: XfyColors.inkSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          ...children,
        ],
      ),
    );
  }
}

class _DetailToolChip extends StatelessWidget {
  const _DetailToolChip({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.swatchColor,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  final Color? swatchColor;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(11),
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.09),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: color.withValues(alpha: 0.25)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (swatchColor != null) ...[
              Container(
                width: 11,
                height: 11,
                decoration: BoxDecoration(
                  color: swatchColor,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.black26),
                ),
              ),
              const SizedBox(width: 6),
            ] else ...[
              Icon(icon, size: 15, color: color),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.label,
    required this.value,
    this.bold = false,
    this.copyable = false,
  });

  final String label;
  final String value;
  final bool bold;
  final bool copyable;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 112,
            child: Text(
              label,
              style:
                  const TextStyle(fontSize: 13, color: XfyColors.inkSecondary),
            ),
          ),
          Expanded(
            child: GestureDetector(
              onTap: copyable
                  ? () {
                      Clipboard.setData(ClipboardData(text: value));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Copié dans le presse-papiers'),
                        ),
                      );
                    }
                  : null,
              child: Text(
                value,
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: bold ? 15 : 13.5,
                  fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
                  color: copyable ? XfyColors.indigo : XfyColors.ink,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
