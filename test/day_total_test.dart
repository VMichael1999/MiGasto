import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:mi_gasto/core/theme/theme.dart';
import 'package:mi_gasto/domain/entities/movimiento.dart';
import 'package:mi_gasto/presentation/expenses/day_total.dart';
import 'package:mi_gasto/presentation/providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

Movimiento _m(String id, double amount, Categoria category, {TipoMovimiento tipo = TipoMovimiento.gasto}) =>
    Movimiento(
      id: id,
      amount: amount,
      merchant: id,
      category: category,
      source: PaymentSource.tarjeta,
      date: DateTime(2026, 11, 29, 12),
      tipo: tipo,
    );

void main() {
  final day = [
    _m('Tottus', 8, Categoria.compras),
    _m('Uber', 38.2, Categoria.transporte),
    _m('Ana', 15, Categoria.transferenciaRecibida, tipo: TipoMovimiento.ingreso),
  ];

  Future<void> pump(WidgetTester tester, List<Movimiento> movements, {bool hidden = false}) async {
    GoogleFonts.config.allowRuntimeFetching = false;
    await initializeDateFormatting('es', null);
    SharedPreferences.setMockInitialValues({if (hidden) keyBalanceHidden: true});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      child: MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: DayTotalHeader(label: 'Hoy', date: DateTime(2026, 11, 29), movements: movements),
        ),
      ),
    ));
  }

  testWidgets('la cabecera dice cuánto gastaste ese día, sin restar lo que recibiste', (tester) async {
    await pump(tester, day);
    expect(find.textContaining('Gastaste S/ 46.20'), findsOneWidget);
    expect(find.textContaining('39.20'), findsNothing);
  });

  testWidgets('un día solo con ingresos dice cuánto recibiste', (tester) async {
    await pump(tester, [day.last]);
    expect(find.textContaining('Recibiste +S/ 15.00'), findsOneWidget);
  });

  testWidgets('con el saldo oculto no se ve el monto', (tester) async {
    await pump(tester, day, hidden: true);
    expect(find.textContaining('Gastaste •••'), findsOneWidget);
    expect(find.textContaining('46.20'), findsNothing);
  });

  testWidgets('al tocar el día se ve el detalle: gasto, ingreso y categorías', (tester) async {
    await pump(tester, day);
    await tester.tap(find.byType(DayTotalHeader));
    await tester.pumpAndSettle();

    expect(find.text('Hoy · domingo 29 de noviembre'), findsOneWidget);
    expect(find.text('S/ 46.20'), findsOneWidget);
    expect(find.text('+S/ 15.00'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('En qué gastaste'), findsOneWidget);
    expect(find.text('Transporte'), findsOneWidget);
    expect(find.text('S/ 38.20'), findsOneWidget);
    expect(find.text('Compras'), findsOneWidget);
  });
}
