import 'entities/movimiento.dart';

/// Lo que pasó en un día: cuánto gastaste, cuánto recibiste y en qué se fue el gasto.
/// Los movimientos «Entre mis cuentas» no suman a ninguno de los dos.
class DaySummary {
  const DaySummary({
    required this.spent,
    required this.received,
    required this.count,
    required this.ownTransfers,
    required this.byCategory,
  });

  /// Suma de los gastos que cuentan.
  final double spent;

  /// Suma de los ingresos que cuentan.
  final double received;

  /// Cuántos movimientos hubo (todos, también los de entre tus cuentas).
  final int count;

  /// Lo que se movió entre tus cuentas ese día (no suma).
  final double ownTransfers;

  /// Gasto por categoría, de mayor a menor. La clave es la de [categoryKeyOf].
  final List<({String key, double amount})> byCategory;

  /// [categoryKeyOf] agrupa por categoría (la propia, si la hay); por defecto, la de siempre.
  factory DaySummary.of(Iterable<Movimiento> day, {String Function(Movimiento m)? categoryKeyOf}) {
    final keyOf = categoryKeyOf ?? (Movimiento m) => m.category.name;
    var spent = 0.0, received = 0.0, own = 0.0, count = 0;
    final byKey = <String, double>{};
    for (final m in day) {
      count++;
      if (m.esGastoReal) {
        spent += m.amount;
        byKey.update(keyOf(m), (v) => v + m.amount, ifAbsent: () => m.amount);
      } else if (m.esIngresoReal) {
        received += m.amount;
      } else {
        own += m.amount;
      }
    }
    final categories = [for (final e in byKey.entries) (key: e.key, amount: _round2(e.value))]
      ..sort((a, b) => b.amount.compareTo(a.amount));
    return DaySummary(
      spent: _round2(spent),
      received: _round2(received),
      count: count,
      ownTransfers: _round2(own),
      byCategory: categories,
    );
  }

  static double _round2(double v) => (v * 100).roundToDouble() / 100;
}
