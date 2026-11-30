import 'dart:math' as math;
import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

/// Un pago leído de una notificación o de una captura.
class ParsedPayment {
  const ParsedPayment({
    required this.amount,
    required this.peer,
    required this.provider,
    required this.isIncome,
    this.currency = 'PEN',
  });

  final double amount;

  /// Comercio (gastos) o persona/empresa (ingresos).
  final String peer;

  /// `yape`, `plin`, `googlePay` o `tarjeta` (consumo que avisa un banco).
  final String provider;
  final bool isIncome;

  /// `PEN` (soles) o `USD` (dólares). [amount] está en esta moneda.
  final String currency;

  String get type => isIncome ? 'ingreso' : 'gasto';

  @override
  String toString() => 'ParsedPayment($type, $amount $currency, $peer, $provider)';
}

/// Un texto leído de una captura y dónde está, en fracciones de la imagen (x desde la
/// izquierda, y desde abajo), como lo da el lector del iPhone (Vision). En Android, ML Kit da
/// píxeles desde arriba y se convierten antes de llegar aquí.
class ReceiptBox {
  const ReceiptBox({
    required this.text,
    required this.minX,
    required this.maxX,
    required this.midY,
    required this.height,
  });

  factory ReceiptBox.fromJson(Map<String, dynamic> j) => ReceiptBox(
        text: j['text'] as String,
        minX: (j['minX'] as num).toDouble(),
        maxX: (j['maxX'] as num).toDouble(),
        midY: (j['midY'] as num).toDouble(),
        height: (j['height'] as num).toDouble(),
      );

  final String text;
  final double minX;
  final double maxX;
  final double midY;
  final double height;

  ReceiptBox withText(String t) => ReceiptBox(text: t, minX: minX, maxX: maxX, midY: midY, height: height);
}

/// Las constancias son una tabla de dos columnas («Contacto» a la izquierda y el nombre a la
/// derecha) y el lector entrega cada texto suelto: aquí se rearman las filas. Es la misma
/// lógica que la extensión para compartir del iPhone (`ios/ShareExtension/PaymentReader.swift`).
abstract final class ReceiptLayout {
  /// Filas de arriba hacia abajo y, en cada una, los textos de izquierda a derecha. Dos textos
  /// van en la misma fila si sus centros están a menos de media línea de altura.
  static List<List<ReceiptBox>> rows(List<ReceiptBox> boxes) {
    final sorted = boxes.map(withSolesSymbol).toList()..sort((a, b) => b.midY.compareTo(a.midY));
    final rows = <List<ReceiptBox>>[];
    for (final box in sorted) {
      final first = rows.isEmpty ? null : rows.last.first;
      if (first != null && (first.midY - box.midY).abs() < math.min(first.height, box.height) / 2) {
        rows.last.add(box);
      } else {
        rows.add([box]);
      }
    }
    return [for (final r in rows) [...r]..sort((a, b) => a.minX.compareTo(b.minX))];
  }

  /// En la constancia de Yape el «S/» va pequeño junto a un monto enorme y el lector lo ve
  /// «SI», «S|» o «$/» («SI 30», «$/ 569»). Al inicio de un texto y antes de una cifra, es el
  /// símbolo del sol. Un «$» solo no se toca: puede ser un monto en dólares.
  static ReceiptBox withSolesSymbol(ReceiptBox box) => box.withText(box.text.replaceFirstMapped(
        RegExp(r'^(\s*)(?:S\s?[I|l!]|\$\s?/)(?=\s*(?:\d|$))'),
        (m) => '${m.group(1)}S/',
      ));

  static List<String> lines(List<List<ReceiptBox>> rows) =>
      [for (final r in rows) r.map((b) => b.text).join(' ')];

  /// Etiqueta y valor de cada fila. El valor sigue en las filas de abajo que solo tienen texto
  /// a la derecha de la etiqueta (un nombre largo partido en dos).
  static List<(String, String)> fields(List<List<ReceiptBox>> rows) {
    final fields = <(String, String)>[];
    double? labelEdge;
    for (final row in rows) {
      if (row.length >= 2) {
        fields.add((row.first.text, row.skip(1).map((b) => b.text).join(' ')));
        labelEdge = row.first.maxX;
      } else if (labelEdge != null && row.isNotEmpty && row.first.minX > labelEdge && fields.isNotEmpty) {
        final last = fields.removeLast();
        fields.add((last.$1, '${last.$2} ${row.first.text}'));
      } else {
        labelEdge = null;
      }
    }
    return fields;
  }
}

/// Lector de pagos. Las reglas viven en `assets/reader_rules.json`, el mismo
/// archivo que lee el código nativo de Android, para que ambos lados reconozcan
/// lo mismo.
class PaymentReader {
  PaymentReader._(this._rules)
      : _amount =
            RegExp(_rules['amount'] as String, caseSensitive: false, unicode: true),
        _usdAmount = _rules['usdAmount'] == null
            ? null
            : RegExp(_rules['usdAmount'] as String, caseSensitive: false, unicode: true),
        _income = _compileAll(_rules['income']),
        _expense = _compileAll(_rules['expense']),
        _ignore = _compileAll(_rules['ignore'] ?? const []),
        _ownTransfer = _compileAll(_rules['ownTransfer'] ?? const []);

  factory PaymentReader.fromJson(String json) =>
      PaymentReader._(jsonDecode(json) as Map<String, dynamic>);

  static Future<PaymentReader> fromAsset([
    String path = 'assets/reader_rules.json',
  ]) async =>
      PaymentReader.fromJson(await rootBundle.loadString(path));

  final Map<String, dynamic> _rules;
  final RegExp _amount;

  /// Monto en dólares; solo se usa si el texto no trae uno en soles.
  final RegExp? _usdAmount;
  final List<RegExp> _income;
  final List<RegExp> _expense;

  /// Avisos con monto que no son un pago hecho (compra rechazada, código para
  /// confirmar una compra, recordatorio de un pago por vencer).
  final List<RegExp> _ignore;
  final List<RegExp> _ownTransfer;

  /// Si el texto dice que el dinero fue a otra cuenta del mismo usuario («Yapeaste S/ 100 a
  /// tu cuenta BCP»). Esas transferencias no son gastos ni ingresos de verdad.
  bool isOwnTransfer(String text) => _ownTransfer.any((r) => r.hasMatch(text));

  /// A qué billetera o banco llegó el dinero, si la constancia lo dice («Destino Plin» de Yape,
  /// «Entidad de destino Dale» del BBVA); `null` si no.
  String? destination(String text) {
    final pattern = _rules['destination'] as String?;
    if (pattern == null) return null;
    final value = RegExp(pattern, caseSensitive: false, unicode: true)
        .firstMatch(text)
        ?.group(1)
        ?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  static List<RegExp> _compileAll(dynamic list) => (list as List)
      .map((p) => RegExp(p as String, caseSensitive: false, unicode: true))
      .toList();

  /// `null` si el texto no es un pago reconocible (no se inventa un gasto).
  ///
  /// [app] es el paquete de Android que publicó la notificación: da la fuente
  /// cuando el texto no la nombra (un yape con código de seguridad no dice
  /// «Yape» y Google Wallet nunca lo dice).
  ParsedPayment? parse(String text, {String? app}) {
    if (_ignore.any((r) => r.hasMatch(text))) return null;
    final provider = _provider(text) ?? _providerByApp(app);
    if (provider == null) return null;

    var currency = 'PEN';
    var match = _amount.firstMatch(text);
    if (match == null) {
      match = _usdAmount?.firstMatch(text);
      currency = 'USD';
    }
    if (match == null) return null;
    final amount = _parseAmount(match.group(1)!);
    if (amount == null || amount <= 0) return null;

    final isIncome = _direction(text, provider);
    if (isIncome == null) return null;

    final peer = _peer(text, match, isIncome: isIncome);
    return ParsedPayment(
      amount: amount,
      peer: peer.isEmpty ? (_rules['unknownPeer'] as String) : peer,
      provider: provider,
      isIncome: isIncome,
      currency: currency,
    );
  }

  String get _unknownPeer => _rules['unknownPeer'] as String;

  /// Lee una captura compartida sabiendo dónde está cada texto. Además de [parseLines], toma
  /// el nombre de la tabla («Contacto» → «Ana Pérez») o el que va debajo del monto y, si no
  /// reconoce la app pero ve un monto, lo devuelve igual (`provider` «otro») para que el
  /// formulario llegue relleno: el usuario lo revisa antes de guardar.
  ParsedPayment? parseReceipt(List<ReceiptBox> boxes) {
    final rows = ReceiptLayout.rows(boxes);
    final lines = ReceiptLayout.lines(rows);
    final base = parseLines(lines) ?? _unnamedReceipt(lines.join(' '));
    if (base == null) return null;
    // El nombre de la tabla manda; si no hay, el que va debajo del monto. Lo que está encima
    // (la hora del teléfono, el dibujo del billete de Yape) no cuenta.
    final peer = _labeledPeer(ReceiptLayout.fields(rows)) ?? _peerBelowAmount(lines);
    if (peer == null) return base;
    return ParsedPayment(
        amount: base.amount, peer: peer, provider: base.provider, isIncome: base.isIncome, currency: base.currency);
  }

  /// Lee el texto de una captura línea por línea. En la constancia de Yape o Plin el comercio
  /// suele ir en la línea que sigue al monto.
  ParsedPayment? parseLines(List<String> lines) {
    final base = parse(lines.join(' '));
    if (base == null) return null;
    final labeled = _labeledPeer(fieldsFromLines(lines));
    if (labeled != null) {
      return ParsedPayment(
          amount: base.amount, peer: labeled, provider: base.provider, isIncome: base.isIncome, currency: base.currency);
    }
    if (base.peer != _unknownPeer) return base;
    for (var i = 0; i < lines.length; i++) {
      if (!_amount.hasMatch(lines[i])) continue;
      // «A ****534» (Interbank) no es un nombre: sin la «A» no le queda ninguna letra.
      for (final next in lines.skip(i + 1)) {
        if (_isPeerLine(next) && _clean(next).isNotEmpty) {
          return ParsedPayment(
              amount: base.amount,
              peer: next.trim(),
              provider: base.provider,
              isIncome: base.isIncome,
              currency: base.currency);
        }
      }
    }
    return base;
  }

  /// Etiqueta y valor en un texto sin posiciones: «Etiqueta: valor», «Etiqueta⇥valor» o la
  /// etiqueta sola en una línea y el valor en la siguiente.
  static List<(String, String)> fieldsFromLines(List<String> lines) {
    final fields = <(String, String)>[];
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      final sep = line.indexOf(RegExp('[:\t]'));
      if (sep >= 0) {
        final value = line.substring(sep + 1).trim();
        if (value.isNotEmpty) fields.add((line.substring(0, sep), value));
      } else if (i + 1 < lines.length) {
        fields.add((line, lines[i + 1].trim()));
      }
    }
    return fields;
  }

  /// En una constancia el monto va solo en su línea y el nombre justo debajo («S/ 569» y
  /// «Vana»). `null` si el monto no va solo o lo que sigue no parece un nombre.
  String? _peerBelowAmount(List<String> lines) {
    final letter = RegExp(r'\p{L}', unicode: true);
    final i = lines.indexWhere((line) {
      final m = _amount.firstMatch(line);
      if (m == null) return false;
      return !letter.hasMatch(line.replaceRange(m.start, m.end, ''));
    });
    if (i < 0 || i + 1 >= lines.length) return null;
    final next = lines[i + 1];
    if (!_isPeerLine(next)) return null;
    final name = _clean(next);
    return name.isEmpty ? null : name;
  }

  /// Una constancia que no dice de qué app es: el monto y, si se sabe, si entró o salió. Al
  /// compartir una constancia lo más común es lo que pagaste, así que sin pista es un gasto.
  ParsedPayment? _unnamedReceipt(String text) {
    if (_ignore.any((r) => r.hasMatch(text))) return null;
    final soles = _amount.firstMatch(text);
    final match = soles ?? _usdAmount?.firstMatch(text);
    if (match == null) return null;
    final amount = _parseAmount(match.group(1)!);
    if (amount == null || amount <= 0) return null;
    return ParsedPayment(
      amount: amount,
      peer: _unknownPeer,
      provider: 'otro',
      isIncome: _income.any((r) => r.hasMatch(text)),
      currency: soles == null ? 'USD' : 'PEN',
    );
  }

  /// El valor de «Contacto», «Destinatario»… sin la cola de la cuenta («Ana Pérez • 0277»).
  String? _labeledPeer(List<(String, String)> fields) {
    final labels = ((_rules['receiptPeerLabels'] as List?) ?? const []).cast<String>().map(_fold).toSet();
    for (final (label, value) in fields) {
      if (!labels.contains(_fold(label))) continue;
      var name = value.replaceAll(RegExp(r'\s*[•·].*$'), '');
      name = name.replaceAll(RegExp(r'\s+\**\d{3,}$'), '');
      name = _clean(name);
      if (_isPeerLine(name)) return name;
    }
    return null;
  }

  /// Minúsculas, sin tildes ni dos puntos: «Contacto:» y «contacto» son la misma etiqueta.
  static String _fold(String s) {
    const accents = {'á': 'a', 'é': 'e', 'í': 'i', 'ó': 'o', 'ú': 'u', 'ü': 'u', 'ñ': 'n'};
    final lower = s.toLowerCase().split('').map((c) => accents[c] ?? c).join();
    return lower.replaceAll(RegExp(r'^[\s:]+|[\s:]+$'), '');
  }

  /// Una línea que parece un nombre: sin monto, sin fecha ni códigos.
  bool _isPeerLine(String line) {
    final t = line.trim();
    if (t.length < 2 || t.length > 40) return false;
    if (_amount.hasMatch(t)) return false;
    final lower = t.toLowerCase();
    const noise = ['código', 'codigo', 'operación', 'operacion', 'fecha', 'hora', 'destino', 'número', 'numero',
      'yape', 'plin', 'compartir', 'constancia'];
    if (noise.any(lower.contains)) return false;
    // Una fecha u hora («24 noviembre 2026,21:56») no es un nombre.
    if (RegExp(r'\d{1,2}:\d{2}|(?<!\d)20\d{2}(?!\d)').hasMatch(t)) return false;
    final digits = RegExp(r'\d').allMatches(t).length;
    return digits * 2 < t.length;
  }

  String? _provider(String text) {
    final lower = text.toLowerCase();
    for (final p in _rules['providers'] as List) {
      final map = p as Map<String, dynamic>;
      for (final k in (map['keywords'] as List).cast<String>()) {
        final found = map['wordBoundary'] == true
            ? RegExp('(?<![\\p{L}\\p{N}])${RegExp.escape(k)}(?![\\p{L}\\p{N}])',
                    unicode: true)
                .hasMatch(lower)
            : lower.contains(k);
        if (found) return map['id'] as String;
      }
    }
    return null;
  }

  String? _providerByApp(String? app) =>
      app == null ? null : (_rules['providerByApp'] as Map<String, dynamic>?)?[app] as String?;

  /// `true` ingreso, `false` gasto, `null` si no se puede saber.
  bool? _direction(String text, String provider) {
    // Primero los ingresos: "te yapeó" contiene la raíz de "yapeaste".
    if (_income.any((r) => r.hasMatch(text))) return true;
    if (_expense.any((r) => r.hasMatch(text))) return false;
    final defaults = _rules['defaultTypeByProvider'] as Map<String, dynamic>;
    final byProvider = defaults[provider];
    if (byProvider == 'gasto') return false;
    if (byProvider == 'ingreso') return true;
    return null;
  }

  /// `1,200.50` -> 1200.5; `12,50` -> 12.5; `25.5` -> 25.5.
  static double? _parseAmount(String raw) {
    var s = raw.trim();
    if (RegExp(r'^\d{1,3}(,\d{3})+(\.\d+)?$').hasMatch(s)) {
      s = s.replaceAll(',', '');
    } else {
      s = s.replaceAll(',', '.');
    }
    return double.tryParse(s);
  }

  String _peer(String text, RegExpMatch amount, {required bool isIncome}) {
    final preps = (_rules['peerPrepositions'] as List).cast<String>().join('|');
    final after = text.substring(amount.end).trim();
    final before = _withoutTitlePrefix(text.substring(0, amount.start).trim());

    String fromAfter() {
      final m = RegExp('^($preps)\\b(.*)', caseSensitive: false, dotAll: true)
          .firstMatch(after);
      if (m == null) return '';
      // Lo que sigue a «con» es la tarjeta, no el comercio: «PEN35.00 con Visa Clasica …»
      // (Google Wallet). Si después viene «en», ahí está el comercio: «S/ 25.78 con tu
      // Tarjeta de Débito BCP en WL *STEAM PURCHASE.» (correo del BCP).
      if (m.group(1)!.toLowerCase() == 'con') {
        final place = RegExp(r'\sen\s+(.+)$', caseSensitive: false, dotAll: true).firstMatch(m.group(2)!);
        return place == null ? '' : _clean(place.group(1)!);
      }
      return _clean(m.group(2)!);
    }

    // En ingresos el nombre suele ir antes ("Juan te yapeó S/ 15"); en gastos,
    // después ("Yapeaste S/ 25 a Tambo"). Se prueba el otro lado si queda vacío.
    final first = isIncome ? _clean(before) : fromAfter();
    if (first.isNotEmpty) return first;
    if (isIncome) {
      final named = _nameBeforeIncomeVerb(after);
      if (named.isNotEmpty) return named;
    }
    final second = isIncome ? fromAfter() : _clean(before);
    if (second.isNotEmpty || isIncome) return second;
    return _fromAfterWithoutPreposition(after);
  }

  /// Quita el título que es solo el nombre del banco («Interbank Ana te ha plineado»), también
  /// repetido o con otro título detrás («Interbank Negocios Ana te ha plineado»).
  String _withoutTitlePrefix(String before) {
    final names = ((_rules['titlePrefixes'] as List?) ?? const []).cast<String>();
    if (names.isEmpty) return before;
    return before
        .replaceFirst(RegExp('^(?:(?:${names.map(RegExp.escape).join('|')})(?![\\p{L}\\p{N}])\\s*)+',
            caseSensitive: false, unicode: true), '')
        .trim();
  }

  /// Ingreso con el monto en el título y el nombre después: «Recibiste S/ 1.5 🙌 ANA PÉREZ
  /// te envió dinero.» (Lemon). Se toma lo que hay entre el monto y el verbo («te envió»).
  String _nameBeforeIncomeVerb(String after) {
    final starts = [
      for (final r in _income)
        if (r.firstMatch(after) case final m?) m.start,
    ];
    if (starts.isEmpty) return '';
    final cut = starts.reduce((a, b) => a < b ? a : b);
    final name = _clean(after.substring(0, cut));
    return name.length >= 2 && name.length <= 60 ? name : '';
  }

  /// Constancia de Yape al enviar: el nombre va justo después del monto, sin "a" ni
  /// "de" ("¡Yapeaste! S/ 1 Juan Pérez 01 oct. 2026 09:48 a. m. DATOS DE LA ..."). Se
  /// toma hasta la primera cifra (la fecha) y se descarta si queda demasiado largo.
  String _fromAfterWithoutPreposition(String after) {
    // «… S/ 2.00 desde tu Clasica Soles»: lo que sigue es tu cuenta, no a quién pagaste.
    if (after.toLowerCase().startsWith('desde ')) return '';
    final digit = RegExp(r'\d').firstMatch(after);
    final name = _clean(digit == null ? after : after.substring(0, digit.start));
    return name.length >= 2 && name.length <= 60 ? name : '';
  }

  String _clean(String input) {
    var t = input;
    for (final stop in (_rules['peerStopWords'] as List).cast<String>()) {
      final i = t.toLowerCase().indexOf(stop);
      if (i > 0) t = t.substring(0, i);
    }
    final phrases = (_rules['cleanPhrases'] as List).cast<String>();
    // Las frases más largas primero para no dejar restos.
    final sorted = [...phrases]..sort((a, b) => b.length.compareTo(a.length));
    for (final phrase in sorted) {
      t = t.replaceAll(
        RegExp('(^|[^\\p{L}])${RegExp.escape(phrase)}(?![\\p{L}])',
            caseSensitive: false, unicode: true),
        ' ',
      );
    }
    final preps = (_rules['peerPrepositions'] as List).cast<String>().join('|');
    // «a Ana» pierde la «a», pero «A. R. C. N.» (iniciales de Interbank) no.
    t = t.replaceAll(RegExp('^\\s*($preps)\\b(?!\\.)', caseSensitive: false), '');
    t = t.replaceAll(RegExp('\\b($preps)\\s*\$', caseSensitive: false), '');
    // Emojis de los títulos («¡Recibiste un Plin! 💸»).
    t = t.replaceAll(RegExp(r'\p{So}', unicode: true), ' ');
    t = t.replaceAll(RegExp(r'\s+'), ' ');
    t = t.replaceAll(RegExp(r'^[\s:,\-¡!.*_•·|]+|[\s:,\-¡!.*_•·|]+$'), '');
    // Sin ninguna letra no es un nombre («****534», la cuenta de destino de Interbank).
    return RegExp(r'\p{L}', unicode: true).hasMatch(t) ? t : '';
  }
}
