import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'core/config/env.dart';
import 'core/widgets/keyboard_dismisser.dart';
import 'core/theme/theme.dart';
import 'firebase_options.dart';
import 'core/navigation/navigation.dart';
import 'data/services/home_widgets.dart';
import 'data/services/nlp_classifier_service.dart';
import 'presentation/lock/lock_gate.dart';
import 'presentation/providers.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  
  try {
    await LiquidGlassWidgets.initialize();
  } catch (_) {}
  
  // Sin claves en el .env, sin conexión o con cualquier fallo, la app sigue como invitado.
  try {
    await Env.load();
    final options = DefaultFirebaseOptions.currentPlatform;
    if (options != null) await Firebase.initializeApp(options: options);
  } catch (_) {}

  // Initialize local Spanish formatting
  await initializeDateFormatting('es', null);
  
  final prefs = await SharedPreferences.getInstance();

  runApp(
    LiquidGlassWidgets.wrap(
      child: ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
        ],
        child: const MyApp(),
      ),
    ),
  );
}

class MyApp extends ConsumerStatefulWidget {
  final ThemeData? themeOverride;
  const MyApp({super.key, this.themeOverride});

  @override
  ConsumerState<MyApp> createState() => _MyAppState();
}

class _MyAppState extends ConsumerState<MyApp> with WidgetsBindingObserver {
  final _homeWidgets = HomeWidgets();
  Timer? _widgetsDebounce;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initDatabase();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _widgetsDebounce?.cancel();
    super.dispose();
  }

  Future<void> _initDatabase() async {
    final db = ref.read(localDatabaseProvider);
    await NlpClassifierService.loadFromAsset();
    await db.init();
    ref.read(expensesStateProvider.notifier);
    if (!mounted) return;
    // Los widgets de la pantalla de inicio se actualizan cada vez que cambian los movimientos
    // (se empieza después de cargar la base para no mostrar un mes vacío por un instante).
    ref.listenManual(expensesStateProvider, (_, _) => _syncWidgets(), fireImmediately: true);
  }

  /// Al volver a la app puede haber cambiado el mes: el resumen se recalcula.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _syncWidgets();
  }

  void _syncWidgets() {
    _widgetsDebounce?.cancel();
    _widgetsDebounce = Timer(const Duration(milliseconds: 400), () {
      if (!mounted) return;
      _homeWidgets.update(ref.read(expensesStateProvider), DateTime.now());
    });
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(routerProvider);

    return MaterialApp.router(
      title: 'MiGasto',
      debugShowCheckedModeBanner: false,
      // La app es oscura siempre: las pantallas usan los colores oscuros de MgColors, así que
      // campos, botones e interruptores también deben usar el tema oscuro aunque el teléfono
      // esté en modo claro (si no, salen campos blancos con letras casi blancas).
      theme: widget.themeOverride ?? AppTheme.darkTheme,
      darkTheme: widget.themeOverride ?? AppTheme.darkTheme,
      themeMode: ThemeMode.dark,
      routerConfig: router,
      // La app está en español: el calendario y el reloj también.
      locale: const Locale('es', 'PE'),
      supportedLocales: const [Locale('es', 'PE'), Locale('es')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) {
        // La app es oscura aunque el teléfono esté en modo claro: la barra de estado debe verse clara.
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.light,
          child: KeyboardDismisser(child: LockGate(child: child ?? const SizedBox())),
        );
      },
    );
  }
}
