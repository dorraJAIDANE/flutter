import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import '../l10n/app_l10n.dart';

/// Formateur de saisie téléphone tunisien :
/// • Nettoie automatiquement un collage avec préfixe `+216` ou `00216`
/// • N'autorise que les chiffres et limite à 8 chiffres exacts
class TunisianPhoneInputFormatter extends TextInputFormatter {
  const TunisianPhoneInputFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final normalized = XfyFormatters.normalizeTunisianPhone(newValue.text);
    final clipped =
        normalized.length > 8 ? normalized.substring(0, 8) : normalized;
    return TextEditingValue(
      text: clipped,
      selection: TextSelection.collapsed(offset: clipped.length),
    );
  }
}

class OrderStatusMeta {
  const OrderStatusMeta({
    required this.key,
    required this.label,
    required this.color,
    required this.bgColor,
    required this.icon,
  });

  final String key;
  final String label;
  final Color color;
  final Color bgColor;
  final IconData icon;
}

class XfyFormatters {
  XfyFormatters._();

  /// Les 6 statuts XFY sélectionnables — ordre, libellés et couleurs 100 % IDENTIQUES au Web (`order-list.component.ts/.scss`).
  static List<OrderStatusMeta> get selectableStatuses => [
        OrderStatusMeta(
          key: 'en_cours',
          label: AppL10n.t('status_en_cours'),
          color: const Color(0xFF92400E),
          bgColor: const Color(0xFFFEF3C7),
          icon: Icons.schedule_rounded,
        ),
        OrderStatusMeta(
          key: 'pas_de_reponse',
          label: AppL10n.t('status_pas_de_reponse'),
          color: const Color(0xFF92400E),
          bgColor: const Color(0xFFFEF3C7),
          icon: Icons.phone_missed_rounded,
        ),
        OrderStatusMeta(
          key: 'confirmee',
          label: AppL10n.t('status_confirmee'),
          color: const Color(0xFF1E40AF),
          bgColor: const Color(0xFFDBEAFE),
          icon: Icons.check_circle_outline_rounded,
        ),
        OrderStatusMeta(
          key: 'traitee',
          label: AppL10n.t('status_traitee'),
          color: const Color(0xFF233B8F),
          bgColor: const Color(0xFFE7EDFF),
          icon: Icons.inventory_2_outlined,
        ),
        OrderStatusMeta(
          key: 'encaissee',
          label: AppL10n.t('status_encaissee'),
          color: const Color(0xFF065F46),
          bgColor: const Color(0xFFD1FAE5),
          icon: Icons.verified_rounded,
        ),
        OrderStatusMeta(
          key: 'annulee',
          label: AppL10n.t('status_annulee'),
          color: const Color(0xFF991B1B),
          bgColor: const Color(0xFFFEE2E2),
          icon: Icons.cancel_outlined,
        ),
      ];

  /// Tous les statuts XFY (les 6 sélectionnables + `retournee` en lecture seule comme sur le Web).
  static List<OrderStatusMeta> get statuses => [
        ...selectableStatuses,
        OrderStatusMeta(
          key: 'retournee',
          label: AppL10n.t('status_retournee'),
          color: const Color(0xFF7F1D1D),
          bgColor: const Color(0xFFFECACA),
          icon: Icons.assignment_return_outlined,
        ),
      ];

  /// Supprime les accents français/latins pour reproduire `.normalize('NFD').replace(/[\u0300-\u036f]/g, '')` du Web.
  static String stripAccents(String input) {
    const map = <String, String>{
      'à': 'a',
      'á': 'a',
      'â': 'a',
      'ä': 'a',
      'ã': 'a',
      'å': 'a',
      'ç': 'c',
      'è': 'e',
      'é': 'e',
      'ê': 'e',
      'ë': 'e',
      'ì': 'i',
      'í': 'i',
      'î': 'i',
      'ï': 'i',
      'ñ': 'n',
      'ò': 'o',
      'ó': 'o',
      'ô': 'o',
      'ö': 'o',
      'õ': 'o',
      'ù': 'u',
      'ú': 'u',
      'û': 'u',
      'ü': 'u',
      'ý': 'y',
      'ÿ': 'y',
    };
    final lower = input.toLowerCase();
    final sb = StringBuffer();
    for (int i = 0; i < lower.length; i++) {
      final ch = lower[i];
      sb.write(map[ch] ?? ch);
    }
    return sb.toString();
  }

  /// Résolution unifiée multi-transporteurs 100 % IDENTIQUE à `getUnifiedStatus()`
  /// de `analytics.component.ts` et `statistics.component.ts` sur le Web XFY.
  static String computeUnifiedStatus({
    String? status,
    String? statutIntigo,
  }) {
    final s = stripAccents((status ?? '').trim());
    final si = stripAccents((statutIntigo ?? '').trim());
    final combined = '$s $si';

    // Statut XFY explicitement "encaissee" -> toujours comptabilisé comme livré dans les statistiques
    if (s.contains('encaiss')) {
      return 'encaissee';
    }
    if (combined.contains('annul') ||
        combined.contains('cancel') ||
        combined.contains('refus') ||
        combined.contains('rejete')) {
      return 'annulee';
    }
    if (combined.contains('retourn') ||
        combined.contains('retour') ||
        combined.contains('rnp') ||
        combined.contains('echec') ||
        combined.contains('non livre')) {
      return 'retournee';
    }
    // Important : tester "en cours de livraison" AVANT "livre" !
    if (combined.contains('en cours de livraison') ||
        combined.contains('transfert livraison') ||
        combined.contains('livraison en cours') ||
        combined.contains('en livraison') ||
        combined.contains('en cours de route')) {
      return 'traitee';
    }
    if (combined.contains('livre') ||
        combined.contains('encaiss') ||
        combined.contains('paye') ||
        combined.contains('regle') ||
        combined.contains('solde') ||
        combined.contains('recouvr')) {
      return 'encaissee';
    }
    if (combined.contains('trait') ||
        combined.contains('exped') ||
        combined.contains('transit') ||
        combined.contains('remis') ||
        combined.contains('ramass') ||
        combined.contains('dispatch')) {
      return 'traitee';
    }
    if (combined.contains('confirm') ||
        combined.contains('valide') ||
        combined.contains('accept') ||
        combined.contains('nouveau') ||
        combined.contains('nouvelle')) {
      return 'confirmee';
    }
    return 'en_cours';
  }

  static String normalizeStatus(String? raw) {
    if (raw == null || raw.trim().isEmpty) return 'en_cours';
    final s = stripAccents(raw.trim()).replaceAll(RegExp(r'[\s-]+'), '_');

    switch (s) {
      case 'en_cours':
      case 'encours':
      case 'en_attente':
        return 'en_cours';
      case 'pas_de_reponse':
      case 'pas_de_reponses':
      case 'injoignable':
        return 'pas_de_reponse';
      case 'confirmee':
      case 'confirme':
      case 'confirmed':
        return 'confirmee';
      case 'traitee':
      case 'traite':
      case 'a_emballer':
      case 'a_embale':
      case 'a_emballe':
      case 'to_pack':
        return 'traitee';
      case 'encaissee':
      case 'encaisse':
      case 'livree':
      case 'livre':
        return 'encaissee';
      case 'annulee':
      case 'annule':
      case 'cancelled':
      case 'canceled':
        return 'annulee';
      case 'retournee':
      case 'retourne':
      case 'retour':
        return 'retournee';
      default:
        return 'en_cours';
    }
  }

  static OrderStatusMeta statusMeta(String? raw) {
    final key = normalizeStatus(raw);
    return statuses.firstWhere(
      (m) => m.key == key,
      orElse: () => statuses.first,
    );
  }

  static String formatTnd(num? value) {
    final v = (value ?? 0).toDouble();
    final isWhole = v == v.truncateToDouble();
    return '${v.toStringAsFixed(isWhole ? 0 : 2)} DT';
  }

  static String formatTndRounded(num? value) {
    final v = (value ?? 0).toDouble().round();
    return '$v DT';
  }

  static final RegExp _priceCleanRe = RegExp(r'[^\d.-]');
  static final RegExp _wsRe = RegExp(r'\s+');
  static final RegExp _pureYmdRe = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');
  static final RegExp _prefixYmdRe = RegExp(r'^(\d{4})-(\d{2})-(\d{2})');
  static final RegExp _tzSuffixRe =
      RegExp(r'(?:[zZ]|[+-]\d{2}:?\d{2})$');
  static final RegExp _tunisianPhoneRe = RegExp(r'^[234579]\d{7}$');

  /// Décalage fixe de la Tunisie (`Africa/Tunis` = UTC+1 toute l'année depuis 2009).
  static const Duration tunisUtcOffset = Duration(hours: 1);

  /// Retourne l'heure murale réelle en Tunisie (`Africa/Tunis`, UTC+1),
  /// indépendamment du fuseau horaire du téléphone.
  static DateTime nowTunis([DateTime? instant]) {
    final utc = (instant ?? DateTime.now().toUtc()).toUtc();
    final t = utc.add(tunisUtcOffset);
    return DateTime(
      t.year,
      t.month,
      t.day,
      t.hour,
      t.minute,
      t.second,
      t.millisecond,
    );
  }

  /// Formate un `DateTime` au format ISO attendu par Spring Boot `LocalDateTime` (`yyyy-MM-dd'T'HH:mm:ss.SSS`).
  static String formatBackendIso(DateTime dt) {
    String p2(int n) => n.toString().padLeft(2, '0');
    String p3(int n) => n.toString().padLeft(3, '0');
    return '${dt.year.toString().padLeft(4, '0')}-${p2(dt.month)}-${p2(dt.day)}'
        'T${p2(dt.hour)}:${p2(dt.minute)}:${p2(dt.second)}.${p3(dt.millisecond)}';
  }

  static double parsePrice(dynamic raw) {
    if (raw == null) return 0;
    if (raw is num) return raw.toDouble();
    final cleaned = raw
        .toString()
        .replaceAll(',', '.')
        .replaceAll(_priceCleanRe, '');
    return double.tryParse(cleaned) ?? 0;
  }

  static String toYmd(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
  }

  /// Parse robuste 100 % aligné sur `parseDateRobust()` du Web :
  /// gère `DD/MM/YYYY`, `DD/MM/YYYY HH:mm`, `YYYY-MM-DD`, `YYYY-MM-DD HH:mm:ss`,
  /// ISO-8601 et tableaux `[YYYY, M, D]`.
  static DateTime? parseDateRobust(dynamic raw) {
    if (raw == null) return null;
    if (raw is DateTime) return raw;

    if (raw is num) {
      final v = raw.toInt();
      if (v > 100000000000) {
        return DateTime.fromMillisecondsSinceEpoch(v, isUtc: true).toLocal();
      }
      if (v > 1000000000) {
        return DateTime.fromMillisecondsSinceEpoch(v * 1000, isUtc: true)
            .toLocal();
      }
    }

    if (raw is List && raw.length >= 3) {
      final y = int.tryParse(raw[0].toString());
      final m = int.tryParse(raw[1].toString());
      final d = int.tryParse(raw[2].toString());
      if (y != null && m != null && d != null) {
        final h = raw.length >= 4 ? (int.tryParse(raw[3].toString()) ?? 0) : 0;
        final min = raw.length >= 5 ? (int.tryParse(raw[4].toString()) ?? 0) : 0;
        final sec = raw.length >= 6 ? (int.tryParse(raw[5].toString()) ?? 0) : 0;
        return DateTime(y, m, d, h, min, sec);
      }
    }

    var s = raw.toString().trim();
    if (s.isEmpty ||
        s == 'Non spécifié' ||
        s == 'Non specifie' ||
        s == 'null' ||
        s == 'undefined' ||
        s == 'N/A') {
      return null;
    }

    // 1. Format français DD/MM/YYYY ou DD/MM/YYYY HH:mm(:ss)
    if (s.contains('/')) {
      final spaceParts = s.split(_wsRe);
      if (spaceParts.isNotEmpty && spaceParts[0].contains('/')) {
        final dateParts = spaceParts[0].split('/');
        if (dateParts.length == 3) {
          final day = int.tryParse(dateParts[0]);
          final month = int.tryParse(dateParts[1]);
          final year = int.tryParse(dateParts[2]);
          if (day != null &&
              month != null &&
              year != null &&
              year >= 2000 &&
              month >= 1 &&
              month <= 12 &&
              day >= 1 &&
              day <= 31) {
            int hours = 0;
            int minutes = 0;
            if (spaceParts.length >= 2) {
              final timeParts = spaceParts[1].split(':');
              if (timeParts.length >= 2) {
                hours = int.tryParse(timeParts[0]) ?? 0;
                minutes = int.tryParse(timeParts[1]) ?? 0;
              }
            }
            return DateTime(year, month, day, hours, minutes);
          }
        }
      }
    }

    // 2. Date pure YYYY-MM-DD (locale, sans décalage UTC)
    if (s.length == 10) {
      final pureDate = _pureYmdRe.firstMatch(s);
      if (pureDate != null) {
        return DateTime(
          int.parse(pureDate.group(1)!),
          int.parse(pureDate.group(2)!),
          int.parse(pureDate.group(3)!),
        );
      }
    }

    // 3. Remplacer l'espace entre date et heure par 'T'
    if (s.contains(' ') && !s.contains('T')) {
      s = s.replaceFirst(' ', 'T');
    }

    final parsed = DateTime.tryParse(s);
    if (parsed != null) {
      return parsed.isUtc ? parsed.toLocal() : parsed;
    }

    // 4. Fallback : extraire préfixe YYYY-MM-DD
    final prefix = _prefixYmdRe.firstMatch(s);
    if (prefix != null) {
      return DateTime(
        int.parse(prefix.group(1)!),
        int.parse(prefix.group(2)!),
        int.parse(prefix.group(3)!),
      );
    }

    return null;
  }

  /// Convertit un horodatage naïf `Africa/Tunis` (UTC+1) renvoyé par le backend XFY
  /// en heure locale réelle de l'appareil (identique en Tunisie UTC+1, corrigé à l'étranger).
  static DateTime _tunisWallClockToLocal(
    int year,
    int month,
    int day,
    int hour,
    int minute, [
    int second = 0,
    int millisecond = 0,
    int microsecond = 0,
  ]) {
    return DateTime.utc(
      year,
      month,
      day,
      hour,
      minute,
      second,
      millisecond,
      microsecond,
    ).subtract(tunisUtcOffset).toLocal();
  }

  /// Parse l'heure réelle d'arrivée d'une commande (ISO avec ou sans fuseau,
  /// tableau Spring `[Y,M,D,H,m,s]`, epoch ms/s, ou format `DD/MM/YYYY HH:mm`).
  /// Indique aussi si une composante horaire (`hasTime`) était présente afin
  /// de ne jamais afficher un faux `00:00` pour une date seule.
  static ({DateTime date, bool hasTime})? parseArrivalTimestamp(dynamic raw) {
    if (raw == null) return null;
    if (raw is DateTime) {
      return (date: raw.isUtc ? raw.toLocal() : raw, hasTime: true);
    }

    if (raw is num) {
      final v = raw.toInt();
      if (v > 100000000000) {
        return (
          date: DateTime.fromMillisecondsSinceEpoch(v, isUtc: true).toLocal(),
          hasTime: true,
        );
      }
      if (v > 1000000000) {
        return (
          date: DateTime.fromMillisecondsSinceEpoch(v * 1000, isUtc: true)
              .toLocal(),
          hasTime: true,
        );
      }
      return null;
    }

    if (raw is List && raw.length >= 3) {
      final y = int.tryParse(raw[0].toString());
      final m = int.tryParse(raw[1].toString());
      final d = int.tryParse(raw[2].toString());
      if (y != null && m != null && d != null) {
        if (raw.length >= 5) {
          final h = int.tryParse(raw[3].toString()) ?? 0;
          final min = int.tryParse(raw[4].toString()) ?? 0;
          final sec =
              raw.length >= 6 ? (int.tryParse(raw[5].toString()) ?? 0) : 0;
          return (
            date: _tunisWallClockToLocal(y, m, d, h, min, sec),
            hasTime: true,
          );
        }
        return (date: DateTime(y, m, d), hasTime: false);
      }
      return null;
    }

    var s = raw.toString().trim();
    if (s.isEmpty ||
        s == 'Non spécifié' ||
        s == 'Non specifie' ||
        s == 'null' ||
        s == 'undefined' ||
        s == 'N/A') {
      return null;
    }

    // Epoch sous forme de chaîne numérique (10 ou 13 chiffres)
    final numericEpoch = int.tryParse(s);
    if (numericEpoch != null) {
      if (s.length >= 12) {
        return (
          date: DateTime.fromMillisecondsSinceEpoch(numericEpoch, isUtc: true)
              .toLocal(),
          hasTime: true,
        );
      }
      if (s.length == 10) {
        return (
          date: DateTime.fromMillisecondsSinceEpoch(
            numericEpoch * 1000,
            isUtc: true,
          ).toLocal(),
          hasTime: true,
        );
      }
    }

    // Format français DD/MM/YYYY ou DD/MM/YYYY HH:mm(:ss)
    if (s.contains('/')) {
      final spaceParts = s.split(_wsRe);
      if (spaceParts.isNotEmpty && spaceParts[0].contains('/')) {
        final dateParts = spaceParts[0].split('/');
        if (dateParts.length == 3) {
          final day = int.tryParse(dateParts[0]);
          final month = int.tryParse(dateParts[1]);
          final year = int.tryParse(dateParts[2]);
          if (day != null &&
              month != null &&
              year != null &&
              year >= 2000 &&
              month >= 1 &&
              month <= 12 &&
              day >= 1 &&
              day <= 31) {
            if (spaceParts.length >= 2 && spaceParts[1].contains(':')) {
              final timeParts = spaceParts[1].split(':');
              final hours = int.tryParse(timeParts[0]) ?? 0;
              final minutes =
                  timeParts.length >= 2 ? (int.tryParse(timeParts[1]) ?? 0) : 0;
              final seconds =
                  timeParts.length >= 3 ? (int.tryParse(timeParts[2]) ?? 0) : 0;
              return (
                date: _tunisWallClockToLocal(
                  year,
                  month,
                  day,
                  hours,
                  minutes,
                  seconds,
                ),
                hasTime: true,
              );
            }
            return (date: DateTime(year, month, day), hasTime: false);
          }
        }
      }
    }

    // Date pure YYYY-MM-DD (sans heure)
    if (s.length == 10) {
      final pureDate = _pureYmdRe.firstMatch(s);
      if (pureDate != null) {
        return (
          date: DateTime(
            int.parse(pureDate.group(1)!),
            int.parse(pureDate.group(2)!),
            int.parse(pureDate.group(3)!),
          ),
          hasTime: false,
        );
      }
    }

    if (s.contains(' ') && !s.contains('T')) {
      s = s.replaceFirst(' ', 'T');
    }

    final parsed = DateTime.tryParse(s);
    if (parsed != null) {
      final hasTime = s.contains(':');
      if (!hasTime) {
        return (
          date: DateTime(parsed.year, parsed.month, parsed.day),
          hasTime: false,
        );
      }
      final hasExplicitTz = parsed.isUtc || _tzSuffixRe.hasMatch(s);
      if (hasExplicitTz) {
        return (date: parsed.toLocal(), hasTime: true);
      }
      // Horodatage naïf `LocalDateTime` du serveur XFY (en heure de Tunisie UTC+1)
      return (
        date: _tunisWallClockToLocal(
          parsed.year,
          parsed.month,
          parsed.day,
          parsed.hour,
          parsed.minute,
          parsed.second,
          parsed.millisecond,
          parsed.microsecond,
        ),
        hasTime: true,
      );
    }

    final prefix = _prefixYmdRe.firstMatch(s);
    if (prefix != null) {
      return (
        date: DateTime(
          int.parse(prefix.group(1)!),
          int.parse(prefix.group(2)!),
          int.parse(prefix.group(3)!),
        ),
        hasTime: false,
      );
    }

    return null;
  }

  static String formatShortDate(
    String? rawIso, {
    String? createdAt,
    String? dateCommande,
    String? dayMonth,
    String? monthYear,
    DateTime? nowOverride,
  }) {
    ({DateTime date, bool hasTime})? best;
    for (final candidate in [rawIso, createdAt, dateCommande]) {
      final parsed = parseArrivalTimestamp(candidate);
      if (parsed == null) continue;
      if (parsed.hasTime) {
        best = parsed;
        break;
      }
      best ??= parsed;
    }

    if (best != null) {
      final parsed = best.date;
      final now = nowOverride ?? DateTime.now();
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

      if (!best.hasTime) {
        return dayLabel;
      }

      final hh = parsed.hour.toString().padLeft(2, '0');
      final mm = parsed.minute.toString().padLeft(2, '0');
      return '$dayLabel • $hh:$mm';
    }
    if (dayMonth != null && dayMonth.isNotEmpty) {
      return dayMonth;
    }
    return monthYear ?? '';
  }

  static String currentFrenchMonthYear([DateTime? date]) {
    final d = date ?? DateTime.now();
    const months = [
      'janvier',
      'février',
      'mars',
      'avril',
      'mai',
      'juin',
      'juillet',
      'août',
      'septembre',
      'octobre',
      'novembre',
      'décembre',
    ];
    return '${months[d.month - 1]} ${d.year}';
  }

  static String currentDayMonth([DateTime? date]) {
    final d = date ?? DateTime.now();
    return '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}';
  }

  /// Parse la date réelle d'une commande (`timestamp` robuste ou `dayMonth` + `monthYear`).
  static DateTime? parseOrderDate({
    String? timestamp,
    String? dayMonth,
    String? monthYear,
  }) {
    final robust = parseDateRobust(timestamp);
    if (robust != null) return robust;

    const monthMap = <String, int>{
      'janvier': 1,
      'fevrier': 2,
      'février': 2,
      'mars': 3,
      'avril': 4,
      'mai': 5,
      'juin': 6,
      'juillet': 7,
      'aout': 8,
      'août': 8,
      'septembre': 9,
      'octobre': 10,
      'novembre': 11,
      'decembre': 12,
      'décembre': 12,
    };

    int? year;
    int? month;
    if (monthYear != null && monthYear.trim().isNotEmpty) {
      final parts = monthYear.trim().toLowerCase().split(RegExp(r'[\s-]+'));
      for (final p in parts) {
        if (monthMap.containsKey(p)) {
          month = monthMap[p];
        } else if (p.length == 4 && int.tryParse(p) != null) {
          year = int.parse(p);
        }
      }
    }

    int day = 1;
    if (dayMonth != null && dayMonth.trim().isNotEmpty) {
      final dm = dayMonth.trim().split(RegExp(r'[-/]'));
      if (dm.isNotEmpty) {
        day = int.tryParse(dm[0]) ?? 1;
      }
      if (dm.length >= 2 && month == null) {
        month = int.tryParse(dm[1]);
      }
    }

    if (year != null && month != null && month >= 1 && month <= 12) {
      final lastDayOfMonth = DateTime(year, month + 1, 0).day;
      final clampedDay = day.clamp(1, lastDayOfMonth);
      return DateTime(year, month, clampedDay);
    }
    return null;
  }

  static String formatDayMonthShort(DateTime d) {
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';
  }

  static String cleanPhone(String? raw) {
    if (raw == null) return '';
    return raw.replaceAll(RegExp(r'[^\d+]'), '');
  }

  /// Normalise un numéro tunisien vers ses 8 chiffres locaux (retire `+216`, `00216`, espaces, tirets).
  static String normalizeTunisianPhone(String? raw) {
    var digits = (raw ?? '').replaceAll(RegExp(r'\D'), '');
    if (digits.startsWith('00216') && digits.length >= 13) {
      digits = digits.substring(5);
    } else if (digits.startsWith('216') && digits.length >= 11) {
      digits = digits.substring(3);
    }
    return digits;
  }

  /// Vérifie si un numéro est un numéro tunisien valide (exactement 8 chiffres commençant par 2, 3, 4, 5, 7 ou 9).
  static bool isValidTunisianPhone(String? raw) {
    final digits = normalizeTunisianPhone(raw);
    return _tunisianPhoneRe.hasMatch(digits);
  }

  /// Validateur de formulaire Flutter pour les numéros de téléphone tunisiens.
  static String? validateTunisianPhone(String? raw, {bool required = true}) {
    final trimmed = (raw ?? '').trim();
    if (trimmed.isEmpty) {
      return required ? 'Numéro de téléphone requis' : null;
    }
    // Refuser les lettres si l'utilisateur a collé du texte invalide
    if (RegExp(r'[a-zA-Z]').hasMatch(trimmed)) {
      return 'Chiffres uniquement';
    }
    final digits = normalizeTunisianPhone(trimmed);
    if (digits.length != 8) {
      return '8 chiffres exacts requis';
    }
    if (!_tunisianPhoneRe.hasMatch(digits)) {
      return 'Numéro tunisien invalide (2, 3, 4, 5, 7 ou 9)';
    }
    return null;
  }

  static String tunisianWhatsAppNumber(String? raw) {
    final digits = (raw ?? '').replaceAll(RegExp(r'[^\d]'), '');
    if (digits.isEmpty) return '';
    if (digits.startsWith('216')) return digits;
    if (digits.startsWith('00216')) return digits.substring(2);
    if (digits.length == 8) return '216$digits';
    return digits;
  }

  static Future<bool> launchPhoneCall(String? phone) async {
    final cleaned = cleanPhone(phone);
    if (cleaned.isEmpty) return false;
    final uri = Uri(scheme: 'tel', path: cleaned);
    return launchUrl(uri);
  }

  static Future<bool> launchWhatsApp(String? phone, {String? message}) async {
    final number = tunisianWhatsAppNumber(phone);
    if (number.isEmpty) return false;
    final encoded = message != null ? Uri.encodeComponent(message) : null;
    final url = encoded != null
        ? 'https://wa.me/$number?text=$encoded'
        : 'https://wa.me/$number';
    return launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  static Future<bool> launchExternalWeb(String url) async {
    final normalized =
        url.startsWith('http://') || url.startsWith('https://') ? url : 'https://$url';
    return launchUrl(Uri.parse(normalized), mode: LaunchMode.externalApplication);
  }
}
