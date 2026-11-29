import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:mi_gasto/core/theme/theme.dart';
import 'package:mi_gasto/core/widgets/mg_map_marker.dart';
import 'package:mi_gasto/domain/entities/movimiento.dart';
import 'package:mi_gasto/presentation/providers.dart';
import 'package:mi_gasto/presentation/settings/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    await initializeDateFormatting('es', null);
  });

  test('guarda y recupera las 3 opciones de marcador y el modo oscuro del mapa', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);

    expect(container.read(mapMarkerStyleProvider), MapMarkerStyle.squircle);
    expect(container.read(mapDarkThemeProvider), isTrue);
    expect(container.read(mapMarkerChipProvider), isTrue);

    await container.read(mapMarkerChipProvider.notifier).set(false);
    expect(container.read(mapMarkerChipProvider), isFalse);
    expect(prefs.getBool(keyMapMarkerChip), isFalse);

    await container.read(mapMarkerStyleProvider.notifier).set(MapMarkerStyle.pill);
    expect(container.read(mapMarkerStyleProvider), MapMarkerStyle.pill);
    expect(prefs.getString(keyMapMarkerStyle), 'pill');

    await container.read(mapMarkerStyleProvider.notifier).set(MapMarkerStyle.crystal);
    expect(container.read(mapMarkerStyleProvider), MapMarkerStyle.crystal);
    expect(prefs.getString(keyMapMarkerStyle), 'crystal');

    await container.read(mapDarkThemeProvider.notifier).set(false);
    expect(container.read(mapDarkThemeProvider), isFalse);
    expect(prefs.getBool(keyMapDarkTheme), isFalse);
  });

  testWidgets('rasteriza en caché las 3 variantes de marcador sin errores', (tester) async {
    await tester.runAsync(() async {
      for (final style in MapMarkerStyle.values) {
        final spec = MgMapMarkerSpec(
          style: style,
          category: Categoria.alimentacion,
          title: 'Tambo+ Miraflores',
          amountText: '-S/ 24.90',
          darkMap: true,
        );
        final bmp = await MgMapMarkerBitmap.resolve(spec);
        expect(bmp, isNotNull);
        expect(MgMapMarkerBitmap.peek(spec), same(bmp));
      }
    });
  });

  testWidgets('desde Ajustes permite elegir entre Squircle POS, Cápsula S/ y Pin Cristal 3D', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);

    tester.view.physicalSize = const Size(430, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final router = GoRouter(
      routes: [GoRoute(path: '/', builder: (_, _) => const SettingsScreen())],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: AppTheme.darkTheme,
          routerConfig: router,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Marcador del mapa'), findsOneWidget);
    expect(find.text('Squircle POS'), findsOneWidget);

    await tester.tap(find.text('Marcador del mapa'));
    await tester.pumpAndSettle();

    // Se muestran las tres variantes A, B y C y el interruptor del chip superior
    expect(find.text('Cápsula S/'), findsOneWidget);
    expect(find.text('Pin Cristal 3D'), findsOneWidget);
    expect(find.text('Chip superior con monto'), findsOneWidget);

    // Seleccionar Opción B · Cápsula S/
    await tester.tap(find.text('Cápsula S/'));
    await tester.pumpAndSettle();
    expect(container.read(mapMarkerStyleProvider), MapMarkerStyle.pill);

    // Seleccionar Opción C · Pin Cristal 3D
    await tester.tap(find.text('Pin Cristal 3D'));
    await tester.pumpAndSettle();
    expect(container.read(mapMarkerStyleProvider), MapMarkerStyle.crystal);

    // Cerrar hoja y verificar que la etiqueta en Ajustes muestra Pin Cristal 3D
    Navigator.of(tester.element(find.text('Mapa en modo oscuro'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Pin Cristal 3D'), findsOneWidget);
  });
}
