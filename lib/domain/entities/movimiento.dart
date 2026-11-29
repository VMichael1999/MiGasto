/// Gasto (sale dinero) o ingreso (entra dinero).
enum TipoMovimiento { gasto, ingreso }

/// Los ingresos quedan pendientes hasta que el usuario los confirma.
enum EstadoMovimiento { pendiente, confirmado }

/// Cómo entró el movimiento a la app.
enum CanalMovimiento { notificacion, wallet, captura, manual }

enum Categoria {
  // Gastos
  alimentacion, // Alimentación
  transporte, // Transporte
  compras, // Compras
  servicios, // Servicios (luz, agua, internet)
  entretenimiento, // Entretenimiento (Netflix, cine)
  otros, // Otros
  // Ingresos
  sueldo, // Sueldo
  transferenciaRecibida, // Transferencia recibida
  venta, // Venta
  otrosIngresos; // Otros

  static const List<Categoria> gastos = [
    alimentacion,
    transporte,
    compras,
    servicios,
    entretenimiento,
    otros,
  ];

  static const List<Categoria> ingresos = [
    sueldo,
    transferenciaRecibida,
    venta,
    otrosIngresos,
  ];

  bool get esDeIngreso => ingresos.contains(this);

  /// Categorías que se pueden elegir para un tipo de movimiento.
  static List<Categoria> paraTipo(TipoMovimiento tipo) =>
      tipo == TipoMovimiento.ingreso ? ingresos : gastos;
}

enum PaymentSource {
  yape,
  plin,
  googlePay, // Tarjeta con Google Wallet (Android)
  lemon, // Billetera Lemon Cash
  transferencia, // Transferencia bancaria que avisa el banco (BCP, Interbank…)
  manual,
  tarjeta, // Tarjeta con Apple Pay u otra
  efectivo,
  otro,
}

extension PaymentSourcePersonas on PaymentSource {
  /// Billeteras y transferencias: el aviso trae la persona o la entidad a la que se pagó
  /// («Ana Pérez»), no el comercio. Ese nombre va a «Pagado a».
  bool get pagaAPersonas =>
      this == PaymentSource.yape ||
      this == PaymentSource.plin ||
      this == PaymentSource.lemon ||
      this == PaymentSource.transferencia;
}

class Movimiento {
  final String id;
  final double amount;

  /// Comercio en gastos; persona o empresa en ingresos.
  final String merchant;
  final Categoria category;
  final PaymentSource source;
  final DateTime date;
  final String notes;

  final TipoMovimiento tipo;
  final CanalMovimiento canal;
  final EstadoMovimiento estado;

  /// Nombre de la tarjeta que informa Wallet (opcional).
  final String? tarjeta;

  /// Dónde se hizo el pago (opcionales).
  final double? latitud;
  final double? longitud;
  final double? precision; // en metros
  final String? lugar;

  /// La notificación o el texto leído de la captura.
  final String textoOriginal;

  /// Id de la categoría propia del usuario, si eligió una (ver `CategoriaPropia`).
  /// [category] sigue siendo la de siempre (Otros / Otros ingresos) para los totales.
  final String? categoriaPropia;

  /// Transferencia entre cuentas del propio usuario (del BCP a su Yape, por ejemplo): no es
  /// un gasto ni un ingreso de verdad, así que no suma a los totales. [tipo] sigue diciendo
  /// si el dinero salió o entró de esa cuenta.
  final bool entreMisCuentas;

  /// Moneda del cargo cuando no fue en soles (`USD`). `null` es soles.
  final String? moneda;

  /// Monto en [moneda] tal como lo avisó el banco. [amount] es su equivalente en soles.
  final double? montoOriginal;

  /// Soles por unidad de [moneda] usados para calcular [amount]. `null` si aún no se
  /// conoce (sin internet y sin un valor guardado): [amount] queda en 0 hasta tenerlo.
  final double? tipoCambio;

  /// A quién se le pagó o de quién llegó, tal como lo dice el aviso (la persona o la entidad
  /// de un Yape, un Plin o una transferencia: «Ana Pérez», «Vana»). [merchant] es el comercio,
  /// que el usuario puede cambiar («Tottus»); este dato no se pierde. `null` si no aplica.
  final String? pagadoA;

  Movimiento({
    required this.id,
    required this.amount,
    required this.merchant,
    required this.category,
    required this.source,
    required this.date,
    this.notes = '',
    this.tipo = TipoMovimiento.gasto,
    this.canal = CanalMovimiento.manual,
    this.estado = EstadoMovimiento.pendiente,
    this.tarjeta,
    this.latitud,
    this.longitud,
    this.precision,
    this.lugar,
    this.textoOriginal = '',
    this.categoriaPropia,
    this.entreMisCuentas = false,
    this.moneda,
    this.montoOriginal,
    this.tipoCambio,
    this.pagadoA,
  });

  bool get isConfirmed => estado == EstadoMovimiento.confirmado;
  bool get esIngreso => tipo == TipoMovimiento.ingreso;
  bool get esGasto => tipo == TipoMovimiento.gasto;
  bool get tieneUbicacion => latitud != null && longitud != null;

  /// Si suma a los totales de gastos e ingresos (no, si es entre cuentas propias).
  bool get cuentaEnTotales => !entreMisCuentas;

  /// Gasto que suma a los totales.
  bool get esGastoReal => esGasto && cuentaEnTotales;

  /// Ingreso que suma a los totales.
  bool get esIngresoReal => esIngreso && cuentaEnTotales;

  /// Cargo en otra moneda (dólares).
  bool get esEnOtraMoneda => moneda != null && montoOriginal != null;

  Movimiento copyWith({
    String? id,
    double? amount,
    String? merchant,
    Categoria? category,
    PaymentSource? source,
    DateTime? date,
    String? notes,
    TipoMovimiento? tipo,
    CanalMovimiento? canal,
    EstadoMovimiento? estado,
    String? tarjeta,
    double? latitud,
    double? longitud,
    double? precision,
    String? lugar,
    String? textoOriginal,
    bool quitarUbicacion = false,
    String? categoriaPropia,
    bool? entreMisCuentas,
    String? moneda,
    double? montoOriginal,
    double? tipoCambio,
    String? pagadoA,
    bool quitarPagadoA = false,
  }) {
    return Movimiento(
      id: id ?? this.id,
      amount: amount ?? this.amount,
      merchant: merchant ?? this.merchant,
      category: category ?? this.category,
      source: source ?? this.source,
      date: date ?? this.date,
      notes: notes ?? this.notes,
      tipo: tipo ?? this.tipo,
      canal: canal ?? this.canal,
      estado: estado ?? this.estado,
      tarjeta: tarjeta ?? this.tarjeta,
      latitud: quitarUbicacion ? null : (latitud ?? this.latitud),
      longitud: quitarUbicacion ? null : (longitud ?? this.longitud),
      precision: quitarUbicacion ? null : (precision ?? this.precision),
      lugar: quitarUbicacion ? null : (lugar ?? this.lugar),
      textoOriginal: textoOriginal ?? this.textoOriginal,
      // Elegir una categoría de siempre quita la propia; elegir una propia la pone.
      categoriaPropia: categoriaPropia ?? (category != null ? null : this.categoriaPropia),
      entreMisCuentas: entreMisCuentas ?? this.entreMisCuentas,
      moneda: moneda ?? this.moneda,
      montoOriginal: montoOriginal ?? this.montoOriginal,
      tipoCambio: tipoCambio ?? this.tipoCambio,
      pagadoA: quitarPagadoA ? null : (pagadoA ?? this.pagadoA),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Movimiento && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() =>
      'Movimiento(id: $id, ${tipo.name}, amount: $amount, merchant: $merchant)';
}

/// Cómo se guarda la categoría de un movimiento en una sola columna de texto:
/// `otros` o, con categoría propia, `otros|<id>`. Una versión anterior de la app
/// ve solo `otros|…`, no la reconoce y la trata como Otros.
String categoriaAlmacenada(Categoria categoria, String? propia) =>
    propia == null ? categoria.name : '${categoria.name}|$propia';

/// Inversa de [categoriaAlmacenada]; si el nombre no se reconoce usa [fallback].
({Categoria categoria, String? propia}) leerCategoriaAlmacenada(String? raw, Categoria fallback) {
  if (raw == null || raw.isEmpty) return (categoria: fallback, propia: null);
  final cut = raw.indexOf('|');
  final name = cut < 0 ? raw : raw.substring(0, cut);
  final propia = cut < 0 || cut == raw.length - 1 ? null : raw.substring(cut + 1);
  for (final c in Categoria.values) {
    if (c.name == name) return (categoria: c, propia: propia);
  }
  return (categoria: fallback, propia: propia);
}
