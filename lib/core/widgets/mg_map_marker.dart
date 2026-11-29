import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../domain/entities/movimiento.dart';
import '../theme/app_tokens.dart';
import '../theme/mg_colors.dart';
import 'category_icon.dart';

/// Variantes de marcador de mapa disponibles en Ajustes de MiGasto.
enum MapMarkerStyle {
  /// Opción A: Squircle oscuro #15151B con ícono de categoría e indicador POS cian.
  squircle,

  /// Opción B: Cápsula financiera con ícono, comercio/zona y monto integrado.
  pill,

  /// Opción C: Gota 3D con degradado violeta MiGasto, destello cian y medallón oscuro.
  crystal;

  String get key => name;

  String get shortLabel => switch (this) {
        MapMarkerStyle.squircle => 'Squircle POS',
        MapMarkerStyle.pill => 'Cápsula S/',
        MapMarkerStyle.crystal => 'Pin Cristal 3D',
      };

  String get optionBadge => switch (this) {
        MapMarkerStyle.squircle => 'A',
        MapMarkerStyle.pill => 'B',
        MapMarkerStyle.crystal => 'C',
      };

  String get title => switch (this) {
        MapMarkerStyle.squircle => 'Squircle POS',
        MapMarkerStyle.pill => 'Cápsula S/',
        MapMarkerStyle.crystal => 'Pin Cristal 3D',
      };

  String get description => switch (this) {
        MapMarkerStyle.squircle =>
          'Insignia oscura con el squircle de la categoría y punto POS cian.',
        MapMarkerStyle.pill =>
          'Muestra ícono, nombre del lugar y monto en soles directamente en el pin.',
        MapMarkerStyle.crystal =>
          'Gota clásica con acabado 3D violeta, reflejo cian y medallón oscuro.',
      };

  static MapMarkerStyle fromKey(String? raw) {
    for (final s in MapMarkerStyle.values) {
      if (s.key == raw) return s;
    }
    return MapMarkerStyle.squircle;
  }
}

/// Estilos JSON para GoogleMap homologados con la paleta oscura de MiGasto.
abstract final class MgMapStyles {
  static const String dark = '''
[
  {"elementType": "geometry", "stylers": [{"color": "#0f1016"}]},
  {"elementType": "labels.icon", "stylers": [{"visibility": "off"}]},
  {"elementType": "labels.text.fill", "stylers": [{"color": "#747186"}]},
  {"elementType": "labels.text.stroke", "stylers": [{"color": "#0f1016"}]},
  {"featureType": "administrative", "elementType": "geometry", "stylers": [{"color": "#26262f"}]},
  {"featureType": "poi", "elementType": "geometry", "stylers": [{"color": "#14161f"}]},
  {"featureType": "poi.park", "elementType": "geometry", "stylers": [{"color": "#121c1a"}]},
  {"featureType": "poi.business", "stylers": [{"visibility": "off"}]},
  {"featureType": "road", "elementType": "geometry.fill", "stylers": [{"color": "#1e202d"}]},
  {"featureType": "road", "elementType": "geometry.stroke", "stylers": [{"color": "#151620"}]},
  {"featureType": "road.arterial", "elementType": "geometry.fill", "stylers": [{"color": "#252838"}]},
  {"featureType": "road.highway", "elementType": "geometry.fill", "stylers": [{"color": "#2d3045"}]},
  {"featureType": "road.highway", "elementType": "geometry.stroke", "stylers": [{"color": "#1f2130"}]},
  {"featureType": "transit", "stylers": [{"visibility": "off"}]},
  {"featureType": "water", "elementType": "geometry", "stylers": [{"color": "#090c14"}]},
  {"featureType": "water", "elementType": "labels.text.fill", "stylers": [{"color": "#4b5268"}]}
]
''';
}

/// Especificación visual para dibujar cualquiera de las 3 variantes de marcador.
class MgMapMarkerSpec {
  const MgMapMarkerSpec({
    required this.style,
    this.category = Categoria.compras,
    this.title = 'Pago POS',
    this.amountText = '-S/ 24.90',
    this.darkMap = true,
    this.showGroundDot = true,
  });

  final MapMarkerStyle style;
  final Categoria? category;
  final String title;
  final String amountText;
  final bool darkMap;
  final bool showGroundDot;

  Color get categoryColor => CategoryIcon.colorForCategory(category);
  IconData get categoryIcon => CategoryIcon.iconForCategory(category);

  static String _shortTitle(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty) return 'Pago';
    return clean.length <= 15 ? clean : '${clean.substring(0, 14)}…';
  }

  /// Calcula el tamaño lógico exacto del lienzo para que no se recorten sombras ni bordes.
  Size computeSize() {
    switch (style) {
      case MapMarkerStyle.squircle:
        return const Size(58, 64);
      case MapMarkerStyle.crystal:
        return const Size(54, 64);
      case MapMarkerStyle.pill:
        final titleTp = TextPainter(
          text: TextSpan(
            text: _shortTitle(title),
            style: const TextStyle(
              fontFamily: AppText.fontFamily,
              fontSize: 9.5,
              fontWeight: FontWeight.w500,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final amountTp = TextPainter(
          text: TextSpan(
            text: amountText,
            style: const TextStyle(
              fontFamily: AppText.fontFamily,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final textW = math.max(titleTp.width, amountTp.width);
        final pillW = (6 + 26 + 8 + textW + 11).clamp(98.0, 168.0);
        return Size(pillW + 12, 58);
    }
  }
}

/// Pintor vectorial compartido por `BitmapDescriptor` (GoogleMap) y widgets en vivo (Ajustes / PlacePicker).
class MgMapMarkerPainter extends CustomPainter {
  const MgMapMarkerPainter(this.spec);

  final MgMapMarkerSpec spec;

  @override
  void paint(Canvas canvas, Size size) {
    switch (spec.style) {
      case MapMarkerStyle.squircle:
        _paintSquircle(canvas, size);
      case MapMarkerStyle.pill:
        _paintPill(canvas, size);
      case MapMarkerStyle.crystal:
        _paintCrystal(canvas, size);
    }
  }

  void _paintGroundAnchor(Canvas canvas, Offset anchor, Color accent) {
    if (!spec.showGroundDot) return;
    // Sombra elíptica suave sobre el mapa
    final shadowRect = Rect.fromCenter(
      center: Offset(anchor.dx, anchor.dy + 0.5),
      width: 14,
      height: 5.5,
    );
    canvas.drawOval(
      shadowRect,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.45)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.2),
    );

    // Punto exacto de la coordenada
    canvas.drawCircle(
      anchor,
      3.6,
      Paint()..color = accent,
    );
    canvas.drawCircle(
      anchor,
      3.6,
      Paint()
        ..color = spec.darkMap ? MgColors.bg : Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
  }

  void _paintSquircle(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final anchor = Offset(cx, size.height - 4);
    final catColor = spec.categoryColor;
    final borderColor = spec.darkMap ? MgColors.acc : MgColors.card;

    _paintGroundAnchor(canvas, anchor, catColor);

    const boxSize = 44.0;
    const top = 6.0;
    final bodyRect = Rect.fromCenter(
      center: Offset(cx, top + boxSize / 2),
      width: boxSize,
      height: boxSize,
    );
    final bodyRRect = RRect.fromRectAndRadius(bodyRect, const Radius.circular(14));

    // Halo exterior de contraste (blanco en mapa claro, resplandor violeta en mapa oscuro)
    if (spec.darkMap) {
      canvas.drawRRect(
        bodyRRect.inflate(1),
        Paint()
          ..color = MgColors.acc.withValues(alpha: 0.30)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );
    } else {
      canvas.drawRRect(
        bodyRRect.inflate(1.6),
        Paint()..color = Colors.white,
      );
    }

    // Sombra de elevación
    canvas.drawRRect(
      bodyRRect.shift(const Offset(0, 3)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.42)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.5),
    );

    // Punta inferior integrada hacia el punto de anclaje
    final beakTop = bodyRect.bottom - 1.5;
    final beakTipY = anchor.dy - 2.2;
    final beakPath = Path()
      ..moveTo(cx - 6.5, beakTop)
      ..lineTo(cx + 6.5, beakTop)
      ..lineTo(cx + 1.2, beakTipY - 0.6)
      ..quadraticBezierTo(cx, beakTipY + 0.8, cx - 1.2, beakTipY - 0.6)
      ..close();

    if (!spec.darkMap) {
      canvas.drawPath(
        beakPath,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.4
          ..strokeJoin = StrokeJoin.round,
      );
    }

    // Carcasa principal #1E1E28 -> #14141A
    final shellPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF1E1E28), Color(0xFF14141A)],
      ).createShader(bodyRect);

    canvas.drawPath(beakPath, Paint()..color = const Color(0xFF14141A));
    canvas.drawPath(
      beakPath,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeJoin = StrokeJoin.round,
    );

    canvas.drawRRect(bodyRRect, shellPaint);
    canvas.drawRRect(
      bodyRRect,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.7,
    );
    // Tapa la unión interna entre el squircle y el pico inferior
    canvas.drawRect(
      Rect.fromCenter(center: Offset(cx, bodyRect.bottom - 0.8), width: 10.5, height: 2.4),
      Paint()..color = const Color(0xFF14141A),
    );

    // Brillo especular superior sutil
    final glossRect = Rect.fromLTWH(bodyRect.left + 6, bodyRect.top + 3, boxSize - 12, 8);
    canvas.drawRRect(
      RRect.fromRectAndRadius(glossRect, const Radius.circular(6)),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: 0.12),
            Colors.white.withValues(alpha: 0.0),
          ],
        ).createShader(glossRect),
    );

    // Squircle interno con el color de la categoría (homogéneo con CategoryIcon)
    final innerRect = Rect.fromCenter(center: bodyRect.center, width: 30, height: 30);
    final innerRRect = RRect.fromRectAndRadius(innerRect, const Radius.circular(9.5));
    canvas.drawRRect(
      innerRRect,
      Paint()..color = catColor.withValues(alpha: 0.18),
    );
    canvas.drawRRect(
      innerRRect,
      Paint()
        ..color = catColor.withValues(alpha: 0.42)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );

    _paintIcon(canvas, spec.categoryIcon, bodyRect.center, 17, catColor);

    // Micro-insignia POS cian (#22D3EE) en la esquina superior derecha
    final badgeCenter = Offset(bodyRect.right - 2, bodyRect.top + 2);
    canvas.drawCircle(badgeCenter, 6.5, Paint()..color = MgColors.bg);
    canvas.drawCircle(
      badgeCenter,
      6.5,
      Paint()
        ..color = MgCategoryColors.transporte
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );
    canvas.drawCircle(badgeCenter, 2.5, Paint()..color = MgCategoryColors.transporte);
  }

  void _paintPill(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final anchor = Offset(cx, size.height - 3.6);
    final catColor = spec.categoryColor;
    final borderColor = spec.darkMap ? MgColors.acc : MgColors.card;

    _paintGroundAnchor(canvas, anchor, catColor);

    final pillW = size.width - 12;
    const pillH = 38.0;
    const top = 5.0;
    final pillRect = Rect.fromCenter(
      center: Offset(cx, top + pillH / 2),
      width: pillW,
      height: pillH,
    );
    final pillRRect = RRect.fromRectAndRadius(pillRect, const Radius.circular(13));

    if (spec.darkMap) {
      canvas.drawRRect(
        pillRRect.inflate(1),
        Paint()
          ..color = MgColors.acc.withValues(alpha: 0.26)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );
    } else {
      canvas.drawRRect(
        pillRRect.inflate(1.6),
        Paint()..color = Colors.white,
      );
    }

    canvas.drawRRect(
      pillRRect.shift(const Offset(0, 3)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.42)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.5),
    );

    // Punta central debajo de la cápsula
    final beakTop = pillRect.bottom - 1.5;
    final beakTipY = anchor.dy - 2.2;
    final beakPath = Path()
      ..moveTo(cx - 6, beakTop)
      ..lineTo(cx + 6, beakTop)
      ..lineTo(cx + 1.1, beakTipY - 0.5)
      ..quadraticBezierTo(cx, beakTipY + 0.7, cx - 1.1, beakTipY - 0.5)
      ..close();

    if (!spec.darkMap) {
      canvas.drawPath(
        beakPath,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.2
          ..strokeJoin = StrokeJoin.round,
      );
    }

    canvas.drawPath(beakPath, Paint()..color = const Color(0xFF14141A));
    canvas.drawPath(
      beakPath,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeJoin = StrokeJoin.round,
    );

    canvas.drawRRect(
      pillRRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1C1C26), Color(0xFF14141A)],
        ).createShader(pillRect),
    );
    canvas.drawRRect(
      pillRRect,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
    canvas.drawRect(
      Rect.fromCenter(center: Offset(cx, pillRect.bottom - 0.8), width: 9.8, height: 2.4),
      Paint()..color = const Color(0xFF14141A),
    );

    // Squircle izquierdo de categoría (26×26)
    final iconBox = Rect.fromLTWH(pillRect.left + 6, pillRect.top + 6, 26, 26);
    canvas.drawRRect(
      RRect.fromRectAndRadius(iconBox, const Radius.circular(8.5)),
      Paint()..color = catColor.withValues(alpha: 0.20),
    );
    _paintIcon(canvas, spec.categoryIcon, iconBox.center, 15, catColor);

    // Textos a la derecha (comercio + monto tabular)
    final textX = iconBox.right + 7.5;
    final titleTp = TextPainter(
      text: TextSpan(
        text: MgMapMarkerSpec._shortTitle(spec.title),
        style: const TextStyle(
          fontFamily: AppText.fontFamily,
          fontSize: 9.5,
          fontWeight: FontWeight.w500,
          color: MgColors.ink2,
          height: 1.05,
        ),
      ),
      maxLines: 1,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: pillRect.right - textX - 8);

    final amountTp = TextPainter(
      text: TextSpan(
        text: spec.amountText,
        style: const TextStyle(
          fontFamily: AppText.fontFamily,
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: MgColors.ink,
          height: 1.1,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
      maxLines: 1,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: pillRect.right - textX - 8);

    final totalTextH = titleTp.height + 2 + amountTp.height;
    final startY = pillRect.center.dy - totalTextH / 2;
    titleTp.paint(canvas, Offset(textX, startY));
    amountTp.paint(canvas, Offset(textX, startY + titleTp.height + 2));
  }

  void _paintCrystal(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final tipY = size.height - 4.0;
    final catColor = spec.categoryColor;

    // Sombra de contacto en el suelo
    if (spec.showGroundDot) {
      canvas.drawOval(
        Rect.fromCenter(center: Offset(cx, tipY + 0.5), width: 15, height: 5.5),
        Paint()
          ..color = Colors.black.withValues(alpha: 0.46)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
      );
    }

    const r = 19.5;
    final headCenter = Offset(cx, 6 + r);

    // Silueta de gota clásica continua desde la esfera superior hasta la punta inferior
    final pinPath = Path()
      ..moveTo(cx, tipY)
      ..cubicTo(
        cx - 6,
        tipY - 9,
        cx - r,
        headCenter.dy + 9,
        cx - r,
        headCenter.dy,
      )
      ..arcToPoint(
        Offset(cx + r, headCenter.dy),
        radius: const Radius.circular(r),
        largeArc: true,
      )
      ..cubicTo(
        cx + r,
        headCenter.dy + 9,
        cx + 6,
        tipY - 9,
        cx,
        tipY,
      )
      ..close();

    // Sombra proyectada de la gota
    canvas.drawPath(
      pinPath.shift(const Offset(0, 2.5)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.42)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.5),
    );

    final bounds = Rect.fromLTWH(cx - r, 6, r * 2, tipY - 6);
    canvas.drawPath(
      pinPath,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFFA78BFA),
            Color(0xFF7C5CFF),
            Color(0xFF4A22D4),
          ],
          stops: [0.0, 0.48, 1.0],
        ).createShader(bounds),
    );

    // Contorno exterior de alto contraste
    canvas.drawPath(
      pinPath,
      Paint()
        ..color = spec.darkMap
            ? const Color(0xFFDDD6FE).withValues(alpha: 0.55)
            : Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeJoin = StrokeJoin.round,
    );

    // Arco especular 3D cian estilo logo de MiGasto
    final specRect = Rect.fromCircle(center: headCenter, radius: r - 3.6);
    canvas.drawArc(
      specRect,
      math.pi * 1.08,
      math.pi * 0.36,
      false,
      Paint()
        ..color = MgCategoryColors.transporte.withValues(alpha: 0.82)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round,
    );

    // Medallón interior oscuro #15151B con el ícono de la categoría
    canvas.drawCircle(headCenter, 12.6, Paint()..color = MgColors.card);
    canvas.drawCircle(
      headCenter,
      12.6,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.16)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );

    _paintIcon(canvas, spec.categoryIcon, headCenter, 15.5, catColor);
  }

  void _paintIcon(Canvas canvas, IconData icon, Offset center, double size, Color color) {
    final tp = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          fontSize: size,
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
          color: color,
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(center.dx - tp.width / 2, center.dy - tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant MgMapMarkerPainter oldDelegate) {
    final o = oldDelegate.spec;
    return o.style != spec.style ||
        o.category != spec.category ||
        o.title != spec.title ||
        o.amountText != spec.amountText ||
        o.darkMap != spec.darkMap ||
        o.showGroundDot != spec.showGroundDot;
  }
}

/// Widget en vivo del marcador (usado en Ajustes y en el selector interactivo de ubicación).
class MgMapMarkerWidget extends StatelessWidget {
  const MgMapMarkerWidget({
    super.key,
    required this.spec,
    this.scale = 1.0,
  });

  final MgMapMarkerSpec spec;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final size = spec.computeSize();
    Widget paint = CustomPaint(
      size: size,
      painter: MgMapMarkerPainter(spec),
    );
    if (scale != 1.0) {
      paint = Transform.scale(scale: scale, child: paint);
    }
    return SizedBox(
      width: size.width * scale,
      height: size.height * scale,
      child: Center(child: paint),
    );
  }
}

/// Pin central interactivo para `PlacePickerScreen` con física de elevación al arrastrar el mapa.
class MgFloatingCenterPin extends StatelessWidget {
  const MgFloatingCenterPin({
    super.key,
    required this.style,
    required this.merchant,
    this.category = Categoria.compras,
    this.amountText = 'Aquí pagué',
    this.darkMap = true,
    this.isMoving = false,
  });

  final MapMarkerStyle style;
  final String merchant;
  final Categoria category;
  final String amountText;
  final bool darkMap;
  final bool isMoving;

  @override
  Widget build(BuildContext context) {
    final spec = MgMapMarkerSpec(
      style: style,
      category: category,
      title: merchant,
      amountText: amountText,
      darkMap: darkMap,
      showGroundDot: false,
    );
    final markerSize = spec.computeSize();
    final accent = spec.categoryColor;

    // La punta del marcador quede exactamente sobre el centro (0,0) del Stack del mapa.
    return IgnorePointer(
      child: Center(
        child: SizedBox(
          width: math.max(markerSize.width + 24, 96),
          height: markerSize.height * 2 + 24,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              // Halo sutil de referencia alrededor de la coordenada central
              Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: accent.withValues(alpha: 0.10),
                  border: Border.all(
                    color: accent.withValues(alpha: 0.34),
                    width: 1,
                  ),
                ),
              ),
              // Sombra sobre el suelo que se contrae cuando el pin se eleva
              AnimatedScale(
                scale: isMoving ? 0.62 : 1.0,
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: Container(
                  width: 15,
                  height: 6,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: isMoving ? 0.28 : 0.48),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
              // Punto exacto bajo la mira
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: accent,
                  border: Border.all(
                    color: darkMap ? MgColors.bg : Colors.white,
                    width: 1.8,
                  ),
                ),
              ),
              // Cuerpo del marcador que se eleva al mover la cámara
              AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                transformAlignment: Alignment.center,
                transform: Matrix4.translationValues(
                  0,
                  -(markerSize.height / 2 - 4) - (isMoving ? 11.0 : 0.0),
                  0,
                ),
                child: AnimatedScale(
                  scale: isMoving ? 1.06 : 1.0,
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: MgMapMarkerWidget(spec: spec),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Generador y caché en memoria de `BitmapDescriptor` de alta densidad (3x) para `GoogleMap`.
abstract final class MgMapMarkerBitmap {
  static const double _pixelRatio = 3.0;
  static const Offset anchor = Offset(0.5, 0.94);

  static final Map<String, BitmapDescriptor> _cache = <String, BitmapDescriptor>{};

  static String _cacheKey(MgMapMarkerSpec spec) =>
      '${spec.style.key}|${spec.category?.name}|${spec.title}|${spec.amountText}|${spec.darkMap}';

  /// Devuelve el descriptor inmediatamente si ya está en caché.
  static BitmapDescriptor? peek(MgMapMarkerSpec spec) => _cache[_cacheKey(spec)];

  /// Rasteriza el marcador con nitidez Retina (3x) y lo guarda en caché.
  static Future<BitmapDescriptor> resolve(MgMapMarkerSpec spec) async {
    final key = _cacheKey(spec);
    final hit = _cache[key];
    if (hit != null) return hit;

    final logicalSize = spec.computeSize();
    final widthPx = (logicalSize.width * _pixelRatio).ceil();
    final heightPx = (logicalSize.height * _pixelRatio).ceil();

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(_pixelRatio, _pixelRatio);
    MgMapMarkerPainter(spec).paint(canvas, logicalSize);

    final picture = recorder.endRecording();
    final image = await picture.toImage(widthPx, heightPx);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();

    if (byteData == null) {
      return BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueViolet);
    }

    final Uint8List bytes = byteData.buffer.asUint8List();
    final descriptor = BitmapDescriptor.bytes(bytes, imagePixelRatio: _pixelRatio);
    if (_cache.length > 96) _cache.remove(_cache.keys.first);
    _cache[key] = descriptor;
    return descriptor;
  }
}
