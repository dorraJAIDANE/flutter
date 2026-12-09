import 'dart:convert';
import 'dart:math' as math;
import '../../core/constants/api_constants.dart';

/// Offre de pack / quantité configurée sur un produit XFY (`ProductBundleOffer`).
class ProductBundleOfferModel {
  const ProductBundleOfferModel({
    this.id,
    this.title,
    this.subtitle,
    required this.quantity,
    required this.offerType,
    this.discountValue = 0,
    this.freeQuantity = 0,
    this.giftProductId,
    this.giftName,
    this.giftImageUrl,
    this.freeShipping = false,
    this.badgeText,
    this.badgeColor,
    this.isDefault = false,
  });

  final String? id;
  final String? title;
  final String? subtitle;
  final int quantity;
  final String offerType;
  final double discountValue;
  final int freeQuantity;
  final int? giftProductId;
  final String? giftName;
  final String? giftImageUrl;
  final bool freeShipping;
  final String? badgeText;
  final String? badgeColor;
  final bool isDefault;

  String get normalizedOfferType => offerType.trim().toUpperCase();

  /// Nombre total d'unités reçues par le client pour cette offre.
  /// Important : en base XFY, `freeQuantity` vaut souvent 1 par défaut même pour
  /// `FIXED_DISCOUNT` / `FIXED_PRICE` / `NO_DISCOUNT` — on ne l'additionne QUE pour `FREE_UNITS`.
  int get totalUnits {
    final baseQty = quantity > 0 ? quantity : 1;
    if (normalizedOfferType == 'FREE_UNITS') {
      final freeQ = freeQuantity > 0 ? freeQuantity : 1;
      return baseQty + freeQ;
    }
    return baseQty;
  }

  /// Sous-total final du pack pour un prix unitaire standard donné.
  double calculateFinalSubtotal(double baseUnitPrice) {
    final safeBase = baseUnitPrice > 0 ? baseUnitPrice : 0.0;
    final baseQty = quantity > 0 ? quantity : 1;
    final standardPaid = safeBase * baseQty;
    double result;
    switch (normalizedOfferType) {
      case 'PERCENTAGE_DISCOUNT':
        final pct = discountValue.clamp(0.0, 100.0);
        result = math.max(0.0, standardPaid * (1.0 - pct / 100.0));
        break;
      case 'FIXED_DISCOUNT':
        result = math.max(0.0, standardPaid - math.max(0.0, discountValue));
        break;
      case 'FIXED_PRICE':
        result = discountValue > 0 ? discountValue : standardPaid;
        break;
      case 'FREE_UNITS':
        result = standardPaid;
        break;
      case 'FREE_GIFT':
        if (discountValue > 0) {
          final pct = discountValue.clamp(0.0, 100.0);
          result = math.max(0.0, standardPaid * (1.0 - pct / 100.0));
        } else {
          result = standardPaid;
        }
        break;
      case 'NO_DISCOUNT':
      default:
        result = standardPaid;
        break;
    }
    return (result * 100).roundToDouble() / 100.0;
  }

  /// Prix unitaire effectif par pièce reçue dans le pack.
  double calculateEffectiveUnitPrice(double baseUnitPrice) {
    final units = totalUnits;
    if (units <= 0) return baseUnitPrice;
    return ((calculateFinalSubtotal(baseUnitPrice) / units) * 100)
            .roundToDouble() /
        100.0;
  }

  /// Économie réalisée par rapport au tarif unitaire normal.
  double calculateSavings(double baseUnitPrice) {
    final regular = (baseUnitPrice > 0 ? baseUnitPrice : 0.0) * totalUnits;
    final finalSub = calculateFinalSubtotal(baseUnitPrice);
    return math.max(0.0, ((regular - finalSub) * 100).roundToDouble() / 100.0);
  }

  /// Vrai si cette offre apporte un avantage réel (remise, unités offertes, cadeau ou livraison gratuite).
  bool isPromotionalOffer(double baseUnitPrice) {
    if (freeShipping) return true;
    if (normalizedOfferType == 'FREE_GIFT' ||
        normalizedOfferType == 'FREE_UNITS') {
      return true;
    }
    return calculateSavings(baseUnitPrice) > 0.009;
  }

  String get displayTitle {
    final t = title?.trim();
    if (t != null && t.isNotEmpty && t.toLowerCase() != 'null') {
      return t;
    }
    return '$totalUnits pcs';
  }

  static double _parseDouble(dynamic v) {
    if (v == null || v is bool) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString().replaceAll(',', '.')) ?? 0;
  }

  static int _parseInt(dynamic v, {int fallback = 0}) {
    if (v == null || v is bool) return fallback;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString().trim()) ?? fallback;
  }

  static int? _parseNullableInt(dynamic v) {
    if (v == null || v is bool) return null;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString().trim());
  }

  factory ProductBundleOfferModel.fromJson(Map<String, dynamic> json) {
    return ProductBundleOfferModel(
      id: json['id']?.toString(),
      title: json['title']?.toString(),
      subtitle: json['subtitle']?.toString(),
      quantity: _parseInt(json['quantity'], fallback: 1),
      offerType: (json['offerType'] ?? json['offer_type'] ?? 'NO_DISCOUNT')
          .toString(),
      discountValue: _parseDouble(json['discountValue'] ?? json['discount_value']),
      freeQuantity: _parseInt(json['freeQuantity'] ?? json['free_quantity']),
      giftProductId:
          _parseNullableInt(json['giftProductId'] ?? json['gift_product_id']),
      giftName: (json['giftName'] ?? json['gift_name'])?.toString(),
      giftImageUrl: (json['giftImageUrl'] ?? json['gift_image_url'])?.toString(),
      freeShipping:
          json['freeShipping'] == true || json['free_shipping'] == true,
      badgeText: (json['badgeText'] ?? json['badge_text'])?.toString(),
      badgeColor: (json['badgeColor'] ?? json['badge_color'])?.toString(),
      isDefault: json['isDefault'] == true || json['is_default'] == true,
    );
  }
}

class ProductVariantModel {
  const ProductVariantModel({
    required this.id,
    required this.price,
    required this.stock,
    this.variantName,
    this.productName,
    this.slug,
    this.sku,
    this.option1,
    this.option2,
    this.option3,
    this.imageUrl,
    this.hasOwnVariantImage = false,
    this.produitId,
    this.afficherRuptureStockZero = false,
  });

  /// ID brut renvoyé par le backend (`ProduitVariantDTO.id` est un `String`, ex: `"42"` ou `"prod-15"`).
  final String id;
  final double price;
  final int stock;
  final String? variantName;
  final String? productName;
  final String? slug;
  final String? sku;
  final String? option1;
  final String? option2;
  final String? option3;
  final String? imageUrl;
  final bool hasOwnVariantImage;
  final int? produitId;
  final bool afficherRuptureStockZero;

  bool get isSimpleProductRow => id.startsWith('prod-');

  String get label {
    if (variantName != null &&
        variantName!.trim().isNotEmpty &&
        variantName!.trim().toLowerCase() != 'null') {
      return variantName!.trim();
    }
    final opts = [option1, option2, option3]
        .where((e) => e != null && e.trim().isNotEmpty && e.trim() != 'null')
        .map((e) => e!.trim())
        .toList();
    return opts.isEmpty ? 'Variante #$id' : opts.join(' / ');
  }

  String? get resolvedImageUrl => ApiConstants.resolveImageUrl(imageUrl);

  ProductVariantModel copyWith({
    int? stock,
    String? variantName,
    String? productName,
    String? slug,
    String? sku,
    String? option1,
    String? option2,
    String? option3,
    String? imageUrl,
    bool? hasOwnVariantImage,
  }) =>
      ProductVariantModel(
        id: id,
        price: price,
        stock: stock ?? this.stock,
        variantName: variantName ?? this.variantName,
        productName: productName ?? this.productName,
        slug: slug ?? this.slug,
        sku: sku ?? this.sku,
        option1: option1 ?? this.option1,
        option2: option2 ?? this.option2,
        option3: option3 ?? this.option3,
        imageUrl: imageUrl ?? this.imageUrl,
        hasOwnVariantImage: hasOwnVariantImage ?? this.hasOwnVariantImage,
        produitId: produitId,
        afficherRuptureStockZero: afficherRuptureStockZero,
      );

  static double _parseDouble(dynamic v) {
    if (v == null || v is bool) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString().replaceAll(',', '.')) ?? 0;
  }

  static int? _parseNullableInt(dynamic v) {
    if (v == null || v is bool) return null;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString().trim());
  }

  factory ProductVariantModel.fromJson(Map<String, dynamic> json) {
    final stockVal = _parseNullableInt(json['inStock']) ??
        _parseNullableInt(json['in_stock']) ??
        _parseNullableInt(json['available']) ??
        _parseNullableInt(json['stock']) ??
        0;

    final ownImgRaw = json['imageUrl']?.toString().trim();
    final hasOwn = ownImgRaw != null &&
        ownImgRaw.isNotEmpty &&
        ownImgRaw.toLowerCase() != 'null';
    final fallbackImgRaw =
        (json['productImage'] ?? json['product_image'])?.toString().trim();
    final img = hasOwn
        ? ownImgRaw
        : (fallbackImgRaw != null &&
                fallbackImgRaw.isNotEmpty &&
                fallbackImgRaw.toLowerCase() != 'null'
            ? fallbackImgRaw
            : null);

    return ProductVariantModel(
      id: (json['id'] ?? '').toString(),
      price: _parseDouble(json['price']),
      stock: stockVal,
      variantName: (json['variantName'] ?? json['variant_name'])?.toString(),
      productName: (json['productName'] ?? json['product_name'])?.toString(),
      slug: json['slug']?.toString(),
      sku: json['sku']?.toString(),
      option1: json['option1']?.toString(),
      option2: json['option2']?.toString(),
      option3: json['option3']?.toString(),
      imageUrl: img,
      hasOwnVariantImage: hasOwn,
      produitId: _parseNullableInt(json['produitId'] ?? json['produit_id']),
      afficherRuptureStockZero: json['afficherRuptureStockZero'] == true ||
          json['afficher_rupture_stock_zero'] == true,
    );
  }
}

class ProductModel {
  const ProductModel({
    required this.id,
    required this.nom,
    required this.price,
    this.compareAtPrice,
    this.sku,
    this.slug,
    this.description,
    this.stock,
    this.imageUrl,
    this.livraisonGratuite = false,
    this.visible = true,
    this.salesCount = 0,
    this.purchasePrice = 0,
    this.packagingCost = 0,
    this.metaAdsCost = 0,
    this.otherCosts = 0,
    this.variants = const [],
    this.bundlesEnabled = false,
    this.bundles = const [],
  });

  final int id;
  final String nom;
  final double price;
  final double? compareAtPrice;
  final String? sku;
  final String? slug;
  final String? description;
  final int? stock;
  final String? imageUrl;
  final bool livraisonGratuite;
  final bool visible;
  final int salesCount;
  final double purchasePrice;
  final double packagingCost;
  final double metaAdsCost;
  final double otherCosts;
  final List<ProductVariantModel> variants;
  final bool bundlesEnabled;
  final List<ProductBundleOfferModel> bundles;

  bool get hasActiveBundles => bundlesEnabled && bundles.isNotEmpty;

  /// Offres triées par quantité totale croissante.
  List<ProductBundleOfferModel> get sortedBundles {
    if (!hasActiveBundles) return const [];
    final list = List<ProductBundleOfferModel>.from(bundles);
    list.sort((a, b) => a.totalUnits.compareTo(b.totalUnits));
    return list;
  }

  /// Offres promotionnelles utiles à proposer en raccourci (exclut un palier 1 pièce sans avantage).
  List<ProductBundleOfferModel> promotionalBundles(double baseUnitPrice) {
    final base = baseUnitPrice > 0 ? baseUnitPrice : price;
    return sortedBundles
        .where((b) => b.totalUnits > 1 || b.isPromotionalOffer(base))
        .toList();
  }

  /// Retourne l'offre correspondant exactement à la quantité totale demandée.
  ProductBundleOfferModel? findBundleForQuantity(int qty) {
    if (!hasActiveBundles || qty <= 0) return null;
    for (final b in bundles) {
      if (b.totalUnits == qty) return b;
    }
    return null;
  }

  /// Coût unitaire utilisé dans Analytics Web (`analytics.component.ts:1043`).
  double get analyticsUnitCost =>
      purchasePrice + packagingCost + metaAdsCost + otherCosts;

  String? get resolvedImageUrl => ApiConstants.resolveImageUrl(imageUrl);

  int get totalStock {
    if (variants.isNotEmpty) {
      return variants.fold<int>(0, (sum, v) => sum + v.stock);
    }
    return stock ?? 0;
  }

  bool get isOutOfStock => totalStock <= 0;
  bool get isLowStock => totalStock > 0 && totalStock <= 5;

  ProductModel copyWith({
    int? stock,
    String? imageUrl,
    bool? visible,
    List<ProductVariantModel>? variants,
    bool? bundlesEnabled,
    List<ProductBundleOfferModel>? bundles,
  }) =>
      ProductModel(
        id: id,
        nom: nom,
        price: price,
        compareAtPrice: compareAtPrice,
        sku: sku,
        slug: slug,
        description: description,
        stock: stock ?? this.stock,
        imageUrl: imageUrl ?? this.imageUrl,
        livraisonGratuite: livraisonGratuite,
        visible: visible ?? this.visible,
        salesCount: salesCount,
        purchasePrice: purchasePrice,
        packagingCost: packagingCost,
        metaAdsCost: metaAdsCost,
        otherCosts: otherCosts,
        variants: variants ?? this.variants,
        bundlesEnabled: bundlesEnabled ?? this.bundlesEnabled,
        bundles: bundles ?? this.bundles,
      );

  static double _parseDouble(dynamic v) {
    if (v == null || v is bool) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString().replaceAll(',', '.')) ?? 0;
  }

  static double? _parseNullableDouble(dynamic v) {
    if (v == null || v is bool) return null;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString().replaceAll(',', '.'));
  }

  static int? _parseNullableInt(dynamic v) {
    if (v == null || v is bool) return null;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString().trim());
  }

  factory ProductModel.fromJson(Map<String, dynamic> json) {
    String? thumb = json['imageUrl']?.toString();
    if ((thumb == null || thumb.trim().isEmpty || thumb == 'null') &&
        json['images'] is List) {
      final imgs = json['images'] as List;
      for (final item in imgs) {
        if (item is String && item.trim().isNotEmpty && item != 'null') {
          thumb = item.trim();
          break;
        }
        if (item is Map) {
          final url = (item['imageUrl'] ?? item['url'])?.toString();
          if (url != null && url.trim().isNotEmpty && url != 'null') {
            thumb = url.trim();
            break;
          }
        }
      }
    }

    final rawVariants = json['variants'];
    final variants = <ProductVariantModel>[];
    if (rawVariants is List) {
      for (final item in rawVariants) {
        if (item is Map) {
          variants.add(
            ProductVariantModel.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }

    // Fallback image depuis la première variante si le produit n'a pas d'image directe
    if ((thumb == null || thumb.trim().isEmpty || thumb == 'null') &&
        variants.isNotEmpty) {
      for (final v in variants) {
        if (v.imageUrl != null && v.imageUrl!.trim().isNotEmpty) {
          thumb = v.imageUrl;
          break;
        }
      }
    }

    final rawBundles = json['bundles'] ?? json['bundlesConfig'] ?? json['bundles_config'];
    final bundles = <ProductBundleOfferModel>[];
    if (rawBundles is List) {
      for (final item in rawBundles) {
        if (item is Map) {
          bundles.add(
            ProductBundleOfferModel.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    } else if (rawBundles is String && rawBundles.trim().startsWith('[')) {
      try {
        final decoded = jsonDecode(rawBundles);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              bundles.add(
                ProductBundleOfferModel.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              );
            }
          }
        }
      } catch (_) {}
    }

    return ProductModel(
      id: _parseNullableInt(json['id']) ?? 0,
      nom: (json['nom'] ?? json['productName'] ?? 'Produit').toString(),
      price: _parseDouble(json['price']),
      compareAtPrice: _parseNullableDouble(json['compareAtPrice']),
      sku: json['sku']?.toString(),
      slug: json['slug']?.toString(),
      description: json['description']?.toString(),
      stock: _parseNullableInt(json['stock'] ?? json['inStock'] ?? json['available']),
      imageUrl: thumb,
      livraisonGratuite: json['livraisonGratuite'] == true,
      visible: json['visible'] != false,
      salesCount: _parseNullableInt(json['salesCount']) ?? 0,
      purchasePrice: _parseDouble(json['purchasePrice']),
      packagingCost: _parseDouble(json['packagingCost']),
      metaAdsCost: _parseDouble(json['metaAdsCost']),
      otherCosts: _parseDouble(json['otherCosts']),
      variants: variants,
      bundlesEnabled:
          json['bundlesEnabled'] == true || json['bundles_enabled'] == true,
      bundles: bundles,
    );
  }
}
