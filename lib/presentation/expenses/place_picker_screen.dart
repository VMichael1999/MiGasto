import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../core/theme/app_tokens.dart';
import '../../core/theme/mg_colors.dart';

/// «Agregar ubicación»: el mapa empieza donde estás y lo mueves hasta donde pagaste (si lo
/// agregas después, ya no estás en la tienda). El pin queda fijo al centro; se guarda el punto
/// que está debajo. Devuelve ese punto, o `null` si se cancela.
class PlacePickerScreen extends StatefulWidget {
  const PlacePickerScreen({super.key, required this.start, required this.merchant});

  final LatLng start;

  /// Para el título: «¿Dónde pagaste en Tottus?».
  final String merchant;

  static Future<LatLng?> show(BuildContext context, {required LatLng start, required String merchant}) {
    return Navigator.of(context, rootNavigator: true).push<LatLng>(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => PlacePickerScreen(start: start, merchant: merchant),
    ));
  }

  @override
  State<PlacePickerScreen> createState() => _PlacePickerScreenState();
}

class _PlacePickerScreenState extends State<PlacePickerScreen> {
  late LatLng _target = widget.start;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: MgColors.bg,
      appBar: AppBar(
        backgroundColor: MgColors.bg,
        title: Text(
          '¿Dónde pagaste en ${widget.merchant}?',
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontFamily: AppText.fontFamily,
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: MgColors.ink,
          ),
        ),
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child: GoogleMap(
              initialCameraPosition: CameraPosition(target: widget.start, zoom: 17),
              onCameraMove: (p) => _target = p.target,
              zoomControlsEnabled: false,
              mapToolbarEnabled: false,
              myLocationEnabled: true,
              myLocationButtonEnabled: false,
              compassEnabled: false,
            ),
          ),
          // El pin apunta al centro con la punta: se sube la mitad de su alto.
          const IgnorePointer(
            child: Center(
              child: Padding(
                padding: EdgeInsets.only(bottom: 44),
                child: Icon(Icons.location_on_rounded, size: 44, color: MgColors.acc),
              ),
            ),
          ),
          Positioned(
            left: 18,
            right: 18,
            bottom: 18,
            child: SafeArea(
              top: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: MgColors.card,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: MgColors.line),
                    ),
                    child: const Text(
                      'Mueve el mapa hasta el lugar donde pagaste.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontFamily: AppText.fontFamily, fontSize: 12.5, color: MgColors.ink2),
                    ),
                  ),
                  const SizedBox(height: 10),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: MgColors.acc,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                    onPressed: () => Navigator.of(context).pop(_target),
                    child: const Text(
                      'Guardar este lugar',
                      style: TextStyle(fontFamily: AppText.fontFamily, fontSize: 15, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
