import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/navigation/close_or_home.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/mg_colors.dart';
import '../../core/widgets/widgets.dart';
import '../../data/services/nlp_classifier_service.dart';
import '../../data/services/payment_reader.dart';
import '../../domain/entities/movimiento.dart';
import '../../shared/format.dart';
import '../../shared/labels.dart';
import '../providers.dart';

/// Lo que se leyó de una captura compartida a MiGasto (Android): el pago, si se entendió, y el
/// texto que se leyó. La imagen no se guarda.
class CaptureDraft {
  const CaptureDraft({required this.parsed, required this.rawText});

  final ParsedPayment? parsed;
  final String rawText;
}

/// «Guardar en MiGasto»: confirma lo que se leyó de la captura antes de guardarlo, como la
/// extensión para compartir del iPhone. Si no se pudo leer, llega vacío para completarlo.
class CaptureScreen extends ConsumerStatefulWidget {
  const CaptureScreen({super.key, required this.draft});

  final CaptureDraft draft;

  @override
  ConsumerState<CaptureScreen> createState() => _CaptureScreenState();
}

class _CaptureScreenState extends ConsumerState<CaptureScreen> {
  late final ParsedPayment? _parsed = widget.draft.parsed;
  late bool _isIncome = _parsed?.isIncome ?? false;
  late final _amount = TextEditingController(text: _parsed == null ? '' : _parsed.amount.toStringAsFixed(2));
  late final _peer = TextEditingController(
      text: _parsed == null || _parsed.peer == 'Desconocido' ? '' : _parsed.peer);
  late PaymentSource _source = PaymentSource.values
      .firstWhere((s) => s.name == _parsed?.provider, orElse: () => PaymentSource.otro);
  late Categoria _category = _suggestCategory();
  String? _error;
  bool _saving = false;

  static const _sources = [
    PaymentSource.yape,
    PaymentSource.plin,
    PaymentSource.lemon,
    PaymentSource.tarjeta,
    PaymentSource.transferencia,
    PaymentSource.efectivo,
    PaymentSource.otro,
  ];

  Categoria _suggestCategory() {
    final peer = _peer.text.trim();
    return _isIncome
        ? NlpClassifierService.classifyIncome(widget.draft.rawText, peer)
        : NlpClassifierService.classify(widget.draft.rawText, peer);
  }

  @override
  void dispose() {
    _amount.dispose();
    _peer.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final amount = double.tryParse(_amount.text.trim().replaceAll(',', '.'));
    if (amount == null || amount <= 0) {
      setState(() => _error = 'Escribe un monto mayor que cero.');
      return;
    }
    setState(() => _saving = true);
    final peer = _peer.text.trim();
    final saved = await ref.read(expensesStateProvider.notifier).addFromCapture({
      'amount': amount,
      'peer': peer.isEmpty ? 'Desconocido' : peer,
      'provider': _source.name,
      'type': _isIncome ? 'ingreso' : 'gasto',
      'channel': 'captura',
      'category': _category.name,
      'rawText': widget.draft.rawText.length > 400 ? widget.draft.rawText.substring(0, 400) : widget.draft.rawText,
      'confirmed': true,
      'at': DateTime.now().millisecondsSinceEpoch,
    });
    if (!mounted) return;
    setState(() => _saving = false);
    if (!saved) {
      setState(() => _error = 'Ya registraste este pago hace un momento (mismo monto y app).');
      return;
    }
    closeOrHome(context);
    MgToast.show(context, message: '${_isIncome ? 'Ingreso' : 'Gasto'} de ${formatSoles(amount)} guardado.');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: MgColors.bg,
      appBar: AppBar(
        backgroundColor: MgColors.bg,
        leading: IconButton(
          tooltip: 'Cancelar',
          icon: const Icon(Icons.close_rounded, color: MgColors.ink),
          onPressed: () => closeOrHome(context),
        ),
        title: const Text(
          'Guardar en MiGasto',
          style: TextStyle(fontFamily: AppText.fontFamily, fontSize: 16, fontWeight: FontWeight.w700, color: MgColors.ink),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
          children: [
            MgSegmented<bool>(
              items: const {false: 'Gasto', true: 'Ingreso'},
              selected: _isIncome,
              onChanged: (v) => setState(() {
                _isIncome = v;
                _category = _suggestCategory();
              }),
            ),
            const SizedBox(height: 14),
            MgField(
              controller: _amount,
              labelText: 'Monto (S/)',
              hintText: '0.00',
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
            ),
            const SizedBox(height: 10),
            MgField(
              controller: _peer,
              labelText: _isIncome ? 'De quién' : 'Comercio',
              hintText: _isIncome ? 'Ej.: Ana Pérez' : 'Ej.: Tottus, Vana',
            ),
            const SizedBox(height: 14),
            Text(_isIncome ? 'Recibido por' : 'Pagado con',
                style: const TextStyle(fontFamily: AppText.fontFamily, fontSize: 12, color: MgColors.ink2)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final s in _sources)
                  ChoiceChip(
                    label: Text(s == PaymentSource.otro ? 'Otro' : sourceLabel(s)),
                    selected: s == _source,
                    onSelected: (_) => setState(() => _source = s),
                    selectedColor: MgColors.accSoft,
                    backgroundColor: MgColors.soft,
                    side: BorderSide(color: s == _source ? MgColors.accLine : MgColors.line),
                    labelStyle: TextStyle(
                      fontFamily: AppText.fontFamily,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: s == _source ? MgColors.acc2 : MgColors.ink,
                    ),
                    showCheckmark: false,
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Material(
              color: MgColors.soft,
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () async {
                  final picked = await CategorySheet.show(
                    context,
                    selected: _category,
                    tipo: _isIncome ? TipoMovimiento.ingreso : TipoMovimiento.gasto,
                  );
                  if (picked != null) setState(() => _category = picked);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                  child: Row(
                    children: [
                      const Icon(Icons.label_outline_rounded, size: 18, color: MgColors.ink2),
                      const SizedBox(width: 10),
                      const Text('Categoría',
                          style: TextStyle(fontFamily: AppText.fontFamily, fontSize: 13.5, color: MgColors.ink2)),
                      const Spacer(),
                      Text(categoryLabel(_category),
                          style: const TextStyle(
                              fontFamily: AppText.fontFamily, fontSize: 13.5, fontWeight: FontWeight.w600, color: MgColors.ink)),
                      const Icon(Icons.chevron_right_rounded, size: 18, color: MgColors.ink3),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            if (_parsed == null)
              const Padding(
                padding: EdgeInsets.only(bottom: 6),
                child: Text('No pudimos leer este pago. Completa el monto y el comercio.',
                    style: TextStyle(fontFamily: AppText.fontFamily, fontSize: 12.5, color: MgColors.warn)),
              ),
            const Text('La captura no se guarda; solo el texto que leímos.',
                style: TextStyle(fontFamily: AppText.fontFamily, fontSize: 12, color: MgColors.ink3)),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(_error!,
                    style: const TextStyle(fontFamily: AppText.fontFamily, fontSize: 12.5, color: MgColors.down)),
              ),
            const SizedBox(height: 18),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: MgColors.acc,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                padding: const EdgeInsets.symmetric(vertical: 16),
              ),
              onPressed: _saving ? null : _save,
              child: const Text('Guardar',
                  style: TextStyle(fontFamily: AppText.fontFamily, fontSize: 15, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ),
    );
  }
}
