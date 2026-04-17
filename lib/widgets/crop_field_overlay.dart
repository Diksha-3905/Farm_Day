import 'dart:math';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  CROP FIELD OVERLAY  v4  ─  Production-grade animated crop rendering
//
//  KEY DESIGN DECISIONS:
//  1. canvas.clipPath(polygon) is ALWAYS applied first — crops NEVER escape
//  2. Geo-locked plant grid computed once; only LatLng→px projected per frame
//  3. AnimationController drives ALL animation — no setState in render loop
//  4. Each crop family has its own richly-drawn vector plant (not just lines)
//  5. Bitmap path (corn/wheat PNG) for image-backed crops
//  6. Painter's algorithm: back rows drawn first, front rows last (depth)
// ═══════════════════════════════════════════════════════════════════════════

// ─── Global shared wind clock (per crop-family) ───────────────────────────
//
// All CropFieldLayer widgets for the SAME crop family read wind/rustle from
// one shared AnimationController instead of their own private one.
// This guarantees that two mango fields (or two wheat fields, etc.) sway
// in perfect unison — identical animation, not coincidentally similar.

class _FamilyClock {
  final AnimationController wind;
  final AnimationController rustle;
  int _refs = 0;

  _FamilyClock({required this.wind, required this.rustle});
}

final Map<CropFamily, _FamilyClock> _familyClocks = {};

_FamilyClock _acquireFamilyClock(
    CropFamily family, TickerProvider vsync, Duration windDuration) {
  var clock = _familyClocks[family];
  if (clock == null) {
    clock = _FamilyClock(
      wind: AnimationController(vsync: vsync, duration: windDuration)
        ..repeat(),
      rustle: AnimationController(
              vsync: vsync, duration: const Duration(milliseconds: 900))
          ..repeat(reverse: true),
    );
    _familyClocks[family] = clock;
  }
  clock._refs++;
  return clock;
}

void _releaseFamilyClock(CropFamily family) {
  final clock = _familyClocks[family];
  if (clock == null) return;
  clock._refs--;
  if (clock._refs <= 0) {
    clock.wind.dispose();
    clock.rustle.dispose();
    _familyClocks.remove(family);
  }
}

// ─── Crop family classification ───────────────────────────────────────────

enum CropFamily {
  wheat,      // wheat, barley, oat, rye, millet — dense golden stalks
  rice,       // paddy / rice — shorter, clustered stalks with water feel
  corn,       // maize / corn — tall structured plants with ears
  sugarcane,  // very tall thick cane stalks
  cotton,     // bushy with white bolls
  sunflower,  // tall with large heads
  mustard,    // medium yellow-flower stalks
  legume,     // beans, peas, chickpea, soybean — bushy low plants
  veggie,     // tomato, capsicum, brinjal — row crops
  tuber,      // potato, onion, carrot — ground-level foliage
  tree,       // mango, orange, coconut, banana — tall canopy
  herb,       // coriander, mint, turmeric — dense low green
  grass,      // generic / pasture
  grape,      // vineyard — long diagonal rows, trellis vines
  cabbage,    // cabbage, cauliflower — large round heads in grid rows
  marigold,   // marigold — tall stems, dense orange ruffled flower heads
  sesame,     // sesame/til — dense upright stalks like tall natural grass, small bell flowers
}

CropFamily _classify(String cropType, [String? fieldName]) {
  final s = '${cropType.toLowerCase()} ${(fieldName ?? '').toLowerCase()}';

  if (s.contains('wheat') || s.contains('gehu') || s.contains('barley') ||
      s.contains('oat')   || s.contains('rye')  || s.contains('millet') ||
      s.contains('bajra') || s.contains('jowar') || s.contains('sorghum'))
    return CropFamily.wheat;

  if (s.contains('rice') || s.contains('paddy') || s.contains('dhan'))
    return CropFamily.rice;

  if (s.contains('maize') || s.contains('corn') || s.contains('makka') ||
      s.contains('bhutta') || s.contains('maka'))
    return CropFamily.corn;

  if (s.contains('sugarcane') || s.contains('ganna'))
    return CropFamily.sugarcane;

  if (s.contains('cotton') || s.contains('kapas'))
    return CropFamily.cotton;

  if (s.contains('sunflower'))
    return CropFamily.sunflower;

  if (s.contains('mustard') || s.contains('canola') || s.contains('sarson') ||
      s.contains('rapeseed') || s.contains('safflower'))
    return CropFamily.mustard;

  if (s.contains('bean')     || s.contains('pea')       || s.contains('chickpea') ||
      s.contains('soybean')  || s.contains('lentil')    || s.contains('groundnut') ||
      s.contains('peanut')   || s.contains('dal')       || s.contains('chana') ||
      s.contains('moong')    || s.contains('tur')       || s.contains('urad'))
    return CropFamily.legume;

  // Cabbage must be checked before veggie to prevent fallthrough
  if (s.contains('cabbage')  || s.contains('cauliflower') || s.contains('bandgobhi') ||
      s.contains('gobhi')    || s.contains('patta')       || s.contains('kale') ||
      s.contains('broccoli') || s.contains('brussels'))
    return CropFamily.cabbage;

  if (s.contains('tomato')   || s.contains('capsicum') || s.contains('pepper') ||
      s.contains('chilli')   || s.contains('brinjal')  || s.contains('eggplant') ||
      s.contains('spinach')  || s.contains('palak'))
    return CropFamily.veggie;

  if (s.contains('potato')   || s.contains('onion')  || s.contains('carrot') ||
      s.contains('radish')   || s.contains('beet')   || s.contains('turnip') ||
      s.contains('garlic')   || s.contains('ginger') || s.contains('yam')    ||
      s.contains('tapioca'))
    return CropFamily.tuber;

  if (s.contains('grape') || s.contains('grapes') || s.contains('vineyard') ||
      s.contains('vine')  || s.contains('angur')  || s.contains('draksha'))
    return CropFamily.grape;

  if (s.contains('mango')    || s.contains('orange')  || s.contains('lemon') ||
      s.contains('banana')   || s.contains('coconut') || s.contains('papaya') ||
      s.contains('guava')    || s.contains('pomegranate') || s.contains('apple') ||
      s.contains('grape')    || s.contains('anjeer')  || s.contains('amrud') ||
      s.contains('horticulture') || s.contains('orchard') || s.contains('fruit'))
    return CropFamily.tree;

  if (s.contains('marigold') || s.contains('genda')   || s.contains('zendu') ||
      s.contains('tagetes')  || s.contains('calendula'))
    return CropFamily.marigold;

  if (s.contains('sesame')  || s.contains('til')     || s.contains('teel') ||
      s.contains('gingelly') || s.contains('sesamum') || s.contains('sim sim'))
    return CropFamily.sesame;

  if (s.contains('mint')     || s.contains('basil')     || s.contains('coriander') ||
      s.contains('turmeric') || s.contains('fennel')    || s.contains('fenugreek') ||
      s.contains('methi')    || s.contains('dhaniya')   || s.contains('jeera') ||
      s.contains('herb'))
    return CropFamily.herb;

  return CropFamily.grass;
}

// ─── Image cache (singleton) ──────────────────────────────────────────────

class _ImgCache {
  static final Map<String, ui.Image?> _done = {};
  static final Map<String, Future<ui.Image?>> _loading = {};

  static Future<ui.Image?> get(String path) {
    if (_done.containsKey(path)) return Future.value(_done[path]);
    return _loading.putIfAbsent(path, () async {
      try {
        final d = await rootBundle.load(path);
        final c = await ui.instantiateImageCodec(d.buffer.asUint8List());
        final f = await c.getNextFrame();
        _done[path] = f.image;
      } catch (_) { _done[path] = null; }
      _loading.remove(path);
      return _done[path];
    });
  }
}

// ─── Plant instance (geo-locked, computed once) ───────────────────────────

class _Plant {
  final LatLng ll;
  final double rot;        // static tilt radians
  final double scale;      // 0.8–1.2
  final double phase;      // wind phase offset 0–2π
  final double rowFrac;    // 0=back, 1=front
  final double opacity;    // 0.8–1.0
  final int    variant;    // per-plant variety (0,1,2) for slight variation

  const _Plant({
    required this.ll, required this.rot, required this.scale,
    required this.phase, required this.rowFrac,
    required this.opacity, required this.variant,
  });
}

// ─── Widget ───────────────────────────────────────────────────────────────

class CropFieldLayer extends StatefulWidget {
  final List<LatLng> polygon;
  final String cropType;
  final String? fieldName;
  final double windSpeedMs;
  final double windDeg;
  /// When true, soil/background fill is skipped so the heatmap below
  /// shows through and merges with the crop plant animation on top.
  final bool heatmapActive;
  /// Optional asset path for a custom image to tile across the entire polygon
  /// (e.g. 'assets/images/maize_field.png').  When set, the image is stamped
  /// at every plant grid position, clipped strictly to the polygon boundary.
  final String? imagePath;

  const CropFieldLayer({
    super.key,
    required this.polygon,
    required this.cropType,
    this.fieldName,
    this.windSpeedMs = 3.0,
    this.windDeg = 270.0,
    this.heatmapActive = false,
    this.imagePath,
  });

  @override
  State<CropFieldLayer> createState() => _CropFieldLayerState();
}

class _CropFieldLayerState extends State<CropFieldLayer>
    with TickerProviderStateMixin {

  // Shared clock — all fields of the same crop family share one
  // AnimationController so their wind sway is perfectly in sync.
  _FamilyClock? _clock;

  CropFamily _family = CropFamily.grass;
  List<_Plant> _plants = [];
  ui.Image? _bitmapImg;
  bool _usesBitmap = false;
  ui.Image? _customImg;   // loaded when widget.imagePath != null

  // The painter is kept as a field so we can push new values to it
  // without rebuilding the widget tree — only the CustomPaint repaints.
  _FieldPainter? _painter;

  AnimationController get _windCtrl   => _clock!.wind;
  AnimationController get _rustleCtrl => _clock!.rustle;

  @override
  void initState() {
    super.initState();
    _rebuild(); // _rebuild acquires the shared clock for the resolved family
  }

  void _acquireClock(CropFamily family) {
    // Detach from old clock if the crop family changed
    if (_clock != null) {
      _windCtrl.removeListener(_onAnim);
      _rustleCtrl.removeListener(_onAnim);
      _releaseFamilyClock(_family);
      _clock = null;
    }
    final windDuration = Duration(
        milliseconds:
            (3500 - widget.windSpeedMs * 120).round().clamp(1800, 7000));
    _clock = _acquireFamilyClock(family, this, windDuration);
    _windCtrl.addListener(_onAnim);
    _rustleCtrl.addListener(_onAnim);
  }

  void _onAnim() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(CropFieldLayer old) {
    super.didUpdateWidget(old);
    if (old.cropType != widget.cropType ||
        old.fieldName != widget.fieldName ||
        !_polyEq(old.polygon, widget.polygon)) {
      _rebuild();
    }
  }

  @override
  void dispose() {
    if (_clock != null) {
      _windCtrl.removeListener(_onAnim);
      _rustleCtrl.removeListener(_onAnim);
      _releaseFamilyClock(_family);
      _clock = null;
    }
    super.dispose();
  }

  void _rebuild() {
    _family = _classify(widget.cropType, widget.fieldName);
    _usesBitmap = _family == CropFamily.corn || _family == CropFamily.wheat;
    // Attach to (or switch to) the shared clock for this crop family.
    // All fields of the same family will share one AnimationController,
    // ensuring their wind animation runs in perfect lockstep.
    _acquireClock(_family);

    // Grape uses a pure screen-space vineyard renderer — no geo plant grid needed.
    // We still build a minimal grid so _plants.isNotEmpty passes the build guard.
    if (_family == CropFamily.grape) {
      _plants = _buildGrid(widget.polygon, 2.0, 1.0);
      if (mounted) setState(() {});
      return;
    }

    // Cabbage uses a pure screen-space grid renderer — same pattern as grape.
    if (_family == CropFamily.cabbage) {
      _plants = _buildGrid(widget.polygon, 0.6, 0.6);
      if (mounted) setState(() {});
      return;
    }

    // Marigold uses a pure screen-space row renderer.
    if (_family == CropFamily.marigold) {
      _plants = _buildGrid(widget.polygon, 0.35, 0.30);
      if (mounted) setState(() {});
      return;
    }

    // Sesame uses a pure screen-space dense-grass renderer.
    if (_family == CropFamily.sesame) {
      _plants = _buildGrid(widget.polygon, 0.30, 0.10);
      if (mounted) setState(() {});
      return;
    }

    // If a custom imagePath is provided, use medium maize-like spacing so each
    // plant is clearly visible and not crowded. ~1.2 m row / 1.0 m col.
    final spacing = widget.imagePath != null
        ? (1.20, 1.00) // medium maize spacing — plants visible, not crowded
        : _spacingFor(_family);
    _plants = _buildGrid(widget.polygon, spacing.$1, spacing.$2);

    // Load custom image (takes priority over bitmap crop images)
    if (widget.imagePath != null) {
      _ImgCache.get(widget.imagePath!)
          .then((img) { if (mounted) setState(() => _customImg = img); });
    } else if (_usesBitmap) {
      final path = _family == CropFamily.corn
          ? 'assets/crops/corn.png'
          : 'assets/crops/wheat.png';
      _ImgCache.get(path)
          .then((img) { if (mounted) setState(() => _bitmapImg = img); });
    }
    if (mounted) setState(() {});
  }

  static (double rowM, double colM) _spacingFor(CropFamily f) {
    switch (f) {
      case CropFamily.wheat:     return (0.20, 0.18);
      case CropFamily.rice:      return (0.22, 0.20);
      case CropFamily.corn:      return (1.20, 1.00);
      case CropFamily.sugarcane: return (1.20, 0.60);
      case CropFamily.cotton:    return (1.00, 0.90);
      case CropFamily.sunflower: return (0.70, 0.60);
      case CropFamily.mustard:   return (0.28, 0.25);
      case CropFamily.legume:    return (0.40, 0.35);
      case CropFamily.veggie:    return (0.50, 0.45);
      case CropFamily.tuber:     return (0.30, 0.28);
      case CropFamily.tree:      return (4.00, 4.00);
      case CropFamily.herb:      return (0.18, 0.16);
      case CropFamily.grass:     return (0.14, 0.12);
      case CropFamily.grape:     return (2.00, 1.00); // wide rows, tight in-row
      case CropFamily.cabbage:   return (0.60, 0.60); // medium grid — heads need room
      case CropFamily.marigold:  return (0.35, 0.30); // medium-dense rows
      case CropFamily.sesame:    return (0.30, 0.10); // dense in-row, moderate row gap
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.polygon.length < 3 || _plants.isEmpty) {
      return const SizedBox.shrink();
    }
    // Wait for custom image to load before painting
    if (widget.imagePath != null && _customImg == null) {
      return const SizedBox.shrink();
    }
    if (_usesBitmap && widget.imagePath == null && _bitmapImg == null &&
        _family != CropFamily.grape   && _family != CropFamily.cabbage &&
        _family != CropFamily.marigold && _family != CropFamily.sesame) {
      return const SizedBox.shrink();
    }

    // ── CRITICAL: read MapCamera here at build() level ───────────────────
    // This context IS registered as an InheritedWidget dependent of the map,
    // so Flutter calls build() on EVERY camera change (pan, pinch, fling,
    // rotation). All pixel projection happens here — never inside a builder
    // callback — so positions are always frame-accurate.
    final cam = MapCamera.of(context);

    // Project all geo-coordinates to current screen pixels
    final polyPx = _projectPoly(widget.polygon, cam);
    final mpp = _mpp(
      widget.polygon.map((e) => e.latitude).reduce((a, b) => a + b) /
          widget.polygon.length,
      cam.zoom,
    );
    final px = _plants.map((p) {
      final sp = cam.latLngToScreenPoint(p.ll);
      return _PxPlant(Offset(sp.x.toDouble(), sp.y.toDouble()), p);
    }).toList(growable: false);

    // ── NO MobileLayerTransformer ────────────────────────────────────────
    // MobileLayerTransformer applies an additional Transform (translation +
    // scale) that is computed SEPARATELY from latLngToScreenPoint(). During
    // a pinch gesture the two transforms diverge for several frames, which
    // is exactly what causes the "floating" artefact. By omitting it and
    // painting directly in screen space (which latLngToScreenPoint already
    // returns) the overlay is always pixel-perfect.
    //
    // We use a plain IgnorePointer → ClipPath → CustomPaint stack.
    // The ClipPath is the hard polygon boundary — nothing can ever paint
    // outside it regardless of sway animation values.
    return IgnorePointer(
      child: ClipPath(
        clipper: _PolygonClipper(polyPx),
        child: CustomPaint(
          painter: _FieldPainter(
            family:        _family,
            polygonPx:     polyPx,
            plants:        px,
            wind:          _windCtrl.value,
            rustle:        _rustleCtrl.value,
            windSpeedMs:   widget.windSpeedMs,
            windDeg:       widget.windDeg,
            mpp:           mpp,
            bitmapImg:     _bitmapImg,
            customImg:     _customImg,
            heatmapActive: widget.heatmapActive,
          ),
          size: Size.infinite,
        ),
      ),
    );
  }
}

// ─── Screen-projected plant (per frame) ───────────────────────────────────

class _PxPlant {
  final Offset px;
  final _Plant p;
  const _PxPlant(this.px, this.p);
}

// ─── Marigold plant position (for painter's-algorithm sort) ──────────────

class _MarigoldPos {
  final Offset pos;
  final double scale;
  final double bloom; // 0=bud, 1=fully open
  const _MarigoldPos(this.pos, this.scale, this.bloom);
}

// ─── Polygon clipper (widget-level outer fence) ────────────────────────────
//
// Used as the clipper for the ClipPath widget that wraps the CustomPaint.
// By providing the already-projected screen-space polygon vertices we get
// a zero-overhead GPU-level scissor that matches the canvas.clipPath used
// inside the painter — double-fencing crops inside the field boundary.

// latlong2 exports its own `Path` type which shadows dart:ui's Path,
// so we must use the `ui.` prefix everywhere we mean the canvas Path.
class _PolygonClipper extends CustomClipper<ui.Path> {
  final List<Offset> polyPx;

  _PolygonClipper(this.polyPx);

  @override
  ui.Path getClip(Size size) {
    if (polyPx.isEmpty) return ui.Path();
    final path = ui.Path()..moveTo(polyPx.first.dx, polyPx.first.dy);
    for (var i = 1; i < polyPx.length; i++) {
      path.lineTo(polyPx[i].dx, polyPx[i].dy);
    }
    return path..close();
  }

  @override
  bool shouldReclip(_PolygonClipper old) {
    if (old.polyPx.length != polyPx.length) return true;
    for (var i = 0; i < polyPx.length; i++) {
      if (old.polyPx[i] != polyPx[i]) return true;
    }
    return false;
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  FIELD PAINTER — single CustomPainter that handles ALL crop families
// ═══════════════════════════════════════════════════════════════════════════

class _FieldPainter extends CustomPainter {
  final CropFamily family;
  final List<Offset> polygonPx;
  final List<_PxPlant> plants;
  final double wind;          // 0→1 main sway cycle
  final double rustle;        // 0→1 micro-rustle cycle
  final double windSpeedMs;
  final double windDeg;
  final double mpp;           // metres per pixel (for sizing)
  final ui.Image? bitmapImg;
  final ui.Image? customImg;  // tiled image (takes priority over bitmapImg)
  /// When true, skip all soil/background fill so heatmap shows through.
  final bool heatmapActive;

  // Pre-computed wind direction vector
  late final double _leanSign;
  late final double _speedN;
  late final Rect   _srcRect;

  _FieldPainter({
    required this.family,
    required this.polygonPx,
    required this.plants,
    required this.wind,
    required this.rustle,
    required this.windSpeedMs,
    required this.windDeg,
    required this.mpp,
    required this.bitmapImg,
    this.customImg,
    this.heatmapActive = false,
  }) {
    final rad = (windDeg + 180.0) * pi / 180.0;
    _leanSign = sin(rad) >= 0 ? 1.0 : -1.0;
    _speedN   = (windSpeedMs / 12.0).clamp(0.0, 1.0);
    final activeImg = customImg ?? bitmapImg;
    if (activeImg != null) {
      _srcRect = Rect.fromLTWH(
          0, 0, activeImg.width.toDouble(), activeImg.height.toDouble());
    } else {
      _srcRect = Rect.zero;
    }
  }

  // Clip path built once per paint call
  ui.Path _clipPath() {
    final p = ui.Path()
      ..moveTo(polygonPx.first.dx, polygonPx.first.dy);
    for (var i = 1; i < polygonPx.length; i++) {
      p.lineTo(polygonPx[i].dx, polygonPx[i].dy);
    }
    return p..close();
  }

  Rect _polyBounds() {
    var l = polygonPx.first.dx, t = polygonPx.first.dy,
        r = l, b = t;
    for (final v in polygonPx) {
      if (v.dx < l) l = v.dx;
      if (v.dx > r) r = v.dx;
      if (v.dy < t) t = v.dy;
      if (v.dy > b) b = v.dy;
    }
    return Rect.fromLTRB(l, t, r, b);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (polygonPx.length < 3 || plants.isEmpty) return;

    final clip   = _clipPath();
    final bounds = _polyBounds();

    // ── Grape vineyard — fully custom screen-space renderer ─────────────
    if (family == CropFamily.grape) {
      canvas.save();
      canvas.clipPath(clip);
      _drawVineyard(canvas, bounds, size, clip, heatmapActive: heatmapActive);
      canvas.restore();
      // Field border
      canvas.drawPath(clip, Paint()
        ..color = const Color(0xFF76FF03).withOpacity(0.50)
        ..strokeWidth = 1.6
        ..style = PaintingStyle.stroke);
      return;
    }

    // ── Cabbage field — screen-space grid renderer ────────────────────
    if (family == CropFamily.cabbage) {
      canvas.save();
      canvas.clipPath(clip);
      _drawCabbageField(canvas, bounds, size, clip, heatmapActive: heatmapActive);
      canvas.restore();
      canvas.drawPath(clip, Paint()
        ..color = const Color(0xFF76FF03).withOpacity(0.50)
        ..strokeWidth = 1.6
        ..style = PaintingStyle.stroke);
      return;
    }

    // ── Marigold field — geo-locked row renderer ──────────────────────
    if (family == CropFamily.marigold) {
      canvas.save();
      canvas.clipPath(clip);
      _drawMarigoldField(canvas, bounds, size, clip, heatmapActive: heatmapActive);
      canvas.restore();
      canvas.drawPath(clip, Paint()
        ..color = const Color(0xFF76FF03).withOpacity(0.50)
        ..strokeWidth = 1.6
        ..style = PaintingStyle.stroke);
      return;
    }

    // ── Sesame / til field — dense upright grass-like stalks ─────────
    if (family == CropFamily.sesame) {
      canvas.save();
      canvas.clipPath(clip);
      _drawSesameField(canvas, bounds, size, clip, heatmapActive: heatmapActive);
      canvas.restore();
      canvas.drawPath(clip, Paint()
        ..color = const Color(0xFF76FF03).withOpacity(0.50)
        ..strokeWidth = 1.6
        ..style = PaintingStyle.stroke);
      return;
    }

    // ── 1. Soil base — skipped when heatmap is active so the heat-map
    //    tile below shows through and merges with the crop animation.
    if (!heatmapActive) {
      canvas.save();
      canvas.clipPath(clip);
      _drawSoil(canvas, bounds, clip);
      canvas.restore();
    }

    // ── 2. Plants (ALSO clipped — crops NEVER leave polygon) ───────────
    canvas.save();
    canvas.clipPath(clip);

    // Generous expansion: plants near polygon edges must never be culled
    // by the screen-bounds check even if their center is slightly outside.
    final screen = Rect.fromLTWH(-200, -200, size.width + 400, size.height + 400);

    if (customImg != null) {
      _drawImageTile(canvas, screen, customImg!);
    } else if (bitmapImg != null) {
      _drawBitmapPlants(canvas, screen);
    } else {
      _drawVectorPlants(canvas, screen, bounds);
    }

    canvas.restore();

    // ── 3. Field border (drawn OUTSIDE clip so it's always visible) ────
    canvas.drawPath(clip, Paint()
      ..color = const Color(0xFF76FF03).withOpacity(0.50)
      ..strokeWidth = 1.6
      ..style = PaintingStyle.stroke);
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  VINEYARD RENDERER — geo-locked diagonal row system
  //
  //  All sizes derived from mpp so the field stays stable across zooms.
  //  Real-world vine spacing:
  //    Row gap   : ~2.0 m  →  rowGap_px   = 2.0 / mpp
  //    Plant gap : ~1.0 m  →  plantGap_px = 1.0 / mpp
  // ═══════════════════════════════════════════════════════════════════════

  static const double _vineAngleDeg = 28.0;

  void _drawVineyard(Canvas canvas, Rect b, Size size, ui.Path clip, {bool heatmapActive = false}) {
    // ── Geo-locked dimensions ─────────────────────────────────────────
    final rowGap   = (2.0 / mpp).clamp(24.0, 180.0);
    final plantGap = (1.0 / mpp).clamp(12.0, 90.0);
    // ── 1. Soil background — omitted when heatmap active ────────────────
    const Color soilDark  = Color(0xFF5D4037);
    const Color soilLight = Color(0xFFA1887F);

    if (!heatmapActive) {
      canvas.drawPath(clip, Paint()..color = soilDark);
      canvas.drawPath(clip, Paint()
        ..shader = ui.Gradient.linear(
          Offset(b.left, b.top), Offset(b.right, b.bottom),
          [soilDark, soilLight],
        ));
    }

    // ── 2. Pre-compute row geometry ────────────────────────────────────
    final angleRad  = _vineAngleDeg * pi / 180.0;
    final cosA      = cos(angleRad);
    final sinA      = sin(angleRad);

    // Row direction unit vector (along the row)
    final Offset rowDir  = Offset(cosA,  sinA);
    // Perpendicular direction (across rows)
    final Offset perpDir = Offset(-sinA, cosA);

    // Project all 4 corners onto the perpendicular axis to get full sweep range
    final List<Offset> corners = [
      Offset(b.left,  b.top),
      Offset(b.right, b.top),
      Offset(b.left,  b.bottom),
      Offset(b.right, b.bottom),
    ];
    double minPerp = double.infinity, maxPerp = double.negativeInfinity;
    double minAlong = double.infinity, maxAlong = double.negativeInfinity;
    for (final c in corners) {
      final perpProj  = c.dx * perpDir.dx + c.dy * perpDir.dy;
      final alongProj = c.dx * rowDir.dx  + c.dy * rowDir.dy;
      if (perpProj  < minPerp)  minPerp  = perpProj;
      if (perpProj  > maxPerp)  maxPerp  = perpProj;
      if (alongProj < minAlong) minAlong = alongProj;
      if (alongProj > maxAlong) maxAlong = alongProj;
    }
    // Add one rowGap margin on each side so rows fully cover polygon edges
    minPerp  -= rowGap;
    maxPerp  += rowGap;
    // Row line must extend past both ends along the row direction
    final double rowLineStart = minAlong - plantGap * 2;
    final double rowLineEnd   = maxAlong + plantGap * 2;
    final int numRows = ((maxPerp - minPerp) / rowGap).ceil() + 1;

    // ── 3. Row shadow stripes ─────────────────────────────────────────
    final Paint shadowPaint = Paint()
      ..color = const Color(0xFF3E2723).withOpacity(0.28)
      ..strokeWidth = rowGap * 0.35
      ..strokeCap = StrokeCap.butt
      ..style = PaintingStyle.stroke;

    for (var r = 0; r <= numRows; r++) {
      final perpOffset = minPerp + r * rowGap;
      // Convert perpendicular offset back to world-space start point
      final Offset rowStart = Offset(
        perpDir.dx * perpOffset + rowDir.dx * rowLineStart,
        perpDir.dy * perpOffset + rowDir.dy * rowLineStart,
      );
      final Offset rowEnd = Offset(
        perpDir.dx * perpOffset + rowDir.dx * rowLineEnd,
        perpDir.dy * perpOffset + rowDir.dy * rowLineEnd,
      );
      canvas.drawLine(rowStart, rowEnd, shadowPaint);
    }

    // ── 4. Trellis wire + grape plants along each row ──────────────────
    final Paint wirePaint = Paint()
      ..color = const Color(0xFF8D6E63).withOpacity(0.55)
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;

    for (var r = 0; r <= numRows; r++) {
      final perpOffset = minPerp + r * rowGap;
      final Offset rowStart = Offset(
        perpDir.dx * perpOffset + rowDir.dx * rowLineStart,
        perpDir.dy * perpOffset + rowDir.dy * rowLineStart,
      );

      // Row brightness variation
      final rowBrightness = (r % 2 == 0) ? 1.0 : 0.88;

      // Walk along the row, placing vines at equal intervals
      final List<Offset> vines = [];
      var t = rowLineStart;
      while (t <= rowLineEnd) {
        final pos = Offset(
          perpDir.dx * perpOffset + rowDir.dx * t,
          perpDir.dy * perpOffset + rowDir.dy * t,
        );
        // Broad screen-space cull (clipPath handles exact boundary)
        if (pos.dx >= b.left - 80 && pos.dx <= b.right  + 80 &&
            pos.dy >= b.top  - 80 && pos.dy <= b.bottom + 80) {
          vines.add(pos);
        }
        t += plantGap;
      }
      if (vines.isEmpty) continue;

      // Trellis wire
      if (vines.length >= 2) {
        canvas.drawLine(vines.first, vines.last, wirePaint);
      }

      // Vine plants
      for (var vi = 0; vi < vines.length; vi++) {
        final pos = vines[vi];
        final jx = ((vi * 1337 + r.abs() * 97) % 11 - 5.0) * 0.8;
        final jy = ((vi * 983  + r.abs() * 53) % 11 - 5.0) * 0.8;
        _drawGrapeVine(
          canvas, pos + Offset(jx, jy),
          angleRad: angleRad,
          brightness: rowBrightness,
          wind: wind,
          windSpeed: _speedN,
          leanSign: _leanSign,
        );
      }
    }
  }

  // ── Individual grape vine (trunk + wire + leaf clusters) ──────────────
  //
  //  Structure (matches reference image):
  //    • Short brown trunk (8–12 px) rising from soil
  //    • Horizontal training wire (trellis) at trunk top
  //    • 2–3 leaf clusters per vine: bushy, rounded, dark green
  //    • Soft drop-shadow under foliage for depth
  //    • Subtle wind sway on foliage only

  void _drawGrapeVine(
    Canvas canvas,
    Offset pos, {
    required double angleRad,
    required double brightness,
    required double wind,
    required double windSpeed,
    required double leanSign,
  }) {
    // All sizes geo-locked via mpp — vine is ~0.3 m tall in real world
    final trunkH    = (0.12 / mpp).clamp(4.0,  20.0);
    final clusterR  = (0.10 / mpp).clamp(3.0,  16.0);
    final bunchR    = (0.04 / mpp).clamp(1.5,   7.0);

    // Wind sway — very gentle for trellis plants
    final swayX = sin(wind * pi * 2 + pos.dx * 0.05) * leanSign *
                  (1.5 + windSpeed * 2.0);
    // ── Trunk ─────────────────────────────────────────────────────────
    final Offset trunkTop = Offset(pos.dx + swayX * 0.2, pos.dy - trunkH);
    canvas.drawLine(
      pos, trunkTop,
      Paint()
        ..color = const Color(0xFF5D4037).withOpacity(0.9)
        ..strokeWidth = (trunkH * 0.25).clamp(1.0, 3.0)
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke,
    );

    // ── Leaf clusters (3 per vine: left, center, right) ───────────────
    final List<Offset> clusterOffsets = [
      Offset(-clusterR * 1.7 + swayX, -trunkH - clusterR),
      Offset(  0              + swayX, -trunkH - clusterR * 1.4),
      Offset( clusterR * 1.7 + swayX, -trunkH - clusterR),
    ];

    for (var ci = 0; ci < clusterOffsets.length; ci++) {
      final cOff = clusterOffsets[ci];
      final clusterCenter = Offset(pos.dx + cOff.dx, pos.dy + cOff.dy);
      final r = ci == 1 ? clusterR * 1.1 : clusterR;

      // Shadow
      canvas.drawCircle(
        clusterCenter + Offset(r * 0.2, r * 0.3), r,
        Paint()..color = Colors.black.withOpacity(0.18),
      );

      final Color leafColor = Color.lerp(
        const Color(0xFF2E7D32), const Color(0xFF4CAF50),
        brightness * (0.4 + ci * 0.15),
      )!;

      canvas.drawOval(
        Rect.fromCenter(center: clusterCenter, width: r * 2.2, height: r * 1.8),
        Paint()..color = leafColor.withOpacity(0.92 * brightness)..style = PaintingStyle.fill,
      );

      canvas.drawOval(
        Rect.fromCenter(
          center: clusterCenter - Offset(r * 0.25, r * 0.3),
          width: r * 1.1, height: r * 0.8,
        ),
        Paint()..color = const Color(0xFF81C784).withOpacity(0.35 * brightness),
      );
    }

    // ── Grape bunches ─────────────────────────────────────────────────
    final bunchCenter = Offset(pos.dx + swayX * 0.5, pos.dy - trunkH + bunchR);
    canvas.drawCircle(bunchCenter, bunchR,
        Paint()..color = const Color(0xFF6A1B9A).withOpacity(0.70 * brightness));
    canvas.drawCircle(bunchCenter + Offset(-bunchR * 0.7, bunchR * 0.7), bunchR * 0.65,
        Paint()..color = const Color(0xFF7B1FA2).withOpacity(0.55 * brightness));
    canvas.drawCircle(bunchCenter + Offset(bunchR * 0.7, bunchR * 0.9), bunchR * 0.65,
        Paint()..color = const Color(0xFF8E24AA).withOpacity(0.55 * brightness));
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  CABBAGE FIELD RENDERER — geo-locked grid layout
  //
  //  All sizes derived from mpp (metres per pixel) so the field stays
  //  perfectly stable when the user zooms in or out.
  //
  //  Real-world cabbage spacing:
  //    Row gap   : ~0.60 m  →  rowGap_px   = 0.60 / mpp
  //    Plant gap : ~0.55 m  →  plantGap_px = 0.55 / mpp
  //    Head size : ~0.22 m  →  headR_px    = 0.22 / mpp  (clamped 6–40 px)
  // ═══════════════════════════════════════════════════════════════════════

  void _drawCabbageField(Canvas canvas, Rect b, Size size, ui.Path clip, {bool heatmapActive = false}) {
    // ── Geo-locked dimensions (scale with zoom via mpp) ───────────────
    final rowGap   = (0.60 / mpp).clamp(18.0, 120.0);
    final plantGap = (0.55 / mpp).clamp(16.0, 110.0);
    final headR    = (0.22 / mpp).clamp(6.0,  40.0);
    // Jitter capped at 10% of plantGap so alignment is never broken
    final jitterMax = plantGap * 0.10;

    // ── 1. Soil background ────────────────────────────────────────────
    const Color soilDark  = Color(0xFF4E342E);
    const Color soilLight = Color(0xFF8D6E63);

    if (!heatmapActive) {
      canvas.drawPath(clip, Paint()..color = soilDark);
      canvas.drawPath(clip, Paint()
      ..shader = ui.Gradient.linear(
        Offset(b.left, b.top), Offset(b.left, b.bottom),
        [soilDark, soilLight],
      ));
    }

    // ── 2. Furrow shadow stripes — omitted when heatmap active ──────────
    if (!heatmapActive) {
      final furrowPaint = Paint()
        ..color = const Color(0xFF3E2723).withOpacity(0.30)
        ..style  = PaintingStyle.stroke
        ..strokeWidth = rowGap * 0.30
        ..strokeCap   = StrokeCap.butt;
      var fy = b.top;
      while (fy <= b.bottom + rowGap) {
        canvas.drawLine(Offset(b.left, fy), Offset(b.right, fy), furrowPaint);
        fy += rowGap;
      }
    }

    // ── 3. Cabbage heads in strict geo-locked grid ────────────────────
    var row = 0;
    var rowY = b.top; // start at very top of polygon

    while (rowY <= b.bottom + rowGap * 0.5) {
      final colOffset = (row % 2 == 0) ? 0.0 : plantGap * 0.5;
      var colX = b.left + colOffset; // start at left edge

      while (colX <= b.right + plantGap * 0.5) {
        final ci = (colX / plantGap).floor();
        // Deterministic jitter — same value every frame regardless of zoom
        final jx = ((row * 73  + ci * 37) % 11 - 5.0) / 5.0 * jitterMax;
        final jy = ((row * 53  + ci * 61) % 11 - 5.0) / 5.0 * jitterMax;
        final pos = Offset(colX + jx, rowY + jy);

        if (pos.dx > b.left - headR * 2 && pos.dx < b.right  + headR * 2 &&
            pos.dy > b.top  - headR * 2 && pos.dy < b.bottom + headR * 2) {
          // ±12% size variation — stable per plant
          final sizeVar    = 0.92 + ((row * 97 + ci * 43) % 12) / 100.0;
          // Depth scale: front rows slightly larger
          final depthScale = 0.93 + ((rowY - b.top) /
                             b.height.clamp(1.0, double.infinity)) * 0.08;
          // Gentle wind sway
          final sway = sin(wind * pi * 2 + pos.dx * 0.04 + pos.dy * 0.03) *
                       _leanSign * (0.6 + _speedN * 1.0);

          _drawCabbageHead(
            canvas, pos,
            radius: headR * sizeVar * depthScale,
            sway:   sway,
          );
        }
        colX += plantGap;
      }
      row++;
      rowY += rowGap;
    }
  }

  // ── Individual cabbage head ────────────────────────────────────────────
  //
  //  Layer order (back to front):
  //    1. Ground shadow (soft dark ellipse under head)
  //    2. Outer leaves — dark green, spread wide, overlap soil
  //    3. Mid leaves   — medium green, slightly smaller
  //    4. Inner leaves — pale yellow-green, compact dome
  //    5. Heart        — creamy white-yellow tight centre
  //    6. Leaf vein highlights on outer layers
  //    7. Rim light on top (gives volume / 3D feel)

  void _drawCabbageHead(Canvas canvas, Offset pos, {
    required double radius,
    required double sway,
  }) {
    final cx = pos.dx + sway * 0.4;
    final cy = pos.dy;

    // ── 1. Ground shadow ────────────────────────────────────────────────
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(cx + 2, cy + radius * 0.55),
        width:  radius * 2.6,
        height: radius * 0.55,
      ),
      Paint()..color = Colors.black.withOpacity(0.22),
    );

    // ── 2. Outer leaves (3–4 splayed around base) ────────────────────
    const Color leafOuter = Color(0xFF2E7D32);  // dark green
    const Color leafMid   = Color(0xFF43A047);  // medium green
    const Color leafInner = Color(0xFF66BB6A);  // bright green
    const Color leafHeart = Color(0xFFC8E6C9);  // pale green-white
    const Color leafCore  = Color(0xFFF1F8E9);  // creamy white

    // Splayed outer leaves (4 directions)
    final outerPaint = Paint()
      ..color = leafOuter.withOpacity(0.92)
      ..style = PaintingStyle.fill;

    final List<Offset> outerTips = [
      Offset(cx - radius * 1.30 + sway, cy + radius * 0.25),
      Offset(cx + radius * 1.30 + sway, cy + radius * 0.25),
      Offset(cx + sway * 0.5,           cy + radius * 1.20),
      Offset(cx + sway * 0.3,           cy - radius * 0.50),
    ];

    for (final tip in outerTips) {
      final leafPath = ui.Path()
        ..moveTo(cx, cy)
        ..quadraticBezierTo(
          (cx + tip.dx) / 2 + (tip.dy - cy) * 0.15,
          (cy + tip.dy) / 2 - (tip.dx - cx) * 0.15,
          tip.dx, tip.dy,
        )
        ..quadraticBezierTo(
          (cx + tip.dx) / 2 - (tip.dy - cy) * 0.15,
          (cy + tip.dy) / 2 + (tip.dx - cx) * 0.15,
          cx, cy,
        );
      canvas.drawPath(leafPath, outerPaint);
    }

    // ── 3. Mid layer globe ───────────────────────────────────────────
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(cx, cy - radius * 0.08),
        width:  radius * 2.05,
        height: radius * 1.80,
      ),
      Paint()..color = leafMid.withOpacity(0.95),
    );

    // ── 4. Leaf texture on mid layer — curved stripe lines ───────────
    final veinPaint = Paint()
      ..color = leafOuter.withOpacity(0.28)
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    for (var i = -2; i <= 2; i++) {
      final startX = cx + i * radius * 0.35 + sway * 0.2;
      final ctrl1X = cx + i * radius * 0.20 + sway * 0.3;
      final ctrl2X = cx + i * radius * 0.45 + sway * 0.15;
      final veinPath = ui.Path()
        ..moveTo(startX, cy + radius * 0.75)
        ..cubicTo(
          ctrl1X, cy + radius * 0.30,
          ctrl2X, cy - radius * 0.20,
          cx + i * radius * 0.15 + sway * 0.1, cy - radius * 0.70,
        );
      canvas.drawPath(veinPath, veinPaint);
    }

    // ── 5. Inner compact dome ────────────────────────────────────────
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(cx, cy - radius * 0.18),
        width:  radius * 1.35,
        height: radius * 1.15,
      ),
      Paint()..color = leafInner.withOpacity(0.96),
    );

    // ── 6. Heart (pale tight centre) ─────────────────────────────────
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(cx, cy - radius * 0.28),
        width:  radius * 0.82,
        height: radius * 0.68,
      ),
      Paint()..color = leafHeart.withOpacity(0.97),
    );

    // ── 7. Core nub (creamy white tight point) ───────────────────────
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(cx, cy - radius * 0.38),
        width:  radius * 0.38,
        height: radius * 0.30,
      ),
      Paint()..color = leafCore,
    );

    // ── 8. Rim light (top-left highlight — gives 3D sphere look) ────
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(cx - radius * 0.28, cy - radius * 0.52),
        width:  radius * 0.60,
        height: radius * 0.45,
      ),
      Paint()..color = const Color(0xFFE8F5E9).withOpacity(0.45),
    );

    // ── 9. Subtle dark edge shadow (lower rim — depth) ────────────────
    canvas.drawArc(
      Rect.fromCenter(
        center: Offset(cx, cy - radius * 0.08),
        width:  radius * 2.05,
        height: radius * 1.80,
      ),
      0.3,   // start angle (radians)
      2.5,   // sweep angle
      false,
      Paint()
        ..color = leafOuter.withOpacity(0.30)
        ..strokeWidth = 3.5
        ..style = PaintingStyle.stroke,
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  MARIGOLD FIELD RENDERER — geo-locked row-based layout
  //
  //  Based on reference image:
  //    • Tall upright stems with pinnate feathery leaves
  //    • Dense ruffled orange/amber flower heads at the top
  //    • Planted in neat rows — soil visible between rows
  //    • Flowers are large, ball-shaped, richly layered petals
  //    • Warm reddish-brown soil (marigold fields in India)
  //
  //  All sizes scale with mpp for zoom stability:
  //    Row gap   : ~0.35 m  →  rowGap_px  = 0.35 / mpp
  //    Plant gap : ~0.30 m  →  plantGap_px= 0.30 / mpp
  //    Stem height: ~0.40 m →  stemH_px   = 0.40 / mpp  (clamped)
  //    Flower R  : ~0.12 m  →  flowerR_px = 0.12 / mpp  (clamped)
  // ═══════════════════════════════════════════════════════════════════════

  void _drawMarigoldField(Canvas canvas, Rect b, Size size, ui.Path clip, {bool heatmapActive = false}) {
    // ── Geo-locked dimensions ─────────────────────────────────────────
    final rowGap   = (0.35 / mpp).clamp(14.0, 100.0);
    final plantGap = (0.30 / mpp).clamp(12.0,  90.0);
    final stemH    = (0.40 / mpp).clamp(12.0,  90.0);
    final flowerR  = (0.12 / mpp).clamp( 5.0,  32.0);
    final jMax     = plantGap * 0.08; // ±8% micro-jitter

    // ── 1. Soil background — omitted when heatmap is active ─────────────
    if (!heatmapActive) {
      const Color soilDark  = Color(0xFF5D3A1A);
      const Color soilLight = Color(0xFF8B5E3C);
      canvas.drawPath(clip, Paint()..color = soilDark);
      canvas.drawPath(clip, Paint()
        ..shader = ui.Gradient.linear(
          Offset(b.left, b.top), Offset(b.left, b.bottom),
          [soilDark, soilLight],
        ));
    }

    // ── 2. Row furrow shadows ─────────────────────────────────────────
    final furrowPaint = Paint()
      ..color = const Color(0xFF3E200A).withOpacity(0.32)
      ..style = PaintingStyle.stroke
      ..strokeWidth = rowGap * 0.28
      ..strokeCap = StrokeCap.butt;

    var rowY = b.top;
    while (rowY <= b.bottom + rowGap) {
      canvas.drawLine(Offset(b.left, rowY), Offset(b.right, rowY), furrowPaint);
      rowY += rowGap;
    }

    // ── 3. Plant marigolds — back rows first (painter's algorithm) ────
    final List<_MarigoldPos> allPos = [];

    var row = 0;
    rowY = b.top;
    while (rowY <= b.bottom + rowGap * 0.5) {
      final colOffset = (row % 2 == 0) ? 0.0 : plantGap * 0.5;
      var colX = b.left + colOffset;

      while (colX <= b.right + plantGap * 0.5) {
        final ci = (colX / plantGap).floor();
        final jx = ((row * 79 + ci * 41) % 17 - 8.0) / 8.0 * jMax;
        final jy = ((row * 61 + ci * 53) % 17 - 8.0) / 8.0 * jMax;
        final px = colX + jx;
        final py = rowY + jy;

        if (px > b.left - flowerR * 3 && px < b.right  + flowerR * 3 &&
            py > b.top  - flowerR * 3 && py < b.bottom + flowerR * 3) {
          // Size variation ±15%
          final sv = 0.88 + ((row * 89 + ci * 47) % 14) / 93.0;
          // Depth scale — front rows slightly taller
          final ds = 0.92 + ((py - b.top) / b.height.clamp(1.0, double.infinity)) * 0.10;
          // Bloom stage: some plants fully open, some budding (variety)
          final bloom = ((row * 67 + ci * 31) % 5) / 4.0; // 0=bud, 1=full bloom
          allPos.add(_MarigoldPos(Offset(px, py), sv * ds, bloom));
        }
        colX += plantGap;
      }
      row++;
      rowY += rowGap;
    }

    // Back-to-front draw (painter's algorithm — further rows drawn first)
    allPos.sort((a, b_) => a.pos.dy.compareTo(b_.pos.dy));

    for (final mp in allPos) {
      final sway = sin(wind * pi * 2 + mp.pos.dx * 0.04 + mp.pos.dy * 0.03) *
                   _leanSign * (0.8 + _speedN * 2.0);
      _drawMarigoldPlant(
        canvas, mp.pos,
        stemH:   stemH  * mp.scale,
        flowerR: flowerR * mp.scale,
        bloom:   mp.bloom,
        sway:    sway,
      );
    }
  }

  // ── Individual marigold plant ─────────────────────────────────────────
  //
  //  Layers (bottom to top):
  //    1. Ground shadow — soft dark ellipse under stem base
  //    2. Stem — thick green, slight curve with wind sway
  //    3. Pinnate leaves — pairs of small feathery leaflets along stem
  //    4. Flower shadow — dark ellipse under head
  //    5. Outer petal ring — deep amber/orange, wide ruffled ring
  //    6. Mid petal ring — bright orange, slightly raised
  //    7. Inner petals — golden-yellow dense centre dome
  //    8. Flower heart — dark orange-red tight nub
  //    9. Petal texture lines — thin strokes for ruffle depth

  void _drawMarigoldPlant(
    Canvas canvas, Offset pos, {
    required double stemH,
    required double flowerR,
    required double bloom,   // 0=tight bud  1=fully open
    required double sway,
  }) {
    final bx = pos.dx;
    final by = pos.dy;

    // ── 1. Ground shadow ─────────────────────────────────────────────
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(bx + 1.5, by + 1.5),
        width:  flowerR * 1.4,
        height: flowerR * 0.35,
      ),
      Paint()..color = Colors.black.withOpacity(0.20),
    );

    // ── 2. Stem ───────────────────────────────────────────────────────
    // Slight S-curve — base vertical, top bends with wind
    final stemTopX = bx + sway * 0.6;
    final stemTopY = by - stemH;
    final ctrl1X   = bx + sway * 0.2;
    final ctrl1Y   = by - stemH * 0.45;
    final ctrl2X   = bx + sway * 0.5;
    final ctrl2Y   = by - stemH * 0.75;

    final stemPath = ui.Path()
      ..moveTo(bx, by)
      ..cubicTo(ctrl1X, ctrl1Y, ctrl2X, ctrl2Y, stemTopX, stemTopY);

    canvas.drawPath(stemPath, Paint()
      ..color = const Color(0xFF2E7D32).withOpacity(0.95)
      ..strokeWidth = (stemH * 0.09).clamp(1.5, 5.0)
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke);

    // ── 3. Pinnate leaf pairs along stem ─────────────────────────────
    // 2–3 pairs of small compound leaves at 30/60% up the stem
    const leafColor = Color(0xFF388E3C);
    final leafPaint = Paint()
      ..color = leafColor.withOpacity(0.90)
      ..style = PaintingStyle.fill;

    for (var li = 0; li < 3; li++) {
      final t = 0.25 + li * 0.22; // fraction up stem
      final lx = bx + (stemTopX - bx) * t + (ctrl1X - bx) * t * (1 - t) * 2;
      final ly = by + (stemTopY - by) * t - stemH * t * (1 - t) * 0.3;
      final lSize = (stemH * 0.22).clamp(3.0, 14.0);
      final lSway = sway * t * 0.4;

      // Left leaflet
      final leftLeaf = ui.Path()
        ..moveTo(lx, ly)
        ..quadraticBezierTo(
          lx - lSize * 0.8 + lSway * 0.3, ly - lSize * 0.5,
          lx - lSize * 1.3 + lSway, ly - lSize * 0.1,
        )
        ..quadraticBezierTo(
          lx - lSize * 0.5 + lSway * 0.2, ly + lSize * 0.3,
          lx, ly,
        );
      canvas.drawPath(leftLeaf, leafPaint);

      // Right leaflet
      final rightLeaf = ui.Path()
        ..moveTo(lx, ly)
        ..quadraticBezierTo(
          lx + lSize * 0.8 + lSway * 0.3, ly - lSize * 0.5,
          lx + lSize * 1.3 + lSway, ly - lSize * 0.1,
        )
        ..quadraticBezierTo(
          lx + lSize * 0.5 + lSway * 0.2, ly + lSize * 0.3,
          lx, ly,
        );
      canvas.drawPath(rightLeaf, leafPaint);

      // Leaf vein
      canvas.drawLine(
        Offset(lx, ly),
        Offset(lx - lSize * 1.3 + lSway, ly - lSize * 0.1),
        Paint()
          ..color = const Color(0xFF1B5E20).withOpacity(0.40)
          ..strokeWidth = (lSize * 0.10).clamp(0.5, 1.5)
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawLine(
        Offset(lx, ly),
        Offset(lx + lSize * 1.3 + lSway, ly - lSize * 0.1),
        Paint()
          ..color = const Color(0xFF1B5E20).withOpacity(0.40)
          ..strokeWidth = (lSize * 0.10).clamp(0.5, 1.5)
          ..strokeCap = StrokeCap.round,
      );
    }

    // Flower centre position
    final fx = stemTopX;
    final fy = stemTopY;

    // ── 4. Flower shadow ──────────────────────────────────────────────
    final openR = flowerR * (0.55 + bloom * 0.45); // bud=small, open=full
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(fx + openR * 0.3, fy + openR * 0.4),
        width:  openR * 2.4,
        height: openR * 0.6,
      ),
      Paint()..color = Colors.black.withOpacity(0.20),
    );

    // ── 5. Outer petal ring — deep amber ─────────────────────────────
    //    Ruffled outer ring drawn as many overlapping petal shapes
    final int petalCount = (8 + (bloom * 6).round()).clamp(8, 16);
    const Color outerPetal = Color(0xFFE65100);  // deep orange
    const Color midPetal   = Color(0xFFFF8F00);  // bright amber
    const Color innerPetal = Color(0xFFFFCA28);  // golden yellow
    const Color heartColor = Color(0xFFBF360C);  // dark orange-red centre

    // Outer ruffled petals
    for (var pi = 0; pi < petalCount; pi++) {
      final angle = (pi / petalCount) * pi * 2;
      final petalX = fx + cos(angle) * openR * 0.85 + sway * 0.15;
      final petalY = fy + sin(angle) * openR * 0.85 * 0.80;
      final ctrlX  = fx + cos(angle) * openR * 1.45 + sway * 0.20;
      final ctrlY  = fy + sin(angle) * openR * 1.35 * 0.80;

      final petal = ui.Path()
        ..moveTo(fx + sway * 0.05, fy)
        ..quadraticBezierTo(
          ctrlX - sin(angle) * openR * 0.35,
          ctrlY + cos(angle) * openR * 0.25,
          petalX, petalY,
        )
        ..quadraticBezierTo(
          ctrlX + sin(angle) * openR * 0.35,
          ctrlY - cos(angle) * openR * 0.25,
          fx + sway * 0.05, fy,
        );

      canvas.drawPath(petal, Paint()
        ..color = outerPetal.withOpacity(0.88)
        ..style = PaintingStyle.fill);
      // Petal edge highlight
      canvas.drawPath(petal, Paint()
        ..color = const Color(0xFFFF6D00).withOpacity(0.35)
        ..strokeWidth = (openR * 0.08).clamp(0.5, 2.0)
        ..style = PaintingStyle.stroke);
    }

    // ── 6. Mid petal ring — bright orange ─────────────────────────────
    final int midCount = (7 + (bloom * 5).round()).clamp(7, 14);
    final midR = openR * 0.72;
    for (var pi = 0; pi < midCount; pi++) {
      final angle = (pi / midCount) * pi * 2 + pi / midCount * 0.5;
      final petalX = fx + cos(angle) * midR * 0.82 + sway * 0.10;
      final petalY = fy + sin(angle) * midR * 0.82 * 0.80;
      final ctrlX  = fx + cos(angle) * midR * 1.35 + sway * 0.12;
      final ctrlY  = fy + sin(angle) * midR * 1.25 * 0.80;

      final petal = ui.Path()
        ..moveTo(fx + sway * 0.03, fy)
        ..quadraticBezierTo(
          ctrlX - sin(angle) * midR * 0.30,
          ctrlY + cos(angle) * midR * 0.20,
          petalX, petalY,
        )
        ..quadraticBezierTo(
          ctrlX + sin(angle) * midR * 0.30,
          ctrlY - cos(angle) * midR * 0.20,
          fx + sway * 0.03, fy,
        );
      canvas.drawPath(petal, Paint()
        ..color = midPetal.withOpacity(0.92)
        ..style = PaintingStyle.fill);
    }

    // ── 7. Inner petal dome — golden yellow ────────────────────────────
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(fx + sway * 0.05, fy - openR * 0.10),
        width:  openR * 1.10,
        height: openR * 0.95,
      ),
      Paint()..color = innerPetal.withOpacity(0.96),
    );

    // ── 8. Tight centre nub — dark orange-red ─────────────────────────
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(fx + sway * 0.03, fy - openR * 0.14),
        width:  openR * 0.52,
        height: openR * 0.44,
      ),
      Paint()..color = heartColor.withOpacity(0.95),
    );

    // ── 9. Rim highlight — top-left light catch ────────────────────────
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(fx - openR * 0.28 + sway * 0.05, fy - openR * 0.42),
        width:  openR * 0.55,
        height: openR * 0.38,
      ),
      Paint()..color = const Color(0xFFFFE082).withOpacity(0.45),
    );

    // ── 10. Petal texture strokes (ruffle lines) ──────────────────────
    if (openR > 8.0) {
      final texturePaint = Paint()
        ..color = outerPetal.withOpacity(0.30)
        ..strokeWidth = (openR * 0.055).clamp(0.5, 1.5)
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;

      for (var ti = 0; ti < 8; ti++) {
        final a = (ti / 8.0) * pi * 2;
        canvas.drawLine(
          Offset(fx + cos(a) * openR * 0.40 + sway * 0.04,
                 fy + sin(a) * openR * 0.34),
          Offset(fx + cos(a) * openR * 1.05 + sway * 0.12,
                 fy + sin(a) * openR * 0.88),
          texturePaint,
        );
      }
    }
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  SESAME / TIL FIELD RENDERER — dense upright natural-grass look
  //
  //  Sesame (Sesamum indicum) in a real field:
  //    • Grows 0.9–1.8 m tall — tall upright stalks, like dense grass
  //    • Very dense planting — stalks close together in rows
  //    • Narrow lance-shaped opposite leaves at regular nodes
  //    • Small white/pale-purple tubular bell flowers along upper stalk
  //    • From aerial/map view: looks like a dense green grass carpet
  //      with visible row structure and light sandy-brown soil between rows
  //    • Painter's-algorithm rows: front taller, back shorter (perspective)
  //
  //  Geo-locked sizing (all via mpp):
  //    Row gap     : 0.30 m  →  (0.30 / mpp)  clamped 10–80 px
  //    Stalk gap   : 0.10 m  →  (0.10 / mpp)  clamped  4–28 px  (very dense)
  //    Stalk height: 0.90 m  →  (0.90 / mpp)  clamped 18–120 px
  // ═══════════════════════════════════════════════════════════════════════

  void _drawSesameField(Canvas canvas, Rect b, Size size, ui.Path clip, {bool heatmapActive = false}) {
    // ── Geo-locked dimensions ─────────────────────────────────────────
    final rowGap    = (0.30 / mpp).clamp(10.0, 80.0);
    final stalkGap  = (0.10 / mpp).clamp( 4.0, 28.0);
    final stalkH    = (0.90 / mpp).clamp(18.0, 120.0);
    final leafSize  = (stalkH * 0.18).clamp(2.5, 16.0);
    final flowerR   = (stalkH * 0.08).clamp(1.5,  8.0);

    // ── 1. Soil background — dry sandy brown — omitted when heatmap active
    const Color soilDark  = Color(0xFF6D4C2A);
    const Color soilLight = Color(0xFF9C7A52);

    if (!heatmapActive) {
      canvas.drawPath(clip, Paint()..color = soilDark);
      canvas.drawPath(clip, Paint()
        ..shader = ui.Gradient.linear(
          Offset(b.left, b.top), Offset(b.left, b.bottom),
          [soilDark, soilLight],
        ));
    }

    // ── 2. Subtle row furrow lines — full polygon width ───────────────
    final furrowPaint = Paint()
      ..color = const Color(0xFF4A3010).withOpacity(0.22)
      ..style       = PaintingStyle.stroke
      ..strokeWidth = rowGap * 0.20
      ..strokeCap   = StrokeCap.butt;

    // Furrows start from very top of bounding box
    var fy = b.top;
    while (fy <= b.bottom + rowGap) {
      canvas.drawLine(Offset(b.left, fy), Offset(b.right, fy), furrowPaint);
      fy += rowGap;
    }

    // ── 3. Draw rows back→front (painter's algorithm) ─────────────────
    // Rows start at b.top (stalk bases at top edge, canopy above clip boundary)
    // Rows end at b.bottom so the polygon is fully covered to the very bottom.
    final List<double> rowYs = [];
    var rowY = b.top; // ← start at very top, not offset in by half a rowGap
    while (rowY <= b.bottom + rowGap) {
      rowYs.add(rowY);
      rowY += rowGap;
    }

    for (var ri = 0; ri < rowYs.length; ri++) {
      final ry = rowYs[ri];
      // Depth fraction: 0=back(top) → 1=front(bottom)
      final depthFrac = rowYs.isEmpty
          ? 0.5
          : ri / (rowYs.length - 1).clamp(1, 9999);
      // Front rows slightly taller and brighter (perspective depth)
      final heightScale = 0.88 + depthFrac * 0.16;
      final brightnessShift = depthFrac * 0.10;

      // Column stagger alternating rows
      final staggerX = (ri % 2 == 0) ? 0.0 : stalkGap * 0.5;
      var cx = b.left + stalkGap * 0.3 + staggerX;

      while (cx < b.right + stalkGap * 0.5) {
        // Deterministic per-stalk variation
        final si = (cx / stalkGap).floor();
        final hVar = 0.82 + ((ri * 83 + si * 47) % 19) / 95.0;
        final thisH = stalkH * heightScale * hVar;

        // Very subtle jitter (≤6% of stalkGap) — keeps the grass-dense look
        final jx = ((ri * 71 + si * 43) % 13 - 6.0) / 6.0 * stalkGap * 0.06;
        final jy = ((ri * 59 + si * 31) % 13 - 6.0) / 6.0 * stalkGap * 0.04;

        _drawSesameStem(
          canvas,
          base: Offset(cx + jx, ry + jy),
          height: thisH,
          leafSz: leafSize * hVar,
          flowerR: flowerR * hVar,
          wind: wind,
          speedN: _speedN,
          leanSign: _leanSign,
          brightShift: brightnessShift,
          rowIdx: ri,
          colIdx: si,
        );

        cx += stalkGap;
      }
    }
  }

  // ── Individual sesame stalk ───────────────────────────────────────────
  //
  //  Visual anatomy (bottom to top):
  //    1. Stem base root — tiny brown nub
  //    2. Main upright stalk — thin green line with cubic wind sway
  //    3. Opposite leaf pairs at ~35%, 55%, 70% up stalk — lance-shaped
  //    4. Upper stem with flower buds — small tubular bells at nodes
  //    5. Tip — slight droop with a terminal flower/bud
  //
  //  The dense cluster of many stalks side by side creates the
  //  "natural tall grass" look seen from above.

  void _drawSesameStem(
    Canvas canvas, {
    required Offset base,
    required double height,
    required double leafSz,
    required double flowerR,
    required double wind,
    required double speedN,
    required double leanSign,
    required double brightShift,
    required int rowIdx,
    required int colIdx,
  }) {
    // Wind sway — moderate, sesame sways naturally in breeze
    final phase = (rowIdx * 0.37 + colIdx * 0.61) % (pi * 2);
    final swayAmp = height * (0.04 + speedN * 0.06);
    final swayX = sin(wind * pi * 2 + phase) * leanSign * swayAmp;
    // Slight lean variation per stalk (natural field look)
    final leanX = (((rowIdx * 53 + colIdx * 29) % 11) - 5.0) * height * 0.010;

    final tipX = base.dx + swayX + leanX;
    final tipY = base.dy - height;

    // Control points for natural S-curve stalk
    final c1x = base.dx + swayX * 0.20 + leanX * 0.30;
    final c1y = base.dy - height * 0.40;
    final c2x = base.dx + swayX * 0.65 + leanX * 0.70;
    final c2y = base.dy - height * 0.72;

    // ── Stalk color: medium green, slightly darker at base ───────────
    final stalkGreen = Color.lerp(
      const Color(0xFF2E7D32),
      const Color(0xFF558B2F),
      0.3 + brightShift,
    )!;
    final stalkW = (height * 0.045).clamp(0.8, 3.0);

    final stalkPath = ui.Path()
      ..moveTo(base.dx, base.dy)
      ..cubicTo(c1x, c1y, c2x, c2y, tipX, tipY);

    canvas.drawPath(stalkPath, Paint()
      ..color = stalkGreen.withOpacity(0.92)
      ..strokeWidth = stalkW
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke);

    // ── Opposite leaf pairs at 3 nodes ───────────────────────────────
    // Only draw if stalk is tall enough to show detail
    if (height > 14.0 && leafSz > 2.0) {
      final leafPaint = Paint()
        ..color = const Color(0xFF388E3C).withOpacity(0.88 + brightShift * 0.1)
        ..style = PaintingStyle.fill;

      for (var ni = 0; ni < 3; ni++) {
        final t = 0.30 + ni * 0.18;
        // Point on cubic bezier at parameter t
        final mt = 1 - t;
        final nx = mt * mt * mt * base.dx
            + 3 * mt * mt * t * c1x
            + 3 * mt * t * t * c2x
            + t * t * t * tipX;
        final ny = mt * mt * mt * base.dy
            + 3 * mt * mt * t * c1y
            + 3 * mt * t * t * c2y
            + t * t * t * tipY;

        // Tangent direction at t for leaf perpendicular angle
        final dtx = 3 * (mt * mt * (c1x - base.dx)
            + 2 * mt * t * (c2x - c1x)
            + t * t * (tipX - c2x));
        final dty = 3 * (mt * mt * (c1y - base.dy)
            + 2 * mt * t * (c2y - c1y)
            + t * t * (tipY - c2y));
        final len = sqrt(dtx * dtx + dty * dty).clamp(0.001, 9999.0);
        // Perpendicular = (-dty/len, dtx/len)
        final px = -dty / len;
        final py =  dtx / len;

        final lScale = (1.0 - ni * 0.12);
        final lSz = leafSz * lScale;
        final swayInfluence = swayX * t * 0.3;

        // Left leaf — lance shape (pointed tip)
        for (final side in [-1.0, 1.0]) {
          final lbx = nx + side * stalkW * 0.5;
          final lby = ny;
          final ltx = nx + side * px * lSz * 1.4 + swayInfluence;
          final lty = ny + side * py * lSz * 1.4 - lSz * 0.25;

          final leaf = ui.Path()
            ..moveTo(lbx, lby)
            ..quadraticBezierTo(
              lbx + side * px * lSz * 0.8 + swayInfluence * 0.5,
              lby + side * py * lSz * 0.8 - lSz * 0.1,
              ltx, lty,
            )
            ..quadraticBezierTo(
              lbx + side * px * lSz * 0.3 + swayInfluence * 0.2,
              lby + side * py * lSz * 0.3 + lSz * 0.05,
              lbx, lby,
            );
          canvas.drawPath(leaf, leafPaint);

          // Leaf midrib vein
          if (lSz > 4.0) {
            canvas.drawLine(
              Offset(lbx, lby),
              Offset(ltx * 0.85 + lbx * 0.15, lty * 0.85 + lby * 0.15),
              Paint()
                ..color = const Color(0xFF1B5E20).withOpacity(0.35)
                ..strokeWidth = (stalkW * 0.45).clamp(0.4, 1.2)
                ..strokeCap = StrokeCap.round,
            );
          }
        }
      }
    }

    // ── Flower buds / bells along upper stalk ────────────────────────
    // Sesame has white/pale-purple tubular flowers at leaf axils
    if (height > 18.0 && flowerR > 1.5) {
      // 2–3 flowers along upper 30% of stalk
      for (var fi = 0; fi < 3; fi++) {
        final t = 0.68 + fi * 0.10;
        if (t > 1.0) continue;
        final mt2 = 1 - t;
        final fx = mt2 * mt2 * mt2 * base.dx
            + 3 * mt2 * mt2 * t * c1x
            + 3 * mt2 * t * t * c2x
            + t * t * t * tipX;
        final fyC = mt2 * mt2 * mt2 * base.dy
            + 3 * mt2 * mt2 * t * c1y
            + 3 * mt2 * t * t * c2y
            + t * t * t * tipY;

        // Alternate sides — sesame flowers grow in leaf axils both sides
        final side = (fi % 2 == 0) ? -1.0 : 1.0;
        final fOffX = side * flowerR * 1.2 + swayX * t * 0.2;
        final fOffY = -flowerR * 0.5;

        // White tubular bell (outer calyx)
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(fx + fOffX, fyC + fOffY),
            width:  flowerR * 1.6,
            height: flowerR * 2.2,
          ),
          Paint()..color = const Color(0xFFE8EAF6).withOpacity(0.90),
        );
        // Pale purple inner tube
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(fx + fOffX, fyC + fOffY - flowerR * 0.2),
            width:  flowerR * 0.85,
            height: flowerR * 1.10,
          ),
          Paint()..color = const Color(0xFFCE93D8).withOpacity(0.80),
        );
        // Green calyx base
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(fx + fOffX, fyC + fOffY + flowerR * 0.75),
            width:  flowerR * 1.1,
            height: flowerR * 0.65,
          ),
          Paint()..color = const Color(0xFF388E3C).withOpacity(0.85),
        );
      }
    }

    // ── Tip — terminal bud or slight droop ───────────────────────────
    if (height > 12.0) {
      // Tiny terminal bud at very tip
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(tipX, tipY - flowerR * 0.4),
          width:  flowerR * 1.0,
          height: flowerR * 1.5,
        ),
        Paint()..color = const Color(0xFF81C784).withOpacity(0.85),
      );
    }
  }

  // ─── Soil base ────────────────────────────────────────────────────────

  void _drawSoil(Canvas canvas, Rect b, ui.Path clip) {
    // Realistic farmland soil colors — brown palette, NO green overlay
    Color c1, c2;
    switch (family) {
      case CropFamily.rice:
        // Wet paddy field — dark muddy brown
        c1 = const Color(0xFF4A3728); c2 = const Color(0xFF6B4F38); break;
      case CropFamily.wheat:
      case CropFamily.mustard:
        // Dry tilled soil — medium brown
        c1 = const Color(0xFF5D4037); c2 = const Color(0xFF8D6E63); break;
      case CropFamily.tree:
        // Orchard soil — rich dark brown
        c1 = const Color(0xFF4E342E); c2 = const Color(0xFF795548); break;
      case CropFamily.corn:
        // Maize field — warm brown tilled soil
        c1 = const Color(0xFF6D4C41); c2 = const Color(0xFFA1887F); break;
      case CropFamily.grape:
        // Vineyard — classic terracotta-brown soil
        c1 = const Color(0xFF5D4037); c2 = const Color(0xFFA1887F); break;
      case CropFamily.cabbage:
        // Cabbage field — rich moist dark brown
        c1 = const Color(0xFF4E342E); c2 = const Color(0xFF8D6E63); break;
      case CropFamily.marigold:
        // Marigold field — warm reddish-brown soil
        c1 = const Color(0xFF5D3A1A); c2 = const Color(0xFF8B5E3C); break;
      case CropFamily.sesame:
        // Sesame field — dry sandy-brown soil (dryland crop)
        c1 = const Color(0xFF6D4C2A); c2 = const Color(0xFF9C7A52); break;
      default:
        // Universal farmland soil — dark → light brown gradient
        c1 = const Color(0xFF6D4C41); c2 = const Color(0xFFA1887F);
    }
    // Draw solid base first for full opacity, then gradient on top
    canvas.drawPath(clip, Paint()..color = c1);
    canvas.drawPath(clip, Paint()
      ..shader = ui.Gradient.linear(
        Offset(b.left, b.top), Offset(b.left, b.bottom),
        [c1, c2.withOpacity(0.85)],
      ));

    // Subtle soil texture — faint horizontal furrow lines
    final furrowPaint = Paint()
      ..color = const Color(0xFF4E342E).withOpacity(0.18)
      ..strokeWidth = 0.8
      ..style = PaintingStyle.stroke;
    final furrowSpacing = (b.height / 14).clamp(4.0, 18.0);
    for (var y = b.top + furrowSpacing; y < b.bottom; y += furrowSpacing) {
      canvas.drawLine(Offset(b.left, y), Offset(b.right, y), furrowPaint);
    }
  }

  // ─── Bitmap plant rendering (corn / wheat PNG) ────────────────────────

  void _drawBitmapPlants(Canvas canvas, Rect screen) {
    final isCorn  = family == CropFamily.corn;
    // Fixed screen-pixel base size: corn = 32 px, wheat = 22 px
    const double cornBase  = 32.0;
    const double wheatBase = 22.0;
    final baseW   = isCorn ? cornBase : wheatBase;
    final aspect  = bitmapImg!.height / bitmapImg!.width;
    final maxSway = (isCorn ? 5.0 : 9.0) * pi / 180.0;
    final paint   = Paint()
      ..isAntiAlias   = true
      ..filterQuality = FilterQuality.high;

    for (final pp in plants) {
      if (!screen.contains(pp.px)) continue;

      // ±20% variation, clamped to 25–42 px
      final fw = (baseW * pp.p.scale).clamp(25.0, 42.0);
      final fh = fw * aspect;

      final swayAngle = sin(wind * pi * 2 + pp.p.phase) * maxSway *
                        _leanSign * (0.5 + _speedN * 0.5);
      paint.color = Color.fromRGBO(
          255, 255, 255,
          (pp.p.opacity * (0.85 + pp.p.rowFrac * 0.15)).clamp(0.0, 1.0));

      canvas.save();
      canvas.translate(pp.px.dx, pp.px.dy);
      canvas.rotate(pp.p.rot + swayAngle);
      // Anchor at CENTER vertically (not base) so plant fills both above
      // and below the grid point — eliminates the top-edge bare strip.
      canvas.translate(-fw / 2, -fh * 0.6);
      canvas.drawImageRect(bitmapImg!, _srcRect, Rect.fromLTWH(0, 0, fw, fh), paint);
      canvas.restore();
    }
  }

  // ─── Custom image tiling — stamps imagePath asset at every plant point ──
  //
  // Each stamp is rendered at a FIXED screen size of 25–40 px (not geo-scaled)
  // so crops are always clearly visible regardless of zoom level.
  // Natural variation is applied per-plant: ±20% size, random rotation,
  // slight position jitter. Hard-clipped to polygon boundary.

  void _drawImageTile(Canvas canvas, Rect screen, ui.Image img) {
    final srcRect = Rect.fromLTWH(
        0, 0, img.width.toDouble(), img.height.toDouble());
    final aspect  = img.height / img.width;

    // ── Fixed visible size: 30 px wide base, aspect-correct height ──────
    // This guarantees crops are always recognisable (25–40 px range).
    const double baseSize = 30.0;
    final maxSway = 5.0 * pi / 180.0;

    final paint = Paint()
      ..isAntiAlias   = true
      ..filterQuality = FilterQuality.high;

    for (final pp in plants) {
      if (!screen.contains(pp.px)) continue;

      // ±20 % random size variation per plant
      final sizeVariation = 0.80 + pp.p.scale * 0.40; // scale is 0.8–1.2 → gives 0.80–1.28
      final fw = (baseSize * sizeVariation).clamp(22.0, 42.0);
      final fh = fw * aspect;

      // Wind sway
      final swayAngle = sin(wind * pi * 2 + pp.p.phase) * maxSway *
                        _leanSign * (0.5 + _speedN * 0.5);

      // Full opacity — crops must be clearly visible against brown soil
      paint.color = Color.fromRGBO(
          255, 255, 255,
          (pp.p.opacity * (0.88 + pp.p.rowFrac * 0.12)).clamp(0.0, 1.0));

      canvas.save();
      // Small random position jitter (±3 px) removes grid regularity
      final jx = (pp.p.phase - pi) * 1.2; // deterministic, looks random
      final jy = (pp.p.rot * 20).clamp(-3.0, 3.0);
      canvas.translate(pp.px.dx + jx, pp.px.dy + jy);
      canvas.rotate(pp.p.rot + swayAngle);   // gentle tilt + wind
      canvas.translate(-fw / 2, -fh * 0.6);  // anchor at visual center
      canvas.drawImageRect(img, srcRect, Rect.fromLTWH(0, 0, fw, fh), paint);
      canvas.restore();
    }
  }

  // ─── Vector plant rendering (all other families) ─────────────────────

  void _drawVectorPlants(Canvas canvas, Rect screen, Rect bounds) {
    for (final pp in plants) {
      if (!screen.contains(pp.px)) continue;
      _drawOnePlant(canvas, pp);
    }
  }

  void _drawOnePlant(Canvas canvas, _PxPlant pp) {
    final x = pp.px.dx;
    // Shift base downward by half the typical plant height so plants
    // span equally above and below the grid point. This fills the top
    // edge of the polygon without any bare strip.
    final _h = (14.0 + pp.p.variant * 2.5) * pp.p.scale; // approx plant height
    final y = pp.px.dy + _h * 0.55;
    final s = pp.p.scale;
    final sw = sin(wind * pi * 2 + pp.p.phase) * _leanSign;
    final rw = sin(rustle * pi + pp.p.phase * 0.7) * _leanSign;

    switch (family) {
      case CropFamily.wheat:    _wheat(canvas, x, y, s, sw, rw, pp.p); break;
      case CropFamily.rice:     _rice(canvas, x, y, s, sw, rw, pp.p); break;
      case CropFamily.corn:     _cornVector(canvas, x, y, s, sw, pp.p); break;
      case CropFamily.sugarcane:_sugarcane(canvas, x, y, s, sw, pp.p); break;
      case CropFamily.cotton:   _cotton(canvas, x, y, s, sw, rw, pp.p); break;
      case CropFamily.sunflower:_sunflower(canvas, x, y, s, sw, pp.p); break;
      case CropFamily.mustard:  _mustard(canvas, x, y, s, sw, rw, pp.p); break;
      case CropFamily.legume:   _legume(canvas, x, y, s, sw, rw, pp.p); break;
      case CropFamily.veggie:   _veggie(canvas, x, y, s, sw, rw, pp.p); break;
      case CropFamily.tuber:    _tuber(canvas, x, y, s, sw, rw, pp.p); break;
      case CropFamily.tree:     _tree(canvas, x, y, s, sw, rw, pp.p); break;
      case CropFamily.herb:     _herb(canvas, x, y, s, sw, rw, pp.p); break;
      case CropFamily.grass:    _grass(canvas, x, y, s, sw, rw, pp.p); break;
      case CropFamily.grape:    break; // handled by _drawVineyard — never reaches here
      case CropFamily.cabbage:  break; // handled by _drawCabbageField — never reaches here
      case CropFamily.marigold: break; // handled by _drawMarigoldField — never reaches here
      case CropFamily.sesame:   break; // handled by _drawSesameField — never reaches here
    }
  }

  // ── WHEAT — dense golden stalks with ear head ─────────────────────────

  void _wheat(Canvas canvas, double x, double y, double s,
              double sw, double rw, _Plant p) {
    final h = (16.0 + p.variant * 3.0) * s;
    final baseAmp = (0.8 + _speedN * 3.0) * s;
    final sway = sw * baseAmp + rw * 0.5 * s;

    // Stalk color varies from green to golden by rowFrac
    final stalkC = Color.lerp(
        const Color(0xFF5D8A2A), const Color(0xFFC8A23A), p.rowFrac)!;

    // Curved stalk using quadratic bezier
    final path = ui.Path()
      ..moveTo(x, y)
      ..quadraticBezierTo(x + sway * 0.4, y - h * 0.6, x + sway, y - h);
    canvas.drawPath(path, Paint()
      ..color = stalkC.withOpacity(0.90)
      ..strokeWidth = 1.2 * s
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke);

    // Ear: teardrop shape at top
    final earX = x + sway, earY = y - h;
    final earH = 5.0 * s;
    final earPath = ui.Path()
      ..moveTo(earX, earY)
      ..cubicTo(
          earX - 1.5 * s, earY - earH * 0.4,
          earX - 1.5 * s, earY - earH * 0.8,
          earX,          earY - earH)
      ..cubicTo(
          earX + 1.5 * s, earY - earH * 0.8,
          earX + 1.5 * s, earY - earH * 0.4,
          earX, earY);
    canvas.drawPath(earPath, Paint()
      ..color = Color.lerp(const Color(0xFF8FBB3A), const Color(0xFFE8C04A), p.rowFrac)!
          .withOpacity(0.95)
      ..style = PaintingStyle.fill);

    // Awns (bristles) at top of ear — makes wheat look realistic
    if (s > 0.6) {
      for (var i = -2; i <= 2; i++) {
        final awnBase = Offset(earX + i * 0.8 * s, earY - earH * 0.5);
        canvas.drawLine(awnBase,
          Offset(awnBase.dx + sway * 0.15 + i * 0.5 * s, awnBase.dy - 4 * s),
          Paint()
            ..color = const Color(0xFFD4AA3A).withOpacity(0.75)
            ..strokeWidth = 0.7 * s
            ..strokeCap = StrokeCap.round);
      }
    }

    // Side leaf
    if (p.variant != 1) {
      final lfX = x + sway * 0.5, lfY = y - h * 0.45;
      canvas.drawLine(
        Offset(lfX, lfY),
        Offset(lfX + (p.variant == 0 ? 4 : -4) * s + rw, lfY - 2 * s),
        Paint()
          ..color = stalkC.withOpacity(0.70)
          ..strokeWidth = 1.0 * s
          ..strokeCap = StrokeCap.round);
    }
  }

  // ── RICE — shorter, clustered, slightly drooping panicle ──────────────

  void _rice(Canvas canvas, double x, double y, double s,
             double sw, double rw, _Plant p) {
    final h = (13.0 + p.variant * 2.0) * s;
    final sway = sw * (0.6 + _speedN * 2.5) * s;

    final stalkC = Color.lerp(
        const Color(0xFF4A7A22), const Color(0xFFB8A040), p.rowFrac * 0.5)!;

    // Stalk
    final path = ui.Path()
      ..moveTo(x, y)
      ..quadraticBezierTo(x + sway * 0.3, y - h * 0.7, x + sway, y - h);
    canvas.drawPath(path, Paint()
      ..color = stalkC.withOpacity(0.88)
      ..strokeWidth = 1.1 * s
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke);

    // Drooping panicle (rice head droops under grain weight)
    final panBase = Offset(x + sway, y - h);
    final panTip  = Offset(panBase.dx + sway * 0.4 + 2 * s, panBase.dy + 3 * s);
    canvas.drawLine(panBase, panTip, Paint()
      ..color = const Color(0xFFD4B84A).withOpacity(0.90)
      ..strokeWidth = 1.0 * s
      ..strokeCap = StrokeCap.round);

    // Small grain dots along panicle
    for (var i = 0; i < 4; i++) {
      final t = i / 3.0;
      canvas.drawCircle(
        Offset(panBase.dx + (panTip.dx - panBase.dx) * t,
               panBase.dy + (panTip.dy - panBase.dy) * t),
        0.9 * s,
        Paint()..color = const Color(0xFFC8B060).withOpacity(0.85));
    }
  }

  // ── CORN (vector fallback when PNG not loaded) ────────────────────────

  void _cornVector(Canvas canvas, double x, double y, double s,
                   double sw, _Plant p) {
    final h = (36.0 + p.variant * 6.0) * s;
    final sway = sw * (0.5 + _speedN * 2.0) * s;

    // Thick stalk
    final stalkPath = ui.Path()
      ..moveTo(x, y)
      ..cubicTo(x + sway * 0.3, y - h * 0.4,
                x + sway * 0.6, y - h * 0.7,
                x + sway, y - h);
    canvas.drawPath(stalkPath, Paint()
      ..color = const Color(0xFF2E6A14).withOpacity(0.92)
      ..strokeWidth = 3.0 * s
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke);

    // Two large drooping leaves
    for (final side in [-1.0, 1.0]) {
      final lx = x + sway * 0.5, ly = y - h * 0.5;
      canvas.drawLine(
        Offset(lx, ly),
        Offset(lx + side * 10 * s + sway * 0.4, ly + 4 * s),
        Paint()
          ..color = const Color(0xFF3A8820).withOpacity(0.80)
          ..strokeWidth = 2.5 * s
          ..strokeCap = StrokeCap.round);
    }

    // Ear (yellow cob) midway
    if (s > 0.7) {
      final cx = x + sway * 0.7, cy = y - h * 0.6;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(cx + 4 * s, cy), width: 7 * s, height: 12 * s),
          Radius.circular(3 * s),
        ),
        Paint()..color = const Color(0xFFE8C030).withOpacity(0.90));
      // Husk
      canvas.drawLine(
        Offset(cx, cy - 5 * s),
        Offset(cx + 3 * s, cy - 8 * s),
        Paint()..color = const Color(0xFF4A7A1A).withOpacity(0.75)..strokeWidth = 2 * s);
    }

    // Tassel at top
    for (var i = -2; i <= 2; i++) {
      canvas.drawLine(
        Offset(x + sway, y - h),
        Offset(x + sway + i * 2.5 * s, y - h - 6 * s),
        Paint()
          ..color = const Color(0xFFC8A840).withOpacity(0.70)
          ..strokeWidth = 0.8 * s
          ..strokeCap = StrokeCap.round);
    }
  }

  // ── SUGARCANE — very tall, thick, jointed canes ───────────────────────

  void _sugarcane(Canvas canvas, double x, double y, double s,
                  double sw, _Plant p) {
    final h = (48.0 + p.variant * 8.0) * s;
    final sway = sw * (0.3 + _speedN * 1.5) * s;

    // Draw 2–3 canes per instance for density
    for (var c = 0; c < 2 + p.variant; c++) {
      final offX = (c - 1) * 3.0 * s;
      final path = ui.Path()
        ..moveTo(x + offX, y)
        ..cubicTo(x + offX + sway * 0.2, y - h * 0.35,
                  x + offX + sway * 0.5, y - h * 0.65,
                  x + offX + sway, y - h);
      canvas.drawPath(path, Paint()
        ..color = const Color(0xFF3A7A20).withOpacity(0.85)
        ..strokeWidth = (2.5 - c * 0.3) * s
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke);

      // Joints (nodes) along the cane
      for (var j = 1; j <= 3; j++) {
        final t = j / 4.0;
        final jx = x + offX + sway * t;
        final jy = y - h * t;
        canvas.drawCircle(Offset(jx, jy), 1.5 * s,
          Paint()..color = const Color(0xFF5A9A30).withOpacity(0.75));
        // Short leaf at each joint
        canvas.drawLine(Offset(jx, jy),
          Offset(jx + (c.isEven ? 6 : -6) * s, jy - 3 * s),
          Paint()
            ..color = const Color(0xFF4A8820).withOpacity(0.65)
            ..strokeWidth = 1.2 * s
            ..strokeCap = StrokeCap.round);
      }
    }
  }

  // ── COTTON — bushy with white fluffy bolls ────────────────────────────

  void _cotton(Canvas canvas, double x, double y, double s,
               double sw, double rw, _Plant p) {
    final h = (22.0 + p.variant * 4.0) * s;
    final sway = sw * (0.8 + _speedN * 1.5) * s;

    // Main stem
    canvas.drawLine(Offset(x, y), Offset(x + sway * 0.4, y - h),
      Paint()
        ..color = const Color(0xFF4A6A20).withOpacity(0.80)
        ..strokeWidth = 2.2 * s
        ..strokeCap = StrokeCap.round);

    // Bushy branches with leaves
    for (var b = 0; b < 3; b++) {
      final t = 0.3 + b * 0.25;
      final bx = x + sway * t * 0.4, by = y - h * t;
      final side = (b % 2 == 0 ? 1 : -1).toDouble();
      canvas.drawLine(Offset(bx, by),
        Offset(bx + side * 8 * s + rw, by - 4 * s),
        Paint()
          ..color = const Color(0xFF5A8A2A).withOpacity(0.72)
          ..strokeWidth = 1.4 * s..strokeCap = StrokeCap.round);

      // Cotton boll (round fluffy white)
      if (b != 1 || p.variant > 0) {
        final boll = Offset(bx + side * 9 * s + rw, by - 5 * s);
        canvas.drawCircle(boll, 3.5 * s, Paint()
          ..color = Colors.white.withOpacity(0.88)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 1.5 * s));
        canvas.drawCircle(boll, 2.5 * s, Paint()
          ..color = Colors.white.withOpacity(0.95));
      }
    }
  }

  // ── SUNFLOWER — tall with large yellow head ───────────────────────────

  void _sunflower(Canvas canvas, double x, double y, double s,
                  double sw, _Plant p) {
    final h = (38.0 + p.variant * 5.0) * s;
    final sway = sw * (0.4 + _speedN * 1.5) * s;

    // Stem
    final stemPath = ui.Path()
      ..moveTo(x, y)
      ..quadraticBezierTo(x + sway * 0.4, y - h * 0.6, x + sway, y - h);
    canvas.drawPath(stemPath, Paint()
      ..color = const Color(0xFF3A6A18).withOpacity(0.88)
      ..strokeWidth = 2.8 * s
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke);

    // Large stem leaves
    for (final dir in [-1.0, 1.0]) {
      final lx = x + sway * 0.5, ly = y - h * 0.45;
      final leafPath = ui.Path()
        ..moveTo(lx, ly)
        ..quadraticBezierTo(lx + dir * 10 * s, ly - 3 * s, lx + dir * 14 * s, ly + 2 * s)
        ..quadraticBezierTo(lx + dir * 8 * s, ly + 4 * s, lx, ly);
      canvas.drawPath(leafPath, Paint()
        ..color = const Color(0xFF4A8822).withOpacity(0.75)
        ..style = PaintingStyle.fill);
    }

    // Head: dark center disc
    final hx = x + sway, hy = y - h;
    final headR = 7.0 * s;
    canvas.drawCircle(Offset(hx, hy), headR, Paint()
      ..color = const Color(0xFF3A2A10).withOpacity(0.90));
    // Ring of petals
    for (var i = 0; i < 16; i++) {
      final angle = (i / 16) * pi * 2;
      final px = hx + cos(angle) * (headR + 2 * s);
      final py = hy + sin(angle) * (headR + 2 * s);
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(px, py),
          width: 4.5 * s, height: 2.5 * s,
        ),
        Paint()..color = const Color(0xFFFFCC00).withOpacity(0.92),
      );
    }
    // Center detail
    canvas.drawCircle(Offset(hx, hy), headR * 0.65, Paint()
      ..color = const Color(0xFF5A3A18).withOpacity(0.85));
  }

  // ── MUSTARD — medium height, clusters of yellow flowers ───────────────

  void _mustard(Canvas canvas, double x, double y, double s,
                double sw, double rw, _Plant p) {
    final h = (18.0 + p.variant * 3.0) * s;
    final sway = sw * (1.0 + _speedN * 3.0) * s + rw * 0.6 * s;

    // Main stem
    final path = ui.Path()
      ..moveTo(x, y)
      ..quadraticBezierTo(x + sway * 0.4, y - h * 0.6, x + sway, y - h);
    canvas.drawPath(path, Paint()
      ..color = const Color(0xFF4A7A22).withOpacity(0.85)
      ..strokeWidth = 1.4 * s
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke);

    // Cluster of tiny yellow flowers at top
    final topX = x + sway, topY = y - h;
    for (var i = 0; i < 5; i++) {
      final angle = (i / 5) * pi * 2;
      final fx = topX + cos(angle) * 2.5 * s;
      final fy = topY + sin(angle) * 2.5 * s;
      canvas.drawCircle(Offset(fx, fy), 2.0 * s, Paint()
        ..color = const Color(0xFFFFDD00).withOpacity(0.92));
    }
    canvas.drawCircle(Offset(topX, topY), 1.5 * s, Paint()
      ..color = const Color(0xFFFFEE40).withOpacity(0.95));

    // Side branches
    if (p.variant != 0) {
      canvas.drawLine(
        Offset(x + sway * 0.6, y - h * 0.65),
        Offset(x + sway * 0.6 + 5 * s, y - h * 0.65 - 3 * s),
        Paint()
          ..color = const Color(0xFF4A7A22).withOpacity(0.70)
          ..strokeWidth = 0.9 * s..strokeCap = StrokeCap.round);
    }
  }

  // ── LEGUME — bushy, compound leaves, pods visible ─────────────────────

  void _legume(Canvas canvas, double x, double y, double s,
               double sw, double rw, _Plant p) {
    final h = (16.0 + p.variant * 3.0) * s;
    final sway = sw * (0.5 + _speedN * 1.5) * s;

    // Main stem (short, bushy habit)
    canvas.drawLine(Offset(x, y), Offset(x + sway * 0.3, y - h * 0.7),
      Paint()
        ..color = const Color(0xFF3A6A20).withOpacity(0.80)
        ..strokeWidth = 1.8 * s..strokeCap = StrokeCap.round);

    // Compound leaf clusters (3 leaflets each)
    for (var b = 0; b < 2; b++) {
      final bx = x + sway * 0.2, by = y - h * (0.4 + b * 0.3);
      for (var l = 0; l < 3; l++) {
        final angle = (l / 3.0) * pi - pi / 2 + rw * 0.3;
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(bx + cos(angle) * 5 * s, by + sin(angle) * 3 * s),
            width: 6 * s, height: 4 * s,
          ),
          Paint()..color = const Color(0xFF5A9030).withOpacity(0.78));
      }
    }

    // Pods (elongated green)
    if (p.variant > 0) {
      final podX = x + sway * 0.4, podY = y - h * 0.55;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(podX, podY), width: 2.5 * s, height: 8 * s),
          Radius.circular(1.5 * s)),
        Paint()..color = const Color(0xFF4A7A20).withOpacity(0.85));
    }
  }

  // ── VEGGIE — tomato/capsicum/brinjal row crops ────────────────────────

  void _veggie(Canvas canvas, double x, double y, double s,
               double sw, double rw, _Plant p) {
    final h = (18.0 + p.variant * 3.0) * s;
    final sway = sw * (0.5 + _speedN * 1.5) * s;
    final isTomato  = cropName(family) == 'tomato';
    final isCapsicum = p.variant == 2;

    // Stem
    canvas.drawLine(Offset(x, y), Offset(x + sway * 0.3, y - h),
      Paint()
        ..color = const Color(0xFF3A6020).withOpacity(0.82)
        ..strokeWidth = 2.0 * s..strokeCap = StrokeCap.round);

    // Leaf cluster
    for (var l = 0; l < 4; l++) {
      final angle = (l / 4.0) * pi * 2 + rw * 0.2;
      final lx = x + sway * 0.3 + cos(angle) * 7 * s;
      final ly = y - h * 0.5 + sin(angle) * 4 * s;
      canvas.drawOval(
        Rect.fromCenter(center: Offset(lx, ly), width: 8 * s, height: 5 * s),
        Paint()..color = const Color(0xFF4A8020).withOpacity(0.72));
    }

    // Fruit
    final fruitC = isTomato
        ? const Color(0xFFE03020)
        : isCapsicum
            ? const Color(0xFFE05010)
            : const Color(0xFF5020A0);
    canvas.drawCircle(
      Offset(x + sway * 0.3 + 4 * s, y - h * 0.4),
      isTomato ? 4.0 * s : 3.0 * s,
      Paint()..color = fruitC.withOpacity(0.88));
  }

  // ── TUBER — potato/onion/carrot — low leafy rosettes ─────────────────

  void _tuber(Canvas canvas, double x, double y, double s,
              double sw, double rw, _Plant p) {
    final sway = sw * (0.4 + _speedN * 1.2) * s + rw * 0.5 * s;

    // Foliage rosette (leaves spread from ground level)
    final leafCount = 4 + p.variant;
    for (var l = 0; l < leafCount; l++) {
      final angle = (l / leafCount.toDouble()) * pi * 2 + sway * 0.15;
      final lLen = (10.0 + p.variant * 2) * s;
      final leafPath = ui.Path()
        ..moveTo(x, y)
        ..quadraticBezierTo(
          x + cos(angle) * lLen * 0.5 + sway * 0.3,
          y + sin(angle) * lLen * 0.5 - lLen * 0.2,
          x + cos(angle) * lLen + sway,
          y + sin(angle) * lLen * 0.3 - lLen * 0.1,
        );
      canvas.drawPath(leafPath, Paint()
        ..color = const Color(0xFF4A8020).withOpacity(0.78)
        ..strokeWidth = 1.8 * s
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke);
    }

    // Hint of underground bulb at base
    canvas.drawCircle(Offset(x, y + 2 * s), 3.0 * s, Paint()
      ..color = const Color(0xFFB88040).withOpacity(0.40));
  }

  // ── TREE — mango/coconut/banana canopy ───────────────────────────────

  void _tree(Canvas canvas, double x, double y, double s,
             double sw, double rw, _Plant p) {
    final h = (55.0 + p.variant * 10.0) * s;
    final sway = sw * (0.3 + _speedN * 1.2) * s;
    final isCoconut = p.variant == 0;
    final isBanana  = p.variant == 1;

    // Trunk
    final trunkPath = ui.Path()
      ..moveTo(x, y)
      ..quadraticBezierTo(x + sway * 1.5, y - h * 0.45, x + sway, y - h);
    canvas.drawPath(trunkPath, Paint()
      ..color = (isCoconut
          ? const Color(0xFF7A5A30)
          : isBanana
              ? const Color(0xFF6A8820)
              : const Color(0xFF6A4A28)).withOpacity(0.88)
      ..strokeWidth = (isCoconut ? 4.5 : isBanana ? 5.5 : 5.0) * s
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke);

    final topX = x + sway, topY = y - h;

    if (isCoconut) {
      // Coconut palm fronds
      for (var f = 0; f < 7; f++) {
        final ang = (f / 7.0) * pi * 2 - pi / 2 + rw * 0.15;
        final frondPath = ui.Path()
          ..moveTo(topX, topY)
          ..quadraticBezierTo(
            topX + cos(ang) * 14 * s, topY + sin(ang) * 10 * s,
            topX + cos(ang) * 22 * s, topY + sin(ang) * 18 * s,
          );
        canvas.drawPath(frondPath, Paint()
          ..color = const Color(0xFF3A7020).withOpacity(0.80)
          ..strokeWidth = 2.2 * s..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke);
      }
      // Coconuts
      if (s > 0.7) {
        for (var c = 0; c < 3; c++) {
          final ang = (c / 3.0) * pi * 2;
          canvas.drawCircle(
            Offset(topX + cos(ang) * 5 * s, topY + sin(ang) * 4 * s),
            3.0 * s, Paint()..color = const Color(0xFF8A6A30).withOpacity(0.82));
        }
      }
    } else if (isBanana) {
      // Banana large paddle leaves
      for (var l = 0; l < 5; l++) {
        final ang = (l / 5.0) * pi * 2 + rw * 0.1;
        final leafPath = ui.Path()
          ..moveTo(topX, topY)
          ..quadraticBezierTo(
            topX + cos(ang) * 12 * s, topY + sin(ang) * 8 * s - 2 * s,
            topX + cos(ang) * 20 * s, topY + sin(ang) * 14 * s,
          );
        canvas.drawPath(leafPath, Paint()
          ..color = const Color(0xFF4A8C20).withOpacity(0.80)
          ..strokeWidth = 4.0 * s..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke);
      }
    } else {
      // Mango / fruit tree — round canopy
      final canopyR = 18.0 * s;
      // Outer canopy shadow
      canvas.drawCircle(Offset(topX, topY), canopyR + 2 * s, Paint()
        ..color = const Color(0xFF1A4010).withOpacity(0.55)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 4 * s));
      // Main canopy
      canvas.drawCircle(Offset(topX, topY), canopyR, Paint()
        ..color = const Color(0xFF2E6A18).withOpacity(0.88));
      // Highlight patch
      canvas.drawCircle(Offset(topX - 4 * s, topY - 4 * s), canopyR * 0.5, Paint()
        ..color = const Color(0xFF4A8A28).withOpacity(0.65));
      // Fruit
      if (s > 0.7) {
        for (var f = 0; f < 4; f++) {
          final ang = (f / 4.0) * pi * 2 + p.phase;
          canvas.drawCircle(
            Offset(topX + cos(ang) * 10 * s, topY + sin(ang) * 8 * s),
            3.5 * s,
            Paint()..color = const Color(0xFFF0800A).withOpacity(0.85));
        }
      }
    }
  }

  // ── HERB — dense low aromatic plants ─────────────────────────────────

  void _herb(Canvas canvas, double x, double y, double s,
             double sw, double rw, _Plant p) {
    final sway = sw * (0.6 + _speedN * 2.0) * s + rw * 0.7 * s;
    final h = (10.0 + p.variant * 2.0) * s;

    // Multiple thin stems
    for (var i = 0; i < 3; i++) {
      final offX = (i - 1) * 2.5 * s;
      canvas.drawLine(Offset(x + offX, y),
        Offset(x + offX + sway, y - h),
        Paint()
          ..color = const Color(0xFF4A8A30).withOpacity(0.82)
          ..strokeWidth = 1.0 * s..strokeCap = StrokeCap.round);

      // Tiny oval leaves on each stem
      for (var l = 0; l < 3; l++) {
        final ly = y - h * (0.3 + l * 0.3);
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(x + offX + sway * (l / 2.0) * 0.3 + (i.isEven ? 2 : -2) * s, ly),
            width: 4 * s, height: 2.5 * s),
          Paint()..color = const Color(0xFF5AAA40).withOpacity(0.78));
      }
    }
  }

  // ── GRASS — generic pasture / unidentified crop ───────────────────────

  void _grass(Canvas canvas, double x, double y, double s,
              double sw, double rw, _Plant p) {
    final sway = sw * (1.2 + _speedN * 3.5) * s + rw * 0.8 * s;
    final blades = 2 + p.variant;

    for (var b = 0; b < blades; b++) {
      final offX = (b - blades / 2.0) * 2.5 * s;
      final h = (9.0 + b * 1.5 + p.variant) * s;
      final bladePath = ui.Path()
        ..moveTo(x + offX, y)
        ..quadraticBezierTo(
          x + offX + sway * 0.3, y - h * 0.55,
          x + offX + sway, y - h);
      canvas.drawPath(bladePath, Paint()
        ..color = const Color(0xFF48A030).withOpacity(0.78 - p.rowFrac * 0.15)
        ..strokeWidth = (1.1 + b * 0.1) * s
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke);
    }
  }

  static String cropName(CropFamily f) => f.name;

  @override
  bool shouldRepaint(_FieldPainter old) =>
      old.wind != wind || old.rustle != rustle ||
      old.mpp != mpp || old.plants.length != plants.length ||
      old.polygonPx.length != polygonPx.length ||
      (old.polygonPx.isNotEmpty && polygonPx.isNotEmpty &&
       old.polygonPx.first != polygonPx.first) ||
      (old.plants.isNotEmpty && plants.isNotEmpty &&
       old.plants.first.px != plants.first.px);
}

// ─── Plant grid builder ────────────────────────────────────────────────────

List<_Plant> _buildGrid(List<LatLng> poly, double rowM, double colM) {
  if (poly.length < 3) return [];

  var minLat = 90.0, maxLat = -90.0;
  var minLng = 180.0, maxLng = -180.0;
  for (final p in poly) {
    if (p.latitude  < minLat) minLat = p.latitude;
    if (p.latitude  > maxLat) maxLat = p.latitude;
    if (p.longitude < minLng) minLng = p.longitude;
    if (p.longitude > maxLng) maxLng = p.longitude;
  }
  final cLat = (minLat + maxLat) / 2;

  var latStep = rowM / 111320.0;
  var lngStep = colM / (111320.0 * cos(cLat * pi / 180));
  const maxP  = 6000;

  for (var iter = 0; iter < 20; iter++) {
    final est = ((maxLat - minLat) / latStep).ceil() *
                ((maxLng - minLng) / lngStep).ceil();
    if (est <= maxP * 1.4) break;
    latStep *= 1.18;
    lngStep *= 1.18;
  }

  final out = <_Plant>[];
  var row = 0;

  // Start one step before bbox and end one step after — ensures the
  // plant grid reaches the polygon boundary on all sides.
  for (var lat = minLat - latStep; lat <= maxLat + latStep; lat += latStep) {
    final stagger  = (row % 2 == 0) ? 0.0 : lngStep * 0.5;
    // Row-level jitter seeded by row index only — same for every field
    final rowRng   = Random(row * 131071);
    final rowJit   = (rowRng.nextDouble() - 0.5) * lngStep * 0.08;
    final rowFrac  = (lat - minLat) / ((maxLat - minLat).clamp(1e-9, 1.0));

    var col = 0;
    for (var lng = minLng - lngStep + stagger + rowJit;
         lng <= maxLng + lngStep; lng += lngStep) {
      // ── KEY CHANGE ──────────────────────────────────────────────────
      // Seed from (row, col) indices — NOT from absolute lat/lng.
      // This makes the per-plant variation (rotation, scale, phase,
      // variant) identical for any two fields of the same crop type,
      // regardless of where on the map they are located.
      final seed = Object.hash(row, col);
      final rng  = Random(seed);

      final jLat = (rng.nextDouble() - 0.5) * latStep * 0.15;
      final jLng = (rng.nextDouble() - 0.5) * lngStep * 0.15;
      final ll   = LatLng(lat + jLat, lng + jLng);
      // Use the un-jittered grid point for the boundary check so edge
      // plants are never skipped due to jitter pushing them outside.
      final llCheck = LatLng(lat, lng + stagger + rowJit);
      if (!_inPoly(llCheck, poly) && !_inPoly(ll, poly)) continue;

      out.add(_Plant(
        ll:       ll,
        rot:      (rng.nextDouble() - 0.5) * 8 * pi / 180,
        scale:    0.80 + rng.nextDouble() * 0.40,
        phase:    rng.nextDouble() * pi * 2,
        rowFrac:  rowFrac,
        opacity:  0.80 + rng.nextDouble() * 0.20,
        variant:  rng.nextInt(3),
      ));
      if (out.length >= maxP) break;
      col++;
    }
    if (out.length >= maxP) break;
    row++;
  }

  // Back-to-front sort (painter's algorithm)
  out.sort((a, b) => b.ll.latitude.compareTo(a.ll.latitude));
  return out;
}

// ─── Utilities ────────────────────────────────────────────────────────────

List<Offset> _projectPoly(List<LatLng> poly, MapCamera cam) =>
    poly.map((ll) {
      final sp = cam.latLngToScreenPoint(ll);
      return Offset(sp.x.toDouble(), sp.y.toDouble());
    }).toList(growable: false);

double _mpp(double lat, double zoom) =>
    40075016.686 * cos(lat * pi / 180) / (256 * pow(2, zoom));

bool _polyEq(List<LatLng> a, List<LatLng> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].latitude != b[i].latitude || a[i].longitude != b[i].longitude)
      return false;
  }
  return true;
}

bool _inPoly(LatLng p, List<LatLng> poly, {double eps = 5e-6}) {
  // Slightly inflate the test point tolerance so plants whose grid
  // position is exactly on or very near the polygon edge are included.
  final testLat = p.latitude;
  final testLng = p.longitude;
  var j = poly.length - 1;
  var inside = false;
  for (var i = 0; i < poly.length; j = i++) {
    final xi = poly[i].longitude, yi = poly[i].latitude;
    final xj = poly[j].longitude, yj = poly[j].latitude;
    // Check if point is on the edge segment (within eps) → include it
    final minY = yi < yj ? yi : yj;
    final maxY = yi > yj ? yi : yj;
    final minX = xi < xj ? xi : xj;
    final maxX = xi > xj ? xi : xj;
    if (testLat >= minY - eps && testLat <= maxY + eps &&
        testLng >= minX - eps && testLng <= maxX + eps) {
      final dy = yj - yi;
      if (dy.abs() > 1e-12) {
        final edgeX = (xj - xi) * (testLat - yi) / dy + xi;
        if ((testLng - edgeX).abs() < eps) return true;
      }
    }
    final dy = yj - yi;
    if (dy.abs() < 1e-12) continue;
    if (((yi > testLat) != (yj > testLat)) &&
        (testLng < (xj - xi) * (testLat - yi) / dy + xi)) {
      inside = !inside;
    }
  }
  return inside;
}
