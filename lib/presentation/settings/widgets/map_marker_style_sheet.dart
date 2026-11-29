import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/mg_colors.dart';
import '../../../core/widgets/mg_map_marker.dart';
import '../../../core/widgets/mg_sheet.dart';
import '../../../domain/entities/movimiento.dart';
import '../../providers.dart';

/// Hoja de selección en Ajustes para elegir entre las 3 propuestas de marcador
/// de mapa (`Squircle POS`, `Cápsula S/`, `Pin Cristal 3D`) y el modo oscuro del mapa.
class MapMarkerStyleSheet extends ConsumerWidget {
  const MapMarkerStyleSheet({super.key});

  static Future<void> show(BuildContext context) {
    return MgSheet.show<void>(
      context: context,
      child: const MapMarkerStyleSheet(),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(mapMarkerStyleProvider);
    final darkMap = ref.watch(mapDarkThemeProvider);
    final showChip = ref.watch(mapMarkerChipProvider);

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.82,
      ),
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Marcador del mapa',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: MgColors.ink,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Elige cómo se muestran tus pagos POS, ubicaciones y zonas de gasto en el mapa.',
              style: TextStyle(
                fontSize: 12.5,
                height: 1.35,
                color: MgColors.ink2,
              ),
            ),
            const SizedBox(height: 14),

            // Vista previa interactiva sobre mini-mapa
            _LiveMapPreviewBanner(
              style: selected,
              darkMap: darkMap,
              showTopChip: showChip,
            ),
            const SizedBox(height: 14),

            // Tarjetas seleccionables para las opciones A, B y C
            for (final option in MapMarkerStyle.values) ...[
              _MarkerOptionTile(
                option: option,
                isSelected: option == selected,
                darkMap: darkMap,
                onTap: () =>
                    ref.read(mapMarkerStyleProvider.notifier).set(option),
              ),
              const SizedBox(height: 8),
            ],

            const SizedBox(height: 4),
            // Interruptor del chip flotante superior (aplica en A y C)
            Material(
              color: MgColors.bg.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () =>
                    ref.read(mapMarkerChipProvider.notifier).set(!showChip),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: MgColors.line),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: MgColors.accSoft,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        alignment: Alignment.center,
                        child: const Icon(
                          Icons.label_outline_rounded,
                          size: 18,
                          color: MgColors.acc2,
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Chip superior con monto',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: MgColors.ink,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Muestra arriba del pin el nombre del comercio y el gasto en A y C.',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: MgColors.ink2,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Switch(
                        value: showChip,
                        onChanged: (v) =>
                            ref.read(mapMarkerChipProvider.notifier).set(v),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            // Interruptor del tema oscuro del mapa
            Material(
              color: MgColors.bg.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () =>
                    ref.read(mapDarkThemeProvider.notifier).set(!darkMap),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: MgColors.line),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: MgColors.accSoft,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        alignment: Alignment.center,
                        child: const Icon(
                          Icons.dark_mode_outlined,
                          size: 18,
                          color: MgColors.acc2,
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Mapa en modo oscuro',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: MgColors.ink,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Integra el color de las calles con el diseño de MiGasto.',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: MgColors.ink2,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Switch(
                        value: darkMap,
                        onChanged: (v) =>
                            ref.read(mapDarkThemeProvider.notifier).set(v),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MarkerOptionTile extends StatelessWidget {
  const _MarkerOptionTile({
    required this.option,
    required this.isSelected,
    required this.darkMap,
    required this.onTap,
  });

  final MapMarkerStyle option;
  final bool isSelected;
  final bool darkMap;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final previewSpec = MgMapMarkerSpec(
      style: option,
      category: Categoria.alimentacion,
      title: 'Tambo+',
      amountText: '-S/ 24.90',
      darkMap: darkMap,
      showGroundDot: false,
      showTopChip: false,
    );

    return Material(
      color: isSelected ? MgColors.accSoft : MgColors.bg.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        splashColor: MgColors.acc.withValues(alpha: 0.14),
        highlightColor: MgColors.acc.withValues(alpha: 0.08),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isSelected ? MgColors.acc : MgColors.line,
              width: isSelected ? 1.5 : 1.0,
            ),
          ),
          child: Row(
            children: [
              // Mini-lienzo con el marcador real a escala
              Container(
                width: 66,
                height: 52,
                decoration: BoxDecoration(
                  color: darkMap
                      ? const Color(0xFF0F1016)
                      : const Color(0xFFF3F4F7),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                ),
                alignment: Alignment.center,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: MgMapMarkerWidget(spec: previewSpec),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? MgColors.acc
                                : MgColors.soft,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            option.optionBadge,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: isSelected ? Colors.white : MgColors.ink2,
                            ),
                          ),
                        ),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            option.title,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: MgColors.ink,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      option.description,
                      style: const TextStyle(
                        fontSize: 11.5,
                        height: 1.3,
                        color: MgColors.ink2,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                isSelected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 21,
                color: isSelected ? MgColors.acc2 : MgColors.ink3,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LiveMapPreviewBanner extends StatelessWidget {
  const _LiveMapPreviewBanner({
    required this.style,
    required this.darkMap,
    required this.showTopChip,
  });

  final MapMarkerStyle style;
  final bool darkMap;
  final bool showTopChip;

  @override
  Widget build(BuildContext context) {
    final spec = MgMapMarkerSpec(
      style: style,
      category: Categoria.alimentacion,
      title: 'Tambo+ Riva Agüero',
      amountText: '-S/ 24.90',
      darkMap: darkMap,
      showTopChip: showTopChip,
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Container(
        height: 152,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: MgColors.line),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _MiniMapStreetsPainter(darkMap: darkMap),
              ),
            ),
            // Halo de precisión GPS
            Positioned(
              bottom: 10,
              child: Container(
                width: 64,
                height: 24,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(32),
                  color: MgCategoryColors.restaurantesYOcasional
                      .withValues(alpha: 0.14),
                  border: Border.all(
                    color: MgCategoryColors.restaurantesYOcasional
                        .withValues(alpha: 0.36),
                  ),
                ),
              ),
            ),
            Positioned(
              bottom: 18,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                switchInCurve: Curves.easeOutCubic,
                transitionBuilder: (child, anim) => ScaleTransition(
                  scale: Tween<double>(begin: 0.92, end: 1.0).animate(anim),
                  child: FadeTransition(opacity: anim, child: child),
                ),
                child: MgMapMarkerWidget(
                  key: ValueKey('${style.key}_${darkMap}_$showTopChip'),
                  spec: spec,
                ),
              ),
            ),
            Positioned(
              left: 10,
              top: 10,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: MgColors.card.withValues(alpha: 0.88),
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                ),
                child: Text(
                  'Vista previa · ${style.shortLabel}',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: MgColors.ink,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniMapStreetsPainter extends CustomPainter {
  const _MiniMapStreetsPainter({required this.darkMap});

  final bool darkMap;

  @override
  void paint(Canvas canvas, Size size) {
    final bg = darkMap ? const Color(0xFF0F1016) : const Color(0xFFF3F4F7);
    final block = darkMap ? const Color(0xFF161720) : const Color(0xFFE7E9EF);
    final minorRoad = darkMap ? const Color(0xFF1F212E) : Colors.white;
    final majorRoad = darkMap ? const Color(0xFF292C3D) : Colors.white;

    canvas.drawRect(Offset.zero & size, Paint()..color = bg);

    final blockPaint = Paint()..color = block;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(16, 14, size.width * 0.28, 38),
        const Radius.circular(6),
      ),
      blockPaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(size.width * 0.56, 12, size.width * 0.36, 42),
        const Radius.circular(6),
      ),
      blockPaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(24, 72, size.width * 0.34, 40),
        const Radius.circular(6),
      ),
      blockPaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(size.width * 0.62, 74, size.width * 0.30, 38),
        const Radius.circular(6),
      ),
      blockPaint,
    );

    final minorPaint = Paint()
      ..color = minorRoad
      ..strokeWidth = 6
      ..style = PaintingStyle.stroke;
    canvas.drawLine(
      Offset(size.width * 0.49, 0),
      Offset(size.width * 0.45, size.height),
      minorPaint,
    );

    final majorPaint = Paint()
      ..color = majorRoad
      ..strokeWidth = 11
      ..style = PaintingStyle.stroke;
    canvas.drawLine(
      Offset(0, size.height * 0.54),
      Offset(size.width, size.height * 0.50),
      majorPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _MiniMapStreetsPainter oldDelegate) =>
      oldDelegate.darkMap != darkMap;
}
