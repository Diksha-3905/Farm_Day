import 'dart:convert';
import 'dart:developer' as dev;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'constants/app_constants.dart';
import 'screens/onboarding_screen.dart';
import 'screens/registration_screen.dart';
import 'screens/add_plot_screen.dart';
import 'screens/dashboard_screen.dart';
import 'screens/no_plots_screen.dart';
import 'screens/face_auth_screen.dart';
import 'services/api_service.dart';

// FIX 6: Global locale notifier — changed by ProfilePanel language picker
final ValueNotifier<Locale> appLocale = ValueNotifier(const Locale('en'));

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await dotenv.load(fileName: 'assets/.env', isOptional: true);
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
  ));
  runApp(const CropEyeApp());
}

class CropEyeApp extends StatelessWidget {
  const CropEyeApp({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Locale>(
    valueListenable: appLocale,
    builder: (_, locale, __) => MaterialApp(
      title: 'CropEye',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.theme,
      locale: locale,
      supportedLocales: const [
        Locale('en'),
        Locale('hi'),
        Locale('mr'),
        Locale('kn'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: const AppNavigator(),
    ),
  );
}

enum AppView { onboarding, registration, addPlot, dashboard, noPlots, faceAuth, faceEnroll }

class AppNavigator extends StatefulWidget {
  const AppNavigator({super.key});
  @override
  State<AppNavigator> createState() => _AppNavigatorState();
}

class _AppNavigatorState extends State<AppNavigator> {
  AppView _view    = AppView.onboarding;
  bool _loading    = false;

  List<FieldModel> _fields = [];
  String? _selectedFieldId;
  List<AlertModel> _alerts = [];
  String _userName = 'Farmer';
  String _registeredUsername = '';

  @override
  void initState() {
    super.initState();
    _tryRestoreSession();
  }

  // On cold start: restore session from SharedPreferences.
  // RULES:
  //   - If a token exists → farmer is logged in → never show onboarding.
  //   - Fetch plots from server; if offline → use cached plots.
  //   - Only show onboarding when there is genuinely no saved token.
  Future<void> _tryRestoreSession() async {
    setState(() => _loading = true);

    bool hasToken = false;
    try {
      hasToken = await ApiService.restoreSession();
    } catch (_) {
      // SharedPreferences read failed — treat as no token
    }

    if (!hasToken) {
      // No saved token → fresh install or after explicit logout → show onboarding
      if (mounted) setState(() { _loading = false; _view = AppView.onboarding; });
      return;
    }

    // Token exists — farmer is logged in. Load plots (network or cache).
    try {
      await _fetchAndLoadPlots();
    } catch (_) {
      // _fetchAndLoadPlots already falls back to cache internally;
      // this outer catch is a last-resort safety net.
    }

    if (!mounted) return;
    setState(() {
      _loading = false;
      _view = _fields.isNotEmpty ? AppView.dashboard : AppView.noPlots;
    });
  }

  FieldModel? get _currentField => _selectedFieldId == null
      ? (_fields.isEmpty ? null : _fields.first)
      : _fields.firstWhere((f) => f.id == _selectedFieldId,
          orElse: () => _fields.first);

  // ────────────────────────────────────────────────────────────────
  // Convert one plot from GET /api/farmers/plots/ → FieldModel
  // DB shape: { farmer_id, name, field_id, location: {type:"Point", coordinates:[lng,lat]},
  //             boundary: {type:"Polygon", coordinates:[[[lng,lat],...,[lng,lat]]]} }
  // ────────────────────────────────────────────────────────────────
  // Parse center from GeoJSON Point or legacy flat array.
  // GeoJSON coordinates order is [lng, lat] — we return [lat, lng] for the app.
  static List<double> _parseCenter(dynamic raw) {
    if (raw == null) return [20.5937, 78.9629];

    // ── GeoJSON Point: { "type": "Point", "coordinates": [lng, lat] } ──
    if (raw is Map) {
      final coords = raw['coordinates'];
      if (coords is List && coords.length >= 2) {
        try {
          final lng = (coords[0] as num).toDouble();
          final lat = (coords[1] as num).toDouble();
          return [lat, lng]; // app uses [lat, lng]
        } catch (_) {}
      }
    }

    // ── Legacy flat array [lat, lng] or [lng, lat] ──
    if (raw is List && raw.length >= 2) {
      try {
        return [(raw[0] as num).toDouble(), (raw[1] as num).toDouble()];
      } catch (_) {}
    }

    // ── Stored as JSON string ──
    if (raw is String && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        return _parseCenter(decoded); // recurse with decoded value
      } catch (_) {}
    }

    return [20.5937, 78.9629];
  }

  // Parse polygon from GeoJSON Polygon or legacy nested array.
  // GeoJSON coordinates order is [lng, lat] — we return [[lat, lng], ...] for the app.
  static List<List<double>> _parsePolygon(dynamic raw) {
    if (raw == null) return [];

    // ── GeoJSON Polygon: { "type": "Polygon", "coordinates": [[[lng,lat], ...]] } ──
    if (raw is Map) {
      final coords = raw['coordinates'];
      if (coords is List && coords.isNotEmpty) {
        // GeoJSON Polygon: first ring is the exterior
        final ring = coords[0];
        if (ring is List) {
          final result = <List<double>>[];
          for (final pt in ring) {
            if (pt is List && pt.length >= 2) {
              try {
                final lng = (pt[0] as num).toDouble();
                final lat = (pt[1] as num).toDouble();
                result.add([lat, lng]); // app uses [lat, lng]
              } catch (_) {}
            }
          }
          return result;
        }
      }
    }

    // ── Legacy flat nested array or JSON string ──
    List? pts;
    if (raw is List) {
      pts = raw;
    } else if (raw is String && raw.isNotEmpty) {
      try {
        pts = jsonDecode(raw) as List;
      } catch (_) {
        return [];
      }
    } else {
      return [];
    }

    final result = <List<double>>[];
    for (final pt in pts!) {
      if (pt is List && pt.length >= 2) {
        try {
          result.add([(pt[0] as num).toDouble(), (pt[1] as num).toDouble()]);
        } catch (_) {}
      }
    }
    return result;
  }

  /// Key for `plot_name` on analysis APIs — must match backend row for this farmer.
  /// Prefer explicit `plot_name` / `field_id` over display `name` (e.g. EE uses "11", name may differ).
  static String _analysisPlotNameFromPayload(Map<String, dynamic> p) {
    for (final key in ['plot_name', 'field_id', 'name', 'id']) {
      final v = p[key];
      if (v == null) continue;
      final s = v.toString().trim();
      if (s.isNotEmpty) return s;
    }
    return 'My Plot';
  }

  FieldModel _plotToField(Map<String, dynamic> p) {
    // Support both GeoJSON fields (location/boundary) and legacy (center/polygon)
    final center  = _parseCenter(p['location']  ?? p['center']);
    final polygon = _parsePolygon(p['boundary'] ?? p['polygon']);

    // Use server id — keeps re-fetches idempotent
    final id = p['id']?.toString() ??
        p['field_id']?.toString() ??
        'plot-${DateTime.now().millisecondsSinceEpoch}';

    final displayName = p['name']?.toString().isNotEmpty == true
        ? p['name'].toString()
        : 'My Plot';

    // Crop info may be nested under crop_details or flat
    final cropDetails = p['crop_details'] as Map<String, dynamic>?;
    final cropType    = cropDetails?['crop_type']    ?? p['crop_type']    ?? p['crop']    ?? 'Crop';
    final cropVariety = cropDetails?['crop_variety'] ?? p['crop_variety'] ?? p['variety'];
    final plantDate   = cropDetails?['plantation_date'] ?? p['plantation_date'];
    final irrigType   = cropDetails?['irrigation_type'] ?? p['irrigation_type'];

    // FIX 1: Compute real area from polygon boundary
    final areaMetrics = PlotAreaCalculator.calculate(polygon);
    final computedArea = areaMetrics?.displayLabel;
    final serverArea   = p['area']?.toString();
    final areaLabel    = (serverArea != null && serverArea.isNotEmpty && serverArea != '5.0 Acres')
        ? serverArea
        : (computedArea ?? '0.00 Ac');

    return FieldModel(
      id:             id,
      name:           displayName,
      plotNameForAnalysis: _analysisPlotNameFromPayload(p),
      center:         center,
      polygon:        polygon,
      soilData:       MockData.soilData,
      crop:           cropType.toString(),
      cropVariety:    cropVariety?.toString(),
      plantationDate: plantDate?.toString(),
      irrigationType: irrigType?.toString(),
      area:           areaLabel,
      stage:          p['stage']?.toString() ?? 'Sowing (0%)',
    );
  }

  // ────────────────────────────────────────────────────────────────
  // Fetch plots from server and update _fields
  // Strategy: first try with farmer_id, fallback to no param
  // ────────────────────────────────────────────────────────────────
  Future<void> _fetchAndLoadPlots({String? selectId}) async {
    List<Map<String, dynamic>> plots = [];
    bool fromNetwork = false;

    // 1. Try fetching from server
    try {
      plots = await ApiService.getPlots();
      fromNetwork = true;
    } catch (_) {}

    // 2. If network returned nothing, fall back to local cache
    //    so the farmer sees their fields even when offline.
    if (plots.isEmpty) {
      try {
        plots = await ApiService.loadPlotsCache();
        if (plots.isNotEmpty) {
          dev.log('_fetchAndLoadPlots: using cached ${plots.length} plots (offline)');
        }
      } catch (_) {}
    }

    // 3. If we got fresh data from the server, update the cache
    if (fromNetwork && plots.isNotEmpty) {
      ApiService.savePlotsCache(plots); // fire-and-forget
    }

    if (!mounted) return;
    final loaded = plots.map((p) => _plotToField(p)).toList();
    setState(() {
      _fields = loaded;
      if (loaded.isNotEmpty) {
        if (selectId != null && loaded.any((f) => f.id == selectId)) {
          // Caller wants a specific plot selected (e.g. after adding a new one)
          _selectedFieldId = selectId;
        } else if (_selectedFieldId == null ||
            !loaded.any((f) => f.id == _selectedFieldId)) {
          _selectedFieldId = loaded.first.id;
        }
        // else: keep current selection — user is just browsing
      } else {
        _selectedFieldId = null;
      }
    });
  }

  // ────────────────────────────────────────────────────────────────
  // Login success handler (phone + google both call this)
  // ────────────────────────────────────────────────────────────────
  Future<void> _handleLoginSuccess(Map<String, dynamic> data) async {
    // Log all keys so we can diagnose farmer_id extraction issues
    ApiService.diagnoseLoginResponse();

    // Extract display name from various response shapes
    final user      = data['user']   as Map<String, dynamic>?;
    final farmer    = data['farmer'] as Map<String, dynamic>?;
    final firstName = (farmer?['first_name'] ?? user?['first_name'] ?? data['first_name'] ?? '').toString();
    final lastName  = (farmer?['last_name']  ?? user?['last_name']  ?? data['last_name']  ?? '').toString();
    final fullName  = '$firstName $lastName'.trim();
    if (fullName.isNotEmpty) _userName = fullName;

    setState(() => _loading = true);
    // Restore persisted farmerId (set during registration) so getPlots
    // can filter correctly even if the login response doesn't include it.
    await ApiService.restoreFarmerId();
    await _fetchAndLoadPlots();
    setState(() {
      _loading = false;
      _view = _fields.isNotEmpty ? AppView.dashboard : AppView.noPlots;
      if (_fields.isNotEmpty) _selectedFieldId = _fields.first.id;
    });
  }

  // ────────────────────────────────────────────────────────────────
  // After registration completes
  // ────────────────────────────────────────────────────────────────
  // FIX 1: After registration, always re-fetch from server so the first plot shows
  Future<void> _onRegistered(Map<String, dynamic>? data) async {
    if (data == null) { setState(() => _view = AppView.dashboard); return; }

    // Store farmer_id returned from registration
    final rawId = data['farmer_id'] ?? data['id'];
    if (rawId != null) {
      final id = rawId is int ? rawId : int.tryParse(rawId.toString());
      if (id != null) await ApiService.saveFarmerId(id);
    }

    // Build a username for face enroll from whatever the registration data contains
    final firstName = data['firstName']?.toString().trim() ?? '';
    final lastName  = data['lastName']?.toString().trim()  ?? '';
    final username  = data['username']?.toString().trim()  ??
        data['phone']?.toString().trim()                   ??
        ('$firstName $lastName').trim().replaceAll(' ', '_');

    setState(() => _loading = true);
    // Small delay so the server has time to commit the plot just saved
    await Future.delayed(const Duration(milliseconds: 800));
    await _fetchAndLoadPlots();
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (_fields.isNotEmpty) _selectedFieldId = _fields.last.id;
      // After registration, prompt the farmer to enroll their face
      _registeredUsername = username;
      _view = AppView.faceEnroll;
    });
  }

  // ────────────────────────────────────────────────────────────────
  // After adding a new plot (add_plot_screen)
  // Re-fetch from server so IDs and list are always in sync
  // ────────────────────────────────────────────────────────────────
  Future<void> _onPlotAdded(Map<String, dynamic>? data) async {
    if (data == null) { setState(() => _view = AppView.dashboard); return; }

    // The server ID returned by addPlot — used to select the exact new field.
    final newPlotId = data['plot_id']?.toString();

    setState(() => _loading = true);

    // Pass the new plot's ID into the fetch so selection happens atomically
    // inside setState — no chance of the old field being picked first.
    await _fetchAndLoadPlots(selectId: newPlotId);

    // If the server didn't echo an ID (or it wasn't found in the list),
    // fall back to the last plot which is typically the most recently added.
    setState(() {
      _loading = false;
      if (_fields.isNotEmpty &&
          (newPlotId == null || !_fields.any((f) => f.id == _selectedFieldId))) {
        _selectedFieldId = _fields.last.id;
      }
      _view = AppView.dashboard;
    });
  }

  // ────────────────────────────────────────────────────────────────
  // Build a FieldModel locally from registration form data
  // (used only for registration — subsequent plots re-fetch from API)
  // ────────────────────────────────────────────────────────────────
  void _buildFieldFromFormData(Map<String, dynamic> data) {
    final rawPolygon = data['polygon'];
    List<List<double>> polygon = [];

    if (rawPolygon is List && rawPolygon.isNotEmpty) {
      for (final p in rawPolygon) {
        try {
          // Handle LatLng objects (from map_plot_screen)
          if (p != null && p.runtimeType.toString().contains('LatLng')) {
            polygon.add([
              (p as dynamic).latitude  as double,
              (p as dynamic).longitude as double,
            ]);
          // Handle [lat, lng] double lists (from API responses)
          } else if (p is List && p.length >= 2) {
            polygon.add([(p[0] as num).toDouble(), (p[1] as num).toDouble()]);
          }
        } catch (_) {}
      }
    }

    List<double> center = [20.5937, 78.9629];
    if (polygon.isNotEmpty) {
      center = [
        polygon.map((p) => p[0]).reduce((a, b) => a + b) / polygon.length,
        polygon.map((p) => p[1]).reduce((a, b) => a + b) / polygon.length,
      ];
    }

    // Prefer server-assigned id if registration returned one
    final id = data['plot_id']?.toString() ??
        data['id']?.toString() ??
        'field-${DateTime.now().millisecondsSinceEpoch}';

    final displayName = data['name']?.toString().isNotEmpty == true
        ? data['name'].toString()
        : '${data['cropType'] ?? 'Main'} Plot';
    String? pick(String k) {
      final v = data[k]?.toString().trim();
      return (v != null && v.isNotEmpty) ? v : null;
    }

    final analysisName = pick('plot_name') ??
        pick('plot_id') ??
        pick('field_id') ??
        pick('name') ??
        id;

    final newField = FieldModel(
      id:             id,
      name:           displayName,
      plotNameForAnalysis: analysisName,
      center:         center,
      polygon:        polygon,
      soilData:       MockData.soilData,
      crop:           data['cropType']?.toString() ?? 'Crop',
      cropVariety:    data['cropVariety']?.toString(),
      plantationDate: data['plantationDate']?.toString(),
      irrigationType: data['irrigationType']?.toString(),
      area:           data['area']?.toString() ?? '0.00 Ac',
      stage:          'Sowing (0%)',
    );

    // Re-fetch from server and select the exact new plot by its ID.
    // selectId ensures _fetchAndLoadPlots picks the right field atomically.
    _fetchAndLoadPlots(selectId: id).then((_) {
      if (mounted) {
        setState(() {
          // If the new plot wasn't found in the server list (timing issue),
          // add it locally and select it so the user always sees their plot.
          if (!_fields.any((f) => f.id == id)) {
            _fields = [..._fields, newField];
            _selectedFieldId = id;
          }
          _view = AppView.dashboard;
        });
      }
    }).catchError((_) {
      // Server fetch failed — use local field model
      if (mounted) {
        setState(() {
          _fields = [..._fields, newField];
          _selectedFieldId = id;
          _view = AppView.dashboard;
        });
      }
    });
  }

  Future<void> _deleteField(String id) async {
    if (_fields.length <= 1) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('You must have at least one field.'),
          backgroundColor: AppColors.primary));
      return;
    }

    // Optimistically remove from UI immediately
    final updated = _fields.where((f) => f.id != id).toList();
    setState(() {
      _fields = updated;
      if (_selectedFieldId == id) _selectedFieldId = updated.first.id;
    });

    // Call server to delete from database
    final success = await ApiService.deletePlot(id);
    if (!mounted) return;

    if (success) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Plot deleted successfully.'),
          backgroundColor: AppColors.primary,
          duration: Duration(seconds: 2)));
    } else {
      // Server delete failed — re-fetch to restore accurate state
      await _fetchAndLoadPlots();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Could not delete plot from server. Please try again.'),
            backgroundColor: Colors.red,
            duration: Duration(seconds: 3)));
      }
    }
  }

  void _renameField(String id, String name) => setState(() =>
      _fields = _fields.map((f) => f.id == id ? f.copyWith(name: name) : f).toList());

  void _resolveAlert(String id) => setState(() =>
      _alerts = _alerts.where((a) => a.id != id).toList());

  Future<void> _handleLogout() async {
    await ApiService.logout();
    setState(() {
      _fields          = [];
      _selectedFieldId = null;
      _userName        = 'Farmer';
      _alerts          = [];
      _view            = AppView.onboarding;
    });
  }

  // ────────────────────────────────────────────────────────────────
  // Loading overlay
  // ────────────────────────────────────────────────────────────────
  Widget _buildLoader(String message) => Scaffold(
    backgroundColor: AppColors.background,
    body: Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 80, height: 80,
          decoration: const BoxDecoration(
              color: AppColors.greenLight, shape: BoxShape.circle),
          child: const Icon(Icons.agriculture,
              color: AppColors.primary, size: 40),
        ),
        const SizedBox(height: 28),
        const CircularProgressIndicator(
            color: AppColors.primary, strokeWidth: 3),
        const SizedBox(height: 16),
        Text(message,
            style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: AppColors.textMedium,
                fontSize: 15)),
      ]),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (_loading) return _buildLoader('Loading your fields...');

    switch (_view) {
      // ── Face enroll (optional, after first-time registration) ─────────
      case AppView.faceAuth:
      case AppView.faceEnroll:
        return FaceAuthScreen(
          mode: FaceAuthMode.enroll,
          username: _registeredUsername,
          onSuccess: () => setState(() =>
              _view = _fields.isNotEmpty ? AppView.dashboard : AppView.noPlots),
          onSkip: () => setState(() =>
              _view = _fields.isNotEmpty ? AppView.dashboard : AppView.noPlots),
        );

      case AppView.onboarding:
        return OnboardingScreen(
          onAction: (action) {
            if (action == 'register') {
              setState(() => _view = AppView.registration);
            } else {
              setState(() => _view = AppView.dashboard);
            }
          },
          onLoginSuccess: _handleLoginSuccess,
          // Face ID login: farmer verified → load cached plots → dashboard
          onFaceLogin: () async {
            setState(() => _loading = true);
            await _fetchAndLoadPlots();
            if (mounted) setState(() {
              _loading = false;
              _view = _fields.isNotEmpty ? AppView.dashboard : AppView.noPlots;
            });
          },
        );

      case AppView.registration:
        return RegistrationScreen(
          onComplete: _onRegistered,
          onBack: () => setState(() => _view = AppView.onboarding),
        );

      case AppView.addPlot:
        return AddPlotScreen(
          farmerId: ApiService.farmerId,
          onComplete: _onPlotAdded,
          onBack: () => setState(() =>
              _view = _fields.isEmpty ? AppView.noPlots : AppView.dashboard),
        );

      case AppView.noPlots:
        return NoPlotsScreen(
          onAddPlot: () => setState(() => _view = AppView.addPlot),
          onLogout:  _handleLogout,
        );

      case AppView.dashboard:
        if (_fields.isEmpty) {
          return NoPlotsScreen(
            onAddPlot: () => setState(() => _view = AppView.addPlot),
            onLogout:  _handleLogout,
          );
        }
        return DashboardScreen(
          field:           _currentField!,
          fields:          _fields,
          alerts:          _alerts,
          userName:        _userName,
          onSelectField:   (id) => setState(() => _selectedFieldId = id),
          onDeleteField:   _deleteField,
          onRenameField:   _renameField,
          onAddNewField:   () => setState(() => _view = AppView.addPlot),
          onResolveAlert:  _resolveAlert,
          onLogout:        _handleLogout,
        );
    }
  }
}