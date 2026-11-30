import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/services/auth_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../data/datasource/local_database.dart';
import '../data/debug_mock_data.dart';
import '../data/repositories/expense_repository_impl.dart';
import '../domain/entities/movimiento.dart';
import '../domain/repositories/expense_repository.dart';
import '../data/services/backup_service.dart';
import '../data/services/nlp_classifier_service.dart';
import '../data/services/location_service.dart';
import '../domain/aliases.dart';
import '../domain/categoria_propia.dart';
import '../domain/cuentas_propias.dart';
import '../data/services/payment_reader.dart';
import 'expenses/capture_screen.dart';
import '../data/services/exchange_rate_service.dart';
import '../domain/duplicate_rule.dart';
import '../domain/setup_issues.dart';
import '../core/widgets/mg_map_marker.dart';

// 1. SharedPreferences Provider
final sharedPreferencesProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError('Initialize SharedPreferences inside main() and override this provider');
});

// 2. LocalDatabase Provider
final localDatabaseProvider = Provider<LocalDatabase>((ref) {
  final prefs = ref.read(sharedPreferencesProvider);
  return DatabaseManager(prefs);
});

// 3. ExpenseRepository Provider
final expenseRepositoryProvider = Provider<ExpenseRepository>((ref) {
  final db = ref.read(localDatabaseProvider);
  final prefs = ref.read(sharedPreferencesProvider);
  return ExpenseRepositoryImpl(db, prefs);
});

// 4. Pending Movimiento State Provider
final pendingExpenseProvider = StateProvider<Movimiento?>((ref) => null);

/// Una captura compartida a MiGasto (Android) que espera confirmación. Inicio la abre en
/// «Guardar en MiGasto» y la vuelve a `null`.
final pendingCaptureProvider = StateProvider<CaptureDraft?>((ref) => null);

// 5. Budget State Provider
final budgetProvider = StateProvider<double>((ref) {
  final repo = ref.read(expenseRepositoryProvider);
  return repo.getBudget();
});

// 6. Active Providers Configuration Provider
final providersEnabledProvider = StateNotifierProvider<ProvidersEnabledNotifier, Map<String, bool>>((ref) {
  final repo = ref.read(expenseRepositoryProvider);
  return ProvidersEnabledNotifier(repo);
});

class ProvidersEnabledNotifier extends StateNotifier<Map<String, bool>> {
  final ExpenseRepository _repo;

  ProvidersEnabledNotifier(this._repo) : super(_repo.getProviders());

  void toggleProvider(String key) {
    final updated = Map<String, bool>.from(state);
    if (updated.containsKey(key)) {
      updated[key] = !updated[key]!;
      _repo.saveProviders(updated);
      state = updated;
    }
  }
}

/// "Guardar ingresos solos" (Ajustes). Apagado por defecto: el código
/// nativo lee la misma clave (`flutter.migasto_auto_save_income`).
const keyAutoSaveIncome = 'migasto_auto_save_income';

final autoSaveIncomeProvider = StateNotifierProvider<AutoSaveIncomeNotifier, bool>((ref) {
  return AutoSaveIncomeNotifier(ref.read(sharedPreferencesProvider));
});

class AutoSaveIncomeNotifier extends StateNotifier<bool> {
  AutoSaveIncomeNotifier(this._prefs) : super(_prefs.getBool(keyAutoSaveIncome) ?? false);
  final SharedPreferences _prefs;

  void toggle() => set(!state);

  void set(bool value) {
    _prefs.setBool(keyAutoSaveIncome, value);
    state = value;
  }
}

/// Tipo de cambio del día para los cargos en dólares.
final exchangeRateServiceProvider = Provider<ExchangeRateService>((ref) {
  return ExchangeRateService(ref.read(sharedPreferencesProvider));
});

/// "Guardar gastos solos" (Ajustes). Apagado por defecto: un gasto detectado queda «Por
/// confirmar» cuando en Android no se puede mostrar la ventana flotante (pantalla bloqueada o
/// apagada) y siempre que llega por Atajos en iPhone («Registrar aviso de pago»). El código
/// nativo lee la misma clave (`flutter.migasto_auto_save_expense`).
const keyAutoSaveExpense = 'migasto_auto_save_expense';

final autoSaveExpenseProvider = StateNotifierProvider<AutoSaveExpenseNotifier, bool>((ref) {
  return AutoSaveExpenseNotifier(ref.read(sharedPreferencesProvider));
});

class AutoSaveExpenseNotifier extends StateNotifier<bool> {
  AutoSaveExpenseNotifier(this._prefs) : super(_prefs.getBool(keyAutoSaveExpense) ?? false);
  final SharedPreferences _prefs;

  void set(bool value) {
    _prefs.setBool(keyAutoSaveExpense, value);
    state = value;
  }
}

/// «Guardar dónde pagaste» (Ajustes, Android). Apagado por defecto. Encendido, al detectar un
/// gasto el lector nativo toma la ubicación de ese momento (necesita «Permitir todo el tiempo») y
/// la pasa en la cola como `{"action": "location", "id": …}`. En iPhone la toma Atajos
/// («Obtener ubicación actual»). El código nativo lee `flutter.migasto_save_payment_location`.
const keySavePaymentLocation = 'migasto_save_payment_location';

final savePaymentLocationProvider = StateNotifierProvider<SavePaymentLocationNotifier, bool>((ref) {
  return SavePaymentLocationNotifier(ref.read(sharedPreferencesProvider));
});

class SavePaymentLocationNotifier extends StateNotifier<bool> {
  SavePaymentLocationNotifier(this._prefs) : super(_prefs.getBool(keySavePaymentLocation) ?? false);
  final SharedPreferences _prefs;

  void set(bool value) {
    _prefs.setBool(keySavePaymentLocation, value);
    state = value;
  }
}

/// Si el usuario ocultó los montos (botón del ojo en Resumen). Se recuerda entre aperturas.
const keyBalanceHidden = 'migasto_balance_hidden';

final balanceHiddenProvider = StateNotifierProvider<BalanceHiddenNotifier, bool>((ref) {
  return BalanceHiddenNotifier(ref.read(sharedPreferencesProvider));
});

class BalanceHiddenNotifier extends StateNotifier<bool> {
  BalanceHiddenNotifier(this._prefs) : super(_prefs.getBool(keyBalanceHidden) ?? false);
  final SharedPreferences _prefs;

  void toggle() {
    state = !state;
    _prefs.setBool(keyBalanceHidden, state);
  }
}

/// Fecha del último respaldo creado (o `null` si nunca se hizo uno).
const keyLastBackup = 'migasto_last_backup';

final lastBackupProvider = StateProvider<DateTime?>((ref) {
  final raw = ref.read(sharedPreferencesProvider).getString(keyLastBackup);
  return raw == null ? null : DateTime.tryParse(raw)?.toLocal();
});

/// Alias de personas y comercios (clave: `aliasKey`). El código nativo lee la misma
/// clave (`flutter.migasto_aliases_v1`) para mostrar el alias en la ventana flotante.
final aliasesProvider = StateNotifierProvider<AliasesNotifier, Map<String, String>>((ref) {
  return AliasesNotifier(ref.read(expenseRepositoryProvider));
});

class AliasesNotifier extends StateNotifier<Map<String, String>> {
  AliasesNotifier(this._repo) : super(_repo.getAllAliases());
  final ExpenseRepository _repo;

  /// Un alias vacío quita el nombre guardado.
  Future<void> set(String merchant, String alias) async {
    final clean = alias.trim();
    if (clean.isEmpty || clean == merchant.trim()) return remove(merchant);
    await _repo.saveAlias(merchant, clean);
    state = {...state, aliasKey(merchant): clean};
  }

  Future<void> remove(String merchant) async {
    await _repo.deleteAlias(merchant);
    state = Map.of(state)..remove(aliasKey(merchant));
  }

  /// Vuelve a leer del almacenamiento (después de restaurar un respaldo).
  void reload() => state = _repo.getAllAliases();
}

/// Categorías que creó el usuario (con su ícono). Se guardan en el teléfono.
const keyCustomCategories = 'migasto_custom_categories_v1';

final customCategoriesProvider =
    StateNotifierProvider<CustomCategoriesNotifier, List<CategoriaPropia>>((ref) {
  return CustomCategoriesNotifier(ref.read(sharedPreferencesProvider));
});

class CustomCategoriesNotifier extends StateNotifier<List<CategoriaPropia>> {
  CustomCategoriesNotifier(this._prefs) : super(_load(_prefs));
  final SharedPreferences _prefs;

  static List<CategoriaPropia> _load(SharedPreferences prefs) {
    final raw = prefs.getString(keyCustomCategories);
    if (raw == null) return const [];
    try {
      return categoriasPropiasDesdeJson(jsonDecode(raw));
    } catch (_) {
      return const [];
    }
  }

  Future<void> _save() =>
      _prefs.setString(keyCustomCategories, jsonEncode(state.map((c) => c.toJson()).toList()));

  /// Crea una categoría. Si ya hay una con el mismo nombre para ese tipo, devuelve esa.
  Future<CategoriaPropia> add(String nombre, String icono, TipoMovimiento tipo) async {
    final clean = nombre.trim();
    final key = clean.toLowerCase();
    for (final c in state) {
      if (c.tipo == tipo && c.nombre.toLowerCase() == key) return c;
    }
    final nueva = CategoriaPropia(id: const Uuid().v4(), nombre: clean, icono: icono, tipo: tipo);
    state = [...state, nueva];
    await _save();
    return nueva;
  }

  /// Borra la categoría; los movimientos que la usaban se ven como Otros.
  Future<void> remove(String id) async {
    state = state.where((c) => c.id != id).toList();
    await _save();
  }

  /// Agrega las de un respaldo que todavía no están (por id); no pisa las tuyas.
  Future<void> merge(List<CategoriaPropia> others) async {
    final ids = state.map((c) => c.id).toSet();
    final nuevas = others.where((c) => !ids.contains(c.id)).toList();
    if (nuevas.isEmpty) return;
    state = [...state, ...nuevas];
    await _save();
  }
}

// 7. Expenses State Notifier Provider
final expensesStateProvider = StateNotifierProvider<ExpensesNotifier, List<Movimiento>>((ref) {
  final repo = ref.read(expenseRepositoryProvider);
  return ExpensesNotifier(repo, ref);
});

class ExpensesNotifier extends StateNotifier<List<Movimiento>>
    with WidgetsBindingObserver {
  final ExpenseRepository _repo;
  final Ref _ref;
  static const _channel = MethodChannel('com.example.mi_gasto/accessibility');
  final _uuid = const Uuid();

  ExpensesNotifier(this._repo, this._ref) : super([]) {
    _boot();
    _initChannel();
    try {
      WidgetsBinding.instance.addObserver(this);
    } catch (_) {
      // Sin binding (algunas pruebas): no hay ciclo de vida que escuchar.
    }
  }

  /// Vuelve a leer los movimientos (p. ej. al encender o apagar los de ejemplo).
  Future<void> reload() => _loadExpenses();

  Future<void> _boot() async {
    await _loadExpenses();
    await drainNativeQueue();
    await _loadSharedCapture();
  }

  /// Una captura que se compartió a MiGasto (Android): el texto llega leído por el teléfono con
  /// su lugar en la imagen y aquí se interpreta, como en el iPhone. En iPhone no hay nada que
  /// recoger (tiene su propia extensión).
  Future<void> _loadSharedCapture() async {
    String? raw;
    try {
      raw = await _channel.invokeMethod<String>('takeSharedCapture');
    } catch (_) {
      return;
    }
    if (raw == null || raw.isEmpty || !mounted) return;
    final boxes = <ReceiptBox>[];
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      for (final b in (decoded['boxes'] as List? ?? const [])) {
        boxes.add(ReceiptBox.fromJson((b as Map).cast<String, dynamic>()));
      }
    } catch (_) {}
    final reader = await (_reader ??= PaymentReader.fromAsset().then<PaymentReader?>((r) => r).catchError((_) => null));
    final lines = ReceiptLayout.lines(ReceiptLayout.rows(boxes));
    if (!mounted) return;
    _ref.read(pendingCaptureProvider.notifier).state =
        CaptureDraft(parsed: reader?.parseReceipt(boxes), rawText: lines.join(' '));
  }

  /// Guarda lo que el usuario confirmó de una captura. `false` si ya estaba (mismo monto, app y
  /// tipo hace menos de 2 minutos: la lectura de pantalla lo registró antes).
  Future<bool> addFromCapture(Map<String, dynamic> item) async {
    final before = state.length;
    await _ingestNative(item);
    return state.length > before;
  }

  @override
  // ignore: avoid_renaming_method_parameters
  void didChangeAppLifecycleState(AppLifecycleState lifecycleState) {
    if (lifecycleState == AppLifecycleState.resumed) {
      drainNativeQueue();
      _loadSharedCapture();
    }
  }

  @override
  void dispose() {
    try {
      WidgetsBinding.instance.removeObserver(this);
    } catch (_) {}
    super.dispose();
  }

  /// Guarda los pagos que el código nativo detectó (incluso con la app cerrada) y completa
  /// los cargos en dólares que esperaban el tipo de cambio.
  Future<void> drainNativeQueue() async {
    await _drainQueue();
    if (mounted) await _fillMissingRates();
  }

  Future<void> _drainQueue() async {
    String? raw;
    try {
      raw = await _channel.invokeMethod<String>('takeNativeQueue');
    } catch (_) {
      return; // plataforma sin código nativo de detección
    }
    if (raw == null || raw.isEmpty) return;

    List<dynamic> items;
    try {
      items = jsonDecode(raw) as List<dynamic>;
    } catch (_) {
      return;
    }
    for (final item in items) {
      if (!mounted) return;
      await _ingestNative(item as Map<String, dynamic>);
    }
  }

  Future<void> _ingestNative(Map<String, dynamic> item) async {
    // Orden de los botones del aviso: confirmar o descartar un ingreso pendiente.
    final action = item['action'];
    if (action is String) {
      final id = item['id'];
      if (id is! String) return;
      // Si la lista aún no cargó en memoria, se recarga antes de buscar el movimiento.
      if (!state.any((e) => e.id == id)) await _loadExpenses();
      if (action == 'confirm') await confirmMovimiento(id);
      if (action == 'discard') await deleteExpense(id);
      if (action == 'location') await _addPaymentLocation(id, item);
      if (action == 'category') await _setPickedCategory(id, item['category']);
      return;
    }

    final rawAmount = (item['amount'] as num).toDouble();
    final peer = (item['peer'] as String?) ?? 'Desconocido';
    // Un cargo en dólares se pasa a soles con el tipo de cambio del día y queda por confirmar.
    final moneda = item['currency'] is String && item['currency'] != 'PEN' ? item['currency'] as String : null;
    final tipoCambio = moneda == null ? null : await _ref.read(exchangeRateServiceProvider).usdToPen();
    final amount = moneda == null ? rawAmount : (tipoCambio == null ? 0.0 : _round2(rawAmount * tipoCambio));
    final providerStr = (item['provider'] as String?) ?? 'otro';
    final rawText = (item['rawText'] as String?) ?? '';
    final tipo = item['type'] == 'ingreso' ? TipoMovimiento.ingreso : TipoMovimiento.gasto;
    final confirmed = item['confirmed'] == true && moneda == null;
    final at = DateTime.fromMillisecondsSinceEpoch(
        (item['at'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch);
    final source = PaymentSource.values.firstWhere(
      (s) => s.name == providerStr,
      orElse: () => PaymentSource.otro,
    );

    // Un pago que llegó por dos vías cuenta una sola vez. Lo que viene de Android ya pasó por
    // los frenos nativos (que sí distinguen dos yapes iguales seguidos), así que no se repite
    // aquí: de lo contrario el segundo yape del mismo monto se perdía en silencio. Lo que se
    // recuperó al reconectarse el lector ('android_recuperado') sí se compara: pudo llegar
    // antes por accesibilidad.
    final fromAndroid = item['origin'] == 'android';
    if (!fromAndroid) {
      final repeated = moneda == null
          ? isDuplicateMovement(state, amount: amount, source: source, date: at, tipo: tipo)
          : state.any((m) =>
              m.moneda == moneda &&
              m.source == source &&
              m.tipo == tipo &&
              ((m.montoOriginal ?? -1) - rawAmount).abs() < 0.005 &&
              m.date.difference(at).abs() <= duplicateWindow);
      if (repeated) return;
    }

    final canal = switch (item['channel']) {
      'wallet' => CanalMovimiento.wallet,
      'captura' => CanalMovimiento.captura,
      _ => CanalMovimiento.notificacion,
    };
    final card = (item['card'] as String?)?.trim();
    // La categoría elegida en la captura se respeta si corresponde al tipo.
    final chosen = Categoria.values.where((c) => c.name == item['category']).firstOrNull;
    final category = (chosen != null && chosen.esDeIngreso == (tipo == TipoMovimiento.ingreso))
        ? chosen
        : await _categoryFor(tipo, rawText, peer);
    final movimiento = Movimiento(
      id: (item['id'] as String?) ?? _uuid.v4(),
      amount: amount,
      merchant: peer,
      // En Yape, Plin y transferencias el nombre del aviso es a quién se pagó; el comercio
      // empieza igual y el usuario lo cambia al editar.
      pagadoA: source.pagaAPersonas && peer != 'Desconocido' ? peer : null,
      category: category,
      source: source,
      date: at,
      tipo: tipo,
      canal: canal,
      estado: confirmed ? EstadoMovimiento.confirmado : EstadoMovimiento.pendiente,
      tarjeta: (card == null || card.isEmpty) ? null : card,
      latitud: (item['latitude'] as num?)?.toDouble(),
      longitud: (item['longitude'] as num?)?.toDouble(),
      precision: (item['accuracy'] as num?)?.toDouble(),
      lugar: item['place'] as String?,
      notes: await _destinationNote(rawText),
      textoOriginal: rawText,
      entreMisCuentas: await _entreMisCuentas(rawText, peer),
      moneda: moneda,
      montoOriginal: moneda == null ? null : rawAmount,
      tipoCambio: tipoCambio,
    );
    await _repo.saveExpense(movimiento);
    if (!mounted) return;
    state = [movimiento, ...state]..sort((a, b) => b.date.compareTo(a.date));
  }

  static double _round2(double v) => (v * 100).roundToDouble() / 100;

  /// La categoría que el usuario tocó en la ventana flotante (Android). Se ignora si no es del
  /// mismo tipo que el movimiento (una de ingreso en un gasto).
  Future<void> _setPickedCategory(String id, Object? name) async {
    final chosen = Categoria.values.where((c) => c.name == name).firstOrNull;
    final m = state.where((e) => e.id == id).firstOrNull;
    if (chosen == null || m == null || chosen.esDeIngreso != m.esIngreso) return;
    await changeCategory(id, chosen);
  }

  /// Dónde se hizo el gasto [id] (Android, «Guardar dónde pagaste»). Si el usuario ya puso una
  /// ubicación a mano, se respeta; si descartó el gasto, no hay nada que completar.
  Future<void> _addPaymentLocation(String id, Map<String, dynamic> item) async {
    final lat = (item['latitude'] as num?)?.toDouble();
    final lng = (item['longitude'] as num?)?.toDouble();
    if (lat == null || lng == null) return;
    final m = state.where((e) => e.id == id).firstOrNull;
    if (m == null || m.tieneUbicacion || !m.esGasto) return;
    final place = await _ref.read(locationServiceProvider).addressOf(lat, lng);
    await updateExpense(m.copyWith(
      latitud: lat,
      longitud: lng,
      precision: (item['accuracy'] as num?)?.toDouble(),
      lugar: place,
    ));
  }

  /// Cargos en dólares guardados sin tipo de cambio (no había internet): se completan apenas
  /// se consigue uno.
  Future<void> _fillMissingRates() async {
    final missing = state.where((m) => m.moneda != null && m.montoOriginal != null && m.tipoCambio == null).toList();
    if (missing.isEmpty) return;
    final rate = await _ref.read(exchangeRateServiceProvider).usdToPen();
    if (rate == null || !mounted) return;
    for (final m in missing) {
      await updateExpense(m.copyWith(amount: _round2(m.montoOriginal! * rate), tipoCambio: rate));
    }
  }

  /// Lector de reglas para reconocer transferencias entre cuentas propias (se carga una vez).
  static Future<PaymentReader?>? _reader;

  /// «Destino: Plin» si la constancia dice a qué billetera o banco llegó el dinero (un yape a
  /// un Plin); vacío si no.
  Future<String> _destinationNote(String rawText) async {
    if (rawText.isEmpty) return '';
    final reader = await (_reader ??= PaymentReader.fromAsset().then<PaymentReader?>((r) => r).catchError((_) => null));
    final destination = reader?.destination(rawText);
    return destination == null ? '' : 'Destino: $destination';
  }

  /// Si un pago es entre cuentas del propio usuario: lo dice el texto («a tu cuenta») o el
  /// nombre del pago es el del perfil.
  Future<bool> _entreMisCuentas(String rawText, String peer) async {
    if (esMismoTitular(peer, _ref.read(profileNameProvider))) return true;
    if (rawText.isEmpty) return false;
    final reader = await (_reader ??= PaymentReader.fromAsset().then<PaymentReader?>((r) => r).catchError((_) => null));
    return reader?.isOwnTransfer(rawText) ?? false;
  }

  Future<Categoria> _categoryFor(TipoMovimiento tipo, String rawText, String peer) async {
    if (tipo == TipoMovimiento.ingreso) {
      return NlpClassifierService.classifyIncome(rawText, peer);
    }
    // 1. Categoría aprendida de los cambios del usuario para este comercio
    final learned = await _repo.getCategoryOverride(peer);
    if (learned != null && !learned.esDeIngreso) return learned;
    // 2. Reglas por palabras clave
    return NlpClassifierService.classify(rawText, peer);
  }

  Future<void> _loadExpenses() async {
    final list = await _repo.getExpenses();

    // Solo en debug: movimientos de ejemplo que NO se guardan en la base.
    if (debugMockEnabled(_ref.read(sharedPreferencesProvider))) {
      list.addAll(buildDebugMockMovements(DateTime.now()));
    }

    list.sort((a, b) => b.date.compareTo(a.date));
    if (mounted) {
      state = list;
    }
  }

  void _initChannel() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onTransactionDetected') {
        final map = call.arguments as Map;
        final amount = (map['amount'] as num).toDouble();
        final peerName = map['peerName'] as String;
        final providerStr = map['provider'] as String;
        final rawText = map['rawText'] as String;
        final tipoStr = (map['type'] as String?) ?? 'gasto';

        // Check if provider is enabled
        final activeProviders = _ref.read(providersEnabledProvider);
        if (activeProviders[providerStr] == true) {
          triggerIncomingPayment(
            amount: amount,
            merchant: peerName,
            providerStr: providerStr,
            rawText: rawText,
            tipoStr: tipoStr,
          );
        }
      } else if (call.method == 'onTransactionSaved') {
        drainNativeQueue();
      } else if (call.method == 'onSharedCapture') {
        _loadSharedCapture();
      }
    });
  }

  /// Un pago detectado. Los gastos quedan como aviso hasta que el usuario toque
  /// Guardar o Descartar. Los ingresos se guardan como pendientes y esperan la
  /// confirmación del usuario.
  Future<void> triggerIncomingPayment({
    required double amount,
    required String merchant,
    required String providerStr,
    required String rawText,
    String tipoStr = 'gasto',
    CanalMovimiento canal = CanalMovimiento.notificacion,
  }) async {
    final source = PaymentSource.values.firstWhere(
      (s) => s.name == providerStr,
      orElse: () => PaymentSource.otro,
    );
    final tipo = tipoStr == 'ingreso' ? TipoMovimiento.ingreso : TipoMovimiento.gasto;
    final now = DateTime.now();

    // Regla de duplicados: mismo monto y fuente dentro de 2 minutos.
    final pendingNow = _ref.read(pendingExpenseProvider);
    if (isDuplicateMovement(
      [...state, if (pendingNow != null) pendingNow],
      amount: amount,
      source: source,
      date: now,
      tipo: tipo,
    )) {
      return;
    }

    final predicted = await _categoryFor(tipo, rawText, merchant);

    final movimiento = Movimiento(
      id: _uuid.v4(),
      amount: amount,
      merchant: merchant,
      category: predicted,
      source: source,
      date: now,
      tipo: tipo,
      canal: canal,
      estado: EstadoMovimiento.pendiente,
      textoOriginal: rawText,
      entreMisCuentas: await _entreMisCuentas(rawText, merchant),
    );

    if (tipo == TipoMovimiento.ingreso) {
      if (_ref.read(autoSaveIncomeProvider)) {
        // El usuario pidió guardar los ingresos solos.
        final saved = movimiento.copyWith(estado: EstadoMovimiento.confirmado);
        await _repo.saveExpense(saved);
        state = [saved, ...state]..sort((a, b) => b.date.compareTo(a.date));
        return;
      }
      // Por defecto un ingreso no se guarda solo como confirmado, pero sí queda
      // en la lista "Por confirmar" aunque se ignore el aviso.
      await _repo.saveExpense(movimiento);
      state = [movimiento, ...state]..sort((a, b) => b.date.compareTo(a.date));
    }
    _ref.read(pendingExpenseProvider.notifier).state = movimiento;
  }

  Future<void> confirmPendingExpense(Categoria finalCategory, String notes) async {
    final pending = _ref.read(pendingExpenseProvider);
    if (pending == null) return;

    final confirmed = pending.copyWith(
      category: finalCategory,
      notes: notes,
      estado: EstadoMovimiento.confirmado,
    );

    // Save learning preference
    await _repo.saveCategoryOverride(pending.merchant, finalCategory);

    // Save to database
    await _repo.saveExpense(confirmed);

    // Update local state (reemplaza el pendiente si ya estaba guardado)
    state = [confirmed, ...state.where((e) => e.id != confirmed.id)]
      ..sort((a, b) => b.date.compareTo(a.date));

    // Clear pending alerts
    _ref.read(pendingExpenseProvider.notifier).state = null;
  }

  /// Cambia el pago detectado que se está mostrando (monto, comercio, categoría, nota).
  void updatePending(Movimiento updated) {
    _ref.read(pendingExpenseProvider.notifier).state = updated;
  }

  /// Cierra el aviso sin guardar. Un ingreso ya guardado como pendiente se queda
  /// en "Por confirmar".
  void discardPendingExpense() {
    _ref.read(pendingExpenseProvider.notifier).state = null;
  }

  Future<void> addManualExpense(double amount, String merchant, Categoria category) {
    return addManualMovimiento(
      tipo: TipoMovimiento.gasto,
      amount: amount,
      merchant: merchant,
      category: category,
    );
  }

  Future<void> addManualMovimiento({
    required TipoMovimiento tipo,
    required double amount,
    required String merchant,
    required Categoria category,
    String? categoriaPropia,
    PaymentSource source = PaymentSource.manual,
  }) async {
    final movimiento = Movimiento(
      id: _uuid.v4(),
      amount: amount,
      merchant: merchant,
      category: category,
      categoriaPropia: categoriaPropia,
      source: source,
      date: DateTime.now(),
      tipo: tipo,
      canal: CanalMovimiento.manual,
      estado: EstadoMovimiento.confirmado,
      notes: 'Registro manual',
    );
    await _repo.saveExpense(movimiento);
    state = [movimiento, ...state]..sort((a, b) => b.date.compareTo(a.date));
  }

  /// Confirma un ingreso que estaba en "Por confirmar".
  Future<void> confirmMovimiento(String id, {Categoria? category}) async {
    final current = state.where((e) => e.id == id).firstOrNull;
    if (current == null) return;
    await updateExpense(current.copyWith(
      category: category,
      estado: EstadoMovimiento.confirmado,
    ));
  }

  Future<void> deleteExpense(String id) async {
    await _repo.deleteExpense(id);
    state = state.where((e) => e.id != id).toList();
  }

  // ------------------------------------------------------------ respaldo

  /// Todo lo que va en un respaldo: movimientos, presupuesto y categorías aprendidas.
  BackupContents contenidoDeRespaldo() => BackupContents(
        movimientos: List.of(state),
        presupuesto: _repo.getBudget(),
        aprendidas: _repo.getAllCategoryOverrides(),
        alias: _repo.getAllAliases(),
        categoriasPropias: _ref.read(customCategoriesProvider),
        creado: DateTime.now().toUtc(),
      );

  /// Cuántos movimientos de [contents] no están todavía en la app.
  int cuantosSonNuevos(BackupContents contents) {
    final existentes = state.map((m) => m.id).toSet();
    return contents.movimientos.where((m) => !existentes.contains(m.id)).length;
  }

  /// Restaura un respaldo sin borrar nada de lo que ya hay: agrega los movimientos
  /// que faltan (los que ya están, por id, se dejan como están), recupera las
  /// categorías aprendidas y el presupuesto. Devuelve cuántos movimientos agregó.
  Future<int> restaurarRespaldo(BackupContents contents) async {
    final existentes = state.map((m) => m.id).toSet();
    final nuevos = contents.movimientos.where((m) => !existentes.contains(m.id)).toList();
    for (final m in nuevos) {
      await _repo.saveExpense(m);
    }
    contents.aprendidas.forEach((merchant, name) {
      final category = Categoria.values.where((c) => c.name == name).firstOrNull;
      if (category != null) _repo.saveCategoryOverride(merchant, category);
    });
    // Los alias del respaldo se agregan; si ya tenías uno para el mismo nombre, se queda el tuyo.
    final propios = _repo.getAllAliases();
    for (final e in contents.alias.entries) {
      if (!propios.containsKey(e.key)) await _repo.saveAlias(e.key, e.value);
    }
    _ref.read(aliasesProvider.notifier).reload();
    await _ref.read(customCategoriesProvider.notifier).merge(contents.categoriasPropias);
    await _repo.saveBudget(contents.presupuesto);
    _ref.read(budgetProvider.notifier).state = contents.presupuesto;
    if (mounted && nuevos.isNotEmpty) {
      state = [...nuevos, ...state]..sort((a, b) => b.date.compareTo(a.date));
    }
    return nuevos.length;
  }

  /// Vuelve a guardar un movimiento eliminado, con su mismo id (para "Deshacer").
  Future<void> restoreExpense(Movimiento expense) async {
    if (state.any((e) => e.id == expense.id)) return;
    await _repo.saveExpense(expense);
    state = [expense, ...state]..sort((a, b) => b.date.compareTo(a.date));
  }

  /// Guarda dónde se hizo el pago.
  Future<void> setLocation(String id, CapturedLocation location) async {
    final current = state.where((e) => e.id == id).firstOrNull;
    if (current == null) return;
    await updateExpense(current.copyWith(
      latitud: location.latitude,
      longitud: location.longitude,
      precision: location.accuracy,
      lugar: location.place,
    ));
  }

  /// Quita la ubicación de un solo movimiento.
  Future<void> removeLocation(String id) async {
    final current = state.where((e) => e.id == id).firstOrNull;
    if (current == null) return;
    await updateExpense(current.copyWith(quitarUbicacion: true));
  }

  /// Borra todas las ubicaciones; los movimientos se mantienen.
  Future<void> clearAllLocations() async {
    for (final m in state.where((e) => e.tieneUbicacion || e.lugar != null)) {
      await _repo.updateExpense(m.copyWith(quitarUbicacion: true));
    }
    state = [for (final m in state) m.copyWith(quitarUbicacion: true)];
  }

  /// Cambia la categoría de un movimiento. Con [remember], la app la recuerda
  /// para ese comercio y la aplica a los pagos anteriores de los gastos.
  ///
  /// [propia] es el id de una categoría propia: en ese caso [category] es la de siempre que
  /// le corresponde y lo que la app recuerda para los pagos futuros no cambia (solo aprende
  /// las categorías de siempre).
  Future<void> changeCategory(String id, Categoria category,
      {bool remember = false, String? propia}) async {
    final current = state.where((e) => e.id == id).firstOrNull;
    if (current == null) return;
    await updateExpense(current.copyWith(category: category, categoriaPropia: propia));
    if (!remember || current.esIngreso) return;

    if (propia == null) await _repo.saveCategoryOverride(current.merchant, category);
    final key = current.merchant.toLowerCase().trim();
    for (final m in state.where((e) =>
        e.esGasto &&
        e.id != id &&
        e.merchant.toLowerCase().trim() == key &&
        (e.category != category || e.categoriaPropia != propia))) {
      await updateExpense(m.copyWith(category: category, categoriaPropia: propia));
    }
  }

  Future<void> updateExpense(Movimiento updated) async {
    await _repo.updateExpense(updated);
    state = state.map((e) => e.id == updated.id ? updated : e).toList();
  }

  Future<void> updateBudget(double newBudget) async {
    await _repo.saveBudget(newBudget);
    _ref.read(budgetProvider.notifier).state = newBudget;
  }
}

// Ubicación del pago (solo cuando el usuario la pide)
final locationServiceProvider = Provider<LocationService>((ref) => DeviceLocationService());

// Checking Native Platform permissions helpers
final permissionsCheckerProvider = Provider((ref) {
  const channel = MethodChannel('com.example.mi_gasto/accessibility');

  return PermissionsChecker(channel);
});

class PermissionsChecker {
  final MethodChannel _channel;

  PermissionsChecker(this._channel);

  Future<bool> isAccessibilityEnabled() async {
    try {
      final bool? result = await _channel.invokeMethod('isAccessibilityServiceEnabled');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> openAccessibilitySettings() async {
    try {
      await _channel.invokeMethod('openAccessibilitySettings');
    } catch (_) {
      // Ignore
    }
  }

  /// Acceso a notificaciones: la vía principal para leer los pagos.
  Future<bool> isNotificationListenerEnabled() async {
    try {
      final bool? result = await _channel.invokeMethod('isNotificationListenerEnabled');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> openNotificationListenerSettings() async {
    try {
      await _channel.invokeMethod('openNotificationListenerSettings');
    } catch (_) {
      // Ignore
    }
  }

  /// Las notificaciones de MiGasto están permitidas (Android 13 o más pide permiso).
  Future<bool> isPostNotificationsGranted() async {
    try {
      final bool? result = await _channel.invokeMethod('isPostNotificationsGranted');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  /// La primera vez pide el permiso; si ya se pidió, abre los ajustes de notificaciones.
  Future<void> requestPostNotifications() async {
    try {
      await _channel.invokeMethod('requestPostNotifications');
    } catch (_) {
      // Ignore
    }
  }

  /// La batería de la app está en "Sin restricciones".
  Future<bool> isBatteryUnrestricted() async {
    try {
      final bool? result = await _channel.invokeMethod('isBatteryUnrestricted');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Marca con su propio «inicio automático» (`xiaomi`, `huawei`, `oppo`, `vivo`), o `null`.
  Future<String?> autostartVendor() async {
    try {
      return await _channel.invokeMethod<String>('autostartVendor');
    } catch (_) {
      return null;
    }
  }

  /// Abre el inicio automático de la marca (o la ficha de la app si no lo encuentra).
  Future<void> openAutostartSettings() async {
    try {
      await _channel.invokeMethod('openAutostartSettings');
    } catch (_) {}
  }

  /// La app se instaló desde un archivo en Android 13 o más: puede que haya que «Permitir
  /// ajustes restringidos» para activar la lectura.
  Future<bool> mayNeedRestrictedSettings() async {
    try {
      return await _channel.invokeMethod<bool>('mayNeedRestrictedSettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> openAppDetails() async {
    try {
      await _channel.invokeMethod('openAppDetails');
    } catch (_) {}
  }

  Future<void> openBatterySettings() async {
    try {
      await _channel.invokeMethod('openBatterySettings');
    } catch (_) {
      // Ignore
    }
  }

  Future<bool> isOverlayGranted() async {
    try {
      final bool? result = await _channel.invokeMethod('isOverlayPermissionGranted');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Ubicación «Permitir todo el tiempo», para «Guardar dónde pagaste» (Android).
  Future<bool> isBackgroundLocationGranted() async {
    try {
      return await _channel.invokeMethod<bool>('isBackgroundLocationGranted') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> requestBackgroundLocation() async {
    try {
      await _channel.invokeMethod('requestBackgroundLocation');
    } catch (_) {
      // Sin canal (pruebas): nada que pedir.
    }
  }

  Future<void> requestOverlayPermission() async {
    try {
      await _channel.invokeMethod('requestOverlayPermission');
    } catch (_) {
      // Ignore
    }
  }

  /// Pide permiso para avisar "S/ 25.50 en Tambo" después de un pago (iPhone).
  Future<bool> requestNotificationPermission() async {
    try {
      return await _channel.invokeMethod<bool>('requestNotificationPermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Solo en desarrollo (iPhone): deja un pago en la cola nativa, como lo haría Atajos.
  Future<bool> debugEnqueue(Map<String, Object?> item) async {
    try {
      return await _channel.invokeMethod<bool>('debugEnqueue', item) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Abre la app Atajos (iPhone).
  Future<void> openShortcuts() async {
    try {
      await _channel.invokeMethod('openShortcuts');
    } catch (_) {
      // Ignore
    }
  }

  /// Modo captura (Android): los textos que guardó el código nativo.
  Future<String> readCaptureLog() async {
    try {
      return await _channel.invokeMethod<String>('readCaptureLog') ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> clearCaptureLog() async {
    try {
      await _channel.invokeMethod('clearCaptureLog');
    } catch (_) {
      // Ignore
    }
  }

  Future<void> simulateNotification(String text) async {
    try {
      await _channel.invokeMethod('simulateNotification', {'text': text});
    } catch (_) {
      // Ignore
    }
  }
}

// 8. Profile Name State Provider
final profileNameProvider = StateNotifierProvider<ProfileStringNotifier, String>((ref) {
  final prefs = ref.read(sharedPreferencesProvider);
  return ProfileStringNotifier(prefs, 'profile_name', '');
});

// 9. Profile Email State Provider
final profileEmailProvider = StateNotifierProvider<ProfileStringNotifier, String>((ref) {
  final prefs = ref.read(sharedPreferencesProvider);
  return ProfileStringNotifier(prefs, 'profile_email', '');
});

class ProfileStringNotifier extends StateNotifier<String> {
  final SharedPreferences _prefs;
  final String _key;

  ProfileStringNotifier(this._prefs, this._key, String defaultValue)
      : super(_prefs.getString(_key) ?? defaultValue);

  Future<void> updateValue(String newValue) async {
    await _prefs.setString(_key, newValue);
    state = newValue;
  }
}

// 10. Passcode Security State Provider
final passcodeEnabledProvider = StateNotifierProvider<PasscodeNotifier, bool>((ref) {
  final prefs = ref.read(sharedPreferencesProvider);
  return PasscodeNotifier(prefs);
});

class PasscodeNotifier extends StateNotifier<bool> {
  final SharedPreferences _prefs;
  static const _key = 'migasto_passcode_enabled';

  PasscodeNotifier(this._prefs) : super(_prefs.getBool(_key) ?? false);

  Future<void> toggle() => setEnabled(!state);

  Future<void> setEnabled(bool value) async {
    await _prefs.setBool(_key, value);
    state = value;
  }
}


// ------------------------------------------------------------ permisos y batería

/// Estado de lo que necesita la lectura de pagos (solo Android).
class SetupStatus {
  const SetupStatus({
    this.notificationsOn = true,
    this.batteryUnrestricted = true,
    this.alertsOn = true,
    this.accessibilityOn = false,
    this.hiddenCount = 0,
    this.hiddenLastAt,
    this.hiddenApp = '',
  });

  final bool notificationsOn;
  final bool batteryUnrestricted;
  final bool alertsOn;

  /// «Lectura de pantalla» (Accesibilidad) activa.
  final bool accessibilityOn;

  /// Avisos que Android ocultó y que MiGasto no pudo leer (los anota el código nativo).
  final int hiddenCount;
  final DateTime? hiddenLastAt;
  final String hiddenApp;
}

/// Lo que anota Android de los avisos ocultos: `{"count": n, "last": ms, "app": "Yape"}`.
const keyHiddenNotifications = 'migasto_hidden_notifications';
const keyHiddenBannerDismissed = 'migasto_hidden_banner_dismissed_at';

/// Cuándo se tocó «Entendido» en el aviso de avisos ocultos.
final hiddenBannerDismissedProvider = StateProvider<DateTime?>((ref) {
  final raw = ref.read(sharedPreferencesProvider).getString(keyHiddenBannerDismissed);
  return raw == null ? null : DateTime.tryParse(raw);
});

const keyBatteryBannerDismissed = 'migasto_battery_banner_dismissed_at';
const keyAlertsBannerDismissed = 'migasto_alerts_banner_dismissed_at';

/// Mostrar el monto y el nombre en la pantalla bloqueada. Apagado por defecto; el código
/// nativo lee la misma clave (`flutter.migasto_show_amount_locked`).
const keyShowAmountLocked = 'migasto_show_amount_locked';

/// Vuelve a comprobar los permisos al abrir la app y al volver a ella (por ejemplo,
/// después de visitar los ajustes del teléfono). Arranca "todo bien" para no mostrar
/// un aviso falso mientras llega la primera respuesta.
class SetupStatusNotifier extends StateNotifier<SetupStatus> with WidgetsBindingObserver {
  SetupStatusNotifier(this._permissions, [this._prefs]) : super(const SetupStatus()) {
    refresh();
    try {
      WidgetsBinding.instance.addObserver(this);
    } catch (_) {
      // Sin binding (algunas pruebas).
    }
  }

  final PermissionsChecker _permissions;
  final SharedPreferences? _prefs;

  Future<void> refresh() async {
    final notifications = await _permissions.isNotificationListenerEnabled();
    final battery = await _permissions.isBatteryUnrestricted();
    final alerts = await _permissions.isPostNotificationsGranted();
    final accessibility = await _permissions.isAccessibilityEnabled();
    final hidden = await _readHidden();
    if (!mounted) return;
    state = SetupStatus(
      notificationsOn: notifications,
      batteryUnrestricted: battery,
      alertsOn: alerts,
      accessibilityOn: accessibility,
      hiddenCount: hidden.count,
      hiddenLastAt: hidden.last,
      hiddenApp: hidden.app,
    );
  }

  /// Lo escribe el código nativo: se recarga para no leer una copia vieja.
  Future<({int count, DateTime? last, String app})> _readHidden() async {
    final prefs = _prefs;
    if (prefs == null) return (count: 0, last: null, app: '');
    try {
      await prefs.reload();
      final raw = prefs.getString(keyHiddenNotifications);
      if (raw == null) return (count: 0, last: null, app: '');
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final last = (map['last'] as num?)?.toInt();
      return (
        count: (map['count'] as num?)?.toInt() ?? 0,
        last: last == null ? null : DateTime.fromMillisecondsSinceEpoch(last),
        app: (map['app'] as String?) ?? '',
      );
    } catch (_) {
      return (count: 0, last: null, app: '');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refresh();
  }

  @override
  void dispose() {
    try {
      WidgetsBinding.instance.removeObserver(this);
    } catch (_) {}
    super.dispose();
  }
}

final setupStatusProvider = StateNotifierProvider<SetupStatusNotifier, SetupStatus>((ref) {
  return SetupStatusNotifier(ref.read(permissionsCheckerProvider), ref.read(sharedPreferencesProvider));
});

/// Cuándo se tocó "Ahora no" en el aviso de batería.
final batteryBannerDismissedProvider = StateProvider<DateTime?>((ref) {
  final raw = ref.read(sharedPreferencesProvider).getString(keyBatteryBannerDismissed);
  return raw == null ? null : DateTime.tryParse(raw);
});

/// Cuándo se tocó "Ahora no" en el aviso de notificaciones apagadas.
final alertsBannerDismissedProvider = StateProvider<DateTime?>((ref) {
  final raw = ref.read(sharedPreferencesProvider).getString(keyAlertsBannerDismissed);
  return raw == null ? null : DateTime.tryParse(raw);
});

final showAmountLockedProvider = StateNotifierProvider<_BoolPrefNotifier, bool>((ref) {
  return _BoolPrefNotifier(ref.read(sharedPreferencesProvider), keyShowAmountLocked);
});

class _BoolPrefNotifier extends StateNotifier<bool> {
  _BoolPrefNotifier(this._prefs, this._key) : super(_prefs.getBool(_key) ?? false);
  final SharedPreferences _prefs;
  final String _key;

  void toggle() {
    _prefs.setBool(_key, !state);
    state = !state;
  }
}

/// Los avisos que hay que mostrar ahora (vacío en iPhone o si todo está bien).
final setupIssuesProvider = Provider<List<SetupIssue>>((ref) {
  final status = ref.watch(setupStatusProvider);
  return computeSetupIssues(
    isAndroid: defaultTargetPlatform == TargetPlatform.android,
    notificationsOn: status.notificationsOn,
    batteryUnrestricted: status.batteryUnrestricted,
    alertsOn: status.alertsOn,
    alertsDismissedAt: ref.watch(alertsBannerDismissedProvider),
    batteryDismissedAt: ref.watch(batteryBannerDismissedProvider),
    hiddenLastAt: status.hiddenLastAt,
    hiddenDismissedAt: ref.watch(hiddenBannerDismissedProvider),
  );
});

/// Cómo entró el usuario: `guest` (sin cuenta, datos solo en el teléfono) o `account`.
const authModeKey = 'auth_mode';

final authServiceProvider = Provider<AuthService>((ref) => FirebaseAuthService());

class AuthModeNotifier extends StateNotifier<String> {
  AuthModeNotifier(this._prefs) : super(_prefs.getString(authModeKey) ?? 'guest');
  final SharedPreferences _prefs;

  /// Marca la sesión como cuenta vinculada (o vuelve a invitado) y la recuerda.
  Future<void> set(String mode) async {
    await _prefs.setString(authModeKey, mode);
    state = mode;
  }
}

final authModeProvider = StateNotifierProvider<AuthModeNotifier, String>(
  (ref) => AuthModeNotifier(ref.read(sharedPreferencesProvider)),
);

final isGuestProvider = Provider<bool>((ref) => ref.watch(authModeProvider) == 'guest');

/// Mostrar el logo de cada comercio (se busca por internet con solo su sitio web).
/// En las pruebas viene apagado para que no salgan a la red.
const merchantLogosKey = 'migasto_merchant_logos';

class MerchantLogosNotifier extends StateNotifier<bool> {
  MerchantLogosNotifier(this._prefs)
      : super(_prefs.getBool(merchantLogosKey) ?? !_underTest());
  final SharedPreferences _prefs;

  static bool _underTest() {
    try {
      return Platform.environment.containsKey('FLUTTER_TEST');
    } catch (_) {
      return false;
    }
  }

  Future<void> set(bool value) async {
    await _prefs.setBool(merchantLogosKey, value);
    state = value;
  }
}

final merchantLogosProvider = StateNotifierProvider<MerchantLogosNotifier, bool>(
  (ref) => MerchantLogosNotifier(ref.read(sharedPreferencesProvider)),
);

/// Modo captura (Android): el código nativo guarda en el teléfono el texto de las
/// notificaciones y pantallas de las apps de pago, con lo que entendió el lector, para
/// escribir reglas con textos reales. Apagado por defecto; al apagarlo se borra lo guardado.
const captureModeKey = 'migasto_capture_mode';

class CaptureModeNotifier extends StateNotifier<bool> {
  CaptureModeNotifier(this._prefs, this._permissions) : super(_prefs.getBool(captureModeKey) ?? false);
  final SharedPreferences _prefs;
  final PermissionsChecker _permissions;

  Future<void> set(bool value) async {
    await _prefs.setBool(captureModeKey, value);
    if (!value) await _permissions.clearCaptureLog();
    state = value;
  }
}

final captureModeProvider = StateNotifierProvider<CaptureModeNotifier, bool>(
  (ref) => CaptureModeNotifier(ref.read(sharedPreferencesProvider), ref.read(permissionsCheckerProvider)),
);

/// Estilo de marcador elegido en Ajustes para todos los mapas de la app (`squircle`, `pill`, `crystal`).
const keyMapMarkerStyle = 'migasto_map_marker_style';

class MapMarkerStyleNotifier extends StateNotifier<MapMarkerStyle> {
  MapMarkerStyleNotifier(this._prefs)
      : super(MapMarkerStyle.fromKey(_prefs.getString(keyMapMarkerStyle)));
  final SharedPreferences _prefs;

  Future<void> set(MapMarkerStyle style) async {
    await _prefs.setString(keyMapMarkerStyle, style.key);
    state = style;
  }
}

final mapMarkerStyleProvider =
    StateNotifierProvider<MapMarkerStyleNotifier, MapMarkerStyle>(
  (ref) => MapMarkerStyleNotifier(ref.read(sharedPreferencesProvider)),
);

/// Tema oscuro del mapa (activado por defecto para integrarse con la interfaz de MiGasto).
const keyMapDarkTheme = 'migasto_map_dark_theme';

class MapDarkThemeNotifier extends StateNotifier<bool> {
  MapDarkThemeNotifier(this._prefs)
      : super(_prefs.getBool(keyMapDarkTheme) ?? true);
  final SharedPreferences _prefs;

  Future<void> set(bool value) async {
    await _prefs.setBool(keyMapDarkTheme, value);
    state = value;
  }
}

final mapDarkThemeProvider = StateNotifierProvider<MapDarkThemeNotifier, bool>(
  (ref) => MapDarkThemeNotifier(ref.read(sharedPreferencesProvider)),
);

/// Muestra el chip flotante superior `[ Comercio  -S/ monto ]` sobre los marcadores A y C.
const keyMapMarkerChip = 'migasto_map_marker_chip';

class MapMarkerChipNotifier extends StateNotifier<bool> {
  MapMarkerChipNotifier(this._prefs)
      : super(_prefs.getBool(keyMapMarkerChip) ?? true);
  final SharedPreferences _prefs;

  Future<void> set(bool value) async {
    await _prefs.setBool(keyMapMarkerChip, value);
    state = value;
  }
}

final mapMarkerChipProvider = StateNotifierProvider<MapMarkerChipNotifier, bool>(
  (ref) => MapMarkerChipNotifier(ref.read(sharedPreferencesProvider)),
);
