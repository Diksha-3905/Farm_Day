import 'dart:math';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:geolocator/geolocator.dart';
import '../constants/app_constants.dart';
import '../widgets/common_widgets.dart';
import '../widgets/weather_widgets.dart';
import '../widgets/market_marquee_widget.dart';
import '../widgets/windy_overlay.dart';
import '../widgets/live_environment_overlay.dart';
import '../widgets/wind_particles_overlay.dart';
import '../widgets/cluster_fab.dart';
import '../services/weather_service.dart';
import 'side_panels.dart';
import '../widgets/api_debug_panel.dart';
import '../main.dart' show appLocale;
import '../constants/app_strings.dart';
import 'insights_screen.dart';
import '../widgets/crop_field_overlay.dart';

class DashboardScreen extends StatefulWidget {
  final FieldModel field;
  final List<FieldModel> fields;
  final List<AlertModel> alerts;
  final String userName;
  final void Function(String) onSelectField;
  final Future<void> Function(String) onDeleteField;
  final void Function(String, String) onRenameField;
  final VoidCallback onAddNewField;
  final void Function(String) onResolveAlert;
  final Future<void> Function() onLogout;

  const DashboardScreen({
    super.key,
    required this.field,
    required this.fields,
    required this.alerts,
    required this.userName,
    required this.onSelectField,
    required this.onDeleteField,
    required this.onRenameField,
    required this.onAddNewField,
    required this.onResolveAlert,
    required this.onLogout,
  });

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen>
    with TickerProviderStateMixin {
  ActivePanel _panel = ActivePanel.none;
  bool _is3D = false;
  bool _showMapSettings = false;
  String _mapType = 'satellite';
  bool _showProfile = false;   // profile/settings panel
  bool _loggingOut = false;
  final MapController _mapCtrl = MapController();

  LatLng? _userPos;
  double _bearing = 0;
  double _deviceHeading = 0; // device compass heading (like Google Maps arrow)
  bool _isMoving = false;     // true when walking speed > 0.5 m/s
  String? _distance;

  // ── Footprint trail ──────────────────────────────────────────────
  final List<LatLng> _footprintTrail = [];
  final List<double> _footprintOpacity = [];
  static const int _maxFootprints = 40;  // max trail length

  // ── Weather ──────────────────────────────────────────────────────
  WeatherData? _weather;
  bool _weatherLoading = true;
  bool _showDebug = false;       // API debug panel

  // ── Cluster FAB state ─────────────────────────────────────────
  String? _openCluster; // 'ai_help' | 'farm_board' | 'map_layers' | null

  // ── Crop visualization (maize tiles, vector crops, etc.) ──────
  bool _showCrops = true;

  /// Railway analysis raster overlays (GROWTH / WATER / SOIL / PESTS tile URLs)
  static const _plotLayerOrder = ['GROWTH', 'WATER', 'SOIL', 'PESTS'];
  final Map<String, String> _plotAnalysisTileUrls = {};

  // ── Live environment animations ────────────────────────────────
  late AnimationController _pulseCtrl;

  @override
  void initState() {
    super.initState();
    _startLocationWatch();
    // Fetch weather for the field center immediately
    _fetchWeather(widget.field.center[0], widget.field.center[1]);

    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..repeat(reverse: true);
  }

  Future<void> _fetchWeather(double lat, double lon) async {
    final data = await WeatherService.fetchByCoords(lat, lon);
    if (mounted) setState(() { _weather = data; _weatherLoading = false; });
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(DashboardScreen old) {
    super.didUpdateWidget(old);
    if (old.field.id != widget.field.id) {
      _plotAnalysisTileUrls.clear();
      final c = LatLng(widget.field.center[0], widget.field.center[1]);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _mapCtrl.move(c, 18);
      });
    }
  }

  void _onPlotAnalysisLayer(
    String layerLabel,
    bool active,
    String? tileUrl,
    Map<String, dynamic>? pixelSummary,
  ) {
    setState(() {
      if (active && tileUrl != null && tileUrl.isNotEmpty) {
        _plotAnalysisTileUrls[layerLabel] = tileUrl;
      } else {
        _plotAnalysisTileUrls.remove(layerLabel);
      }
    });
  }

  void _startLocationWatch() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return;
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied)
        perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) return;
      Geolocator.getPositionStream(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
      ).listen((pos) {
        if (!mounted) return;
        final bearing = _calcBearing(pos.latitude, pos.longitude,
            widget.field.center[0], widget.field.center[1]);
        final dist = _calcDistance(pos.latitude, pos.longitude,
            widget.field.center[0], widget.field.center[1]);
        final isFirst = _userPos == null;
        setState(() {
          final newPos = LatLng(pos.latitude, pos.longitude);
          // Add footprint dot if moved > 3m (avoids GPS jitter noise)
          if (_userPos != null && _calcDistanceM(
              _userPos!.latitude, _userPos!.longitude,
              newPos.latitude, newPos.longitude) > 3.0) {
            _footprintTrail.add(newPos);
            _footprintOpacity.add(1.0);
            if (_footprintTrail.length > _maxFootprints) {
              _footprintTrail.removeAt(0);
              _footprintOpacity.removeAt(0);
            }
            // Fade oldest → newest
            for (int i = 0; i < _footprintOpacity.length; i++) {
              _footprintOpacity[i] = (i + 1) / _footprintOpacity.length;
            }
          }
          _userPos = newPos;
          _bearing = bearing;
          _deviceHeading = (pos.heading != null && pos.heading! >= 0)
              ? pos.heading!
              : bearing;
          // Walking animation when speed > 0.5 m/s
          _isMoving = (pos.speed) > 0.5;
          _distance = dist;
        });
        // Refresh weather using actual GPS on first fix
        if (isFirst) _fetchWeather(pos.latitude, pos.longitude);
      });
    } catch (_) {}
  }

  double _calcBearing(
      double lat1, double lng1, double lat2, double lng2) {
    final y = sin((lng2 - lng1) * pi / 180) * cos(lat2 * pi / 180);
    final x = cos(lat1 * pi / 180) * sin(lat2 * pi / 180) -
        sin(lat1 * pi / 180) *
            cos(lat2 * pi / 180) *
            cos((lng2 - lng1) * pi / 180);
    return (atan2(y, x) * 180 / pi + 360) % 360;
  }

  String _calcDistance(
      double lat1, double lng1, double lat2, double lng2) {
    const R = 6371e3;
    final p1 = lat1 * pi / 180, p2 = lat2 * pi / 180;
    final dp = (lat2 - lat1) * pi / 180, dl = (lng2 - lng1) * pi / 180;
    final a = sin(dp / 2) * sin(dp / 2) +
        cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2);
    final d = R * 2 * atan2(sqrt(a), sqrt(1 - a));
    return d > 1000
        ? '${(d / 1000).toStringAsFixed(1)}KM'
        : '${d.round()}M';
  }

  // Returns raw metres between two coordinates
  double _calcDistanceM(double lat1, double lng1, double lat2, double lng2) {
    const R = 6371e3;
    final p1 = lat1 * pi / 180, p2 = lat2 * pi / 180;
    final dp = (lat2 - lat1) * pi / 180, dl = (lng2 - lng1) * pi / 180;
    final a = sin(dp / 2) * sin(dp / 2) +
        cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2);
    return R * 2 * atan2(sqrt(a), sqrt(1 - a));
  }

  String get _tileUrl {
    switch (_mapType) {
      case 'satellite':
        // Google Satellite tiles
        return 'http://mt1.google.com/vt/lyrs=s&x={x}&y={y}&z={z}';
      case 'mapbox':
        // ESRI World Street Map — labelled streets, Mapbox-style, no key needed
        return 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Street_Map/MapServer/tile/{z}/{y}/{x}';
      case 'google_satellite':
        // Google Satellite tiles (no key required for Flutter maps)
        return 'https://mt1.google.com/vt/lyrs=s&x={x}&y={y}&z={z}';
      case 'google_hybrid':
        // Google Hybrid — satellite + road labels
        return 'https://mt1.google.com/vt/lyrs=y&x={x}&y={y}&z={z}';
      default:
        // OpenStreetMap standard
        return 'https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png';
    }
  }

  // ── Initials avatar ─────────────────────────────────────────────
  String get _initials {
    final parts = widget.userName.trim().split(' ');
    if (parts.length >= 2) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }
    return widget.userName.isNotEmpty
        ? widget.userName[0].toUpperCase()
        : 'F';
  }

  // ── Full-screen swipe-up push (shared by all action buttons) ─────
  void _pushFullScreen(BuildContext context, Widget child) {
    Navigator.of(context).push(PageRouteBuilder(
      pageBuilder: (_, __, ___) => Scaffold(
        backgroundColor: Colors.white,
        body: child,
      ),
      transitionsBuilder: (_, anim, __, page) {
        final curve =
            CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 1),
            end: Offset.zero,
          ).animate(curve),
          child: page,
        );
      },
      transitionDuration: const Duration(milliseconds: 420),
      reverseTransitionDuration: const Duration(milliseconds: 300),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final fieldCenter =
        LatLng(widget.field.center[0], widget.field.center[1]);
    final polygon =
        widget.field.polygon.map((p) => LatLng(p[0], p[1])).toList();
    final hasAlerts = widget.alerts.isNotEmpty;

    return Scaffold(
      backgroundColor: AppColors.darkBg,
      body: Stack(children: [

        // ─── MAP ─────────────────────────────────────────────────
        Positioned.fill(
          child: FlutterMap(
            mapController: _mapCtrl,
            options: MapOptions(
              initialCenter: fieldCenter,
              initialZoom: 16,
              minZoom: 10,
              maxZoom: 22,                    // raised to 22 for deep zoom
              // ── Smooth interactive zoom/pan ──────────────────────
              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.all,   // pinch, double-tap, scroll, drag
                pinchZoomThreshold: 0.1,      // very sensitive pinch-to-zoom
                scrollWheelVelocity: 0.005,   // smooth scroll wheel speed
                rotationThreshold: 5.0,
                pinchMoveThreshold: 5.0,
              ),
              onMapReady: () {
                // Auto-fit the polygon bounds so the plot is always fully visible
                if (polygon.length >= 3) {
                  final lats = polygon.map((p) => p.latitude).toList();
                  final lngs = polygon.map((p) => p.longitude).toList();
                  final bounds = LatLngBounds(
                    LatLng(lats.reduce((a, b) => a < b ? a : b),
                           lngs.reduce((a, b) => a < b ? a : b)),
                    LatLng(lats.reduce((a, b) => a > b ? a : b),
                           lngs.reduce((a, b) => a > b ? a : b)),
                  );
                  _mapCtrl.fitCamera(
                    CameraFit.bounds(
                      bounds: bounds,
                      padding: const EdgeInsets.all(80),
                      maxZoom: 22,
                    ),
                  );
                }
              },
            ),
            children: [
              TileLayer(
                urlTemplate: _tileUrl,
                maxZoom: 22,
                panBuffer: 2,     // pre-loads adjacent tiles for smooth panning
              ),
              // ── Plot polygon fill with animated pulse ──────────
              if (polygon.length >= 3)
                PolygonLayer(polygons: [
                  Polygon(
                    points: polygon,
                    color: AppColors.accent.withOpacity(0.15),
                    borderColor: Colors.transparent,
                    borderStrokeWidth: 0,
                    isFilled: true,
                  ),
                ]),
              // ── Animated glow border ───────────────────────────
              if (polygon.length >= 2)
                AnimatedBuilder(
                  animation: _pulseCtrl,
                  builder: (_, __) {
                    final glow = 2.5 + _pulseCtrl.value * 2.5;
                    return PolylineLayer(polylines: [
                      Polyline(
                        points: [...polygon, polygon.first],
                        color: AppColors.accent.withOpacity(0.4 + _pulseCtrl.value * 0.35),
                        strokeWidth: glow,
                        strokeCap: StrokeCap.round,
                        strokeJoin: StrokeJoin.round,
                      ),
                      Polyline(
                        points: [...polygon, polygon.first],
                        color: Colors.white.withOpacity(0.6 + _pulseCtrl.value * 0.25),
                        strokeWidth: 1.5,
                        strokeCap: StrokeCap.round,
                      ),
                    ]);
                  },
                ),
              // ── Corner markers ─────────────────────────────────
              if (polygon.length >= 3)
                MarkerLayer(
                  markers: polygon.asMap().entries.map((e) {
                    final isFirst = e.key == 0;
                    return Marker(
                      point: e.value,
                      width: 18,
                      height: 18,
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isFirst ? AppColors.primary : AppColors.accent,
                          border: Border.all(color: Colors.white, width: 2),
                          boxShadow: [BoxShadow(
                            color: (isFirst ? AppColors.primary : AppColors.accent).withOpacity(0.6),
                            blurRadius: 6,
                          )],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              // ── Railway analysis rasters — rendered BELOW crop animation ──
              // Farm-status heatmaps (GROWTH/WATER/SOIL/PESTS) sit here so the
              // CropFieldLayer drawn next overlaps them from above.
              for (final key in _plotLayerOrder) ...[
                if (_plotAnalysisTileUrls[key] != null &&
                    _plotAnalysisTileUrls[key]!.isNotEmpty)
                  TileLayer(
                    urlTemplate: _plotAnalysisTileUrls[key]!,
                    maxZoom: 22,
                    minZoom: 1,
                  ),
              ],
              // ── Crop field animation — ABOVE farm-status heatmaps ────────
              // Always visible; the guard _plotAnalysisTileUrls.isEmpty removed
              // so animation stays on when any farm-status layer is active.
              // heatmapActive=true skips soil fill so heatmap shows through.
              if (_showCrops && polygon.length >= 3)
                CropFieldLayer(
                  polygon: polygon,
                  cropType: widget.field.crop,
                  fieldName: widget.field.name,
                  windSpeedMs: _weather?.windSpeedMs ?? 0.0,
                  windDeg:     _weather?.windDeg     ?? 270.0,
                  heatmapActive: _plotAnalysisTileUrls.isNotEmpty,
                ),

              // ── Footprint trail ───────────────────────────────────
              if (_footprintTrail.isNotEmpty)
                MarkerLayer(
                  markers: List.generate(_footprintTrail.length, (i) {
                    final opacity = _footprintOpacity[i];
                    final isLeft = i.isEven;
                    return Marker(
                      point: _footprintTrail[i],
                      width: 14,
                      height: 14,
                      child: Transform.rotate(
                        angle: (_bearing - 90) * pi / 180,
                        child: Opacity(
                          opacity: opacity.clamp(0.15, 0.85),
                          child: CustomPaint(
                            painter: _FootprintPainter(isLeft: isLeft),
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              if (_userPos != null)
                MarkerLayer(markers: [
                  Marker(
                    point: _userPos!,
                    width: 88,
                    height: 88,
                    child: WalkingManMarker(
                      heading: _deviceHeading,
                      isMoving: _isMoving,
                    ),
                  ),
                ]),
            ],
          ),
        ),

        // ─── LIVE ENVIRONMENT OVERLAY (weather + time-of-day) ─────────
        Positioned.fill(
          child: LiveEnvironmentOverlay(
            weather: _weather,
            isLoading: _weatherLoading,
          ),
        ),

        // ─── WIND PARTICLES OVERLAY ───────────────────────────────────
        Positioned.fill(
          child: WindParticlesOverlay(weather: _weather),
        ),

        // ─── BASE GRADIENT (always-on vignette for UI legibility) ─────
        IgnorePointer(
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withOpacity(0.45),
                  Colors.transparent,
                  Colors.black.withOpacity(0.6),
                ],
                stops: const [0, 0.4, 1],
              ),
            ),
          ),
        ),

        // ─── WINDY ANIMATED OVERLAY ──────────────────────────────────

        // ─── LEFT COLUMN: Wind badge + Map type + Nav arrow ─────────
        Positioned(
          bottom: 100, left: 20,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Map details button removed per requirements

              GestureDetector(
                onTap: () {
                  if (_userPos != null) _mapCtrl.move(_userPos!, 18);
                },
                child: Column(
                  children: [
                    AnimatedRotation(
                      turns: _deviceHeading / 360,
                      duration: const Duration(milliseconds: 200),
                      child: Container(
                        width: 48, height: 48,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: const LinearGradient(
                            colors: [Color(0xFF1565C0), Color(0xFF1976D2)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          border: Border.all(color: Colors.white, width: 2),
                          boxShadow: [
                            BoxShadow(color: Colors.blue.withOpacity(0.50), blurRadius: 14, offset: const Offset(0, 5)),
                            BoxShadow(color: Colors.black.withOpacity(0.30), blurRadius: 4, offset: const Offset(0, 3)),
                          ],
                        ),
                        child: const Icon(Icons.navigation, color: Colors.white, size: 22),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.92),
                        borderRadius: BorderRadius.circular(10),
                        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.12), blurRadius: 4, offset: const Offset(0, 2))],
                      ),
                      child: Text(_distance ?? 'Locating...',
                          style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: AppColors.primary, letterSpacing: 0.5)),
                    ),
                  ],
                ),
              ),
              // FIX 5: Go-to-field button — flies back to the registered plot
              const SizedBox(height: 16),
              GestureDetector(
                onTap: () {
                  final poly = widget.field.polygon.map((p) => LatLng(p[0], p[1])).toList();
                  if (poly.length >= 3) {
                    final lats = poly.map((p) => p.latitude).toList();
                    final lngs = poly.map((p) => p.longitude).toList();
                    final bounds = LatLngBounds(
                      LatLng(lats.reduce((a, b) => a < b ? a : b), lngs.reduce((a, b) => a < b ? a : b)),
                      LatLng(lats.reduce((a, b) => a > b ? a : b), lngs.reduce((a, b) => a > b ? a : b)),
                    );
                    _mapCtrl.fitCamera(CameraFit.bounds(bounds: bounds, padding: const EdgeInsets.all(80), maxZoom: 22));
                  } else {
                    _mapCtrl.move(LatLng(widget.field.center[0], widget.field.center[1]), 18);
                  }
                },
                child: Column(children: [
                  Container(
                    width: 48, height: 48,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppColors.primary,
                      border: Border.all(color: Colors.white, width: 2),
                      boxShadow: [
                        BoxShadow(color: AppColors.primary.withOpacity(0.50), blurRadius: 14, offset: const Offset(0, 5)),
                        BoxShadow(color: Colors.black.withOpacity(0.30), blurRadius: 4, offset: const Offset(0, 3)),
                      ],
                    ),
                    child: const Icon(Icons.agriculture, color: Colors.white, size: 22),
                  ),
                  const SizedBox(height: 5),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.92),
                      borderRadius: BorderRadius.circular(10),
                      boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.12), blurRadius: 4)],
                    ),
                    child: Builder(builder: (ctx) => Text(AppStrings.of(ctx).myField, style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: AppColors.primary, letterSpacing: 0.5))),
                  ),
                ]),
              ),
            ],
          ),
        ),

        // ─── MARKET MARQUEE – pinned to very top of screen ───────────
        Positioned(
          top: 0, left: 0, right: 0,
          child: SafeArea(
            bottom: false,
            child: MarketMarqueeWidget(
              onTap: () => setState(() => _panel = ActivePanel.market),
            ),
          ),
        ),

        // ─── TOP LEFT: FIELD NAME + WEATHER beside it ────────────────
        Positioned(
          top: 80, left: 20, right: 80,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Field name pill
              IgnorePointer(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: BackdropFilter(
                    filter: ui.ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 9),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.35),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: Colors.white.withOpacity(0.15)),
                      ),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(mainAxisSize: MainAxisSize.min, children: [
                              Container(
                                width: 6, height: 6,
                                decoration: const BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Color(0xFF69F0AE),
                                ),
                              ),
                              const SizedBox(width: 5),
                              Builder(builder: (ctx) => Text(AppStrings.of(ctx).activeField,
                                  style: const TextStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.w900,
                                      color: Color(0xFFF59E0B),
                                      letterSpacing: 1.5))),
                            ]),
                            const SizedBox(height: 2),
                            Text(widget.field.name,
                                style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w900,
                                    color: Colors.white,
                                    letterSpacing: -0.5)),
                          ]),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              // FIX 4: Weather chip — tap to show full today forecast sheet
              GestureDetector(
                onTap: () {
                  if (_weather == null) return;
                  showModalBottomSheet(
                    context: context,
                    backgroundColor: Colors.transparent,
                    isScrollControlled: true,
                    builder: (_) => _WeatherForecastSheet(weather: _weather!),
                  );
                },
                child: WindyInfoBadge(weather: _weather, isLoading: _weatherLoading),
              ),
            ],
          ),
        ),

        // ─── TOP RIGHT: PROFILE AVATAR (long-press = debug panel) ──
        Positioned(
          top: 80, right: 16,
          child: GestureDetector(
            onTap: () => setState(() => _showProfile = true),
            onLongPress: () => setState(() => _showDebug = true),
            child: Container(
              width: 46, height: 46,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const LinearGradient(
                  colors: [AppColors.primary, AppColors.secondary],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                border: Border.all(color: Colors.white, width: 2),
                boxShadow: [
                  BoxShadow(
                      color: Colors.black.withOpacity(0.3),
                      blurRadius: 10)
                ],
              ),
              child: ClipOval(
                child: Center(
                  child: Text(_initials,
                      style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w900,
                          fontSize: 16)),
                ),
              ),
            ),
          ),
        ),

        // map btn moved into unified left column above
        // nav arrow moved into unified left column above

        // ─── RIGHT: CLUSTER FABs ──────────────────────────────────
        // All cluster trigger buttons align exactly right: 16 from screen edge.
        // ClusterFab's trigger is at right:0 of its 180px SizedBox, so this
        // Positioned(right:16) gives every FAB the same 16px right margin.
        Positioned(
          right: 16, top: 0, bottom: 0,
          child: Center(
            child: TapRegion(
              onTapOutside: (_) {
                if (_openCluster != null) {
                  setState(() => _openCluster = null);
                }
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  // ── AI HELP cluster (AI Scan, Assist, AI Cam) ──
                  ClusterFab(
                      clusterName: 'AI HELP',
                      clusterIcon: Icons.auto_awesome,
                      clusterColor: AppColors.accent,
                      isOpen: _openCluster == 'ai_help',
                      onToggle: () => setState(() =>
                          _openCluster =
                              _openCluster == 'ai_help' ? null : 'ai_help'),
                      onClose: () => setState(() => _openCluster = null),
                      arcStartDeg: 185.0,  // wide arc for 3 items; shifted right so AI CAM stays visible
                      arcEndDeg:   262.0,
                      arcRadius:   100.0,
                      sizeBox:     202.0,
                      items: [
                        ClusterFabItem(
                          icon: Icons.document_scanner,
                          label: 'AI SCAN',
                          color: AppColors.accent,
                          onTap: () => _pushFullScreen(context,
                              ScanPanel(
                                  onClose: () => Navigator.of(context).pop())),
                        ),
                        ClusterFabItem(
                          icon: Icons.smart_toy_outlined,
                          label: 'ASSIST',
                          color: AppColors.primary,
                          onTap: () => _pushFullScreen(context,
                              ChatPanel(
                                  onClose: () => Navigator.of(context).pop())),
                        ),
                        ClusterFabItem(
                          icon: Icons.camera_enhance_outlined,
                          label: 'AI CAM',
                          color: const Color(0xFF7C3AED),
                          onTap: () => _pushFullScreen(context,
                              GrapeCountPanel(
                                  onClose: () => Navigator.of(context).pop())),
                        ),
                      ],
                    ),

                    const SizedBox(height: 8),

                    // ── FARM BOARD cluster (Insights, Soil) ──────
                    ClusterFab(
                      clusterName: 'FARM BOARD',
                      clusterIcon: Icons.dashboard_outlined,
                      clusterColor: const Color(0xFFFBC02D),
                      isOpen: _openCluster == 'farm_board',
                      onToggle: () => setState(() =>
                          _openCluster =
                              _openCluster == 'farm_board' ? null : 'farm_board'),
                      onClose: () => setState(() => _openCluster = null),
                      arcStartDeg: 190.0,  // 2 items: INSIGHTS left, SOIL upper-left
                      arcEndDeg:   250.0,
                      arcRadius:   88.0,
                      sizeBox:     162.0,
                      items: [
                        ClusterFabItem(
                          icon: Icons.lightbulb_outline,
                          label: 'INSIGHTS',
                          color: const Color(0xFFFBC02D),
                          onTap: () => _pushFullScreen(context,
                              InsightsFullScreen(
                                soilData: widget.field.soilData,
                                fieldLat: widget.field.center[0],
                                fieldLon: widget.field.center[1],
                                plotName: widget.field.plotNameForAnalysis,
                              )),
                        ),
                        ClusterFabItem(
                          icon: Icons.science_outlined,
                          label: 'SOIL',
                          color: AppColors.secondary,
                          onTap: () => _pushFullScreen(context,
                              SoilPanel(
                                soilData: widget.field.soilData,
                                polygon: widget.field.polygon,
                                center: widget.field.center,
                                onClose: () => Navigator.of(context).pop(),
                              )),
                        ),
                      ],
                    ),

                    const SizedBox(height: 8),

                    // ── MAP LAYERS cluster ────────────────────────
                    MapLayersCluster(
                      key: ValueKey<String>(widget.field.id),
                      isOpen: _openCluster == 'map_layers',
                      onToggle: () => setState(() =>
                          _openCluster =
                              _openCluster == 'map_layers' ? null : 'map_layers'),
                      plotName: widget.field.plotNameForAnalysis,
                      analysisEndDate:
                          DateFormat('yyyy-MM-dd').format(DateTime.now()),
                      onAnalysisLayer: _onPlotAnalysisLayer,
                    ),
                ],
              ),
            ),
          ),
        ),

        // ── BOTTOM STATUS BAR (weather-aware glassmorphism) ──────────
        Positioned(
          bottom: 24, left: 20, right: 82,
          child: Row(children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(28),
                child: BackdropFilter(
                  filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 20, vertical: 14),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.18),
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(
                          color: Colors.white.withOpacity(0.25), width: 1),
                      boxShadow: [
                        BoxShadow(
                            color: Colors.black.withOpacity(0.12),
                            blurRadius: 20)
                      ],
                    ),
                    child: Row(children: [
                      Row(children: [
                        const Icon(Icons.water_drop,
                            size: 18, color: Color(0xFF4FC3F7)),
                        const SizedBox(width: 6),
                        Text(
                          '${(300 - widget.field.soilData.moisture * 2.5).round()}L',
                          style: const TextStyle(
                              fontWeight: FontWeight.w900,
                              fontSize: 14,
                              color: Colors.white),
                        ),
                      ]),
                      Container(
                          width: 1,
                          height: 20,
                          margin: const EdgeInsets.symmetric(
                              horizontal: 12),
                          color: Colors.white.withOpacity(0.25)),
                      Row(children: [
                        const Icon(Icons.eco,
                            size: 18, color: Color(0xFF81C784)),
                        const SizedBox(width: 6),
                        Text(
                          '${widget.field.soilData.nitrogen < 150 ? 20 : 10}kg',
                          style: const TextStyle(
                              fontWeight: FontWeight.w900,
                              fontSize: 14,
                              color: Colors.white),
                        ),
                      ]),
                      const Spacer(),
                      Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            const Text('Field Status',
                                style: TextStyle(
                                    fontSize: 8,
                                    fontWeight: FontWeight.w900,
                                    color: Colors.white60,
                                    letterSpacing: 1)),
                            Text(
                              _weather?.condition == WeatherCondition.rain ||
                              _weather?.condition == WeatherCondition.thunderstorm
                                  ? 'IRRIGATED' : 'OPTIMAL',
                              style: const TextStyle(
                                  fontSize: 9,
                                  fontWeight: FontWeight.w900,
                                  color: Color(0xFF69F0AE),
                                  letterSpacing: 1)),
                          ]),
                    ]),
                  ),
                ),
              ),
            ),
          ]),
        ),

        // ── BOTTOM RIGHT: LAND / FIELDS ICON ─────────────────────────
        // Positioned with right: 16 to match all other right-side FABs.
        Positioned(
          bottom: 24, right: 16,
          child: GestureDetector(
            onTap: () => setState(() => _panel = ActivePanel.lands),
            child: Stack(children: [
              Container(
                width: 50, height: 50,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF5C6BC0),
                  border: Border.all(color: Colors.white, width: 2),
                  boxShadow: [
                    BoxShadow(
                        color: Colors.black.withOpacity(0.3),
                        blurRadius: 10)
                  ],
                ),
                child: const Icon(Icons.landscape,
                    color: Colors.white, size: 22),
              ),
              if (hasAlerts)
                Positioned(
                  top: 0, right: 0,
                  child: Container(
                    width: 16, height: 16,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.red,
                      border:
                          Border.all(color: Colors.white, width: 2),
                    ),
                  ),
                ),
            ]),
          ),
        ),

        // ─── MAP SETTINGS MODAL ───────────────────────────────────
        if (_showMapSettings)
          GestureDetector(
            onTap: () =>
                setState(() => _showMapSettings = false),
            child: Container(
              color: Colors.black54,
              child: Center(
                child: GestureDetector(
                  onTap: () {},
                  child: Container(
                    margin: const EdgeInsets.all(24),
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(32)),
                    child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            const Expanded(
                              child: Text('Map Details',
                                  style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w900)),
                            ),
                            IconButton(
                                onPressed: () => setState(
                                    () => _showMapSettings = false),
                                icon: const Icon(Icons.close)),
                          ]),
                          const SizedBox(height: 16),
                          const Text('Map Type',
                              style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w900)),
                          const SizedBox(height: 12),
                          Row(children: [
                            _mapTypeBtn('default', 'Default', '🗺️'),
                            const SizedBox(width: 12),
                            _mapTypeBtn('satellite', 'Satellite', '🛰️'),
                          ]),
                          const SizedBox(height: 12),
                          Row(children: [
                            _mapTypeBtn('mapbox', 'Streets', '🛣️'),
                            const SizedBox(width: 12),
                            _mapTypeBtn('google_satellite', 'Google Sat', '🌍'),
                          ]),
                          const SizedBox(height: 12),
                          Row(children: [
                            _mapTypeBtn('google_hybrid', 'Google Hybrid', '🔀'),
                            const SizedBox(width: 12),
                            const Expanded(child: SizedBox()),
                          ]),
                          const SizedBox(height: 20),
                          const Text('Layers',
                              style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w900)),
                          const SizedBox(height: 12),
                        ]),
                  ),
                ),
              ),
            ),
          ),

        // ─── PROFILE / SETTINGS PANEL ─────────────────────────────
        if (_showProfile)
          _ProfilePanel(
            userName: widget.userName,
            plotCount: widget.fields.length,
            loggingOut: _loggingOut,
            onClose: () => setState(() => _showProfile = false),
            onLogout: () async {
              setState(() => _loggingOut = true);
              await widget.onLogout();
              if (mounted) setState(() => _loggingOut = false);
            },
          ),

        // ─── SIDE PANELS ─────────────────────────────────────────
        if (_panel != ActivePanel.none)
          Positioned.fill(
            child: SidePanelController(
              type: _panel,
              onClose: () =>
                  setState(() => _panel = ActivePanel.none),
              soilData: widget.field.soilData,
              alerts: widget.alerts,
              fields: widget.fields,
              selectedFieldId: widget.field.id,
              onSelectField: widget.onSelectField,
              onDeleteField: widget.onDeleteField,
              onRenameField: widget.onRenameField,
              onAddNewField: widget.onAddNewField,
              onResolveAlert: widget.onResolveAlert,
              fieldLat: widget.field.center[0],
              fieldLon: widget.field.center[1],
            ),
          ),

        // ─── API DEBUG PANEL (long-press FP avatar to open) ───────
        if (_showDebug)
          Positioned.fill(
            child: GestureDetector(
              onTap: () => setState(() => _showDebug = false),
              child: Container(
                color: Colors.black.withOpacity(0.65),
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: ApiDebugPanel(
                      onClose: () => setState(() => _showDebug = false),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }

  Widget _mapBtn({
    required IconData icon,
    required bool active,
    required VoidCallback onTap,
    required String tooltip,
  }) =>
      GestureDetector(
        onTap: onTap,
        child: Container(
          width: 48, height: 48,
          decoration: BoxDecoration(
            color: active
                ? AppColors.primary
                : Colors.white.withOpacity(0.9),
            borderRadius: BorderRadius.circular(14),
            boxShadow: [
              BoxShadow(
                  color: Colors.black.withOpacity(0.2), blurRadius: 8)
            ],
          ),
          child: Icon(icon,
              color: active ? Colors.white : AppColors.textDark,
              size: 22),
        ),
      );

  Widget _mapTypeBtn(String val, String label, String emoji) =>
      Expanded(
        child: GestureDetector(
          onTap: () => setState(() => _mapType = val),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
              color: _mapType == val
                  ? AppColors.greenLight
                  : Colors.grey.shade50,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  color: _mapType == val
                      ? AppColors.primary
                      : AppColors.borderLight,
                  width: 2),
            ),
            child: Column(children: [
              Text(emoji, style: const TextStyle(fontSize: 24)),
              const SizedBox(height: 4),
              Text(label,
                  style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w900,
                      color: _mapType == val
                          ? AppColors.primary
                          : AppColors.textLight)),
            ]),
          ),
        ),
      );
}

// ═══════════════════════════════════════════════════════════════════
// PROFILE PANEL
// ═══════════════════════════════════════════════════════════════════
class _ProfilePanel extends StatefulWidget {
  final String userName;
  final int plotCount;
  final bool loggingOut;
  final VoidCallback onClose;
  final Future<void> Function() onLogout;

  const _ProfilePanel({
    required this.userName,
    required this.plotCount,
    required this.loggingOut,
    required this.onClose,
    required this.onLogout,
  });

  @override
  State<_ProfilePanel> createState() => _ProfilePanelState();
}

class _ProfilePanelState extends State<_ProfilePanel>
    with SingleTickerProviderStateMixin {
  late AnimationController _anim;
  late Animation<Offset> _slide;
  late String _language;
  bool _showLangPicker = false;

  String _localeToLanguage(String code) {
    switch (code) {
      case 'hi': return 'हिंदी (Hindi)';
      case 'mr': return 'मराठी (Marathi)';
      case 'kn': return 'ಕನ್ನಡ (Kannada)';
      default:   return 'English';
    }
  }

  // FIX 6: Only 4 supported languages; each maps to a real locale code
  static const _languages = ['English', 'हिंदी (Hindi)', 'मराठी (Marathi)', 'ಕನ್ನಡ (Kannada)'];
  static const _localeCodes = ['en', 'hi', 'mr', 'kn'];

  @override
  void initState() {
    super.initState();
    _language = _localeToLanguage(appLocale.value.languageCode);
    _anim = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 280));
    _slide = Tween<Offset>(
            begin: const Offset(1, 0), end: Offset.zero)
        .animate(
            CurvedAnimation(parent: _anim, curve: Curves.easeOutCubic));
    _anim.forward();
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  Future<void> _close() async {
    await _anim.reverse();
    widget.onClose();
  }

  // Initials
  String get _initials {
    final parts = widget.userName.trim().split(' ');
    if (parts.length >= 2) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }
    return widget.userName.isNotEmpty
        ? widget.userName[0].toUpperCase()
        : 'F';
  }

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    return GestureDetector(
      onTap: _close,
      child: Container(
        color: Colors.black54,
        child: Align(
          alignment: Alignment.topRight,
          child: GestureDetector(
            onTap: () {}, // prevent close on panel tap
            child: SlideTransition(
              position: _slide,
              child: SafeArea(
                child: Container(
                  width: MediaQuery.of(context).size.width * 0.80,
                  margin: const EdgeInsets.only(top: 8, right: 8),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(28),
                    boxShadow: [
                      BoxShadow(
                          color: Colors.black.withOpacity(0.25),
                          blurRadius: 30,
                          offset: const Offset(-4, 4))
                    ],
                  ),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    // ── Header ─────────────────────────────────
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [AppColors.primary, AppColors.secondary],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(28)),
                      ),
                      child: Row(children: [
                        Container(
                          width: 52, height: 52,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white.withOpacity(0.2),
                            border: Border.all(
                                color: Colors.white, width: 2),
                          ),
                          child: Center(
                            child: Text(_initials,
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w900,
                                    fontSize: 20)),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                              crossAxisAlignment:
                                  CrossAxisAlignment.start,
                              children: [
                                Text(widget.userName,
                                    style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w900,
                                        fontSize: 18)),
                                const SizedBox(height: 2),
                                Text(
                                  '${widget.plotCount} ${widget.plotCount == 1 ? 'Plot' : 'Plots'}',
                                  style: TextStyle(
                                      color: Colors.white
                                          .withOpacity(0.8),
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13),
                                ),
                              ]),
                        ),
                        IconButton(
                          onPressed: _close,
                          icon: const Icon(Icons.close,
                              color: Colors.white, size: 22),
                        ),
                      ]),
                    ),

                    // ── Stats row ──────────────────────────────
                    Container(
                      margin: const EdgeInsets.all(16),
                      padding: const EdgeInsets.symmetric(
                          vertical: 16, horizontal: 12),
                      decoration: BoxDecoration(
                        color: AppColors.greenLight,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                          mainAxisAlignment:
                              MainAxisAlignment.spaceAround,
                          children: [
                            _stat('${widget.plotCount}', 'Plots'),
                            Container(
                                width: 1,
                                height: 36,
                                color: AppColors.borderLight),
                            _stat(t.active, t.status),
                            Container(
                                width: 1,
                                height: 36,
                                color: AppColors.borderLight),
                            _stat('CropEye', t.app),
                          ]),
                    ),

                    // ── Settings label ─────────────────────────
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 4, 20, 8),
                      child: Text('SETTINGS',
                          style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w900,
                              color: AppColors.textLight,
                              letterSpacing: 1.5)),
                    ),

                    // ── Language picker ─────────────────────────
                    _settingRow(
                      icon: Icons.language_outlined,
                      label: t.language,
                      trailing: Row(children: [
                        Text(_language,
                            style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textMedium)),
                        const SizedBox(width: 4),
                        const Icon(Icons.chevron_right,
                            color: AppColors.textLight, size: 18),
                      ]),
                      onTap: () =>
                          setState(() => _showLangPicker = true),
                    ),

                    if (_showLangPicker) ...[
                      Container(
                        margin: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 4),
                        decoration: BoxDecoration(
                          color: AppColors.background,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                              color: AppColors.borderLight),
                        ),
                        child: Column(
                          children: _languages.map((lang) {
                            final sel = lang == _language;
                            return InkWell(
                              onTap: () {
                                final idx = _languages.indexOf(lang);
                                if (idx >= 0) {
                                  // FIX 6: Switch app locale immediately
                                  appLocale.value = Locale(_localeCodes[idx]);
                                }
                                setState(() {
                                  _language = lang;
                                  _showLangPicker = false;
                                });
                              },
                              borderRadius: BorderRadius.circular(16),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 16, vertical: 11),
                                child: Row(children: [
                                  Expanded(
                                    child: Text(lang,
                                        style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: sel
                                                ? FontWeight.w900
                                                : FontWeight.w600,
                                            color: sel
                                                ? AppColors.primary
                                                : AppColors.textDark)),
                                  ),
                                  if (sel)
                                    const Icon(Icons.check_circle,
                                        color: AppColors.primary,
                                        size: 18),
                                ]),
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    ],

                    const Spacer(),

                    // ── Logout ──────────────────────────────────
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                      child: SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: widget.loggingOut
                              ? null
                              : widget.onLogout,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.red.shade50,
                            foregroundColor: Colors.red.shade700,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                                borderRadius:
                                    BorderRadius.circular(20)),
                            padding: const EdgeInsets.symmetric(
                                vertical: 14),
                            side: BorderSide(
                                color: Colors.red.shade200, width: 1),
                          ),
                          child: widget.loggingOut
                              ? const SizedBox(
                                  width: 20, height: 20,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.red))
                              : Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.center,
                                  children: [
                                    const Icon(Icons.logout, size: 18),
                                    const SizedBox(width: 8),
                                    Text(t.signOut,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w900,
                                            fontSize: 15)),
                                  ]),
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _stat(String value, String label) => Column(children: [
        Text(value,
            style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w900,
                color: AppColors.primary)),
        const SizedBox(height: 2),
        Text(label,
            style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: AppColors.textLight,
                letterSpacing: 0.5)),
      ]);

  Widget _settingRow({
    required IconData icon,
    required String label,
    required Widget trailing,
    required VoidCallback onTap,
  }) =>
      InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: 20, vertical: 14),
          child: Row(children: [
            Container(
              width: 36, height: 36,
              decoration: BoxDecoration(
                color: AppColors.greenLight,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon,
                  color: AppColors.primary, size: 18),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(label,
                  style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textDark)),
            ),
            trailing,
          ]),
        ),
      );
}

// ═══════════════════════════════════════════════════════════════════
// FOOTPRINT PAINTER — draws a simple boot-print shape
// ═══════════════════════════════════════════════════════════════════
class _FootprintPainter extends CustomPainter {
  final bool isLeft;
  const _FootprintPainter({required this.isLeft});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;

    final cx = size.width / 2;
    final cy = size.height / 2;
    final flip = isLeft ? 1.0 : -1.0;

    // Heel (larger oval)
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(cx + flip * 1.5, cy + 3),
        width: 6,
        height: 5,
      ),
      paint,
    );
    // Ball of foot (medium oval)
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(cx + flip * 1.0, cy - 1),
        width: 5,
        height: 4,
      ),
      paint,
    );
    // Toe 1
    canvas.drawCircle(Offset(cx + flip * 0.5, cy - 4.5), 1.4, paint);
    // Toe 2
    canvas.drawCircle(Offset(cx + flip * 2.0, cy - 4.0), 1.2, paint);
    // Toe 3
    canvas.drawCircle(Offset(cx + flip * 3.2, cy - 3.0), 1.0, paint);
  }

  @override
  bool shouldRepaint(_FootprintPainter old) => old.isLeft != isLeft;
}

// ═══════════════════════════════════════════════════════════════════════════
//  FIX 4 — WEATHER FORECAST SHEET
//  Full today's weather shown when farmer taps the weather symbol badge.
// ═══════════════════════════════════════════════════════════════════════════
class _WeatherForecastSheet extends StatelessWidget {
  final WeatherData weather;
  const _WeatherForecastSheet({required this.weather});

  String _condIcon(WeatherCondition c) {
    switch (c) {
      case WeatherCondition.clearDay:          return '☀️';
      case WeatherCondition.clearNight:        return '🌙';
      case WeatherCondition.partlyCloudyDay:   return '⛅';
      case WeatherCondition.partlyCloudyNight: return '🌤';
      case WeatherCondition.cloudy:            return '☁️';
      case WeatherCondition.rain:              return '🌧️';
      case WeatherCondition.thunderstorm:      return '⛈️';
      case WeatherCondition.snow:              return '❄️';
      case WeatherCondition.foggy:             return '🌫️';
    }
  }

  String _windDir(double deg) {
    const dirs = ['N','NE','E','SE','S','SW','W','NW'];
    return dirs[((deg + 22.5) / 45).floor() % 8];
  }

  @override
  Widget build(BuildContext context) {
    final w = weather;
    final t = AppStrings.of(context);
    final condition = w.condition;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 24),
      decoration: BoxDecoration(
        color: const Color(0xFF0D1B2A),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        // Handle bar
        Container(
          margin: const EdgeInsets.only(top: 12),
          width: 40, height: 4,
          decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
        ),
        const SizedBox(height: 20),
        // Location + date
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Row(children: [
            const Icon(Icons.location_on_rounded, color: AppColors.accent, size: 16),
            const SizedBox(width: 4),
            Expanded(child: Text(w.cityName.isNotEmpty ? w.cityName : 'Your Field',
                style: const TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w700))),
            Text(DateFormat('EEEE, d MMM').format(DateTime.now()),
                style: const TextStyle(color: Colors.white38, fontSize: 12)),
          ]),
        ),
        const SizedBox(height: 24),
        // Main condition + temp
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Text(_condIcon(condition), style: const TextStyle(fontSize: 56)),
          const SizedBox(width: 20),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${w.tempC.round()}°C',
                style: const TextStyle(fontSize: 52, fontWeight: FontWeight.w900, color: Colors.white, height: 1)),
            Text(w.description.toUpperCase(),
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700,
                    color: Colors.white60, letterSpacing: 1.5)),
          ]),
        ]),
        const SizedBox(height: 24),
        // Stats row
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(children: [
            _stat('🌡️', t.feelsLike, '${w.feelsLikeC.round()}°C'),
            _stat('💧', t.humidity, '${w.humidity}%'),
            _stat('💨', t.wind, '${w.windSpeedMs.toStringAsFixed(1)} m/s'),
            _stat('🧭', t.direction, _windDir(w.windDeg)),
          ]),
        ),
        const SizedBox(height: 16),
        // Cloud cover + rain
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(children: [
            _stat('☁️', t.cloudCover, '${w.cloudCoverPct.round()}%'),
            _stat('🌧️', t.rain1h, w.rainMmLastHour != null
                ? '${w.rainMmLastHour!.toStringAsFixed(1)} mm' : '0.0 mm'),
            _stat(w.isDay ? '🌅' : '🌙', t.time, w.isDay ? t.daytime : t.night),
            _stat('🌿', t.irrigationLabel, w.condition == WeatherCondition.rain ||
                w.condition == WeatherCondition.thunderstorm ? t.notNeeded : t.checkField),
          ]),
        ),
        const SizedBox(height: 28),
        // Farming tip
        Container(
          margin: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppColors.primary.withOpacity(0.18),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.primary.withOpacity(0.35)),
          ),
          child: Row(children: [
            const Text('🌾', style: TextStyle(fontSize: 20)),
            const SizedBox(width: 12),
            Expanded(child: Text(_farmingTip(w),
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700,
                    color: Colors.white70, height: 1.4))),
          ]),
        ),
        const SizedBox(height: 20),
      ]),
    );
  }

  Widget _stat(String emoji, String label, String value) => Expanded(
    child: Container(
      margin: const EdgeInsets.all(4),
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.06),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(emoji, style: const TextStyle(fontSize: 18)),
          const SizedBox(height: 4),
          SizedBox(
            height: 18,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(value, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: Colors.white), maxLines: 1),
            ),
          ),
          const SizedBox(height: 2),
          Text(label, style: const TextStyle(fontSize: 9, color: Colors.white38, fontWeight: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center),
        ],
      ),
    ),
  );

  String _farmingTip(WeatherData w) {
    if (w.condition == WeatherCondition.rain || w.condition == WeatherCondition.thunderstorm)
      return 'Rain expected — skip irrigation today. Check for waterlogging in low-lying areas.';
    if (w.condition == WeatherCondition.foggy)
      return 'Foggy conditions — watch for fungal disease. Avoid spraying pesticides.';
    if (w.tempC > 35)
      return 'High heat — irrigate in early morning or evening to reduce evaporation losses.';
    if (w.windSpeedMs > 8)
      return 'Strong winds — avoid spraying fertilisers or pesticides. Secure loose covers.';
    if (w.humidity > 80)
      return 'High humidity — risk of fungal infections. Monitor crops closely.';
    return 'Good farming conditions today. Ideal time for field inspection and routine work.';
  }
}
