import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xfy_mobile/core/l10n/app_l10n.dart';
import 'package:xfy_mobile/core/utils/formatters.dart';
import 'package:xfy_mobile/core/utils/xfy_stats_engine.dart';
import 'package:xfy_mobile/data/models/daily_budget_model.dart';
import 'package:xfy_mobile/data/models/order_model.dart';
import 'package:xfy_mobile/data/models/product_model.dart';
import 'package:xfy_mobile/data/models/store_settings_model.dart';
import 'package:xfy_mobile/data/models/user_model.dart';
import 'package:xfy_mobile/data/services/order_notification_service.dart';
import 'package:xfy_mobile/data/services/xfy_api_service.dart';
import 'package:xfy_mobile/features/orders/order_web_tools.dart';
import 'package:xfy_mobile/features/orders/product_picker_sheet.dart';
import 'package:xfy_mobile/features/products/rich_description_controller.dart';
import 'package:xfy_mobile/features/scanner/scan_qr_screen.dart';
import 'package:xfy_mobile/state/app_state.dart';

void main() {
  test('formatTnd formats dinars cleanly', () {
    expect(XfyFormatters.formatTnd(120), '120 DT');
    expect(XfyFormatters.formatTnd(49.5), '49.50 DT');
  });

  test('computeUnifiedStatus matches Web XFY multi-carrier rules', () {
    // statutIntigo = "Livré" overrides status = "traitee"
    expect(
      XfyFormatters.computeUnifiedStatus(
        status: 'traitee',
        statutIntigo: 'Livré',
      ),
      'encaissee',
    );
    // "En cours de livraison" MUST stay "traitee", NOT "encaissee"
    expect(
      XfyFormatters.computeUnifiedStatus(
        status: 'traitee',
        statutIntigo: 'En cours de livraison',
      ),
      'traitee',
    );
    // "Retour reçu" -> retournee
    expect(
      XfyFormatters.computeUnifiedStatus(
        status: 'traitee',
        statutIntigo: 'Retour reçu',
      ),
      'retournee',
    );
    // "Annulée" -> annulee
    expect(
      XfyFormatters.computeUnifiedStatus(
        status: 'annulee',
        statutIntigo: 'N/A',
      ),
      'annulee',
    );
    // Explicit XFY status "encaissee" MUST ALWAYS count as delivered ("encaissee"),
    // even if a previous carrier statutIntigo was still "En cours de livraison", "Retour reçu" or "Annulation"
    expect(
      XfyFormatters.computeUnifiedStatus(
        status: 'encaissee',
        statutIntigo: 'En cours de livraison',
      ),
      'encaissee',
    );
    expect(
      XfyFormatters.computeUnifiedStatus(
        status: 'encaissee',
        statutIntigo: 'Retour reçu',
      ),
      'encaissee',
    );
    expect(
      XfyFormatters.computeUnifiedStatus(
        status: 'encaissee',
        statutIntigo: 'Annulation',
      ),
      'encaissee',
    );
  });

  test('Manual XFY encaissee status auto-fills dateLivraison and counts as delivered in stats', () {
    final baseOrder = OrderModel.fromJson({
      'id': 99,
      'nom': 'Sami',
      'phoneNumber': '29123456',
      'status': 'traitee',
      'statutIntigo': 'En cours de livraison',
      'produit': 'Montre Pro',
      'quantite': '1',
      'prix': '80 DT',
      'fraisLivraison': 8,
      'total': 88,
      'timestamp': '2026-10-01T10:00:00',
    });

    final payload = baseOrder.toUpdatePayload(newStatus: 'encaissee');
    expect(payload['status'], 'encaissee');
    expect((payload['dateLivraison'] ?? '').toString().isNotEmpty, isTrue);

    final now = DateTime(2026, 11, 26, 21, 0);
    final encaisseeOrder = baseOrder.copyWith(
      status: 'encaissee',
      dateLivraison: '26/11/2026 20:30',
    );
    expect(encaisseeOrder.unifiedStatus, 'encaissee');
    expect(encaisseeOrder.isDelivered, isTrue);

    final stats = XfyStatsEngine.compute(
      allOrders: [encaisseeOrder],
      products: const [
        ProductModel(id: 100, nom: 'Montre Pro', price: 80),
      ],
      preset: 'today',
      settings: const StoreSettingsModel(
        storeId: 1,
        fraisLivraison: 8,
        fraisLivraisonSociete: 6,
      ),
      nowOverride: now,
    );
    expect(stats.deliveredOrdersCount, 1);
    expect(stats.productsSold, 1);
    expect(stats.revenue, 82.0); // 80 produit + 2 marge livraison
    expect(stats.activeClientsCount, 1);
  });

  test('Mobile selectable XFY statuses match exact Web statutOptions order and labels', () {
    AppL10n.setLanguage('fr');
    final keys = XfyFormatters.selectableStatuses.map((s) => s.key).toList();
    final labels = XfyFormatters.selectableStatuses.map((s) => s.label).toList();
    expect(keys, [
      'en_cours',
      'pas_de_reponse',
      'confirmee',
      'traitee',
      'encaissee',
      'annulee',
    ]);
    expect(labels, [
      'En cours',
      'Pas de réponse',
      'Confirmée',
      'À emballer',
      'Encaissée',
      'Annulée',
    ]);
    expect(XfyFormatters.normalizeStatus('À emballer'), 'traitee');
    expect(XfyFormatters.statuses.last.key, 'retournee');
    expect(XfyFormatters.statuses.last.label, 'Retournée');
  });

  test('XfyApiService detects real image/* MIME type for iOS/Android uploads', () {
    // PNG magic bytes (iPhone screenshots / PNG exports)
    final pngType = XfyApiService.detectImageMediaType(
      '/var/mobile/Containers/Data/IMG_001.PNG',
      [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
    );
    expect(pngType.mimeType, 'image/png');

    // JPEG magic bytes
    final jpgType = XfyApiService.detectImageMediaType(
      '/tmp/photo_no_ext',
      [0xFF, 0xD8, 0xFF, 0xE0],
    );
    expect(jpgType.mimeType, 'image/jpeg');

    // Extension fallback (uppercase .PNG / .HEIC / .WEBP)
    expect(
      XfyApiService.detectImageMediaType('image_picker_123.PNG').mimeType,
      'image/png',
    );
    expect(
      XfyApiService.detectImageMediaType('photo.WEBP').mimeType,
      'image/webp',
    );
    expect(
      XfyApiService.detectImageMediaType('photo.HEIC').mimeType,
      'image/heic',
    );
  });

  test('RichDescriptionController renders live WYSIWYG without raw HTML tags and exports clean HTML', () {
    final ctrl = RichDescriptionController();
    ctrl.text = 'promo ete';
    ctrl.selection = const TextSelection(baseOffset: 0, extentOffset: 5);

    // Bold + Underline + Uppercase on "promo" -> live text has ZERO HTML tags!
    ctrl.toggleBold();
    ctrl.toggleUnderline();
    ctrl.toggleUppercase();

    expect(ctrl.text, 'PROMO ete');
    expect(ctrl.text.contains('<'), isFalse);
    expect(ctrl.text.contains('>'), isFalse);
    expect(
      ctrl.toHtml(),
      '<p><u><strong>PROMO</strong></u> ete</p>',
    );

    // Live typing in uppercase + italic mode
    ctrl.selection = TextSelection.collapsed(offset: ctrl.text.length);
    ctrl.activeBold = false;
    ctrl.activeUnderline = false;
    ctrl.activeItalic = true;
    ctrl.activeUppercase = true;
    ctrl.value = TextEditingValue(
      text: '${ctrl.text} neuf',
      selection: TextSelection.collapsed(offset: ctrl.text.length + 5),
    );
    expect(ctrl.text, 'PROMO ete NEUF');
    expect(ctrl.text.contains('<'), isFalse);
    expect(
      ctrl.toHtml(),
      '<p><u><strong>PROMO</strong></u> ete<em> NEUF</em></p>',
    );

    // Bullet list & link without raw tags
    ctrl.toggleBulletList();
    expect(ctrl.text.startsWith('• '), isTrue);
    expect(ctrl.toHtml().startsWith('<ul><li>'), isTrue);

    ctrl.insertLink(label: 'XFY', url: 'xfy.tn');
    expect(ctrl.text.contains('<a'), isFalse);
    expect(ctrl.toHtml().contains('href="https://xfy.tn"'), isTrue);
    ctrl.dispose();
  });

  test('parseDateRobust handles DD/MM/YYYY, YYYY-MM-DD, space-time, and arrays', () {
    final fr = XfyFormatters.parseDateRobust('24/11/2026 14:35');
    expect(fr?.year, 2026);
    expect(fr?.month, 11);
    expect(fr?.day, 24);
    expect(fr?.hour, 14);
    expect(fr?.minute, 35);

    final sql = XfyFormatters.parseDateRobust('2026-11-20 09:10:00');
    expect(sql?.year, 2026);
    expect(sql?.month, 11);
    expect(sql?.day, 20);

    final arr = XfyFormatters.parseDateRobust([2026, 11, 18]);
    expect(arr?.year, 2026);
    expect(arr?.month, 11);
    expect(arr?.day, 18);

    expect(XfyFormatters.parseDateRobust('Non spécifié'), isNull);
  });

  test('OrderModel parses semicolon multi-item revenue and units like Web', () {
    final order = OrderModel.fromJson({
      'id': 10,
      'nom': 'Ahmed',
      'phoneNumber': '22111222',
      'status': 'traitee',
      'statutIntigo': 'Livré',
      'produit': 'Montre Pro; Bracelet Cuir',
      'quantite': '2; 1',
      'prix': '45 DT; 20 DT',
      'fraisLivraison': 8,
      'total': 118,
      'dateLivraison': '24/11/2026 10:00',
    });

    expect(order.unifiedStatus, 'encaissee');
    expect(order.totalUnitsCount, 3);
    expect(order.productRevenue, 110.0);
    expect(order.effectiveAnalyticsDate?.day, 24);
    expect(order.effectiveAnalyticsDate?.month, 11);
  });

  test('XfyStatsEngine matches Web Analytics and Statistics formulas exactly', () {
    final now = DateTime(2026, 11, 24, 15, 0);
    final settings = const StoreSettingsModel(
      storeId: 1,
      fraisLivraison: 8,
      fraisLivraisonSociete: 6, // +2 DT delivery margin per delivered order
      fraisRetourSociete: 4, // 4 DT return cost per returned order
    );
    final products = [
      const ProductModel(
        id: 100,
        nom: 'Montre Pro',
        price: 50,
        purchasePrice: 20,
        packagingCost: 2,
        metaAdsCost: 3,
        otherCosts: 1,
      ),
    ];
    final dailyBudgets = [
      const DailyBudgetModel(
        id: 1,
        productId: 100,
        dateYmd: '2026-11-24',
        purchasePrice: 20,
        packagingCost: 2,
        metaAdsCost: 10,
        otherCosts: 1,
      ),
    ];

    final orders = [
      // 1. Delivered via statutIntigo ("Livré") on 24/11/2026 -> counts in KPIs
      OrderModel.fromJson({
        'id': 1,
        'nom': 'Client A',
        'phoneNumber': '20000001',
        'status': 'traitee',
        'statutIntigo': 'Livré',
        'produit': 'Montre Pro',
        'quantite': '2',
        'prix': '50 DT',
        'fraisLivraison': 8,
        'total': 108,
        'timestamp': '2026-11-20T10:00:00',
        'dateLivraison': '24/11/2026 11:00',
      }),
      // 2. Pending ("en_cours") on 24/11/2026 -> must NOT count in delivered revenue/orders
      OrderModel.fromJson({
        'id': 2,
        'nom': 'Client B',
        'phoneNumber': '20000002',
        'status': 'en_cours',
        'produit': 'Montre Pro',
        'quantite': '1',
        'prix': '50 DT',
        'fraisLivraison': 8,
        'total': 58,
        'timestamp': '2026-11-24T12:00:00',
      }),
      // 3. Returned via statutIntigo on 24/11/2026 -> counts in returns
      OrderModel.fromJson({
        'id': 3,
        'nom': 'Client C',
        'phoneNumber': '20000003',
        'status': 'traitee',
        'statutIntigo': 'Retour reçu',
        'produit': 'Montre Pro',
        'quantite': '1',
        'prix': '50 DT',
        'total': 58,
        'timestamp': '2026-11-18T09:00:00',
        'datePremierRetour': '24/11/2026',
      }),
      // 4. Cancelled -> excluded
      OrderModel.fromJson({
        'id': 4,
        'nom': 'Client D',
        'phoneNumber': '20000004',
        'status': 'annulee',
        'produit': 'Montre Pro',
        'quantite': '1',
        'prix': '50 DT',
        'timestamp': '2026-11-24T13:00:00',
      }),
    ];

    final result = XfyStatsEngine.compute(
      allOrders: orders,
      products: products,
      preset: 'today',
      settings: settings,
      dailyBudgets: dailyBudgets,
      nowOverride: now,
    );

    // Exact Web KPIs:
    expect(result.deliveredOrdersCount, 1);
    expect(result.productsSold, 2);
    expect(result.totalReturns, 1);
    // Return rate = 1 / (1 + 1) * 100 = 50%
    expect(result.returnRate, 50.0);
    // Revenue = (50 * 2) + deliveryMargin (8 - 6 = 2) = 102 DT
    expect(result.revenue, 102.0);
    // Returned amount = 1 * fraisRetourSociete (4) = 4 DT
    expect(result.returnedAmount, 4.0);
    // Analytics budget = (20+2+3+1)*2 + 1*4 = 56 DT -> profit = 46 DT
    expect(result.analyticsBudget, 56.0);
    expect(result.analyticsProfit, 46.0);
    // Statistics budget = (20+2+1)*2 + metaAds(10) + returnFee(4) = 60 DT -> profit = 42 DT
    expect(result.statisticsBudget, 60.0);
    expect(result.statisticsProfit, 42.0);
    // Active clients (delivered only) = 1
    expect(result.activeClientsCount, 1);
  });

  test('tunisianWhatsAppNumber adds 216 prefix', () {
    expect(XfyFormatters.tunisianWhatsAppNumber('92 557 500'), '21692557500');
    expect(XfyFormatters.tunisianWhatsAppNumber('+216 92557500'), '21692557500');
  });

  test('ProductModel parses ProduitAvecSousCategoriesDTO with String variant IDs and inStock', () {
    final prod = ProductModel.fromJson({
      'id': 55,
      'nom': 'Sneakers XFY',
      'price': 129.0,
      'images': ['https://xfy.tn/uploads/categories/shoe.jpg'],
      'variants': [
        {
          'id': '401',
          'variantName': 'Noir 42',
          'inStock': 7,
          'available': 7,
          'price': 129.0,
          'option1': 'Noir',
          'option2': '42',
          'produitId': 55,
        },
        {
          'id': '402',
          'inStock': 3,
          'price': 129.0,
          'option1': 'Blanc',
          'option2': '43',
        },
      ],
    });

    expect(prod.id, 55);
    expect(prod.resolvedImageUrl, 'https://xfy.tn/uploads/categories/shoe.jpg');
    expect(prod.variants.length, 2);
    expect(prod.variants.first.id, '401');
    expect(prod.variants.first.label, 'Noir 42');
    expect(prod.variants.last.label, 'Blanc / 43');
    expect(prod.totalStock, 10);
  });

  test('XfyQrParser extracts order ID, reference, and bordereau codes', () {
    expect(
      XfyQrParser.extractCode('https://xfy.tn/scan-commande/1042'),
      '1042',
    );
    expect(
      XfyQrParser.extractCode('https://xfy.tn/scan-commande/CMD-2026-88?src=qr'),
      'CMD-2026-88',
    );
    expect(XfyQrParser.extractCode('#5012'), '5012');
    expect(XfyQrParser.extractCode('INTIGO-998877'), 'INTIGO-998877');
  });

  test('XfyUser matches Web profile DB mapping and preserves stores on copyWith', () {
    final user = XfyUser.fromJson({
      'id': 7,
      'username': 'Dorra',
      'firstName': 'Ben Ali',
      'email': 'dorra@xfy.tn',
      'phoneNumber': '92557500',
      'language': 'fr',
      'role': 'SELLER',
      'stores': [
        {'id': 12, 'name': 'Ma Boutique'},
      ],
    });

    expect(user.uiFirstName, 'Dorra');
    expect(user.uiLastName, 'Ben Ali');
    expect(user.displayName, 'Dorra Ben Ali');
    expect(user.initials, 'DB');

    final updated = user.copyWith(
      username: 'Dorra2',
      phoneNumber: '55112233',
      token: 'new-jwt',
    );
    expect(updated.stores.length, 1);
    expect(updated.toJson()['phoneNumber'], '55112233');
    expect(updated.toJson()['token'], 'new-jwt');
  });

  test('AppL10n switches FR/EN/AR with RTL and notifications omit #ID', () {
    AppL10n.setLanguage('fr');
    expect(AppL10n.isRtl, isFalse);
    final frTitle = OrderNotificationService.formatOrderAlertTitle(129);
    expect(frTitle, 'Nouvelle commande • 129 DT');
    expect(frTitle.contains('#'), isFalse);

    AppL10n.setLanguage('en');
    expect(AppL10n.isRtl, isFalse);
    expect(OrderNotificationService.formatOrderAlertTitle(85.5), 'New order • 85.50 DT');
    expect(AppL10n.t('nav_settings'), 'Settings');

    AppL10n.setLanguage('ar');
    expect(AppL10n.isRtl, isTrue);
    expect(OrderNotificationService.formatOrderAlertTitle(120), 'طلب جديد • 120 DT');
    expect(AppL10n.t('nav_settings'), 'الإعدادات');

    AppL10n.setLanguage('fr');
  });

  test('OrderNotificationService exposes Shopify/Converty default + 3 extra ringtones', () {
    expect(OrderNotificationService.ringtones.length, 4);
    expect(OrderNotificationService.defaultRingtoneId, 'shopify_chaching');
    expect(OrderNotificationService.ringtones.first.id, 'shopify_chaching');
    expect(OrderNotificationService.ringtones.first.isDefault, isTrue);
    expect(
      OrderNotificationService.resolveRingtone('unknown').id,
      'shopify_chaching',
    );
    expect(OrderNotificationService.resolveRingtone('gold_coins').fileName, 'gold_coins.wav');
  });

  test('OrderModel detects missing delivery fields, capture source, and carrier status', () {
    final incomplete = OrderModel.fromJson({
      'id': 99,
      'nom': 'Sami',
      'phoneNumber': '1234',
      'status': 'en_cours',
      'produit': 'Veste',
      'total': 120,
      'image': '/Uploads/capture_99.jpg',
    });
    expect(incomplete.hasCapture, isTrue);
    expect(incomplete.captureSource, '/Uploads/capture_99.jpg');
    expect(incomplete.canDispatchToCarrier, isTrue);
    expect(incomplete.hasMissingDeliveryFields, isTrue);
    expect(
      incomplete.missingDeliveryFields,
      containsAll(['Téléphone (8 chiffres)', 'Gouvernorat', 'Ville / Délégation', 'Adresse']),
    );

    final shipped = incomplete.copyWith(
      phoneNumber: '92557500',
      gouvernorat: 'Tunis',
      ville: 'La Marsa',
      adresse: 'Avenue Habib Bourguiba',
      numeroBordereau: 'FD-123456',
      deliveryCompany: 'first',
      statutIntigo: 'En cours de livraison',
    );
    expect(shipped.hasMissingDeliveryFields, isFalse);
    expect(shipped.canDispatchToCarrier, isFalse);
    expect(shipped.formattedCarrierName, 'First Delivery');
    expect(shipped.carrierStatusLabel, 'En cours de livraison');
  });

  test('OrderWebTools summarizes products and exports UTF-8 semicolon CSV', () {
    final orders = [
      OrderModel.fromJson({
        'id': 1,
        'nom': 'Amine',
        'phoneNumber': '92111222',
        'status': 'confirmee',
        'produit': 'Montre Pro; Bracelet Cuir',
        'quantite': '2; 1',
        'prix': '50; 20',
        'total': 127,
        'gouvernorat': 'Tunis',
        'ville': 'Ariana',
        'commentaire': 'Livraison "urgente"\naprès 14h',
      }),
      OrderModel.fromJson({
        'id': 2,
        'nom': 'Sarra',
        'phoneNumber': '92333444',
        'status': 'en_cours',
        'produit': 'Bracelet Cuir',
        'quantite': '3',
        'prix': '20',
        'total': 67,
      }),
    ];

    final summary = OrderWebTools.computeProductSummary(orders);
    expect(summary.length, 2);
    expect(summary.first.name, 'Bracelet Cuir');
    expect(summary.first.quantity, 4);
    expect(summary.last.name, 'Montre Pro');
    expect(summary.last.quantity, 2);

    final csv = OrderWebTools.buildCsvContent(orders);
    expect(csv.startsWith('\uFEFFID;Référence;'), isTrue);
    expect(csv.contains('"Livraison ""urgente"" après 14h"'), isTrue);
    expect(csv.contains('"Amine"'), isTrue);
  });

  test('OrderModel supports Web colors, moved scheduledDayDate, client alerts & bordereau URLs', () {
    final movedOrder = OrderModel.fromJson({
      'id': 301,
      'nom': 'Nadia',
      'phoneNumber': '55112233',
      'status': 'en_cours',
      'timestamp': '2026-11-20T09:00:00',
      'dayMonth': '05-12',
      'monthYear': 'décembre 2026',
      'color': '#ff9900',
      'clientReturnedOrders': 2,
      'clientCancelledOrders': 1,
      'numeroBordereau': 'FD-9988',
      'deliveryCompany': 'first',
      'exchange': true,
      'oldBordereau': 'FD-1111',
    });

    expect(movedOrder.scheduledDayDate?.year, 2026);
    expect(movedOrder.scheduledDayDate?.month, 12);
    expect(movedOrder.scheduledDayDate?.day, 5);
    expect(movedOrder.parsedColor, const Color(0xFFFF9900));
    expect(
      movedOrder.copyWith(color: '#ffffff').parsedColor,
      isNull,
    );
    expect(movedOrder.clientAlertMessage, contains('2 retour(s)'));
    expect(movedOrder.clientAlertMessage, contains('1 annulée(s)'));
    expect(
      XfyApiService.singleBordereauUrl(movedOrder),
      'https://xfy.tn/api/commande/first/bordereau/301',
    );
    expect(
      XfyApiService.singleBordereauUrl(
        movedOrder.copyWith(deliveryCompany: 'intigo', numeroBordereau: 'NID77'),
      ),
      'https://xfy.tn/api/commande/NID77',
    );
    expect(
      XfyApiService.singleBordereauUrl(
        movedOrder.copyWith(deliveryCompany: 'jax', numeroBordereau: 'JX12'),
      ),
      'https://xfy.tn/api/commande/jax/bordereau/301',
    );
    expect(
      XfyApiService.singleBordereauUrl(
        movedOrder.copyWith(deliveryCompany: 'navex', numeroBordereau: 'NV99'),
      ),
      'https://xfy.tn/api/commande/navex/bordereau/NV99',
    );
  });

  test('OrderModel matches exact Web edit locking and Exchange rules', () {
    // 1. Commande en_cours sans bordereau : tout est modifiable
    final editable = OrderModel.fromJson({
      'id': 401,
      'nom': 'Youssef',
      'phoneNumber': '92112233',
      'status': 'en_cours',
      'produit': 'Montre Pro',
      'quantite': '1',
      'total': 95,
      'gouvernorat': 'Tunis',
      'ville': 'Ariana',
      'adresse': 'Rue de la Liberté',
    });
    expect(editable.isLockedForEdit, isFalse);
    expect(editable.isClientAndAddressLocked, isFalse);
    expect(editable.isStatusChangeLocked, isFalse);
    expect(editable.isStatusOptionAllowed('en_cours'), isTrue);
    expect(editable.isStatusOptionAllowed('pas_de_reponse'), isTrue);
    expect(editable.canDispatchToCarrier, isTrue);

    // 2. Commande envoyée à la société de livraison (numeroBordereau présent) :
    // modification bloquée + retour en_cours / pas_de_reponse bloqué
    final shipped = editable.copyWith(
      status: 'confirmee',
      numeroBordereau: 'FD-778899',
      deliveryCompany: 'first',
      statutIntigo: 'En attente',
    );
    expect(shipped.hasBordereau, isTrue);
    expect(shipped.isLockedForEdit, isTrue);
    expect(shipped.isClientAndAddressLocked, isTrue);
    expect(shipped.canDispatchToCarrier, isFalse);
    expect(shipped.isStatusChangeLocked, isFalse);
    expect(shipped.isStatusOptionAllowed('en_cours'), isFalse);
    expect(shipped.isStatusOptionAllowed('pas_de_reponse'), isFalse);
    expect(shipped.isStatusOptionAllowed('confirmee'), isTrue);
    expect(shipped.isStatusOptionAllowed('traitee'), isTrue);
    expect(shipped.isStatusOptionAllowed('encaissee'), isTrue);
    expect(shipped.isStatusOptionAllowed('annulee'), isTrue);

    // 3. Traitée + En Entrepôt ou Annulée : statut entièrement verrouillé
    final inWarehouse = shipped.copyWith(
      status: 'traitee',
      statutIntigo: 'En Entrepôt',
    );
    expect(inWarehouse.isStatusChangeLocked, isTrue);
    expect(inWarehouse.isStatusOptionAllowed('encaissee'), isFalse);

    final carrierCancelled = shipped.copyWith(statutIntigo: 'Annulation');
    expect(carrierCancelled.isCancelledLikeWeb, isTrue);
    expect(carrierCancelled.isStatusChangeLocked, isTrue);
    expect(carrierCancelled.isLockedForEdit, isTrue);

    // 4. Commande d'Échange non encore expédiée : client/adresse/commentaire verrouillés,
    // produits/quantité/total (même 0 DT) modifiables comme sur le Web
    final exchangeOrder = OrderModel.fromJson({
      'id': 402,
      'nom': 'Youssef',
      'phoneNumber': '92112233',
      'status': 'en_cours',
      'produit': 'Montre Pro',
      'quantite': '1',
      'total': 0,
      'exchange': true,
      'oldBordereau': 'FD-778899',
    });
    expect(exchangeOrder.isExchangeOrder, isTrue);
    expect(exchangeOrder.isLockedForEdit, isFalse);
    expect(exchangeOrder.isClientAndAddressLocked, isTrue);
    expect(exchangeOrder.missingDeliveryFields, isEmpty);
    expect(exchangeOrder.canDispatchToCarrier, isTrue);

    // 5. Une fois l'échange envoyé au transporteur : tout est verrouillé
    final shippedExchange = exchangeOrder.copyWith(
      status: 'confirmee',
      numeroBordereau: 'FD-990011',
    );
    expect(shippedExchange.isLockedForEdit, isTrue);
    expect(shippedExchange.canDispatchToCarrier, isFalse);
  });

  test('Tunisian phone validation enforces exact 8 valid digits', () {
    // Valid Tunisian mobile & landline prefixes: 2, 3, 4, 5, 7, 9
    for (final valid in [
      '29123456',
      '31123456',
      '46823208',
      '53973409',
      '71234567',
      '98566231',
      '+216 29 123 456',
      '0021653973409',
    ]) {
      expect(XfyFormatters.isValidTunisianPhone(valid), isTrue, reason: valid);
      expect(
        XfyFormatters.validateTunisianPhone(valid, required: true),
        isNull,
        reason: valid,
      );
    }

    // Invalid lengths, prefixes, and characters
    for (final invalid in [
      '',
      '1234567', // 7 digits
      '291234567', // 9 digits
      '01234567', // prefix 0 invalid
      '11234567', // prefix 1 invalid
      '61234567', // prefix 6 invalid
      '81234567', // prefix 8 invalid
      '2912abcd', // letters
    ]) {
      expect(
        XfyFormatters.validateTunisianPhone(invalid, required: true),
        isNotNull,
        reason: invalid,
      );
    }

    // Optional phone2 allows empty, rejects invalid
    expect(XfyFormatters.validateTunisianPhone('', required: false), isNull);
    expect(
      XfyFormatters.validateTunisianPhone('1234', required: false),
      isNotNull,
    );

    // Input formatter strips +216 and clips to 8 digits
    const formatter = TunisianPhoneInputFormatter();
    final pasted = formatter.formatEditUpdate(
      TextEditingValue.empty,
      const TextEditingValue(text: '+216 53 973 409'),
    );
    expect(pasted.text, '53973409');
  });

  test('Variant photo resolver selects chosen variant photo over general product photo', () {
    const catalog = [
      ProductModel(
        id: 72,
        nom: 'Écouteur Bluetooth Ultrapods Max',
        price: 29,
        imageUrl: 'https://xfy.tn/uploads/categories/general_bleu.webp',
        variants: [
          ProductVariantModel(
            id: '89',
            price: 29,
            stock: 50,
            variantName: 'Bleu',
            option1: 'Bleu',
            imageUrl: 'https://xfy.tn/uploads/categories/general_bleu.webp',
            hasOwnVariantImage: true,
          ),
          ProductVariantModel(
            id: '92',
            price: 29,
            stock: 50,
            variantName: 'Rose',
            option1: 'Rose',
            imageUrl: 'https://xfy.tn/uploads/categories/variant_rose.webp',
            hasOwnVariantImage: true,
          ),
          ProductVariantModel(
            id: '90',
            price: 29,
            stock: 50,
            variantName: 'Noir',
            option1: 'Noir',
            imageUrl: 'https://xfy.tn/uploads/categories/variant_noir.webp',
            hasOwnVariantImage: true,
          ),
        ],
      ),
      ProductModel(
        id: 99,
        nom: 'ÉCOUTEURS AIRPODS',
        price: 45,
        imageUrl: 'https://xfy.tn/uploads/categories/airpods_general.webp',
        variants: [
          ProductVariantModel(
            id: '101',
            price: 40,
            stock: 10,
            variantName: 'Airpods pro',
            option1: 'Airpods pro',
            imageUrl: 'https://xfy.tn/uploads/categories/airpods_pro.webp',
            hasOwnVariantImage: true,
          ),
          ProductVariantModel(
            id: '102',
            price: 45,
            stock: 10,
            variantName: 'Airpods pro 2',
            option1: 'Airpods pro 2',
            imageUrl: 'https://xfy.tn/uploads/categories/airpods_pro_2.webp',
            hasOwnVariantImage: true,
          ),
        ],
      ),
      ProductModel(
        id: 150,
        nom: 'T-Shirt Coton',
        price: 35,
        imageUrl: 'https://xfy.tn/uploads/categories/tshirt_general.webp',
        variants: [
          ProductVariantModel(
            id: '201',
            price: 35,
            stock: 5,
            option1: 'Noir',
            option2: 'M',
            imageUrl: 'https://xfy.tn/uploads/categories/tshirt_noir_m.webp',
            hasOwnVariantImage: true,
          ),
          ProductVariantModel(
            id: '202',
            price: 35,
            stock: 5,
            option1: 'Noir',
            option2: 'XL',
            imageUrl: 'https://xfy.tn/uploads/categories/tshirt_noir_xl.webp',
            hasOwnVariantImage: true,
          ),
        ],
      ),
    ];

    // 1. Storefront format: "couleur Rose"
    final roseMatch = AppState.resolveCatalogImageFromProducts(
      catalog,
      'Écouteur Bluetooth Ultrapods Max couleur Rose',
    );
    expect(roseMatch.isVariantMatch, isTrue);
    expect(
      roseMatch.imageUrl,
      'https://xfy.tn/uploads/categories/variant_rose.webp',
    );

    // 2. Mobile picker format: "(Noir)" and French feminine "Couleur Noire"
    final noirParen = AppState.resolveCatalogImageFromProducts(
      catalog,
      'Écouteur Bluetooth Ultrapods Max (Noir)',
    );
    expect(
      noirParen.imageUrl,
      'https://xfy.tn/uploads/categories/variant_noir.webp',
    );
    final noireMatch = AppState.resolveCatalogImageFromProducts(
      catalog,
      'Écouteur Bluetooth Ultrapods Max Couleur Noire',
    );
    expect(
      noireMatch.imageUrl,
      'https://xfy.tn/uploads/categories/variant_noir.webp',
    );

    // 3. Replito order whose order.image was wrongly set to general/fallback photo -> variant photo MUST win!
    final airpodsOrder = OrderModel.fromJson({
      'id': 8571,
      'nom': 'Ali',
      'phoneNumber': '54723210',
      'status': 'en_cours',
      'produit': 'ÉCOUTEURS AIRPODS Edition Airpods pro 2',
      'image': 'https://xfy.tn/uploads/categories/airpods_general.webp',
    });
    final preview =
        AppState.resolveOrderPreviewImageFromProducts(catalog, airpodsOrder);
    expect(preview.isCapture, isFalse);
    expect(
      preview.source,
      'https://xfy.tn/uploads/categories/airpods_pro_2.webp',
    );

    // 4. Multi-option variant with [Offre: ...] suffix
    final tshirtMatch = AppState.resolveCatalogImageFromProducts(
      catalog,
      'T-Shirt Coton couleur Noir taille XL [Offre: Pack 2]',
    );
    expect(
      tshirtMatch.imageUrl,
      'https://xfy.tn/uploads/categories/tshirt_noir_xl.webp',
    );

    // 5. Real base64 customer capture is preserved as capture
    final captureOrder = OrderModel.fromJson({
      'id': 8600,
      'nom': 'Sami',
      'phoneNumber': '29123456',
      'status': 'en_cours',
      'produit': 'Écouteur Bluetooth Ultrapods Max couleur Rose',
      'imageBase64': 'data:image/png;base64,iVBORw0KGgo=',
    });
    final capPreview =
        AppState.resolveOrderPreviewImageFromProducts(catalog, captureOrder);
    expect(capPreview.isCapture, isTrue);
    expect(capPreview.source, 'data:image/png;base64,iVBORw0KGgo=');
  });

  test('Real order arrival timestamps convert Africa/Tunis accurately without fake 00:00', () {
    // 1. Backend naive LocalDateTime in Africa/Tunis (UTC+1): 11:15:27 Tunis == 10:15:27 UTC
    final parsed = XfyFormatters.parseArrivalTimestamp('2026-12-07T11:15:27.190');
    expect(parsed, isNotNull);
    expect(parsed!.hasTime, isTrue);
    expect(
      parsed.date.toUtc(),
      DateTime.utc(2026, 12, 7, 10, 15, 27, 190),
    );

    // 2. Date-only string MUST NOT display fake 00:00
    final dateOnly = XfyFormatters.parseArrivalTimestamp('2026-12-07');
    expect(dateOnly, isNotNull);
    expect(dateOnly!.hasTime, isFalse);
    expect(
      XfyFormatters.formatShortDate(
        '2026-12-07',
        nowOverride: DateTime(2026, 12, 7, 15, 0),
      ),
      "Aujourd'hui",
    );

    // 3. nowTunis formats exact Africa/Tunis time (UTC+1) regardless of device timezone
    final tunisWall = XfyFormatters.nowTunis(DateTime.utc(2026, 12, 7, 10, 15, 27));
    expect(XfyFormatters.formatBackendIso(tunisWall), '2026-12-07T11:15:27.000');

    // 4. manualTotal persists in update payload
    final edited = OrderModel.fromJson({
      'id': 9001,
      'reference': 'CMD-66E163',
      'nom': 'Hedi',
      'phoneNumber': '29123456',
      'status': 'en_cours',
      'total': 75.0,
      'manualTotal': true,
    });
    expect(edited.displayCode, 'CMD-66E163');
    final withoutRef = OrderModel.fromJson({
      'id': 9002,
      'nom': 'Hedi',
      'phoneNumber': '29123456',
      'status': 'en_cours',
    });
    expect(withoutRef.displayCode, 'CMD-9002');
    final payload = edited.copyWith(total: 60.0, manualTotal: true).toUpdatePayload();
    expect(payload['total'], 60.0);
    expect(payload['manualTotal'], isTrue);
  });

  test('ProductBundleOfferModel and OrderBundlePricingHelper apply exact Web offer formulas', () {
    // Real DB case #1: rouba (72 DT) with default freeQuantity=1 on FIXED_DISCOUNT tiers
    final rouba = ProductModel.fromJson({
      'id': 272,
      'nom': 'rouba',
      'price': 72.0,
      'bundlesEnabled': true,
      'bundles': [
        {
          'id': 'b1',
          'title': '1 pièce',
          'quantity': 1,
          'offerType': 'NO_DISCOUNT',
          'discountValue': 0,
          'freeQuantity': 1,
          'freeShipping': false,
        },
        {
          'id': 'b2',
          'title': 'Pack 2',
          'quantity': 2,
          'offerType': 'FIXED_DISCOUNT',
          'discountValue': 20,
          'freeQuantity': 1, // MUST be ignored because offerType != FREE_UNITS
          'freeShipping': false,
        },
        {
          'id': 'b3',
          'title': 'Pack 3',
          'quantity': 3,
          'offerType': 'FIXED_DISCOUNT',
          'discountValue': 30,
          'freeQuantity': 1,
          'freeShipping': false,
        },
      ],
    });

    expect(rouba.hasActiveBundles, isTrue);
    expect(rouba.findBundleForQuantity(2)?.totalUnits, 2);
    expect(rouba.findBundleForQuantity(2)?.calculateFinalSubtotal(72), 124.0);
    expect(rouba.findBundleForQuantity(2)?.calculateSavings(72), 20.0);
    expect(rouba.findBundleForQuantity(3)?.calculateFinalSubtotal(72), 186.0);
    // 1-piece NO_DISCOUNT tier must NOT be surfaced as a promotional shortcut
    expect(rouba.promotionalBundles(72).map((b) => b.totalUnits).toList(), [2, 3]);

    // Real DB case #2: Tube LED Lumineux (45 DT) with FIXED_PRICE & freeShipping on qty 4
    final tubeLed = ProductModel.fromJson({
      'id': 251,
      'nom': 'Tube LED Lumineux',
      'price': 45.0,
      'bundlesEnabled': true,
      'bundles': [
        {
          'id': 't2',
          'title': '2 pièces',
          'quantity': 2,
          'offerType': 'FIXED_PRICE',
          'discountValue': 80,
          'freeQuantity': 1,
          'freeShipping': false,
        },
        {
          'id': 't3',
          'title': '3 pièces',
          'quantity': 3,
          'offerType': 'FIXED_PRICE',
          'discountValue': 115,
          'freeQuantity': 1,
          'freeShipping': false,
        },
        {
          'id': 't4',
          'title': '4 pièces',
          'quantity': 4,
          'offerType': 'FIXED_PRICE',
          'discountValue': 140,
          'freeQuantity': 1,
          'freeShipping': true,
        },
      ],
      'variants': [
        {'id': '1', 'price': 45.0, 'inStock': 10, 'option1': 'Blanc'},
        {'id': '2', 'price': 45.0, 'inStock': 10, 'option1': 'Noir'},
      ],
    });

    // PERCENTAGE_DISCOUNT, FREE_UNITS, FREE_GIFT verification
    const pctOffer = ProductBundleOfferModel(
      quantity: 2,
      offerType: 'PERCENTAGE_DISCOUNT',
      discountValue: 15,
    );
    expect(pctOffer.calculateFinalSubtotal(100), 170.0);

    const freeUnitsOffer = ProductBundleOfferModel(
      quantity: 2,
      offerType: 'FREE_UNITS',
      freeQuantity: 1,
    );
    expect(freeUnitsOffer.totalUnits, 3);
    expect(freeUnitsOffer.calculateFinalSubtotal(50), 100.0);
    expect(freeUnitsOffer.calculateSavings(50), 50.0);

    const giftOffer = ProductBundleOfferModel(
      quantity: 2,
      offerType: 'FREE_GIFT',
      discountValue: 10,
      giftName: 'Pochette',
    );
    expect(giftOffer.calculateFinalSubtotal(50), 90.0);

    // Multi-variant grouping: 1 Blanc + 1 Noir of Tube LED -> qty 2 -> 80 DT exact!
    final catalog = [rouba, tubeLed];
    final lines = [
      OrderProductLineItem(
        name: 'Tube LED Lumineux (Blanc)',
        quantity: 1,
        unitPrice: 45,
        productId: 251,
      ),
      OrderProductLineItem(
        name: 'Tube LED Lumineux (Noir)',
        quantity: 1,
        unitPrice: 45,
        productId: 251,
      ),
    ];
    final res2 = OrderBundlePricingHelper.applyBundleOffers(lines, catalog);
    expect(res2.subtotal, 80.0);
    expect(res2.totalSavings, 10.0);
    expect(res2.freeShippingFromOffers, isFalse);

    // Qty 3 FIXED_PRICE 115 DT -> exact 115.00 DT (no 114.99 rounding drift!)
    final singleLine = [
      OrderProductLineItem(
        name: 'Tube LED Lumineux (Blanc)',
        quantity: 3,
        unitPrice: 45,
        productId: 251,
      ),
    ];
    final res3 = OrderBundlePricingHelper.applyBundleOffers(singleLine, catalog);
    expect(res3.subtotal, 115.0);
    expect(singleLine.first.lineTotal, 115.0);

    // Qty 4 -> 140 DT + freeShippingFromOffers = true
    singleLine.first.quantity = 4;
    final res4 = OrderBundlePricingHelper.applyBundleOffers(singleLine, catalog);
    expect(res4.subtotal, 140.0);
    expect(res4.freeShippingFromOffers, isTrue);

    // Dropping back to qty 1 restores exact base unit price (45 DT)
    singleLine.first.quantity = 1;
    final res1 = OrderBundlePricingHelper.applyBundleOffers(singleLine, catalog);
    expect(res1.subtotal, 45.0);
    expect(res1.totalSavings, 0.0);
    expect(res1.freeShippingFromOffers, isFalse);
  });

  test('OrderModel classifies emitter badges (Site, Robot, Collaborator, Manual) cleanly', () {
    final bot = OrderModel.fromJson({
      'id': 1,
      'nom': 'Client 1',
      'phoneNumber': '29123456',
      'status': 'en_cours',
      'emetteur': 'Replito AI Sales Bot',
    });
    expect(bot.isRobotEmitter, isTrue);
    expect(bot.displayEmitter, 'Robot (Replito)');
    expect(bot.searchBlob.contains('robot'), isTrue);

    final site = OrderModel.fromJson({
      'id': 2,
      'nom': 'Client 2',
      'phoneNumber': '29123456',
      'status': 'en_cours',
      'emetteur': 'site (Mobile)',
      'lien': 'https://shop.xfy.tn/produit/tube-led',
    });
    expect(site.isSiteEmitter, isTrue);
    expect(site.displayEmitter, 'Site (Mobile)');
    expect(site.hasEmitterLink, isTrue);

    final collab = OrderModel.fromJson({
      'id': 3,
      'nom': 'Client 3',
      'phoneNumber': '29123456',
      'status': 'en_cours',
      'emetteur': 'naziha',
    });
    expect(collab.isRobotEmitter, isFalse);
    expect(collab.isSiteEmitter, isFalse);
    expect(collab.isManualEmitter, isFalse);
    expect(collab.displayEmitter, 'naziha');
    expect(collab.searchBlob.contains('naziha'), isTrue);

    final manual = OrderModel.fromJson({
      'id': 4,
      'nom': 'Client 4',
      'phoneNumber': '29123456',
      'status': 'en_cours',
      'emetteur': 'Manuel - Créer une commande XFY',
    });
    expect(manual.isManualEmitter, isTrue);
    expect(manual.displayEmitter, 'Manuellement');
  });
}
