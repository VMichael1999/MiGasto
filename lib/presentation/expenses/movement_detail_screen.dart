import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:intl/intl.dart';

import '../../core/navigation/close_or_home.dart';
import '../../data/services/location_service.dart';
import '../../core/config/env.dart';
import '../../core/theme/mg_colors.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/widgets/widgets.dart';
import '../../domain/aliases.dart';
import '../../domain/entities/movimiento.dart';
import '../../shared/format.dart';
import '../../shared/labels.dart';
import '../../shared/widgets/custom_icons.dart';
import '../providers.dart';
import 'alias_dialog.dart';
import 'movement_comparison_sheet.dart';
import 'new_category_sheet.dart';
import 'place_picker_screen.dart';
import '../../shared/dispose_later.dart';
import '../../shared/widgets/merchant_icon.dart';

/// Abre el detalle de un movimiento.
void showExpenseDetailSheet(BuildContext context, WidgetRef ref, Movimiento movimiento) {
  context.push('/movement/${movimiento.id}');
}

/// Pantalla 3: Detalle del movimiento (`#s-mov` en prototipo HTML y Sección 4.11 del prompt).
/// - Barra superior (.nav): botón atrás, título "Detalle" y botón editar.
/// - Hero (.mv-hero): ícono de categoría grande (56×56, radio 19), monto en 36/800
///   (verde si es ingreso, ink si es gasto) y nombre del comercio o persona.
/// - Tarjeta de propiedades (.card + .kv): Categoría, Fecha, Espacio, Recurrente,
///   Origen de pago, Registrado, Nota y Etiquetas.
/// - Tarjeta de límite de categoría (si tiene límite configurado).
/// - Ubicación en mapa interactivo (si se capturó).
/// - Texto original de la notificación bancaria.
/// - Barra fija inferior (.mv-dock): botones "Comparar" y "Editar".
/// - Acción de eliminar destructiva con confirmación modal (`ConfirmSheet`).
class MovementDetailScreen extends ConsumerStatefulWidget {
  const MovementDetailScreen({super.key, required this.id, this.onClose});

  final String id;

  /// Si el detalle se muestra incrustado (p. ej. como panel sobre Inicio en
  /// horizontal), esto lo cierra en lugar de salir de la pantalla.
  final VoidCallback? onClose;

  @override
  ConsumerState<MovementDetailScreen> createState() => _MovementDetailScreenState();
}

class _MovementDetailScreenState extends ConsumerState<MovementDetailScreen> {
  bool _locating = false;

  void _close() {
    final onClose = widget.onClose;
    if (onClose != null) {
      onClose();
    } else {
      closeOrHome(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = ref.watch(expensesStateProvider).where((e) => e.id == widget.id).firstOrNull;
    final aliases = ref.watch(aliasesProvider);
    final hidden = ref.watch(balanceHiddenProvider);

    if (m == null) {
      return Scaffold(
        backgroundColor: MgColors.bg,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildBackButton(context),
                const SizedBox(height: 32),
                const Center(
                  child: Text(
                    'Este movimiento ya no existe.',
                    style: TextStyle(
                      fontFamily: AppText.fontFamily,
                      fontSize: 16,
                      color: MgColors.ink2,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final kind = m.entreMisCuentas ? 'Entre mis cuentas' : (m.esIngreso ? 'Ingreso' : 'Gasto');
    final isPending = m.estado == EstadoMovimiento.pendiente;
    final catColor = CategoryIcon.colorForCategory(m.category);
    final catLabel = categoryLabel(m.category);

    // Cálculos de categoría para límite
    final all = ref.watch(expensesStateProvider);
    final now = DateTime.now();
    final spentInCat = all
        .where((e) =>
            e.category == m.category &&
            e.esGastoReal &&
            e.date.year == now.year &&
            e.date.month == now.month)
        .fold<double>(0.0, (sum, e) => sum + e.amount);

    return Scaffold(
      backgroundColor: MgColors.bg,
      body: SafeArea(
        child: Column(
          children: [
            // 1. Barra superior (.nav)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 0),
              child: Row(
                children: [
                  _buildBackButton(context),
                  const Expanded(
                    child: Text(
                      'Detalle',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontFamily: AppText.fontFamily,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.025 * 17,
                        color: MgColors.ink,
                      ),
                    ),
                  ),
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: () => _edit(context, m),
                      borderRadius: BorderRadius.circular(19),
                      child: Container(
                        width: 38,
                        height: 38,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: MgColors.soft,
                        ),
                        child: const Center(
                          child: Icon(
                            Icons.edit_outlined,
                            size: 19,
                            color: MgColors.ink,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Contenido desplazable
            Expanded(
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                // Incrustado como panel, el contenido llega hasta abajo y pasa por
                // detrás de la barra flotante; este margen deja el final a la vista.
                padding: EdgeInsets.fromLTRB(18, 0, 18, widget.onClose != null ? 24 + 64 : 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 2. Hero (.mv-hero)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(0, 24, 0, 0),
                      child: Column(
                        children: [
                          // Ícono grande (56×56, radio 19)
                          MerchantIcon(
                            merchant: m.merchant,
                            category: m.category,
                            source: m.source,
                            size: 56,
                            radius: 19,
                            iconSize: 26,
                          ),
                          const SizedBox(height: 14),

                          // Monto en 36/800 (.mv-amt)
                          if (hidden)
                            Text(
                              'S/ ••••••',
                              style: AppText.money(
                                size: 36,
                                weight: FontWeight.w800,
                                color: m.esIngresoReal ? MgColors.up : MgColors.ink,
                              ).copyWith(letterSpacing: 2.0),
                            )
                          else
                            MoneyText(
                              amount: m.amount,
                              isIncome: m.esIngresoReal,
                              isExpense: m.esGastoReal,
                              style: AppText.money(
                                size: 36,
                                weight: FontWeight.w800,
                                color: m.esIngresoReal ? MgColors.up : MgColors.ink,
                              ),
                            ),
                          const SizedBox(height: 6),

                          // Nombre / Comercio
                          InkWell(
                            onTap: () => showAliasDialog(context, ref, m.merchant),
                            borderRadius: BorderRadius.circular(6),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    displayName(m.merchant, aliases),
                                    style: const TextStyle(
                                      fontFamily: AppText.fontFamily,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w500,
                                      color: MgColors.ink2,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  const Icon(
                                    Icons.edit_note_rounded,
                                    size: 16,
                                    color: MgColors.ink3,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Aviso si está pendiente
                    if (isPending) ...[
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: MgColors.accSoft,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: MgColors.accLine, width: 1),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.info_outline_rounded,
                              size: 18,
                              color: MgColors.acc2,
                            ),
                            const SizedBox(width: 10),
                            const Expanded(
                              child: Text(
                                'Este movimiento está pendiente de confirmación.',
                                style: TextStyle(
                                  fontFamily: AppText.fontFamily,
                                  fontSize: 12.5,
                                  color: MgColors.ink,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: () async {
                                await ref
                                    .read(expensesStateProvider.notifier)
                                    .confirmMovimiento(m.id);
                                if (context.mounted) {
                                  MgToast.show(
                                    context,
                                    message: m.esIngreso
                                        ? 'Ingreso confirmado'
                                        : 'Gasto confirmado',
                                  );
                                }
                              },
                              child: const Text('Confirmar'),
                            ),
                          ],
                        ),
                      ),
                    ],

                    // 3. Tarjeta de información (.card + .kv)
                    MgCard(
                      margin: const EdgeInsets.only(top: 18),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 6,
                      ),
                      child: Column(
                        children: [
                          _buildKvRow(
                            icon: Icons.label_outline_rounded,
                            label: 'Categoría',
                            value: catLabel,
                            onTap: () => _pickCategory(context, m),
                          ),
                          _buildKvRow(
                            icon: Icons.calendar_today_outlined,
                            label: 'Fecha',
                            value: _formatDetailDate(m.date),
                          ),
                          _buildKvRow(
                            icon: Icons.credit_card_outlined,
                            label: m.esIngreso ? 'Recibido por' : 'Pagado con',
                            value: [sourceLabel(m.source), if (m.tarjeta != null) m.tarjeta!].join(' · '),
                          ),
                          // A quién se pagó, si el comercio ya es otro («Tottus», pagado a «Ana Pérez»).
                          if (!m.esIngreso &&
                              m.pagadoA != null &&
                              m.pagadoA!.trim().toLowerCase() != m.merchant.trim().toLowerCase())
                            _buildKvRow(
                              icon: Icons.person_outline_rounded,
                              label: 'Pagado a',
                              value: m.pagadoA!,
                            ),
                          if (m.esEnOtraMoneda)
                            _buildKvRow(
                              icon: Icons.currency_exchange_rounded,
                              label: 'En dólares',
                              value: hidden
                                  ? hiddenAmount
                                  : m.tipoCambio == null
                                      ? '${formatMoneda(m.moneda!, m.montoOriginal!)} · falta el tipo de cambio'
                                      : '${formatMoneda(m.moneda!, m.montoOriginal!)} · cambio ${m.tipoCambio!.toStringAsFixed(3)}',
                            ),
                          _buildKvRow(
                            icon: Icons.history_rounded,
                            label: 'Registrado',
                            value: _channelText(m),
                          ),
                          _buildOwnTransferRow(m),
                          if (m.notes.isNotEmpty && m.notes != 'Registro manual')
                            _buildKvRow(
                              icon: Icons.sticky_note_2_outlined,
                              label: 'Nota',
                              value: m.notes,
                            ),
                        ],
                      ),
                    ),

                    // 4. Tarjeta de límite de categoría (si aplica)
                    if (m.esGasto && spentInCat > 0) ...[
                      const SizedBox(height: 12),
                      MgCard(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 28,
                                  height: 28,
                                  decoration: BoxDecoration(
                                    color: catColor.withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(9),
                                  ),
                                  child: Center(
                                    child: Icon(
                                      CategoryIcon.iconForCategory(m.category),
                                      size: 15,
                                      color: catColor,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 9),
                                Text(
                                  'Gasto en ${catLabel.toLowerCase()}',
                                  style: const TextStyle(
                                    fontFamily: AppText.fontFamily,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: MgColors.ink,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            ProgressBar(
                              percent: (spentInCat / (spentInCat + 300)).clamp(0.0, 1.0),
                              color: catColor,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Llevas ${formatSoles(spentInCat)} gastados este mes',
                              style: const TextStyle(
                                fontFamily: AppText.fontFamily,
                                fontSize: 11.5,
                                color: MgColors.ink2,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    // 5. Ubicación en mapa
                    const SizedBox(height: 12),
                    if (m.tieneUbicacion) ...[
                      _MapCard(movimiento: m),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: () => ref
                              .read(expensesStateProvider.notifier)
                              .removeLocation(m.id),
                          child: Text(
                            'Quitar ubicación de este ${kind.toLowerCase()}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: MgColors.down,
                            ),
                          ),
                        ),
                      ),
                    ] else
                      _addLocationRow(context, m),

                    // 6. Texto original de notificación
                    if (m.textoOriginal.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Theme(
                        data: Theme.of(context).copyWith(
                          dividerColor: Colors.transparent,
                        ),
                        child: ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          title: const Text(
                            'Texto original detectado',
                            style: TextStyle(
                              fontFamily: AppText.fontFamily,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: MgColors.ink2,
                            ),
                          ),
                          children: [
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: MgColors.card,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: MgColors.borderTenue,
                                  width: 1,
                                ),
                              ),
                              child: SelectableText(
                                m.textoOriginal,
                                style: const TextStyle(
                                  fontFamily: AppText.fontFamily,
                                  fontSize: 12,
                                  color: MgColors.ink3,
                                  height: 1.4,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 20),

                    // 7. Botones inferiores (.mv-dock)
                    Row(
                      children: [
                        Expanded(
                          child: Material(
                            color: Colors.transparent,
                            borderRadius: BorderRadius.circular(16),
                            child: InkWell(
                              onTap: () => showMovementComparison(context, m),
                              borderRadius: BorderRadius.circular(16),
                              child: Container(
                                height: 52,
                                decoration: BoxDecoration(
                                  color: MgColors.soft,
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: const Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.compare_arrows_rounded,
                                      size: 18,
                                      color: MgColors.ink,
                                    ),
                                    SizedBox(width: 8),
                                    Text(
                                      'Comparar',
                                      style: TextStyle(
                                        fontFamily: AppText.fontFamily,
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w600,
                                        color: MgColors.ink,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Material(
                            color: Colors.transparent,
                            borderRadius: BorderRadius.circular(16),
                            child: InkWell(
                              onTap: () => _edit(context, m),
                              borderRadius: BorderRadius.circular(16),
                              child: Container(
                                height: 52,
                                decoration: BoxDecoration(
                                  color: MgColors.acc,
                                  borderRadius: BorderRadius.circular(16),
                                  boxShadow: [
                                    BoxShadow(
                                      color: MgColors.acc.withValues(alpha: 0.35),
                                      blurRadius: 18,
                                      offset: const Offset(0, 8),
                                    ),
                                  ],
                                ),
                                child: const Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.edit_outlined,
                                      size: 18,
                                      color: Colors.white,
                                    ),
                                    SizedBox(width: 8),
                                    Text(
                                      'Editar',
                                      style: TextStyle(
                                        fontFamily: AppText.fontFamily,
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Botón Eliminar
                    Center(
                      child: TextButton.icon(
                        onPressed: () => _confirmDelete(context, m),
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 18,
                          color: MgColors.down,
                        ),
                        label: Text(
                          'Eliminar $kind',
                          style: const TextStyle(
                            fontFamily: AppText.fontFamily,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: MgColors.down,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBackButton(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: _close,
        borderRadius: BorderRadius.circular(19),
        child: Container(
          width: 38,
          height: 38,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            color: MgColors.soft,
          ),
          child: const Center(
            child: Icon(
              Icons.arrow_back_rounded,
              size: 19,
              color: MgColors.ink,
            ),
          ),
        ),
      ),
    );
  }

  /// «Entre mis cuentas»: una transferencia a otra cuenta tuya no suma a gastos ni ingresos.
  Widget _buildOwnTransferRow(Movimiento m) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          const Icon(Icons.swap_horiz_rounded, size: 17, color: MgColors.ink3),
          const SizedBox(width: 11),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Entre mis cuentas',
                  style: TextStyle(fontFamily: AppText.fontFamily, fontSize: 12.5, color: MgColors.ink2),
                ),
                SizedBox(height: 2),
                Text(
                  'No suma a gastos ni ingresos',
                  style: TextStyle(fontFamily: AppText.fontFamily, fontSize: 11, color: MgColors.ink3),
                ),
              ],
            ),
          ),
          Switch(
            value: m.entreMisCuentas,
            onChanged: (v) => ref
                .read(expensesStateProvider.notifier)
                .updateExpense(m.copyWith(entreMisCuentas: v)),
          ),
        ],
      ),
    );
  }

  Widget _buildKvRow({
    required IconData icon,
    required String label,
    required String value,
    VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            Icon(icon, size: 17, color: MgColors.ink3),
            const SizedBox(width: 11),
            SizedBox(
              width: 88,
              child: Text(
                label,
                style: const TextStyle(
                  fontFamily: AppText.fontFamily,
                  fontSize: 12.5,
                  color: MgColors.ink2,
                ),
              ),
            ),
            Expanded(
              child: Text(
                value,
                textAlign: TextAlign.right,
                style: const TextStyle(
                  fontFamily: AppText.fontFamily,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: MgColors.ink,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (onTap != null) ...[
              const SizedBox(width: 4),
              const Icon(
                Icons.chevron_right_rounded,
                size: 16,
                color: MgColors.ink3,
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _formatDetailDate(DateTime d) {
    final text = DateFormat("EEEE d 'de' MMMM, HH:mm", 'es').format(d);
    return toBeginningOfSentenceCase(text)!;
  }

  String _channelText(Movimiento m) {
    switch (m.canal) {
      case CanalMovimiento.notificacion:
        return m.source == PaymentSource.googlePay
            ? 'Automático (Google Wallet)'
            : 'Automático (Notificación)';
      case CanalMovimiento.wallet:
        return 'Automático (Apple Wallet)';
      case CanalMovimiento.captura:
        return 'Desde captura';
      case CanalMovimiento.manual:
        return 'Manual';
    }
  }

  Widget _addLocationRow(BuildContext context, Movimiento m) {
    return MgCard(
      padding: const EdgeInsets.all(14),
      child: InkWell(
        onTap: _locating ? null : () => _addLocation(context, m),
        child: Row(
          children: [
            const Icon(Icons.location_on_outlined, size: 20, color: MgColors.ink2),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Agregar ubicación',
                    style: TextStyle(
                      fontFamily: AppText.fontFamily,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: MgColors.ink,
                    ),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Elige en el mapa dónde pagaste',
                    style: TextStyle(
                      fontFamily: AppText.fontFamily,
                      fontSize: 11.5,
                      color: MgColors.ink2,
                    ),
                  ),
                ],
              ),
            ),
            if (_locating)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              const Icon(Icons.chevron_right_rounded, size: 18, color: MgColors.ink3),
          ],
        ),
      ),
    );
  }

  Future<void> _addLocation(BuildContext context, Movimiento m) async {
    final service = ref.read(locationServiceProvider);
    final notifier = ref.read(expensesStateProvider.notifier);
    setState(() => _locating = true);
    final result = await service.captureCurrent(withAddress: !Env.hasMapsKey);
    if (!mounted) return;
    setState(() => _locating = false);

    final location = result.location;
    if (location != null) {
      // Con mapa, se elige el lugar: si lo agregas después, ya no estás donde pagaste.
      if (Env.hasMapsKey && context.mounted) {
        final start = LatLng(location.latitude, location.longitude);
        final picked = await PlacePickerScreen.show(
          context,
          start: start,
          merchant: m.merchant,
          category: m.category,
          amount: m.amount,
        );
        if (picked == null || !mounted) return;
        // Si no se movió, es la ubicación del teléfono (con su precisión); si se movió, el
        // punto elegido (sin precisión: lo puso el usuario).
        final moved = Geolocator.distanceBetween(
              start.latitude, start.longitude, picked.latitude, picked.longitude) > 15;
        final point = moved ? picked : start;
        await notifier.setLocation(
          m.id,
          CapturedLocation(
            latitude: point.latitude,
            longitude: point.longitude,
            accuracy: moved ? null : location.accuracy,
            place: await service.addressOf(point.latitude, point.longitude),
          ),
        );
        return;
      }
      await notifier.setLocation(m.id, location);
      return;
    }
    if (context.mounted) {
      MgToast.show(context, message: result.message);
    }
  }

  void _pickCategory(BuildContext context, Movimiento m) {
    var remember = m.esGasto;
    final propias = ref.read(customCategoriesProvider).where((c) => c.tipo == m.tipo).toList();

    showAdaptiveSheet(
      context: context,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) => MgSheet(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Cambiar categoría',
                  style: TextStyle(
                    fontFamily: AppText.fontFamily,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: MgColors.ink,
                  ),
                ),
                if (m.esGasto)
                  CheckboxListTile(
                    value: remember,
                    onChanged: (v) => setSheet(() => remember = v ?? false),
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                    activeColor: MgColors.acc,
                    title: Text(
                      'Aplicar a todos los pagos de «${displayName(m.merchant, ref.read(aliasesProvider))}»',
                      style: const TextStyle(
                        fontFamily: AppText.fontFamily,
                        fontSize: 12.5,
                        color: MgColors.ink2,
                      ),
                    ),
                  ),
                for (final cat in Categoria.paraTipo(m.tipo))
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    leading: CategoryIcon(category: cat, size: 34),
                    title: Text(
                      categoryLabel(cat),
                      style: const TextStyle(
                        fontFamily: AppText.fontFamily,
                        fontSize: 14,
                        color: MgColors.ink,
                      ),
                    ),
                    trailing: m.categoriaPropia == null && cat == m.category
                        ? const Icon(Icons.check_rounded, color: MgColors.acc, size: 20)
                        : null,
                    onTap: () {
                      ref
                          .read(expensesStateProvider.notifier)
                          .changeCategory(m.id, cat, remember: remember);
                      Navigator.pop(context);
                    },
                  ),
                for (final p in propias)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    leading: Icon(customIconFor(p.icono), color: MgColors.acc2),
                    title: Text(
                      p.nombre,
                      style: const TextStyle(
                        fontFamily: AppText.fontFamily,
                        fontSize: 14,
                        color: MgColors.ink,
                      ),
                    ),
                    trailing: m.categoriaPropia == p.id
                        ? const Icon(Icons.check_rounded, color: MgColors.acc, size: 20)
                        : null,
                    onTap: () {
                      ref
                          .read(expensesStateProvider.notifier)
                          .changeCategory(m.id, p.base, remember: remember, propia: p.id);
                      Navigator.pop(context);
                    },
                  ),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: const Icon(Icons.add_circle_outline_rounded, color: MgColors.acc),
                  title: const Text(
                    'Nueva categoría',
                    style: TextStyle(
                      fontFamily: AppText.fontFamily,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: MgColors.acc2,
                    ),
                  ),
                  onTap: () async {
                    final created = await showNewCategorySheet(context, ref, m.tipo);
                    if (created == null) return;
                    ref
                        .read(expensesStateProvider.notifier)
                        .changeCategory(m.id, created.base, remember: remember, propia: created.id);
                    if (context.mounted) Navigator.pop(context);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// «Editar»: monto, comercio, a quién se pagó (Yape, Plin, transferencia), fecha y hora, con
  /// qué se pagó y nota. En un yape el aviso trae a la persona («Ana Pérez»): queda en «Pagado
  /// a» y el comercio («Tottus») se escribe aparte.
  void _edit(BuildContext context, Movimiento m) {
    final merchant = TextEditingController(text: m.merchant);
    final amount = TextEditingController(text: m.amount.toStringAsFixed(2));
    final notes = TextEditingController(
        text: m.notes == 'Registro manual' ? '' : m.notes);
    final pagadoA = TextEditingController(
        text: m.pagadoA ?? (m.source.pagaAPersonas ? m.merchant : ''));
    var date = m.date;
    var source = m.source;
    String? error;

    Future<void> pickDate(StateSetter setSheet, BuildContext sheetContext) async {
      final day = await showDatePicker(
        context: sheetContext,
        initialDate: date,
        firstDate: DateTime(2000),
        lastDate: DateTime.now().add(const Duration(days: 1)),
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.dark(
            primary: MgColors.acc,
            onPrimary: Colors.white,
            surface: MgColors.card,
            onSurface: MgColors.ink,
          ),
        ),
        child: child!,
      ),
      );
      if (day == null || !sheetContext.mounted) return;
      final time = await showTimePicker(
        context: sheetContext,
        initialTime: TimeOfDay.fromDateTime(date),
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.dark(
            primary: MgColors.acc,
            onPrimary: Colors.white,
            surface: MgColors.card,
            onSurface: MgColors.ink,
          ),
        ),
        child: child!,
      ),
      );
      final t = time ?? TimeOfDay.fromDateTime(date);
      setSheet(() => date = DateTime(day.year, day.month, day.day, t.hour, t.minute));
    }

    showAdaptiveSheet(
      context: context,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) => MgSheet(
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom,
          ),
          child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Editar ${m.esIngreso ? 'ingreso' : 'gasto'}',
                style: const TextStyle(
                  fontFamily: AppText.fontFamily,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: MgColors.ink,
                ),
              ),
              const SizedBox(height: 14),
              MgField(
                controller: amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                hintText: 'S/ 0.00',
                labelText: 'Monto',
              ),
              const SizedBox(height: 10),
              MgField(
                controller: merchant,
                labelText: m.esIngreso ? 'De quién' : 'Comercio',
                hintText: m.esIngreso ? 'Ej.: Ana Pérez, sueldo' : 'Ej.: Tottus, Uber, Netflix',
              ),
              // Solo donde el aviso trae a una persona (Yape, Plin, Lemon, transferencia) o si ya
              // hay un nombre guardado: en una compra con tarjeta el comercio basta.
              if (!m.esIngreso && (source.pagaAPersonas || pagadoA.text.trim().isNotEmpty)) ...[
                const SizedBox(height: 10),
                MgField(
                  controller: pagadoA,
                  labelText: 'Pagado a (persona o entidad)',
                  hintText: 'Ej.: Ana Pérez, Vana',
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(4, 6, 4, 0),
                  child: Text(
                    'En un Yape o un Plin es el nombre que trae el aviso. El comercio es dónde compraste.',
                    style: TextStyle(fontFamily: AppText.fontFamily, fontSize: 11.5, color: MgColors.ink2),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              _EditPickerRow(
                icon: Icons.calendar_today_outlined,
                label: 'Fecha y hora',
                value: _formatEditDate(date),
                onTap: () => pickDate(setSheet, context),
              ),
              const SizedBox(height: 12),
              Text(
                m.esIngreso ? 'Recibido por' : 'Pagado con',
                style: const TextStyle(fontFamily: AppText.fontFamily, fontSize: 12, color: MgColors.ink2),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final s in _editableSources(m.source))
                    ChoiceChip(
                      // «Otro» (no «Manual»): aquí es con qué pagaste, no cómo se registró.
                      label: Text(s == PaymentSource.otro ? 'Otro' : sourceLabel(s)),
                      selected: s == source,
                      onSelected: (_) => setSheet(() => source = s),
                      selectedColor: MgColors.accSoft,
                      backgroundColor: MgColors.soft,
                      side: BorderSide(color: s == source ? MgColors.accLine : MgColors.line),
                      labelStyle: TextStyle(
                        fontFamily: AppText.fontFamily,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: s == source ? MgColors.acc2 : MgColors.ink,
                      ),
                      showCheckmark: false,
                    ),
                ],
              ),
              const SizedBox(height: 12),
              MgField(
                controller: notes,
                labelText: 'Nota (opcional)',
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(error!, style: const TextStyle(fontFamily: AppText.fontFamily, fontSize: 12.5, color: MgColors.down)),
                ),
              const SizedBox(height: 16),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: MgColors.acc,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 16),
                ),
                onPressed: () {
                  final value = double.tryParse(amount.text.replaceAll(',', '.'));
                  if (value == null || value <= 0) {
                    setSheet(() => error = 'Escribe un monto mayor que cero.');
                    return;
                  }
                  if (merchant.text.trim().isEmpty) {
                    setSheet(() => error = m.esIngreso ? 'Escribe de quién es.' : 'Escribe el comercio.');
                    return;
                  }
                  final payee = pagadoA.text.trim();
                  ref.read(expensesStateProvider.notifier).updateExpense(m.copyWith(
                        amount: value,
                        merchant: merchant.text.trim(),
                        notes: notes.text.trim(),
                        date: date,
                        source: source,
                        pagadoA: m.esIngreso || payee.isEmpty ? null : payee,
                        quitarPagadoA: !m.esIngreso && payee.isEmpty,
                      ));
                  Navigator.pop(context);
                },
                child: const Text('Guardar cambios'),
              ),
            ],
          ),
          ),
        ),
        ),
      ),
    ).whenComplete(() => disposeControllersLater([merchant, amount, notes, pagadoA]));
  }

  /// «Domingo 29 de noviembre, 12:21».
  static String _formatEditDate(DateTime d) {
    final s = DateFormat("EEEE d 'de' MMMM, HH:mm", 'es').format(d);
    return '${s[0].toUpperCase()}${s.substring(1)}';
  }

  /// Con qué se pudo pagar: las billeteras, la tarjeta, el efectivo y la transferencia. La fuente
  /// actual siempre aparece, aunque sea una que no se elige a mano.
  static List<PaymentSource> _editableSources(PaymentSource current) {
    const base = [
      PaymentSource.yape,
      PaymentSource.plin,
      PaymentSource.lemon,
      PaymentSource.tarjeta,
      PaymentSource.googlePay,
      PaymentSource.transferencia,
      PaymentSource.efectivo,
      PaymentSource.otro,
    ];
    return base.contains(current) ? base : [current, ...base];
  }

  Future<void> _confirmDelete(BuildContext context, Movimiento m) async {
    final kind = m.esIngreso ? 'ingreso' : 'gasto';
    final aliases = ref.read(aliasesProvider);

    final ok = await ConfirmSheet.show(
      context,
      title: '¿Eliminar $kind?',
      message:
          'Se borrará «${displayName(m.merchant, aliases)}» por ${formatSoles(m.amount)} de tu historial.',
      confirmLabel: 'Eliminar',
      isDestructive: true,
    );

    if (ok != true || !context.mounted) return;

    final notifier = ref.read(expensesStateProvider.notifier);
    await notifier.deleteExpense(m.id);
    if (!context.mounted) return;
    _close();
    MgToast.show(
      context,
      message: '${kind[0].toUpperCase()}${kind.substring(1)} eliminado',
      actionLabel: 'Deshacer',
      onAction: () => notifier.restoreExpense(m),
    );
  }
}

/// Tarjeta pequeña con mapa, dirección, precisión y marcador personalizado de MiGasto.
class _MapCard extends ConsumerStatefulWidget {
  const _MapCard({required this.movimiento});

  final Movimiento movimiento;

  @override
  ConsumerState<_MapCard> createState() => _MapCardState();
}

class _MapCardState extends ConsumerState<_MapCard> {
  BitmapDescriptor? _customIcon;
  String? _resolvedKey;

  void _ensureMarkerLoaded(MgMapMarkerSpec spec) {
    if (!Env.hasMapsKey) return;
    final cached = MgMapMarkerBitmap.peek(spec);
    final key = MgMapMarkerBitmap.cacheKey(spec);
    if (cached != null) {
      _customIcon = cached;
      _resolvedKey = key;
      return;
    }
    if (_resolvedKey == key) return;
    _resolvedKey = key;
    MgMapMarkerBitmap.resolve(spec).then((bmp) {
      if (!mounted || _resolvedKey != key) return;
      setState(() => _customIcon = bmp);
    });
  }

  /// Abre el mapa grande en la ubicación guardada; si se mueve el punto, se guarda el nuevo
  /// lugar (elegido a mano: sin precisión) con su dirección.
  Future<void> _editLocation(BuildContext context, Movimiento m, LatLng current) async {
    final service = ref.read(locationServiceProvider);
    final notifier = ref.read(expensesStateProvider.notifier);
    final picked = await PlacePickerScreen.show(
      context,
      start: current,
      merchant: m.merchant,
      category: m.category,
      amount: m.amount,
    );
    if (picked == null || !mounted) return;
    final moved = Geolocator.distanceBetween(
            current.latitude, current.longitude, picked.latitude, picked.longitude) > 3;
    if (!moved) return;
    await notifier.setLocation(
      m.id,
      CapturedLocation(
        latitude: picked.latitude,
        longitude: picked.longitude,
        accuracy: null,
        place: await service.addressOf(picked.latitude, picked.longitude),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.movimiento;
    final markerStyle = ref.watch(mapMarkerStyleProvider);
    final darkMap = ref.watch(mapDarkThemeProvider);
    final showTopChip = ref.watch(mapMarkerChipProvider);
    final aliases = ref.watch(aliasesProvider);

    final point = LatLng(m.latitud!, m.longitud!);
    final address =
        m.lugar ?? '${m.latitud!.toStringAsFixed(5)}, ${m.longitud!.toStringAsFixed(5)}';
    final precision =
        m.precision == null ? '' : ' · precisión ±${m.precision!.round()} m';

    final merchantLabel = displayName(m.merchant, aliases);
    final signedAmount = '${m.esIngreso ? '+' : '-'}${formatSoles(m.amount)}';
    final spec = MgMapMarkerSpec(
      style: markerStyle,
      category: m.category,
      title: merchantLabel,
      amountText: signedAmount,
      darkMap: darkMap,
      showTopChip: showTopChip,
    );
    _ensureMarkerLoaded(spec);

    final catColor = CategoryIcon.colorForCategory(m.category);

    return MgCard(
      padding: EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (Env.hasMapsKey)
              SizedBox(
                height: 152,
                // Tocar el mapa abre el mapa grande para mover la ubicación.
                // En iPhone el mapa nativo se queda con el toque: el mapa mismo avisa (onTap) y no se
                // mueve ni hace zoom; el botón «Cambiar» de encima hace lo mismo.
                child: _TapToEditMap(onTap: () => _editLocation(context, m, point), child: GoogleMap(
                    // Con otra ubicación se crea de nuevo: la cámara inicial es la del punto nuevo.
                    key: ValueKey(point),
                    onTap: (_) => _editLocation(context, m, point),
                    scrollGesturesEnabled: false,
                    zoomGesturesEnabled: false,
                    rotateGesturesEnabled: false,
                    tiltGesturesEnabled: false,
                    initialCameraPosition:
                        CameraPosition(target: point, zoom: 16),
                    // El marcador crece hacia arriba desde el punto (con el chip, casi 100 px): se
                    // reserva ese alto arriba para que el marcador entero quede centrado y sin cortes.
                    padding: EdgeInsets.only(top: spec.computeSize().height),
                    style: darkMap ? MgMapStyles.dark : null,
                    markers: {
                      Marker(
                        markerId: const MarkerId('pago'),
                        position: point,
                        icon: _customIcon ??
                            BitmapDescriptor.defaultMarkerWithHue(
                              BitmapDescriptor.hueViolet,
                            ),
                        anchor: MgMapMarkerBitmap.anchorFor(spec),
                        onTap: () => _editLocation(context, m, point),
                        consumeTapEvents: true,
                      ),
                    },
                    circles: {
                      if (m.precision != null && m.precision! > 0)
                        Circle(
                          circleId: const CircleId('precision_pago'),
                          center: point,
                          radius: m.precision!.clamp(8.0, 90.0),
                          fillColor: catColor.withValues(alpha: 0.14),
                          strokeColor: catColor.withValues(alpha: 0.42),
                          strokeWidth: 1,
                        ),
                    },
                    liteModeEnabled:
                        defaultTargetPlatform == TargetPlatform.android,
                    zoomControlsEnabled: false,
                    mapToolbarEnabled: false,
                    myLocationButtonEnabled: false,
                    compassEnabled: false,
                  )),
              ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: catColor.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.location_on_outlined,
                      size: 17,
                      color: catColor,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          address,
                          style: const TextStyle(
                            fontFamily: AppText.fontFamily,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: MgColors.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          m.precision == null
                              ? 'Elegida en el mapa'
                              : 'Ubicación del teléfono$precision',
                          style: const TextStyle(
                            fontFamily: AppText.fontFamily,
                            fontSize: 11.5,
                            color: MgColors.ink2,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// El mapa chico del detalle con el botón «Cambiar» arriba a la derecha, para que se note que se
/// puede tocar. El toque sobre el mapa lo avisa el propio mapa (en iPhone es una vista nativa).
class _TapToEditMap extends StatelessWidget {
  const _TapToEditMap({required this.onTap, required this.child});

  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Cambiar la ubicación',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Stack(
          fit: StackFit.expand,
          children: [
            child,
            Positioned(
              top: 10,
              right: 10,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: MgColors.card.withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: MgColors.line),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.edit_location_alt_outlined, size: 14, color: MgColors.acc2),
                    SizedBox(width: 5),
                    Text(
                      'Cambiar',
                      style: TextStyle(
                        fontFamily: AppText.fontFamily,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: MgColors.ink,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Fila tocable de «Editar» («Fecha y hora · Domingo 29 de noviembre, 12:21 ›»).
class _EditPickerRow extends StatelessWidget {
  const _EditPickerRow({required this.icon, required this.label, required this.value, required this.onTap});

  final IconData icon;
  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: MgColors.soft,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(icon, size: 18, color: MgColors.ink2),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: const TextStyle(fontFamily: AppText.fontFamily, fontSize: 11.5, color: MgColors.ink2)),
                    const SizedBox(height: 2),
                    Text(value,
                        style: const TextStyle(
                            fontFamily: AppText.fontFamily, fontSize: 14, fontWeight: FontWeight.w600, color: MgColors.ink)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, size: 18, color: MgColors.ink3),
            ],
          ),
        ),
      ),
    );
  }
}
