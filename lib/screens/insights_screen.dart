import 'dart:math' show Random;
import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../constants/app_constants.dart';
import '../services/weather_service.dart';
import '../services/plot_layer_api.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  FARM INSIGHTS  —  Premium AI-powered smart farming dashboard  v2
// ═══════════════════════════════════════════════════════════════════════════

class InsightsFullScreen extends StatefulWidget {
  final SoilData soilData;
  final double? fieldLat;
  final double? fieldLon;
  final String? plotName; // e.g. "11" — used for soil moisture API

  const InsightsFullScreen({
    super.key,
    required this.soilData,
    this.fieldLat,
    this.fieldLon,
    this.plotName,
  });

  @override
  State<InsightsFullScreen> createState() => _InsightsFullScreenState();
}

class _InsightsFullScreenState extends State<InsightsFullScreen>
    with TickerProviderStateMixin {
  WeatherData? _weather;
  bool _weatherLoading = true;

  // Drag-to-dismiss
  double _dragOffset = 0;
  bool _isDragging = false;

  // Entry animations
  late AnimationController _entryCtrl;
  late List<Animation<double>> _fadeAnims;
  late List<Animation<Offset>> _slideAnims;

  // Counter animation
  late AnimationController _counterCtrl;

  // Chart touch
  int? _touchedIndex;

  // ── Soil moisture API state ───────────────────────────────────────────────
  SoilMoistureResult? _soilMoisture;
  bool _soilLoading = true;
  String? _soilError;

  @override
  void initState() {
    super.initState();
    _loadWeather();
    _loadSoilMoisture();

    _entryCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    )..forward();

    _fadeAnims = List.generate(8, (i) {
      final start = i * 0.10;
      final end = (start + 0.45).clamp(0.0, 1.0);
      return Tween<double>(begin: 0, end: 1).animate(
        CurvedAnimation(parent: _entryCtrl,
            curve: Interval(start, end, curve: Curves.easeOut)),
      );
    });
    _slideAnims = List.generate(8, (i) {
      final start = i * 0.10;
      final end = (start + 0.45).clamp(0.0, 1.0);
      return Tween<Offset>(begin: const Offset(0, 0.22), end: Offset.zero)
          .animate(CurvedAnimation(
        parent: _entryCtrl,
        curve: Interval(start, end, curve: Curves.easeOutCubic),
      ));
    });

    _counterCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..forward();
  }

  @override
  void dispose() {
    _entryCtrl.dispose();
    _counterCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadWeather() async {
    final lat = widget.fieldLat ?? 20.5937;
    final lon = widget.fieldLon ?? 78.9629;
    final data = await WeatherService.fetchByCoords(lat, lon);
    if (mounted) setState(() { _weather = data; _weatherLoading = false; });
  }

  Future<void> _loadSoilMoisture() async {
    final plot = widget.plotName;
    if (plot == null || plot.isEmpty) {
      if (mounted) setState(() { _soilLoading = false; });
      return;
    }
    try {
      final result = await SoilMoistureApi.fetch(plot);
      if (mounted) setState(() { _soilMoisture = result; _soilLoading = false; });
    } catch (e) {
      if (mounted) setState(() { _soilError = e.toString(); _soilLoading = false; });
    }
  }

  void _close() => Navigator.of(context).pop();

  // ── Data ─────────────────────────────────────────────────────────────────

  final _recommendations = [
    {
      'icon': '💧',
      'title': 'Irrigation Alert',
      'text': 'Moisture at 45% — below threshold. Schedule 12mm irrigation tonight.',
      'priority': 'urgent',
      'color': Color(0xFF0288D1),
    },
    {
      'icon': '🐛',
      'title': 'Pest Activity',
      'text': 'High aphid risk detected in Zone B. Heat index elevated at 34°C.',
      'priority': 'high',
      'color': Color(0xFFD32F2F),
    },
    {
      'icon': '🌾',
      'title': 'Fertilizer Ready',
      'text': 'Nitrogen metabolising rapidly. Top-dressing due in 3–5 days.',
      'priority': 'medium',
      'color': Color(0xFF2E7D32),
    },
    {
      'icon': '☀️',
      'title': 'Optimal Window',
      'text': 'Weather clear 6–10 AM tomorrow. Perfect for foliar spraying.',
      'priority': 'low',
      'color': Color(0xFFF57C00),
    },
  ];

  final _insights = [
    {
      'label': 'Water',
      'status': 'LOW',
      'statusColor': Color(0xFF0288D1),
      'bg': Color(0xFFE3F2FD),
      'icon': '💧',
      'color': Color(0xFF0288D1),
      'gradColors': [Color(0xFF0288D1), Color(0xFF29B6F6)],
      'progress': 0.35,
      'title': 'Irrigation Depth Analysis',
      'detail': 'Sensors at 20cm show moisture depletion in the root zone. Crop stress risk rising.',
      'action': '12mm irrigation recommended tonight between 6–8 PM for optimal uptake.',
    },
    {
      'label': 'Pest Risk',
      'status': 'HIGH',
      'statusColor': Color(0xFFD32F2F),
      'bg': Color(0xFFFFEBEE),
      'icon': '🪲',
      'color': Color(0xFFD32F2F),
      'gradColors': [Color(0xFFD32F2F), Color(0xFFEF5350)],
      'progress': 0.85,
      'title': 'Entomological Forecast',
      'detail': 'Heat index (34°C) creates high-risk conditions for Aphids and Whitefly infestations.',
      'action': 'Spot-check west boundary now. Apply neem oil spray if pest density exceeds threshold.',
    },
    {
      'label': 'Fertilizer',
      'status': 'READY',
      'statusColor': Color(0xFF2E7D32),
      'bg': Color(0xFFE8F5E9),
      'icon': '🌾',
      'color': Color(0xFF2E7D32),
      'gradColors': [Color(0xFF2E7D32), Color(0xFF66BB6A)],
      'progress': 0.60,
      'title': 'Nutrient Uptake Status',
      'detail': 'Nitrogen being metabolized at 18% above baseline due to rapid vegetative growth.',
      'action': 'Prepare Nitrogen top-dressing (Urea 46%) for application within 5 days.',
    },
    {
      'label': 'Weather',
      'status': 'FAIR',
      'statusColor': Color(0xFFF57C00),
      'bg': Color(0xFFFFF3E0),
      'icon': '🌤',
      'color': Color(0xFFF57C00),
      'gradColors': [Color(0xFFF57C00), Color(0xFFFFB74D)],
      'progress': 0.55,
      'title': 'Micro-Climate Window',
      'detail': 'Clear skies forecast for next 48 hours with moderate humidity. Low wind drift risk.',
      'action': 'Ideal window for foliar application tomorrow 6–10 AM before temperatures rise.',
    },
  ];

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final topPad = MediaQuery.of(context).padding.top;

    return GestureDetector(
      onVerticalDragStart: (_) => setState(() => _isDragging = true),
      onVerticalDragUpdate: (d) {
        if (d.delta.dy > 0) {
          setState(() => _dragOffset =
              (_dragOffset + d.delta.dy).clamp(0, size.height * 0.5));
        }
      },
      onVerticalDragEnd: (d) {
        if (_dragOffset > size.height * 0.18 ||
            d.velocity.pixelsPerSecond.dy > 700) {
          _close();
        } else {
          setState(() { _dragOffset = 0; _isDragging = false; });
        }
      },
      child: AnimatedSlide(
        offset: Offset(0, _dragOffset / size.height),
        duration: _isDragging ? Duration.zero : const Duration(milliseconds: 200),
        curve: Curves.easeOut,
        child: Scaffold(
          backgroundColor: const Color(0xFFF0F4F0),
          body: Stack(children: [
            // ── Header gradient ───────────────────────────────────────
            Positioned(
              top: 0, left: 0, right: 0,
              child: Container(
                height: 200,
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF0A2E0A), Color(0xFF1B5E20), Color(0xFF2E7D32)],
                  ),
                ),
                child: Stack(children: [
                  Positioned(top: -40, right: -30,
                    child: Container(width: 160, height: 160,
                      decoration: BoxDecoration(shape: BoxShape.circle,
                          color: Colors.white.withOpacity(0.04)))),
                  Positioned(top: 30, right: 70,
                    child: Container(width: 70, height: 70,
                      decoration: BoxDecoration(shape: BoxShape.circle,
                          color: Colors.white.withOpacity(0.06)))),
                  Positioned(bottom: 10, left: -20,
                    child: Container(width: 110, height: 110,
                      decoration: BoxDecoration(shape: BoxShape.circle,
                          color: const Color(0xFF66BB6A).withOpacity(0.15)))),
                ]),
              ),
            ),

            // ── Scrollable content ────────────────────────────────────
            Positioned.fill(
              child: SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                padding: const EdgeInsets.only(bottom: 56),
                child: Column(children: [
                  SizedBox(height: topPad + 12),

                  // Drag handle
                  Center(child: Container(width: 36, height: 4,
                    decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.30),
                        borderRadius: BorderRadius.circular(2)))),
                  const SizedBox(height: 10),

                  // Header
                  FadeTransition(opacity: _fadeAnims[0],
                    child: SlideTransition(position: _slideAnims[0],
                      child: _buildHeader())),

                  const SizedBox(height: 16),

                  // 1. Compact metric cards (2×2 grid)
                  FadeTransition(opacity: _fadeAnims[1],
                    child: SlideTransition(position: _slideAnims[1],
                      child: _buildMetricGrid())),

                  const SizedBox(height: 14),

                  // 2. Soil Health Trends (premium graph)
                  FadeTransition(opacity: _fadeAnims[2],
                    child: SlideTransition(position: _slideAnims[2],
                      child: _buildSoilTrendsGraph())),

                  const SizedBox(height: 14),

                  // 3. AI Recommendations
                  FadeTransition(opacity: _fadeAnims[3],
                    child: SlideTransition(position: _slideAnims[3],
                      child: _buildAIRecommendations())),

                  const SizedBox(height: 14),

                  // 4. Field Analysis compact grid
                  FadeTransition(opacity: _fadeAnims[4],
                    child: SlideTransition(position: _slideAnims[4],
                      child: _buildFieldAnalysisGrid())),
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  // ── Header ────────────────────────────────────────────────────────────────

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(children: [
        GestureDetector(
          onTap: _close,
          child: Container(
            width: 40, height: 40,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withOpacity(0.15),
              border: Border.all(color: Colors.white.withOpacity(0.3), width: 1.5),
            ),
            child: const Icon(Icons.arrow_back_ios_new, color: Colors.white, size: 16),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Farm Insights',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900,
                  color: Colors.white, letterSpacing: -0.5)),
          Text('AI-powered field intelligence',
              style: TextStyle(fontSize: 11,
                  color: Colors.white.withOpacity(0.60), fontWeight: FontWeight.w600)),
        ])),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.15),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white.withOpacity(0.25)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 6, height: 6,
              decoration: const BoxDecoration(shape: BoxShape.circle,
                  color: Color(0xFF69F0AE))),
            const SizedBox(width: 5),
            const Text('LIVE', style: TextStyle(fontSize: 9,
                fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 1)),
          ]),
        ),
      ]),
    );
  }

  // ── 1. Compact Metric Grid (2×2) ─────────────────────────────────────────

  Widget _buildMetricGrid() {
    final lastN = MockData.historicalData.isNotEmpty
        ? (MockData.historicalData.last['nitrogen'] as double) : 164.0;
    final lastM = MockData.historicalData.isNotEmpty
        ? (MockData.historicalData.last['moisture'] as double) : 45.0;
    final temp = _weather?.tempC ?? 28.0;
    final hum  = _weather?.humidity.toDouble() ?? 68.0;

    final cards = [
      {
        'label': 'Nitrogen', 'value': lastN, 'unit': 'mg/kg',
        'icon': Icons.bolt_rounded,
        'grad': [const Color(0xFF1B5E20), const Color(0xFF43A047)],
        'status': 'Optimal', 'statusOk': true,
        'progress': (lastN / 200.0).clamp(0.0, 1.0),
      },
      {
        'label': 'Moisture', 'value': lastM, 'unit': '%',
        'icon': Icons.water_drop_rounded,
        'grad': [const Color(0xFF01579B), const Color(0xFF039BE5)],
        'status': 'Low', 'statusOk': false,
        'progress': (lastM / 100.0).clamp(0.0, 1.0),
      },
      {
        'label': 'Temperature', 'value': temp, 'unit': '°C',
        'icon': Icons.thermostat_rounded,
        'grad': [const Color(0xFFBF360C), const Color(0xFFFF7043)],
        'status': 'High', 'statusOk': false,
        'progress': (temp / 45.0).clamp(0.0, 1.0),
      },
      {
        'label': 'Humidity', 'value': hum, 'unit': '%',
        'icon': Icons.cloud_rounded,
        'grad': [const Color(0xFF311B92), const Color(0xFF7B1FA2)],
        'status': 'Good', 'statusOk': true,
        'progress': (hum / 100.0).clamp(0.0, 1.0),
      },
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          childAspectRatio: 2.05,
        ),
        itemCount: cards.length,
        itemBuilder: (_, i) {
          final c = cards[i];
          final grad = c['grad'] as List<Color>;
          final statusOk = c['statusOk'] as bool;
          final progress = c['progress'] as double;

          return AnimatedBuilder(
            animation: _counterCtrl,
            builder: (_, __) {
              final raw = c['value'] as double;
              final animated = raw * _counterCtrl.value;
              final display = raw >= 10 ? animated.toInt().toString() : animated.toStringAsFixed(1);

              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: grad,
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: [BoxShadow(
                      color: grad[0].withOpacity(0.35),
                      blurRadius: 12, offset: const Offset(0, 5))],
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Container(
                      width: 28, height: 28,
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.18),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(c['icon'] as IconData, color: Colors.white, size: 15),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: statusOk
                            ? Colors.white.withOpacity(0.22)
                            : Colors.red.withOpacity(0.3),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(c['status'] as String,
                          style: const TextStyle(fontSize: 7, fontWeight: FontWeight.w900,
                              color: Colors.white, letterSpacing: 0.5)),
                    ),
                  ]),
                  const SizedBox(height: 5),
                  Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Text(display,
                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900,
                            color: Colors.white, height: 1)),
                    const SizedBox(width: 3),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Text(c['unit'] as String,
                          style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700,
                              color: Colors.white.withOpacity(0.70))),
                    ),
                  ]),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: progress * _counterCtrl.value,
                      minHeight: 3,
                      backgroundColor: Colors.white.withOpacity(0.20),
                      valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                    ),
                  ),
                ]),
              );
            },
          );
        },
      ),
    );
  }

  // ── 2. Soil Moisture Levels Graph (live API data) ──────────────────────────

  Widget _buildSoilTrendsGraph() {
    // ── Loading skeleton ────────────────────────────────────────────────────
    if (_soilLoading) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Container(
          height: 260,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
            boxShadow: [BoxShadow(
                color: Colors.black.withOpacity(0.06),
                blurRadius: 16, offset: const Offset(0, 5))],
          ),
          child: const Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(
                width: 24, height: 24,
                child: CircularProgressIndicator(
                    strokeWidth: 2.5, color: Color(0xFF0288D1))),
              SizedBox(height: 12),
              Text('Fetching soil moisture data…',
                  style: TextStyle(fontSize: 11,
                      fontWeight: FontWeight.w600, color: Color(0xFF555555))),
            ]),
          ),
        ),
      );
    }

    // ── Resolve data source ─────────────────────────────────────────────────
    final List<double> moistureData;
    final List<String> dateLabels;
    final List<double> rainfallData;
    bool isLive = false;
    String footerSource;

    if (_soilMoisture != null && _soilMoisture!.stack.isNotEmpty) {
      final stack = _soilMoisture!.stack;
      moistureData = stack.map((d) => d.soilMoisture).toList();
      dateLabels   = stack.map((d) => d.shortLabel).toList();
      rainfallData = stack.map((d) => d.rainfallMm).toList();
      isLive       = true;
      footerSource = 'SAR Index Mapping API · plot ${_soilMoisture!.plotName}';
    } else {
      final baseMoisture = widget.soilData.moisture.clamp(0.0, 100.0);
      final rng = Random(42);
      moistureData = List.generate(7, (i) =>
          (baseMoisture + (rng.nextDouble() - 0.3) * 4.0 * (7 - i) / 7)
              .clamp(0.0, 100.0));
      final now = DateTime.now();
      dateLabels = List.generate(7, (i) {
        final d = now.subtract(Duration(days: 6 - i));
        return '${d.day}/${d.month}';
      });
      rainfallData = List.filled(7, 0.0);
      footerSource = _soilError != null
          ? 'Fallback · API unavailable'
          : 'Open-Meteo Soil API';
    }

    final avg = moistureData.isEmpty
        ? 0.0
        : moistureData.reduce((a, b) => a + b) / moistureData.length;

    String statusLabel;
    Color statusColor;
    if (avg < 40)      { statusLabel = 'LOW';  statusColor = const Color(0xFFD32F2F); }
    else if (avg < 80) { statusLabel = 'GOOD'; statusColor = const Color(0xFF2E7D32); }
    else               { statusLabel = 'HIGH'; statusColor = const Color(0xFF0288D1); }

    final hasRain = rainfallData.any((r) => r > 0);

    // ── Y-axis: snap to clean multiples of 5 so labels are always round ──────
    // Example: data 79.6–80.7 → rawMin=69.6→snappedMin=65, rawMax=90.7→snappedMax=90
    // Gives interval=5 → labels: 65, 70, 75, 80, 85, 90 — clean, no overlaps.
    final dataMin = moistureData.reduce((a, b) => a < b ? a : b);
    final dataMax = moistureData.reduce((a, b) => a > b ? a : b);
    final dataRange = (dataMax - dataMin).clamp(5.0, 100.0);
    // Padding: 20% of range on each side, min 3, max 8
    final pad = (dataRange * 0.20).clamp(3.0, 8.0);
    // Snap down to nearest 5
    final rawMin = dataMin - pad;
    final rawMax = dataMax + pad;
    final minY = ((rawMin / 5).floor() * 5.0).clamp(0.0, 90.0);
    final maxY = ((rawMax / 5).ceil() * 5.0).clamp(10.0, 100.0);
    // Interval: aim for 4-6 labels — pick 5 for tight ranges, 10 for wider
    final yInterval = (maxY - minY) <= 20 ? 5.0 : 10.0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
          boxShadow: [BoxShadow(
              color: Colors.black.withOpacity(0.07),
              blurRadius: 20, offset: const Offset(0, 6))],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

          // ── Header row ──────────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: Row(children: [
              Container(
                width: 36, height: 36,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF0288D1), Color(0xFF29B6F6)],
                    begin: Alignment.topLeft, end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: [BoxShadow(
                      color: const Color(0xFF0288D1).withOpacity(0.35),
                      blurRadius: 8, offset: const Offset(0, 3))],
                ),
                child: const Icon(Icons.water_drop_rounded,
                    color: Colors.white, size: 16),
              ),
              const SizedBox(width: 12),
              Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Soil Moisture Levels',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900,
                        color: Color(0xFF1A237E))),
                Row(children: [
                  const Text('Optimal: 60–80%',
                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600,
                          color: Color(0xFF888888))),
                  if (isLive) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFF2E7D32).withOpacity(0.10),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                            color: const Color(0xFF2E7D32).withOpacity(0.35)),
                      ),
                      child: const Text('LIVE',
                          style: TextStyle(fontSize: 8,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF2E7D32), letterSpacing: 0.8)),
                    ),
                  ],
                ]),
              ])),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(
                  color: statusColor.withOpacity(0.10),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: statusColor.withOpacity(0.30)),
                ),
                child: Text(statusLabel,
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900,
                        color: statusColor, letterSpacing: 0.5)),
              ),
            ]),
          ),

          // ── Legend (compact, one row) ────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Wrap(spacing: 12, runSpacing: 4, children: [
              _moistureLegend('Low <40%',  const Color(0xFFEF5350)),
              _moistureLegend('Good 40–80%', const Color(0xFF1565C0)),
              _moistureLegend('High >80%',  const Color(0xFF0288D1)),
              if (hasRain) _moistureLegend('Rain',  const Color(0xFF7B1FA2)),
            ]),
          ),

          const SizedBox(height: 12),

          // ── Main chart — moisture line only, clean and readable ──────────
          SizedBox(
            height: 200,
            child: Padding(
              padding: const EdgeInsets.only(top: 8, right: 12, bottom: 0),
              child: LineChart(
                LineChartData(
                  minY: minY,
                  maxY: maxY,
                  clipData: const FlClipData.all(),
                  lineTouchData: LineTouchData(
                    enabled: true,
                    handleBuiltInTouches: true,
                    touchCallback: (evt, resp) {
                      setState(() => _touchedIndex =
                          resp?.lineBarSpots?.firstOrNull?.spotIndex);
                    },
                    touchTooltipData: LineTouchTooltipData(
                      getTooltipColor: (_) => const Color(0xFF1A237E),
                      tooltipRoundedRadius: 10,
                      tooltipPadding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      getTooltipItems: (spots) => spots.map((s) =>
                        LineTooltipItem(
                          '${s.y.toStringAsFixed(1)}%',
                          const TextStyle(color: Colors.white,
                              fontWeight: FontWeight.w900, fontSize: 12),
                        )).toList(),
                    ),
                  ),
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    horizontalInterval: yInterval,
                    getDrawingHorizontalLine: (_) =>
                        FlLine(color: Colors.grey.withOpacity(0.10),
                            strokeWidth: 1),
                  ),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false)),
                    rightTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false)),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        interval: yInterval,
                        reservedSize: 40,
                        getTitlesWidget: (v, _) {
                          // Only show labels that sit on clean multiples of yInterval
                          if (v < minY || v > maxY) return const SizedBox.shrink();
                          return Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: Text(
                              '${v.toInt()}%',
                              style: const TextStyle(fontSize: 9,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF999999)),
                            ),
                          );
                        },
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        interval: 1,
                        reservedSize: 26,
                        getTitlesWidget: (v, _) {
                          final i = v.toInt();
                          if (i < 0 || i >= dateLabels.length) {
                            return const SizedBox.shrink();
                          }
                          return Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(dateLabels[i],
                                style: const TextStyle(fontSize: 9,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF666666))),
                          );
                        },
                      ),
                    ),
                  ),
                  borderData: FlBorderData(
                    show: true,
                    border: Border(
                      bottom: BorderSide(
                          color: Colors.grey.withOpacity(0.20), width: 1),
                      left: BorderSide(
                          color: Colors.grey.withOpacity(0.20), width: 1),
                    ),
                  ),
                  extraLinesData: ExtraLinesData(horizontalLines: [
                    // Only draw threshold lines if they fall within the visible Y range
                    if (80 >= minY && 80 <= maxY)
                      HorizontalLine(
                        y: 80,
                        color: const Color(0xFF0288D1).withOpacity(0.40),
                        strokeWidth: 1.2, dashArray: [6, 4],
                      ),
                    if (40 >= minY && 40 <= maxY)
                      HorizontalLine(
                        y: 40,
                        color: const Color(0xFFEF5350).withOpacity(0.40),
                        strokeWidth: 1.2, dashArray: [6, 4],
                      ),
                  ]),
                  lineBarsData: [
                    // ── Soil moisture line ─────────────────────────────────
                    LineChartBarData(
                      spots: List.generate(moistureData.length,
                          (i) => FlSpot(i.toDouble(), moistureData[i])),
                      isCurved: true,
                      curveSmoothness: 0.35,
                      color: const Color(0xFF1565C0),
                      barWidth: 3,
                      shadow: const Shadow(
                          color: Color(0x331565C0), blurRadius: 6,
                          offset: Offset(0, 3)),
                      belowBarData: BarAreaData(
                        show: true,
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            const Color(0xFF42A5F5).withOpacity(0.28),
                            const Color(0xFF42A5F5).withOpacity(0.03),
                          ],
                        ),
                      ),
                      dotData: FlDotData(
                        show: true,
                        getDotPainter: (spot, _, __, i) {
                          final touched = _touchedIndex == i;
                          return FlDotCirclePainter(
                            radius: touched ? 6.5 : 4.5,
                            color: touched
                                ? const Color(0xFF1565C0)
                                : Colors.white,
                            strokeWidth: 2.5,
                            strokeColor: const Color(0xFF1565C0),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // ── Rain indicator row (clean pill chips, not text dump) ─────────
          if (isLive && hasRain)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Row(children: [
                const Icon(Icons.water, size: 12, color: Color(0xFF7B1FA2)),
                const SizedBox(width: 6),
                Expanded(
                  child: Wrap(spacing: 6, children: [
                    for (int i = 0; i < rainfallData.length; i++)
                      if (rainfallData[i] > 0)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFF7B1FA2).withOpacity(0.08),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                                color: const Color(0xFF7B1FA2).withOpacity(0.25)),
                          ),
                          child: Text(
                            '${dateLabels[i]}  ${rainfallData[i].toStringAsFixed(1)}mm',
                            style: const TextStyle(fontSize: 8.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF7B1FA2)),
                          ),
                        ),
                  ]),
                ),
              ]),
            ),

          // ── Footer ──────────────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
            child: Row(children: [
              Text(footerSource,
                  style: const TextStyle(fontSize: 8.5,
                      fontWeight: FontWeight.w600, color: Color(0xFFAAAAAA))),
              const Spacer(),
              Text('Avg: ${avg.toStringAsFixed(1)}%',
                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900,
                      color: statusColor)),
            ]),
          ),
        ]),
      ),
    );
  }


  Widget _moistureLegend(String label, Color color) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10, height: 3,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
      const SizedBox(width: 5),
      Text(label,
          style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: color.withOpacity(0.85))),
    ],
  );

  // ── 3. Plot Preview Card ──────────────────────────────────────────────────

  Widget _buildPlotPreviewCard() {
    final lat = widget.fieldLat ?? 20.5937;
    final lon = widget.fieldLon ?? 78.9629;
    final center = LatLng(lat, lon);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        height: 200,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          boxShadow: [BoxShadow(
              color: Colors.black.withOpacity(0.15),
              blurRadius: 20, offset: const Offset(0, 6))],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: Stack(children: [

            // Map tile
            FlutterMap(
              options: MapOptions(
                initialCenter: center,
                initialZoom: 16,
                interactionOptions: const InteractionOptions(
                  flags: InteractiveFlag.none,
                ),
              ),
              children: [
                TileLayer(
                  urlTemplate: 'http://mt1.google.com/vt/lyrs=s&x={x}&y={y}&z={z}',
                  maxZoom: 19,
                ),
                // Soil heat overlay
                PolygonLayer(polygons: [
                  Polygon(
                    points: [
                      LatLng(lat + 0.001, lon - 0.001),
                      LatLng(lat + 0.001, lon + 0.001),
                      LatLng(lat - 0.001, lon + 0.001),
                      LatLng(lat - 0.001, lon - 0.001),
                    ],
                    color: const Color(0xFF69F0AE).withOpacity(0.18),
                    borderColor: const Color(0xFF69F0AE),
                    borderStrokeWidth: 2.0,
                    isFilled: true,
                  ),
                ]),
                MarkerLayer(markers: [
                  Marker(
                    point: center,
                    width: 36, height: 36,
                    child: Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xFF69F0AE).withOpacity(0.25),
                        border: Border.all(color: const Color(0xFF69F0AE), width: 2),
                      ),
                      child: const Icon(Icons.agriculture, color: Color(0xFF69F0AE), size: 16),
                    ),
                  ),
                ]),
              ],
            ),

            // Vignette overlay
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter, end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withOpacity(0.0),
                        Colors.black.withOpacity(0.55),
                      ],
                      stops: const [0.45, 1.0],
                    ),
                  ),
                ),
              ),
            ),

            // Top label
            Positioned(
              top: 12, left: 14,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.55),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: Colors.white.withOpacity(0.15)),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Container(width: 6, height: 6,
                      decoration: const BoxDecoration(shape: BoxShape.circle,
                          color: Color(0xFF69F0AE))),
                  const SizedBox(width: 5),
                  const Text('ACTIVE FIELD', style: TextStyle(fontSize: 8,
                      fontWeight: FontWeight.w900, color: Colors.white,
                      letterSpacing: 1.2)),
                ]),
              ),
            ),

            // Soil zone badges
            Positioned(
              top: 12, right: 14,
              child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                _zoneBadge('NDVI 0.72', const Color(0xFF69F0AE)),
                const SizedBox(height: 5),
                _zoneBadge('NDWI 0.41', const Color(0xFF29B6F6)),
              ]),
            ),

            // Bottom CTA
            Positioned(
              bottom: 14, left: 14, right: 14,
              child: Row(children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Plot Overview',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900,
                          color: Colors.white)),
                  Text('${lat.toStringAsFixed(4)}, ${lon.toStringAsFixed(4)}',
                      style: TextStyle(fontSize: 9, fontWeight: FontWeight.w600,
                          color: Colors.white.withOpacity(0.60))),
                ])),
                GestureDetector(
                  onTap: _close,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                    decoration: BoxDecoration(
                      color: const Color(0xFF2E7D32),
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: [BoxShadow(
                          color: const Color(0xFF2E7D32).withOpacity(0.40),
                          blurRadius: 10, offset: const Offset(0, 3))],
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: const [
                      Icon(Icons.map_outlined, color: Colors.white, size: 13),
                      SizedBox(width: 5),
                      Text('Full Map', style: TextStyle(fontSize: 11,
                          fontWeight: FontWeight.w900, color: Colors.white)),
                    ]),
                  ),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _zoneBadge(String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: Colors.black.withOpacity(0.55),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: color.withOpacity(0.5)),
    ),
    child: Text(label, style: TextStyle(fontSize: 8, fontWeight: FontWeight.w900, color: color)),
  );

  // ── 4. AI Recommendations ─────────────────────────────────────────────────

  Widget _buildAIRecommendations() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

        // Section header
        Row(children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF1B5E20), Color(0xFF388E3C)],
                begin: Alignment.topLeft, end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.auto_awesome, color: Colors.white, size: 14),
          ),
          const SizedBox(width: 10),
          const Text('Action Centre',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900,
                  color: AppColors.textDark)),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(color: const Color(0xFFFFEBEE),
                borderRadius: BorderRadius.circular(20)),
            child: const Text('2 urgent',
                style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900,
                    color: Color(0xFFD32F2F))),
          ),
        ]),

        const SizedBox(height: 10),

        ...List.generate(_recommendations.length, (i) {
          final r = _recommendations[i];
          final color = r['color'] as Color;
          final priority = r['priority'] as String;

          // Priority border color
          Color borderColor;
          Color bgColor;
          if (priority == 'urgent') {
            borderColor = const Color(0xFFD32F2F);
            bgColor = const Color(0xFFFFEBEE);
          } else if (priority == 'high') {
            borderColor = const Color(0xFFE65100);
            bgColor = const Color(0xFFFFF3E0);
          } else if (priority == 'medium') {
            borderColor = const Color(0xFFF9A825);
            bgColor = const Color(0xFFFFFDE7);
          } else {
            borderColor = const Color(0xFF2E7D32);
            bgColor = const Color(0xFFE8F5E9);
          }

          return TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: Duration(milliseconds: 350 + i * 80),
            curve: Curves.easeOutCubic,
            builder: (_, v, child) => Opacity(opacity: v,
                child: Transform.translate(
                    offset: Offset(0, 12 * (1 - v)), child: child)),
            child: Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                boxShadow: [BoxShadow(
                    color: Colors.black.withOpacity(0.04),
                    blurRadius: 8, offset: const Offset(0, 3))],
              ),
              child: Row(children: [
                Container(
                  width: 38, height: 38,
                  decoration: BoxDecoration(
                    color: bgColor,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Center(child: Text(r['icon'] as String,
                      style: const TextStyle(fontSize: 18))),
                ),
                const SizedBox(width: 10),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Text(r['title'] as String, style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w900, color: AppColors.textDark)),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                          color: borderColor.withOpacity(0.10),
                          borderRadius: BorderRadius.circular(6)),
                      child: Text(priority.toUpperCase(),
                          style: TextStyle(fontSize: 7, fontWeight: FontWeight.w900,
                              color: borderColor, letterSpacing: 0.5)),
                    ),
                  ]),
                  const SizedBox(height: 3),
                  Text(r['text'] as String, style: const TextStyle(
                      fontSize: 10, fontWeight: FontWeight.w500,
                      color: AppColors.textMedium, height: 1.4)),
                ])),
                const SizedBox(width: 8),
                // Apply button for urgent/high
                if (priority == 'urgent' || priority == 'high')
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    decoration: BoxDecoration(
                      color: borderColor,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Text('Act', style: TextStyle(fontSize: 9,
                        fontWeight: FontWeight.w900, color: Colors.white)),
                  ),
              ]),
            ),
          );
        }),
      ]),
    );
  }

  // ── 5. Field Analysis Compact Grid ───────────────────────────────────────

  Widget _buildFieldAnalysisGrid() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Text('Field Analysis',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900,
                  color: AppColors.textDark)),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(color: const Color(0xFFF0F4F0),
                borderRadius: BorderRadius.circular(20)),
            child: const Text('Tap for deep dive',
                style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700,
                    color: AppColors.textLight)),
          ),
        ]),
        const SizedBox(height: 10),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2, crossAxisSpacing: 8,
            mainAxisSpacing: 8, childAspectRatio: 1.65,
          ),
          itemCount: _insights.length,
          itemBuilder: (_, i) => _FieldAnalysisCard(
            data: _insights[i],
            onTap: () => _openDetailScreen(context, _insights[i]),
          ),
        ),
      ]),
    );
  }

  void _openDetailScreen(BuildContext context, Map<String, dynamic> insight) {
    Navigator.of(context).push(PageRouteBuilder(
      pageBuilder: (_, __, ___) => _FieldDetailScreen(
        insight: insight,
        weather: _weather,
        soilData: widget.soilData,
      ),
      transitionsBuilder: (_, anim, __, page) {
        final curve = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 1), end: Offset.zero,
          ).animate(curve),
          child: page,
        );
      },
      transitionDuration: const Duration(milliseconds: 380),
      reverseTransitionDuration: const Duration(milliseconds: 280),
    ));
  }
}

// ── Moisture Zone Background Painter ─────────────────────────────────────

class _MoistureZonePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final h = size.height;
    final w = size.width;

    // The chart goes 0–100% on Y axis
    // HIGH zone: 80–100% → top 20%
    final highTop = 0.0;
    final highBot = h * 0.20;
    // GOOD zone: 40–80% → 20%–60%
    final goodTop = h * 0.20;
    final goodBot = h * 0.60;
    // LOW zone: 0–40% → 60%–100%
    final lowTop = h * 0.60;
    final lowBot = h;

    // HIGH: light blue
    canvas.drawRect(
      Rect.fromLTWH(0, highTop, w, highBot - highTop),
      Paint()..color = const Color(0xFFBBDEFB).withOpacity(0.40),
    );

    // GOOD: soft blue/white
    canvas.drawRect(
      Rect.fromLTWH(0, goodTop, w, goodBot - goodTop),
      Paint()..color = const Color(0xFFE3F2FD).withOpacity(0.35),
    );

    // LOW: light pink/red
    canvas.drawRect(
      Rect.fromLTWH(0, lowTop, w, lowBot - lowTop),
      Paint()..color = const Color(0xFFFFCDD2).withOpacity(0.45),
    );

    // Divider lines
    final divPaint = Paint()
      ..color = Colors.grey.withOpacity(0.20)
      ..strokeWidth = 0.8;
    canvas.drawLine(Offset(0, goodTop), Offset(w, goodTop), divPaint);
    canvas.drawLine(Offset(0, lowTop), Offset(w, lowTop), divPaint);
  }

  @override
  bool shouldRepaint(_MoistureZonePainter old) => false;
}

// ── Field Analysis Card ───────────────────────────────────────────────────

class _FieldAnalysisCard extends StatefulWidget {
  final Map<String, dynamic> data;
  final VoidCallback onTap;
  const _FieldAnalysisCard({required this.data, required this.onTap});
  @override State<_FieldAnalysisCard> createState() => _FieldAnalysisCardState();
}

class _FieldAnalysisCardState extends State<_FieldAnalysisCard>
    with SingleTickerProviderStateMixin {
  late AnimationController _pressCtrl;
  late Animation<double> _scaleAnim;

  @override
  void initState() {
    super.initState();
    _pressCtrl = AnimationController(vsync: this,
        duration: const Duration(milliseconds: 100),
        reverseDuration: const Duration(milliseconds: 160));
    _scaleAnim = Tween<double>(begin: 1.0, end: 0.94).animate(
        CurvedAnimation(parent: _pressCtrl, curve: Curves.easeInOut));
  }

  @override
  void dispose() { _pressCtrl.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final color = widget.data['color'] as Color;
    final gradColors = widget.data['gradColors'] as List<Color>;
    final status = widget.data['status'] as String;
    final statusColor = widget.data['statusColor'] as Color;
    final progress = widget.data['progress'] as double;

    return GestureDetector(
      onTapDown: (_) => _pressCtrl.forward(),
      onTapUp: (_) { _pressCtrl.reverse(); widget.onTap(); },
      onTapCancel: () => _pressCtrl.reverse(),
      child: ScaleTransition(
        scale: _scaleAnim,
        child: Container(
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: color.withOpacity(0.12), width: 1),
            boxShadow: [BoxShadow(
                color: color.withOpacity(0.08),
                blurRadius: 8, offset: const Offset(0, 3))],
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              // Icon with gradient bg
              Container(
                width: 26, height: 26,
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: gradColors,
                      begin: Alignment.topLeft, end: Alignment.bottomRight),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Center(child: Text(widget.data['icon'] as String,
                    style: const TextStyle(fontSize: 12))),
              ),
              const Spacer(),
              // Status badge
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                    color: statusColor.withOpacity(0.10),
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: statusColor.withOpacity(0.25))),
                child: Text(status,
                    style: TextStyle(fontSize: 6, fontWeight: FontWeight.w900,
                        color: statusColor, letterSpacing: 0.5)),
              ),
            ]),
            const SizedBox(height: 5),
            Text(widget.data['label'] as String,
                style: const TextStyle(fontSize: 8, fontWeight: FontWeight.w800,
                    color: AppColors.textLight, letterSpacing: 0.5)),
            const SizedBox(height: 1),
            Text(widget.data['title'] as String, maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900,
                    color: AppColors.textDark, height: 1.2)),
            const Spacer(),
            // Progress bar
            Row(children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 2,
                    backgroundColor: color.withOpacity(0.10),
                    valueColor: AlwaysStoppedAnimation<Color>(color),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Icon(Icons.arrow_forward_ios, size: 7, color: color.withOpacity(0.6)),
            ]),
          ]),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  FIELD DETAIL SCREEN  —  Full-screen deep-dive for each analysis card
// ═══════════════════════════════════════════════════════════════════════════

class _FieldDetailScreen extends StatefulWidget {
  final Map<String, dynamic> insight;
  final WeatherData? weather;
  final SoilData soilData;

  const _FieldDetailScreen({
    required this.insight,
    required this.weather,
    required this.soilData,
  });

  @override
  State<_FieldDetailScreen> createState() => _FieldDetailScreenState();
}

class _FieldDetailScreenState extends State<_FieldDetailScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _animCtrl;
  late Animation<double> _fadeAnim;

  @override
  void initState() {
    super.initState();
    _animCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 600))..forward();
    _fadeAnim = CurvedAnimation(parent: _animCtrl, curve: Curves.easeOut);
  }

  @override
  void dispose() { _animCtrl.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final ins = widget.insight;
    final color = ins['color'] as Color;
    final gradColors = ins['gradColors'] as List<Color>;
    final topPad = MediaQuery.of(context).padding.top;

    return Scaffold(
      backgroundColor: const Color(0xFFF0F4F0),
      body: FadeTransition(
        opacity: _fadeAnim,
        child: Column(children: [

          // ── Header ───────────────────────────────────────────────
          Container(
            padding: EdgeInsets.fromLTRB(20, topPad + 12, 20, 20),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: gradColors,
                begin: Alignment.topLeft, end: Alignment.bottomRight,
              ),
              borderRadius: const BorderRadius.vertical(bottom: Radius.circular(28)),
              boxShadow: [BoxShadow(
                  color: gradColors[0].withOpacity(0.35),
                  blurRadius: 20, offset: const Offset(0, 6))],
            ),
            child: Column(children: [
              Row(children: [
                GestureDetector(
                  onTap: () => Navigator.of(context).pop(),
                  child: Container(
                    width: 38, height: 38,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white.withOpacity(0.18),
                    ),
                    child: const Icon(Icons.arrow_back_ios_new,
                        color: Colors.white, size: 15),
                  ),
                ),
                const SizedBox(width: 12),
                Text(ins['label'] as String,
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900,
                        color: Colors.white.withOpacity(0.65), letterSpacing: 1.2)),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.18),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text((ins['status'] as String),
                      style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w900,
                          color: Colors.white, letterSpacing: 0.5)),
                ),
              ]),
              const SizedBox(height: 14),
              Row(children: [
                Text(ins['icon'] as String, style: const TextStyle(fontSize: 36)),
                const SizedBox(width: 14),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(ins['title'] as String,
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900,
                          color: Colors.white, height: 1.2)),
                  const SizedBox(height: 4),
                  Text('AI-powered field analysis',
                      style: TextStyle(fontSize: 11,
                          color: Colors.white.withOpacity(0.65), fontWeight: FontWeight.w600)),
                ])),
              ]),
            ]),
          ),

          // ── Scrollable body ───────────────────────────────────────
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 32),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

                // Detail card
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: [BoxShadow(
                        color: Colors.black.withOpacity(0.05),
                        blurRadius: 12, offset: const Offset(0, 4))],
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(colors: gradColors,
                              begin: Alignment.topLeft, end: Alignment.bottomRight),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(Icons.info_outline, color: Colors.white, size: 13),
                      ),
                      const SizedBox(width: 8),
                      const Text('FIELD ANALYSIS', style: TextStyle(fontSize: 10,
                          fontWeight: FontWeight.w900, color: AppColors.textDark,
                          letterSpacing: 1)),
                    ]),
                    const SizedBox(height: 12),
                    Text(ins['detail'] as String,
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500,
                            color: AppColors.textDark, height: 1.6)),
                  ]),
                ),

                const SizedBox(height: 14),

                // Trend mini chart
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: [BoxShadow(
                        color: Colors.black.withOpacity(0.05),
                        blurRadius: 12, offset: const Offset(0, 4))],
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('7-Day Trend', style: TextStyle(fontSize: 12,
                        fontWeight: FontWeight.w900, color: color)),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 120,
                      child: LineChart(LineChartData(
                        gridData: FlGridData(
                            show: true, drawVerticalLine: false,
                            getDrawingHorizontalLine: (_) =>
                                const FlLine(color: Color(0xFFF0F0F0), strokeWidth: 1)),
                        titlesData: const FlTitlesData(
                          bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                          leftTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                          topTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                          rightTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                        ),
                        borderData: FlBorderData(show: false),
                        lineBarsData: [
                          LineChartBarData(
                            spots: _generateDetailSpots(ins['label'] as String),
                            isCurved: true, curveSmoothness: 0.45,
                            color: color, barWidth: 2.5,
                            belowBarData: BarAreaData(show: true,
                                gradient: LinearGradient(
                                    begin: Alignment.topCenter, end: Alignment.bottomCenter,
                                    colors: [color.withOpacity(0.20), color.withOpacity(0.0)])),
                            dotData: FlDotData(show: true,
                                getDotPainter: (_, __, ___, ____) => FlDotCirclePainter(
                                    radius: 3.5, color: color,
                                    strokeWidth: 2, strokeColor: Colors.white)),
                          ),
                        ],
                      )),
                    ),
                  ]),
                ),

                const SizedBox(height: 14),

                // AI Action Plan
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [gradColors[0].withOpacity(0.08), gradColors[1].withOpacity(0.05)],
                      begin: Alignment.topLeft, end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: color.withOpacity(0.20)),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Container(
                        width: 30, height: 30,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(colors: gradColors,
                              begin: Alignment.topLeft, end: Alignment.bottomRight),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(Icons.auto_awesome, color: Colors.white, size: 14),
                      ),
                      const SizedBox(width: 8),
                      const Text('AI ACTION PLAN', style: TextStyle(fontSize: 10,
                          fontWeight: FontWeight.w900, color: AppColors.textDark,
                          letterSpacing: 1.2)),
                    ]),
                    const SizedBox(height: 12),
                    Text(ins['action'] as String,
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600,
                            color: AppColors.textDark, height: 1.55)),
                  ]),
                ),

                const SizedBox(height: 14),

                // Historical data grid
                _buildHistoricalGrid(color, ins['label'] as String),

                const SizedBox(height: 14),

                // Apply action button
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: color,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16)),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    child: const Text('Apply Recommendation',
                        style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14)),
                  ),
                ),
              ]),
            ),
          ),
        ]),
      ),
    );
  }

  List<FlSpot> _generateDetailSpots(String label) {
    final rng = Random(label.hashCode);
    final base = label == 'Water' ? 45.0
        : label == 'Fertilizer' ? 160.0
        : label == 'Weather' ? 30.0 : 0.80;
    return List.generate(7, (i) =>
        FlSpot(i.toDouble(), base + (rng.nextDouble() - 0.5) * base * 0.2));
  }

  Widget _buildHistoricalGrid(Color color, String label) {
    final items = [
      {'date': '21 Mar', 'val': '42%', 'delta': '-3%'},
      {'date': '22 Mar', 'val': '40%', 'delta': '-2%'},
      {'date': '23 Mar', 'val': '38%', 'delta': '-2%'},
      {'date': '24 Mar', 'val': '45%', 'delta': '+7%'},
      {'date': '25 Mar', 'val': '44%', 'delta': '-1%'},
      {'date': '26 Mar', 'val': '45%', 'delta': '+1%'},
    ];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 12, offset: const Offset(0, 4))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Historical Data', style: TextStyle(fontSize: 12,
            fontWeight: FontWeight.w900, color: color)),
        const SizedBox(height: 10),
        ...items.map((item) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(children: [
            Text(item['date']!, style: const TextStyle(fontSize: 11,
                fontWeight: FontWeight.w700, color: AppColors.textLight)),
            const Spacer(),
            Text(item['val']!, style: const TextStyle(fontSize: 12,
                fontWeight: FontWeight.w900, color: AppColors.textDark)),
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: item['delta']!.startsWith('+')
                    ? const Color(0xFFE8F5E9) : const Color(0xFFFFEBEE),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(item['delta']!, style: TextStyle(
                  fontSize: 9, fontWeight: FontWeight.w900,
                  color: item['delta']!.startsWith('+')
                      ? const Color(0xFF2E7D32) : const Color(0xFFD32F2F))),
            ),
          ]),
        )),
      ]),
    );
  }
}

// ── Weather detail card (kept for compatibility) ──────────────────────────
class _WeatherDetailCard extends StatelessWidget {
  final WeatherData weather;
  const _WeatherDetailCard({required this.weather});

  String _icon(WeatherCondition c) {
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

  @override
  Widget build(BuildContext context) {
    final w = weather;
    final isNight = !w.isDay;
    final c1 = isNight ? const Color(0xFF0D1B2A) : const Color(0xFF1565C0);
    final c2 = isNight ? const Color(0xFF1A2F4A) : const Color(0xFF0288D1);

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft,
            end: Alignment.bottomRight, colors: [c1, c2]),
        borderRadius: BorderRadius.circular(22),
        boxShadow: [BoxShadow(color: c2.withOpacity(0.35),
            blurRadius: 16, offset: const Offset(0, 6))],
      ),
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
          child: Row(children: [
            Text(_icon(w.condition), style: const TextStyle(fontSize: 40)),
            const SizedBox(width: 16),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(w.tempLabel, style: const TextStyle(fontSize: 32,
                  fontWeight: FontWeight.w900, color: Colors.white, height: 1)),
              Text('${w.description.toUpperCase()}  •  ${w.humidityLabel} RH',
                  style: TextStyle(fontSize: 10,
                      color: Colors.white.withOpacity(0.7),
                      fontWeight: FontWeight.w700, letterSpacing: 0.5)),
            ])),
          ]),
        ),
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.12),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withOpacity(0.2)),
            ),
            child: const Row(children: [
              Icon(Icons.agriculture_rounded, color: Colors.white, size: 18),
              SizedBox(width: 10),
              Expanded(child: Text(
                'Good conditions for field operations. Hold foliar sprays if wind picks up after noon.',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600,
                    color: Colors.white, height: 1.45),
              )),
            ]),
          ),
        ),
      ]),
    );
  }
}
