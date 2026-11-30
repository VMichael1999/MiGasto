import 'dart:io';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mi_gasto/data/datasource/local_database.dart';
import 'package:mi_gasto/data/services/exchange_rate_service.dart';
import 'package:mi_gasto/domain/duplicate_rule.dart';
import 'package:mi_gasto/data/services/nlp_classifier_service.dart';
import 'package:mi_gasto/domain/entities/movimiento.dart';
import 'package:mi_gasto/presentation/providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

Movimiento _m({
  double amount = 25.5,
  PaymentSource source = PaymentSource.yape,
  DateTime? date,
  TipoMovimiento tipo = TipoMovimiento.gasto,
}) =>
    Movimiento(
      id: 'x',
      amount: amount,
      merchant: 'Tambo',
      category: Categoria.compras,
      source: source,
      date: date ?? DateTime(2026, 9, 27, 12, 41),
      tipo: tipo,
    );

void main() {
  setUpAll(() {
    NlpClassifierService.configure(
        File('assets/category_rules.json').readAsStringSync());
  });

  group('Regla de duplicados', () {
    final base = DateTime(2026, 9, 27, 12, 41);

    test('mismo monto y fuente a 1 minuto es duplicado', () {
      expect(
        isDuplicateMovement([_m(date: base)],
            amount: 25.5,
            source: PaymentSource.yape,
            date: base.add(const Duration(minutes: 1))),
        isTrue,
      );
    });

    test('a más de 2 minutos no es duplicado', () {
      expect(
        isDuplicateMovement([_m(date: base)],
            amount: 25.5,
            source: PaymentSource.yape,
            date: base.add(const Duration(minutes: 3))),
        isFalse,
      );
    });

    test('otra fuente u otro monto no es duplicado', () {
      expect(
        isDuplicateMovement([_m(date: base)],
            amount: 25.5, source: PaymentSource.plin, date: base),
        isFalse,
      );
      expect(
        isDuplicateMovement([_m(date: base)],
            amount: 30, source: PaymentSource.yape, date: base),
        isFalse,
      );
    });
  });

  group('Migración de registros anteriores', () {
    test('un gasto viejo se lee como gasto confirmado por notificación', () async {
      SharedPreferences.setMockInitialValues({
        'migasto_fallback_expenses': jsonEncode([
          {
            'id': 'a',
            'amount': 25.5,
            'merchant': 'Tambo',
            'category': 'compras',
            'source': 'yape',
            'date': '2026-09-27T12:41:00.000',
            'notes': 'Yapeaste S/ 25.50 a Tambo',
            'isConfirmed': true,
          },
          {
            'id': 'b',
            'amount': 10,
            'merchant': 'Efectivo',
            'category': 'otros',
            'source': 'manual',
            'date': '2026-09-26T10:00:00.000',
            'notes': 'Registro manual',
            'isConfirmed': false,
          },
        ]),
      });
      final prefs = await SharedPreferences.getInstance();
      final list = await DatabaseManager(prefs).getExpenses();

      final a = list.firstWhere((e) => e.id == 'a');
      expect(a.tipo, TipoMovimiento.gasto);
      expect(a.estado, EstadoMovimiento.confirmado);
      expect(a.canal, CanalMovimiento.notificacion);
      expect(a.textoOriginal, 'Yapeaste S/ 25.50 a Tambo');

      final b = list.firstWhere((e) => e.id == 'b');
      expect(b.estado, EstadoMovimiento.pendiente);
      expect(b.canal, CanalMovimiento.manual);
      expect(b.textoOriginal, '');
    });

    test('los campos nuevos se guardan y se leen', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = DatabaseManager(prefs);
      await db.saveExpense(Movimiento(
        id: 'c',
        amount: 180,
        merchant: 'Venta de bicicleta',
        category: Categoria.venta,
        source: PaymentSource.yape,
        date: DateTime(2026, 9, 27, 13, 5),
        tipo: TipoMovimiento.ingreso,
        canal: CanalMovimiento.manual,
        estado: EstadoMovimiento.confirmado,
        tarjeta: 'Visa BBVA ···4821',
        latitud: -12.09,
        longitud: -77.03,
        precision: 15,
        lugar: 'Av. Arequipa 3120, San Isidro',
        textoOriginal: 'texto',
      ));
      final read = (await db.getExpenses()).single;
      expect(read.tipo, TipoMovimiento.ingreso);
      expect(read.category, Categoria.venta);
      expect(read.tarjeta, 'Visa BBVA ···4821');
      expect(read.latitud, -12.09);
      expect(read.precision, 15);
      expect(read.lugar, 'Av. Arequipa 3120, San Isidro');
    });
  });

  group('Ingresos', () {
    late ProviderContainer container;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      await container.read(localDatabaseProvider).init();
      container.read(expensesStateProvider.notifier);
      await Future.delayed(const Duration(milliseconds: 50));
    });

    tearDown(() => container.dispose());

    test('apagado por defecto: el interruptor de ingresos automáticos', () {
      expect(container.read(autoSaveIncomeProvider), isFalse);
    });

    test('apagado por defecto: «Guardar gastos solos», con la clave que lee Android', () async {
      expect(container.read(autoSaveExpenseProvider), isFalse);
      container.read(autoSaveExpenseProvider.notifier).set(true);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('migasto_auto_save_expense'), isTrue);
    });

    test('con "Guardar ingresos automáticamente" el ingreso queda confirmado', () async {
      container.read(autoSaveIncomeProvider.notifier).set(true);
      final notifier = container.read(expensesStateProvider.notifier);
      await notifier.triggerIncomingPayment(
        amount: 15,
        merchant: 'Juan Pérez',
        providerStr: 'yape',
        rawText: 'Juan Pérez te yapeó S/ 15.00',
        tipoStr: 'ingreso',
      );

      final list = container.read(expensesStateProvider);
      expect(list, hasLength(1));
      expect(list.single.estado, EstadoMovimiento.confirmado);
      expect(container.read(pendingExpenseProvider), isNull);
      // Y la preferencia llega a la clave que lee el código nativo.
      final prefs = container.read(sharedPreferencesProvider);
      expect(prefs.getBool(keyAutoSaveIncome), isTrue);
    });

    test('un ingreso detectado queda pendiente y no cuenta como confirmado', () async {
      final notifier = container.read(expensesStateProvider.notifier);
      await notifier.triggerIncomingPayment(
        amount: 15,
        merchant: 'Juan Pérez',
        providerStr: 'yape',
        rawText: 'Juan Pérez te yapeó S/ 15.00',
        tipoStr: 'ingreso',
      );

      final list = container.read(expensesStateProvider);
      expect(list, hasLength(1));
      expect(list.single.tipo, TipoMovimiento.ingreso);
      expect(list.single.estado, EstadoMovimiento.pendiente);
      expect(list.single.category, Categoria.transferenciaRecibida);
      expect(container.read(pendingExpenseProvider), isNotNull);

      // Ignorar el aviso no lo borra: sigue en "Por confirmar".
      notifier.discardPendingExpense();
      expect(container.read(pendingExpenseProvider), isNull);
      expect(container.read(expensesStateProvider).single.isConfirmed, isFalse);

      await notifier.confirmMovimiento(list.single.id);
      expect(container.read(expensesStateProvider).single.isConfirmed, isTrue);
    });

    test('un gasto detectado no se guarda hasta confirmarlo', () async {
      final notifier = container.read(expensesStateProvider.notifier);
      await notifier.triggerIncomingPayment(
        amount: 25.5,
        merchant: 'Tambo',
        providerStr: 'yape',
        rawText: 'Yapeaste S/ 25.50 a Tambo',
      );
      expect(container.read(expensesStateProvider), isEmpty);
      expect(container.read(pendingExpenseProvider)!.tipo, TipoMovimiento.gasto);
    });

    test('el mismo pago por dos vías se registra una sola vez', () async {
      final notifier = container.read(expensesStateProvider.notifier);
      Future<void> pay() => notifier.triggerIncomingPayment(
            amount: 15,
            merchant: 'Juan Pérez',
            providerStr: 'yape',
            rawText: 'Juan Pérez te yapeó S/ 15.00',
            tipoStr: 'ingreso',
          );
      await pay();
      await pay();
      expect(container.read(expensesStateProvider), hasLength(1));
    });

    test('restoreExpense devuelve un gasto eliminado', () async {
      final notifier = container.read(expensesStateProvider.notifier);
      await notifier.addManualExpense(20, 'Menú', Categoria.alimentacion);
      final m = container.read(expensesStateProvider).single;
      await notifier.deleteExpense(m.id);
      expect(container.read(expensesStateProvider), isEmpty);
      await notifier.restoreExpense(m);
      expect(container.read(expensesStateProvider).single.id, m.id);
    });
  });

  group('Cola nativa', () {
    const channel = MethodChannel('com.example.mi_gasto/accessibility');

    Future<ProviderContainer> containerWithQueue(String? queueJson) async {
      TestWidgetsFlutterBinding.ensureInitialized();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'takeNativeQueue') return queueJson;
        return null;
      });
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final c = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      await c.read(localDatabaseProvider).init();
      c.read(expensesStateProvider.notifier);
      await Future.delayed(const Duration(milliseconds: 100));
      return c;
    }

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('guarda los pagos detectados con la app cerrada', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final c = await containerWithQueue(jsonEncode([
        {
          'amount': 25.5,
          'peer': 'Tambo',
          'provider': 'yape',
          'type': 'gasto',
          'rawText': 'Yapeaste S/ 25.50 a Tambo',
          'confirmed': true,
          'at': now,
        },
        {
          'amount': 15,
          'peer': 'Juan Pérez',
          'provider': 'yape',
          'type': 'ingreso',
          'rawText': 'Juan Pérez te yapeó S/ 15.00',
          'confirmed': false,
          'at': now,
        },
        // El mismo gasto llegó dos veces.
        {
          'amount': 25.5,
          'peer': 'Tambo',
          'provider': 'yape',
          'type': 'gasto',
          'rawText': 'Yapeaste S/ 25.50 a Tambo',
          'confirmed': true,
          'at': now + 5000,
        },
      ]));
      addTearDown(c.dispose);

      final list = c.read(expensesStateProvider);
      expect(list, hasLength(2));

      final gasto = list.firstWhere((m) => m.esGasto);
      expect(gasto.estado, EstadoMovimiento.confirmado);
      expect(gasto.category, Categoria.compras);
      expect(gasto.canal, CanalMovimiento.notificacion);
      expect(gasto.textoOriginal, 'Yapeaste S/ 25.50 a Tambo');

      final ingreso = list.firstWhere((m) => m.esIngreso);
      expect(ingreso.estado, EstadoMovimiento.pendiente);
      expect(ingreso.category, Categoria.transferenciaRecibida);
    });

    test('dos yapes del mismo monto seguidos de Android se guardan los dos', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      Map<String, dynamic> yape(int at) => {
            'amount': 1,
            'peer': 'Michael',
            'provider': 'yape',
            'type': 'ingreso',
            'rawText': 'Michael te yapeó S/ 1',
            'confirmed': false,
            'origin': 'android',
            'at': at,
          };
      final c = await containerWithQueue(jsonEncode([yape(now), yape(now + 60000)]));
      addTearDown(c.dispose);

      expect(c.read(expensesStateProvider), hasLength(2));
    });

    test('un pago recuperado al reconectarse el lector queda por confirmar con su hora', () async {
      final at = DateTime.now().subtract(const Duration(hours: 2)).millisecondsSinceEpoch;
      final c = await containerWithQueue(jsonEncode([
        {
          'id': 'rec-1',
          'amount': 18,
          'peer': 'Bodega Rosita',
          'provider': 'yape',
          'type': 'gasto',
          'rawText': 'Yapeaste S/ 18.00 a Bodega Rosita',
          'confirmed': false,
          'origin': 'android_recuperado',
          'at': at,
        },
      ]));
      addTearDown(c.dispose);

      final m = c.read(expensesStateProvider).single;
      expect(m.estado, EstadoMovimiento.pendiente);
      expect(m.date.millisecondsSinceEpoch, at);
    });

    test('un pago recuperado que ya llegó por accesibilidad no se repite', () async {
      final at = DateTime.now().subtract(const Duration(hours: 2)).millisecondsSinceEpoch;
      Map<String, dynamic> yape(String origin, int when) => {
            'amount': 18,
            'peer': 'Bodega Rosita',
            'provider': 'yape',
            'type': 'gasto',
            'rawText': 'Yapeaste S/ 18.00 a Bodega Rosita',
            'confirmed': origin == 'android',
            'origin': origin,
            'at': when,
          };
      final c = await containerWithQueue(
          jsonEncode([yape('android', at), yape('android_recuperado', at + 20000)]));
      addTearDown(c.dispose);

      final list = c.read(expensesStateProvider);
      expect(list, hasLength(1));
      expect(list.single.estado, EstadoMovimiento.confirmado);
    });

    test('un yape a tu propia cuenta se guarda «Entre mis cuentas»', () async {
      final c = await containerWithQueue(jsonEncode([
        {
          'amount': 100,
          'peer': 'tu cuenta BCP',
          'provider': 'yape',
          'type': 'gasto',
          'rawText': 'Yapeaste S/ 100 a tu cuenta BCP',
          'confirmed': true,
          'origin': 'android',
          'at': DateTime.now().millisecondsSinceEpoch,
        },
      ]));
      addTearDown(c.dispose);

      final m = c.read(expensesStateProvider).single;
      expect(m.entreMisCuentas, isTrue);
      expect(m.esGastoReal, isFalse);
    });

    test('un ingreso a tu nombre (el del perfil) se guarda «Entre mis cuentas»', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'takeNativeQueue') {
          return jsonEncode([
            {
              'amount': 50,
              'peer': 'MICHAEL ANTHONY VALDIVIEZO MAZA',
              'provider': 'yape',
              'type': 'ingreso',
              'rawText': 'Yape! MICHAEL ANTHONY VALDIVIEZO MAZA te envió un pago por S/ 50',
              'confirmed': false,
              'origin': 'android',
              'at': DateTime.now().millisecondsSinceEpoch,
            },
          ]);
        }
        return null;
      });
      SharedPreferences.setMockInitialValues({'profile_name': 'Michael Valdiviezo'});
      final prefs = await SharedPreferences.getInstance();
      final c = ProviderContainer(overrides: [sharedPreferencesProvider.overrideWithValue(prefs)]);
      addTearDown(c.dispose);
      await c.read(localDatabaseProvider).init();
      c.read(expensesStateProvider.notifier);
      await Future.delayed(const Duration(milliseconds: 100));

      final m = c.read(expensesStateProvider).single;
      expect(m.entreMisCuentas, isTrue);
      expect(m.esIngresoReal, isFalse);
    });

    Future<ProviderContainer> containerWithRate(String queueJson, Future<double?> Function() fetch) async {
      TestWidgetsFlutterBinding.ensureInitialized();
      var served = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'takeNativeQueue') {
          if (served) return '[]';
          served = true;
          return queueJson;
        }
        return null;
      });
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final c = ProviderContainer(overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        exchangeRateServiceProvider.overrideWithValue(ExchangeRateService(prefs, fetcher: fetch)),
      ]);
      await c.read(localDatabaseProvider).init();
      c.read(expensesStateProvider.notifier);
      await Future.delayed(const Duration(milliseconds: 100));
      return c;
    }

    final netflix = jsonEncode([
      {
        'amount': 20,
        'peer': 'NETFLIX.COM',
        'provider': 'tarjeta',
        'type': 'gasto',
        'currency': 'USD',
        'rawText': 'Realizaste un consumo de US\$ 20.00 con tu tarjeta en NETFLIX.COM',
        'confirmed': false,
        'origin': 'android',
        'at': DateTime.now().millisecondsSinceEpoch,
      },
    ]);

    test('un cargo en dólares se pasa a soles con el tipo de cambio y queda por confirmar', () async {
      final c = await containerWithRate(netflix, () async => 3.76);
      addTearDown(c.dispose);

      final m = c.read(expensesStateProvider).single;
      expect(m.amount, 75.2);
      expect(m.moneda, 'USD');
      expect(m.montoOriginal, 20);
      expect(m.tipoCambio, 3.76);
      expect(m.estado, EstadoMovimiento.pendiente);
    });

    test('sin tipo de cambio queda en 0 y se completa al conseguirlo', () async {
      double? rate;
      final c = await containerWithRate(netflix, () async => rate);
      addTearDown(c.dispose);

      var m = c.read(expensesStateProvider).single;
      expect(m.amount, 0);
      expect(m.tipoCambio, isNull);

      rate = 3.8;
      await c.read(expensesStateProvider.notifier).drainNativeQueue();
      m = c.read(expensesStateProvider).single;
      expect(m.amount, 76);
      expect(m.tipoCambio, 3.8);
    });

    Map<String, dynamic> pendingIncome(String id, int at) => {
          'id': id,
          'amount': 15,
          'peer': 'Juan Pérez',
          'provider': 'yape',
          'type': 'ingreso',
          'rawText': 'Juan Pérez te yapeó S/ 15.00',
          'confirmed': false,
          'at': at,
        };

    test('«Guardar» del aviso confirma el ingreso pendiente', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final c = await containerWithQueue(jsonEncode([
        pendingIncome('ref-1', now),
        {'action': 'confirm', 'id': 'ref-1', 'at': now + 1000},
      ]));
      addTearDown(c.dispose);

      final list = c.read(expensesStateProvider);
      expect(list, hasLength(1));
      expect(list.single.id, 'ref-1');
      expect(list.single.estado, EstadoMovimiento.confirmado);
    });

    test('«Ignorar» del aviso descarta el ingreso pendiente', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final c = await containerWithQueue(jsonEncode([
        pendingIncome('ref-2', now),
        {'action': 'discard', 'id': 'ref-2', 'at': now + 1000},
      ]));
      addTearDown(c.dispose);

      expect(c.read(expensesStateProvider), isEmpty);
    });

    test('una orden del aviso para un movimiento que ya no existe no hace nada', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final c = await containerWithQueue(jsonEncode([
        {'action': 'confirm', 'id': 'no-existe', 'at': now},
        {'action': 'discard', 'id': 'no-existe', 'at': now},
      ]));
      addTearDown(c.dispose);

      expect(c.read(expensesStateProvider), isEmpty);
    });

    Map<String, dynamic> pendingExpense(String id, String type, int at) => {
          'id': id,
          'amount': 8,
          'peer': 'TOTTUS EL AGUSTIN',
          'provider': 'tarjeta',
          'type': type,
          'rawText': 'Tu compra fue realizada con éxito en TOTTUS EL AGUSTIN por 8 PEN',
          'confirmed': false,
          'at': at,
        };

    test('un yape guarda a quién se pagó; una compra con tarjeta, no', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final c = await containerWithQueue(jsonEncode([
        {'id': 'y1', 'amount': 15, 'peer': 'Ana Pérez', 'provider': 'yape', 'type': 'gasto',
          'rawText': 'Yapeaste S/ 15 a Ana Pérez', 'confirmed': true, 'at': now},
        {'id': 'c1', 'amount': 8, 'peer': 'TOTTUS', 'provider': 'tarjeta', 'type': 'gasto',
          'rawText': 'Compra en TOTTUS', 'confirmed': true, 'at': now - 600000},
      ]));
      addTearDown(c.dispose);

      final byId = {for (final m in c.read(expensesStateProvider)) m.id: m};
      expect(byId['y1']!.pagadoA, 'Ana Pérez');
      expect(byId['y1']!.merchant, 'Ana Pérez');
      expect(byId['c1']!.pagadoA, isNull);
    });

    test('«Guardar dónde pagaste»: la ubicación llega después y se agrega al gasto', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final c = await containerWithQueue(jsonEncode([
        pendingExpense('ref-3', 'gasto', now),
        {'action': 'location', 'id': 'ref-3', 'latitude': -12.04, 'longitude': -76.99, 'accuracy': 15, 'at': now + 3000},
      ]));
      addTearDown(c.dispose);

      final m = c.read(expensesStateProvider).single;
      expect(m.latitud, -12.04);
      expect(m.longitud, -76.99);
      expect(m.precision, 15);
    });

    test('la ubicación no se agrega a un ingreso ni a un gasto que ya no existe', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final c = await containerWithQueue(jsonEncode([
        pendingExpense('ref-4', 'ingreso', now),
        {'action': 'location', 'id': 'ref-4', 'latitude': -12.04, 'longitude': -76.99, 'at': now + 3000},
        {'action': 'location', 'id': 'no-existe', 'latitude': -12.04, 'longitude': -76.99, 'at': now + 3000},
      ]));
      addTearDown(c.dispose);

      final list = c.read(expensesStateProvider);
      expect(list, hasLength(1));
      expect(list.single.latitud, isNull);
    });

    test('la ventana flotante guarda la categoría que mostró y la que el usuario tocó', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final c = await containerWithQueue(jsonEncode([
        {...pendingExpense('ref-5', 'gasto', now), 'category': 'servicios'},
        {...pendingExpense('ref-6', 'gasto', now - 600000), 'category': 'servicios'},
        {'action': 'category', 'id': 'ref-6', 'category': 'alimentacion', 'at': now + 2000},
      ]));
      addTearDown(c.dispose);

      final byId = {for (final m in c.read(expensesStateProvider)) m.id: m};
      expect(byId['ref-5']!.category, Categoria.servicios);
      expect(byId['ref-6']!.category, Categoria.alimentacion);
    });

    test('una categoría de ingreso no se pone en un gasto', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final c = await containerWithQueue(jsonEncode([
        {...pendingExpense('ref-7', 'gasto', now), 'category': 'compras'},
        {'action': 'category', 'id': 'ref-7', 'category': 'sueldo', 'at': now + 2000},
      ]));
      addTearDown(c.dispose);

      expect(c.read(expensesStateProvider).single.category, Categoria.compras);
    });

    test('un pago de Apple Pay guarda tarjeta, canal Wallet y ubicación', () async {
      final c = await containerWithQueue(jsonEncode([
        {
          'amount': 25.5,
          'peer': 'Tambo',
          'provider': 'tarjeta',
          'type': 'gasto',
          'channel': 'wallet',
          'card': 'Visa BBVA ···4821',
          'latitude': -12.0914,
          'longitude': -77.0292,
          'rawText': 'Apple Pay: S/ 25.50 en Tambo',
          'confirmed': true,
          'at': DateTime.now().millisecondsSinceEpoch,
        },
      ]));
      addTearDown(c.dispose);

      final m = c.read(expensesStateProvider).single;
      expect(m.source, PaymentSource.tarjeta);
      expect(m.canal, CanalMovimiento.wallet);
      expect(m.tarjeta, 'Visa BBVA ···4821');
      expect(m.tieneUbicacion, isTrue);
      expect(m.estado, EstadoMovimiento.confirmado);
      expect(m.category, Categoria.compras);
    });

    test('el mismo Plin que Interbank publica dos veces (iPhone) se guarda una sola vez', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      Map<String, Object> plin(int at) => {
            'amount': 1.0,
            'peer': 'Ana Pérez',
            'provider': 'plin',
            'type': 'ingreso',
            'channel': 'aviso',
            'rawText': 'Interbank Negocios Ana Pérez te ha plineado S/ 1.00',
            'confirmed': false,
            'at': at,
          };
      final c = await containerWithQueue(jsonEncode([plin(now), plin(now + 300)]));
      addTearDown(c.dispose);
      expect(c.read(expensesStateProvider), hasLength(1));
    });

    test('una cola vacía no hace nada', () async {
      final c = await containerWithQueue('[]');
      addTearDown(c.dispose);
      expect(c.read(expensesStateProvider), isEmpty);
    });
  });
}
