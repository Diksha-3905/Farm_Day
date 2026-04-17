import 'dart:math';
import 'package:flutter/material.dart';
import '../services/weather_service.dart';

// WindyMapOverlay is kept as a no-op so existing references compile cleanly.
// Wind particles have been permanently disabled per product requirements.
class WindyMapOverlay extends StatelessWidget {
  final WeatherData? weather;
  final bool enabled;
  const WindyMapOverlay({super.key, required this.weather, this.enabled = false});
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

// ═══════════════════════════════════════════════════════════════════════════
//  WINDY INFO BADGE  — minimal: emoji · temp · trend arrow  (no border/bg)
// ═══════════════════════════════════════════════════════════════════════════
class WindyInfoBadge extends StatelessWidget {
  final WeatherData? weather;
  final bool isLoading;

  // Optional previous temperature to derive trend arrow.
  // If null we omit the arrow.
  final double? previousTempC;

  const WindyInfoBadge({
    super.key,
    required this.weather,
    this.isLoading = false,
    this.previousTempC,
  });

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      return const SizedBox(
        width: 14, height: 14,
        child: CircularProgressIndicator(strokeWidth: 1.8, color: Colors.white70),
      );
    }
    if (weather == null) return const SizedBox.shrink();

    final w = weather!;

    // Trend: +1 rising, -1 falling, 0 stable (±0.5 °C threshold)
    int trend = 0;
    if (previousTempC != null) {
      final delta = w.tempC - previousTempC!;
      if (delta > 0.5)       trend =  1;
      else if (delta < -0.5) trend = -1;
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // Weather emoji
        Text(
          _conditionIcon(w.condition),
          style: const TextStyle(fontSize: 18),
        ),
        const SizedBox(width: 5),

        // Temperature
        Text(
          w.tempLabel,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w900,
            color: Colors.white,
            shadows: [Shadow(color: Colors.black54, blurRadius: 6)],
          ),
        ),

        // Trend arrow — only when trend ≠ 0
        if (trend != 0) ...[
          const SizedBox(width: 3),
          Icon(
            trend > 0 ? Icons.arrow_drop_up : Icons.arrow_drop_down,
            size: 16,
            color: trend > 0
                ? const Color(0xFFFF7043)  // warm orange = rising
                : const Color(0xFF4FC3F7), // cool blue = falling
            shadows: const [Shadow(color: Colors.black38, blurRadius: 4)],
          ),
        ],
      ],
    );
  }

  String _conditionIcon(WeatherCondition c) {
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
}


// ═══════════════════════════════════════════════════════════════════════════
//  WALKING MAN MARKER  –  Google Maps-style animated person on the map
//  • Legs animate when moving, static when stopped
//  • Rotates to face direction of travel (device heading)
//  • Ripple ring + blue glow halo
//  • Direction cone (blue triangular wedge)
// ═══════════════════════════════════════════════════════════════════════════
class WalkingManMarker extends StatefulWidget {
  final double heading;  // degrees clockwise from north
  final bool isMoving;

  const WalkingManMarker({
    super.key,
    this.heading = 0,
    this.isMoving = false,
  });

  @override
  State<WalkingManMarker> createState() => _WalkingManMarkerState();
}

class _WalkingManMarkerState extends State<WalkingManMarker>
    with TickerProviderStateMixin {
  late AnimationController _walkCtrl;
  late Animation<double> _walkAnim;
  late AnimationController _rippleCtrl;
  late Animation<double> _rippleAnim;
  late AnimationController _glowCtrl;
  late Animation<double> _glowAnim;

  @override
  void initState() {
    super.initState();
    _walkCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 480))
      ..repeat(reverse: true);
    _walkAnim = Tween<double>(begin: -0.38, end: 0.38)
        .animate(CurvedAnimation(parent: _walkCtrl, curve: Curves.easeInOut));

    _rippleCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1500))
      ..repeat();
    _rippleAnim = Tween<double>(begin: 0.0, end: 1.0)
        .animate(CurvedAnimation(parent: _rippleCtrl, curve: Curves.easeOut));

    _glowCtrl = AnimationController(vsync: this, duration: const Duration(seconds: 2))
      ..repeat(reverse: true);
    _glowAnim = Tween<double>(begin: 0.5, end: 1.0)
        .animate(CurvedAnimation(parent: _glowCtrl, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _walkCtrl.dispose(); _rippleCtrl.dispose(); _glowCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([_walkAnim, _rippleAnim, _glowAnim]),
      builder: (_, __) {
        final headingRad = widget.heading * pi / 180.0;
        final ripple = _rippleAnim.value;
        final glow = _glowAnim.value;
        final leg = widget.isMoving ? _walkAnim.value : 0.0;

        return SizedBox(
          width: 88, height: 88,
          child: Stack(alignment: Alignment.center, children: [

            // Outer expanding ripple ring
            Opacity(
              opacity: ((1.0 - ripple) * 0.65).clamp(0.0, 1.0),
              child: Container(
                width: 50 + ripple * 36,
                height: 50 + ripple * 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: const Color(0xFF4FC3F7),
                    width: (2.5 * (1.0 - ripple)).clamp(0.3, 2.5),
                  ),
                ),
              ),
            ),

            // Second staggered ripple ring
            Opacity(
              opacity: (((1.0 - ((ripple + 0.5) % 1.0))) * 0.45).clamp(0.0, 1.0),
              child: Container(
                width: 50 + ((ripple + 0.5) % 1.0) * 36,
                height: 50 + ((ripple + 0.5) % 1.0) * 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: const Color(0xFF4FC3F7),
                    width: (2.0 * (1.0 - ((ripple + 0.5) % 1.0))).clamp(0.3, 2.0),
                  ),
                ),
              ),
            ),

            // Blue accuracy disc
            Container(
              width: 44, height: 44,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.blue.withOpacity(0.15),
                border: Border.all(color: Colors.blue.shade300.withOpacity(0.4), width: 1.5),
                boxShadow: [
                  BoxShadow(
                    color: Colors.blue.withOpacity(0.30 * glow),
                    blurRadius: 14, spreadRadius: 3,
                  ),
                  BoxShadow(
                    color: Colors.lightBlueAccent.withOpacity(0.18 * glow),
                    blurRadius: 24, spreadRadius: 6,
                  ),
                ],
              ),
            ),

            // Direction cone + animated man (both rotate with heading)
            Transform.rotate(
              angle: headingRad,
              child: SizedBox(
                width: 44, height: 44,
                child: Stack(alignment: Alignment.center, children: [
                  // Direction cone above figure
                  CustomPaint(
                    size: const Size(44, 44),
                    painter: _DirectionConePainter(opacity: glow * 0.60),
                  ),
                  // Walking man body
                  CustomPaint(
                    size: const Size(44, 44),
                    painter: _ManPainter(legSwing: leg, glowIntensity: glow),
                  ),
                ]),
              ),
            ),
          ]),
        );
      },
    );
  }
}

// ── Animated man body ────────────────────────────────────────────────────
class _ManPainter extends CustomPainter {
  final double legSwing;
  final double glowIntensity;
  const _ManPainter({required this.legSwing, required this.glowIntensity});

  @override
  void paint(Canvas canvas, Size s) {
    final cx = s.width / 2;
    final cy = s.height / 2 + 2; // slightly below center so head is visible
    final sc = s.width / 44.0;

    // Drop shadow
    canvas.drawCircle(Offset(cx, cy + 13 * sc), 5 * sc, Paint()
      ..color = Colors.black.withOpacity(0.28)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4));

    // Head glow
    canvas.drawCircle(Offset(cx, cy - 11 * sc), 6.5 * sc, Paint()
      ..color = Colors.lightBlueAccent.withOpacity(0.28 * glowIntensity)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5));

    // Head
    final headPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.3, -0.5),
        colors: [Colors.blue.shade200, Colors.blue.shade700],
      ).createShader(Rect.fromCircle(center: Offset(cx, cy - 11 * sc), radius: 5.5 * sc));
    canvas.drawCircle(Offset(cx, cy - 11 * sc), 5.0 * sc, headPaint);
    canvas.drawCircle(Offset(cx, cy - 11 * sc), 5.0 * sc, Paint()
      ..color = Colors.white.withOpacity(0.4)
      ..style = PaintingStyle.stroke..strokeWidth = 0.8 * sc);

    final bodyStroke = Paint()
      ..strokeWidth = 2.8 * sc..strokeCap = StrokeCap.round..style = PaintingStyle.stroke
      ..shader = LinearGradient(
        begin: Alignment.topCenter, end: Alignment.bottomCenter,
        colors: [Colors.blue.shade300, Colors.blue.shade700],
      ).createShader(Rect.fromLTWH(cx - 6 * sc, cy - 5 * sc, 12 * sc, 18 * sc));

    // Torso
    canvas.drawLine(Offset(cx, cy - 5 * sc), Offset(cx, cy + 4 * sc), bodyStroke);

    // Arms (swing opposite to legs)
    canvas.drawLine(Offset(cx, cy - 2 * sc),
        Offset(cx - 6 * sc, cy + 3 * sc + legSwing * 5 * sc), bodyStroke);
    canvas.drawLine(Offset(cx, cy - 2 * sc),
        Offset(cx + 6 * sc, cy + 3 * sc - legSwing * 5 * sc), bodyStroke);

    // Legs
    canvas.drawLine(Offset(cx, cy + 4 * sc),
        Offset(cx - 4.5 * sc, cy + 13 * sc + legSwing * 6 * sc), bodyStroke);
    canvas.drawLine(Offset(cx, cy + 4 * sc),
        Offset(cx + 4.5 * sc, cy + 13 * sc - legSwing * 6 * sc), bodyStroke);
  }

  @override
  bool shouldRepaint(covariant _ManPainter old) =>
      old.legSwing != legSwing || old.glowIntensity != glowIntensity;
}

// ── Direction cone ───────────────────────────────────────────────────────
class _DirectionConePainter extends CustomPainter {
  final double opacity;
  const _DirectionConePainter({required this.opacity});

  @override
  void paint(Canvas canvas, Size s) {
    final cx = s.width / 2, cy = s.height / 2 + 2;
    // Cone pointing upward (north = forward in the rotated frame)
    final path = Path()
      ..moveTo(cx, cy - 20)       // tip
      ..lineTo(cx - 9, cy - 7)   // bottom-left
      ..lineTo(cx + 9, cy - 7)   // bottom-right
      ..close();

    canvas.drawPath(path, Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter, end: Alignment.bottomCenter,
        colors: [
          Colors.lightBlueAccent.withOpacity(opacity),
          Colors.blue.withOpacity(opacity * 0.25),
        ],
      ).createShader(Rect.fromLTWH(cx - 9, cy - 20, 18, 14)));
  }

  @override
  bool shouldRepaint(covariant _DirectionConePainter old) => old.opacity != opacity;
}
