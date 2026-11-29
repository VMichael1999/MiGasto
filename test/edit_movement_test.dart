import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:mi_gasto/domain/entities/movimiento.dart';
import 'package:mi_gasto/presentation/expenses/movement_detail_screen.dart';
import 'package:mi_gasto/presentation/providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// «Editar» de un yape: el comercio y la persona a la que se pagó van por separado.
void main() {
  setUpAll(() async => initializeDateFormatting('es', null));

  final yape = Movimiento(
    id: 'y1',
    amount: 15,
    merchant: 'Ana Pérez',
    pagadoA: 'Ana Pérez',
    category: Categoria.otros,
    source: PaymentSource.yape,
    date: DateTime(2026, 11, 29, 12, 21),
    canal: CanalMovimiento.notificacion,
    estado: EstadoMovimiento.confirmado,
  );

  Future<ProviderContainer> open(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(overrides: [sharedPreferencesProvider.overrideWithValue(prefs)]);
    addTearDown(container.dispose);
    container.read(expensesStateProvider.notifier);
    await container.read(expenseRepositoryProvider).saveExpense(yape);
    await container.read(expensesStateProvider.notifier).restoreExpense(yape);

    await tester.binding.setSurfaceSize(const Size(420, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final router = GoRouter(
      initialLocation: '/movement/y1',
      routes: [
        GoRoute(path: '/', builder: (_, _) => const SizedBox()),
        GoRoute(path: '/movement/:id', builder: (_, s) => MovementDetailScreen(id: s.pathParameters['id']!)),
      ],
    );
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(theme: ThemeData.dark(), routerConfig: router),
    ));
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('cambiar el comercio de un yape no borra a quién se pagó', (tester) async {
    final c = await open(tester);
    // Mientras el comercio es la misma persona, no se repite «Pagado a».
    expect(find.text('Pagado a'), findsNothing);

    await tester.tap(find.text('Editar').last);
    await tester.pumpAndSettle();
    expect(find.text('Pagado a (persona o entidad)'), findsOneWidget);
    expect(find.text('Fecha y hora'), findsOneWidget);
    expect(find.text('Pagado con'), findsWidgets);

    await tester.enterText(find.widgetWithText(TextField, 'Comercio'), 'Tottus');
    await tester.tap(find.text('Plin'));
    await tester.pump();
    await tester.ensureVisible(find.text('Guardar cambios'));
    await tester.tap(find.text('Guardar cambios'));
    await tester.pumpAndSettle();

    final m = c.read(expensesStateProvider).single;
    expect(m.merchant, 'Tottus');
    expect(m.pagadoA, 'Ana Pérez');
    expect(m.source, PaymentSource.plin);
    expect(find.text('Pagado a'), findsOneWidget);
    expect(find.text('Ana Pérez'), findsOneWidget);
  });

  testWidgets('sin monto no se guarda y lo dice', (tester) async {
    final c = await open(tester);
    await tester.tap(find.text('Editar').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Monto'), '0');
    await tester.ensureVisible(find.text('Guardar cambios'));
    await tester.tap(find.text('Guardar cambios'));
    await tester.pumpAndSettle();

    expect(find.text('Escribe un monto mayor que cero.'), findsOneWidget);
    expect(c.read(expensesStateProvider).single.amount, 15);
  });
}
