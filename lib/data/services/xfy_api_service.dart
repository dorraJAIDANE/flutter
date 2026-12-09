import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import '../../core/constants/api_constants.dart';
import '../models/client_model.dart';
import '../models/daily_budget_model.dart';
import '../models/order_model.dart';
import '../models/product_model.dart';
import '../models/stats_model.dart';
import '../models/store_model.dart';
import '../models/store_settings_model.dart';
import '../models/user_model.dart';

class ApiException implements Exception {
  ApiException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class SmsVerificationRequiredException extends ApiException {
  SmsVerificationRequiredException({
    required this.email,
    required this.phoneNumber,
  }) : super('Vérification SMS requise', statusCode: 403);

  final String email;
  final String phoneNumber;
}

class XfyApiService {
  XfyApiService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  String? _token;

  List<String>? _divisionsCache;
  final Map<String, List<String>> _citiesCache = {};
  final Map<String, List<String>> _localitiesCache = {};
  final Map<String, String?> _productImageNameCache = {};

  String? get currentToken => _token;

  void setToken(String? token) {
    _token = token;
  }

  Map<String, String> _headers({bool jsonBody = true}) {
    return {
      'Accept': 'application/json',
      if (jsonBody) 'Content-Type': 'application/json',
      if (_token != null && _token!.isNotEmpty) 'Authorization': 'Bearer $_token',
    };
  }

  dynamic _decodeBody(http.Response res) {
    if (res.body.isEmpty) return null;
    try {
      return jsonDecode(utf8.decode(res.bodyBytes));
    } catch (_) {
      return utf8.decode(res.bodyBytes);
    }
  }

  String _extractErrorMessage(http.Response res, dynamic decoded) {
    if (decoded is Map) {
      final msg = decoded['message'] ?? decoded['error'];
      if (msg != null && msg.toString().trim().isNotEmpty) {
        return msg.toString();
      }
    }
    if (decoded is String && decoded.trim().isNotEmpty && decoded.length < 200) {
      return decoded.trim();
    }
    if (res.statusCode == 401) {
      return 'Session expirée. Veuillez vous reconnecter.';
    }
    if (res.statusCode == 403) {
      return 'Accès refusé.';
    }
    return 'Erreur serveur (${res.statusCode}). Veuillez réessayer.';
  }

  Future<http.Response> _sendRequest(
    Future<http.Response> Function() execute, {
    Duration timeout = const Duration(seconds: 25),
    bool retryOnce = false,
  }) async {
    for (int attempt = 0; attempt <= (retryOnce ? 1 : 0); attempt++) {
      try {
        return await execute().timeout(timeout);
      } on TimeoutException {
        if (attempt == 0 && retryOnce) {
          await Future<void>.delayed(const Duration(milliseconds: 900));
          continue;
        }
        throw ApiException(
          'Le serveur XFY met trop de temps à répondre. Réessayez dans quelques secondes.',
          statusCode: 408,
        );
      } on SocketException {
        if (attempt == 0 && retryOnce) {
          await Future<void>.delayed(const Duration(milliseconds: 900));
          continue;
        }
        throw ApiException(
          'Connexion impossible au serveur XFY. Vérifiez votre connexion Internet.',
        );
      } on http.ClientException {
        if (attempt == 0 && retryOnce) {
          await Future<void>.delayed(const Duration(milliseconds: 900));
          continue;
        }
        throw ApiException(
          'Connexion interrompue avec le serveur XFY. Veuillez réessayer.',
        );
      }
    }
    throw ApiException('Erreur réseau inattendue.');
  }

  Future<dynamic> _get(String path) async {
    final uri = Uri.parse('${ApiConstants.baseUrl}$path');
    final res = await _sendRequest(
      () => _client.get(uri, headers: _headers(jsonBody: false)),
      timeout: const Duration(seconds: 25),
      retryOnce: true,
    );
    final decoded = _decodeBody(res);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return decoded;
    }
    throw ApiException(_extractErrorMessage(res, decoded), statusCode: res.statusCode);
  }

  Future<dynamic> _post(String path, Map<String, dynamic> body) async {
    final uri = Uri.parse('${ApiConstants.baseUrl}$path');
    final res = await _sendRequest(
      () => _client.post(uri, headers: _headers(), body: jsonEncode(body)),
      timeout: const Duration(seconds: 25),
    );
    final decoded = _decodeBody(res);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return decoded;
    }
    if (res.statusCode == 403 &&
        decoded is Map &&
        decoded['requiresSmsVerification'] == true) {
      throw SmsVerificationRequiredException(
        email: (decoded['email'] ?? '').toString(),
        phoneNumber: (decoded['phoneNumber'] ?? '').toString(),
      );
    }
    throw ApiException(_extractErrorMessage(res, decoded), statusCode: res.statusCode);
  }

  Future<dynamic> _put(String path, Map<String, dynamic> body) async {
    final uri = Uri.parse('${ApiConstants.baseUrl}$path');
    final res = await _sendRequest(
      () => _client.put(uri, headers: _headers(), body: jsonEncode(body)),
      timeout: const Duration(seconds: 25),
    );
    final decoded = _decodeBody(res);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return decoded;
    }
    throw ApiException(_extractErrorMessage(res, decoded), statusCode: res.statusCode);
  }

  Future<dynamic> _patch(String path, Map<String, dynamic> body) async {
    final uri = Uri.parse('${ApiConstants.baseUrl}$path');
    final res = await _sendRequest(
      () => _client.patch(uri, headers: _headers(), body: jsonEncode(body)),
      timeout: const Duration(seconds: 25),
    );
    final decoded = _decodeBody(res);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return decoded;
    }
    throw ApiException(_extractErrorMessage(res, decoded), statusCode: res.statusCode);
  }

  Future<void> _delete(String path) async {
    final uri = Uri.parse('${ApiConstants.baseUrl}$path');
    final res = await _sendRequest(
      () => _client.delete(uri, headers: _headers(jsonBody: false)),
      timeout: const Duration(seconds: 25),
    );
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return;
    }
    throw ApiException(
      _extractErrorMessage(res, _decodeBody(res)),
      statusCode: res.statusCode,
    );
  }

  // ---------------- AUTH ----------------

  Future<Map<String, dynamic>> signin({
    required String identifier,
    required String password,
  }) async {
    final data = await _post('/auth/signin', {
      'username': identifier.trim(),
      'password': password,
    });
    if (data is Map<String, dynamic>) {
      return data;
    }
    throw ApiException('Réponse de connexion invalide.');
  }

  Future<Map<String, dynamic>> verifySms({
    required String email,
    required String code,
  }) async {
    final data = await _post('/auth/verify-sms', {
      'email': email.trim(),
      'code': code.trim(),
    });
    if (data is Map<String, dynamic>) {
      return data;
    }
    throw ApiException('Code SMS invalide.');
  }

  Future<XfyUser> validateToken() async {
    final data = await _get('/auth/validate-token');
    if (data is Map<String, dynamic>) {
      return XfyUser.fromJson(data);
    }
    throw ApiException('Impossible de valider la session.');
  }

  Future<String> forgotPassword(String email) async {
    final data = await _post('/auth/forgot-password', {
      'email': email.trim().toLowerCase(),
    });
    if (data is Map && data['message'] != null) {
      return data['message'].toString();
    }
    return 'E-mail de réinitialisation envoyé.';
  }

  Future<void> sendSmsCode({
    required String email,
    required String phoneNumber,
  }) async {
    await _post('/auth/send-sms-code', {
      'email': email.trim().toLowerCase(),
      'phoneNumber': phoneNumber.trim(),
    });
  }

  // ---------------- USERS / PROFILE ----------------

  Future<Map<String, dynamic>> getUserById(int userId) async {
    final data = await _get('/users/$userId');
    if (data is Map<String, dynamic>) {
      return data;
    }
    throw ApiException('Impossible de charger les informations du compte.');
  }

  Future<Map<String, dynamic>> updateUser(
    int userId,
    Map<String, dynamic> payload,
  ) async {
    final data = await _put('/users/$userId', payload);
    if (data is Map<String, dynamic>) {
      return data;
    }
    throw ApiException('Impossible de mettre à jour le profil.');
  }

  // ---------------- STORES ----------------

  Future<List<StoreModel>> getUserStores() async {
    final data = await _get('/stores/user');
    if (data is List) {
      return data
          .whereType<Map<String, dynamic>>()
          .map(StoreModel.fromJson)
          .toList();
    }
    return [];
  }

  Future<StoreModel> getStoreById(int storeId) async {
    final data = await _get('/stores/$storeId');
    if (data is Map<String, dynamic>) {
      return StoreModel.fromJson(data);
    }
    throw ApiException('Boutique introuvable.');
  }

  // ---------------- STATS ----------------

  Future<StatsModel> getStats(int storeId, String period) async {
    // period: 'day' | 'week' | 'month'
    final data = await _get('/commande/$storeId/$period');
    if (data is Map<String, dynamic>) {
      return StatsModel.fromJson(data);
    }
    return const StatsModel();
  }

  // ---------------- ORDERS ----------------

  Future<List<OrderModel>> getRecentOrders(int storeId) async {
    final data = await _get('/commande/recent/$storeId');
    if (data is List) {
      return data
          .whereType<Map<String, dynamic>>()
          .map(OrderModel.fromJson)
          .toList();
    }
    return [];
  }

  /// Décodage UTF-8 + JSON dans un Isolate en arrière-plan pour les grosses réponses
  /// (évite tout gel de l'interface lorsqu'une boutique possède des milliers de commandes).
  Future<dynamic> _getLargeJson(String path) async {
    final uri = Uri.parse('${ApiConstants.baseUrl}$path');
    final res = await _sendRequest(
      () => _client.get(uri, headers: _headers(jsonBody: false)),
      timeout: const Duration(seconds: 40),
      retryOnce: true,
    );
    if (res.statusCode >= 200 && res.statusCode < 300) {
      if (res.bodyBytes.isEmpty) return null;
      if (res.bodyBytes.length > 24576) {
        return compute(_decodeJsonBytesInIsolate, res.bodyBytes);
      }
      return _decodeBody(res);
    }
    throw ApiException(
      _extractErrorMessage(res, _decodeBody(res)),
      statusCode: res.statusCode,
    );
  }

  Future<List<OrderModel>> getOrdersByStore(int storeId) async {
    final data = await _getLargeJson('/commande/store/$storeId');
    if (data is List) {
      if (data.length > 120) {
        return compute(_parseOrdersInIsolate, data);
      }
      return _parseOrdersInIsolate(data);
    }
    return [];
  }

  Future<OrderModel> updateOrder(
    OrderModel order, {
    String? newStatus,
    String? newComment,
  }) async {
    final payload = order.toUpdatePayload(
      newStatus: newStatus,
      newComment: newComment,
    );
    final data = await _put('/commande/orders/${order.id}', payload);
    if (data is Map<String, dynamic>) {
      return OrderModel.fromJson(data);
    }
    return order.copyWith(
      status: newStatus,
      commentaire: newComment,
      dateLivraison: payload['dateLivraison']?.toString(),
    );
  }

  Future<OrderModel> updateOrderFields(OrderModel order) async {
    final payload = order.toUpdatePayload();
    final data = await _put('/commande/orders/${order.id}', payload);
    if (data is Map<String, dynamic>) {
      return OrderModel.fromJson(data);
    }
    return order;
  }

  // ---------------- TUNISIA DIVISIONS / CITIES / ZONES ----------------

  static List<String> _extractNameList(dynamic data) {
    if (data is! List) return [];
    final out = <String>[];
    for (final item in data) {
      if (item is String && item.trim().isNotEmpty) {
        out.add(item.trim());
      } else if (item is Map) {
        final name =
            (item['name'] ?? item['nom'] ?? item['label'] ?? item['title'])
                ?.toString()
                .trim();
        if (name != null && name.isNotEmpty) {
          out.add(name);
        }
      }
    }
    return out;
  }

  Future<List<String>> getDivisions() async {
    if (_divisionsCache != null && _divisionsCache!.isNotEmpty) {
      return _divisionsCache!;
    }
    try {
      final data = await _get('/commande/divisions');
      final list = _extractNameList(data);
      if (list.isNotEmpty) {
        _divisionsCache = list;
        return list;
      }
    } catch (_) {}
    return const [
      'Tunis',
      'Ariana',
      'Ben Arous',
      'Manouba',
      'Nabeul',
      'Zaghouan',
      'Bizerte',
      'Béja',
      'Jendouba',
      'Le Kef',
      'Siliana',
      'Sousse',
      'Monastir',
      'Mahdia',
      'Sfax',
      'Kairouan',
      'Kasserine',
      'Sidi Bouzid',
      'Gabès',
      'Médenine',
      'Tataouine',
      'Gafsa',
      'Tozeur',
      'Kébili',
    ];
  }

  Future<List<String>> getCities(String gouvernorat) async {
    final key = gouvernorat.trim();
    if (key.isEmpty) return [];
    final cached = _citiesCache[key];
    if (cached != null) return cached;
    try {
      final data = await _get('/commande/subdivisions/${Uri.encodeComponent(key)}');
      final list = _extractNameList(data);
      _citiesCache[key] = list;
      return list;
    } catch (_) {
      return [];
    }
  }

  Future<List<String>> getLocalities(String gouvernorat, String ville) async {
    final g = gouvernorat.trim();
    final v = ville.trim();
    if (g.isEmpty || v.isEmpty) return [];
    final key = '$g|$v';
    final cached = _localitiesCache[key];
    if (cached != null) return cached;
    try {
      final data = await _get(
        '/commande/zones/${Uri.encodeComponent(g)}/${Uri.encodeComponent(v)}',
      );
      final list = _extractNameList(data);
      _localitiesCache[key] = list;
      return list;
    } catch (_) {
      return [];
    }
  }

  Future<String?> getOrderDeliveryCompany(int orderId) async {
    try {
      final data = await _get('/commande/$orderId/delivery-company');
      if (data is Map &&
          data['success'] == true &&
          data['deliveryCompany'] != null) {
        final c = data['deliveryCompany'].toString().trim();
        return c.isEmpty ? null : c;
      }
    } catch (_) {}
    return null;
  }

  /// Interroge en direct l'API de la société de livraison configurée pour cette commande
  /// (aligné 100 % sur `order-list.component.ts:2538-2614`).
  Future<({String? carrierStatus, String? orderStatus, String? deliveryCompany})>
      fetchCarrierParcelStatus(OrderModel order) async {
    if (!order.hasBordereau) {
      return (
        carrierStatus: order.carrierStatusLabel,
        orderStatus: null,
        deliveryCompany: order.deliveryCompany,
      );
    }

    String? company = order.deliveryCompany?.trim();
    if (company == null || company.isEmpty || company.toLowerCase() == 'null') {
      company = await getOrderDeliveryCompany(order.id);
    }
    if (company == null || company.isEmpty) {
      // Fallback Intigo si un bordereau existe sans société explicite
      company = 'intigo';
    }

    final key = company.toLowerCase().trim();
    dynamic data;
    try {
      if (key.contains('intigo')) {
        data = await _get(
          '/commande/parcel-status/${Uri.encodeComponent(order.numeroBordereau!.trim())}',
        );
      } else if (key.contains('navex')) {
        data = await _get('/commande/navex-status/${order.id}');
      } else if (key.contains('jax')) {
        data = await _get('/commande/orders/${order.id}/jax/status');
      } else if (key.contains('first')) {
        data = await _get('/commande/orders/${order.id}/first/status');
      } else if (key.contains('x-delivery') || key.contains('xdelivery')) {
        data = await _get('/commande/orders/${order.id}/xdelivery/status');
      } else if (key.contains('cosmos')) {
        data = await _get('/commande/orders/${order.id}/cosmos/status');
      } else if (key.contains('qwikpak')) {
        try {
          data = await _get('/commande/qwikpak-status/${order.id}');
        } catch (_) {
          data = await _get('/commande/commande/qwikpak-status/${order.id}');
        }
      }
    } catch (_) {
      return (
        carrierStatus: order.carrierStatusLabel,
        orderStatus: null,
        deliveryCompany: company,
      );
    }

    if (data is Map && data['success'] == true) {
      String? newStatus;
      if (key.contains('navex') || key.contains('jax')) {
        newStatus = (data['status_message'] ?? data['status'])?.toString().trim();
      } else {
        newStatus = (data['status'] ?? data['status_message'])?.toString().trim();
      }
      final newOrderStatus = data['orderStatus']?.toString().trim();
      return (
        carrierStatus:
            (newStatus != null && newStatus.isNotEmpty) ? newStatus : order.carrierStatusLabel,
        orderStatus:
            (newOrderStatus != null && newOrderStatus.isNotEmpty) ? newOrderStatus : null,
        deliveryCompany: company,
      );
    }

    return (
      carrierStatus: order.carrierStatusLabel,
      orderStatus: null,
      deliveryCompany: company,
    );
  }

  Future<OrderModel> addOrder(int storeId, Map<String, dynamic> payload) async {
    final data = await _post('/commande/addOrder/$storeId', payload);
    if (data is Map<String, dynamic>) {
      return OrderModel.fromJson(data);
    }
    throw ApiException('Impossible de créer la commande.');
  }

  Future<OrderModel> getOrderByIdOrRef(String idOrRef) async {
    final cleaned = Uri.encodeComponent(idOrRef.trim());
    final data = await _get('/commande/getCommandeById/$cleaned');
    if (data is Map<String, dynamic>) {
      return OrderModel.fromJson(data);
    }
    throw ApiException('Commande introuvable.');
  }

  Future<OrderModel> createRetourFromBordereau(String numeroBordereau) async {
    final data = await _post('/commande/createRetour', {
      'numeroBordereau': numeroBordereau.trim(),
    });
    if (data is Map<String, dynamic>) {
      return OrderModel.fromJson(data);
    }
    throw ApiException('Impossible de créer le retour.');
  }

  Future<void> deleteOrder(int orderId) async {
    await _delete('/commande/delete/$orderId');
  }

  Future<List<String>> getDeliveryCompanies(int storeId) async {
    try {
      final data = await _get('/commande/stores/$storeId/delivery-company');
      if (data is Map && data['deliveryCompanies'] is List) {
        return (data['deliveryCompanies'] as List)
            .map((e) => e.toString())
            .where((e) => e.trim().isNotEmpty)
            .toList();
      }
    } catch (_) {
      // optionnel
    }
    return [];
  }

  Future<Map<String, dynamic>> sendOrderToCarrier({
    required int orderId,
    required String carrier,
  }) async {
    final key = carrier.toLowerCase().trim();
    String endpoint;
    if (key.contains('intigo')) {
      endpoint = '/commande/send-to-intigo/$orderId';
    } else if (key.contains('navex')) {
      endpoint = '/commande/send-to-navex/$orderId';
    } else if (key.contains('first')) {
      endpoint = '/commande/send-to-first/$orderId';
    } else if (key.contains('jax')) {
      endpoint = '/commande/send-to-jax/$orderId';
    } else if (key.contains('xdelivery') || key.contains('x-delivery')) {
      endpoint = '/commande/send-to-xdelivery/$orderId';
    } else if (key.contains('cosmos')) {
      endpoint = '/commande/send-to-cosmos/$orderId';
    } else if (key.contains('colissimo')) {
      endpoint = '/commande/send-to-colissimo/$orderId';
    } else if (key.contains('qwikpak')) {
      endpoint = '/commande/send-to-qwikpak/$orderId';
    } else {
      throw ApiException('Transporteur "$carrier" non pris en charge.');
    }

    final data = await _post(endpoint, {});
    if (data is Map<String, dynamic>) {
      return data;
    }
    return {'success': true};
  }

  /// Envoi groupé (multi-commandes) à une société de livraison — 100 % aligné sur Web `sendSelectedOrders*()`.
  Future<List<Map<String, dynamic>>> sendOrdersBatchToCarrier({
    required List<int> orderIds,
    required String carrier,
  }) async {
    if (orderIds.isEmpty) return const [];
    final key = carrier.toLowerCase().trim();

    String? batchEndpoint;
    if (key.contains('intigo')) {
      batchEndpoint = '/commande/send-to-intigo/batch';
    } else if (key.contains('navex')) {
      batchEndpoint = '/commande/send-to-navex/batch';
    } else if (key.contains('first')) {
      batchEndpoint = '/commande/send-to-first/batch';
    } else if (key.contains('xdelivery') || key.contains('x-delivery')) {
      batchEndpoint = '/commande/send-to-xdelivery/batch';
    } else if (key.contains('cosmos')) {
      batchEndpoint = '/commande/send-to-cosmos/batch';
    }

    if (batchEndpoint != null) {
      final data = await _post(batchEndpoint, {'orderIds': orderIds});
      if (data is List) {
        return data
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
      if (data is Map) {
        final rawList = data['results'] ?? data['orders'] ?? data['data'];
        if (rawList is List) {
          return rawList
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        }
        final ok = data['success'] != false;
        return orderIds
            .map((id) => {
                  'orderId': id,
                  'success': ok,
                  if (data['error'] != null) 'error': data['error'].toString(),
                  if (data['message'] != null)
                    'message': data['message'].toString(),
                })
            .toList();
      }
      return orderIds.map((id) => {'orderId': id, 'success': true}).toList();
    }

    // Transporteurs sans endpoint /batch (JAX, Colissimo, QwikPak) : envoi séquentiel propre comme le Web
    final results = <Map<String, dynamic>>[];
    for (final id in orderIds) {
      try {
        final res = await sendOrderToCarrier(orderId: id, carrier: carrier);
        results.add({
          'orderId': id,
          'success': res['success'] != false,
          ...res,
        });
      } catch (e) {
        results.add({
          'orderId': id,
          'success': false,
          'error': e.toString(),
        });
      }
    }
    return results;
  }

  /// Annule un colis chez la société de livraison (`navex`, `first`, `x-delivery`, `cosmos`).
  Future<Map<String, dynamic>> cancelOrderAtCarrier({
    required int orderId,
    required String carrier,
  }) async {
    final key = carrier.toLowerCase().trim();
    String endpoint;
    if (key.contains('navex')) {
      endpoint = '/commande/navex-cancel/$orderId';
    } else if (key.contains('first')) {
      endpoint = '/commande/first-cancel/$orderId';
    } else if (key.contains('xdelivery') || key.contains('x-delivery')) {
      endpoint = '/commande/xdelivery-cancel/$orderId';
    } else if (key.contains('cosmos')) {
      endpoint = '/commande/cosmos-cancel/$orderId';
    } else {
      return {'success': true, 'skipped': true};
    }

    final uri = Uri.parse('${ApiConstants.baseUrl}$endpoint');
    final res = await _client
        .delete(uri, headers: _headers(jsonBody: false))
        .timeout(const Duration(seconds: 25));
    final decoded = _decodeBody(res);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      return {'success': true};
    }
    throw ApiException(
      _extractErrorMessage(res, decoded),
      statusCode: res.statusCode,
    );
  }

  // ---------------- ÉCHANGE COMMANDES (EXACT WEB) ----------------

  Future<OrderModel> duplicateExchangeOrder(int orderId) async {
    final data = await _post('/commande/$orderId/duplicate-exchange', {});
    if (data is Map<String, dynamic>) {
      return OrderModel.fromJson(data);
    }
    if (data is Map) {
      return OrderModel.fromJson(Map<String, dynamic>.from(data));
    }
    throw ApiException('Impossible de créer la commande d\'échange.');
  }

  Future<Map<String, dynamic>> activateExchangeForOrders(List<int> ids) async {
    final data = await _post('/commande/activate-exchange', {
      'commandeIds': ids,
    });
    if (data is Map) return Map<String, dynamic>.from(data);
    return {'updatedCount': ids.length};
  }

  Future<Map<String, dynamic>> configureExchange(
    int orderId, {
    String? oldBordereau,
    double? exchangePrice,
    String? exchangeComment,
  }) async {
    final data = await _post('/commande/$orderId/exchange', {
      'oldBordereau': (oldBordereau ?? '').trim(),
      'exchangePrice': exchangePrice ?? 0,
      'exchangeComment': (exchangeComment ?? '').trim(),
    });
    if (data is Map) return Map<String, dynamic>.from(data);
    return {'success': true};
  }

  Future<void> deactivateExchange(int orderId) async {
    final uri = Uri.parse(
      '${ApiConstants.baseUrl}/commande/$orderId/deactivate-exchange',
    );
    final res = await _client
        .patch(uri, headers: _headers(jsonBody: false))
        .timeout(const Duration(seconds: 25));
    if (res.statusCode >= 200 && res.statusCode < 300) return;
    throw ApiException(
      _extractErrorMessage(res, _decodeBody(res)),
      statusCode: res.statusCode,
    );
  }

  // ---------------- BORDEREAUX, PICKUP FIRST & EXPORT EXCEL ----------------

  /// Retourne l'URL exacte du bordereau unitaire (identique à `downloadBordereau()` Web).
  static String? singleBordereauUrl(OrderModel order) {
    final comp = (order.deliveryCompany ?? '').toLowerCase().trim();
    final nid = (order.numeroBordereau ?? '').trim();
    if (comp.contains('jax')) {
      return '${ApiConstants.baseUrl}/commande/jax/bordereau/${order.id}';
    }
    if (comp.contains('xdelivery') || comp.contains('x-delivery')) {
      return '${ApiConstants.baseUrl}/commande/xdelivery/bordereau/${order.id}';
    }
    if (comp.contains('cosmos')) {
      return '${ApiConstants.baseUrl}/commande/cosmos/bordereau/${order.id}';
    }
    if (comp.contains('qwikpak')) {
      return '${ApiConstants.baseUrl}/commande/qwikpak/bordereau/${order.id}';
    }
    if (comp.contains('first')) {
      return '${ApiConstants.baseUrl}/commande/first/bordereau/${order.id}';
    }
    if (comp.contains('navex') && nid.isNotEmpty) {
      return '${ApiConstants.baseUrl}/commande/navex/bordereau/${Uri.encodeComponent(nid)}';
    }
    if (nid.isNotEmpty) {
      return '${ApiConstants.baseUrl}/commande/${Uri.encodeComponent(nid)}';
    }
    return null;
  }

  Future<({Uint8List bytes, String fileName, String mimeType})>
      downloadBinaryGet(
    String fullUrl, {
    required String fallbackFileName,
    String fallbackMimeType = 'application/pdf',
  }) async {
    final uri = Uri.parse(fullUrl);
    final res = await _client
        .get(uri, headers: _headers(jsonBody: false))
        .timeout(const Duration(seconds: 45));
    if (res.statusCode >= 200 && res.statusCode < 300 && res.bodyBytes.isNotEmpty) {
      final ct = (res.headers['content-type'] ?? fallbackMimeType).toLowerCase();
      final ext = ct.contains('html')
          ? 'html'
          : ct.contains('spreadsheet') || ct.contains('excel')
              ? 'xlsx'
              : ct.contains('pdf')
                  ? 'pdf'
                  : fallbackFileName.split('.').last;
      final base = fallbackFileName.contains('.')
          ? fallbackFileName.substring(0, fallbackFileName.lastIndexOf('.'))
          : fallbackFileName;
      return (
        bytes: res.bodyBytes,
        fileName: '$base.$ext',
        mimeType: ct.split(';').first.trim(),
      );
    }
    throw ApiException(
      _extractErrorMessage(res, _decodeBody(res)),
      statusCode: res.statusCode,
    );
  }

  Future<({Uint8List bytes, String fileName, String mimeType})>
      downloadMultipleBordereauxBytes({
    required String carrierKey,
    required List<OrderModel> orders,
  }) async {
    final key = carrierKey.toLowerCase().trim();
    if (key.contains('intigo')) {
      final nids = orders
          .map((o) => (o.numeroBordereau ?? '').trim())
          .where((n) => n.isNotEmpty)
          .toList();
      final qs = nids.map((n) => 'nids=${Uri.encodeComponent(n)}').join('&');
      return downloadBinaryGet(
        '${ApiConstants.baseUrl}/commande/multiple?$qs',
        fallbackFileName: 'Intigo_Bordereaux.html',
        fallbackMimeType: 'text/html',
      );
    }

    String path;
    String fileName;
    if (key.contains('jax')) {
      path = '/commande/jax/bordereau/multiple';
      fileName = 'JAX_Bordereaux.pdf';
    } else if (key.contains('xdelivery') || key.contains('x-delivery')) {
      path = '/commande/xdelivery/bordereau/multiple';
      fileName = 'XDelivery_Bordereaux.pdf';
    } else if (key.contains('cosmos')) {
      path = '/commande/cosmos/bordereau/multiple';
      fileName = 'Cosmos_Bordereaux.pdf';
    } else if (key.contains('qwikpak')) {
      path = '/commande/qwikpak/bordereau/multiple';
      fileName = 'QwikPak_Bordereaux.pdf';
    } else if (key.contains('first')) {
      path = '/commande/first/bordereau/multiple';
      fileName = 'First_Bordereaux.pdf';
    } else {
      throw ApiException('Téléchargement multiple non supporté pour $carrierKey.');
    }

    final uri = Uri.parse('${ApiConstants.baseUrl}$path');
    final res = await _client
        .post(
          uri,
          headers: _headers(),
          body: jsonEncode({'orderIds': orders.map((o) => o.id).toList()}),
        )
        .timeout(const Duration(seconds: 60));
    if (res.statusCode >= 200 && res.statusCode < 300 && res.bodyBytes.isNotEmpty) {
      return (
        bytes: res.bodyBytes,
        fileName: fileName,
        mimeType: 'application/pdf',
      );
    }
    throw ApiException(
      _extractErrorMessage(res, _decodeBody(res)),
      statusCode: res.statusCode,
    );
  }

  Future<Map<String, dynamic>> createFirstPickup(List<int> orderIds) async {
    final data = await _post('/commande/first/pickup', {'orderIds': orderIds});
    if (data is Map) return Map<String, dynamic>.from(data);
    return {'success': true};
  }

  Future<Uint8List> printFirstPickupPdf(String pickupId, int storeId) async {
    final uri = Uri.parse(
      '${ApiConstants.baseUrl}/commande/first/pickup/print/${Uri.encodeComponent(pickupId.trim())}?storeId=$storeId',
    );
    final res = await _client
        .post(uri, headers: _headers(), body: '{}')
        .timeout(const Duration(seconds: 45));
    if (res.statusCode >= 200 && res.statusCode < 300 && res.bodyBytes.isNotEmpty) {
      return res.bodyBytes;
    }
    throw ApiException(
      _extractErrorMessage(res, _decodeBody(res)),
      statusCode: res.statusCode,
    );
  }

  Future<Uint8List> downloadOrdersExcelBytes(
    int storeId,
    String ddMmYyyy,
  ) async {
    final res = await downloadBinaryGet(
      '${ApiConstants.baseUrl}/commande/download-excel/$storeId?date=${Uri.encodeComponent(ddMmYyyy)}',
      fallbackFileName: 'Commandes_$ddMmYyyy.xlsx',
      fallbackMimeType:
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    );
    return res.bytes;
  }

  // ---------------- MESSAGES RAPIDES WHATSAPP (EXACT WEB) ----------------

  Future<List<Map<String, dynamic>>> getQuickMessages(int storeId) async {
    final data = await _get('/stores/$storeId/getAllMsgRapidesByStore');
    if (data is List) {
      return data
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
    return const [];
  }

  Future<Map<String, dynamic>> createQuickMessage(
    int storeId, {
    required String titre,
    required String message,
  }) async {
    final data = await _post('/stores/$storeId/createMsgRapide', {
      'titre': titre.trim(),
      'message': message.trim(),
    });
    if (data is Map) return Map<String, dynamic>.from(data);
    return {'titre': titre.trim(), 'message': message.trim()};
  }

  Future<void> deleteQuickMessage(int msgId) async {
    await _delete('/stores/deleteMsgRapide/$msgId');
  }

  // ---------------- PRODUCTS & STOCK ----------------

  Future<List<ProductModel>> getProductsByStore(int storeId) async {
    // 1. Charger les produits complets (avecVariants, puis fallback /store/{storeId})
    List<ProductModel> products = [];
    Object? primaryError;
    try {
      final data = await _getLargeJson('/produits/avecVariants/$storeId');
      if (data is List) {
        products = data.length > 40
            ? await compute(_parseProductsInIsolate, data)
            : _parseProductsInIsolate(data);
      }
    } catch (e) {
      primaryError = e;
    }

    if (products.isEmpty) {
      try {
        final fallback = await _getLargeJson('/produits/store/$storeId');
        if (fallback is List) {
          products = fallback.length > 40
              ? await compute(_parseProductsInIsolate, fallback)
              : _parseProductsInIsolate(fallback);
        }
      } catch (e) {
        if (primaryError != null) rethrow;
        rethrow;
      }
    }

    // 2. Enrichir les stocks réels via /produits/store/{storeId}/variants (identique à stock-list Web)
    try {
      final stockData = await _getLargeJson('/produits/store/$storeId/variants');
      if (stockData is List && stockData.isNotEmpty) {
        final stockRows = stockData.length > 60
            ? await compute(_parseVariantsInIsolate, stockData)
            : _parseVariantsInIsolate(stockData);

        if (products.isEmpty) {
          // Construire directement la liste depuis les lignes de stock si /store était vide
          final grouped = <int, List<ProductVariantModel>>{};
          final names = <int, String>{};
          final images = <int, String?>{};
          final prices = <int, double>{};
          for (final row in stockRows) {
            final pid = row.produitId ??
                int.tryParse(row.id.replaceFirst('prod-', '')) ??
                0;
            if (pid <= 0) continue;
            grouped.putIfAbsent(pid, () => []).add(row);
            names.putIfAbsent(
              pid,
              () => row.variantName?.isNotEmpty == true ? row.variantName! : 'Produit #$pid',
            );
            images.putIfAbsent(pid, () => row.imageUrl);
            prices.putIfAbsent(pid, () => row.price);
          }
          products = grouped.entries.map((entry) {
            final rows = entry.value;
            final isSimple = rows.length == 1 && rows.first.isSimpleProductRow;
            return ProductModel(
              id: entry.key,
              nom: names[entry.key] ?? 'Produit #${entry.key}',
              price: prices[entry.key] ?? 0,
              imageUrl: images[entry.key],
              stock: isSimple ? rows.first.stock : null,
              variants: isSimple ? const [] : rows,
            );
          }).toList();
        } else {
          // Fusionner les quantités de stock exactes par produit / variante
          final byProdId = <int, List<ProductVariantModel>>{};
          for (final row in stockRows) {
            final pid = row.produitId ??
                (row.isSimpleProductRow
                    ? int.tryParse(row.id.replaceFirst('prod-', ''))
                    : null);
            if (pid != null && pid > 0) {
              byProdId.putIfAbsent(pid, () => []).add(row);
            }
          }

          products = products.map((p) {
            final rows = byProdId[p.id];
            if (rows == null || rows.isEmpty) return p;
            final simpleRow = rows.where((r) => r.isSimpleProductRow).toList();
            final realVariants = rows.where((r) => !r.isSimpleProductRow).toList();
            if (realVariants.isNotEmpty) {
              // Fusionner les métadonnées (imageUrl propre, slug, productName, options)
              // entre `/avecVariants` et `/store/{id}/variants` sans rien perdre
              final existingById = {for (final v in p.variants) v.id: v};
              final mergedVariants = realVariants.map((rv) {
                final existing = existingById[rv.id];
                if (existing == null) return rv;
                String? pickNonEmpty(String? a, String? b) {
                  final ta = a?.trim();
                  if (ta != null && ta.isNotEmpty && ta.toLowerCase() != 'null') {
                    return ta;
                  }
                  final tb = b?.trim();
                  if (tb != null && tb.isNotEmpty && tb.toLowerCase() != 'null') {
                    return tb;
                  }
                  return null;
                }

                final preferredImg = rv.hasOwnVariantImage
                    ? rv.imageUrl
                    : (existing.hasOwnVariantImage
                        ? existing.imageUrl
                        : pickNonEmpty(rv.imageUrl, existing.imageUrl));
                return rv.copyWith(
                  variantName: pickNonEmpty(rv.variantName, existing.variantName),
                  productName: pickNonEmpty(existing.productName, rv.productName),
                  slug: pickNonEmpty(rv.slug, existing.slug),
                  sku: pickNonEmpty(rv.sku, existing.sku),
                  option1: pickNonEmpty(rv.option1, existing.option1),
                  option2: pickNonEmpty(rv.option2, existing.option2),
                  option3: pickNonEmpty(rv.option3, existing.option3),
                  imageUrl: preferredImg,
                  hasOwnVariantImage:
                      rv.hasOwnVariantImage || existing.hasOwnVariantImage,
                );
              }).toList();
              return p.copyWith(
                variants: mergedVariants,
                imageUrl: p.imageUrl ?? mergedVariants.first.imageUrl,
              );
            }
            if (simpleRow.isNotEmpty) {
              return p.copyWith(
                stock: simpleRow.first.stock,
                imageUrl: p.imageUrl ?? simpleRow.first.imageUrl,
              );
            }
            return p;
          }).toList();
        }
      }
    } catch (_) {
      // L'endpoint principal suffit déjà si /variants n'est pas disponible
    }

    return products;
  }

  Future<void> updateProductStock(int productId, int stock) async {
    await _patch('/produits/$productId/stock', {'stock': stock});
  }

  Future<void> updateVariantStock(String variantId, int stock) async {
    await _patch('/produits/variants/$variantId/stock', {'stock': stock});
  }

  Future<bool> updateProductVisibility(int productId, bool visible) async {
    final res = await _patch(
      '/produits/$productId/visibility',
      {'visible': visible},
    );
    if (res is Map && res['visible'] is bool) {
      return res['visible'] as bool;
    }
    return visible;
  }

  /// Récupère l'image d'un produit par son nom (fallback exact Web `getImageEtSlugParNom`).
  Future<String?> getProductImageByName(String productName, int storeId) async {
    final cleanName = productName.trim();
    if (cleanName.isEmpty || storeId <= 0) return null;
    final key = '$storeId|${cleanName.toLowerCase()}';
    if (_productImageNameCache.containsKey(key)) {
      return _productImageNameCache[key];
    }
    try {
      final data = await _get(
        '/produits/nom?nom=${Uri.encodeComponent(cleanName)}&storeId=$storeId',
      );
      if (data is Map) {
        final raw = (data['imageUrl'] ?? data['productImage'])?.toString().trim();
        final resolved =
            (raw != null && raw.isNotEmpty && raw != 'null') ? raw : null;
        _productImageNameCache[key] = resolved;
        return resolved;
      }
    } catch (_) {}
    _productImageNameCache[key] = null;
    return null;
  }

  // ---------------- CATÉGORIES & CRÉATION PRODUIT ----------------

  Future<List<Map<String, dynamic>>> getCategoriesByStore(int storeId) async {
    try {
      final data = await _get('/categories/store/$storeId');
      if (data is List) {
        return data
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  Future<List<Map<String, dynamic>>> getSubcategoriesByCategory(
    int categoryId,
    int storeId,
  ) async {
    try {
      final data =
          await _get('/sous-categories/category/$categoryId/store/$storeId');
      if (data is List) {
        return data
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    } catch (_) {
      try {
        final data =
            await _get('/categories/$categoryId/sous-categories/store/$storeId');
        if (data is List) {
          return data
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        }
      } catch (_) {}
    }
    return [];
  }

  /// Détecte le vrai type MIME `image/*` à partir des octets magiques et de l'extension
  /// (indispensable sur iOS/Android car `http.MultipartFile.fromPath` envoie `application/octet-stream` par défaut,
  /// ce qui faisait rejeter les fichiers `.png`/`.jpg` par `ProduitController` avec « n'est pas une image »).
  static MediaType detectImageMediaType(String path, [List<int>? headerBytes]) {
    if (headerBytes != null && headerBytes.length >= 4) {
      // PNG: 89 50 4E 47
      if (headerBytes[0] == 0x89 &&
          headerBytes[1] == 0x50 &&
          headerBytes[2] == 0x4E &&
          headerBytes[3] == 0x47) {
        return MediaType('image', 'png');
      }
      // JPEG: FF D8 FF
      if (headerBytes[0] == 0xFF &&
          headerBytes[1] == 0xD8 &&
          headerBytes[2] == 0xFF) {
        return MediaType('image', 'jpeg');
      }
      // GIF: 47 49 46 38
      if (headerBytes[0] == 0x47 &&
          headerBytes[1] == 0x49 &&
          headerBytes[2] == 0x46 &&
          headerBytes[3] == 0x38) {
        return MediaType('image', 'gif');
      }
      // WEBP: RIFF....WEBP
      if (headerBytes.length >= 12 &&
          headerBytes[0] == 0x52 &&
          headerBytes[1] == 0x49 &&
          headerBytes[2] == 0x46 &&
          headerBytes[3] == 0x46 &&
          headerBytes[8] == 0x57 &&
          headerBytes[9] == 0x45 &&
          headerBytes[10] == 0x42 &&
          headerBytes[11] == 0x50) {
        return MediaType('image', 'webp');
      }
      // BMP: 42 4D
      if (headerBytes[0] == 0x42 && headerBytes[1] == 0x4D) {
        return MediaType('image', 'bmp');
      }
    }

    final lower = path.toLowerCase();
    if (lower.endsWith('.png')) return MediaType('image', 'png');
    if (lower.endsWith('.webp')) return MediaType('image', 'webp');
    if (lower.endsWith('.gif')) return MediaType('image', 'gif');
    if (lower.endsWith('.heic')) return MediaType('image', 'heic');
    if (lower.endsWith('.heif')) return MediaType('image', 'heif');
    if (lower.endsWith('.bmp')) return MediaType('image', 'bmp');
    if (lower.endsWith('.avif')) return MediaType('image', 'avif');
    return MediaType('image', 'jpeg');
  }

  Future<http.MultipartFile> _buildImageMultipartFile(
    String field,
    String path,
  ) async {
    List<int>? header;
    try {
      final raf = await File(path).open();
      try {
        header = await raf.read(16);
      } finally {
        await raf.close();
      }
    } catch (_) {}

    final mediaType = detectImageMediaType(path, header);
    final rawName = path.split(RegExp(r'[/\\]')).last.trim();
    final safeName = rawName.isEmpty
        ? 'image_${DateTime.now().millisecondsSinceEpoch}.${mediaType.subtype == 'jpeg' ? 'jpg' : mediaType.subtype}'
        : rawName;

    return http.MultipartFile.fromPath(
      field,
      path,
      filename: safeName,
      contentType: mediaType,
    );
  }

  /// Crée un produit via `POST /api/produits` (multipart `produit` + `images` +
  /// `variantCombinationImages` + `variantValueImages` + `variantValueImageKeysDebug`),
  /// 100 % aligné sur `AddProduitComponent.onSubmit()` du Web XFY.
  Future<Map<String, dynamic>?> createProduct({
    required Map<String, dynamic> productData,
    required List<String> imagePaths,
    List<String> variantCombinationImagePaths = const [],
    List<String> variantValueImagePaths = const [],
    List<String?> variantValueImageKeysDebug = const [],
  }) async {
    final uri = Uri.parse('${ApiConstants.baseUrl}/produits');
    final request = http.MultipartRequest('POST', uri);
    if (_token != null && _token!.isNotEmpty) {
      request.headers['Authorization'] = 'Bearer $_token';
    }
    request.fields['produit'] = jsonEncode(productData);
    request.fields['variantValueImageKeysDebug'] =
        jsonEncode(variantValueImageKeysDebug);

    for (final path in imagePaths) {
      if (path.trim().isEmpty) continue;
      request.files.add(await _buildImageMultipartFile('images', path));
    }
    for (final path in variantCombinationImagePaths) {
      if (path.trim().isEmpty) continue;
      request.files.add(
        await _buildImageMultipartFile('variantCombinationImages', path),
      );
    }
    for (final path in variantValueImagePaths) {
      if (path.trim().isEmpty) continue;
      request.files.add(
        await _buildImageMultipartFile('variantValueImages', path),
      );
    }

    final streamed = await request.send().timeout(const Duration(seconds: 75));
    final res = await http.Response.fromStream(streamed);
    final decoded = _decodeBody(res);

    if (res.statusCode >= 200 && res.statusCode < 300) {
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      return {'success': true, 'raw': decoded?.toString()};
    }

    throw ApiException(
      _extractErrorMessage(res, decoded),
      statusCode: res.statusCode,
    );
  }

  /// Upload d'images marketing produit (`POST /api/produits/marketing-images/upload`).
  Future<List<String>> uploadMarketingImages(List<String> filePaths) async {
    if (filePaths.isEmpty) return const [];
    final uri = Uri.parse('${ApiConstants.baseUrl}/produits/marketing-images/upload');
    final request = http.MultipartRequest('POST', uri);
    if (_token != null && _token!.isNotEmpty) {
      request.headers['Authorization'] = 'Bearer $_token';
    }
    for (final path in filePaths) {
      if (path.trim().isEmpty) continue;
      request.files.add(await _buildImageMultipartFile('files', path));
    }
    final streamed = await request.send().timeout(const Duration(seconds: 60));
    final res = await http.Response.fromStream(streamed);
    final decoded = _decodeBody(res);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      if (decoded is Map && decoded['urls'] is List) {
        return (decoded['urls'] as List)
            .map((e) => e.toString())
            .where((s) => s.trim().isNotEmpty)
            .toList();
      }
      return const [];
    }
    throw ApiException(
      _extractErrorMessage(res, decoded),
      statusCode: res.statusCode,
    );
  }

  /// Lance un job IA asynchrone de génération d'images marketing (`POST /api/produits/marketing-images/generate-async`).
  Future<Map<String, dynamic>> startMarketingImagesJob({
    required Map<String, dynamic> config,
    List<String> productPhotoPaths = const [],
  }) async {
    final uri = Uri.parse(
      '${ApiConstants.baseUrl}/produits/marketing-images/generate-async',
    );
    final request = http.MultipartRequest('POST', uri);
    if (_token != null && _token!.isNotEmpty) {
      request.headers['Authorization'] = 'Bearer $_token';
    }
    request.fields['config'] = jsonEncode(config);
    for (final path in productPhotoPaths) {
      if (path.trim().isEmpty) continue;
      request.files.add(
        await _buildImageMultipartFile('productPhotos', path),
      );
    }
    final streamed = await request.send().timeout(const Duration(seconds: 60));
    final res = await http.Response.fromStream(streamed);
    final decoded = _decodeBody(res);
    if (res.statusCode >= 200 && res.statusCode < 300 && decoded is Map) {
      return Map<String, dynamic>.from(decoded);
    }
    throw ApiException(
      _extractErrorMessage(res, decoded),
      statusCode: res.statusCode,
    );
  }

  /// Suit l'état d'un job IA d'images marketing (`GET /api/produits/marketing-images/jobs/{jobId}`).
  Future<Map<String, dynamic>> getMarketingGenerationJobStatus(
    String jobId,
  ) async {
    final data = await _get(
      '/produits/marketing-images/jobs/${Uri.encodeComponent(jobId)}',
    );
    if (data is Map) {
      return Map<String, dynamic>.from(data);
    }
    return const {};
  }

  // ---------------- CHATBOT IA XFY ----------------

  /// Appelle `POST https://xfy.tn/chatbot/extract-info` (exactement comme `ChatbotService` Web).
  Future<dynamic> chatbotExtractInfo({
    required List<String> imagePaths,
    required int storeId,
    required String action,
    String message = '',
  }) async {
    final uri = Uri.parse('${ApiConstants.hostUrl}/chatbot/extract-info');
    final request = http.MultipartRequest('POST', uri);
    if (_token != null && _token!.isNotEmpty) {
      request.headers['Authorization'] = 'Bearer $_token';
    }

    request.fields['storeId'] =
        (storeId > 0) ? storeId.toString() : (action == 'support' ? '0' : '');
    request.fields['type'] = action;
    if (message.trim().isNotEmpty) {
      request.fields['message'] = message.trim();
    }

    for (final path in imagePaths) {
      if (path.trim().isEmpty) continue;
      request.files.add(await _buildImageMultipartFile('images', path));
    }

    final streamed = await request.send().timeout(const Duration(seconds: 120));
    final res = await http.Response.fromStream(streamed);
    final decoded = _decodeBody(res);

    if (res.statusCode >= 200 && res.statusCode < 300) {
      return decoded;
    }

    throw ApiException(
      _extractErrorMessage(res, decoded),
      statusCode: res.statusCode,
    );
  }

  Future<List<DailyBudgetModel>> getDailyBudgetsRange(
    int storeId,
    String startDate,
    String endDate,
  ) async {
    final data = await _get(
      '/produits/daily-budgets/range?storeId=$storeId&startDate=$startDate&endDate=$endDate',
    );
    if (data is List) {
      return data
          .whereType<Map<String, dynamic>>()
          .map(DailyBudgetModel.fromJson)
          .toList();
    }
    return [];
  }

  // ---------------- CLIENTS ----------------

  Future<List<ClientModel>> getClientsByStore(int storeId) async {
    final data = await _get('/clients/by-store/$storeId');
    if (data is List) {
      return data
          .whereType<Map<String, dynamic>>()
          .map(ClientModel.fromJson)
          .toList();
    }
    return [];
  }

  // ---------------- PARAMÈTRES BOUTIQUE ----------------

  Future<StoreSettingsModel> getStoreSettings(int storeId) async {
    final data = await _get('/parametres/store/$storeId');
    if (data is Map<String, dynamic>) {
      return StoreSettingsModel.fromJson(data, storeId);
    }
    return StoreSettingsModel(storeId: storeId);
  }

  Future<StoreSettingsModel> updateStoreSettings(
    int storeId,
    StoreSettingsModel settings,
  ) async {
    final uri = Uri.parse('${ApiConstants.baseUrl}/parametres/store/$storeId');
    final request = http.MultipartRequest('PUT', uri);
    if (_token != null && _token!.isNotEmpty) {
      request.headers['Authorization'] = 'Bearer $_token';
    }
    request.fields['parametres'] = jsonEncode(settings.toBackendJson());

    final streamed = await request.send().timeout(const Duration(seconds: 25));
    final res = await http.Response.fromStream(streamed);
    final decoded = _decodeBody(res);

    if (res.statusCode >= 200 && res.statusCode < 300) {
      if (decoded is Map<String, dynamic>) {
        return StoreSettingsModel.fromJson(decoded, storeId);
      }
      return settings;
    }
    throw ApiException(
      _extractErrorMessage(res, decoded),
      statusCode: res.statusCode,
    );
  }

  Future<void> updateStockZeroBehavior(
    int storeId,
    bool afficherRuptureStockZero,
  ) async {
    await _patch('/parametres/store/$storeId/stock-zero-behavior', {
      'afficherRuptureStockZero': afficherRuptureStockZero,
    });
  }
}

// Fonctions top-level exécutées dans un Dart Isolate (zero UI freeze)
dynamic _decodeJsonBytesInIsolate(Uint8List bytes) {
  return jsonDecode(utf8.decode(bytes));
}

List<OrderModel> _parseOrdersInIsolate(List<dynamic> rawList) {
  final list = <OrderModel>[];
  for (final item in rawList) {
    if (item is Map<String, dynamic>) {
      final order = OrderModel.fromJson(item);
      // Pré-chauffer les champs fréquents directement dans l'Isolate
      order.unifiedStatus;
      order.effectiveAnalyticsDate;
      list.add(order);
    } else if (item is Map) {
      final order = OrderModel.fromJson(Map<String, dynamic>.from(item));
      order.unifiedStatus;
      order.effectiveAnalyticsDate;
      list.add(order);
    }
  }
  list.sort((a, b) => b.id.compareTo(a.id));
  return list;
}

List<ProductModel> _parseProductsInIsolate(List<dynamic> rawList) {
  final list = <ProductModel>[];
  for (final item in rawList) {
    if (item is Map<String, dynamic>) {
      list.add(ProductModel.fromJson(item));
    } else if (item is Map) {
      list.add(ProductModel.fromJson(Map<String, dynamic>.from(item)));
    }
  }
  return list;
}

List<ProductVariantModel> _parseVariantsInIsolate(List<dynamic> rawList) {
  final list = <ProductVariantModel>[];
  for (final item in rawList) {
    if (item is Map<String, dynamic>) {
      list.add(ProductVariantModel.fromJson(item));
    } else if (item is Map) {
      list.add(ProductVariantModel.fromJson(Map<String, dynamic>.from(item)));
    }
  }
  return list;
}
