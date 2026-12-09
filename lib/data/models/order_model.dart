import 'dart:math' as math;
import 'package:material_ui/material_ui.dart' show Color;
import '../../core/utils/formatters.dart';

class OrderLineItem {
  const OrderLineItem({
    required this.name,
    required this.quantity,
    required this.unitPrice,
  });

  final String name;
  final int quantity;
  final double unitPrice;

  double get lineTotal => unitPrice * quantity;
}

class OrderModel {
  OrderModel({
    required this.id,
    required this.nom,
    required this.phoneNumber,
    required this.status,
    this.storeId,
    this.produit,
    this.quantite,
    this.prix,
    this.total,
    this.manualTotal = false,
    this.manualTotalValue,
    this.fraisLivraison,
    this.adresse,
    this.gouvernorat,
    this.ville,
    this.zone,
    this.commentaire,
    this.numeroBordereau,
    this.statutIntigo,
    this.deliveryCompany,
    this.image,
    this.imageBase64,
    this.phone2,
    this.reference,
    this.emetteur,
    this.lien,
    this.exchange = false,
    this.timestamp,
    this.dateCommande,
    this.createdAt,
    this.dateLivraison,
    this.dateRetour,
    this.datePremierRetour,
    this.dayMonth,
    this.monthYear,
    this.paymentMethod,
    this.paymentStatus,
    this.color,
    this.oldBordereau,
    this.exchangePrice,
    this.exchangeComment,
    this.clientRating,
    this.duplicateCountToday,
    this.isNewClient,
    this.clientTotalOrders,
    this.clientDeliveredOrders,
    this.clientReturnedOrders,
    this.clientCancelledOrders,
    this.rawJson = const {},
  });

  static final RegExp _nonNumericRe = RegExp(r'[^0-9.]');
  static final RegExp _nonSignedNumericRe = RegExp(r'[^0-9.-]');

  final int id;
  final int? storeId;
  final String nom;
  final String phoneNumber;
  final String status;
  final String? produit;
  final String? quantite;
  final String? prix;
  final double? total;
  final bool manualTotal;
  final double? manualTotalValue;
  final double? fraisLivraison;
  final String? adresse;
  final String? gouvernorat;
  final String? ville;
  final String? zone;
  final String? commentaire;
  final String? numeroBordereau;
  final String? statutIntigo;
  final String? deliveryCompany;
  final String? image;
  final String? imageBase64;
  final String? phone2;
  final String? reference;
  final String? emetteur;
  final String? lien;
  final bool exchange;
  final String? timestamp;
  final String? dateCommande;
  final String? createdAt;
  final String? dateLivraison;
  final String? dateRetour;
  final String? datePremierRetour;
  final String? dayMonth;
  final String? monthYear;
  final String? paymentMethod;
  final String? paymentStatus;
  final String? color;
  final String? oldBordereau;
  final double? exchangePrice;
  final String? exchangeComment;
  final int? clientRating;
  final int? duplicateCountToday;
  final bool? isNewClient;
  final int? clientTotalOrders;
  final int? clientDeliveredOrders;
  final int? clientReturnedOrders;
  final int? clientCancelledOrders;
  final Map<String, dynamic> rawJson;

  // Caches mémoïsés O(1) pour éviter de re-parser regex/dates/accents à chaque frame
  String? _cachedNormalizedStatus;
  String? _cachedUnifiedStatus;
  bool _creationDateComputed = false;
  DateTime? _cachedCreationDate;
  bool _analyticsDateComputed = false;
  DateTime? _cachedAnalyticsDate;
  List<OrderLineItem>? _cachedLineItems;
  double? _cachedProductRevenue;
  int? _cachedTotalUnits;
  double? _cachedEffectiveTotal;
  bool _arrivalComputed = false;
  ({DateTime date, bool hasTime})? _cachedArrival;
  String? _cachedLocationLabel;
  String? _cachedSearchBlob;

  /// Statut brut normalisé du champ `status`.
  String get normalizedStatus =>
      _cachedNormalizedStatus ??= XfyFormatters.normalizeStatus(status);

  /// Statut unifié multi-transporteurs 100 % IDENTIQUE au Web XFY (`status` + `statutIntigo`).
  String get unifiedStatus => _cachedUnifiedStatus ??=
      XfyFormatters.computeUnifiedStatus(
        status: status,
        statutIntigo: statutIntigo,
      );

  bool get isCancelled => unifiedStatus == 'annulee';
  bool get isReturned => unifiedStatus == 'retournee';
  bool get isDelivered => unifiedStatus == 'encaissee';

  /// Source d'image / capture d'écran associée à la commande (URL ou Base64).
  String? get captureSource {
    final img = image?.trim();
    if (img != null && img.isNotEmpty && img.toLowerCase() != 'null') {
      return img;
    }
    final b64 = imageBase64?.trim();
    if (b64 != null && b64.isNotEmpty && b64.toLowerCase() != 'null') {
      return b64.startsWith('data:image') ? b64 : 'data:image/jpeg;base64,$b64';
    }
    return null;
  }

  bool get hasCapture => captureSource != null;

  /// Statut réel retourné par la société de livraison (`statutIntigo`).
  String? get carrierStatusLabel {
    final s = statutIntigo?.trim();
    if (s == null ||
        s.isEmpty ||
        s.toUpperCase() == 'N/A' ||
        s.toLowerCase() == 'null') {
      return null;
    }
    return s;
  }

  bool get hasCarrierStatus => carrierStatusLabel != null;

  /// Nom formaté de la société de livraison.
  String? get formattedCarrierName {
    final raw = deliveryCompany?.trim();
    if (raw == null || raw.isEmpty || raw.toLowerCase() == 'null') return null;
    return formatCarrierLabel(raw);
  }

  static String formatCarrierLabel(String raw) {
    switch (raw.toLowerCase().trim()) {
      case 'navex':
        return 'Navex';
      case 'intigo':
        return 'Intigo';
      case 'jax':
        return 'JAX';
      case 'qwikpak':
        return 'QwikPak';
      case 'colissimo':
        return 'Colissimo';
      case 'first':
      case 'first delivery':
      case 'firstdelivery':
        return 'First Delivery';
      case 'x-delivery':
      case 'xdelivery':
        return 'X-Delivery';
      case 'cosmos':
        return 'Cosmos';
      case 'aramex':
        return 'Aramex';
      default:
        return raw;
    }
  }

  /// Vrai si la commande est un échange (flag `exchange` ou `oldBordereau` renseigné,
  /// exact Web `isExch`).
  bool get isExchangeOrder =>
      exchange ||
      (oldBordereau != null &&
          oldBordereau!.trim().isNotEmpty &&
          oldBordereau!.trim().toUpperCase() != 'N/A');

  /// Exact Web `isOrderCancelled(order)` (`order-list.component.ts`).
  bool get isCancelledLikeWeb {
    if (normalizedStatus == 'annulee') return true;
    final carrier = (statutIntigo ?? '').toLowerCase().trim();
    return carrier == 'annulation' ||
        carrier == 'annulé (pickup)' ||
        carrier == 'annule (pickup)' ||
        carrier == 'annulé' ||
        carrier == 'annule' ||
        carrier == 'supprimé' ||
        carrier == 'supprime';
  }

  /// Exact Web verrouillage modification (`order-list.component.html`) :
  /// dès que la commande est envoyée à la société de livraison (`hasBordereau`)
  /// ou passée à un statut verrouillé (`confirmee`, `traitee`, `encaissee`,
  /// `annulee`, `retournee`), on ne peut plus modifier ses champs.
  bool get isLockedForEdit {
    if (hasBordereau) return true;
    if (isCancelledLikeWeb) return true;
    final st = normalizedStatus;
    return st == 'confirmee' ||
        st == 'traitee' ||
        st == 'encaissee' ||
        st == 'annulee' ||
        st == 'retournee';
  }

  /// Exact Web : sur une commande d'Échange (`order.exchange`), les coordonnées
  /// client, l'adresse et le commentaire sont verrouillés ; seuls Produit(s),
  /// Quantité et Total restent modifiables tant qu'elle n'est pas encore expédiée.
  bool get isClientAndAddressLocked => isLockedForEdit || isExchangeOrder;

  /// Exact Web verrouillage complet du sélecteur de statut (`order-list.component.html:968`).
  bool get isStatusChangeLocked {
    if (normalizedStatus == 'retournee') return true;
    if (isCancelledLikeWeb) return true;
    final carrier = (statutIntigo ?? '').trim().toLowerCase();
    if (normalizedStatus == 'traitee' &&
        (carrier == 'en entrepôt' || carrier == 'en entrepot')) {
      return true;
    }
    return false;
  }

  /// Exact Web options autorisées dans le sélecteur de statut (`order-list.component.html:982`) :
  /// si la commande a un bordereau (envoyée au transporteur), impossible de
  /// revenir à `en_cours` ou `pas_de_reponse`.
  bool isStatusOptionAllowed(String statusKey) {
    if (isStatusChangeLocked) return false;
    if (hasBordereau) {
      return statusKey == 'confirmee' ||
          statusKey == 'traitee' ||
          statusKey == 'encaissee' ||
          statusKey == 'annulee';
    }
    return true;
  }

  /// Raison lisible du verrouillage d'édition.
  String? get editLockReason {
    if (hasBordereau) {
      return 'Commande envoyée à la société de livraison ($numeroBordereau) : modification bloquée comme sur le Web.';
    }
    if (isLockedForEdit) {
      return 'Commande au statut « ${XfyFormatters.statusMeta(normalizedStatus).label} » : modification bloquée comme sur le Web.';
    }
    return null;
  }

  bool get canDispatchToCarrier =>
      !hasBordereau && !isCancelledLikeWeb && !isDelivered && !isReturned;

  /// Liste lisible des champs manquants avant envoi à une société de livraison.
  List<String> get missingDeliveryFields {
    final missing = <String>[];
    if (nom.trim().isEmpty || nom.trim().toLowerCase() == 'non spécifié') {
      missing.add('Nom');
    }
    if (!XfyFormatters.isValidTunisianPhone(phoneNumber)) {
      missing.add('Téléphone (8 chiffres)');
    }
    if (!isExchangeOrder) {
      if (gouvernorat == null ||
          gouvernorat!.trim().isEmpty ||
          gouvernorat!.trim().toLowerCase() == 'non spécifié') {
        missing.add('Gouvernorat');
      }
      if (ville == null ||
          ville!.trim().isEmpty ||
          ville!.trim().toLowerCase() == 'non spécifié') {
        missing.add('Ville / Délégation');
      }
      if (adresse == null ||
          adresse!.trim().isEmpty ||
          adresse!.trim().toLowerCase() == 'non spécifié') {
        missing.add('Adresse');
      }
    }
    if (produit == null ||
        produit!.trim().isEmpty ||
        produit!.trim().toLowerCase() == 'non spécifié') {
      missing.add('Produit');
    }
    if (!isExchangeOrder && effectiveTotal <= 0) {
      missing.add('Total (DT)');
    }
    return missing;
  }

  bool get hasMissingDeliveryFields => missingDeliveryFields.isNotEmpty;

  /// Date de référence pour les statistiques/analytics, IDENTIQUE à `getOrderDate()` sur le Web :
  DateTime? get effectiveAnalyticsDate {
    if (_analyticsDateComputed) return _cachedAnalyticsDate;
    _analyticsDateComputed = true;
    final st = unifiedStatus;
    if (st == 'encaissee' && dateLivraison != null && dateLivraison!.isNotEmpty) {
      final parsed = XfyFormatters.parseDateRobust(dateLivraison);
      if (parsed != null) return _cachedAnalyticsDate = parsed;
    }
    if (st == 'retournee') {
      final retCandidate =
          (datePremierRetour != null && datePremierRetour!.trim().isNotEmpty)
              ? datePremierRetour
              : dateRetour;
      if (retCandidate != null && retCandidate.isNotEmpty) {
        final parsed = XfyFormatters.parseDateRobust(retCandidate);
        if (parsed != null) return _cachedAnalyticsDate = parsed;
      }
    }
    return _cachedAnalyticsDate = creationDate;
  }

  /// Date de création (utilisée dans l'onglet Commandes).
  DateTime? get creationDate {
    if (_creationDateComputed) return _cachedCreationDate;
    _creationDateComputed = true;
    for (final candidate in [timestamp, dateCommande, createdAt]) {
      if (candidate != null && candidate.trim().isNotEmpty) {
        final parsed = XfyFormatters.parseDateRobust(candidate);
        if (parsed != null) return _cachedCreationDate = parsed;
      }
    }
    return _cachedCreationDate = XfyFormatters.parseOrderDate(
      dayMonth: dayMonth,
      monthYear: monthYear,
    );
  }

  /// Découpe les commandes multi-produits séparées par `;` exactement comme le Web XFY.
  List<OrderLineItem> get parsedLineItems {
    final existing = _cachedLineItems;
    if (existing != null) return existing;

    final rawProd = produit ?? '';
    if (rawProd.trim().isEmpty) return _cachedLineItems = const [];

    final items = rawProd.split(';');
    final qtys = (quantite ?? '').split(';');
    final prices = (prix ?? '').split(';');
    final result = <OrderLineItem>[];

    for (int i = 0; i < items.length; i++) {
      final name = items[i].trim();
      if (name.isEmpty) continue;
      final qRaw = i < qtys.length ? qtys[i].trim() : '';
      final parsedQ = int.tryParse(qRaw);
      final qty = (parsedQ != null && parsedQ > 0) ? parsedQ : 1;

      final pRaw = i < prices.length ? prices[i] : '0';
      final cleaned = pRaw.replaceAll(',', '.').replaceAll(_nonNumericRe, '');
      final unitPrice = double.tryParse(cleaned) ?? 0;

      result.add(OrderLineItem(name: name, quantity: qty, unitPrice: unitPrice));
    }
    return _cachedLineItems = result;
  }

  /// Revenu produits hors frais de livraison, 100 % IDENTIQUE à `getOrderProductRevenue()` du Web.
  double get productRevenue {
    final existing = _cachedProductRevenue;
    if (existing != null) return existing;

    double sum = 0;
    final items = parsedLineItems;
    if (items.isNotEmpty && (prix ?? '').trim().isNotEmpty) {
      for (final item in items) {
        sum += item.lineTotal;
      }
    }
    if (sum == 0) {
      final grandTotal = (total != null && total! > 0)
          ? total!
          : (manualTotalValue ?? 0);
      final shipping = (fraisLivraison != null && fraisLivraison! > 0)
          ? fraisLivraison!
          : (grandTotal > 0 ? 7.0 : 0.0);
      sum = math.max(0.0, grandTotal - shipping);
    }
    return _cachedProductRevenue = sum;
  }

  int get totalUnitsCount {
    final existing = _cachedTotalUnits;
    if (existing != null) return existing;
    final items = parsedLineItems;
    if (items.isNotEmpty) {
      int sum = 0;
      for (final item in items) {
        sum += item.quantity;
      }
      return _cachedTotalUnits = sum;
    }
    final q = int.tryParse((quantite ?? '').trim());
    return _cachedTotalUnits = (q != null && q > 0) ? q : 1;
  }

  /// Total affiché au client sur la fiche commande (incluant livraison).
  double get effectiveTotal {
    final existing = _cachedEffectiveTotal;
    if (existing != null) return existing;
    if (total != null && (total! > 0 || manualTotal || isExchangeOrder)) {
      return _cachedEffectiveTotal = total!;
    }
    final rev = productRevenue;
    if (rev > 0) return _cachedEffectiveTotal = rev + (fraisLivraison ?? 0);
    final parsedPrix = XfyFormatters.parsePrice(prix);
    if (parsedPrix > 0) return _cachedEffectiveTotal = parsedPrix;
    return _cachedEffectiveTotal = 0;
  }

  String get locationLabel {
    final existing = _cachedLocationLabel;
    if (existing != null) return existing;
    final parts = [gouvernorat, ville, zone]
        .where((e) => e != null && e.trim().isNotEmpty)
        .map((e) => e!.trim())
        .toList();
    if (parts.isNotEmpty) return _cachedLocationLabel = parts.join(' • ');
    if (adresse != null && adresse!.trim().isNotEmpty) {
      return _cachedLocationLabel = adresse!.trim();
    }
    return _cachedLocationLabel = 'Adresse non précisée';
  }

  /// Code commande public (`CMD-XXXXXX`), utilisé partout dans l'interface à la place de l'ID SQL interne.
  String get displayCode {
    final ref = reference?.trim();
    if (ref != null && ref.isNotEmpty && ref.toLowerCase() != 'null') {
      return ref;
    }
    return 'CMD-$id';
  }

  /// Lien externe associé à l'émetteur (page produit, conversation, etc.) si valide.
  String? get cleanEmitterLink {
    final l = lien?.trim();
    if (l == null || l.isEmpty || l.toLowerCase() == 'null') return null;
    if (l.startsWith('http://') || l.startsWith('https://')) return l;
    return null;
  }

  bool get hasEmitterLink => cleanEmitterLink != null;

  /// Valeur nettoyée du champ `emetteur` (qui a créé la commande : Site, Robot, collaborateur, etc.).
  String get displayEmitter {
    final raw = emetteur?.trim();
    if (raw == null ||
        raw.isEmpty ||
        raw.toLowerCase() == 'null' ||
        raw.toLowerCase() == 'non spécifié' ||
        raw.toLowerCase() == 'non specifie') {
      return hasEmitterLink ? 'Site' : 'Manuellement';
    }
    final lower = raw.toLowerCase();
    if (lower.contains('replito') ||
        lower.contains('sales bot') ||
        lower.contains('chatbot') ||
        lower.contains('robot')) {
      if (lower.contains('replito')) return 'Robot (Replito)';
      return 'Robot';
    }
    if (lower.startsWith('manuel -') || lower == 'manuellement' || lower == 'manuel') {
      return 'Manuellement';
    }
    if (lower == 'site') return 'Site';
    if (lower.startsWith('site ')) {
      return 'Site${raw.substring(4)}';
    }
    return raw;
  }

  bool get isRobotEmitter {
    final lower = (emetteur ?? '').trim().toLowerCase();
    return lower.contains('replito') ||
        lower.contains('bot') ||
        lower.contains('robot') ||
        lower.contains('chatbot') ||
        lower.contains('ai sales');
  }

  bool get isSiteEmitter {
    final lower = displayEmitter.toLowerCase();
    return lower == 'site' ||
        lower.startsWith('site ') ||
        lower.startsWith('site(') ||
        lower.contains('web') ||
        lower.contains('boutique') ||
        lower.contains('storefront');
  }

  bool get isManualEmitter {
    final lower = displayEmitter.toLowerCase();
    return lower == 'manuellement' || lower.startsWith('manuel');
  }

  /// Chaîne concaténée en minuscules pour filtrage O(1) sans allocations répétées.
  String get searchBlob => _cachedSearchBlob ??=
      '$nom $phoneNumber $displayCode $id ${reference ?? ''} ${emetteur ?? ''} $displayEmitter ${produit ?? ''} ${numeroBordereau ?? ''} ${statutIntigo ?? ''} ${deliveryCompany ?? ''} $locationLabel'
          .toLowerCase();

  /// Horodatage d'arrivée réel parsé (avec détection heure présente vs date seule).
  ({DateTime date, bool hasTime})? get arrivalTimestamp {
    if (_arrivalComputed) return _cachedArrival;
    _arrivalComputed = true;
    ({DateTime date, bool hasTime})? best;
    for (final candidate in [timestamp, createdAt, dateCommande]) {
      final parsed = XfyFormatters.parseArrivalTimestamp(candidate);
      if (parsed == null) continue;
      if (parsed.hasTime) {
        best = parsed;
        break;
      }
      best ??= parsed;
    }
    return _cachedArrival = best;
  }

  /// Libellé court d'arrivée calculé dynamiquement par rapport au jour courant
  /// (ne devient jamais obsolète après minuit et reflète l'heure réelle d'arrivée).
  String get shortDateLabel {
    final arrival = arrivalTimestamp;
    if (arrival != null) {
      final parsed = arrival.date;
      final now = DateTime.now();
      final yesterday = now.subtract(const Duration(days: 1));
      final isToday = parsed.year == now.year &&
          parsed.month == now.month &&
          parsed.day == now.day;
      final isYesterday = parsed.year == yesterday.year &&
          parsed.month == yesterday.month &&
          parsed.day == yesterday.day;

      final dd = parsed.day.toString().padLeft(2, '0');
      final mo = parsed.month.toString().padLeft(2, '0');
      final dayLabel = isToday
          ? "Aujourd'hui"
          : (isYesterday ? 'Hier' : '$dd/$mo');

      if (!arrival.hasTime) {
        return dayLabel;
      }
      final hh = parsed.hour.toString().padLeft(2, '0');
      final mm = parsed.minute.toString().padLeft(2, '0');
      return '$dayLabel • $hh:$mm';
    }
    return XfyFormatters.formatShortDate(
      timestamp,
      createdAt: createdAt,
      dateCommande: dateCommande,
      dayMonth: dayMonth,
      monthYear: monthYear,
    );
  }

  /// Date planifiée (priorité à `dayMonth`/`monthYear` utilisés par "Déplacer", puis `creationDate`).
  DateTime? get scheduledDayDate {
    final byDayMonth = XfyFormatters.parseOrderDate(
      dayMonth: dayMonth,
      monthYear: monthYear,
    );
    return byDayMonth ?? creationDate;
  }

  /// Couleur de ligne / badge (comme la palette Google Sheets du Web).
  Color? get parsedColor {
    final raw = (color ?? '').trim().toLowerCase();
    if (raw.isEmpty ||
        raw == '#ffffff' ||
        raw == '#fff' ||
        raw == 'white' ||
        raw == 'transparent' ||
        raw == 'null') {
      return null;
    }
    final hex = raw.replaceFirst('#', '');
    if (hex.length == 6) {
      final v = int.tryParse('FF$hex', radix: 16);
      if (v != null) return Color(v);
    } else if (hex.length == 8) {
      final v = int.tryParse(hex, radix: 16);
      if (v != null) return Color(v);
    }
    return null;
  }

  /// Message d'alerte fiabilité client identique à `getClientAlertMessage()` du Web.
  String? get clientAlertMessage {
    final retours = clientReturnedOrders ?? 0;
    final annulations = clientCancelledOrders ?? 0;
    if (isNewClient == true) {
      return '1ère commande détectée. Aucun incident enregistré.';
    }
    if (retours > 0 || annulations > 0) {
      final parts = <String>[];
      if (retours > 0) parts.add('$retours retour(s)');
      if (annulations > 0) parts.add('$annulations annulée(s)');
      return 'Historique client : ${parts.join(', ')}.';
    }
    if ((clientTotalOrders ?? 0) > 1 || (clientDeliveredOrders ?? 0) > 0) {
      return 'Excellent client : 0 retour et 0 annulation.';
    }
    return null;
  }

  bool get hasBordereau =>
      numeroBordereau != null &&
      numeroBordereau!.trim().isNotEmpty &&
      numeroBordereau!.trim().toUpperCase() != 'N/A';

  OrderModel copyWith({
    String? nom,
    String? phoneNumber,
    String? phone2,
    String? produit,
    String? quantite,
    String? prix,
    double? total,
    bool? manualTotal,
    double? fraisLivraison,
    String? adresse,
    String? gouvernorat,
    String? ville,
    String? zone,
    String? status,
    String? commentaire,
    String? numeroBordereau,
    String? statutIntigo,
    String? deliveryCompany,
    String? envoyerAIntigo,
    String? dateLivraison,
    String? dayMonth,
    String? monthYear,
    String? color,
    String? oldBordereau,
    double? exchangePrice,
    String? exchangeComment,
    bool? exchange,
    String? image,
    String? timestamp,
  }) {
    final updatedRaw = Map<String, dynamic>.from(rawJson);
    if (nom != null) updatedRaw['nom'] = nom;
    if (phoneNumber != null) updatedRaw['phoneNumber'] = phoneNumber;
    if (phone2 != null) updatedRaw['phone2'] = phone2;
    if (produit != null) updatedRaw['produit'] = produit;
    if (quantite != null) updatedRaw['quantite'] = quantite;
    if (prix != null) updatedRaw['prix'] = prix;
    if (total != null) updatedRaw['total'] = total;
    if (manualTotal != null) updatedRaw['manualTotal'] = manualTotal;
    if (fraisLivraison != null) updatedRaw['fraisLivraison'] = fraisLivraison;
    if (adresse != null) updatedRaw['adresse'] = adresse;
    if (gouvernorat != null) updatedRaw['gouvernorat'] = gouvernorat;
    if (ville != null) updatedRaw['ville'] = ville;
    if (zone != null) updatedRaw['zone'] = zone;
    if (status != null) updatedRaw['status'] = status;
    if (commentaire != null) updatedRaw['commentaire'] = commentaire;
    if (numeroBordereau != null) updatedRaw['numeroBordereau'] = numeroBordereau;
    if (statutIntigo != null) updatedRaw['statutIntigo'] = statutIntigo;
    if (deliveryCompany != null) updatedRaw['deliveryCompany'] = deliveryCompany;
    if (envoyerAIntigo != null) updatedRaw['envoyerAIntigo'] = envoyerAIntigo;
    if (dateLivraison != null) updatedRaw['dateLivraison'] = dateLivraison;
    if (dayMonth != null) updatedRaw['dayMonth'] = dayMonth;
    if (monthYear != null) updatedRaw['monthYear'] = monthYear;
    if (color != null) updatedRaw['color'] = color;
    if (oldBordereau != null) updatedRaw['oldBordereau'] = oldBordereau;
    if (exchangePrice != null) updatedRaw['exchangePrice'] = exchangePrice;
    if (exchangeComment != null) updatedRaw['exchangeComment'] = exchangeComment;
    if (exchange != null) updatedRaw['exchange'] = exchange;
    if (image != null) updatedRaw['image'] = image;
    if (timestamp != null) updatedRaw['timestamp'] = timestamp;

    return OrderModel(
      id: id,
      storeId: storeId,
      nom: nom ?? this.nom,
      phoneNumber: phoneNumber ?? this.phoneNumber,
      status: status ?? this.status,
      produit: produit ?? this.produit,
      quantite: quantite ?? this.quantite,
      prix: prix ?? this.prix,
      total: total ?? this.total,
      manualTotal: manualTotal ?? this.manualTotal,
      manualTotalValue: manualTotalValue,
      fraisLivraison: fraisLivraison ?? this.fraisLivraison,
      adresse: adresse ?? this.adresse,
      gouvernorat: gouvernorat ?? this.gouvernorat,
      ville: ville ?? this.ville,
      zone: zone ?? this.zone,
      commentaire: commentaire ?? this.commentaire,
      numeroBordereau: numeroBordereau ?? this.numeroBordereau,
      statutIntigo: statutIntigo ?? this.statutIntigo,
      deliveryCompany: deliveryCompany ?? this.deliveryCompany,
      image: image ?? this.image,
      imageBase64: imageBase64,
      phone2: phone2 ?? this.phone2,
      reference: reference,
      emetteur: emetteur,
      lien: lien,
      exchange: exchange ?? this.exchange,
      timestamp: timestamp ?? this.timestamp,
      dateCommande: dateCommande,
      createdAt: createdAt,
      dateLivraison: dateLivraison ?? this.dateLivraison,
      dateRetour: dateRetour,
      datePremierRetour: datePremierRetour,
      dayMonth: dayMonth ?? this.dayMonth,
      monthYear: monthYear ?? this.monthYear,
      paymentMethod: paymentMethod,
      paymentStatus: paymentStatus,
      color: color ?? this.color,
      oldBordereau: oldBordereau ?? this.oldBordereau,
      exchangePrice: exchangePrice ?? this.exchangePrice,
      exchangeComment: exchangeComment ?? this.exchangeComment,
      clientRating: clientRating,
      duplicateCountToday: duplicateCountToday,
      isNewClient: isNewClient,
      clientTotalOrders: clientTotalOrders,
      clientDeliveredOrders: clientDeliveredOrders,
      clientReturnedOrders: clientReturnedOrders,
      clientCancelledOrders: clientCancelledOrders,
      rawJson: updatedRaw,
    );
  }

  /// Construit un payload JSON propre aligné avec `CommandeService.sanitizeOrderPayload`.
  Map<String, dynamic> toUpdatePayload({String? newStatus, String? newComment}) {
    const allowedStringFields = [
      'nom',
      'adresse',
      'gouvernorat',
      'ville',
      'zone',
      'produit',
      'commentaire',
      'quantite',
      'dateLivraison',
      'dateRetour',
      'datePremierRetour',
      'prix',
      'phoneNumber',
      'envoyerAIntigo',
      'statutIntigo',
      'numeroBordereau',
      'emetteur',
      'monthYear',
      'dayMonth',
      'color',
      'lien',
      'phone2',
      'client_email',
      'description',
      'additionalInfo',
      'image',
      'deliveryCompany',
      'oldBordereau',
      'exchangeComment',
      'reference',
      'paymentMethod',
      'paymentStatus',
    ];

    final payload = <String, dynamic>{'id': id};
    for (final field in allowedStringFields) {
      final val = rawJson[field];
      if (val != null) {
        payload[field] = val.toString();
      }
    }

    // Garantir que les champs typés modifiés écrasent rawJson
    payload['nom'] = nom;
    payload['phoneNumber'] = phoneNumber;
    if (phone2 != null) payload['phone2'] = phone2;
    if (produit != null) payload['produit'] = produit;
    if (quantite != null) payload['quantite'] = quantite;
    if (prix != null) payload['prix'] = prix;
    if (adresse != null) payload['adresse'] = adresse;
    if (gouvernorat != null) payload['gouvernorat'] = gouvernorat;
    if (ville != null) payload['ville'] = ville;
    if (zone != null) payload['zone'] = zone;
    if (commentaire != null) payload['commentaire'] = commentaire;
    if (numeroBordereau != null) payload['numeroBordereau'] = numeroBordereau;
    if (statutIntigo != null) payload['statutIntigo'] = statutIntigo;
    if (deliveryCompany != null) payload['deliveryCompany'] = deliveryCompany;
    if (dayMonth != null) payload['dayMonth'] = dayMonth;
    if (monthYear != null) payload['monthYear'] = monthYear;
    if (color != null) payload['color'] = color;
    if (image != null && image!.trim().isNotEmpty) payload['image'] = image;
    if (oldBordereau != null) payload['oldBordereau'] = oldBordereau;
    if (exchangePrice != null) payload['exchangePrice'] = exchangePrice;
    if (exchangeComment != null) payload['exchangeComment'] = exchangeComment;

    final targetStatus = XfyFormatters.normalizeStatus(newStatus ?? status);
    payload['status'] = targetStatus;
    if (dateLivraison != null) payload['dateLivraison'] = dateLivraison;
    if (targetStatus == 'encaissee') {
      final existingDl = (payload['dateLivraison'] ?? '').toString().trim();
      if (existingDl.isEmpty ||
          existingDl.toLowerCase() == 'non spécifié' ||
          existingDl.toLowerCase() == 'null') {
        final now = DateTime.now();
        String p2(int n) => n.toString().padLeft(2, '0');
        payload['dateLivraison'] =
            '${p2(now.day)}/${p2(now.month)}/${now.year} ${p2(now.hour)}:${p2(now.minute)}';
      }
    }
    if (newComment != null) {
      payload['commentaire'] = newComment;
    }
    if (total != null) payload['total'] = total;
    if (fraisLivraison != null) payload['fraisLivraison'] = fraisLivraison;
    payload['manualTotal'] = manualTotal;
    payload['exchange'] = exchange;

    return payload;
  }

  factory OrderModel.fromJson(Map<String, dynamic> json) {
    double? parseNullableDouble(dynamic v) {
      if (v == null || v is bool) return null;
      if (v is num) return v.toDouble();
      return double.tryParse(
        v.toString().replaceAll(',', '.').replaceAll(_nonSignedNumericRe, ''),
      );
    }

    int? parseNullableInt(dynamic v) {
      if (v == null) return null;
      if (v is num) return v.toInt();
      return int.tryParse(v.toString());
    }

    String? parseDateField(dynamic v) {
      if (v == null) return null;
      if (v is num) {
        return v.toInt().toString();
      }
      if (v is List && v.length >= 3) {
        final y = v[0].toString().padLeft(4, '0');
        final m = v[1].toString().padLeft(2, '0');
        final d = v[2].toString().padLeft(2, '0');
        if (v.length >= 5) {
          final h = v[3].toString().padLeft(2, '0');
          final min = v[4].toString().padLeft(2, '0');
          final sec = v.length >= 6
              ? v[5].toString().padLeft(2, '0')
              : '00';
          return '$y-$m-${d}T$h:$min:$sec';
        }
        return '$y-$m-$d';
      }
      final str = v.toString().trim();
      return str.isEmpty ? null : str;
    }

    String? productLabel = json['produit']?.toString();
    if ((productLabel == null || productLabel.trim().isEmpty) &&
        json['produits'] is List &&
        (json['produits'] as List).isNotEmpty) {
      final names = (json['produits'] as List)
          .whereType<Map>()
          .map((p) => (p['nom'] ?? p['name'] ?? '').toString())
          .where((n) => n.isNotEmpty)
          .toList();
      if (names.isNotEmpty) {
        productLabel = names.join('; ');
      }
    }

    int? parsedStoreId = parseNullableInt(json['storeId']);
    if (parsedStoreId == null && json['store'] is Map) {
      parsedStoreId = parseNullableInt((json['store'] as Map)['id']);
    }

    final isExchange = json['exchange'] == true ||
        json['exchange'] == 'true' ||
        json['exchange'] == 1 ||
        json['isExchange'] == true ||
        json['isExchange'] == 'true' ||
        json['is_exchange'] == true ||
        json['is_exchange'] == 'true' ||
        json['is_exchange'] == 1;

    final rawManual = json['manualTotal'] ?? json['manual_total'];
    final isManualTotal = rawManual == true ||
        rawManual == 'true' ||
        rawManual == 1 ||
        rawManual == '1';

    return OrderModel(
      id: parseNullableInt(json['id']) ?? 0,
      storeId: parsedStoreId,
      nom: (json['nom'] ?? json['client']?['nom'] ?? 'Client').toString(),
      phoneNumber:
          (json['phoneNumber'] ?? json['client']?['numeroTelephone'] ?? '')
              .toString(),
      status: (json['status'] ?? 'en_cours').toString(),
      produit: productLabel,
      quantite: json['quantite']?.toString(),
      prix: json['prix']?.toString(),
      total: parseNullableDouble(json['total']),
      manualTotal: isManualTotal,
      manualTotalValue: parseNullableDouble(json['manualTotal']),
      fraisLivraison:
          parseNullableDouble(json['fraisLivraison'] ?? json['frais_livraison']),
      adresse: json['adresse']?.toString(),
      gouvernorat: json['gouvernorat']?.toString(),
      ville: json['ville']?.toString(),
      zone: json['zone']?.toString(),
      commentaire: json['commentaire']?.toString(),
      numeroBordereau: json['numeroBordereau']?.toString(),
      statutIntigo: json['statutIntigo']?.toString(),
      deliveryCompany:
          (json['deliveryCompany'] ?? json['delivery_company'])?.toString(),
      image: json['image']?.toString(),
      imageBase64: json['imageBase64']?.toString(),
      phone2: json['phone2']?.toString(),
      reference: json['reference']?.toString(),
      emetteur: json['emetteur']?.toString(),
      lien: json['lien']?.toString(),
      exchange: isExchange,
      timestamp: parseDateField(json['timestamp']),
      dateCommande: parseDateField(json['dateCommande'] ?? json['date_commande']),
      createdAt: parseDateField(json['created_at'] ?? json['createdAt']),
      dateLivraison: parseDateField(json['dateLivraison']),
      dateRetour: parseDateField(json['dateRetour']),
      datePremierRetour: parseDateField(
        json['datePremierRetour'] ?? json['date_premier_retour'],
      ),
      dayMonth: json['dayMonth']?.toString(),
      monthYear: json['monthYear']?.toString(),
      paymentMethod: json['paymentMethod']?.toString(),
      paymentStatus: json['paymentStatus']?.toString(),
      color: json['color']?.toString(),
      oldBordereau:
          (json['oldBordereau'] ?? json['old_bordereau'])?.toString(),
      exchangePrice: parseNullableDouble(
        json['exchangePrice'] ?? json['exchange_price'],
      ),
      exchangeComment:
          (json['exchangeComment'] ?? json['exchange_comment'])?.toString(),
      clientRating: parseNullableInt(json['clientRating']),
      duplicateCountToday: parseNullableInt(json['duplicateCountToday']),
      isNewClient: json['isNewClient'] is bool ? json['isNewClient'] as bool : null,
      clientTotalOrders: parseNullableInt(json['clientTotalOrders']),
      clientDeliveredOrders: parseNullableInt(json['clientDeliveredOrders']),
      clientReturnedOrders: parseNullableInt(json['clientReturnedOrders']),
      clientCancelledOrders: parseNullableInt(json['clientCancelledOrders']),
      rawJson: json,
    );
  }
}
