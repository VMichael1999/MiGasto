import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../core/config/env.dart';
import '../../core/widgets/mg_map_marker.dart';
import '../../core/widgets/mg_toast.dart';
import '../../core/theme/app_tokens.dart';
import '../../domain/aliases.dart';
import '../../domain/entities/movimiento.dart';
import '../../shared/format.dart';
import '../../shared/widgets/app_icons.dart';
import '../providers.dart';

enum _Period { week, month, all }

class _Zone {
  _Zone(this.name);
  final String name;
  final List<Movimiento> items = [];

  double get total => items.where((m) => m.esGastoReal).fold(0.0, (s, m) => s + m.amount);

  LatLng get center {
    final lat = items.fold(0.0, (s, m) => s + m.latitud!) / items.length;
    final lng = items.fold(0.0, (s, m) => s + m.longitud!) / items.length;
    return LatLng(lat, lng);
  }

  Categoria get dominantCategory {
    if (items.isEmpty) return Categoria.compras;
    final sorted = [...items]..sort((a, b) => b.amount.compareTo(a.amount));
    return sorted.first.category;
  }

  /// "Wong y 2 más": el comercio de mayor monto y cuántos hay además.
  String subtitleFor(Map<String, String> aliases) {
    final sorted = [...items]..sort((a, b) => b.amount.compareTo(a.amount));
    final extra = items.length - 1;
    final name = displayName(sorted.first.merchant, aliases);
    return extra <= 0 ? name : '$name y $extra más';
  }
}

/// Los pagos con ubicación, agrupados por zona.
class WhereScreen extends ConsumerStatefulWidget {
  const WhereScreen({super.key});

  @override
  ConsumerState<WhereScreen> createState() => _WhereScreenState();
}

class _WhereScreenState extends ConsumerState<WhereScreen> {
  _Period _period = _Period.week;
  GoogleMapController? _map;
  bool _locating = false;
  bool _showMyLocation = false;

  /// Centra el mapa en donde está el usuario ahora. Pide el permiso solo al tocar el botón.
  Future<void> _centerOnMe() async {
    if (_locating) return;
    setState(() => _locating = true);
    final result = await ref.read(locationServiceProvider).captureCurrent();
    if (!mounted) return;
    setState(() => _locating = false);
    final loc = result.location;
    if (loc == null) {
      MgToast.show(context, message: result.message);
      return;
    }
    setState(() => _showMyLocation = true);
    await _map?.animateCamera(CameraUpdate.newLatLngZoom(LatLng(loc.latitude, loc.longitude), 15.5));
  }

  bool _inPeriod(DateTime d) {
    final now = DateTime.now();
    switch (_period) {
      case _Period.week:
        return d.isAfter(now.subtract(const Duration(days: 7)));
      case _Period.month:
        return d.year == now.year && d.month == now.month;
      case _Period.all:
        return true;
    }
  }

  List<_Zone> _zones(List<Movimiento> all) {
    final zones = <String, _Zone>{};
    for (final m in all.where((m) => m.tieneUbicacion && _inPeriod(m.date))) {
      final name = (m.lugar != null && m.lugar!.contains(','))
          ? m.lugar!.split(',').last.trim()
          : (m.lugar ?? 'Sin dirección');
      zones.putIfAbsent(name, () => _Zone(name)).items.add(m);
    }
    final list = zones.values.toList()..sort((a, b) => b.items.length.compareTo(a.items.length));
    return list;
  }

  void _fit(List<_Zone> zones) {
    final controller = _map;
    if (controller == null || zones.isEmpty) return;
    final points = zones.expand((z) => z.items).map((m) => LatLng(m.latitud!, m.longitud!)).toList();
    if (points.length == 1) {
      controller.animateCamera(CameraUpdate.newLatLngZoom(points.first, 15));
      return;
    }
    final south = points.map((p) => p.latitude).reduce((a, b) => a < b ? a : b);
    final north = points.map((p) => p.latitude).reduce((a, b) => a > b ? a : b);
    final west = points.map((p) => p.longitude).reduce((a, b) => a < b ? a : b);
    final east = points.map((p) => p.longitude).reduce((a, b) => a > b ? a : b);
    controller.animateCamera(CameraUpdate.newLatLngBounds(
      LatLngBounds(southwest: LatLng(south, west), northeast: LatLng(north, east)),
      48,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final zones = _zones(ref.watch(expensesStateProvider));
    final markerStyle = ref.watch(mapMarkerStyleProvider);
    final darkMap = ref.watch(mapDarkThemeProvider);
    final showTopChip = ref.watch(mapMarkerChipProvider);
    final first = zones.isEmpty ? const LatLng(-12.0464, -77.0428) : zones.first.center;

    MgMapMarkerSpec specForZone(_Zone z) => MgMapMarkerSpec(
          style: markerStyle,
          category: z.dominantCategory,
          title: z.name,
          amountText: formatSoles(z.total),
          darkMap: darkMap,
          showTopChip: showTopChip,
        );

    BitmapDescriptor iconForZone(_Zone z) {
      final spec = specForZone(z);
      final cached = MgMapMarkerBitmap.peek(spec);
      if (cached != null) return cached;
      MgMapMarkerBitmap.resolve(spec).then((_) {
        if (mounted) setState(() {});
      });
      return BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueViolet);
    }

    return Scaffold(
      body: Column(
        children: [
          Expanded(
            flex: 5,
            // El Stack ocupa todo el espacio: sin esto medía solo lo que el botón de volver
            // (72 px) y el mapa quedaba como una franja angosta.
            child: Stack(
              fit: StackFit.expand,
              children: [
                Positioned.fill(
                  child: Env.hasMapsKey
                      ? GoogleMap(
                          initialCameraPosition: CameraPosition(target: first, zoom: 13),
                          style: darkMap ? MgMapStyles.dark : null,
                          onMapCreated: (c) {
                            _map = c;
                            _fit(zones);
                          },
                          markers: {
                            for (final z in zones)
                              Marker(
                                markerId: MarkerId(z.name),
                                position: z.center,
                                icon: iconForZone(z),
                                anchor: MgMapMarkerBitmap.anchorFor(specForZone(z)),
                                infoWindow: InfoWindow(
                                  title: z.name,
                                  snippet: '${z.items.length} pagos · ${formatSoles(z.total)}',
                                ),
                              ),
                          },
                          zoomControlsEnabled: false,
                          mapToolbarEnabled: false,
                          myLocationEnabled: _showMyLocation,
                          myLocationButtonEnabled: false,
                        )
                      : ColoredBox(
                          color: scheme.surface,
                          child: SizedBox.expand(
                            child: Center(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 32),
                                child: Text(
                                  'El mapa no está disponible en esta versión.',
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                            ),
                          ),
                        ),
                ),
                // Botón para centrar el mapa en mi ubicación.
                Positioned(
                  right: 14,
                  bottom: 22,
                  child: Tooltip(
                    message: 'Mi ubicación',
                    child: Material(
                      color: scheme.surface,
                      elevation: 3,
                      borderRadius: BorderRadius.circular(AppRadius.field),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(AppRadius.field),
                        onTap: _centerOnMe,
                        child: SizedBox(
                          width: AppSizes.iconButton + 6,
                          height: AppSizes.iconButton + 6,
                          child: Center(
                            child: _locating
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : Icon(Icons.my_location_rounded, color: scheme.onSurface),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 0,
                  left: 0,
                  child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Tooltip(
                      message: 'Volver',
                      child: Material(
                        color: scheme.surface,
                        borderRadius: BorderRadius.circular(AppRadius.field),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(AppRadius.field),
                          onTap: () => context.pop(),
                          child: SizedBox(
                            width: AppSizes.iconButton,
                            height: AppSizes.iconButton,
                            child: Center(child: AppIcon(AppIcons.back, color: scheme.onSurface)),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                ),
              ],
            ),
          ),
          Expanded(
            flex: 4,
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: scheme.surface,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadius.sheet)),
              ),
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Dónde pagaste', style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 10),
                  // El selector va debajo del título y ocupa todo el ancho: junto al título
                  // se apretaban en pantallas angostas.
                  SegmentedButton<_Period>(
                    showSelectedIcon: false,
                    expandedInsets: EdgeInsets.zero,
                    style: const ButtonStyle(visualDensity: VisualDensity.compact),
                    segments: const [
                      ButtonSegment(value: _Period.week, label: Text('Semana')),
                      ButtonSegment(value: _Period.month, label: Text('Mes')),
                      ButtonSegment(value: _Period.all, label: Text('Todo')),
                    ],
                    selected: {_period},
                    onSelectionChanged: (s) {
                      setState(() => _period = s.first);
                      WidgetsBinding.instance.addPostFrameCallback(
                          (_) => _fit(_zones(ref.read(expensesStateProvider))));
                    },
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: zones.isEmpty
                        ? Center(
                            child: Text(
                              'Todavía no hay pagos con ubicación en este período. Agrégala desde el detalle de un movimiento.',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall,
                            ),
                          )
                        : ListView(
                            children: [
                              for (var i = 0; i < zones.length; i++) ...[
                                if (i > 0) Divider(color: scheme.outline, height: 1),
                                _zoneRow(context, zones[i]),
                              ],
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: 10),
                                child: Text(
                                  'Solo aparecen los pagos con ubicación. Los que no la tienen no se muestran.',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                            ],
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

  Widget _zoneRow(BuildContext context, _Zone zone) {
    final aliases = ref.watch(aliasesProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      label: '${zone.name}, ${zone.items.length} pagos, ${formatSoles(zone.total)}. ${zone.subtitleFor(aliases)}',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: scheme.onSurface, shape: BoxShape.circle),
              alignment: Alignment.center,
              child: Text(
                '${zone.items.length}',
                style: theme.textTheme.titleSmall!.copyWith(color: scheme.surface),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(zone.name, style: theme.textTheme.titleSmall),
                  Text(zone.subtitleFor(aliases), style: theme.textTheme.bodySmall!.copyWith(fontSize: 12)),
                ],
              ),
            ),
            Text(
              solesOrHidden(zone.total, ref.watch(balanceHiddenProvider)),
              style: AppText.amount(theme.textTheme.titleSmall!),
            ),
          ],
        ),
      ),
    );
  }
}
