import 'package:material_ui/material_ui.dart';

/// Style visuel par caractère pour l'éditeur WYSIWYG temps réel (sans aucune balise HTML visible).
class RichCharStyle {
  const RichCharStyle({
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.linkUrl,
  });

  static const RichCharStyle plain = RichCharStyle();

  final bool bold;
  final bool italic;
  final bool underline;
  final String? linkUrl;

  bool get isPlain => !bold && !italic && !underline && linkUrl == null;

  RichCharStyle copyWith({
    bool? bold,
    bool? italic,
    bool? underline,
    String? linkUrl,
    bool clearLink = false,
  }) {
    return RichCharStyle(
      bold: bold ?? this.bold,
      italic: italic ?? this.italic,
      underline: underline ?? this.underline,
      linkUrl: clearLink ? null : (linkUrl ?? this.linkUrl),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is RichCharStyle &&
        other.bold == bold &&
        other.italic == italic &&
        other.underline == underline &&
        other.linkUrl == linkUrl;
  }

  @override
  int get hashCode => Object.hash(bold, italic, underline, linkUrl);
}

/// Contrôleur WYSIWYG natif Android & iOS :
/// • Gras, Italique, Souligné, Majuscule (`AA`), Listes à puces / numérotées et Liens visibles
///   EN TEMPS RÉEL directement dans le champ texte — aucune balise `<b>`, `<u>`, `<i>` affichée.
/// • Exporte du HTML propre (`toHtml()`) au moment d'enregistrer le produit.
class RichDescriptionController extends TextEditingController {
  RichDescriptionController({super.text}) {
    final len = super.value.text.length;
    _lastText = super.value.text;
    _styles = List<RichCharStyle>.filled(len, RichCharStyle.plain, growable: true);
  }

  static final RegExp _numberedPrefixRe = RegExp(r'^(\d+)\.\s');

  String _lastText = '';
  late List<RichCharStyle> _styles;
  bool _internalUpdate = false;

  bool activeBold = false;
  bool activeItalic = false;
  bool activeUnderline = false;
  bool activeUppercase = false;

  RichCharStyle get _typingStyle => RichCharStyle(
        bold: activeBold,
        italic: activeItalic,
        underline: activeUnderline,
      );

  @override
  set value(TextEditingValue newValue) {
    if (_internalUpdate) {
      super.value = newValue;
      return;
    }

    var nextValue = newValue;
    final oldText = _lastText;
    final newText = newValue.text;

    if (oldText != newText) {
      // Diff exact préfixe / suffixe entre l'ancien texte et le nouveau
      int prefix = 0;
      final minLen =
          oldText.length < newText.length ? oldText.length : newText.length;
      while (prefix < minLen && oldText.codeUnitAt(prefix) == newText.codeUnitAt(prefix)) {
        prefix++;
      }

      int suffix = 0;
      while (suffix < (minLen - prefix) &&
          oldText.codeUnitAt(oldText.length - 1 - suffix) ==
              newText.codeUnitAt(newText.length - 1 - suffix)) {
        suffix++;
      }

      final deleteStart = prefix;
      final deleteEnd = oldText.length - suffix;
      final insertEnd = newText.length - suffix;
      final insertedLen = insertEnd - prefix;

      var effectiveText = newText;
      var effectiveSelection = newValue.selection;
      var effectiveComposing = newValue.composing;

      // Mode Majuscule (AA) actif : transforme les caractères saisis en MAJUSCULES en temps réel
      if (activeUppercase && insertedLen > 0) {
        final rawInserted = newText.substring(prefix, insertEnd);
        final upperInserted = rawInserted.toUpperCase();
        if (upperInserted != rawInserted) {
          effectiveText = newText.substring(0, prefix) +
              upperInserted +
              newText.substring(insertEnd);
          final delta = upperInserted.length - rawInserted.length;
          if (effectiveSelection.isValid) {
            effectiveSelection = TextSelection(
              baseOffset:
                  (effectiveSelection.baseOffset + delta).clamp(0, effectiveText.length),
              extentOffset:
                  (effectiveSelection.extentOffset + delta).clamp(0, effectiveText.length),
            );
          }
          effectiveComposing = TextRange.empty;
        }
      }

      final styleInsertLen = effectiveText.length - (oldText.length - (deleteEnd - deleteStart));
      _ensureStylesLength(oldText.length);
      if (deleteEnd > deleteStart) {
        _styles.removeRange(deleteStart, deleteEnd);
      }
      if (styleInsertLen > 0) {
        final style = _typingStyle;
        _styles.insertAll(
          deleteStart,
          List<RichCharStyle>.filled(styleInsertLen, style),
        );
      }

      // Continuation automatique des listes (• ou 1.) lors d'un appui sur Entrée
      if (insertedLen == 1 &&
          effectiveText.length > prefix &&
          effectiveText[prefix] == '\n') {
        final prevLineStart =
            prefix > 0 ? effectiveText.lastIndexOf('\n', prefix - 1) + 1 : 0;
        final prevLine = effectiveText.substring(prevLineStart, prefix);
        if (prevLine == '• ') {
          // Deuxième Entrée sur puce vide -> quitter la liste proprement
          effectiveText = effectiveText.substring(0, prevLineStart) +
              effectiveText.substring(prefix + 1);
          _styles.removeRange(prevLineStart, prefix + 1);
          effectiveSelection = TextSelection.collapsed(offset: prevLineStart);
          effectiveComposing = TextRange.empty;
        } else if (prevLine.startsWith('• ')) {
          const bullet = '• ';
          final insertAt = prefix + 1;
          effectiveText = effectiveText.substring(0, insertAt) +
              bullet +
              effectiveText.substring(insertAt);
          _styles.insertAll(
            insertAt,
            List<RichCharStyle>.filled(bullet.length, _typingStyle),
          );
          effectiveSelection =
              TextSelection.collapsed(offset: insertAt + bullet.length);
          effectiveComposing = TextRange.empty;
        } else {
          final numMatch = _numberedPrefixRe.firstMatch(prevLine);
          if (numMatch != null) {
            final fullPrefix = numMatch.group(0)!;
            if (prevLine == fullPrefix) {
              effectiveText = effectiveText.substring(0, prevLineStart) +
                  effectiveText.substring(prefix + 1);
              _styles.removeRange(prevLineStart, prefix + 1);
              effectiveSelection =
                  TextSelection.collapsed(offset: prevLineStart);
              effectiveComposing = TextRange.empty;
            } else {
              final nextNum = (int.tryParse(numMatch.group(1)!) ?? 1) + 1;
              final nextPrefix = '$nextNum. ';
              final insertAt = prefix + 1;
              effectiveText = effectiveText.substring(0, insertAt) +
                  nextPrefix +
                  effectiveText.substring(insertAt);
              _styles.insertAll(
                insertAt,
                List<RichCharStyle>.filled(nextPrefix.length, _typingStyle),
              );
              effectiveSelection =
                  TextSelection.collapsed(offset: insertAt + nextPrefix.length);
              effectiveComposing = TextRange.empty;
            }
          }
        }
      }

      _lastText = effectiveText;
      _ensureStylesLength(effectiveText.length);
      nextValue = TextEditingValue(
        text: effectiveText,
        selection: effectiveSelection,
        composing: effectiveComposing,
      );
    } else {
      // Uniquement un déplacement du curseur / de la sélection : synchroniser la barre d'outils
      _syncActiveFromSelection(newValue.selection);
    }

    _internalUpdate = true;
    super.value = nextValue;
    _internalUpdate = false;
  }

  void _ensureStylesLength(int targetLen) {
    if (_styles.length < targetLen) {
      _styles.addAll(
        List<RichCharStyle>.filled(targetLen - _styles.length, RichCharStyle.plain),
      );
    } else if (_styles.length > targetLen) {
      _styles.removeRange(targetLen, _styles.length);
    }
  }

  void _syncActiveFromSelection(TextSelection sel) {
    if (!sel.isValid || _styles.isEmpty) return;
    final start = sel.start.clamp(0, _styles.length);
    final end = sel.end.clamp(0, _styles.length);
    if (end > start) {
      bool allB = true;
      bool allI = true;
      bool allU = true;
      for (int i = start; i < end; i++) {
        final st = _styles[i];
        if (!st.bold) allB = false;
        if (!st.italic) allI = false;
        if (!st.underline) allU = false;
      }
      activeBold = allB;
      activeItalic = allI;
      activeUnderline = allU;
    } else if (start > 0) {
      final st = _styles[start - 1];
      activeBold = st.bold;
      activeItalic = st.italic;
      activeUnderline = st.underline;
    }
  }

  // ---- Actions de la barre d'outils (temps réel sans balises) ----

  void toggleBold() {
    _ensureStylesLength(text.length);
    final sel = selection;
    if (sel.isValid && sel.start >= 0 && sel.end > sel.start) {
      final start = sel.start.clamp(0, _styles.length);
      final end = sel.end.clamp(0, _styles.length);
      bool allBold = true;
      for (int i = start; i < end; i++) {
        if (!_styles[i].bold) {
          allBold = false;
          break;
        }
      }
      final next = !allBold;
      for (int i = start; i < end; i++) {
        _styles[i] = _styles[i].copyWith(bold: next);
      }
      activeBold = next;
    } else {
      activeBold = !activeBold;
    }
    notifyListeners();
  }

  void toggleItalic() {
    _ensureStylesLength(text.length);
    final sel = selection;
    if (sel.isValid && sel.start >= 0 && sel.end > sel.start) {
      final start = sel.start.clamp(0, _styles.length);
      final end = sel.end.clamp(0, _styles.length);
      bool allItalic = true;
      for (int i = start; i < end; i++) {
        if (!_styles[i].italic) {
          allItalic = false;
          break;
        }
      }
      final next = !allItalic;
      for (int i = start; i < end; i++) {
        _styles[i] = _styles[i].copyWith(italic: next);
      }
      activeItalic = next;
    } else {
      activeItalic = !activeItalic;
    }
    notifyListeners();
  }

  void toggleUnderline() {
    _ensureStylesLength(text.length);
    final sel = selection;
    if (sel.isValid && sel.start >= 0 && sel.end > sel.start) {
      final start = sel.start.clamp(0, _styles.length);
      final end = sel.end.clamp(0, _styles.length);
      bool allUnder = true;
      for (int i = start; i < end; i++) {
        if (!_styles[i].underline) {
          allUnder = false;
          break;
        }
      }
      final next = !allUnder;
      for (int i = start; i < end; i++) {
        _styles[i] = _styles[i].copyWith(underline: next);
      }
      activeUnderline = next;
    } else {
      activeUnderline = !activeUnderline;
    }
    notifyListeners();
  }

  /// Bouton `AA` (Majuscule) :
  /// • Si du texte est sélectionné -> bascule instantanément MAJUSCULES / minuscules en temps réel.
  /// • Sinon -> active/désactive la saisie en MAJUSCULES en temps réel.
  void toggleUppercase() {
    _ensureStylesLength(text.length);
    final sel = selection;
    if (sel.isValid && sel.start >= 0 && sel.end > sel.start) {
      final start = sel.start.clamp(0, text.length);
      final end = sel.end.clamp(0, text.length);
      final selected = text.substring(start, end);
      final upper = selected.toUpperCase();
      final lower = selected.toLowerCase();
      final isAlreadyUpper = selected == upper && upper != lower;
      final replacement = isAlreadyUpper ? lower : upper;

      final nextText =
          text.substring(0, start) + replacement + text.substring(end);
      // Ajuster la liste des styles si la longueur Unicode a changé (très rare)
      if (replacement.length != selected.length) {
        final fallbackStyle =
            start < _styles.length ? _styles[start] : _typingStyle;
        _styles.removeRange(start, end);
        _styles.insertAll(
          start,
          List<RichCharStyle>.filled(replacement.length, fallbackStyle),
        );
      }
      activeUppercase = !isAlreadyUpper;
      _commitDirectly(
        nextText,
        TextSelection(
          baseOffset: start,
          extentOffset: start + replacement.length,
        ),
      );
    } else {
      activeUppercase = !activeUppercase;
      notifyListeners();
    }
  }

  void toggleBulletList() => _toggleList(numbered: false);

  void toggleNumberedList() => _toggleList(numbered: true);

  void _toggleList({required bool numbered}) {
    _ensureStylesLength(text.length);
    final currentText = text;
    final sel = selection;
    final rawStart = sel.isValid && sel.start >= 0 ? sel.start : currentText.length;
    final rawEnd = sel.isValid && sel.end >= 0 ? sel.end : rawStart;

    if (currentText.isEmpty) {
      final prefix = numbered ? '1. ' : '• ';
      _styles = List<RichCharStyle>.filled(prefix.length, _typingStyle, growable: true);
      _commitDirectly(prefix, TextSelection.collapsed(offset: prefix.length));
      return;
    }

    final lineStart = rawStart > 0
        ? currentText.lastIndexOf('\n', (rawStart - 1).clamp(0, currentText.length - 1)) + 1
        : 0;
    final nextNl = currentText.indexOf('\n', rawEnd.clamp(0, currentText.length));
    final blockEnd = nextNl == -1 ? currentText.length : nextNl;

    final block = currentText.substring(lineStart, blockEnd);
    final blockStyles = _styles.sublist(lineStart, blockEnd);

    // Découper le bloc en lignes avec leurs styles
    final lines = <String>[];
    final lineStyles = <List<RichCharStyle>>[];
    int pos = 0;
    while (pos <= block.length) {
      final nl = block.indexOf('\n', pos);
      if (nl == -1) {
        lines.add(block.substring(pos));
        lineStyles.add(blockStyles.sublist(pos));
        break;
      } else {
        lines.add(block.substring(pos, nl));
        lineStyles.add(blockStyles.sublist(pos, nl));
        pos = nl + 1;
      }
    }

    final allAlreadyMatched = lines.every(
      (l) => numbered ? _numberedPrefixRe.hasMatch(l) : l.startsWith('• '),
    );

    final rebuiltBuf = StringBuffer();
    final rebuiltStyles = <RichCharStyle>[];

    for (int i = 0; i < lines.length; i++) {
      if (i > 0) {
        rebuiltBuf.write('\n');
        rebuiltStyles.add(RichCharStyle.plain);
      }
      var l = lines[i];
      var ls = List<RichCharStyle>.from(lineStyles[i]);

      // Retirer tout préfixe existant (• ou N. )
      if (l.startsWith('• ')) {
        l = l.substring(2);
        ls = ls.length >= 2 ? ls.sublist(2) : <RichCharStyle>[];
      } else {
        final m = _numberedPrefixRe.firstMatch(l);
        if (m != null) {
          final cut = m.group(0)!.length;
          l = l.substring(cut);
          ls = ls.length >= cut ? ls.sublist(cut) : <RichCharStyle>[];
        }
      }

      if (!allAlreadyMatched) {
        final pref = numbered ? '${i + 1}. ' : '• ';
        rebuiltBuf.write(pref);
        rebuiltStyles.addAll(
          List<RichCharStyle>.filled(pref.length, RichCharStyle.plain),
        );
      }
      rebuiltBuf.write(l);
      rebuiltStyles.addAll(ls);
    }

    final newBlock = rebuiltBuf.toString();
    final nextText = currentText.substring(0, lineStart) +
        newBlock +
        currentText.substring(blockEnd);

    _styles.replaceRange(lineStart, blockEnd, rebuiltStyles);
    final newCursor = lineStart + newBlock.length;
    _commitDirectly(nextText, TextSelection.collapsed(offset: newCursor));
  }

  /// Insère un lien stylé visuellement en bleu souligné (sans aucune balise `<a href>` dans le champ).
  void insertLink({required String label, required String url}) {
    _ensureStylesLength(text.length);
    final cleanLabel = label.trim().isEmpty ? url.trim() : label.trim();
    final cleanUrl = url.trim().startsWith('http://') ||
            url.trim().startsWith('https://')
        ? url.trim()
        : 'https://${url.trim()}';

    final sel = selection;
    final start =
        sel.isValid && sel.start >= 0 ? sel.start.clamp(0, text.length) : text.length;
    final end =
        sel.isValid && sel.end >= start ? sel.end.clamp(start, text.length) : start;

    final linkStyle = RichCharStyle(
      bold: activeBold,
      italic: activeItalic,
      underline: true,
      linkUrl: cleanUrl,
    );

    final nextText = text.substring(0, start) + cleanLabel + text.substring(end);
    _styles.replaceRange(
      start,
      end,
      List<RichCharStyle>.filled(cleanLabel.length, linkStyle),
    );
    _commitDirectly(
      nextText,
      TextSelection.collapsed(offset: start + cleanLabel.length),
    );
  }

  /// Supprime le formatage visuel sur la sélection (ou sur tout le texte si aucune sélection).
  void clearFormatting() {
    _ensureStylesLength(text.length);
    final sel = selection;
    if (sel.isValid && sel.start >= 0 && sel.end > sel.start) {
      final start = sel.start.clamp(0, _styles.length);
      final end = sel.end.clamp(0, _styles.length);
      for (int i = start; i < end; i++) {
        _styles[i] = RichCharStyle.plain;
      }
    } else {
      for (int i = 0; i < _styles.length; i++) {
        _styles[i] = RichCharStyle.plain;
      }
    }
    activeBold = false;
    activeItalic = false;
    activeUnderline = false;
    activeUppercase = false;
    notifyListeners();
  }

  void _commitDirectly(String nextText, TextSelection nextSelection) {
    _lastText = nextText;
    _ensureStylesLength(nextText.length);
    _internalUpdate = true;
    super.value = TextEditingValue(
      text: nextText,
      selection: nextSelection,
      composing: TextRange.empty,
    );
    _internalUpdate = false;
  }

  // ---- Rendu visuel WYSIWYG en temps réel dans TextField ----
  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final currentText = value.text;
    if (currentText.isEmpty) {
      return TextSpan(style: style, text: '');
    }
    _ensureStylesLength(currentText.length);

    final baseStyle = style ?? const TextStyle();
    final composing = withComposing &&
            value.composing.isValid &&
            !value.composing.isCollapsed
        ? value.composing
        : null;

    final children = <TextSpan>[];
    int runStart = 0;
    RichCharStyle runStyle = _styles[0];
    bool runInComposing = composing != null && 0 >= composing.start && 0 < composing.end;

    void flushRun(int end) {
      if (end <= runStart) return;
      final chunk = currentText.substring(runStart, end);
      final showUnderline =
          runStyle.underline || runStyle.linkUrl != null || runInComposing;
      children.add(
        TextSpan(
          text: chunk,
          style: baseStyle.copyWith(
            fontWeight: runStyle.bold ? FontWeight.w800 : baseStyle.fontWeight,
            fontStyle: runStyle.italic ? FontStyle.italic : baseStyle.fontStyle,
            decoration: showUnderline
                ? TextDecoration.underline
                : baseStyle.decoration,
            decorationColor: runStyle.linkUrl != null
                ? const Color(0xFF1E40AF)
                : baseStyle.decorationColor,
            color: runStyle.linkUrl != null
                ? const Color(0xFF1E40AF)
                : baseStyle.color,
          ),
        ),
      );
    }

    for (int i = 1; i < currentText.length; i++) {
      final st = _styles[i];
      final inComp = composing != null && i >= composing.start && i < composing.end;
      if (st != runStyle || inComp != runInComposing) {
        flushRun(i);
        runStart = i;
        runStyle = st;
        runInComposing = inComp;
      }
    }
    flushRun(currentText.length);

    return TextSpan(style: baseStyle, children: children);
  }

  // ---- Export HTML propre pour le backend et la boutique Web XFY ----
  String toHtml() {
    final currentText = text;
    if (currentText.trim().isEmpty) return '';
    _ensureStylesLength(currentText.length);

    final out = StringBuffer();
    String? openList; // 'ul' | 'ol' | null

    void closeList() {
      if (openList != null) {
        out.write('</$openList>');
        openList = null;
      }
    }

    int pos = 0;
    while (pos <= currentText.length) {
      final nl = currentText.indexOf('\n', pos);
      final end = nl == -1 ? currentText.length : nl;
      final lineText = currentText.substring(pos, end);
      final lineStyles = _styles.sublist(pos, end);

      if (lineText.startsWith('• ')) {
        if (openList != 'ul') {
          closeList();
          out.write('<ul>');
          openList = 'ul';
        }
        out.write('<li>');
        out.write(_renderInlineHtml(lineText.substring(2), lineStyles.sublist(2)));
        out.write('</li>');
      } else {
        final m = _numberedPrefixRe.firstMatch(lineText);
        if (m != null) {
          final cut = m.group(0)!.length;
          if (openList != 'ol') {
            closeList();
            out.write('<ol>');
            openList = 'ol';
          }
          out.write('<li>');
          out.write(
            _renderInlineHtml(lineText.substring(cut), lineStyles.sublist(cut)),
          );
          out.write('</li>');
        } else {
          closeList();
          if (lineText.trim().isEmpty) {
            out.write('<br>');
          } else {
            out.write('<p>');
            out.write(_renderInlineHtml(lineText, lineStyles));
            out.write('</p>');
          }
        }
      }

      if (nl == -1) break;
      pos = nl + 1;
    }

    closeList();
    return out.toString();
  }

  static String _escapeHtml(String s) {
    return s
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;');
  }

  static String _renderInlineHtml(String line, List<RichCharStyle> styles) {
    if (line.isEmpty) return '';
    final buf = StringBuffer();
    int runStart = 0;
    RichCharStyle runStyle = styles.isNotEmpty ? styles[0] : RichCharStyle.plain;

    void flush(int end) {
      if (end <= runStart) return;
      var html = _escapeHtml(line.substring(runStart, end));
      if (runStyle.bold) html = '<strong>$html</strong>';
      if (runStyle.italic) html = '<em>$html</em>';
      if (runStyle.underline && runStyle.linkUrl == null) html = '<u>$html</u>';
      if (runStyle.linkUrl != null) {
        final safeHref = _escapeHtml(runStyle.linkUrl!);
        html = '<a href="$safeHref" target="_blank" rel="noopener">$html</a>';
      }
      buf.write(html);
    }

    for (int i = 1; i < line.length; i++) {
      final st = i < styles.length ? styles[i] : RichCharStyle.plain;
      if (st != runStyle) {
        flush(i);
        runStart = i;
        runStyle = st;
      }
    }
    flush(line.length);
    return buf.toString();
  }
}
