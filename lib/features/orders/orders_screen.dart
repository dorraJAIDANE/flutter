import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/l10n/app_l10n.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/order_model.dart';
import '../../state/app_state.dart';
import '../widgets/status_badge.dart';
import '../widgets/xfy_image.dart';
import 'add_order_sheet.dart';
import 'order_detail_sheet.dart';
import 'order_web_tools.dart';
import 'send_to_delivery_sheet.dart';

class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key, required this.state});

  final AppState state;

  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  final _searchCtrl = TextEditingController();
  String _selectedStatus = 'all';

  // Filtre de date : 'today' (par défaut) | 'all' | 'yesterday' | 'single_day' | '7days' | 'month' | 'custom'
  String _datePreset = 'today';
  DateTime? _singleDayDate;
  DateTimeRange? _customDateRange;

  // Sélection multiple (identique aux cases à cocher du tableau Web XFY)
  final Set<int> _selectedIds = {};

  // Cache O(1) du filtrage + compteurs par statut + détection doublons
  String? _cachedBaseKey;
  List<OrderModel> _cachedDateFiltered = const [];
  Map<String, int> _cachedStatusCounts = const {};
  String? _cachedVisibleKey;
  List<OrderModel> _cachedVisible = const [];
  Map<String, List<int>> _cachedDuplicateIdsByPhone = const {};

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  static String _normalizePhoneKey(String raw) {
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 8) return '';
    return digits.substring(digits.length - 8);
  }

  DateTime? get _activeSingleDay {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    switch (_datePreset) {
      case 'today':
        return today;
      case 'yesterday':
        return today.subtract(const Duration(days: 1));
      case 'single_day':
        return _singleDayDate;
      case 'custom':
        if (_customDateRange != null) {
          final s = DateTime(
            _customDateRange!.start.year,
            _customDateRange!.start.month,
            _customDateRange!.start.day,
          );
          final e = DateTime(
            _customDateRange!.end.year,
            _customDateRange!.end.month,
            _customDateRange!.end.day,
          );
          if (s == e) return s;
        }
        return null;
      default:
        return null;
    }
  }

  Future<void> _pickSingleDay() async {
    HapticFeedback.selectionClick();
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _singleDayDate ?? now,
      firstDate: DateTime(2023, 1, 1),
      lastDate: DateTime(now.year + 2, 12, 31),
      helpText: 'Filtrer par jour précis',
      cancelText: AppL10n.t('cancel'),
      confirmText: AppL10n.t('apply'),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.light(
              primary: XfyColors.primaryVibrant,
              onPrimary: Colors.white,
              surface: Colors.white,
              onSurface: XfyColors.ink,
            ),
          ),
          child: child!,
        );
      },
    );

    if (picked != null) {
      setState(() {
        _singleDayDate = DateTime(picked.year, picked.month, picked.day);
        _datePreset = 'single_day';
        _customDateRange = null;
      });
    }
  }

  Future<void> _pickCustomDateRange() async {
    HapticFeedback.selectionClick();
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2023, 1, 1),
      lastDate: DateTime(now.year + 2, 12, 31),
      initialDateRange: _customDateRange ??
          DateTimeRange(
            start: now.subtract(const Duration(days: 6)),
            end: now,
          ),
      helpText: AppL10n.t('orders_date_picker_help'),
      cancelText: AppL10n.t('cancel'),
      confirmText: AppL10n.t('apply'),
      saveText: AppL10n.t('apply'),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.light(
              primary: XfyColors.primaryVibrant,
              onPrimary: Colors.white,
              surface: Colors.white,
              onSurface: XfyColors.ink,
            ),
          ),
          child: child!,
        );
      },
    );

    if (picked != null) {
      setState(() {
        _customDateRange = picked;
        _singleDayDate = null;
        _datePreset = 'custom';
      });
    }
  }

  void _ensureFilteredCache(List<OrderModel> all) {
    final now = DateTime.now();
    final todayKey = '${now.year}-${now.month}-${now.day}';
    final q = _searchCtrl.text.trim().toLowerCase();
    final baseKey =
        '${widget.state.ordersVersion}_${todayKey}_${_datePreset}_${_singleDayDate?.millisecondsSinceEpoch}_${_customDateRange?.start.millisecondsSinceEpoch}_${_customDateRange?.end.millisecondsSinceEpoch}_$q';

    if (_cachedBaseKey != baseKey) {
      final filtered = <OrderModel>[];
      final counts = <String, int>{};

      final todayStart = DateTime(now.year, now.month, now.day);
      final yesterdayStart = todayStart.subtract(const Duration(days: 1));
      final sevenDaysStart = todayStart.subtract(const Duration(days: 6));
      final singleDay = _singleDayDate != null
          ? DateTime(
              _singleDayDate!.year,
              _singleDayDate!.month,
              _singleDayDate!.day,
            )
          : null;
      final customStart = _customDateRange != null
          ? DateTime(
              _customDateRange!.start.year,
              _customDateRange!.start.month,
              _customDateRange!.start.day,
            )
          : null;
      final customEnd = _customDateRange != null
          ? DateTime(
              _customDateRange!.end.year,
              _customDateRange!.end.month,
              _customDateRange!.end.day,
            )
          : null;

      for (final o in all) {
        if (_datePreset != 'all') {
          // Utiliser `scheduledDayDate` (priorité à dayMonth/monthYear pour "Déplacer")
          final d = o.scheduledDayDate;
          if (d == null) continue;
          final orderDay = DateTime(d.year, d.month, d.day);
          bool dateOk = true;
          switch (_datePreset) {
            case 'today':
              dateOk = orderDay == todayStart;
              break;
            case 'yesterday':
              dateOk = orderDay == yesterdayStart;
              break;
            case 'single_day':
              dateOk = singleDay != null && orderDay == singleDay;
              break;
            case '7days':
              dateOk = !orderDay.isBefore(sevenDaysStart) &&
                  !orderDay.isAfter(todayStart);
              break;
            case 'month':
              dateOk = d.year == now.year && d.month == now.month;
              break;
            case 'custom':
              if (customStart != null && customEnd != null) {
                dateOk = !orderDay.isBefore(customStart) &&
                    !orderDay.isAfter(customEnd);
              }
              break;
          }
          if (!dateOk) continue;
        }
        if (q.isNotEmpty && !o.searchBlob.contains(q)) continue;

        filtered.add(o);
        final xfyStatus = o.normalizedStatus;
        counts[xfyStatus] = (counts[xfyStatus] ?? 0) + 1;
      }

      counts['all'] = filtered.length;
      _cachedBaseKey = baseKey;
      _cachedDateFiltered = filtered;
      _cachedStatusCounts = counts;
      _cachedVisibleKey = null;
    }

    final visibleKey = '${baseKey}_$_selectedStatus';
    if (_cachedVisibleKey != visibleKey) {
      final List<OrderModel> vis;
      if (_selectedStatus == 'all') {
        vis = _cachedDateFiltered;
      } else {
        vis = _cachedDateFiltered
            .where((o) => o.normalizedStatus == _selectedStatus)
            .toList();
      }
      final dupMap = <String, List<int>>{};
      for (final o in vis) {
        final phoneKey = _normalizePhoneKey(o.phoneNumber);
        if (phoneKey.isNotEmpty) {
          dupMap.putIfAbsent(phoneKey, () => []).add(o.id);
        }
      }
      _cachedVisibleKey = visibleKey;
      _cachedVisible = vis;
      _cachedDuplicateIdsByPhone = dupMap;
    }
  }

  int _countByStatus(String statusKey) => _cachedStatusCounts[statusKey] ?? 0;

  String get _singleDayLabel {
    if (_singleDayDate == null) return 'Jour précis';
    return XfyFormatters.formatDayMonthShort(_singleDayDate!);
  }

  String get _customRangeLabel {
    if (_customDateRange == null) return AppL10n.t('period_calendar');
    final s = XfyFormatters.formatDayMonthShort(_customDateRange!.start);
    final e = XfyFormatters.formatDayMonthShort(_customDateRange!.end);
    return s == e ? s : '$s → $e';
  }

  List<OrderModel> _resolveSelectedOrders(List<OrderModel> allOrders) {
    if (_selectedIds.isEmpty) return const [];
    return allOrders.where((o) => _selectedIds.contains(o.id)).toList();
  }

  void _toggleSelect(int orderId) {
    HapticFeedback.selectionClick();
    setState(() {
      if (!_selectedIds.remove(orderId)) {
        _selectedIds.add(orderId);
      }
    });
  }

  void _toggleSelectAll(List<OrderModel> visible) {
    HapticFeedback.selectionClick();
    final visibleIds = visible.map((o) => o.id).toSet();
    final allSelected =
        visibleIds.isNotEmpty && visibleIds.every(_selectedIds.contains);
    setState(() {
      if (allSelected) {
        _selectedIds.removeAll(visibleIds);
      } else {
        _selectedIds.addAll(visibleIds);
      }
    });
  }

  void _selectDuplicates(List<int> duplicateIds) {
    HapticFeedback.selectionClick();
    setState(() {
      _selectedIds
        ..clear()
        ..addAll(duplicateIds);
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${duplicateIds.length} commande(s) doublon(s) sélectionnée(s).',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _clearSelection() {
    if (_selectedIds.isEmpty) return;
    setState(() => _selectedIds.clear());
  }

  Future<void> _confirmBulkDelete(List<OrderModel> selected) async {
    if (selected.isEmpty) return;
    final deletable = selected.where((o) => !o.hasBordereau).toList();
    final skippedShipped = selected.length - deletable.length;
    if (deletable.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: XfyColors.amber,
          content: Text(
            'Impossible de supprimer : ces commandes sont déjà envoyées à la société de livraison.',
          ),
        ),
      );
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Supprimer ${deletable.length} commande(s) ?'),
        content: Text(
          skippedShipped > 0
              ? 'Cette action est définitive. $skippedShipped commande(s) déjà envoyée(s) à la société de livraison seront ignorées.'
              : 'Cette action est définitive. Voulez-vous vraiment supprimer toutes les commandes sélectionnées ?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: XfyColors.rose),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final deleted = await widget.state.bulkDeleteOrders(deletable);
      if (!mounted) return;
      _clearSelection();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: XfyColors.emerald,
          content: Text('$deleted commande(s) supprimée(s).'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: XfyColors.rose, content: Text('Erreur : $e')),
      );
    }
  }

  Future<void> _quickChangeStatus(OrderModel order) async {
    HapticFeedback.selectionClick();
    if (order.isStatusChangeLocked) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Le statut de cette commande est verrouillé (Retournée, Annulée ou En Entrepôt).',
          ),
        ),
      );
      return;
    }
    final chosen = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: XfyColors.border,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  AppL10n.t('order_status_title', {'id': order.displayCode}),
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: XfyColors.ink,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  order.nom,
                  style: const TextStyle(
                    fontSize: 13,
                    color: XfyColors.inkSecondary,
                  ),
                ),
                const SizedBox(height: 14),
                ...XfyFormatters.selectableStatuses.map((meta) {
                  final active = order.normalizedStatus == meta.key;
                  final allowed = order.isStatusOptionAllowed(meta.key);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Opacity(
                      opacity: allowed ? 1.0 : 0.35,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: allowed ? () => Navigator.pop(ctx, meta.key) : null,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: active ? meta.bgColor : XfyColors.canvas,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: active ? meta.color : XfyColors.border,
                              width: active ? 1.5 : 1,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(meta.icon, color: meta.color, size: 20),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  meta.label,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: active ? meta.color : XfyColors.ink,
                                  ),
                                ),
                              ),
                              if (active)
                                Icon(
                                  Icons.check_rounded,
                                  color: meta.color,
                                  size: 20,
                                )
                              else if (!allowed)
                                const Icon(
                                  Icons.lock_outline_rounded,
                                  color: XfyColors.inkMuted,
                                  size: 16,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
        );
      },
    );

    if (chosen == null || chosen == order.normalizedStatus || !mounted) return;

    // Confirmation Encaissée (identique Web)
    if (chosen == 'encaissee') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Confirmer l\'encaissement ?'),
          content: Text(
            'Passer la commande ${order.displayCode} en "Encaissée" ? Elle sera comptabilisée comme livrée dans vos statistiques.',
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
      if (ok != true || !mounted) return;
    }

    // Confirmation & annulation transporteur si bordereau existant
    bool cancelCarrier = false;
    if (chosen == 'annulee' && order.hasBordereau) {
      final carrierName = order.formattedCarrierName ?? 'le transporteur';
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Annuler la commande & le colis ?'),
          content: Text(
            'La commande ${order.displayCode} a un bordereau (${order.numeroBordereau}). Annuler aussi le colis auprès de $carrierName ?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Retour'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: XfyColors.rose),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Confirmer'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
      cancelCarrier = true;
    }

    try {
      if (cancelCarrier) {
        await widget.state.cancelOrderWithCarrier(order);
      } else {
        await widget.state.updateOrderStatus(order, chosen);
      }
      if (!mounted) return;
      final label = XfyFormatters.statusMeta(chosen).label;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            cancelCarrier
                ? 'Commande ${order.displayCode} annulée (transporteur notifié)'
                : 'Commande ${order.displayCode} → $label',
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
    }
  }

  @override
  Widget build(BuildContext context) {
    final allOrders = widget.state.orders;
    _ensureFilteredCache(allOrders);
    final visible = _cachedVisible;

    final selectedOrders = _resolveSelectedOrders(allOrders);
    final selectedCount = selectedOrders.length;
    final visibleAllSelected = visible.isNotEmpty &&
        visible.every((o) => _selectedIds.contains(o.id));
    final hasFirstSelected = selectedOrders.any(
      (o) =>
          o.hasBordereau &&
          (o.deliveryCompany ?? '').toLowerCase().contains('first'),
    );

    return Scaffold(
      backgroundColor: XfyColors.canvas,
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          children: [
            Flexible(
              child: Text(
                AppL10n.t('orders_title'),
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
                  color: XfyColors.primaryVibrant,
                ),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: AppL10n.t('refresh'),
            onPressed: () => widget.state.refreshOrders(),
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
                showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  useSafeArea: true,
                  builder: (_) => AddOrderSheet(
                    state: widget.state,
                    initialTargetDate: _activeSingleDay,
                  ),
                );
              },
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(
                AppL10n.t('orders_new'),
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
          // 1. Barre de recherche
          Container(
            color: XfyColors.surface,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: AppL10n.t('orders_search_hint'),
                prefixIcon: const Icon(
                  Icons.search_rounded,
                  size: 20,
                  color: XfyColors.primaryVibrant,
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

          // 2. Filtre DATE (Calendrier, Jour précis, Aujourd'hui actif par défaut, Hier, Toutes, 7 jours, Ce mois)
          Container(
            color: XfyColors.surface,
            padding: const EdgeInsets.only(bottom: 8),
            child: SizedBox(
              height: 33,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  _DateFilterPill(
                    label: _customRangeLabel,
                    icon: Icons.calendar_month_rounded,
                    selected: _datePreset == 'custom',
                    onTap: _pickCustomDateRange,
                  ),
                  _DateFilterPill(
                    label: _singleDayLabel,
                    icon: Icons.today_rounded,
                    selected: _datePreset == 'single_day',
                    onTap: _pickSingleDay,
                  ),
                  _DateFilterPill(
                    label: AppL10n.t('period_today'),
                    selected: _datePreset == 'today',
                    onTap: () => setState(() => _datePreset = 'today'),
                  ),
                  _DateFilterPill(
                    label: AppL10n.t('period_yesterday'),
                    selected: _datePreset == 'yesterday',
                    onTap: () => setState(() => _datePreset = 'yesterday'),
                  ),
                  _DateFilterPill(
                    label: AppL10n.t('orders_all_dates'),
                    icon: Icons.all_inclusive_rounded,
                    selected: _datePreset == 'all',
                    onTap: () => setState(() {
                      _datePreset = 'all';
                      _singleDayDate = null;
                      _customDateRange = null;
                    }),
                  ),
                  _DateFilterPill(
                    label: AppL10n.t('period_7days'),
                    selected: _datePreset == '7days',
                    onTap: () => setState(() => _datePreset = '7days'),
                  ),
                  _DateFilterPill(
                    label: AppL10n.t('period_month'),
                    selected: _datePreset == 'month',
                    onTap: () => setState(() => _datePreset = 'month'),
                  ),
                ],
              ),
            ),
          ),

          // 3. Filtres de statut (exactes couleurs Web XFY)
          Container(
            color: XfyColors.surface,
            padding: const EdgeInsets.only(bottom: 8),
            child: SizedBox(
              height: 33,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  _FilterChipPill(
                    label: AppL10n.t('orders_all'),
                    count: _countByStatus('all'),
                    selected: _selectedStatus == 'all',
                    onTap: () => setState(() => _selectedStatus = 'all'),
                  ),
                  ...XfyFormatters.statuses.map(
                    (meta) => _FilterChipPill(
                      label: meta.label,
                      count: _countByStatus(meta.key),
                      selected: _selectedStatus == meta.key,
                      accentColor: meta.color,
                      onTap: () => setState(() => _selectedStatus = meta.key),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // 4. Barre Sélection & Total + Barre d'Outils Web Complète (Envoyer lot, Déplacer, Échange, Bordereaux, Excel/CSV, Résumé, Couleur, Statut, Pickup First, Supprimer)
          Container(
            color: selectedCount > 0 ? XfyColors.primarySoft : XfyColors.surface,
            padding: const EdgeInsets.fromLTRB(12, 4, 14, 6),
            child: Row(
              children: [
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: visible.isEmpty ? null : () => _toggleSelectAll(visible),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 3,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 20,
                          height: 20,
                          child: Checkbox(
                            value: visibleAllSelected,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            visualDensity: VisualDensity.compact,
                            activeColor: XfyColors.primaryVibrant,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(5),
                            ),
                            onChanged: visible.isEmpty
                                ? null
                                : (_) => _toggleSelectAll(visible),
                          ),
                        ),
                        const SizedBox(width: 7),
                        Text(
                          selectedCount > 0
                              ? '$selectedCount sélectionnée(s)'
                              : 'Tout sélectionner',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: selectedCount > 0
                                ? XfyColors.primaryDark
                                : XfyColors.inkSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (selectedCount > 0) ...[
                  const SizedBox(width: 6),
                  GestureDetector(
                    onTap: _clearSelection,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.75),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: const Text(
                        'Effacer',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: XfyColors.primaryVibrant,
                        ),
                      ),
                    ),
                  ),
                ],
                const Spacer(),
                if (_datePreset != 'all')
                  GestureDetector(
                    onTap: () => setState(() {
                      _datePreset = 'all';
                      _singleDayDate = null;
                      _customDateRange = null;
                    }),
                    child: const Icon(
                      Icons.filter_alt_off_rounded,
                      size: 16,
                      color: XfyColors.primaryVibrant,
                    ),
                  ),
              ],
            ),
          ),

          // Barre horizontale des outils Web (Couleur en premier)
          Container(
            color: XfyColors.surface,
            padding: const EdgeInsets.only(top: 4, bottom: 9),
            child: SizedBox(
              height: 34,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                children: [
                  _WebActionButton(
                    icon: Icons.palette_outlined,
                    label: 'Couleur',
                    color: const Color(0xFF7C3AED),
                    onTap: () async {
                      final ok = await showColorPaletteSheet(
                        context,
                        widget.state,
                        selectedOrders,
                      );
                      if (ok && mounted) _clearSelection();
                    },
                  ),
                  _WebActionButton(
                    icon: Icons.local_shipping_rounded,
                    label: selectedCount > 0
                        ? 'Envoyer ($selectedCount)'
                        : 'Envoyer lot',
                    color: XfyColors.primaryVibrant,
                    filled: selectedCount > 0,
                    onTap: () async {
                      final sent = await showBatchSendToDeliverySheet(
                        context,
                        widget.state,
                        selectedOrders,
                      );
                      if (sent && mounted) _clearSelection();
                    },
                  ),
                  _WebActionButton(
                    icon: Icons.event_repeat_rounded,
                    label: 'Déplacer',
                    color: const Color(0xFF0284C7),
                    onTap: () async {
                      final moved = await showMoveOrdersDateSheet(
                        context,
                        widget.state,
                        selectedOrders,
                      );
                      if (moved != null && mounted) _clearSelection();
                    },
                  ),
                  _WebActionButton(
                    icon: Icons.swap_horiz_rounded,
                    label: 'Échange',
                    color: const Color(0xFFD97706),
                    onTap: () async {
                      final res = await showExchangeActionsSheet(
                        context,
                        widget.state,
                        selectedOrders,
                      );
                      if (res.changed && mounted) _clearSelection();
                      if (res.createdExchange != null && context.mounted) {
                        showModalBottomSheet(
                          context: context,
                          isScrollControlled: true,
                          useSafeArea: true,
                          builder: (_) => OrderDetailSheet(
                            state: widget.state,
                            order: res.createdExchange!,
                          ),
                        );
                      }
                    },
                  ),
                  _WebActionButton(
                    icon: Icons.picture_as_pdf_outlined,
                    label: 'Bordereaux',
                    color: const Color(0xFF4F46E5),
                    onTap: () => OrderWebTools.downloadAndShareBordereaux(
                      context,
                      widget.state,
                      selectedOrders,
                    ),
                  ),
                  _WebActionButton(
                    icon: Icons.table_view_rounded,
                    label: 'Excel / CSV',
                    color: const Color(0xFF059669),
                    onTap: () => OrderWebTools.downloadAndShareExcelOrCsv(
                      context,
                      widget.state,
                      singleDay: _activeSingleDay,
                      visibleOrders:
                          selectedOrders.isNotEmpty ? selectedOrders : visible,
                    ),
                  ),
                  _WebActionButton(
                    icon: Icons.inventory_2_outlined,
                    label: 'Résumé',
                    color: const Color(0xFF4338CA),
                    onTap: () => showProductSummarySheet(
                      context,
                      selectedOrders.isNotEmpty ? selectedOrders : visible,
                      isSelection: selectedOrders.isNotEmpty,
                    ),
                  ),
                  if (selectedCount > 0)
                    _WebActionButton(
                      icon: Icons.flag_outlined,
                      label: 'Statut',
                      color: const Color(0xFF0F766E),
                      onTap: () async {
                        final ok = await showBulkStatusSheet(
                          context,
                          widget.state,
                          selectedOrders,
                        );
                        if (ok && mounted) _clearSelection();
                      },
                    ),
                  if (hasFirstSelected)
                    _WebActionButton(
                      icon: Icons.assignment_turned_in_outlined,
                      label: 'Pickup First',
                      color: const Color(0xFF15803D),
                      filled: true,
                      onTap: () => OrderWebTools.createAndPrintFirstPickup(
                        context,
                        widget.state,
                        selectedOrders,
                      ),
                    ),
                  if (selectedCount > 0)
                    _WebActionButton(
                      icon: Icons.delete_outline_rounded,
                      label: 'Supprimer',
                      color: XfyColors.rose,
                      onTap: () => _confirmBulkDelete(selectedOrders),
                    ),
                ],
              ),
            ),
          ),

          const Divider(height: 1),

          // 5. Liste des commandes
          Expanded(
            child: RefreshIndicator(
              color: XfyColors.primaryVibrant,
              onRefresh: () => widget.state.refreshOrders(),
              child: widget.state.isOrdersLoading && allOrders.isEmpty
                  ? const Center(
                      child: CircularProgressIndicator(
                        color: XfyColors.primaryVibrant,
                      ),
                    )
                  : widget.state.ordersError != null && allOrders.isEmpty
                      ? _EmptyOrdersState(
                          icon: Icons.wifi_off_rounded,
                          title: AppL10n.t('orders_load_error'),
                          subtitle: widget.state.ordersError!,
                          onRetry: () => widget.state.refreshOrders(),
                        )
                      : visible.isEmpty
                          ? _EmptyOrdersState(
                              icon: Icons.event_busy_outlined,
                              title: AppL10n.t('orders_empty_title'),
                              subtitle: _datePreset != 'all'
                                  ? AppL10n.t('orders_empty_date')
                                  : AppL10n.t('orders_empty_all'),
                            )
                          : ListView.separated(
                              physics: const AlwaysScrollableScrollPhysics(
                                parent: BouncingScrollPhysics(),
                              ),
                              padding: const EdgeInsets.fromLTRB(14, 12, 14, 96),
                              itemCount: visible.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 10),
                              itemBuilder: (context, index) {
                                final order = visible[index];
                                final preview =
                                    widget.state.resolveOrderPreviewImage(order);
                                final phoneKey =
                                    _normalizePhoneKey(order.phoneNumber);
                                final dupIds = phoneKey.isEmpty
                                    ? const <int>[]
                                    : (_cachedDuplicateIdsByPhone[phoneKey] ??
                                        const <int>[]);
                                final isSelected =
                                    _selectedIds.contains(order.id);

                                return _OrderCard(
                                  order: order,
                                  selected: isSelected,
                                  duplicateCount:
                                      dupIds.length > 1 ? dupIds.length : 0,
                                  onToggleSelect: () => _toggleSelect(order.id),
                                  onDuplicateTap: dupIds.length > 1
                                      ? () => _selectDuplicates(dupIds)
                                      : null,
                                  previewImageSource: preview.source,
                                  isCapturePreview: preview.isCapture,
                                  onTap: () => showModalBottomSheet(
                                    context: context,
                                    isScrollControlled: true,
                                    useSafeArea: true,
                                    builder: (_) => OrderDetailSheet(
                                      state: widget.state,
                                      order: order,
                                    ),
                                  ),
                                  onStatusTap: () => _quickChangeStatus(order),
                                  onWhatsAppTap: order.phoneNumber.isEmpty
                                      ? null
                                      : () => showQuickMessagesSheet(
                                            context,
                                            widget.state,
                                            order,
                                          ),
                                  onBordereauTap: order.hasBordereau
                                      ? () => OrderWebTools
                                            .downloadAndShareBordereaux(
                                              context,
                                              widget.state,
                                              [order],
                                            )
                                      : null,
                                  onDispatchTap: order.canDispatchToCarrier
                                      ? () async {
                                          HapticFeedback.selectionClick();
                                          final res = await showModalBottomSheet<
                                              ({
                                            OrderModel order,
                                            String message
                                          })>(
                                            context: context,
                                            isScrollControlled: true,
                                            useSafeArea: true,
                                            builder: (_) => SendToDeliverySheet(
                                              state: widget.state,
                                              order: order,
                                              dispatchMode: true,
                                            ),
                                          );
                                          if (res != null && context.mounted) {
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(
                                              SnackBar(
                                                backgroundColor:
                                                    XfyColors.emerald,
                                                content: Text(res.message),
                                              ),
                                            );
                                          }
                                        }
                                      : null,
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

class _WebActionButton extends StatelessWidget {
  const _WebActionButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.filled = false,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 7),
      child: Material(
        color: filled ? color : color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: filled ? color : color.withValues(alpha: 0.28),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 15,
                  color: filled ? Colors.white : color,
                ),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: filled ? Colors.white : color,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DateFilterPill extends StatelessWidget {
  const _DateFilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 11),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            gradient: selected ? XfyColors.statsGradient : null,
            color: selected ? null : XfyColors.canvas,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? Colors.transparent : XfyColors.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 14,
                  color: selected ? Colors.white : XfyColors.primaryVibrant,
                ),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: selected ? Colors.white : XfyColors.inkSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterChipPill extends StatelessWidget {
  const _FilterChipPill({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
    this.accentColor,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final activeBg = accentColor ?? XfyColors.primaryVibrant;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? activeBg : XfyColors.canvas,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(
              color: selected ? activeBg : XfyColors.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: selected ? Colors.white : XfyColors.inkSecondary,
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: selected
                      ? Colors.white.withValues(alpha: 0.24)
                      : XfyColors.border,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: selected ? Colors.white : XfyColors.ink,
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

class _OrderCard extends StatelessWidget {
  const _OrderCard({
    required this.order,
    required this.selected,
    required this.onToggleSelect,
    required this.onTap,
    required this.onStatusTap,
    this.duplicateCount = 0,
    this.onDuplicateTap,
    this.previewImageSource,
    this.isCapturePreview = false,
    this.onWhatsAppTap,
    this.onBordereauTap,
    this.onDispatchTap,
  });

  final OrderModel order;
  final bool selected;
  final VoidCallback onToggleSelect;
  final VoidCallback onTap;
  final VoidCallback onStatusTap;
  final int duplicateCount;
  final VoidCallback? onDuplicateTap;
  final String? previewImageSource;
  final bool isCapturePreview;
  final VoidCallback? onWhatsAppTap;
  final VoidCallback? onBordereauTap;
  final VoidCallback? onDispatchTap;

  @override
  Widget build(BuildContext context) {
    final hasReturnHistory = (order.clientReturnedOrders ?? 0) > 0;
    final hasCancelHistory =
        !hasReturnHistory && (order.clientCancelledOrders ?? 0) > 0;
    final hasMissing =
        order.canDispatchToCarrier && order.hasMissingDeliveryFields;
    final tagColor = order.parsedColor;
    final tagTextColor = tagColor != null
        ? (tagColor.computeLuminance() > 0.52 ? XfyColors.ink : Colors.white)
        : XfyColors.primaryVibrant;

    return RepaintBoundary(
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        onLongPress: onToggleSelect,
        child: Container(
          decoration: BoxDecoration(
            color: selected
                ? XfyColors.primarySoft.withValues(alpha: 0.45)
                : XfyColors.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: selected ? XfyColors.primaryVibrant : XfyColors.border,
              width: selected ? 1.8 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Bandeau supérieur de couleur Web si défini sur la commande
              if (tagColor != null)
                Container(
                  height: 4,
                  width: double.infinity,
                  color: tagColor,
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 11, 12, 9),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        // Case à cocher de sélection multiple
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: onToggleSelect,
                          child: Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: SizedBox(
                              width: 20,
                              height: 20,
                              child: Checkbox(
                                value: selected,
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                                visualDensity: VisualDensity.compact,
                                activeColor: XfyColors.primaryVibrant,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                onChanged: (_) => onToggleSelect(),
                              ),
                            ),
                          ),
                        ),
                        // Badge #ID teinté avec la couleur Web éventuelle
                        Container(
                          padding: tagColor != null
                              ? const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                )
                              : EdgeInsets.zero,
                          decoration: tagColor != null
                              ? BoxDecoration(
                                  color: tagColor,
                                  borderRadius: BorderRadius.circular(6),
                                )
                              : null,
                          child: Text(
                            order.displayCode,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: tagTextColor,
                            ),
                          ),
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            order.shortDateLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: XfyColors.inkMuted,
                            ),
                          ),
                        ),
                        if (order.isExchangeOrder) ...[
                          Container(
                            margin: const EdgeInsets.only(right: 6),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: XfyColors.amberSoft,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: XfyColors.amber.withValues(alpha: 0.45),
                              ),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.swap_horiz_rounded,
                                  size: 11,
                                  color: Color(0xFFB45309),
                                ),
                                SizedBox(width: 2),
                                Text(
                                  'Échange',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFFB45309),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        GestureDetector(
                          onTap: onStatusTap,
                          child: StatusBadge(
                            status: order.normalizedStatus,
                          ),
                        ),
                      ],
                    ),

                    // Statut transporteur + Badge Doublon cliquable
                    if (order.hasCarrierStatus || duplicateCount > 1) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 5,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (order.hasCarrierStatus)
                            CarrierStatusPill(
                              carrierStatus: order.carrierStatusLabel!,
                              carrierName: order.formattedCarrierName,
                              compact: true,
                            ),
                          if (duplicateCount > 1)
                            GestureDetector(
                              onTap: onDuplicateTap,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2.5,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF3E8FF),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: const Color(0xFFA855F7)
                                        .withValues(alpha: 0.45),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.content_copy_rounded,
                                      size: 11,
                                      color: Color(0xFF7E22CE),
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      'Doublon ×$duplicateCount',
                                      style: const TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF7E22CE),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],

                    const SizedBox(height: 9),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Vignette Capture commande OU Photo produit (zoom au tap)
                        if (previewImageSource != null) ...[
                          GestureDetector(
                            onTap: () => showXfyImageLightbox(
                              context,
                              source: previewImageSource!,
                              title: isCapturePreview
                                  ? 'Capture • Commande ${order.displayCode}'
                                  : (order.produit ?? 'Produit'),
                              subtitle: order.nom,
                            ),
                            child: Stack(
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
                                    source: previewImageSource,
                                    width: 52,
                                    height: 52,
                                    cacheWidth: 160,
                                    cacheHeight: 160,
                                  ),
                                ),
                                if (isCapturePreview)
                                  Positioned(
                                    right: 2,
                                    bottom: 2,
                                    child: Container(
                                      padding: const EdgeInsets.all(2.5),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFFF6600),
                                        borderRadius: BorderRadius.circular(5),
                                      ),
                                      child: const Icon(
                                        Icons.photo_camera_rounded,
                                        size: 10,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      order.nom,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: XfyColors.ink,
                                        letterSpacing: -0.2,
                                      ),
                                    ),
                                  ),
                                  if (hasReturnHistory) ...[
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: XfyColors.roseSoft,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        '${order.clientReturnedOrders} retour(s)',
                                        style: const TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          color: XfyColors.rose,
                                        ),
                                      ),
                                    ),
                                  ] else if (hasCancelHistory) ...[
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: XfyColors.amberSoft,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        '${order.clientCancelledOrders} annulée(s)',
                                        style: const TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFFB45309),
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 3),
                              if (order.produit != null &&
                                  order.produit!.trim().isNotEmpty)
                                Text(
                                  '${order.produit}${(order.quantite != null && order.quantite!.isNotEmpty && order.quantite != '0') ? ' × ${order.quantite}' : ''}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                    color: XfyColors.ink,
                                  ),
                                ),
                              const SizedBox(height: 3),
                              Row(
                                children: [
                                  const Icon(
                                    Icons.location_on_outlined,
                                    size: 13.5,
                                    color: XfyColors.primaryVibrant,
                                  ),
                                  const SizedBox(width: 3),
                                  Expanded(
                                    child: Text(
                                      order.locationLabel,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: XfyColors.inkSecondary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              XfyFormatters.formatTnd(order.effectiveTotal),
                              style: const TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w800,
                                color: XfyColors.primaryDark,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                            if (order.hasBordereau) ...[
                              const SizedBox(height: 4),
                              GestureDetector(
                                onTap: onBordereauTap,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: XfyColors.primarySoft,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    order.numeroBordereau!,
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: XfyColors.primaryVibrant,
                                    ),
                                  ),
                                ),
                              ),
                            ] else if (hasMissing) ...[
                              const SizedBox(height: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: XfyColors.amberSoft,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Text(
                                  'À compléter',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF92400E),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              // 1-Tap Action Bar (Appeler / WhatsApp Messages Rapides / Expédier ou Bordereau ou Statut)
              Container(
                decoration: const BoxDecoration(
                  color: XfyColors.canvasAlt,
                  border: Border(top: BorderSide(color: XfyColors.divider)),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: TextButton.icon(
                        onPressed: order.phoneNumber.isEmpty
                            ? null
                            : () {
                                HapticFeedback.lightImpact();
                                XfyFormatters.launchPhoneCall(
                                  order.phoneNumber,
                                );
                              },
                        style: TextButton.styleFrom(
                          foregroundColor: XfyColors.primaryBlue,
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                        ),
                        icon: const Icon(Icons.call_outlined, size: 16),
                        label: const Text(
                          'Appeler',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    Container(width: 1, height: 18, color: XfyColors.divider),
                    Expanded(
                      child: TextButton.icon(
                        onPressed: onWhatsAppTap,
                        style: TextButton.styleFrom(
                          foregroundColor: XfyColors.whatsapp,
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                        ),
                        icon: const Icon(Icons.chat_outlined, size: 16),
                        label: const Text(
                          'WhatsApp',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    Container(width: 1, height: 18, color: XfyColors.divider),
                    if (onDispatchTap != null)
                      Expanded(
                        child: TextButton.icon(
                          onPressed: onDispatchTap,
                          style: TextButton.styleFrom(
                            foregroundColor: hasMissing
                                ? const Color(0xFFD97706)
                                : XfyColors.primaryVibrant,
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                          ),
                          icon: const Icon(
                            Icons.local_shipping_outlined,
                            size: 16,
                          ),
                          label: Text(
                            AppL10n.t('send_to_carrier'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      )
                    else if (onBordereauTap != null)
                      Expanded(
                        child: TextButton.icon(
                          onPressed: onBordereauTap,
                          style: TextButton.styleFrom(
                            foregroundColor: const Color(0xFF4F46E5),
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                          ),
                          icon: const Icon(
                            Icons.picture_as_pdf_outlined,
                            size: 16,
                          ),
                          label: const Text(
                            'Bordereau',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      )
                    else
                      Expanded(
                        child: TextButton.icon(
                          onPressed: onStatusTap,
                          style: TextButton.styleFrom(
                            foregroundColor: XfyColors.primaryVibrant,
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                          ),
                          icon: const Icon(Icons.swap_horiz_rounded, size: 17),
                          label: const Text(
                            'Statut',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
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
  }
}

class _EmptyOrdersState extends StatelessWidget {
  const _EmptyOrdersState({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.onRetry,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        const SizedBox(height: 80),
        Icon(icon, size: 48, color: XfyColors.inkMuted),
        const SizedBox(height: 12),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: XfyColors.ink,
          ),
        ),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Text(
            subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13.5, color: XfyColors.inkSecondary),
          ),
        ),
        if (onRetry != null) ...[
          const SizedBox(height: 18),
          Center(
            child: OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Réessayer'),
            ),
          ),
        ],
      ],
    );
  }
}
