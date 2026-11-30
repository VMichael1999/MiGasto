import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mi_gasto/data/services/payment_reader.dart';

/// Capturas compartidas en Android: el texto llega con su lugar en la imagen. Son los mismos
/// casos que el iPhone (ios/RunnerTests/ReceiptReaderTests.swift); los nombres son inventados.
void main() {
  late PaymentReader reader;
  setUpAll(() => reader = PaymentReader.fromJson(File('assets/reader_rules.json').readAsStringSync()));

  ReceiptBox box(String text, double x, double maxX, double y, [double h = 0.02]) =>
      ReceiptBox(text: text, minX: x, maxX: maxX, midY: y, height: h);

  test('«Envío a contactos» del BBVA: Plin enviado, el nombre sale de «Contacto»', () {
    final p = reader.parseReceipt([
      box('Envío a contactos', 0.33, 0.67, 0.965, 0.015),
      box('Importe enviado', 0.34, 0.66, 0.611, 0.019),
      box('S/ 1.00', 0.31, 0.69, 0.566, 0.041),
      box('Dale', 0.82, 0.92, 0.457),
      box('Entidad de destino', 0.07, 0.45, 0.456),
      box('Ana lucía pérez', 0.52, 0.91, 0.238),
      box('Contacto', 0.09, 0.27, 0.238),
      box('ríos • 0123', 0.68, 0.92, 0.218),
    ])!;
    expect(p.amount, 1);
    expect(p.provider, 'plin');
    expect(p.isIncome, isFalse);
    expect(p.peer, 'Ana lucía pérez ríos');
  });

  test('yapeo a un Plin con el «S/» leído como «SI»', () {
    final p = reader.parseReceipt([
      box('5:39', 0.135, 0.233, 0.965, 0.018),
      box('MIGUEL', 0.730, 0.918, 0.844, 0.023),
      box('yape', 0.145, 0.274, 0.821, 0.044),
      box('GRAU', 0.729, 0.877, 0.822, 0.019),
      box('¡Yapeaste!', 0.078, 0.340, 0.692, 0.026),
      box('Compartir', 0.660, 0.912, 0.693, 0.021),
      box('SI 30', 0.074, 0.322, 0.631, 0.047),
      box('Ana Lucía Pérez Ríos', 0.094, 0.700, 0.577, 0.023),
      box('27 nov. 2026 | 5:30 p.m.', 0.085, 0.629, 0.543, 0.019),
      box('DATOS DE LA TRANSACCIÓN', 0.079, 0.491, 0.485, 0.016),
      box('Destino', 0.082, 0.223, 0.411, 0.016),
      box('Plin', 0.846, 0.915, 0.411, 0.016),
    ])!;
    expect(p.amount, 30);
    expect(p.provider, 'yape');
    expect(p.isIncome, isFalse);
    expect(p.peer, 'Ana Lucía Pérez Ríos');
  });

  test(r'la imagen que comparte Yape de un servicio: «$/ 569», el servicio y no el titular', () {
    final p = reader.parseReceipt([
      box('yape', 0.135, 0.273, 0.832, 0.073),
      box('SANTA', 0.720, 0.882, 0.881, 0.035),
      box('ROSA', 0.720, 0.864, 0.846, 0.036),
      box('¡Yapeaste el servicio!', 0.067, 0.556, 0.629, 0.042),
      box(r'$/ 569', 0.071, 0.372, 0.541, 0.070),
      box('Vana', 0.074, 0.184, 0.459, 0.034),
      box('27 nov. 2026 | 5:27 p.m.', 0.080, 0.586, 0.408, 0.026),
      box('Titular', 0.075, 0.189, 0.155, 0.024),
      box('Ana Lucía Pérez Ríos', 0.338, 0.922, 0.153, 0.028),
    ])!;
    expect(p.amount, 569);
    expect(p.provider, 'yape');
    expect(p.peer, 'Vana');
  });

  test('una constancia que no dice la app igual trae el monto', () {
    final p = reader.parseReceipt([
      box('Transferencia exitosa', 0.2, 0.8, 0.8),
      box('S/ 25.50', 0.3, 0.7, 0.7, 0.04),
      box('24 noviembre 2026,21:56', 0.2, 0.8, 0.62),
    ])!;
    expect(p.amount, 25.5);
    expect(p.provider, 'otro');
    expect(p.peer, 'Desconocido');
  });

  test('el símbolo del sol mal leído solo se corrige antes de una cifra', () {
    String fixed(String t) => ReceiptLayout.withSolesSymbol(box(t, 0, 1, 0.5)).text;
    expect(fixed('SI 30'), 'S/ 30');
    expect(fixed(r'$/ 569'), 'S/ 569');
    expect(fixed(r'$ 20.00'), r'$ 20.00');
    expect(fixed('SIN COMISIÓN'), 'SIN COMISIÓN');
  });

  test('sin monto o con una compra rechazada no hay pago', () {
    expect(reader.parseReceipt([box('Operación exitosa', 0.2, 0.8, 0.8)]), isNull);
    expect(reader.parseReceipt([box('Compra rechazada por S/ 30.00', 0.1, 0.9, 0.8)]), isNull);
    expect(reader.parseReceipt(const []), isNull);
  });
}
