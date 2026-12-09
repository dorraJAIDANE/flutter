import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/order_model.dart';
import '../../data/services/xfy_api_service.dart';
import '../../state/app_state.dart';
import 'send_to_delivery_sheet.dart';

/// Exacte palette 6×10 de `order-list.component.ts` du Web XFY.
const List<List<String>> kXfyWebOrderColors = [
  ['#000000', '#434343', '#666666', '#999999', '#b7b7b7', '#cccccc', '#d9d9d9', '#efefef', '#f3f3f3', '#ffffff'],
  ['#980000', '#ff0000', '#ff9900', '#ffff00', '#00ff00', '#00ffff', '#4a86e8', '#0000ff', '#9900ff', '#ff00ff'],
  ['#e6b8af', '#f4cccc', '#fce5cd', '#fff2cc', '#d9ead3', '#d0e0e3', '#c9daf8', '#cfe2f3', '#d9d2e9', '#ead1dc'],
  ['#dd7e6b', '#ea9999', '#f9cb9c', '#ffe599', '#b6d7a8', '#a2c4c9', '#a4c2f4', '#9fc5e8', '#b4a7d6', '#d5a6bd'],
  ['#cc4125', '#e06666', '#f6b26b', '#ffd966', '#93c47d', '#76a5af', '#6d9eeb', '#6fa8dc', '#8e7cc3', '#c27ba0'],
  ['#a61c00', '#cc0000', '#e69138', '#f1c232', '#6aa84f', '#45818e', '#3c78d8', '#3d85c6', '#674ea7', '#a64d79'],
];

class OrderWebTools {
  OrderWebTools._();

  static const List<({String id, String label})> allCarriers = [
    (id: 'intigo', label: 'Intigo'),
    (id: 'navex', label: 'Navex'),
    (id: 'first', label: 'First Delivery'),
    (id: 'jax', label: 'JAX'),
    (id: 'x-delivery', label: 'X-Delivery'),
    (id: 'cosmos', label: 'Cosmos'),
    (id: 'colissimo', label: 'Colissimo'),
    (id: 'qwikpak', label: 'QwikPak'),
  ];

  /// Exact Web `getProductSummary()` : agrège chaque produit et sa quantité totale.
  static List<({String name, int quantity})> computeProductSummary(
    List<OrderModel> orders,
  ) {
    final counts = <String, int>{};
    for (final order in orders) {
      final items = order.parsedLineItems;
      if (items.isNotEmpty) {
        for (final item in items) {
          final key = item.name.trim();
          if (key.isEmpty) continue;
          counts[key] = (counts[key] ?? 0) + item.quantity;
        }
      } else if (order.produit != null && order.produit!.trim().isNotEmpty) {
        final key = order.produit!.trim();
        counts[key] = (counts[key] ?? 0) + 1;
      }
    }
    final list = counts.entries
        .map((e) => (name: e.key, quantity: e.value))
        .toList()
      ..sort((a, b) => b.quantity.compareTo(a.quantity));
    return list;
  }

  /// Génère un CSV UTF-8 compatible Excel (point-virgule `;` + BOM) pour n'importe quelle liste de commandes.
  static String buildCsvContent(List<OrderModel> orders) {
    String esc(String? raw) {
      final v = (raw ?? '').replaceAll('\r', ' ').replaceAll('\n', ' ').trim();
      return '"${v.replaceAll('"', '""')}"';
    }

    final buf = StringBuffer('\uFEFF');
    buf.writeln(
      'ID;Référence;Date;Client;Téléphone;Tél 2;Gouvernorat;Ville;Zone;Adresse;Produits;Quantités;Total (DT);Statut XFY;Société Livraison;Statut Livraison;Bordereau;Échange;Commentaire',
    );
    for (final o in orders) {
      buf.writeln([
        o.id,
        esc(o.reference),
        esc(o.shortDateLabel),
        esc(o.nom),
        esc(o.phoneNumber),
        esc(o.phone2),
        esc(o.gouvernorat),
        esc(o.ville),
        esc(o.zone),
        esc(o.adresse),
        esc(o.produit),
        esc(o.quantite),
        o.effectiveTotal.toStringAsFixed(2),
        esc(XfyFormatters.statusMeta(o.normalizedStatus).label),
        esc(o.formattedCarrierName),
        esc(o.carrierStatusLabel),
        esc(o.numeroBordereau),
        o.exchange ? 'Oui' : 'Non',
        esc(o.commentaire),
      ].join(';'));
    }
    return buf.toString();
  }

  /// Sauvegarde temporairement un fichier (PDF / XLSX / CSV / HTML) et ouvre la feuille native Android/iOS
  /// (Imprimer, Enregistrer dans Fichiers, WhatsApp, Email...).
  static Future<void> shareBytesAsFile({
    required Uint8List bytes,
    required String fileName,
    String? mimeType,
    String? text,
  }) async {
    final dir = await getTemporaryDirectory();
    final safeName = fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final file = File('${dir.path}${Platform.pathSeparator}$safeName');
    await file.writeAsBytes(bytes, flush: true);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: mimeType, name: safeName)],
        text: text,
      ),
    );
  }

  /// Télécharge/ouvre les bordereaux d'une ou plusieurs commandes (tous transporteurs Web).
  static Future<void> downloadAndShareBordereaux(
    BuildContext context,
    AppState state,
    List<OrderModel> orders,
  ) async {
    final withBordereau = orders
        .where((o) =>
            o.hasBordereau ||
            (o.lien != null && o.lien!.trim().isNotEmpty))
        .toList();

    if (withBordereau.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: XfyColors.amber,
          content: Text(
            'Sélectionnez au moins une commande ayant déjà un bordereau.',
          ),
        ),
      );
      return;
    }

    // Regrouper par transporteur exactement comme `downloadSelectedBordereaux()` Web
    final grouped = <String, List<OrderModel>>{};
    for (final o in withBordereau) {
      final raw = (o.deliveryCompany ?? '').toLowerCase().trim();
      String key;
      if (raw.contains('navex')) {
        key = 'navex';
      } else if (raw.contains('jax')) {
        key = 'jax';
      } else if (raw.contains('xdelivery') || raw.contains('x-delivery')) {
        key = 'xdelivery';
      } else if (raw.contains('cosmos')) {
        key = 'cosmos';
      } else if (raw.contains('qwikpak')) {
        key = 'qwikpak';
      } else if (raw.contains('first')) {
        key = 'first';
      } else {
        key = 'intigo';
      }
      grouped.putIfAbsent(key, () => []).add(o);
    }

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            withBordereau.length == 1
                ? 'Préparation du bordereau...'
                : 'Préparation de ${withBordereau.length} bordereau(x)...',
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    }

    int done = 0;
    for (final entry in grouped.entries) {
      final carrier = entry.key;
      final groupOrders = entry.value;

      try {
        if (carrier == 'navex') {
          for (final o in groupOrders) {
            final url = XfyApiService.singleBordereauUrl(o) ?? o.lien;
            if (url != null && url.trim().isNotEmpty) {
              await XfyFormatters.launchExternalWeb(url.trim());
              done++;
            }
          }
          continue;
        }

        if (groupOrders.length == 1) {
          final o = groupOrders.first;
          final url = XfyApiService.singleBordereauUrl(o);
          if (url == null) continue;
          if (carrier == 'intigo') {
            await XfyFormatters.launchExternalWeb(url);
            done++;
          } else {
            final dl = await state.api.downloadBinaryGet(
              url,
              fallbackFileName:
                  'Bordereau_${o.numeroBordereau ?? o.id}.pdf',
            );
            await shareBytesAsFile(
              bytes: dl.bytes,
              fileName: dl.fileName,
              mimeType: dl.mimeType,
              text: 'Bordereau ${o.numeroBordereau ?? o.displayCode}',
            );
            done++;
          }
        } else {
          if (carrier == 'intigo') {
            final nids = groupOrders
                .map((o) => (o.numeroBordereau ?? '').trim())
                .where((n) => n.isNotEmpty)
                .toList();
            if (nids.isNotEmpty) {
              final qs =
                  nids.map((n) => 'nids=${Uri.encodeComponent(n)}').join('&');
              await XfyFormatters.launchExternalWeb(
                'https://xfy.tn/api/commande/multiple?$qs',
              );
              done += nids.length;
            }
          } else {
            final dl = await state.api.downloadMultipleBordereauxBytes(
              carrierKey: carrier,
              orders: groupOrders,
            );
            await shareBytesAsFile(
              bytes: dl.bytes,
              fileName: dl.fileName,
              mimeType: dl.mimeType,
              text: 'Bordereaux (${groupOrders.length} colis)',
            );
            done += groupOrders.length;
          }
        }
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: XfyColors.rose,
              content: Text('Bordereau ($carrier) : $e'),
            ),
          );
        }
      }
    }

    if (done > 0 && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: XfyColors.emerald,
          content: Text('$done bordereau(x) prêt(s).'),
        ),
      );
    }
  }

  /// Export Excel officiel du serveur (si 1 jour ciblé) OU export CSV complet (UTF-8 Excel).
  static Future<void> downloadAndShareExcelOrCsv(
    BuildContext context,
    AppState state, {
    DateTime? singleDay,
    required List<OrderModel> visibleOrders,
  }) async {
    final storeId = state.selectedStore?.id;
    try {
      if (singleDay != null && storeId != null) {
        String p2(int n) => n.toString().padLeft(2, '0');
        final apiDate =
            '${p2(singleDay.day)}-${p2(singleDay.month)}-${singleDay.year}';
        try {
          final bytes =
              await state.api.downloadOrdersExcelBytes(storeId, apiDate);
          await shareBytesAsFile(
            bytes: bytes,
            fileName: 'Commandes_$apiDate.xlsx',
            mimeType:
                'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
            text: 'Export Commandes XFY ($apiDate)',
          );
          return;
        } catch (_) {
          // Fallback propre en CSV si l'endpoint Excel renvoie vide/erreur
        }
      }

      if (visibleOrders.isEmpty) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Aucune commande à exporter.')),
          );
        }
        return;
      }

      final csv = buildCsvContent(visibleOrders);
      final bytes = Uint8List.fromList(utf8.encode(csv));
      final stamp = XfyFormatters.toYmd(singleDay ?? DateTime.now());
      await shareBytesAsFile(
        bytes: bytes,
        fileName: 'Commandes_XFY_$stamp.csv',
        mimeType: 'text/csv',
        text: 'Export ${visibleOrders.length} commande(s) XFY',
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: XfyColors.rose, content: Text('Export : $e')),
        );
      }
    }
  }

  /// Crée une demande d'enlèvement First Delivery et permet d'imprimer la décharge PDF.
  static Future<void> createAndPrintFirstPickup(
    BuildContext context,
    AppState state,
    List<OrderModel> selectedOrders,
  ) async {
    final firstOrders = selectedOrders
        .where((o) =>
            (o.deliveryCompany ?? '').toLowerCase().trim().contains('first') &&
            o.hasBordereau)
        .toList();
    if (firstOrders.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: XfyColors.amber,
          content: Text(
            'Sélectionnez au moins une commande First Delivery avec bordereau.',
          ),
        ),
      );
      return;
    }

    try {
      final res = await state.api
          .createFirstPickup(firstOrders.map((o) => o.id).toList());
      if (res['success'] == false) {
        throw ApiException(
          (res['error'] ?? res['message'] ?? 'Échec création enlèvement')
              .toString(),
        );
      }
      final pickupId = (res['pickupId'] ?? res['id'] ?? '').toString().trim();
      if (!context.mounted) return;
      final wantPrint = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Enlèvement First créé !'),
          content: Text(
            pickupId.isNotEmpty
                ? 'Demande d\'enlèvement créée avec succès.\nN° Pickup : $pickupId'
                : 'Demande d\'enlèvement créée avec succès pour ${firstOrders.length} colis.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Fermer'),
            ),
            if (pickupId.isNotEmpty)
              FilledButton.icon(
                onPressed: () => Navigator.pop(ctx, true),
                icon: const Icon(Icons.print_rounded, size: 17),
                label: const Text('Imprimer Décharge'),
              ),
          ],
        ),
      );
      if (wantPrint == true &&
          pickupId.isNotEmpty &&
          state.selectedStore?.id != null) {
        final pdf = await state.api.printFirstPickupPdf(
          pickupId,
          state.selectedStore!.id,
        );
        await shareBytesAsFile(
          bytes: pdf,
          fileName: 'Decharge_First_$pickupId.pdf',
          mimeType: 'application/pdf',
          text: 'Décharge enlèvement First Delivery #$pickupId',
        );
      }
      state.refreshOrders(silent: true);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: XfyColors.rose, content: Text('Pickup : $e')),
        );
      }
    }
  }
}

// ============================================================================
// 1. ENVOI MULTI-COMMANDES À LA SOCIÉTÉ DE LIVRAISON (EXACT WEB `sendSelectedOrders`)
// ============================================================================

Future<bool> showBatchSendToDeliverySheet(
  BuildContext context,
  AppState state,
  List<OrderModel> initialSelected,
) async {
  if (initialSelected.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        backgroundColor: XfyColors.amber,
        content: Text('Cochez d\'abord une ou plusieurs commandes à envoyer.'),
      ),
    );
    return false;
  }

  final res = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _BatchSendToDeliverySheet(
      state: state,
      selectedOrderIds: initialSelected.map((o) => o.id).toList(),
    ),
  );
  return res == true;
}

class _BatchSendToDeliverySheet extends StatefulWidget {
  const _BatchSendToDeliverySheet({
    required this.state,
    required this.selectedOrderIds,
  });

  final AppState state;
  final List<int> selectedOrderIds;

  @override
  State<_BatchSendToDeliverySheet> createState() =>
      _BatchSendToDeliverySheetState();
}

class _BatchSendToDeliverySheetState extends State<_BatchSendToDeliverySheet> {
  String? _selectedCarrier;
  bool _sending = false;
  ({
    int succeeded,
    int failed,
    List<({int orderId, bool success, String? tracking, String? error})> items,
  })? _report;

  @override
  void initState() {
    super.initState();
    final configured = widget.state.deliveryCompanies;
    _selectedCarrier = configured.isNotEmpty ? configured.first : 'intigo';
  }

  List<OrderModel> _currentSelectedOrders() {
    final idSet = widget.selectedOrderIds.toSet();
    return widget.state.orders.where((o) => idSet.contains(o.id)).toList();
  }

  Future<void> _sendAll(List<OrderModel> readyOrders) async {
    if (_sending || readyOrders.isEmpty || _selectedCarrier == null) return;
    HapticFeedback.mediumImpact();
    setState(() => _sending = true);
    try {
      final result = await widget.state.sendOrdersBatchToCarrier(
        targets: readyOrders,
        carrier: _selectedCarrier!,
      );
      if (!mounted) return;
      setState(() {
        _sending = false;
        _report = result;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: XfyColors.rose, content: Text('Erreur : $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final allSel = _currentSelectedOrders();
    final skipped = <OrderModel>[];
    final incomplete = <OrderModel>[];
    final ready = <OrderModel>[];

    for (final o in allSel) {
      if (!o.canDispatchToCarrier) {
        skipped.add(o);
      } else if (o.hasMissingDeliveryFields) {
        incomplete.add(o);
      } else {
        ready.add(o);
      }
    }

    final configured = widget.state.deliveryCompanies;
    final carrierOptions = configured.isNotEmpty
        ? configured
            .map((c) => (id: c, label: OrderModel.formatCarrierLabel(c)))
            .toList()
        : OrderWebTools.allCarriers;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      minChildSize: 0.5,
      maxChildSize: 0.94,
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
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: XfyColors.indigoSoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.local_shipping_rounded,
                        color: XfyColors.indigo,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Envoyer plusieurs commandes',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: XfyColors.ink,
                            ),
                          ),
                          Text(
                            '${allSel.length} sélectionnée(s) • ${ready.length} prête(s)',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: XfyColors.inkSecondary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () =>
                          Navigator.pop(context, _report != null && _report!.succeeded > 0),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView(
                  controller: scrollCtrl,
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                  children: [
                    if (_report != null) ...[
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: _report!.failed == 0
                              ? XfyColors.emeraldSoft
                              : XfyColors.amberSoft,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '✅ ${_report!.succeeded} envoyée(s) • ${_report!.failed} erreur(s)',
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: XfyColors.ink,
                              ),
                            ),
                            const SizedBox(height: 10),
                            ..._report!.items.map(
                              (it) {
                                final code = allSel
                                    .where((o) => o.id == it.orderId)
                                    .map((o) => o.displayCode)
                                    .firstOrNull ?? 'CMD-${it.orderId}';
                                return Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Row(
                                  children: [
                                    Icon(
                                      it.success
                                          ? Icons.check_circle_rounded
                                          : Icons.error_rounded,
                                      size: 16,
                                      color: it.success
                                          ? XfyColors.emerald
                                          : XfyColors.rose,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        it.success
                                            ? '$code → ${it.tracking ?? 'Envoyé'}'
                                            : '$code → ${it.error ?? 'Échec'}',
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                              },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: XfyColors.primaryVibrant,
                          minimumSize: const Size.fromHeight(48),
                        ),
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('Terminer'),
                      ),
                    ] else ...[
                      const Text(
                        '1. Choisir la société de livraison',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: XfyColors.ink,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: carrierOptions.map((c) {
                          final active = _selectedCarrier == c.id;
                          return ChoiceChip(
                            selected: active,
                            showCheckmark: false,
                            avatar: Icon(
                              Icons.local_shipping_outlined,
                              size: 16,
                              color: active ? Colors.white : XfyColors.indigo,
                            ),
                            label: Text(c.label),
                            selectedColor: XfyColors.primaryVibrant,
                            backgroundColor: XfyColors.indigoSoft,
                            labelStyle: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: active ? Colors.white : XfyColors.indigo,
                            ),
                            onSelected: _sending
                                ? null
                                : (_) =>
                                    setState(() => _selectedCarrier = c.id),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 18),

                      // Commandes prêtes
                      if (ready.isNotEmpty) ...[
                        Text(
                          '2. Commandes prêtes à expédier (${ready.length})',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: XfyColors.emerald,
                          ),
                        ),
                        const SizedBox(height: 8),
                        ...ready.map(
                          (o) => Container(
                            margin: const EdgeInsets.only(bottom: 7),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: XfyColors.emeraldSoft.withValues(alpha: 0.55),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: XfyColors.emerald.withValues(alpha: 0.3),
                              ),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.check_circle_outline_rounded,
                                  size: 18,
                                  color: XfyColors.emerald,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${o.displayCode} • ${o.nom}',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 13,
                                        ),
                                      ),
                                      Text(
                                        '${o.locationLabel} • ${XfyFormatters.formatTnd(o.effectiveTotal)}',
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          color: XfyColors.inkSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],

                      // Commandes avec champs manquants (1 tap pour compléter sur place!)
                      if (incomplete.isNotEmpty) ...[
                        Text(
                          'Champs manquants à compléter (${incomplete.length})',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFFB45309),
                          ),
                        ),
                        const SizedBox(height: 8),
                        ...incomplete.map(
                          (o) => Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(11),
                            decoration: BoxDecoration(
                              color: XfyColors.amberSoft.withValues(alpha: 0.65),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: XfyColors.amber.withValues(alpha: 0.35),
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
                                        '${o.displayCode} • ${o.nom}',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 13,
                                        ),
                                      ),
                                      Text(
                                        'Manque : ${o.missingDeliveryFields.join(', ')}',
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          color: Color(0xFF92400E),
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (!o.isLockedForEdit)
                                  TextButton(
                                    onPressed: _sending
                                        ? null
                                        : () async {
                                            await showModalBottomSheet(
                                              context: context,
                                              isScrollControlled: true,
                                              useSafeArea: true,
                                              builder: (_) =>
                                                  SendToDeliverySheet(
                                                state: widget.state,
                                                order: o,
                                                dispatchMode: false,
                                              ),
                                            );
                                            if (mounted) setState(() {});
                                          },
                                    child: Text(
                                      o.isExchangeOrder
                                          ? 'Modifier'
                                          : 'Compléter',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],

                      // Commandes déjà expédiées / annulées / encaissées (ignorées)
                      if (skipped.isNotEmpty) ...[
                        Container(
                          padding: const EdgeInsets.all(11),
                          decoration: BoxDecoration(
                            color: XfyColors.canvas,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: XfyColors.border),
                          ),
                          child: Text(
                            'Ignorées (${skipped.length}) : déjà expédiées, encaissées ou annulées (${skipped.map((e) => e.displayCode).join(', ')}).',
                            style: const TextStyle(
                              fontSize: 12,
                              color: XfyColors.inkSecondary,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],

                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: XfyColors.primaryVibrant,
                          foregroundColor: Colors.white,
                          minimumSize: const Size.fromHeight(50),
                        ),
                        onPressed:
                            (_sending || ready.isEmpty || _selectedCarrier == null)
                                ? null
                                : () => _sendAll(ready),
                        icon: _sending
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.send_rounded, size: 19),
                        label: Text(
                          _sending
                              ? 'Envoi en cours...'
                              : ready.isEmpty
                                  ? 'Complétez les champs pour envoyer'
                                  : 'Envoyer ${ready.length} commande(s) à ${OrderModel.formatCarrierLabel(_selectedCarrier!)}',
                          style: const TextStyle(fontWeight: FontWeight.w800),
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
    );
  }
}

// ============================================================================
// 2. DÉPLACER LES COMMANDES VERS UNE AUTRE DATE (EXACT WEB `moveSelectedOrdersToDate`)
// ============================================================================

Future<DateTime?> showMoveOrdersDateSheet(
  BuildContext context,
  AppState state,
  List<OrderModel> selectedOrders,
) async {
  if (selectedOrders.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        backgroundColor: XfyColors.amber,
        content: Text('Sélectionnez au moins une commande à déplacer.'),
      ),
    );
    return null;
  }

  DateTime targetDate = DateTime.now().add(const Duration(days: 1));
  bool saving = false;

  return showModalBottomSheet<DateTime>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setModal) {
        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        final tomorrow = today.add(const Duration(days: 1));
        final afterTomorrow = today.add(const Duration(days: 2));

        String fmtDate(DateTime d) =>
            '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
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
                const SizedBox(height: 14),
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: XfyColors.primarySoft,
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: const Icon(
                        Icons.event_repeat_rounded,
                        color: XfyColors.primaryVibrant,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Déplacer les commandes',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: XfyColors.ink,
                            ),
                          ),
                          Text(
                            '${selectedOrders.length} commande(s) sélectionnée(s)',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: XfyColors.inkSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final opt in [
                      (label: 'Aujourd\'hui', date: today),
                      (label: 'Demain', date: tomorrow),
                      (label: 'Après-demain', date: afterTomorrow),
                    ])
                      ChoiceChip(
                        label: Text(opt.label),
                        selected: DateTime(
                              targetDate.year,
                              targetDate.month,
                              targetDate.day,
                            ) ==
                            opt.date,
                        onSelected: saving
                            ? null
                            : (_) => setModal(() => targetDate = opt.date),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    alignment: Alignment.centerLeft,
                  ),
                  onPressed: saving
                      ? null
                      : () async {
                          final picked = await showDatePicker(
                            context: ctx,
                            initialDate: targetDate,
                            firstDate: DateTime(2023, 1, 1),
                            lastDate: DateTime(now.year + 2, 12, 31),
                          );
                          if (picked != null) {
                            setModal(() => targetDate = picked);
                          }
                        },
                  icon: const Icon(Icons.calendar_month_rounded),
                  label: Text(
                    'Nouvelle date : ${fmtDate(targetDate)}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: XfyColors.primaryVibrant,
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: saving
                      ? null
                      : () async {
                          setModal(() => saving = true);
                          try {
                            final moved = await state.moveOrdersToDate(
                              selectedOrders,
                              targetDate,
                            );
                            if (ctx.mounted) {
                              Navigator.pop(ctx, targetDate);
                            }
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  backgroundColor: XfyColors.emerald,
                                  content: Text(
                                    '$moved commande(s) déplacée(s) au ${fmtDate(targetDate)}.',
                                  ),
                                ),
                              );
                            }
                          } catch (e) {
                            setModal(() => saving = false);
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  backgroundColor: XfyColors.rose,
                                  content: Text('Erreur : $e'),
                                ),
                              );
                            }
                          }
                        },
                  icon: saving
                      ? const SizedBox(
                          width: 17,
                          height: 17,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.check_rounded),
                  label: Text(
                    saving
                        ? 'Déplacement en cours...'
                        : 'Confirmer le déplacement',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

// ============================================================================
// 3. PALETTE COULEURS WEB 6×10 (EXACT WEB `selectColor`)
// ============================================================================

Future<bool> showColorPaletteSheet(
  BuildContext context,
  AppState state,
  List<OrderModel> selectedOrders,
) async {
  if (selectedOrders.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        backgroundColor: XfyColors.amber,
        content: Text(
          'Sélectionnez au moins une commande pour appliquer une couleur.',
        ),
      ),
    );
    return false;
  }

  final pickedHex = await showModalBottomSheet<String>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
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
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(Icons.palette_rounded, color: XfyColors.primaryVibrant),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Choisir une couleur (${selectedOrders.length})',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: XfyColors.ink,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(ctx, '#ffffff'),
                  child: const Text('Réinitialiser'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ...kXfyWebOrderColors.map(
              (row) => Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: row.map((hex) {
                    final color = Color(
                      int.parse('FF${hex.replaceFirst('#', '')}', radix: 16),
                    );
                    return Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2.5),
                        child: GestureDetector(
                          onTap: () {
                            HapticFeedback.selectionClick();
                            Navigator.pop(ctx, hex);
                          },
                          child: AspectRatio(
                            aspectRatio: 1,
                            child: Container(
                              decoration: BoxDecoration(
                                color: color,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: Colors.black.withValues(alpha: 0.14),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  if (pickedHex == null || !context.mounted) return false;
  try {
    final count = await state.applyColorToOrders(selectedOrders, pickedHex);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: XfyColors.emerald,
          content: Text('Couleur appliquée à $count commande(s).'),
        ),
      );
    }
    return true;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: XfyColors.rose, content: Text('Erreur : $e')),
      );
    }
    return false;
  }
}

// ============================================================================
// 4. ÉCHANGE — 100 % IDENTIQUE AU WEB (`activateSelectedOrdersAsExchange`)
//    • 1 seule commande à la fois -> `POST /commande/{id}/duplicate-exchange`
//    • Crée une nouvelle commande `en_cours` marquée Échange avec `oldBordereau`
//    • Sur la commande d'échange : client/adresse/commentaire verrouillés,
//      seuls Produit(s), Quantité et Total COD (0 DT possible) sont modifiables
// ============================================================================

Future<({bool changed, OrderModel? createdExchange})> showExchangeActionsSheet(
  BuildContext context,
  AppState state,
  List<OrderModel> selectedOrders,
) async {
  if (selectedOrders.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        backgroundColor: XfyColors.amber,
        content: Text(
          'Veuillez sélectionner une commande pour configurer l\'échange.',
        ),
      ),
    );
    return (changed: false, createdExchange: null);
  }

  if (selectedOrders.length > 1) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        backgroundColor: XfyColors.amber,
        content: Text(
          'Veuillez sélectionner une seule commande pour configurer l\'échange.',
        ),
      ),
    );
    return (changed: false, createdExchange: null);
  }

  final res =
      await showModalBottomSheet<({bool changed, OrderModel? createdExchange})>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _ExchangeActionsSheet(
      state: state,
      order: selectedOrders.first,
      parentContext: context,
    ),
  );
  return res ?? (changed: false, createdExchange: null);
}

class _ExchangeActionsSheet extends StatefulWidget {
  const _ExchangeActionsSheet({
    required this.state,
    required this.order,
    required this.parentContext,
  });

  final AppState state;
  final OrderModel order;
  final BuildContext parentContext;

  @override
  State<_ExchangeActionsSheet> createState() => _ExchangeActionsSheetState();
}

class _ExchangeActionsSheetState extends State<_ExchangeActionsSheet> {
  bool _working = false;

  void _showMsg(String text, {Color? bg}) {
    if (!widget.parentContext.mounted) return;
    ScaffoldMessenger.of(widget.parentContext).showSnackBar(
      SnackBar(backgroundColor: bg, content: Text(text)),
    );
  }

  Future<void> _duplicateAsExchange() async {
    setState(() => _working = true);
    HapticFeedback.mediumImpact();
    try {
      final created = await widget.state.duplicateOrderAsExchange(widget.order);
      if (mounted) {
        Navigator.pop<({bool changed, OrderModel? createdExchange})>(
          context,
          (changed: true, createdExchange: created),
        );
      }
      _showMsg(
        'Nouvelle commande d\'échange ${created.displayCode} créée avec succès.',
        bg: XfyColors.emerald,
      );
    } catch (e) {
      if (mounted) setState(() => _working = false);
      _showMsg('Erreur : $e', bg: XfyColors.rose);
    }
  }

  @override
  Widget build(BuildContext context) {
    final order = widget.order;
    final isAlreadyExchange = order.isExchangeOrder;
    final oldBord = (order.oldBordereau != null &&
            order.oldBordereau!.trim().isNotEmpty &&
            order.oldBordereau!.trim().toUpperCase() != 'N/A')
        ? order.oldBordereau!.trim()
        : null;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          14,
          20,
          MediaQuery.of(context).viewInsets.bottom + 20,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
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
              const SizedBox(height: 14),
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: XfyColors.amberSoft,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: const Icon(
                      Icons.swap_horiz_rounded,
                      color: Color(0xFFB45309),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isAlreadyExchange
                              ? 'Commande d\'Échange ${order.displayCode}'
                              : 'Marquer Échange',
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: XfyColors.ink,
                          ),
                        ),
                        Text(
                          '${order.displayCode} • ${order.nom}${order.hasBordereau ? ' • ${order.numeroBordereau}' : ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: XfyColors.inkSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: XfyColors.amberSoft.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: XfyColors.amber.withValues(alpha: 0.4),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (isAlreadyExchange) ...[
                      Text(
                        oldBord != null
                            ? 'Ancien N° Bordereau : $oldBord'
                            : 'Cette commande est marquée comme Échange.',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF92400E),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        order.isLockedForEdit
                            ? 'Cette commande d\'échange est verrouillée (déjà expédiée ou statut final).'
                            : 'Comme sur le Web : client, adresse et commentaire sont verrouillés. Modifiez les produits, quantités ou le total COD (0 DT autorisé) puis envoyez au transporteur.',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF92400E),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ] else ...[
                      const Text(
                        'Création d\'une nouvelle commande d\'échange (comme sur le Web)',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF92400E),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        order.hasBordereau
                            ? 'La commande ${order.displayCode} sera dupliquée en nouvelle commande « En cours » marquée Échange avec son ancien bordereau (${order.numeroBordereau}). Vous pourrez ensuite changer les produits et le total COD.'
                            : 'La commande ${order.displayCode} sera dupliquée en nouvelle commande « En cours » marquée Échange. Vous pourrez ensuite changer les produits et le total COD avant l\'expédition.',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF92400E),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              const SizedBox(height: 16),

              if (isAlreadyExchange && !order.isLockedForEdit) ...[
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: XfyColors.primaryVibrant,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: _working
                      ? null
                      : () async {
                          final edited = await showModalBottomSheet<
                              ({OrderModel order, String message})>(
                            context: context,
                            isScrollControlled: true,
                            useSafeArea: true,
                            builder: (_) => SendToDeliverySheet(
                              state: widget.state,
                              order: order,
                              dispatchMode: false,
                            ),
                          );
                          if (edited != null && context.mounted) {
                            Navigator.pop<
                                ({bool changed, OrderModel? createdExchange})>(
                              context,
                              (changed: true, createdExchange: null),
                            );
                            _showMsg(edited.message, bg: XfyColors.emerald);
                          }
                        },
                  icon: const Icon(Icons.edit_outlined, size: 19),
                  label: const Text(
                    'Modifier produit(s) / total de l\'échange',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: XfyColors.rose,
                    side: const BorderSide(color: XfyColors.rose),
                    minimumSize: const Size.fromHeight(46),
                  ),
                  onPressed: _working
                      ? null
                      : () async {
                          setState(() => _working = true);
                          try {
                            await widget.state.deactivateOrderExchange(order);
                            if (context.mounted) {
                              Navigator.pop<
                                  ({
                                    bool changed,
                                    OrderModel? createdExchange
                                  })>(
                                context,
                                (changed: true, createdExchange: null),
                              );
                            }
                            _showMsg(
                              'Statut d\'échange retiré de la commande ${order.displayCode}.',
                            );
                          } catch (e) {
                            if (mounted) setState(() => _working = false);
                            _showMsg('Erreur : $e', bg: XfyColors.rose);
                          }
                        },
                  icon: const Icon(Icons.remove_circle_outline_rounded),
                  label: const Text('Retirer le statut Échange'),
                ),
              ] else ...[
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFD97706),
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: _working ? null : _duplicateAsExchange,
                  icon: _working
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.swap_horiz_rounded, size: 20),
                  label: Text(
                    _working
                        ? 'Création de l\'échange...'
                        : 'Créer la commande d\'échange',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================================
// 5. RÉSUMÉ DES PRODUITS (EXACT WEB `openProductSummaryModal`)
// ============================================================================

Future<void> showProductSummarySheet(
  BuildContext context,
  List<OrderModel> orders, {
  bool isSelection = false,
}) async {
  final summary = OrderWebTools.computeProductSummary(orders);
  final totalUnits = summary.fold<int>(0, (acc, e) => acc + e.quantity);

  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.65,
      minChildSize: 0.4,
      maxChildSize: 0.9,
      builder: (ctx, scrollCtrl) => SafeArea(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 16),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xFF4F46E5), Color(0xFF3B82F6)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.inventory_2_rounded,
                    color: Colors.white,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Résumé des produits',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          '${isSelection ? 'Sélection' : 'Commandes affichées'} : ${orders.length} cmd • $totalUnits pièce(s)',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.9),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (summary.isNotEmpty)
                    IconButton(
                      tooltip: 'Copier le résumé',
                      onPressed: () {
                        final text = summary
                            .map((e) => '• ${e.name} : x${e.quantity}')
                            .join('\n');
                        Clipboard.setData(ClipboardData(text: text));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Résumé copié !')),
                        );
                      },
                      icon: const Icon(Icons.copy_rounded, color: Colors.white),
                    ),
                  IconButton(
                    onPressed: () => Navigator.pop(ctx),
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                  ),
                ],
              ),
            ),
            Expanded(
              child: summary.isEmpty
                  ? const Center(
                      child: Text(
                        'Aucun produit trouvé pour les commandes chargées.',
                        style: TextStyle(color: XfyColors.inkSecondary),
                      ),
                    )
                  : ListView.separated(
                      controller: scrollCtrl,
                      padding: const EdgeInsets.all(16),
                      itemCount: summary.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (_, i) {
                        final item = summary[i];
                        return Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: XfyColors.border),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  item.name,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: XfyColors.ink,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFE0E7FF),
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Text(
                                  '${item.quantity}',
                                  style: const TextStyle(
                                    color: Color(0xFF4338CA),
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13.5,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    ),
  );
}

// ============================================================================
// 6. MESSAGES RAPIDES WHATSAPP (EXACT WEB `isMsgRapideModalOpen`)
// ============================================================================

Future<void> showQuickMessagesSheet(
  BuildContext context,
  AppState state,
  OrderModel order,
) async {
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _QuickMessagesSheet(state: state, order: order),
  );
}

class _QuickMessagesSheet extends StatefulWidget {
  const _QuickMessagesSheet({required this.state, required this.order});

  final AppState state;
  final OrderModel order;

  @override
  State<_QuickMessagesSheet> createState() => _QuickMessagesSheetState();
}

class _QuickMessagesSheetState extends State<_QuickMessagesSheet> {
  List<Map<String, dynamic>> _messages = [];
  bool _loading = true;
  bool _creating = false;
  bool _customMode = false;
  String? _selectedText;

  final _titleCtrl = TextEditingController();
  final _newMsgCtrl = TextEditingController();
  final _customCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _customCtrl.text =
        'Bonjour ${widget.order.nom}, nous vous contactons au sujet de votre commande ${widget.order.displayCode}.';
    _load();
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _newMsgCtrl.dispose();
    _customCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final storeId = widget.state.selectedStore?.id;
    if (storeId == null) {
      setState(() => _loading = false);
      return;
    }
    try {
      final list = await widget.state.api.getQuickMessages(storeId);
      if (!mounted) return;
      setState(() {
        _messages = list;
        _loading = false;
        if (list.isEmpty) {
          _customMode = true;
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _customMode = true;
        });
      }
    }
  }

  Future<void> _saveNewMessage() async {
    final storeId = widget.state.selectedStore?.id;
    if (storeId == null) return;
    if (_titleCtrl.text.trim().isEmpty || _newMsgCtrl.text.trim().isEmpty) {
      return;
    }
    try {
      final created = await widget.state.api.createQuickMessage(
        storeId,
        titre: _titleCtrl.text.trim(),
        message: _newMsgCtrl.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        _messages = [..._messages, created];
        _selectedText = created['message']?.toString();
        _creating = false;
        _titleCtrl.clear();
        _newMsgCtrl.clear();
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: XfyColors.rose, content: Text('Erreur : $e')),
      );
    }
  }

  Future<void> _deleteMessage(int msgId) async {
    try {
      await widget.state.api.deleteQuickMessage(msgId);
      if (!mounted) return;
      setState(() {
        _messages.removeWhere((m) => (m['id'] as num?)?.toInt() == msgId);
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: XfyColors.rose, content: Text('Erreur : $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview =
        _customMode ? _customCtrl.text.trim() : (_selectedText ?? '').trim();
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return AnimatedPadding(
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: bottomInset),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: bottomInset > 0 ? 0.92 : 0.80,
        minChildSize: 0.55,
        maxChildSize: 0.94,
        builder: (context, scrollCtrl) => SafeArea(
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
              padding: const EdgeInsets.fromLTRB(20, 12, 12, 10),
              child: Row(
                children: [
                  const Icon(
                    Icons.chat_rounded,
                    color: Color(0xFF16A34A),
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Messages Rapides WhatsApp',
                          style: TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: XfyColors.ink,
                          ),
                        ),
                        Text(
                          '${widget.order.nom} • ${widget.order.phoneNumber}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: XfyColors.inkSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      _creating = !_creating;
                      _customMode = false;
                    }),
                    child: Text(_creating ? 'Annuler' : '+ Ajouter'),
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
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
                children: [
                  if (_creating) ...[
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(14),
                        border: const Border(
                          left: BorderSide(color: Color(0xFF25D366), width: 4),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'Nouveau message à enregistrer',
                            style: TextStyle(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _titleCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Titre (ex: Confirmation Commande)',
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _newMsgCtrl,
                            maxLines: 3,
                            decoration: const InputDecoration(
                              labelText: 'Contenu du message',
                            ),
                          ),
                          const SizedBox(height: 10),
                          FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFF16A34A),
                              minimumSize: const Size.fromHeight(44),
                            ),
                            onPressed: _saveNewMessage,
                            child: const Text('Enregistrer le message'),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],

                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Messages enregistrés (${_messages.length})',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: XfyColors.inkSecondary,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => setState(() {
                          _customMode = !_customMode;
                          _creating = false;
                        }),
                        icon: const Icon(Icons.edit_note_rounded, size: 18),
                        label: Text(
                          _customMode ? 'Messages rapides' : 'Message libre',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  if (_customMode)
                    TextField(
                      controller: _customCtrl,
                      maxLines: 4,
                      scrollPadding:
                          const EdgeInsets.fromLTRB(20, 20, 20, 140),
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Message personnalisé WhatsApp',
                      ),
                    )
                  else if (_loading)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (_messages.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: XfyColors.canvas,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Text(
                        'Aucun message rapide enregistré. Cliquez sur "+ Ajouter" ou utilisez "Message libre".',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: XfyColors.inkSecondary),
                      ),
                    )
                  else
                    ..._messages.map((m) {
                      final id = (m['id'] as num?)?.toInt();
                      final title = (m['titre'] ?? '').toString();
                      final msg = (m['message'] ?? '').toString();
                      final selected = _selectedText == msg;
                      return GestureDetector(
                        onTap: () => setState(() => _selectedText = msg),
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: selected
                                ? const Color(0xFFDCF8C6)
                                : Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: selected
                                  ? const Color(0xFF25D366)
                                  : XfyColors.border,
                              width: selected ? 1.8 : 1,
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (title.isNotEmpty)
                                      Text(
                                        title,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 13.5,
                                        ),
                                      ),
                                    const SizedBox(height: 3),
                                    Text(
                                      msg,
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        color: XfyColors.inkSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (id != null)
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => _deleteMessage(id),
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                    color: XfyColors.rose,
                                    size: 19,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    }),

                  if (preview.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF9FAFB),
                        borderRadius: BorderRadius.circular(10),
                        border: const Border(
                          left: BorderSide(color: Color(0xFF25D366), width: 3.5),
                        ),
                      ),
                      child: Text(
                        preview,
                        style: const TextStyle(fontSize: 13, height: 1.4),
                      ),
                    ),
                  ],

                  const SizedBox(height: 16),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF25D366),
                      foregroundColor: Colors.white,
                      minimumSize: const Size.fromHeight(50),
                    ),
                    onPressed: (preview.isEmpty ||
                            widget.order.phoneNumber.trim().isEmpty)
                        ? null
                        : () {
                            Navigator.pop(context);
                            XfyFormatters.launchWhatsApp(
                              widget.order.phoneNumber,
                              message: preview,
                            );
                          },
                    icon: const Icon(Icons.chat_rounded, size: 20),
                    label: Text(
                      'Envoyer via WhatsApp à ${widget.order.phoneNumber}',
                      style: const TextStyle(fontWeight: FontWeight.w800),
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

// ============================================================================
// 7. CHANGEMENT DE STATUT EN MASSE (LOT)
// ============================================================================

Future<bool> showBulkStatusSheet(
  BuildContext context,
  AppState state,
  List<OrderModel> selectedOrders,
) async {
  if (selectedOrders.isEmpty) return false;
  final modifiable =
      selectedOrders.where((o) => !o.isStatusChangeLocked).toList();
  if (modifiable.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        backgroundColor: XfyColors.amber,
        content: Text(
          'Le statut des commandes sélectionnées est verrouillé (Retournée, Annulée ou En Entrepôt).',
        ),
      ),
    );
    return false;
  }
  final anyShipped = modifiable.any((o) => o.hasBordereau);
  final chosen = await showModalBottomSheet<String>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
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
            const SizedBox(height: 14),
            Text(
              'Changer le statut XFY (${modifiable.length} commande(s))',
              style: const TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.w800,
                color: XfyColors.ink,
              ),
            ),
            if (anyShipped) ...[
              const SizedBox(height: 4),
              const Text(
                'Les commandes déjà expédiées ne peuvent pas repasser en « En cours » ou « Pas de réponse ».',
                style: TextStyle(
                  fontSize: 11.5,
                  color: XfyColors.inkSecondary,
                ),
              ),
            ],
            const SizedBox(height: 12),
            ...XfyFormatters.selectableStatuses.map((meta) {
              final allowedForAny =
                  modifiable.any((o) => o.isStatusOptionAllowed(meta.key));
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Opacity(
                  opacity: allowedForAny ? 1.0 : 0.35,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: allowedForAny
                        ? () => Navigator.pop(ctx, meta.key)
                        : null,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      decoration: BoxDecoration(
                        color: meta.bgColor,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Icon(meta.icon, color: meta.color, size: 19),
                          const SizedBox(width: 10),
                          Text(
                            meta.label,
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              color: meta.color,
                            ),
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
    ),
  );
  if (chosen == null || !context.mounted) return false;
  try {
    final n = await state.bulkUpdateOrdersStatus(modifiable, chosen);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: XfyColors.emerald,
          content: Text(
            '$n commande(s) passée(s) à ${XfyFormatters.statusMeta(chosen).label}.',
          ),
        ),
      );
    }
    return true;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: XfyColors.rose, content: Text('Erreur : $e')),
      );
    }
    return false;
  }
}
