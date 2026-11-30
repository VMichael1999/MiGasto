import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mi_gasto/data/services/payment_reader.dart';

/// Textos con el formato de las notificaciones de Yape, Plin y Google Wallet.
/// Cuando se reúnan las notificaciones reales de la fase 0 del plan, se suman
/// aquí sin cambiar el código.
void main() {
  late PaymentReader reader;

  setUpAll(() {
    reader = PaymentReader.fromJson(
        File('assets/reader_rules.json').readAsStringSync());
  });

  ParsedPayment? read(String text) => reader.parse(text);

  group('gastos', () {
    test('Yapeaste a un comercio', () {
      final p = read('Yapeaste S/ 25.50 a Tambo')!;
      expect(p.isIncome, isFalse);
      expect(p.amount, 25.5);
      expect(p.peer, 'Tambo');
      expect(p.provider, 'yape');
    });

    test('Pagaste con Google Wallet', () {
      final p = read('Google Wallet Compra por S/ 95.00 en Saga Falabella')!;
      expect(p.isIncome, isFalse);
      expect(p.amount, 95.0);
      expect(p.peer, 'Saga Falabella');
      expect(p.provider, 'googlePay');
    });

    test('Google Wallet sin verbo se toma como gasto', () {
      final p = read('Google Pay S/ 8.90 Oxxo')!;
      expect(p.isIncome, isFalse);
      expect(p.provider, 'googlePay');
    });

    test('el comercio no arrastra "con Google Wallet"', () {
      final p = read('Compra por S/ 89.20 en Metro con Google Wallet')!;
      expect(p.peer, 'Metro');
      expect(p.provider, 'googlePay');
    });

    test('notificación real de Yape: pago recibido', () {
      const t = 'Yape! MICHAEL ANTHONY VALDIVIEZO MAZA te envió un pago por S/ 1';
      final p = read('Confirmación de Pago $t $t')!;
      expect(p.isIncome, isTrue);
      expect(p.amount, 1.0);
      expect(p.provider, 'yape');
      expect(p.peer, 'MICHAEL ANTHONY VALDIVIEZO MAZA');
    });

    test('constancia real de Yape al enviar: el nombre va después del monto', () {
      final p = read('¡Yapeaste! S/ 1 Michael Anthony Valdiviezo Maza 01 oct. 2026 '
          '09:48 a. m. DATOS DE LA TRANSACCIÓN Nro. de celular *** *** 277 Destino Dale')!;
      expect(p.isIncome, isFalse);
      expect(p.amount, 1.0);
      expect(p.provider, 'yape');
      expect(p.peer, 'Michael Anthony Valdiviezo Maza');
    });

    test('constancia real de Yape al pagar un servicio: la empresa es el nombre', () {
      final p = read('¡Yapeaste el servicio! S/ 134.85 BanBif 01 oct. 2026 12:36 p. m. '
          'DATOS DE LA TRANSACCIÓN Servicio: Pago de Cuotas Prestamos Código de cliente: '
          '73654903 Titular: VALDIVIEZO MAZ* Nº de operación: 05205445')!;
      expect(p.isIncome, isFalse);
      expect(p.amount, 134.85);
      expect(p.provider, 'yape');
      expect(p.peer, 'BanBif');
    });

    test('Plin enviado', () {
      final p = read('Plin: enviaste S/ 37.00 a Cineplanet')!;
      expect(p.isIncome, isFalse);
      expect(p.provider, 'plin');
      expect(p.peer, 'Cineplanet');
    });
  });

  group('ingresos', () {
    test('"Juan te yapeó" es ingreso, no gasto', () {
      final p = read('Juan Pérez te yapeó S/ 15.00')!;
      expect(p.isIncome, isTrue);
      expect(p.amount, 15.0);
      expect(p.peer, 'Juan Pérez');
    });

    test('"Recibiste ... de" es ingreso', () {
      final p = read('Yape: Recibiste S/ 12.50 de KFC')!;
      expect(p.isIncome, isTrue);
      expect(p.peer, 'KFC');
    });

    test('"Has recibido un Yape de"', () {
      final p = read('Has recibido un Yape de María López por S/ 40.00')!;
      expect(p.isIncome, isTrue);
      expect(p.amount, 40.0);
      expect(p.peer, 'María López');
    });

    test('Plin recibido', () {
      final p = read('Te plineó Carlos Ruiz S/ 85.00 · Plin')!;
      expect(p.isIncome, isTrue);
      expect(p.provider, 'plin');
    });
  });

  group('montos', () {
    test('miles con coma y decimales con punto', () {
      expect(read('Yapeaste S/ 1,200.50 a Wong')!.amount, 1200.5);
    });

    test('decimal con coma', () {
      expect(read('Yapeaste S/ 12,50 a Wong')!.amount, 12.5);
    });

    test('sin decimales', () {
      expect(read('Yapeaste S/ 30 a Wong')!.amount, 30.0);
    });
  });

  group('no se inventa nada', () {
    test('texto de otra app', () {
      expect(read('Tu pedido llegó. Total S/ 20.00'), isNull);
    });

    test('Yape sin monto', () {
      expect(read('Yape: tienes una nueva promoción'), isNull);
    });

    test('Yape con monto pero sin saber si entra o sale', () {
      expect(read('Yape S/ 20.00'), isNull);
    });

    test('"explin" no cuenta como Plin', () {
      expect(read('Explin S/ 20.00 pagaste'), isNull);
    });
  });

  // Textos reales capturados en teléfonos (ver docs/investigacion-notificaciones-pagos.md).
  group('la app que avisa da la fuente', () {
    const yapeApp = 'com.bcp.innovacxion.yapeapp';

    test('yape recibido con código de seguridad, que no dice «Yape»', () {
      const text = 'Confirmación de Pago Sasha Sal* te envió un pago por S/ 5.5. El cód. de seguridad es: 667';
      final p = reader.parse(text, app: yapeApp)!;
      expect(p.isIncome, isTrue);
      expect(p.amount, 5.5);
      expect(p.peer, 'Sasha Sal');
      expect(p.provider, 'yape');
      // Sin saber de qué app vino no se adivina la fuente.
      expect(reader.parse(text), isNull);
    });

    test('la publicidad de Yape no es un pago', () {
      expect(reader.parse('¡Suerte asegurada!🍀 Gana hasta S/3,000 afiliándote a Dinero Más Seguro🔒¡Todos ganan!',
          app: yapeApp), isNull);
      expect(reader.parse('Tu dinero seguro a S/ 4.99 al mes💜 Protege tus cuentas Yape y BCP y participa por S/5,000. T&C.',
          app: yapeApp), isNull);
    });

    test('una app de banco no impone fuente: el texto decide', () {
      expect(reader.parse('Interbank Ingresaste a tu Banca por Internet.', app: 'pe.com.interbank.mobilebanking'),
          isNull);
    });

    test('las apps escuchadas son paquetes de Perú, sin los equivocados', () {
      final rules = jsonDecode(File('assets/reader_rules.json').readAsStringSync()) as Map<String, dynamic>;
      final apps = (rules['apps'] as List).cast<String>();
      expect(apps, containsAll(['com.bcp.innovacxion.yapeapp', 'com.bcp.bank.bcp', 'com.bbva.nxt_peru',
          'pe.com.interbank.mobilebanking', 'pe.com.scotiabank.blpm.android.client', 'pe.com.banbif.pnappmobile']));
      // com.bbva.bbvacontigo es BBVA España y com.banbif.plin no existe.
      expect(apps, isNot(contains('com.bbva.bbvacontigo')));
      expect(apps, isNot(contains('com.banbif.plin')));
      expect((rules['providerByApp'] as Map).keys, everyElement(isIn(apps)));
    });

    test('la lectura de pantalla mira las mismas apps que las notificaciones', () {
      final rules = jsonDecode(File('assets/reader_rules.json').readAsStringSync()) as Map<String, dynamic>;
      final xml = File('android/app/src/main/res/xml/accessibility_service_config.xml').readAsStringSync();
      final listed = RegExp(r'android:packageNames="([^"]*)"').firstMatch(xml)!.group(1)!.split(',');
      expect(listed, unorderedEquals((rules['apps'] as List).cast<String>()));
    });
  });

  group('Plin en las apps de los bancos', () {
    const bbva = 'com.bbva.nxt_peru';
    const interbank = 'pe.com.interbank.mobilebanking';

    test('BBVA: Plin recibido, con emoji y «S/1 .»', () {
      final p = reader.parse('¡Recibiste un Plin! 💸 ADRIAN ISSAC MAMANI te plineó S/1 .', app: bbva)!;
      expect(p.isIncome, isTrue);
      expect(p.amount, 1.0);
      expect(p.peer, 'ADRIAN ISSAC MAMANI');
      expect(p.provider, 'plin');
    });

    test('BBVA: Plin enviado', () {
      final p = reader.parse('¡Enviaste un Plin! Plineaste S/1 a Adrian I Mamani Q .', app: bbva)!;
      expect(p.isIncome, isFalse);
      expect(p.peer, 'Adrian I Mamani Q');
      expect(p.provider, 'plin');
    });

    test('BBVA: constancia de «Envío a contactos» (Plin enviado, dice «Importe enviado»)', () {
      final p = reader.parse('Tipo de operación Envío a contactos Importe enviado S/ 1.00')!;
      expect(p.isIncome, isFalse);
      expect(p.amount, 1.0);
      expect(p.provider, 'plin');
    });

    test('BBVA: cobro con QR', () {
      final p = reader.parse('Cobro con QR VICTOR RAUL MAMANI QUEA te hizo un pago de S/ 20.0', app: bbva)!;
      expect(p.isIncome, isTrue);
      expect(p.amount, 20.0);
      expect(p.peer, 'VICTOR RAUL MAMANI QUEA');
      expect(p.provider, 'plin');
    });

    test('Interbank: «te ha plineado», también con el monto en otra línea', () {
      final a = reader.parse('Interbank Persona Ejemplo te ha plineado\nS/ 1.00', app: interbank)!;
      expect(a.isIncome, isTrue);
      expect(a.amount, 1.0);
      expect(a.peer, 'Persona Ejemplo');
      expect(a.provider, 'plin');
      final b = reader.parse('Interbank Celia Gutierrez Tafur te ha plineado S/\n0.50', app: interbank)!;
      expect(b.amount, 0.5);
    });

    test('Interbank: «Te plinearon» sin nombre y «Plineaste»', () {
      final a = reader.parse('Interbank Te plinearon S/ 1.00', app: interbank)!;
      expect(a.isIncome, isTrue);
      expect(a.peer, 'Desconocido');
      expect(a.provider, 'plin');
      final b = reader.parse('Interbank Plineaste S/ 1.00 a Ana R Torres P', app: interbank)!;
      expect(b.isIncome, isFalse);
      expect(b.peer, 'Ana R Torres P');
    });
  });

  group('textos reales de BCP, Interbank y Yape', () {
    // De proyectos que capturaron avisos reales (ver docs/investigacion-notificaciones-pagos.md);
    // los nombres son inventados. En el iPhone el atajo antepone la app («Interbank»).
    test('Interbank: el Plin que llega con «Interbank» o «Negocios» delante', () {
      expect(reader.parse('Interbank Interbank Ana Pérez te ha plineado S/ 1.00')!.peer, 'Ana Pérez');
      expect(reader.parse('Interbank Negocios Ana Pérez te ha plineado S/ 1.00')!.peer, 'Ana Pérez');
    });

    test('Interbank: las iniciales conservan la «A.»', () {
      final p = reader.parse('Interbank Plineaste S/ 1.00 a A. R. C. N.')!;
      expect(p.isIncome, isFalse);
      expect(p.peer, 'A. R. C. N');
    });

    test('Interbank: «TRAN S/ 10.00 A ****534» es una transferencia enviada sin nombre', () {
      final p = reader.parse('TRAN S/ 10.00\nA ****534\n(25/10 08:48:33)',
          app: 'pe.com.interbank.mobilebanking')!;
      expect(p.isIncome, isFalse);
      expect(p.amount, 10.0);
      expect(p.provider, 'transferencia');
      expect(p.peer, 'Desconocido');
    });

    test('BCP: yapeo recibido por correo, con el nombre al final', () {
      final p = reader.parse('Constancia de recepción de Yapeo a celular BCP '
          'Recibiste un yapeo de S/ 1,157.00 de Ana Pérez.')!;
      expect(p.isIncome, isTrue);
      expect(p.amount, 1157.0);
      expect(p.peer, 'Ana Pérez');
      expect(p.provider, 'yape');
    });

    test('BCP: yapeo a celular enviado, que no dice a quién', () {
      final p = reader.parse('Constancia de Pago con QR - Servicios de Notificaciones BCP '
          'Realizaste un yapeo a celular de S/ 2.00 desde tu Clasica Soles.')!;
      expect(p.isIncome, isFalse);
      expect(p.peer, 'Desconocido');
      expect(p.provider, 'yape');
    });

    test('BCP: transferencia a otro banco y entre tus cuentas', () {
      final otro = reader.parse('Constancia de Transferencia a Otros Bancos - Servicio de Notificaciones BCP '
          'Realizaste una transferencia de S/ 25.00 desde tu Cuenta digital.')!;
      expect(otro.isIncome, isFalse);
      expect(otro.amount, 25.0);
      expect(otro.provider, 'transferencia');
      const propia = 'Constancia de Transferencia Entre mis Cuentas - Servicio de Notificaciones BCP '
          'Realizaste una transferencia de S/ 57.95 desde tu Clasica.';
      expect(reader.parse(propia)!.provider, 'transferencia');
      expect(reader.isOwnTransfer(propia), isTrue);
    });

    test('lo que trae un monto pero no es un pago', () {
      expect(reader.parse('Se rechazó tu compra por fondos insuficientes - Servicio de Notificaciones BCP '
          'Tu compra de S/ 30.00 con tu tarjeta no se realizó'), isNull);
      expect(reader.parse('Yape Gana hasta S/3,000 en premios'), isNull);
      expect(reader.parse('Interbank Participa en el sorteo de S/ 500 pagando con Plin'), isNull);
    });
  });

  group('Lemon Cash', () {
    // Texto real de un teléfono; el nombre es inventado.
    const title = 'Recibiste S/ 1.5 🙌';
    const body = 'ANA LUCIA PEREZ RIOS te envió dinero. Ya lo puedes encontrar en tu cuenta.';

    test('Android: el paquete dice que es Lemon y el nombre va después del monto', () {
      final p = reader.parse('$title $body', app: 'com.applemoncash')!;
      expect(p.isIncome, isTrue);
      expect(p.amount, 1.5);
      expect(p.peer, 'ANA LUCIA PEREZ RIOS');
      expect(p.provider, 'lemon');
    });

    test('iPhone: el atajo antepone el nombre de la app («Lemon Cash»)', () {
      final p = reader.parse('Lemon Cash $title $body')!;
      expect(p.isIncome, isTrue);
      expect(p.amount, 1.5);
      expect(p.peer, 'ANA LUCIA PEREZ RIOS');
      expect(p.provider, 'lemon');
    });

    test('sin saber que es Lemon no se adivina la fuente', () {
      expect(reader.parse('$title $body'), isNull);
    });
  });

  group('Google Wallet real', () {
    const wallet = 'com.google.android.apps.walletnfcrel';

    test('el título es el comercio y el monto va como PEN', () {
      final p = reader.parse('OPENPAY*XIN FU        LIM PEN35.00 con Visa Clasica BCP Qore ••0771', app: wallet)!;
      expect(p.isIncome, isFalse);
      expect(p.amount, 35.0);
      expect(p.peer, 'OPENPAY*XIN FU LIM');
      expect(p.provider, 'googlePay');
      expect(reader.parse('COLONIAL C31 CERCADO PEN1.50 con Visa Clasica BCP Qore ••0771', app: wallet)!.amount, 1.5);
    });

    test('«pen» dentro de una palabra no es un monto', () {
      expect(reader.parse('Yapeaste a OPEN35 S/ 2.00')!.amount, 2.0);
    });
  });

  group('consumos con tarjeta que avisa el banco', () {
    const interbank = 'pe.com.interbank.mobilebanking';

    test('Interbank: consumo con tarjeta de crédito, con «S/.»', () {
      final p = reader.parse(
          'Interbank Realizaste un consumo de S/.50.00 en COMPA#IA OPERADORA DE L con tu Tarjeta de Crédito.',
          app: interbank)!;
      expect(p.isIncome, isFalse);
      expect(p.amount, 50.0);
      expect(p.peer, 'COMPA#IA OPERADORA DE L');
      expect(p.provider, 'tarjeta');
    });

    test('Interbank: consumo con tarjeta de débito', () {
      final p = reader.parse('Interbank Realizaste un consumo de S/.40.00 en VM*ELECTROVIBE con tu Tarjeta de Débito.',
          app: interbank)!;
      expect(p.peer, 'VM*ELECTROVIBE');
      expect(p.provider, 'tarjeta');
    });

    test('correo del BCP: el comercio va después de la tarjeta', () {
      final p = reader.parse('Realizaste un consumo de S/ 25.78 con tu Tarjeta de Débito BCP en WL *STEAM PURCHASE.')!;
      expect(p.isIncome, isFalse);
      expect(p.amount, 25.78);
      expect(p.peer, 'WL *STEAM PURCHASE');
      expect(p.provider, 'tarjeta');
    });

    test('un cargo en dólares se lee en dólares, no como soles', () {
      final p = reader.parse(
          r'Interbank Se realizó un pago recurrente de $26.19 en HOSTINGER* HOSTINGER.C con tu Tarjeta de Débito.',
          app: interbank)!;
      expect(p.currency, 'USD');
      expect(p.amount, 26.19);
      expect(p.isIncome, isFalse);
      expect(p.peer, 'HOSTINGER* HOSTINGER.C');
    });

    test('«US\$» y «USD» también son dólares; con soles en el texto manda el monto en soles', () {
      final a = read(r'Realizaste un consumo de US$ 20.00 con tu Tarjeta de Crédito BCP en NETFLIX.COM')!;
      expect(a.currency, 'USD');
      expect(a.amount, 20.0);
      expect(a.peer, 'NETFLIX.COM');
      expect(read('Realizaste un consumo de USD 15.50 con tu tarjeta en STEAM')!.currency, 'USD');
      expect(read(r'Realizaste un consumo de S/ 75.20 (US$ 20.00) con tu tarjeta en NETFLIX')!.currency, 'PEN');
      expect(read('Yapeaste S/ 25 a Tambo')!.currency, 'PEN');
    });
  });

  group('compra con tarjeta del BBVA (monto con la moneda después)', () {
    test('el aviso «Compra aceptada» del BBVA, como lo pasa el atajo', () {
      final p = read('BBVA COMPRA ACEPTADA Tu compra fue realizada con éxito en TOTTUS EL AGUSTIN '
          'por 8 PEN con tarjeta de débito *1234')!;
      expect(p.amount, 8.0);
      expect(p.currency, 'PEN');
      expect(p.isIncome, isFalse);
      expect(p.provider, 'tarjeta');
      expect(p.peer, 'TOTTUS EL AGUSTIN');
    });

    test('«8.50 PEN» y «1,250.00 PEN» también son soles', () {
      expect(read('Tu compra fue realizada con éxito en WONG por 8.50 PEN con tarjeta de crédito *1234')!.amount, 8.5);
      expect(read('Tu compra fue realizada con éxito en FALABELLA por 1,250.00 PEN con tarjeta de débito *1234')!.amount,
          1250.0);
    });

    test('un número que no va seguido de PEN no es el monto', () {
      expect(read('Tu compra fue realizada con éxito en TAMBO 24 con tarjeta de débito *1234'), isNull);
      expect(read('Yapeaste S/ 12 a Wong')!.amount, 12.0);
    });
  });

  group('avisos con monto que no son un pago hecho', () {
    const bcp = 'com.bcp.bank.bcp';

    test('una compra rechazada no es un gasto', () {
      expect(reader.parse('Tu compra por S/ 250.00 con tu Tarjeta de Débito BCP en FALABELLA fue rechazada',
          app: bcp), isNull);
      expect(reader.parse('Compra denegada: S/ 80.00 con tu tarjeta en TOTTUS', app: bcp), isNull);
      expect(read('No se pudo procesar tu pago de S/ 20 con Yape'), isNull);
      expect(read('Operación fallida: yapeaste S/ 15 a Juan'), isNull);
    });

    test('el código para confirmar una compra no es el gasto (el aviso real llega después)', () {
      expect(reader.parse('Usa el código 482913 para confirmar tu compra por S/ 250.00 con tu tarjeta en AMAZON',
          app: bcp), isNull);
      expect(reader.parse('Tu clave dinámica es 551203. Compra por S/ 99.90 con tu tarjeta en RIPLEY', app: bcp),
          isNull);
    });

    test('un recordatorio de pago no es un gasto', () {
      expect(read('Recuerda: tu pago de S/ 120.00 con Yape vence mañana'), isNull);
      expect(reader.parse('Recordatorio: pago de S/ 89.90 con tu tarjeta en CLARO', app: bcp), isNull);
      expect(read('Tu cuota de S/ 300 por vencer: págala con Yape'), isNull);
    });

    test('un pago hecho que menciona el próximo vencimiento sí se lee', () {
      final p = read('Yapeaste S/ 300.00 a Caja Arequipa. Tu próxima cuota vence el 10/12')!;
      expect(p.isIncome, isFalse);
      expect(p.amount, 300.0);
    });

    test('el yape recibido con código de seguridad sigue siendo un ingreso', () {
      final p = reader.parse('Confirmación de Pago Sasha Sal* te envió un pago por S/ 5.5. El cód. de seguridad es: 667',
          app: 'com.bcp.innovacxion.yapeapp')!;
      expect(p.isIncome, isTrue);
    });
  });

  group('número de operación', () {
    final rules = jsonDecode(File('assets/reader_rules.json').readAsStringSync()) as Map<String, dynamic>;
    final regex = RegExp(rules['operationId'] as String, caseSensitive: false);

    String? op(String text) => regex.firstMatch(text)?.group(1);

    test('lo toma de las constancias reales de Yape', () {
      expect(op('DATOS DE LA TRANSACCIÓN Nro. de celular *** *** 277 Destino Dale Nro. de operación 01614398 Más en Yape'),
          '01614398');
      expect(op('Titular: VALDIVIEZO MAZ* Nº de operación: 05205445 Yapear otro servicio'), '05205445');
    });

    test('la fecha y hora de la constancia identifican el pago si falta el número', () {
      final stamp = RegExp(rules['operationStamp'] as String, caseSensitive: false, unicode: true);
      expect(stamp.firstMatch('¡Yapeaste! S/ 1 Michael 01 oct. 2026 09:48 a. m. DATOS')?.group(0),
          '01 oct. 2026 09:48 a. m.');
      expect(stamp.firstMatch('S/ 134.85 BanBif 01 oct. 2026 12:36 p. m. DATOS')?.group(0),
          '01 oct. 2026 12:36 p. m.');
      expect(stamp.hasMatch('Yape! MICHAEL te envió un pago por S/ 1'), isFalse);
      // Desde noviembre de 2026 Yape separa la fecha y la hora con una barra.
      expect(stamp.firstMatch('S/ 30 Ana Pérez 27 nov. 2026 | 5:30 p.m. DATOS')?.group(0),
          '27 nov. 2026 | 5:30 p.m.');
    });

    test('de una pantalla solo cuenta la constancia, no el inicio con el saldo', () {
      final receipt = RegExp(rules['screenReceipt'] as String, caseSensitive: false, unicode: true);
      expect(receipt.hasMatch('¡Yapeaste! S/ 1 Michael 01 oct. 2026 09:48 a. m. DATOS DE LA TRANSACCIÓN Nro. de celular'), isTrue);
      expect(receipt.hasMatch('¡Yapeaste el servicio! S/ 134.85 BanBif DATOS DE LA TRANSACCIÓN Servicio'), isTrue);
      expect(receipt.hasMatch('Yape Ver saldo S/ 1,250.00 Ocultar saldo Yapear Servicios Movimientos Juan te yapeó S/ 15.00'),
          isFalse);
    });

    test('un texto sin número de operación no inventa uno', () {
      expect(op('Yape! MICHAEL te envió un pago por S/ 1'), isNull);
      expect(op('Código de cliente: 73654903'), isNull);
    });
  });

  group('constancia de Yape desde noviembre de 2026', () {
    test('Yape a un Plin: «Compartir» no es el nombre y el destino es Plin', () {
      const text = '¡Yapeaste! Compartir S/ 30 Ana Pérez Ríos 27 nov. 2026 | 5:30 p.m. DATOS DE LA TRANSACCIÓN '
          'Nro. de celular *** *** 123 Destino Plin Nro. de operación 1234567 Nuevo Yapeo';
      final p = read(text)!;
      expect(p.amount, 30.0);
      expect(p.peer, 'Ana Pérez Ríos');
      expect(p.provider, 'yape');
      expect(reader.destination(text), 'Plin');
    });

    test('la pantalla de Yape en Android, con el «S/» recuperado de la descripción', () {
      // Lo que junta la lectura de pantalla de un moto e13 (texto de cada elemento, en orden).
      const text = '¡Yapeaste! S/ 0.10 Ana Pérez Ríos 29 nov. 2026 11:25 p. m. DATOS DE LA TRANSACCIÓN '
          'Nro. de celular *** *** 123 Destino Plin Nro. de operación 1234567 Más en Yape';
      final p = reader.parse(text, app: 'com.bcp.innovacxion.yapeapp')!;
      expect(p.amount, 0.10);
      expect(p.isIncome, isFalse);
      expect(p.provider, 'yape');
      expect(p.peer, 'Ana Pérez Ríos');
      expect(reader.destination(text), 'Plin');
      // Sin el «S/» (como llegaba antes) no hay monto que leer.
      expect(reader.parse(text.replaceFirst('S/ ', ''), app: 'com.bcp.innovacxion.yapeapp'), isNull);
    });

    test('un «S/» suelto antes del monto no es el nombre («a S/» en la ventana)', () {
      const text = '¡Yapeaste! S/ S/ 0.20 Ana Pérez Ríos 29 nov. 2026 11:30 p. m. DATOS DE LA TRANSACCIÓN '
          'Nro. de celular *** *** 456 Destino Yape Nro. de operación 7654321';
      final p = reader.parse(text, app: 'com.bcp.innovacxion.yapeapp')!;
      expect(p.amount, 0.20);
      expect(p.peer, 'Ana Pérez Ríos');
    });

    test('servicio: el nombre es el servicio, no el titular, y no hay destino', () {
      const text = '¡Yapeaste el servicio! Compartir S/ 569 Vana 27 nov. 2026 | 5:27 p.m. DATOS DE LA TRANSACCIÓN '
          'Servicio Código de Pago Código de cliente A123456 Titular Ana Pérez Ríos '
          'Nro. de operación 00012345 Yapear otro servicio';
      final p = read(text)!;
      expect(p.amount, 569.0);
      expect(p.peer, 'Vana');
      expect(reader.destination(text), isNull);
    });

    test('la entidad de destino del BBVA y un destino al final del texto', () {
      expect(reader.destination('Entidad de destino Dale Comisión S/ 0.00'), 'Dale');
      expect(reader.destination('Destino: Banco de la Nación'), 'Banco de la Nación');
      expect(reader.destination('Yapeaste S/ 25.50 a Tambo'), isNull);
    });
  });
}
