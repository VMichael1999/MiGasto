import 'package:flutter_test/flutter_test.dart';
import 'package:mi_gasto/domain/day_summary.dart';
import 'package:mi_gasto/domain/entities/movimiento.dart';

Movimiento _m(String id, double amount, Categoria category,
        {TipoMovimiento tipo = TipoMovimiento.gasto, bool propias = false}) =>
    Movimiento(
      id: id,
      amount: amount,
      merchant: id,
      category: category,
      source: PaymentSource.yape,
      date: DateTime(2026, 11, 29, 12),
      tipo: tipo,
      entreMisCuentas: propias,
    );

void main() {
  test('suma lo que gastaste y lo que recibiste por separado', () {
    final s = DaySummary.of([
      _m('Tottus', 8, Categoria.compras),
      _m('Uber', 38.2, Categoria.transporte),
      _m('Ana', 15, Categoria.transferenciaRecibida, tipo: TipoMovimiento.ingreso),
    ]);
    expect(s.spent, 46.2);
    expect(s.received, 15);
    expect(s.count, 3);
  });

  test('lo de entre tus cuentas no suma a gastos ni ingresos', () {
    final s = DaySummary.of([
      _m('Uber', 10, Categoria.transporte),
      _m('A mi Plin', 30, Categoria.otros, propias: true),
    ]);
    expect(s.spent, 10);
    expect(s.received, 0);
    expect(s.ownTransfers, 30);
    expect(s.count, 2);
  });

  test('el gasto por categoría va de mayor a menor y sin decimales de más', () {
    final s = DaySummary.of([
      _m('Tambo', 0.1, Categoria.alimentacion),
      _m('Wong', 0.2, Categoria.alimentacion),
      _m('Uber', 38.2, Categoria.transporte),
    ]);
    expect(s.byCategory.map((c) => c.key), ['transporte', 'alimentacion']);
    expect(s.byCategory.last.amount, 0.3);
  });

  test('agrupa por la categoría propia si se la pasa', () {
    final s = DaySummary.of(
      [_m('Gym', 50, Categoria.otros), _m('Café', 5, Categoria.otros)],
      categoryKeyOf: (m) => m.merchant == 'Gym' ? 'propia-gym' : m.category.name,
    );
    expect(s.byCategory.first.key, 'propia-gym');
  });

  test('un día sin movimientos', () {
    final s = DaySummary.of(const []);
    expect(s.spent, 0);
    expect(s.byCategory, isEmpty);
  });
}
