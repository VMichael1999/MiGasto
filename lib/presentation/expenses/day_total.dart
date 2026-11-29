import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/theme/app_tokens.dart';
import '../../core/theme/mg_colors.dart';
import '../../core/widgets/category_icon.dart';
import '../../core/widgets/mg_sheet.dart';
import '../../core/widgets/progress_bar.dart';
import '../../domain/categoria_propia.dart';
import '../../domain/day_summary.dart';
import '../../domain/entities/movimiento.dart';
import '../../shared/category_display.dart';
import '../../shared/format.dart';
import '../providers.dart';

/// Cabecera de un día en la lista de movimientos: «Hoy» a la izquierda y «Gastaste S/ 54.20 ›» a
/// la derecha. Al tocarla se abre el detalle del día. Suma los movimientos de [movements] (los que
/// se ven en la lista).
class DayTotalHeader extends ConsumerWidget {
  const DayTotalHeader({
    super.key,
    required this.label,
    required this.date,
    required this.movements,
    this.padding = const EdgeInsets.fromLTRB(18, 14, 18, 6),
  });

  /// «Hoy», «Ayer» o «27 noviembre».
  final String label;
  final DateTime date;
  final List<Movimiento> movements;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hidden = ref.watch(balanceHiddenProvider);
    final summary = DaySummary.of(movements);
    const muted = TextStyle(fontFamily: AppText.fontFamily, fontSize: 11.5, fontWeight: FontWeight.w500, color: MgColors.ink2);
    const strong = TextStyle(fontFamily: AppText.fontFamily, fontSize: 11.5, fontWeight: FontWeight.w600, color: MgColors.ink);

    // Un día solo con ingresos dice cuánto recibiste; uno sin nada que sume, no dice monto.
    final (String verb, String amount, Color color) = summary.spent > 0
        ? ('Gastaste ', hidden ? '•••' : formatSoles(summary.spent), MgColors.ink)
        : summary.received > 0
            ? ('Recibiste ', hidden ? '•••' : '+${formatSoles(summary.received)}', MgColors.up)
            : ('', 'Sin gastos', MgColors.ink2);

    return Semantics(
      button: true,
      label: '$label: $verb$amount. Ver el detalle del día',
      excludeSemantics: true,
      child: InkWell(
        onTap: () => DaySummarySheet.show(context, date: date, label: label, movements: movements),
        child: Padding(
          padding: padding,
          child: Row(
            children: [
              // La fecha es corta («27 noviembre»); el resto del ancho es para el monto.
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 130),
                child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: muted),
              ),
              const SizedBox(width: 12),
              // En una columna angosta (horizontal) se recorta «Gastaste», no el monto.
              Expanded(
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(text: verb, style: muted),
                    TextSpan(text: amount, style: strong.copyWith(color: color)),
                  ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                ),
              ),
              const SizedBox(width: 2),
              const Icon(Icons.chevron_right_rounded, size: 16, color: MgColors.ink3),
            ],
          ),
        ),
      ),
    );
  }
}

/// Detalle de un día: cuánto gastaste, cuánto recibiste, cuántos movimientos hubo y en qué
/// categorías se fue el gasto.
class DaySummarySheet extends ConsumerWidget {
  const DaySummarySheet({super.key, required this.date, required this.label, required this.movements});

  final DateTime date;
  final String label;
  final List<Movimiento> movements;

  static Future<void> show(
    BuildContext context, {
    required DateTime date,
    required String label,
    required List<Movimiento> movements,
  }) =>
      MgSheet.show<void>(
        context: context,
        child: DaySummarySheet(date: date, label: label, movements: movements),
      );

  /// «Hoy · domingo 29 de noviembre»; un día cualquiera, «Viernes 27 de noviembre».
  String get title {
    final full = DateFormat("EEEE d 'de' MMMM", 'es').format(date);
    if (label == 'Hoy' || label == 'Ayer') return '$label · $full';
    return '${full[0].toUpperCase()}${full.substring(1)}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hidden = ref.watch(balanceHiddenProvider);
    final propias = ref.watch(customCategoriesProvider);
    final summary = DaySummary.of(movements, categoryKeyOf: (m) => categoryKey(m, propias));
    String money(double v) => hidden ? 'S/ •••' : formatSoles(v);

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: const TextStyle(fontFamily: AppText.fontFamily, fontSize: 17, fontWeight: FontWeight.w700, color: MgColors.ink),
          ),
          const SizedBox(height: 16),
          const Text('Gastaste', style: TextStyle(fontFamily: AppText.fontFamily, fontSize: 12, color: MgColors.ink2)),
          const SizedBox(height: 2),
          Text(
            money(summary.spent),
            style: const TextStyle(fontFamily: AppText.fontFamily, fontSize: 30, fontWeight: FontWeight.w800, color: MgColors.down),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _Stat(
                  label: 'Recibiste',
                  value: hidden ? '•••' : (summary.received > 0 ? '+${formatSoles(summary.received)}' : formatSoles(0)),
                  color: summary.received > 0 ? MgColors.up : MgColors.ink2,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: _Stat(label: summary.count == 1 ? 'Movimiento' : 'Movimientos', value: '${summary.count}')),
            ],
          ),
          if (summary.byCategory.isNotEmpty) ...[
            const SizedBox(height: 20),
            const Text('En qué gastaste',
                style: TextStyle(fontFamily: AppText.fontFamily, fontSize: 12, fontWeight: FontWeight.w600, color: MgColors.ink2)),
            const SizedBox(height: 10),
            for (final c in summary.byCategory) _CategoryLine(
              display: displayForKey(c.key, propias),
              color: _colorForKey(c.key, propias),
              amount: money(c.amount),
              share: summary.spent == 0 ? 0 : c.amount / summary.spent,
            ),
          ],
          if (summary.ownTransfers > 0) ...[
            const SizedBox(height: 6),
            Text(
              'No cuenta ${money(summary.ownTransfers)} que moviste entre tus cuentas.',
              style: const TextStyle(fontFamily: AppText.fontFamily, fontSize: 11.5, color: MgColors.ink3),
            ),
          ],
        ],
      ),
    );
  }

  static Color _colorForKey(String key, List<CategoriaPropia> propias) {
    for (final p in propias) {
      if (p.id == key) return CategoryIcon.colorForCategory(p.base);
    }
    return CategoryIcon.colorForCategory(Categoria.values.where((c) => c.name == key).firstOrNull);
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value, this.color = MgColors.ink});
  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: MgColors.soft, borderRadius: BorderRadius.circular(14)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontFamily: AppText.fontFamily, fontSize: 11.5, color: MgColors.ink2)),
          const SizedBox(height: 2),
          Text(value, style: TextStyle(fontFamily: AppText.fontFamily, fontSize: 15, fontWeight: FontWeight.w700, color: color)),
        ],
      ),
    );
  }
}

class _CategoryLine extends StatelessWidget {
  const _CategoryLine({required this.display, required this.color, required this.amount, required this.share});
  final CategoryDisplay display;
  final Color color;
  final String amount;
  final double share;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(9)),
            child: display.glyph.build(size: 15, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(display.label, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontFamily: AppText.fontFamily, fontSize: 13, color: MgColors.ink)),
                    ),
                    Text(amount,
                        style: const TextStyle(fontFamily: AppText.fontFamily, fontSize: 13, fontWeight: FontWeight.w600, color: MgColors.ink)),
                  ],
                ),
                const SizedBox(height: 6),
                ProgressBar(percent: share, height: 5, color: color),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
