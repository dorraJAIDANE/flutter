import 'dart:async';
import 'package:flutter/widgets.dart';
import '../core/l10n/app_l10n.dart';
import '../core/storage/token_storage.dart';
import '../core/utils/formatters.dart';
import '../core/utils/xfy_stats_engine.dart';
import '../data/models/client_model.dart';
import '../data/models/daily_budget_model.dart';
import '../data/models/order_model.dart';
import '../data/models/product_model.dart';
import '../data/models/stats_model.dart';
import '../data/models/store_model.dart';
import '../data/models/store_settings_model.dart';
import '../data/models/user_model.dart';
import '../data/services/native_order_monitor_bridge.dart';
import '../data/services/order_notification_service.dart';
import '../data/services/realtime_order_watcher.dart';
import '../data/services/xfy_api_service.dart';

/// Résultat de résolution d'image catalogue (distingue une photo de variante choisie
/// d'une photo générale de produit).
class CatalogImageMatch {
  const CatalogImageMatch({
    this.imageUrl,
    this.isVariantMatch = false,
    this.productBaseImageUrl,
    this.product,
    this.variant,
  });

  final String? imageUrl;
  final bool isVariantMatch;
  final String? productBaseImageUrl;
  final ProductModel? product;
  final ProductVariantModel? variant;

  static const CatalogImageMatch empty = CatalogImageMatch();
}

class AppState extends ChangeNotifier {
  AppState({
    XfyApiService? api,
    TokenStorage? storage,
  })  : api = api ?? XfyApiService(),
        _storage = storage ?? TokenStorage();

  final XfyApiService api;
  final TokenStorage _storage;
  final OrderNotificationService _notifications =
      OrderNotificationService.instance;
  final NativeOrderMonitorBridge _nativeMonitor =
      NativeOrderMonitorBridge.instance;

  late final RealtimeOrderWatcher _orderWatcher = RealtimeOrderWatcher(
    api: api,
    onNewOrder: _onRealtimeNewOrder,
    onOrderUpdated: _onRealtimeOrderUpdated,
    onStatusChanged: () => notifyListeners(),
  );

  int _pendingLocalCreateCount = 0;
  final Set<int> _localCreatedOrderIds = <int>{};
  final Map<String, DateTime> _recentLocalOrderSignatures = {};

  String get _currentEmitterName {
    final uname = user?.username.trim();
    if (uname != null && uname.isNotEmpty && uname.toLowerCase() != 'null') {
      return uname;
    }
    return 'Manuellement';
  }

  String _buildLocalOrderSignature(String phone, double total) {
    final normPhone = XfyFormatters.normalizeTunisianPhone(phone);
    return '$normPhone|${total.toStringAsFixed(2)}';
  }

  void _recordLocalOrderSignature(String phone, double total) {
    final now = DateTime.now();
    _recentLocalOrderSignatures
        .removeWhere((_, ts) => now.difference(ts).inSeconds > 15);
    _recentLocalOrderSignatures[_buildLocalOrderSignature(phone, total)] = now;
  }

  bool _isLikelySelfCreatedOrder(OrderModel incoming) {
    if (_localCreatedOrderIds.contains(incoming.id)) return true;
    final sig = _buildLocalOrderSignature(
      incoming.phoneNumber,
      incoming.effectiveTotal,
    );
    final ts = _recentLocalOrderSignatures[sig];
    final matchesRecentSig =
        ts != null && DateTime.now().difference(ts).inSeconds <= 15;
    if (matchesRecentSig &&
        (_pendingLocalCreateCount > 0 ||
            (incoming.emetteur ?? '').trim().toLowerCase() ==
                _currentEmitterName.toLowerCase())) {
      return true;
    }
    return false;
  }

  OrderModel? latestIncomingOrder;
  Timer? _incomingBannerTimer;

  bool get notificationsEnabled => _notifications.notificationsEnabled;
  bool get soundEnabled => _notifications.soundEnabled;
  String get selectedRingtoneId => _notifications.selectedRingtoneId;
  OrderRingtoneOption get currentRingtone => _notifications.currentRingtone;
  bool get backgroundMonitorEnabled => _notifications.backgroundMonitorEnabled;
  bool get systemNotificationsAllowed => _notifications.systemPermissionGranted;
  bool get isStompConnected => _orderWatcher.isStompConnected;

  // Cache O(1) nom produit/variante normalisé -> CatalogImageMatch (invalidé sur productsVersion)
  final Map<String, CatalogImageMatch> _catalogImageCache = {};
  int _productImageIndexVersion = -1;
  bool _isSyncingCarrierStatuses = false;
  DateTime? _lastCarrierSyncAt;

  bool isBackgroundMonitorRunning = false;
  bool isIgnoringBatteryOptimizations = true;

  bool isInitializing = true;
  bool isAuthLoading = false;
  String? authError;

  /// Notifier isolé pour `MaterialApp` (ne se déclenche QUE sur init / auth / langue — jamais sur les données ou onglets).
  final ValueNotifier<int> appRootVersion = ValueNotifier<int>(0);

  /// Compteurs de version par domaine pour mémoïsation O(1) dans Dashboard / Commandes / Produits.
  int ordersVersion = 0;
  int productsVersion = 0;
  int settingsVersion = 0;
  int budgetsVersion = 0;
  int languageVersion = 0;

  int _cachedPendingCount = 0;
  DateTime? _lastOrdersFullSync;
  bool _isRefreshingAll = false;

  void _bumpRoot() {
    appRootVersion.value++;
  }

  void _recomputePendingCount() {
    int c = 0;
    for (final o in orders) {
      if (o.unifiedStatus == 'en_cours') c++;
    }
    _cachedPendingCount = c;
  }

  String languageCode = 'fr'; // 'fr' | 'en' | 'ar'
  bool get isRtl => languageCode == 'ar';

  XfyUser? user;
  List<StoreModel> stores = [];
  StoreModel? selectedStore;

  String selectedPeriod = 'day'; // 'day' | 'week' | 'month'
  bool isDashboardLoading = false;
  StatsModel stats = const StatsModel();
  List<OrderModel> recentOrders = [];

  bool isOrdersLoading = false;
  List<OrderModel> orders = [];
  String? ordersError;
  List<String> deliveryCompanies = [];

  bool isProductsLoading = false;
  List<ProductModel> products = [];
  String? productsError;

  List<DailyBudgetModel> dailyBudgets = [];
  String? _loadedBudgetPeriodKey;

  bool isClientsLoading = false;
  List<ClientModel> clients = [];
  String? clientsError;

  bool isSettingsLoading = false;
  StoreSettingsModel? storeSettings;
  String? settingsError;

  // 0 = Commandes, 1 = Produits, 2 = Accueil / Statistiques (Logo XFY au centre), 3 = Clients, 4 = Paramètres
  int currentTabIndex = 2;

  bool get isAuthenticated => user != null;

  void setTab(int index) {
    if (currentTabIndex == index) return;
    currentTabIndex = index;
    notifyListeners();
  }

  Future<void> bootstrap() async {
    isInitializing = true;
    _bumpRoot();

    // 1. Lecture locale ultra-rapide (< 30 ms) : langue, token, utilisateur & boutiques en cache
    final savedLang = await _storage.getLanguage();
    languageCode = AppL10n.normalizeCode(savedLang);
    AppL10n.setLanguage(languageCode);
    languageVersion++;

    final token = await _storage.getToken();
    final cachedUserMap = await _storage.getCachedUser();
    final cachedStoreMaps = await _storage.getCachedStores();
    final savedStoreId = await _storage.getSelectedStoreId();

    // Initialiser notifications & canal natif sans bloquer l'affichage initial
    unawaited(_initNativeHooksAndPermissions());

    if (token != null && token.isNotEmpty) {
      api.setToken(token);

      if (cachedUserMap != null) {
        // Démarrage INSTANTANÉ depuis le cache local (< 150 ms) puis synchronisation en arrière-plan !
        user = XfyUser.fromJson(cachedUserMap);
        _applyStoresList(
          cachedStoreMaps.isNotEmpty
              ? cachedStoreMaps.map(StoreModel.fromJson).toList()
              : user!.stores,
          savedStoreId,
        );
        isInitializing = false;
        _bumpRoot();
        notifyListeners();
        unawaited(_hydrateAuthenticatedSessionInBackground());
        return;
      }

      // Pas de cache utilisateur : valider le token puis entrer immédiatement dans le Shell
      try {
        user = await api.validateToken();
        await _storage.saveCachedUser(user!.toJson());
        _applyStoresList(user!.stores, savedStoreId);
      } catch (_) {
        await logout();
        isInitializing = false;
        _bumpRoot();
        return;
      }
      isInitializing = false;
      _bumpRoot();
      notifyListeners();
      unawaited(_hydrateAuthenticatedSessionInBackground());
      return;
    }

    isInitializing = false;
    _bumpRoot();
    notifyListeners();
  }

  Future<void> _initNativeHooksAndPermissions() async {
    await _nativeMonitor.setLanguage(languageCode);
    await _notifications.init(onTap: () {
      setTab(0); // Ouvre l'onglet Commandes quand on tape la notification
    });
    _nativeMonitor.setOnOpenOrdersTab(() {
      setTab(0);
      refreshOrders();
    });
    await _nativeMonitor.setAppForeground(true);
    if (await _nativeMonitor.consumeOpenOrdersIntent()) {
      setTab(0);
    }
    await _refreshDeviceNotificationStatus();
    notifyListeners();
  }

  void _applyStoresList(List<StoreModel> initialStores, int? savedStoreId) {
    final resolved = <StoreModel>[...initialStores];
    if (user != null) {
      for (final collab in user!.collaborations.where((c) => c.accepted)) {
        if (!resolved.any((s) => s.id == collab.storeId)) {
          resolved.add(StoreModel(id: collab.storeId, name: collab.storeName));
        }
      }
    }
    stores = resolved;
    if (stores.isNotEmpty) {
      selectedStore = stores.firstWhere(
        (s) => s.id == savedStoreId,
        orElse: () => stores.first,
      );
    } else {
      selectedStore = null;
    }
  }

  Future<void> _hydrateAuthenticatedSessionInBackground() async {
    try {
      final freshUser = await api.validateToken();
      user = freshUser;
      await _storage.saveCachedUser(freshUser.toJson());
    } on ApiException catch (e) {
      if (e.statusCode == 401) {
        await logout();
        return;
      }
    } catch (_) {
      // Hors-ligne temporaire : conserver la session en cache
    }
    await _loadStoresAndInitialData(blockUi: false);
  }

  Future<void> _refreshDeviceNotificationStatus() async {
    await _notifications.refreshPermissionStatus();
    isBackgroundMonitorRunning = await _nativeMonitor.isRunning();
    isIgnoringBatteryOptimizations =
        await _nativeMonitor.isIgnoringBatteryOptimizations();
  }

  /// Appelé par `XfyMobileApp` (`WidgetsBindingObserver`) lors des passages avant/arrière-plan.
  Future<void> onAppLifecycleChanged(AppLifecycleState lifecycleState) async {
    if (!isAuthenticated) return;

    if (lifecycleState == AppLifecycleState.resumed) {
      await _nativeMonitor.setAppForeground(true);
      // Vérification légère et instantanée (seulement /recent, sans re-télécharger les milliers de commandes)
      unawaited(_refreshDeviceNotificationStatus());
      unawaited(_orderWatcher.checkNow());
      final shouldFullRefresh = _lastOrdersFullSync == null ||
          DateTime.now().difference(_lastOrdersFullSync!).inMinutes >= 3;
      if (shouldFullRefresh) {
        unawaited(refreshOrders(silent: true));
      }
    } else if (lifecycleState == AppLifecycleState.paused ||
        lifecycleState == AppLifecycleState.inactive ||
        lifecycleState == AppLifecycleState.detached) {
      await _nativeMonitor.setAppForeground(false);
      unawaited(_syncBackgroundMonitorService());
    }
  }

  Future<void> setLanguage(String code) async {
    final normalized = AppL10n.normalizeCode(code);
    if (languageCode == normalized) return;
    languageCode = normalized;
    AppL10n.setLanguage(normalized);
    languageVersion++;
    _bumpRoot();
    notifyListeners();

    await _storage.saveLanguage(normalized);
    await _nativeMonitor.setLanguage(normalized);

    // Synchroniser aussi la préférence de langue avec le backend utilisateur si connecté
    final current = user;
    if (current != null && current.id > 0) {
      try {
        final payload = <String, dynamic>{
          'username': current.username,
          if (current.firstName != null) 'firstName': current.firstName,
          'email': current.email,
          if (current.phoneNumber != null &&
              current.phoneNumber!.trim().isNotEmpty)
            'phoneNumber': current.phoneNumber!.trim(),
          'role': current.role,
          'language': normalized,
        };
        final res = await api.updateUser(current.id, payload);
        final newToken = res['token']?.toString();
        final merged = current.copyWith(
          language: normalized,
          token: (newToken != null && newToken.isNotEmpty)
              ? newToken
              : current.token,
        );
        user = merged;
        if (newToken != null && newToken.isNotEmpty) {
          api.setToken(newToken);
          await _storage.saveToken(newToken);
        }
        await _storage.saveCachedUser(merged.toJson());
      } catch (_) {
        // La préférence locale reste appliquée immédiatement même hors-ligne
      }
    }
    unawaited(_syncBackgroundMonitorService());
  }

  Future<String?> getRememberedIdentifier() => _storage.getRememberedIdentifier();

  Future<void> saveRememberedIdentifier(String? identifier) =>
      _storage.saveRememberedIdentifier(identifier);

  Future<String> sendForgotPasswordEmail(String email) =>
      api.forgotPassword(email);

  Future<void> resendSmsCode({
    required String email,
    required String phoneNumber,
  }) =>
      api.sendSmsCode(email: email, phoneNumber: phoneNumber);

  String _translateUserUpdateError(Object e) {
    final msg = e.toString();
    final lower = msg.toLowerCase();
    if (lower.contains('username already exists')) {
      return 'Ce prénom est déjà utilisé par un autre compte.';
    }
    if (lower.contains('email already exists')) {
      return 'Cette adresse email est déjà utilisée.';
    }
    if (lower.contains('phone number already exists')) {
      return 'Ce numéro de téléphone est déjà utilisé.';
    }
    return msg;
  }

  /// Met à jour les informations personnelles via `PUT /api/users/{id}`
  /// (mapping exact Web `profile-settings.component.ts` : Prénom -> `username`, Nom -> `firstName`).
  Future<void> updatePersonalInfo({
    required String firstName,
    required String lastName,
    required String email,
    String? phoneNumber,
  }) async {
    final current = user;
    if (current == null || current.id <= 0) {
      throw ApiException('Session utilisateur introuvable.');
    }

    final cleanPhone = phoneNumber?.trim();
    final payload = <String, dynamic>{
      'username': firstName.trim(),
      'firstName': lastName.trim(),
      'email': email.trim().toLowerCase(),
      if (cleanPhone != null && cleanPhone.isNotEmpty)
        'phoneNumber': cleanPhone
      else if (current.phoneNumber != null &&
          current.phoneNumber!.trim().isNotEmpty)
        'phoneNumber': current.phoneNumber!.trim(),
      'role': current.role,
      'language': current.language,
    };

    try {
      final res = await api.updateUser(current.id, payload);
      final newToken = res['token']?.toString();
      final merged = current.copyWith(
        username: (res['username'] ?? firstName.trim()).toString(),
        firstName: (res['firstName'] ?? lastName.trim()).toString(),
        email: (res['email'] ?? email.trim().toLowerCase()).toString(),
        phoneNumber: (res['phoneNumber'] ?? cleanPhone ?? current.phoneNumber)
            ?.toString(),
        language: (res['language'] ?? current.language).toString(),
        token: (newToken != null && newToken.isNotEmpty)
            ? newToken
            : current.token,
      );
      user = merged;

      if (newToken != null && newToken.isNotEmpty) {
        api.setToken(newToken);
        await _storage.saveToken(newToken);
      }
      await _storage.saveCachedUser(merged.toJson());
      notifyListeners();

      if (newToken != null && newToken.isNotEmpty) {
        await _startOrderWatcher();
      }
    } catch (e) {
      throw ApiException(_translateUserUpdateError(e));
    }
  }

  /// Met à jour le mot de passe via `PUT /api/users/{id}` (exact Web `profile-settings.component.ts`).
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final current = user;
    if (current == null || current.id <= 0) {
      throw ApiException('Session utilisateur introuvable.');
    }
    if (currentPassword.trim().isEmpty) {
      throw ApiException('Le mot de passe actuel est requis.');
    }
    if (newPassword.length < 6) {
      throw ApiException(
        'Le nouveau mot de passe doit contenir au moins 6 caractères.',
      );
    }
    if (newPassword == currentPassword) {
      throw ApiException(
        'Le nouveau mot de passe doit être différent du mot de passe actuel.',
      );
    }

    final payload = <String, dynamic>{
      'username': current.username,
      if (current.firstName != null) 'firstName': current.firstName,
      'email': current.email,
      if (current.phoneNumber != null && current.phoneNumber!.trim().isNotEmpty)
        'phoneNumber': current.phoneNumber!.trim(),
      'role': current.role,
      'language': current.language,
      'password': newPassword,
    };

    try {
      final res = await api.updateUser(current.id, payload);
      final newToken = res['token']?.toString();
      if (newToken != null && newToken.isNotEmpty) {
        final merged = current.copyWith(token: newToken);
        user = merged;
        api.setToken(newToken);
        await _storage.saveToken(newToken);
        await _storage.saveCachedUser(merged.toJson());
        await _startOrderWatcher();
      }
      notifyListeners();
    } catch (e) {
      throw ApiException(_translateUserUpdateError(e));
    }
  }

  Future<void> login(String identifier, String password) async {
    isAuthLoading = true;
    authError = null;
    notifyListeners();

    try {
      final res = await api.signin(identifier: identifier, password: password);
      final token = res['token']?.toString();
      if (token == null || token.isEmpty) {
        throw ApiException('Jeton de connexion manquant.');
      }

      api.setToken(token);
      await _storage.saveToken(token);
      await _storage.saveCachedUser(res);
      user = XfyUser.fromJson(res);
      final savedStoreId = await _storage.getSelectedStoreId();
      _applyStoresList(user!.stores, savedStoreId);
      isAuthLoading = false;
      _bumpRoot();
      notifyListeners();

      // Charger toutes les données boutique en arrière-plan pour une ouverture instantanée du dashboard
      unawaited(_loadStoresAndInitialData(blockUi: false));
      return;
    } on SmsVerificationRequiredException {
      isAuthLoading = false;
      notifyListeners();
      rethrow;
    } catch (e) {
      authError = e.toString();
      isAuthLoading = false;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> verifySmsAndFinishLogin({
    required String email,
    required String code,
  }) async {
    isAuthLoading = true;
    authError = null;
    notifyListeners();

    try {
      final res = await api.verifySms(email: email, code: code);
      final token = res['token']?.toString();
      if (token == null || token.isEmpty) {
        throw ApiException('Code vérifié mais jeton absent. Reconnectez-vous.');
      }
      api.setToken(token);
      await _storage.saveToken(token);
      user = await api.validateToken();
      await _storage.saveCachedUser(user!.toJson());
      final savedStoreId = await _storage.getSelectedStoreId();
      _applyStoresList(user!.stores, savedStoreId);
      isAuthLoading = false;
      _bumpRoot();
      notifyListeners();
      unawaited(_loadStoresAndInitialData(blockUi: false));
      return;
    } catch (e) {
      authError = e.toString();
      isAuthLoading = false;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> _loadStoresAndInitialData({bool blockUi = true}) async {
    final resolved = <StoreModel>[];

    try {
      final apiStores = await api.getUserStores();
      resolved.addAll(apiStores);
      if (apiStores.isNotEmpty) {
        await _storage.saveCachedStores(
          apiStores.map((s) => s.toJson()).toList(),
        );
      }
    } catch (_) {
      if (user != null) {
        resolved.addAll(user!.stores);
      }
    }

    final savedId = await _storage.getSelectedStoreId();
    _applyStoresList(resolved, savedId);

    if (selectedStore != null) {
      await _storage.saveSelectedStoreId(selectedStore!.id);
      notifyListeners();
      if (blockUi) {
        await refreshAllStoreData();
      } else {
        unawaited(refreshAllStoreData());
      }
    } else {
      notifyListeners();
    }
  }

  Future<void> selectStore(StoreModel store) async {
    if (selectedStore?.id == store.id) return;
    _orderWatcher.stop();
    selectedStore = store;
    await _storage.saveSelectedStoreId(store.id);
    orders = [];
    recentOrders = [];
    _cachedPendingCount = 0;
    ordersVersion++;
    products = [];
    productsVersion++;
    dailyBudgets = [];
    budgetsVersion++;
    _loadedBudgetPeriodKey = null;
    clients = [];
    storeSettings = null;
    settingsVersion++;
    stats = const StatsModel();
    _lastOrdersFullSync = null;
    notifyListeners();
    await refreshAllStoreData();
  }

  Future<void> refreshAllStoreData() async {
    final storeId = selectedStore?.id;
    if (storeId == null || _isRefreshingAll) return;
    _isRefreshingAll = true;
    final defaultBounds = XfyStatsEngine.resolveBounds(preset: '30days');

    try {
      // Chargement groupé sans appels morts (/clients supprimé) et sans cascade de 14 notifyListeners()
      await Future.wait([
        refreshOrders(silent: true),
        refreshProducts(silent: true),
        refreshSettings(silent: true),
        _loadDeliveryCompanies(silent: true),
        loadDailyBudgetsForBounds(defaultBounds, force: true, silent: true),
      ]);
      notifyListeners();
      await _startOrderWatcher();
    } finally {
      _isRefreshingAll = false;
    }
  }

  Future<void> loadDailyBudgetsForBounds(
    PeriodBounds bounds, {
    bool force = false,
    bool silent = false,
  }) async {
    final storeId = selectedStore?.id;
    if (storeId == null) return;

    final startYmd = bounds.isAllTime ? '2023-01-01' : bounds.prevStartYmd;
    final endYmd = bounds.endYmd;
    final key = '${storeId}_${startYmd}_$endYmd';
    if (!force && _loadedBudgetPeriodKey == key) return;

    try {
      dailyBudgets = await api.getDailyBudgetsRange(storeId, startYmd, endYmd);
      _loadedBudgetPeriodKey = key;
      budgetsVersion++;
      if (!silent) notifyListeners();
    } catch (_) {
      // Non bloquant : certains comptes n'ont pas de budgets journaliers configurés
    }
  }

  Future<void> _startOrderWatcher() async {
    final storeId = selectedStore?.id;
    if (storeId == null) return;
    _orderWatcher.start(
      storeId: storeId,
      token: api.currentToken,
      existingOrders: [...orders, ...recentOrders],
    );
    await _syncBackgroundMonitorService();
  }

  Future<void> _syncBackgroundMonitorService() async {
    final store = selectedStore;
    final token = api.currentToken;
    if (store == null ||
        token == null ||
        token.isEmpty ||
        !notificationsEnabled ||
        !backgroundMonitorEnabled) {
      await _nativeMonitor.stopMonitor();
      isBackgroundMonitorRunning = false;
      notifyListeners();
      return;
    }

    int maxId = _orderWatcher.highestSeenOrderId;
    for (final o in orders) {
      if (o.id > maxId) maxId = o.id;
    }
    for (final o in recentOrders) {
      if (o.id > maxId) maxId = o.id;
    }

    isBackgroundMonitorRunning = await _nativeMonitor.startMonitor(
      storeId: store.id,
      storeName: store.name,
      token: token,
      lastSeenOrderId: maxId,
      notificationsEnabled: notificationsEnabled,
      soundEnabled: soundEnabled,
      soundKey: selectedRingtoneId,
      language: languageCode,
    );
    notifyListeners();
  }

  void _onRealtimeNewOrder(OrderModel incoming) {
    // Si la commande temps réel n'a pas encore d'horodatage, estampiller avec l'heure réelle d'arrivée (Tunisie)
    final order =
        (incoming.timestamp == null || incoming.timestamp!.trim().isEmpty)
            ? incoming.copyWith(
                timestamp: XfyFormatters.formatBackendIso(
                  XfyFormatters.nowTunis(),
                ),
              )
            : incoming;

    // Synchroniser immédiatement l'ID avec le service natif pour éviter tout doublon
    _nativeMonitor.syncLastSeenOrderId(order.id);

    final isSelfEcho = _isLikelySelfCreatedOrder(order);
    if (isSelfEcho) {
      _localCreatedOrderIds.add(order.id);
    }

    _replaceOrInsertOrder(order);
    if (!recentOrders.any((o) => o.id == order.id)) {
      recentOrders = [order, ...recentOrders.take(14)];
    }

    if (isSelfEcho) {
      notifyListeners();
      return;
    }

    latestIncomingOrder = order;
    _incomingBannerTimer?.cancel();
    _incomingBannerTimer = Timer(const Duration(seconds: 6), () {
      latestIncomingOrder = null;
      notifyListeners();
    });

    notifyListeners();
    _notifications.notifyNewOrder(order);
  }

  void _onRealtimeOrderUpdated(OrderModel incoming) {
    if (incoming.id <= 0) return;
    if (orders.any((o) => o.id == incoming.id)) {
      _replaceOrderInLists(incoming);
      notifyListeners();
    }
  }

  void dismissIncomingBanner() {
    _incomingBannerTimer?.cancel();
    latestIncomingOrder = null;
    notifyListeners();
  }

  Future<void> setNotificationsEnabled(bool value) async {
    await _notifications.setNotificationsEnabled(value);
    if (value) {
      await _notifications.requestPermission();
    }
    await _nativeMonitor.updatePreferences(
      notificationsEnabled: value,
      soundEnabled: soundEnabled,
      soundKey: selectedRingtoneId,
    );
    await _syncBackgroundMonitorService();
    notifyListeners();
  }

  Future<void> setSoundEnabled(bool value) async {
    await _notifications.setSoundEnabled(value);
    await _nativeMonitor.updatePreferences(
      notificationsEnabled: notificationsEnabled,
      soundEnabled: value,
      soundKey: selectedRingtoneId,
    );
    notifyListeners();
  }

  Future<void> setSelectedRingtone(String ringtoneId) async {
    await _notifications.setSelectedRingtone(ringtoneId);
    await _nativeMonitor.setSoundKey(selectedRingtoneId);
    await _nativeMonitor.updatePreferences(
      notificationsEnabled: notificationsEnabled,
      soundEnabled: soundEnabled,
      soundKey: selectedRingtoneId,
    );
    notifyListeners();
    unawaited(_notifications.playRingtone(overrideRingtoneId: selectedRingtoneId, force: true));
  }

  Future<void> previewRingtone(String ringtoneId) async {
    await _notifications.playRingtone(overrideRingtoneId: ringtoneId, force: true);
  }

  Future<void> setBackgroundMonitorEnabled(bool value) async {
    await _notifications.setBackgroundMonitorEnabled(value);
    await _syncBackgroundMonitorService();
    notifyListeners();
  }

  Future<bool> requestNotificationPermission() async {
    final granted = await _notifications.requestPermission();
    if (!granted) {
      await _nativeMonitor.openNotificationSettings();
    }
    await _refreshDeviceNotificationStatus();
    notifyListeners();
    return granted;
  }

  Future<void> requestBatteryOptimizationExemption() async {
    await _nativeMonitor.requestIgnoreBatteryOptimizations();
    await _refreshDeviceNotificationStatus();
    notifyListeners();
  }

  Future<void> testOrderNotification() async {
    await _notifications.requestPermission();
    await _notifications.sendTestNotification();
    await _refreshDeviceNotificationStatus();
    notifyListeners();
  }

  Future<void> refreshSettings({bool silent = false}) async {
    final storeId = selectedStore?.id;
    if (storeId == null) return;

    isSettingsLoading = true;
    settingsError = null;
    if (!silent) notifyListeners();
    try {
      storeSettings = await api.getStoreSettings(storeId);
      settingsVersion++;
      if (!silent && user != null && user!.id > 0) {
        try {
          final freshUser = await api.getUserById(user!.id);
          user = user!.copyWith(
            username: (freshUser['username'] ?? user!.username).toString(),
            firstName: freshUser['firstName']?.toString() ?? user!.firstName,
            email: (freshUser['email'] ?? user!.email).toString(),
            phoneNumber:
                freshUser['phoneNumber']?.toString() ?? user!.phoneNumber,
            language: (freshUser['language'] ?? user!.language).toString(),
          );
          await _storage.saveCachedUser(user!.toJson());
        } catch (_) {
          // Non bloquant
        }
      }
      await _refreshDeviceNotificationStatus();
    } catch (e) {
      settingsError = e.toString();
    } finally {
      isSettingsLoading = false;
      if (!silent) notifyListeners();
    }
  }

  Future<StoreSettingsModel> saveStoreSettings(StoreSettingsModel updated) async {
    final storeId = selectedStore?.id;
    if (storeId == null) {
      throw ApiException('Aucune boutique sélectionnée.');
    }
    final saved = await api.updateStoreSettings(storeId, updated);
    storeSettings = saved;
    settingsVersion++;
    notifyListeners();
    return saved;
  }

  Future<void> toggleStockZeroBehavior(bool value) async {
    final storeId = selectedStore?.id;
    if (storeId == null) return;
    await api.updateStockZeroBehavior(storeId, value);
    if (storeSettings != null) {
      storeSettings = storeSettings!.copyWith(afficherRuptureStockZero: value);
      settingsVersion++;
      notifyListeners();
    }
  }

  Future<void> _loadDeliveryCompanies({bool silent = false}) async {
    final storeId = selectedStore?.id;
    if (storeId == null) return;
    deliveryCompanies = await api.getDeliveryCompanies(storeId);
    if (!silent) notifyListeners();
  }

  Future<void> setPeriod(String period) async {
    if (selectedPeriod == period) return;
    selectedPeriod = period;
    notifyListeners();
    await refreshDashboard();
  }

  Future<void> refreshDashboard() async {
    final storeId = selectedStore?.id;
    if (storeId == null) return;
    if (orders.isNotEmpty) {
      recentOrders = orders.take(10).toList();
      return;
    }
    isDashboardLoading = true;
    notifyListeners();
    try {
      recentOrders = await api
          .getRecentOrders(storeId)
          .catchError((_) => <OrderModel>[]);
    } finally {
      isDashboardLoading = false;
      notifyListeners();
    }
  }

  Future<void> refreshOrders({bool silent = false}) async {
    final storeId = selectedStore?.id;
    if (storeId == null) return;

    isOrdersLoading = true;
    ordersError = null;
    if (!silent && orders.isEmpty) notifyListeners();
    try {
      orders = await api.getOrdersByStore(storeId);
      recentOrders = orders.take(10).toList();
      _recomputePendingCount();
      ordersVersion++;
      _lastOrdersFullSync = DateTime.now();
      unawaited(syncActiveCarrierStatusesInBackground());
    } catch (e) {
      ordersError = e.toString();
    } finally {
      isOrdersLoading = false;
      if (!silent) notifyListeners();
    }
  }

  Future<OrderModel> updateOrderStatus(
    OrderModel order,
    String newStatus, {
    String? newComment,
  }) async {
    final updated = await api.updateOrder(
      order,
      newStatus: newStatus,
      newComment: newComment,
    );
    _replaceOrderInLists(updated);
    notifyListeners();
    refreshDashboard();
    return updated;
  }

  Future<OrderModel> createQuickOrder({
    required String clientName,
    required String phone,
    required String productName,
    required int quantity,
    required double totalPrice,
    required String gouvernorat,
    required String ville,
    String? adresse,
    String? commentaire,
  }) async {
    final storeId = selectedStore?.id;
    if (storeId == null) {
      throw ApiException('Aucune boutique sélectionnée.');
    }

    final nowTunis = XfyFormatters.nowTunis();
    final localIso = XfyFormatters.formatBackendIso(nowTunis);
    final normalizedPhone = XfyFormatters.normalizeTunisianPhone(phone);

    final payload = <String, dynamic>{
      'nom': clientName.trim(),
      'phoneNumber': normalizedPhone.isNotEmpty ? normalizedPhone : phone.trim(),
      'produit': productName.trim(),
      'quantite': quantity.toString(),
      'prix': totalPrice.toStringAsFixed(2),
      'total': totalPrice,
      'gouvernorat': gouvernorat.trim(),
      'ville': ville.trim(),
      'adresse': (adresse ?? '').trim(),
      'commentaire': (commentaire ?? '').trim(),
      'emetteur': _currentEmitterName,
      'status': 'en_cours',
      'envoyerAIntigo': 'false',
      'color': '#FFFFFF',
      'timestamp': localIso,
      'dayMonth': XfyFormatters.currentDayMonth(nowTunis),
      'monthYear': XfyFormatters.currentFrenchMonthYear(nowTunis),
    };

    _pendingLocalCreateCount++;
    _recordLocalOrderSignature(
      normalizedPhone.isNotEmpty ? normalizedPhone : phone.trim(),
      totalPrice,
    );
    try {
      final created = await api.addOrder(storeId, payload);
      _localCreatedOrderIds.add(created.id);
      _orderWatcher.seedKnownOrders([created]);
      await _nativeMonitor.syncLastSeenOrderId(created.id);
      _replaceOrInsertOrder(created);
      recentOrders = [
        created,
        ...recentOrders.where((o) => o.id != created.id).take(14),
      ];
      notifyListeners();
      return created;
    } finally {
      if (_pendingLocalCreateCount > 0) _pendingLocalCreateCount--;
    }
  }

  /// Création complète d'une commande multi-produits (100 % alignée sur le tiroir Web `addOrder()`).
  Future<OrderModel> createFullOrder({
    required String clientName,
    required String phone,
    String? phone2,
    required List<({String name, int quantity, double unitPrice})> items,
    required double total,
    double? fraisLivraison,
    bool manualTotal = false,
    required String gouvernorat,
    required String ville,
    String? zone,
    String? adresse,
    String? commentaire,
    String? imageUrl,
    bool exchange = false,
    DateTime? targetDate,
  }) async {
    final storeId = selectedStore?.id;
    if (storeId == null) {
      throw ApiException('Aucune boutique sélectionnée.');
    }

    // Heure réelle d'arrivée/création en Tunisie (JAMAIS 00:00:00 depuis un filtre de jour !)
    final nowTunis = XfyFormatters.nowTunis();
    final localIso = XfyFormatters.formatBackendIso(nowTunis);
    final businessDay = targetDate ?? nowTunis;
    final normalizedPhone = XfyFormatters.normalizeTunisianPhone(phone);
    final normalizedPhone2 =
        phone2 != null ? XfyFormatters.normalizeTunisianPhone(phone2) : '';
    final resolvedImg = (imageUrl != null && imageUrl.trim().isNotEmpty)
        ? imageUrl.trim()
        : (items.isNotEmpty ? resolveCatalogProductImage(items.first.name) : null);

    final payload = <String, dynamic>{
      'nom': clientName.trim(),
      'phoneNumber': normalizedPhone.isNotEmpty ? normalizedPhone : phone.trim(),
      if (normalizedPhone2.isNotEmpty) 'phone2': normalizedPhone2,
      'produit': items.map((e) => e.name.trim()).join('; '),
      'quantite': items.map((e) => e.quantity.toString()).join('; '),
      'prix': items.map((e) => e.unitPrice.toStringAsFixed(2)).join('; '),
      'total': total,
      'manualTotal': manualTotal,
      'fraisLivraison': ?fraisLivraison,
      if (resolvedImg != null && resolvedImg.isNotEmpty) 'image': resolvedImg,
      'gouvernorat': gouvernorat.trim(),
      'ville': ville.trim(),
      if (zone != null && zone.trim().isNotEmpty) 'zone': zone.trim(),
      'adresse': (adresse ?? '').trim(),
      'commentaire': (commentaire ?? '').trim(),
      'emetteur': _currentEmitterName,
      'exchange': exchange,
      'status': 'en_cours',
      'envoyerAIntigo': 'false',
      'color': '#FFFFFF',
      'timestamp': localIso,
      'dayMonth': XfyFormatters.currentDayMonth(businessDay),
      'monthYear': XfyFormatters.currentFrenchMonthYear(businessDay),
    };

    _pendingLocalCreateCount++;
    _recordLocalOrderSignature(
      normalizedPhone.isNotEmpty ? normalizedPhone : phone.trim(),
      total,
    );
    try {
      final created = await api.addOrder(storeId, payload);
      _localCreatedOrderIds.add(created.id);
      _orderWatcher.seedKnownOrders([created]);
      await _nativeMonitor.syncLastSeenOrderId(created.id);
      _replaceOrInsertOrder(created);
      recentOrders = [
        created,
        ...recentOrders.where((o) => o.id != created.id).take(14),
      ];
      notifyListeners();
      refreshDashboard();
      return created;
    } finally {
      if (_pendingLocalCreateCount > 0) _pendingLocalCreateCount--;
    }
  }

  /// Déplace une ou plusieurs commandes vers une nouvelle date (exact Web `moveSelectedOrdersToDate()`).
  Future<int> moveOrdersToDate(
    List<OrderModel> targets,
    DateTime targetDate,
  ) async {
    if (targets.isEmpty) return 0;
    final dm = XfyFormatters.currentDayMonth(targetDate);
    final my = XfyFormatters.currentFrenchMonthYear(targetDate);
    int moved = 0;
    for (final order in targets) {
      final edited = order.copyWith(dayMonth: dm, monthYear: my);
      final saved = await api.updateOrderFields(edited);
      _replaceOrderInLists(saved.copyWith(dayMonth: dm, monthYear: my));
      moved++;
    }
    notifyListeners();
    refreshDashboard();
    return moved;
  }

  /// Applique une couleur de la palette Web à une ou plusieurs commandes (`selectColor()`).
  Future<int> applyColorToOrders(
    List<OrderModel> targets,
    String hexColor,
  ) async {
    if (targets.isEmpty) return 0;
    int updatedCount = 0;
    for (final order in targets) {
      final edited = order.copyWith(color: hexColor);
      final saved = await api.updateOrderFields(edited);
      _replaceOrderInLists(saved.copyWith(color: hexColor));
      updatedCount++;
    }
    notifyListeners();
    return updatedCount;
  }

  /// Change le statut XFY de plusieurs commandes en masse.
  Future<int> bulkUpdateOrdersStatus(
    List<OrderModel> targets,
    String newStatus,
  ) async {
    int count = 0;
    for (final order in targets) {
      if (!order.isStatusOptionAllowed(newStatus)) continue;
      final saved = await api.updateOrder(order, newStatus: newStatus);
      _replaceOrderInLists(saved);
      count++;
    }
    notifyListeners();
    refreshDashboard();
    return count;
  }

  /// Supprime plusieurs commandes sélectionnées en masse (ignore celles déjà expédiées).
  Future<int> bulkDeleteOrders(List<OrderModel> targets) async {
    int count = 0;
    for (final order in targets) {
      if (order.hasBordereau) continue;
      await api.deleteOrder(order.id);
      orders.removeWhere((o) => o.id == order.id);
      recentOrders.removeWhere((o) => o.id == order.id);
      count++;
    }
    _recomputePendingCount();
    ordersVersion++;
    notifyListeners();
    refreshDashboard();
    return count;
  }

  /// Crée une nouvelle commande d'échange dupliquée (exact Web `Marquer Échange`).
  Future<OrderModel> duplicateOrderAsExchange(OrderModel order) async {
    final created = await api.duplicateExchangeOrder(order.id);
    orders = [created, ...orders];
    recentOrders = [created, ...recentOrders.take(9)];
    _recomputePendingCount();
    ordersVersion++;
    notifyListeners();
    return created;
  }

  /// Active le flag `exchange` sur les commandes sélectionnées (`POST /commande/activate-exchange`).
  Future<int> activateExchangeOnOrders(List<OrderModel> targets) async {
    if (targets.isEmpty) return 0;
    final ids = targets.map((o) => o.id).toList();
    await api.activateExchangeForOrders(ids);
    for (final order in targets) {
      _replaceOrderInLists(order.copyWith(exchange: true));
    }
    notifyListeners();
    return ids.length;
  }

  /// Configure les détails d'échange d'une commande (`POST /commande/{id}/exchange`).
  Future<OrderModel> configureOrderExchange(
    OrderModel order, {
    String? oldBordereau,
    double? exchangePrice,
    String? exchangeComment,
  }) async {
    await api.configureExchange(
      order.id,
      oldBordereau: oldBordereau,
      exchangePrice: exchangePrice,
      exchangeComment: exchangeComment,
    );
    final updated = order.copyWith(
      exchange: true,
      oldBordereau: oldBordereau,
      exchangePrice: exchangePrice,
      exchangeComment: exchangeComment,
    );
    _replaceOrderInLists(updated);
    notifyListeners();
    return updated;
  }

  /// Désactive le statut d'échange sur une commande (`PATCH /commande/{id}/deactivate-exchange`).
  Future<OrderModel> deactivateOrderExchange(OrderModel order) async {
    await api.deactivateExchange(order.id);
    final updated = order.copyWith(exchange: false);
    _replaceOrderInLists(updated);
    notifyListeners();
    return updated;
  }

  /// Envoi groupé multi-commandes vers la société de livraison choisie (exact Web `sendSelectedOrders()`).
  Future<({
    int succeeded,
    int failed,
    List<({int orderId, bool success, String? tracking, String? error})> items,
  })> sendOrdersBatchToCarrier({
    required List<OrderModel> targets,
    required String carrier,
  }) async {
    if (targets.isEmpty) {
      return (succeeded: 0, failed: 0, items: const <({
        int orderId,
        bool success,
        String? tracking,
        String? error,
      })>[]);
    }

    final rawResults = await api.sendOrdersBatchToCarrier(
      orderIds: targets.map((o) => o.id).toList(),
      carrier: carrier,
    );

    final byId = {for (final o in targets) o.id: o};
    final items = <({
      int orderId,
      bool success,
      String? tracking,
      String? error,
    })>[];
    int succeeded = 0;
    int failed = 0;

    for (final r in rawResults) {
      final id = (r['orderId'] is num)
          ? (r['orderId'] as num).toInt()
          : int.tryParse((r['orderId'] ?? '').toString()) ?? 0;
      final ok = r['success'] != false;
      final tracking = (r['tracking'] ??
              r['barCode'] ??
              r['nid'] ??
              r['code'] ??
              '')
          .toString()
          .trim();
      final carrierStatus = (r['status'] ??
              r['status_message'] ??
              'En attente')
          .toString()
          .trim();
      final err = (r['error'] ?? r['message'])?.toString().trim();

      if (ok) {
        succeeded++;
        final orig = byId[id];
        if (orig != null) {
          _replaceOrderInLists(
            orig.copyWith(
              status: 'confirmee',
              numeroBordereau:
                  tracking.isNotEmpty ? tracking : orig.numeroBordereau,
              statutIntigo: carrierStatus.isNotEmpty
                  ? carrierStatus
                  : orig.statutIntigo,
              deliveryCompany: carrier,
              envoyerAIntigo: 'true',
            ),
          );
        }
      } else {
        failed++;
      }
      items.add((
        orderId: id,
        success: ok,
        tracking: tracking.isEmpty ? null : tracking,
        error: ok ? null : (err?.isNotEmpty == true ? err : 'Erreur envoi'),
      ));
    }

    notifyListeners();
    refreshDashboard();
    // Rafraîchissement silencieux pour synchroniser tous les champs générés côté serveur (lien Navex, etc.)
    unawaited(refreshOrders(silent: true));
    return (succeeded: succeeded, failed: failed, items: items);
  }

  /// Annule une commande (y compris chez la société de livraison Navex/First/X-Delivery/Cosmos si bordereau).
  Future<OrderModel> cancelOrderWithCarrier(OrderModel order) async {
    String? carrier = order.deliveryCompany?.trim();
    if (order.hasBordereau && (carrier == null || carrier.isEmpty)) {
      carrier = await api.getOrderDeliveryCompany(order.id);
    }

    final key = (carrier ?? '').toLowerCase().trim();
    if (order.hasBordereau &&
        (key.contains('navex') ||
            key.contains('first') ||
            key.contains('xdelivery') ||
            key.contains('x-delivery') ||
            key.contains('cosmos'))) {
      final res = await api.cancelOrderAtCarrier(
        orderId: order.id,
        carrier: carrier!,
      );
      if (res['success'] == false) {
        throw ApiException(
          (res['error'] ?? res['message'] ?? 'Échec annulation transporteur')
              .toString(),
        );
      }
      final updated = order.copyWith(
        status: 'annulee',
        statutIntigo: 'Supprimé',
      );
      _replaceOrderInLists(updated);
      notifyListeners();
      refreshDashboard();
      return updated;
    }

    return updateOrderStatus(order, 'annulee');
  }

  Future<void> deleteOrder(OrderModel order) async {
    if (order.hasBordereau) {
      throw ApiException(
        'Impossible de supprimer une commande déjà envoyée à la société de livraison.',
      );
    }
    await api.deleteOrder(order.id);
    orders.removeWhere((o) => o.id == order.id);
    recentOrders.removeWhere((o) => o.id == order.id);
    _recomputePendingCount();
    ordersVersion++;
    notifyListeners();
  }

  Future<String> sendOrderToCarrier(OrderModel order, String carrier) async {
    final res = await saveAndSendOrderToCarrier(order, carrier);
    return res.message;
  }

  /// Enregistre les champs modifiés d'une commande (`PUT /commande/orders/{id}`).
  Future<OrderModel> updateOrderDetails(OrderModel updatedOrder) async {
    if (updatedOrder.isLockedForEdit) {
      throw ApiException(
        updatedOrder.editLockReason ??
            'Cette commande ne peut plus être modifiée.',
      );
    }
    final saved = await api.updateOrderFields(updatedOrder);
    _replaceOrderInLists(saved);
    notifyListeners();
    return saved;
  }

  /// Enregistre d'abord les champs complétés puis envoie la commande à la société de livraison choisie.
  Future<({OrderModel order, String message})> saveAndSendOrderToCarrier(
    OrderModel editedOrder,
    String carrier,
  ) async {
    if (editedOrder.hasBordereau) {
      throw ApiException(
        'Cette commande existe déjà chez la société de livraison.',
      );
    }
    // 1. Sauvegarder les champs complétés en base avant l'expédition (seulement si modifiable)
    final savedOrder = editedOrder.isLockedForEdit
        ? editedOrder
        : await api.updateOrderFields(editedOrder);
    _replaceOrderInLists(savedOrder);

    // 2. Envoyer à la société de livraison
    final res = await api.sendOrderToCarrier(
      orderId: savedOrder.id,
      carrier: carrier,
    );
    if (res['success'] == false) {
      throw ApiException(
        (res['error'] ?? res['message'] ?? 'Échec envoi transporteur')
            .toString(),
      );
    }
    final tracking = (res['tracking'] ??
            res['barCode'] ??
            res['nid'] ??
            res['code'] ??
            '')
        .toString()
        .trim();
    final carrierStatus = (res['status'] ??
            res['status_message'] ??
            'En attente')
        .toString()
        .trim();

    final updated = savedOrder.copyWith(
      status: 'confirmee',
      numeroBordereau:
          tracking.isNotEmpty ? tracking : savedOrder.numeroBordereau,
      statutIntigo:
          carrierStatus.isNotEmpty ? carrierStatus : savedOrder.statutIntigo,
      deliveryCompany: carrier,
      envoyerAIntigo: 'true',
    );
    _replaceOrderInLists(updated);
    notifyListeners();
    refreshDashboard();

    final label = OrderModel.formatCarrierLabel(carrier);
    final msg = tracking.isNotEmpty
        ? 'Colis envoyé à $label ($tracking)'
        : 'Colis envoyé à $label';
    return (order: updated, message: msg);
  }

  /// Actualise en direct le statut de livraison auprès de la société de livraison.
  Future<OrderModel> refreshOrderCarrierStatus(OrderModel order) async {
    if (!order.hasBordereau) return order;
    final res = await api.fetchCarrierParcelStatus(order);
    final changed = (res.carrierStatus != null &&
            res.carrierStatus != order.statutIntigo) ||
        (res.orderStatus != null && res.orderStatus != order.status) ||
        (res.deliveryCompany != null &&
            res.deliveryCompany != order.deliveryCompany);
    if (!changed) return order;

    final updated = order.copyWith(
      statutIntigo: res.carrierStatus ?? order.statutIntigo,
      status: res.orderStatus ?? order.status,
      deliveryCompany: res.deliveryCompany ?? order.deliveryCompany,
    );
    _replaceOrderInLists(updated);
    notifyListeners();
    return updated;
  }

  /// Rafraîchissement léger et non-bloquant des statuts de livraison des commandes récentes en transit.
  /// Limité à 1 fois toutes les 3 minutes et 6 colis max pour ne jamais surcharger le serveur
  /// lorsque des centaines de vendeurs utilisent l'application simultanément.
  Future<void> syncActiveCarrierStatusesInBackground() async {
    if (_isSyncingCarrierStatuses) return;
    if (_lastCarrierSyncAt != null &&
        DateTime.now().difference(_lastCarrierSyncAt!).inMinutes < 3) {
      return;
    }
    _isSyncingCarrierStatuses = true;
    _lastCarrierSyncAt = DateTime.now();
    try {
      const finalTokens = [
        'colis livré',
        'livré',
        'colis livre',
        'livre',
        'annulé',
        'annulée',
        'annule',
        'annulee',
        'retourné',
        'retourne',
        'delivered',
        'canceled',
        'returned',
      ];
      final candidates = <OrderModel>[];
      for (final o in orders) {
        if (!o.hasBordereau) continue;
        final cur = (o.statutIntigo ?? '').toLowerCase().trim();
        if (cur.isNotEmpty && finalTokens.any((f) => cur == f)) continue;
        candidates.add(o);
        if (candidates.length >= 6) break;
      }
      if (candidates.isEmpty) return;

      bool anyUpdated = false;
      for (int i = 0; i < candidates.length; i += 2) {
        final chunk = candidates.skip(i).take(2).toList();
        await Future.wait(chunk.map((o) async {
          try {
            final res = await api.fetchCarrierParcelStatus(o);
            final changed = (res.carrierStatus != null &&
                    res.carrierStatus != o.statutIntigo) ||
                (res.orderStatus != null && res.orderStatus != o.status) ||
                (res.deliveryCompany != null &&
                    res.deliveryCompany != o.deliveryCompany);
            if (changed) {
              final updated = o.copyWith(
                statutIntigo: res.carrierStatus ?? o.statutIntigo,
                status: res.orderStatus ?? o.status,
                deliveryCompany: res.deliveryCompany ?? o.deliveryCompany,
              );
              _replaceOrderInLists(updated);
              anyUpdated = true;
            }
          } catch (_) {}
        }));
      }
      if (anyUpdated) {
        notifyListeners();
      }
    } finally {
      _isSyncingCarrierStatuses = false;
    }
  }

  static final RegExp _offerBracketRe =
      RegExp(r'\[\s*(?:offre|\+\s*cadeau)[^\]]*\]', caseSensitive: false);
  static final RegExp _multiSpaceRe = RegExp(r'\s+');
  static final RegExp _sepCleanupRe = RegExp(r'[:\-–—/|,()]+');

  static String _normCatalogText(String raw) {
    final stripped = raw.replaceAll(_offerBracketRe, ' ');
    return XfyFormatters.stripAccents(stripped)
        .replaceAll(_multiSpaceRe, ' ')
        .trim();
  }

  static bool _containsWholePhrase(String haystack, String needle) {
    if (needle.isEmpty) return false;
    final pattern = RegExp(
      '(^|[\\s(/\\-:,+])${RegExp.escape(needle)}(\$|[\\s)/\\-:,+])',
    );
    return pattern.hasMatch(haystack);
  }

  /// Correspondance tolérante sur accords français courants (ex: Noir / Noire, Blanc / Blanche, Vert / Verte).
  static bool _containsFrenchColorStem(String haystack, String needle) {
    if (needle.length < 3) return false;
    const aliases = <String, List<String>>{
      'noir': ['noire', 'noirs', 'noires'],
      'noire': ['noir', 'noirs', 'noires'],
      'blanc': ['blanche', 'blancs', 'blanches'],
      'blanche': ['blanc', 'blancs', 'blanches'],
      'bleu': ['bleue', 'bleus', 'bleues'],
      'bleue': ['bleu', 'bleus', 'bleues'],
      'vert': ['verte', 'verts', 'vertes'],
      'verte': ['vert', 'verts', 'vertes'],
      'gris': ['grise', 'grises'],
      'grise': ['gris', 'grises'],
      'violet': ['violette', 'violets', 'violettes'],
      'violette': ['violet', 'violets', 'violettes'],
      'dore': ['doree', 'dores', 'dorees'],
      'doree': ['dore', 'dores', 'dorees'],
      'rose': ['roses'],
      'rouge': ['rouges'],
      'jaune': ['jaunes'],
      'beige': ['beiges'],
      'marron': ['marrons'],
    };
    final alts = aliases[needle];
    if (alts != null) {
      for (final alt in alts) {
        if (_containsWholePhrase(haystack, alt)) return true;
      }
    }
    return false;
  }

  static List<String> _variantOptionTokens(ProductVariantModel v) {
    final opts = <String>[];
    for (final raw in [v.option1, v.option2, v.option3]) {
      final t = _normCatalogText(raw ?? '');
      if (t.isNotEmpty && t != 'null') {
        opts.add(t);
      }
    }
    if (opts.isEmpty) {
      final vn = _normCatalogText(v.variantName ?? '');
      if (vn.isNotEmpty && vn != 'null') {
        for (final part in vn.split(RegExp(r'[/,]'))) {
          final p = part.trim();
          if (p.isNotEmpty) opts.add(p);
        }
      }
    }
    return opts;
  }

  static ProductVariantModel? _matchVariantForProduct(
    ProductModel product,
    String normFull,
    String remainder,
  ) {
    if (product.variants.isEmpty) return null;

    final cleanRem = remainder
        .replaceAll(_sepCleanupRe, ' ')
        .replaceAll(_multiSpaceRe, ' ')
        .trim();

    ProductVariantModel? best;
    int bestScore = 0;

    for (final v in product.variants) {
      int score = 0;

      // 1. Correspondance exacte sur le nom complet de la variante si fourni par l'API
      final vFullName = _normCatalogText(v.productName ?? '');
      if (vFullName.isNotEmpty && vFullName == normFull) {
        score = 2000 + vFullName.length;
      }

      // 2. Correspondance exacte sur slug (ex: "couleur rose", "coleurs noir"), label ou SKU
      final vSlug = _normCatalogText(v.slug ?? '')
          .replaceAll(_sepCleanupRe, ' ')
          .replaceAll(_multiSpaceRe, ' ')
          .trim();
      final vLabel = _normCatalogText(v.label)
          .replaceAll(_sepCleanupRe, ' ')
          .replaceAll(_multiSpaceRe, ' ')
          .trim();
      final vSku = _normCatalogText(v.sku ?? '');

      if (score == 0 && cleanRem.isNotEmpty) {
        if (vSlug.isNotEmpty && cleanRem == vSlug) {
          score = 1200 + vSlug.length;
        } else if (vLabel.isNotEmpty && cleanRem == vLabel) {
          score = 1150 + vLabel.length;
        } else if (vSku.isNotEmpty &&
            (cleanRem == vSku || _containsWholePhrase(cleanRem, vSku))) {
          score = 1050 + vSku.length;
        }
      }

      // 3. Correspondance sur les options de la variante (option1 / option2 / option3 / variantName)
      if (score == 0 && cleanRem.isNotEmpty) {
        final opts = _variantOptionTokens(v);
        if (opts.isNotEmpty) {
          int exactMatches = 0;
          int fuzzyMatches = 0;
          int matchedChars = 0;
          for (final opt in opts) {
            final cleanOpt = opt
                .replaceAll(_sepCleanupRe, ' ')
                .replaceAll(_multiSpaceRe, ' ')
                .trim();
            if (cleanOpt.isEmpty) continue;
            if (_containsWholePhrase(cleanRem, cleanOpt)) {
              exactMatches++;
              matchedChars += cleanOpt.length;
            } else if (_containsFrenchColorStem(cleanRem, cleanOpt)) {
              fuzzyMatches++;
              matchedChars += cleanOpt.length;
            }
          }
          final totalMatches = exactMatches + fuzzyMatches;
          if (totalMatches == opts.length) {
            // TOUTES les options de cette variante correspondent !
            score = 600 +
                exactMatches * 120 +
                fuzzyMatches * 80 +
                matchedChars * 5;
          } else if (totalMatches > 0) {
            // Correspondance partielle (score volontairement inférieur à toute correspondance complète)
            score = 120 +
                exactMatches * 45 +
                fuzzyMatches * 25 +
                matchedChars * 2;
          }
        }
      }

      // 4. Fallback : vérifier `vSlug` ou `vLabel` comme sous-expression entière dans le reste
      if (score == 0 && cleanRem.isNotEmpty) {
        if (vSlug.length >= 3 && _containsWholePhrase(cleanRem, vSlug)) {
          score = 520 + vSlug.length * 4;
        } else if (vLabel.length >= 2 &&
            _containsWholePhrase(cleanRem, vLabel)) {
          score = 500 + vLabel.length * 4;
        }
      }

      // Bonus léger si cette variante dispose de sa propre photo distincte
      if (score > 0 && v.resolvedImageUrl != null) {
        score += 10;
      }

      if (score > bestScore) {
        bestScore = score;
        best = v;
      }
    }

    return bestScore > 0 ? best : null;
  }

  /// Résolution pure (testable unitairement) de la photo de la **variante choisie**
  /// (prioritaire) ou du produit de base depuis le catalogue.
  static CatalogImageMatch resolveCatalogImageFromProducts(
    List<ProductModel> catalog,
    String? rawProductName,
  ) {
    if (rawProductName == null || rawProductName.trim().isEmpty || catalog.isEmpty) {
      return CatalogImageMatch.empty;
    }

    final firstSegment = rawProductName.split(';').first.trim();
    final normFull = _normCatalogText(firstSegment);
    if (normFull.isEmpty) return CatalogImageMatch.empty;

    // 1. Passe rapide : correspondance exacte sur `variant.productName` ou `nom (variante)` / `nom slug`
    for (final p in catalog) {
      final pNorm = _normCatalogText(p.nom);
      if (pNorm.isEmpty) continue;
      for (final v in p.variants) {
        final vFull = _normCatalogText(v.productName ?? '');
        final vParen = _normCatalogText('${p.nom} (${v.label})');
        final vSpace = _normCatalogText('${p.nom} ${v.label}');
        final vSlugFull = (v.slug != null && v.slug!.trim().isNotEmpty)
            ? _normCatalogText('${p.nom} ${v.slug}')
            : '';
        if (normFull == vFull ||
            normFull == vParen ||
            normFull == vSpace ||
            (vSlugFull.isNotEmpty && normFull == vSlugFull)) {
          final vImg = v.resolvedImageUrl;
          final baseImg = p.resolvedImageUrl;
          return CatalogImageMatch(
            imageUrl: vImg ?? baseImg,
            isVariantMatch: vImg != null,
            productBaseImageUrl: baseImg,
            product: p,
            variant: v,
          );
        }
      }
    }

    // 2. Identifier le meilleur produit (préfixe le plus long > inclusion la plus longue)
    ProductModel? bestProduct;
    String bestPNorm = '';
    int bestProdRank = 0;

    for (final p in catalog) {
      final pNorm = _normCatalogText(p.nom);
      if (pNorm.length < 2) continue;

      int rank = 0;
      if (normFull == pNorm) {
        rank = 10000 + pNorm.length;
      } else if (normFull.startsWith('$pNorm ') ||
          normFull.startsWith('$pNorm(') ||
          normFull.startsWith('$pNorm-') ||
          normFull.startsWith('$pNorm/')) {
        rank = 5000 + pNorm.length;
      } else if (pNorm.length >= 3 && normFull.contains(pNorm)) {
        rank = 2000 + pNorm.length;
      } else if (normFull.length >= 4 && pNorm.contains(normFull)) {
        rank = 500 + normFull.length;
      }

      if (rank > bestProdRank) {
        bestProdRank = rank;
        bestProduct = p;
        bestPNorm = pNorm;
      }
    }

    if (bestProduct == null) return CatalogImageMatch.empty;

    final baseImg = bestProduct.resolvedImageUrl;

    // 3. Si le produit a des variantes et que le nom commande précise une variante, résoudre la photo de variante !
    if (bestProduct.variants.isNotEmpty && normFull != bestPNorm) {
      String remainder;
      if (normFull.startsWith(bestPNorm)) {
        remainder = normFull.substring(bestPNorm.length).trim();
      } else {
        remainder = normFull.replaceFirst(bestPNorm, ' ').trim();
      }

      final matchedVariant =
          _matchVariantForProduct(bestProduct, normFull, remainder);
      if (matchedVariant != null) {
        final vImg = matchedVariant.resolvedImageUrl;
        return CatalogImageMatch(
          imageUrl: vImg ?? baseImg,
          isVariantMatch: vImg != null,
          productBaseImageUrl: baseImg,
          product: bestProduct,
          variant: matchedVariant,
        );
      }
    }

    return CatalogImageMatch(
      imageUrl: baseImg,
      isVariantMatch: false,
      productBaseImageUrl: baseImg,
      product: bestProduct,
    );
  }

  /// Détermine si `order.captureSource` est une vraie capture client (base64 ou upload capture)
  /// plutôt qu'une photo produit/variante du catalogue (`/uploads/categories/`, `/uploads/produits/`).
  static bool isCustomerCaptureSource(OrderModel order) {
    final b64 = order.imageBase64?.trim();
    if (b64 != null && b64.isNotEmpty && b64.toLowerCase() != 'null') {
      return true;
    }
    final src = order.captureSource?.trim();
    if (src == null || src.isEmpty) return false;
    if (src.startsWith('data:image/')) return true;
    final lower = src.toLowerCase();
    if (lower.contains('/uploads/categories/') ||
        lower.contains('/uploads/produits/') ||
        lower.contains('/uploads/products/')) {
      return false;
    }
    return lower.contains('capture') || lower.contains('screenshot');
  }

  /// Résout la photo principale à afficher sur une carte commande :
  /// 1. Vraie capture client (base64 / capture) si présente
  /// 2. Photo exacte de la **variante choisie** dans le catalogue (prioritaire sur une photo produit générale !)
  /// 3. Fallback sur `order.captureSource` puis photo produit de base.
  static ({String? source, bool isCapture, CatalogImageMatch match})
      resolveOrderPreviewImageFromProducts(
    List<ProductModel> catalog,
    OrderModel order,
  ) {
    final firstItemName = order.parsedLineItems.isNotEmpty
        ? order.parsedLineItems.first.name
        : order.produit;
    final match = resolveCatalogImageFromProducts(catalog, firstItemName);

    if (isCustomerCaptureSource(order) && order.captureSource != null) {
      return (source: order.captureSource, isCapture: true, match: match);
    }

    if (match.isVariantMatch && match.imageUrl != null) {
      return (source: match.imageUrl, isCapture: false, match: match);
    }

    final fallbackCapture = order.captureSource;
    if (fallbackCapture != null && fallbackCapture.isNotEmpty) {
      return (
        source: fallbackCapture,
        isCapture: isCustomerCaptureSource(order),
        match: match,
      );
    }

    return (source: match.imageUrl, isCapture: false, match: match);
  }

  /// Résout avec cache O(1) la photo de variante ou produit pour un libellé de ligne commande.
  CatalogImageMatch resolveCatalogImageMatch(String? rawProductName) {
    if (rawProductName == null || rawProductName.trim().isEmpty) {
      return CatalogImageMatch.empty;
    }
    if (_productImageIndexVersion != productsVersion) {
      _catalogImageCache.clear();
      _productImageIndexVersion = productsVersion;
    }
    final key = rawProductName.trim();
    final cached = _catalogImageCache[key];
    if (cached != null) return cached;
    final resolved = resolveCatalogImageFromProducts(products, key);
    if (products.isNotEmpty) {
      _catalogImageCache[key] = resolved;
    }
    return resolved;
  }

  /// Résout instantanément la photo de la variante choisie (ou du produit) depuis le catalogue chargé.
  String? resolveCatalogProductImage(String? rawProductName) {
    return resolveCatalogImageMatch(rawProductName).imageUrl;
  }

  /// Résout la photo principale à afficher sur une carte de commande (variante choisie prioritaire).
  ({String? source, bool isCapture, CatalogImageMatch match})
      resolveOrderPreviewImage(OrderModel order) {
    final firstItemName = order.parsedLineItems.isNotEmpty
        ? order.parsedLineItems.first.name
        : order.produit;
    final match = resolveCatalogImageMatch(firstItemName);

    if (isCustomerCaptureSource(order) && order.captureSource != null) {
      return (source: order.captureSource, isCapture: true, match: match);
    }

    if (match.isVariantMatch && match.imageUrl != null) {
      return (source: match.imageUrl, isCapture: false, match: match);
    }

    final fallbackCapture = order.captureSource;
    if (fallbackCapture != null && fallbackCapture.isNotEmpty) {
      return (
        source: fallbackCapture,
        isCapture: isCustomerCaptureSource(order),
        match: match,
      );
    }

    return (source: match.imageUrl, isCapture: false, match: match);
  }

  /// Crée un nouveau produit sur le backend XFY puis recharge le catalogue.
  Future<void> createProduct({
    required Map<String, dynamic> productData,
    required List<String> imagePaths,
    List<String> variantCombinationImagePaths = const [],
    List<String> variantValueImagePaths = const [],
    List<String?> variantValueImageKeysDebug = const [],
    int? initialSimpleStock,
  }) async {
    final res = await api.createProduct(
      productData: productData,
      imagePaths: imagePaths,
      variantCombinationImagePaths: variantCombinationImagePaths,
      variantValueImagePaths: variantValueImagePaths,
      variantValueImageKeysDebug: variantValueImageKeysDebug,
    );
    // Si produit simple avec stock initial explicite et ID retourné, synchroniser le stock
    if (initialSimpleStock != null && initialSimpleStock >= 0 && res != null) {
      final rawId = res['id'];
      final createdId = rawId is num ? rawId.toInt() : int.tryParse('$rawId');
      if (createdId != null && createdId > 0) {
        try {
          await api.updateProductStock(createdId, initialSimpleStock);
        } catch (_) {}
      }
    }
    await refreshProducts();
  }

  Future<OrderModel> lookupScannedOrder(String code) async {
    final cleaned = code.trim();
    if (cleaned.isEmpty) {
      throw ApiException('Code QR vide.');
    }

    // 1. Chercher d'abord en local par bordereau / ID pour une réponse instantanée si déjà chargé
    final lower = cleaned.toLowerCase();
    for (final o in orders) {
      if ((o.numeroBordereau ?? '').trim().toLowerCase() == lower) {
        return o;
      }
    }

    // 2. Appel officiel XFY `GET /api/commande/getCommandeById/{idOrRef}`
    try {
      final fetched = await api.getOrderByIdOrRef(cleaned);
      _replaceOrInsertOrder(fetched);
      notifyListeners();
      return fetched;
    } catch (e) {
      // 3. Fallback local par ID numérique
      final numericId = int.tryParse(cleaned);
      if (numericId != null) {
        for (final o in orders) {
          if (o.id == numericId) return o;
        }
      }
      rethrow;
    }
  }

  Future<OrderModel> markScannedRetour(OrderModel order) async {
    if (order.hasBordereau) {
      try {
        final updated = await api.createRetourFromBordereau(order.numeroBordereau!);
        _replaceOrInsertOrder(updated);
        notifyListeners();
        refreshDashboard();
        return updated;
      } catch (_) {
        // Fallback vers la mise à jour standard du statut retournee
      }
    }
    return updateOrderStatus(order, 'retournee');
  }

  void _replaceOrInsertOrder(OrderModel updated) {
    final idx = orders.indexWhere((o) => o.id == updated.id);
    if (idx >= 0) {
      orders[idx] = updated;
    } else {
      orders = [updated, ...orders];
    }
    final rIdx = recentOrders.indexWhere((o) => o.id == updated.id);
    if (rIdx >= 0) {
      recentOrders[rIdx] = updated;
    }
    _recomputePendingCount();
    ordersVersion++;
  }

  void _replaceOrderInLists(OrderModel updated) {
    final idx = orders.indexWhere((o) => o.id == updated.id);
    if (idx >= 0) {
      orders[idx] = updated;
    }
    final rIdx = recentOrders.indexWhere((o) => o.id == updated.id);
    if (rIdx >= 0) {
      recentOrders[rIdx] = updated;
    }
    _recomputePendingCount();
    ordersVersion++;
  }

  Future<void> refreshProducts({bool silent = false}) async {
    final storeId = selectedStore?.id;
    if (storeId == null) return;

    isProductsLoading = true;
    productsError = null;
    if (!silent && products.isEmpty) notifyListeners();
    try {
      products = await api.getProductsByStore(storeId);
      productsVersion++;
    } catch (e) {
      productsError = e.toString();
    } finally {
      isProductsLoading = false;
      if (!silent) notifyListeners();
    }
  }

  Future<void> updateSimpleProductStock(
    ProductModel product,
    int newStock,
  ) async {
    await api.updateProductStock(product.id, newStock);
    final idx = products.indexWhere((p) => p.id == product.id);
    if (idx >= 0) {
      products[idx] = products[idx].copyWith(stock: newStock);
      productsVersion++;
      notifyListeners();
    }
  }

  Future<void> updateVariantProductStock(
    ProductModel product,
    ProductVariantModel variant,
    int newStock,
  ) async {
    await api.updateVariantStock(variant.id, newStock);
    final idx = products.indexWhere((p) => p.id == product.id);
    if (idx >= 0) {
      final updatedVariants = products[idx]
          .variants
          .map((v) => v.id == variant.id ? v.copyWith(stock: newStock) : v)
          .toList();
      products[idx] = products[idx].copyWith(variants: updatedVariants);
      productsVersion++;
      notifyListeners();
    }
  }

  Future<bool> updateProductVisibility(
    ProductModel product,
    bool visible,
  ) async {
    final finalVisible = await api.updateProductVisibility(product.id, visible);
    final idx = products.indexWhere((p) => p.id == product.id);
    if (idx >= 0) {
      products[idx] = products[idx].copyWith(visible: finalVisible);
      productsVersion++;
      notifyListeners();
    }
    return finalVisible;
  }

  Future<void> refreshClients() async {
    final storeId = selectedStore?.id;
    if (storeId == null) return;

    isClientsLoading = true;
    clientsError = null;
    notifyListeners();
    try {
      clients = await api.getClientsByStore(storeId);
    } catch (e) {
      clientsError = e.toString();
    } finally {
      isClientsLoading = false;
      notifyListeners();
    }
  }

  int get pendingOrdersCount => _cachedPendingCount;

  Future<void> logout() async {
    _orderWatcher.stop();
    await _nativeMonitor.stopMonitor();
    isBackgroundMonitorRunning = false;
    _incomingBannerTimer?.cancel();
    latestIncomingOrder = null;
    await _storage.clearAll();
    api.setToken(null);
    user = null;
    stores = [];
    selectedStore = null;
    orders = [];
    recentOrders = [];
    _cachedPendingCount = 0;
    ordersVersion++;
    products = [];
    productsVersion++;
    dailyBudgets = [];
    budgetsVersion++;
    _loadedBudgetPeriodKey = null;
    clients = [];
    storeSettings = null;
    settingsVersion++;
    stats = const StatsModel();
    _lastOrdersFullSync = null;
    currentTabIndex = 2;
    _bumpRoot();
    notifyListeners();
  }

  @override
  void dispose() {
    _orderWatcher.stop();
    _incomingBannerTimer?.cancel();
    appRootVersion.dispose();
    super.dispose();
  }
}
