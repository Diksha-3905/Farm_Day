import 'dart:convert';
import 'dart:developer' as dev;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_env.dart';

class ApiService {
  static String get baseUrl => AppEnv.apiBaseUrl;

  static const _headers = {
    'Content-Type': 'application/json',
    'Accept':       'application/json',
  };

  static String? accessToken;
  static String? refreshToken;
  static int?    farmerId;
  static Map<String, dynamic> lastAuthResponse = {};

  // ─────────────────────────────────────────────────────────────────
  // Persist / restore farmerId so it survives app restarts
  // (prevents "add plot" screen showing again after login)
  // ─────────────────────────────────────────────────────────────────
  // Farmer's registered district & state — used for market price filtering
  static String? farmDistrict;
  static String? farmState;

  static Future<void> saveFarmerId(int id) async {
    farmerId = id;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('farmer_id', id);
    dev.log('saveFarmerId → $id persisted to prefs');
  }

  static Future<void> saveFarmLocation({required String district, required String state}) async {
    farmDistrict = district.trim();
    farmState    = state.trim();
    final prefs  = await SharedPreferences.getInstance();
    await prefs.setString('farm_district', district.trim());
    await prefs.setString('farm_state',    state.trim());
    dev.log('saveFarmLocation → district=$district state=$state');
  }

  static Future<void> restoreFarmerId() async {
    if (farmerId != null) return; // already set from login response
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getInt('farmer_id');
    if (stored != null && stored > 0) {
      farmerId = stored;
      dev.log('restoreFarmerId → $stored loaded from prefs');
    }
    farmDistrict = prefs.getString('farm_district');
    farmState    = prefs.getString('farm_state');
    dev.log('restoreFarmLocation → district=$farmDistrict state=$farmState');
  }

  static Future<void> clearFarmerId() async {
    farmerId     = null;
    farmDistrict = null;
    farmState    = null;
    final prefs  = await SharedPreferences.getInstance();
    await prefs.remove('farmer_id');
    await prefs.remove('farm_district');
    await prefs.remove('farm_state');
  }

  // ─────────────────────────────────────────────────────────────────
  // FIX 3: Persist auth tokens so farmer stays logged in after restart
  // ─────────────────────────────────────────────────────────────────
  static Future<void> saveTokens() async {
    if (accessToken == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('access_token', accessToken!);
    if (refreshToken != null) await prefs.setString('refresh_token', refreshToken!);
    dev.log('saveTokens: persisted access + refresh tokens');
  }

  /// Returns true if a valid session was restored (farmer can skip login).
  static Future<bool> restoreSession() async {
    final prefs = await SharedPreferences.getInstance();
    final access  = prefs.getString('access_token');
    final refresh = prefs.getString('refresh_token');
    if (access == null || access.isEmpty) return false;
    accessToken  = access;
    refreshToken = refresh;
    await restoreFarmerId();
    dev.log('restoreSession: tokens restored, farmerId=$farmerId');
    return true;
  }

  static Future<void> clearTokens() async {
    accessToken  = null;
    refreshToken = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('access_token');
    await prefs.remove('refresh_token');
  }

  // ─────────────────────────────────────────────────────────────────
  // Plot cache — persists the last-known plot list to SharedPreferences
  // so the app can show the farmer's fields even when offline.
  // ─────────────────────────────────────────────────────────────────
  static const _kPlotsCache = 'plots_cache_json';

  /// Save the raw plot list (list of JSON maps) to local storage.
  static Future<void> savePlotsCache(List<Map<String, dynamic>> plots) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kPlotsCache, jsonEncode(plots));
      dev.log('savePlotsCache: ${plots.length} plots cached');
    } catch (e) {
      dev.log('savePlotsCache error: $e');
    }
  }

  /// Load the cached plot list. Returns [] if nothing cached or parse fails.
  static Future<List<Map<String, dynamic>>> loadPlotsCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kPlotsCache);
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (e) {
      dev.log('loadPlotsCache error: $e');
    }
    return [];
  }

  /// Wipe the plot cache (called on logout so a different farmer starts clean).
  static Future<void> clearPlotsCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kPlotsCache);
      dev.log('clearPlotsCache: cache wiped');
    } catch (e) {
      dev.log('clearPlotsCache error: $e');
    }
  }

  static Map<String, String> get _authHeaders => {
    ..._headers,
    if (accessToken != null) 'Authorization': 'Bearer $accessToken',
  };

  // ─────────────────────────────────────────────────────────────────
  // Centralized HTTP logger — every call goes through here
  // ─────────────────────────────────────────────────────────────────
  static Future<http.Response> _post(String url, Map body,
      {bool auth = false}) async {
    final hdrs = auth ? _authHeaders : _headers;
    dev.log('► POST $url\n  body: ${jsonEncode(body)}');
    final r = await http.post(Uri.parse(url),
        headers: hdrs, body: jsonEncode(body));
    dev.log('◄ ${r.statusCode} $url\n  resp: ${r.body.length > 500 ? r.body.substring(0,500) : r.body}');
    return r;
  }

  static Future<http.Response> _get(String url) async {
    dev.log('► GET $url');
    final r = await http.get(Uri.parse(url), headers: _authHeaders);
    dev.log('◄ ${r.statusCode} $url\n  resp: ${r.body.length > 500 ? r.body.substring(0,500) : r.body}');
    return r;
  }

  // ─────────────────────────────────────────────────────────────────
  // LOGIN
  // ─────────────────────────────────────────────────────────────────
  static Future<Map<String, dynamic>> login({
    required String phoneNumber,
    required String password,
  }) async {
    final r = await _post('$baseUrl/api/farmers/login/', {
      'phone_number': phoneNumber,
      'password':     password,
    });
    if (r.statusCode == 200 || r.statusCode == 201) {
      final data = jsonDecode(r.body) as Map<String, dynamic>;
      accessToken    = data['access']  as String?;
      refreshToken   = data['refresh'] as String?;
      lastAuthResponse = data;
      _extractFarmerId(data);
      await saveTokens(); // FIX 3: persist so app survives restart
      dev.log('LOGIN → farmerId=$farmerId');
      return data;
    }
    final err = _safeJson(r.body);
    throw Exception(err['detail'] ?? err['message'] ?? 'Login failed (${r.statusCode})');
  }

  // ─────────────────────────────────────────────────────────────────
  // LOGOUT
  // ─────────────────────────────────────────────────────────────────
  static Future<void> logout() async {
    try {
      if (refreshToken != null) {
        await _post('$baseUrl/api/farmers/logout/', {'refresh': refreshToken}, auth: true);
      }
    } catch (_) {}
    accessToken      = null;
    refreshToken     = null;
    lastAuthResponse = {};
    await clearFarmerId();
    await clearTokens();     // wipe persisted tokens on explicit logout
    await clearPlotsCache(); // wipe plot cache so next farmer starts clean
  }

  // ─────────────────────────────────────────────────────────────────
  // GOOGLE SIGN-IN
  // ─────────────────────────────────────────────────────────────────
  static Future<Map<String, dynamic>> googleSignIn({required String idToken}) async {
    final r = await _post('$baseUrl/api/farmers/auth/google/', {'id_token': idToken});
    if (r.statusCode == 200 || r.statusCode == 201) {
      final data = jsonDecode(r.body) as Map<String, dynamic>;
      accessToken      = data['access']  as String?;
      refreshToken     = data['refresh'] as String?;
      lastAuthResponse = data;
      _extractFarmerId(data);
      await saveTokens(); // FIX 3: persist so app survives restart
      return data;
    }
    final err = _safeJson(r.body);
    throw Exception(err['detail'] ?? err['message'] ?? 'Google sign-in failed');
  }

  // ─────────────────────────────────────────────────────────────────
  // TOKEN REFRESH
  // ─────────────────────────────────────────────────────────────────
  static Future<String> refreshAccessToken() async {
    if (refreshToken == null) throw Exception('No refresh token');
    final r = await _post('$baseUrl/api/farmers/token/refresh/', {'refresh': refreshToken});
    if (r.statusCode == 200) {
      accessToken = (jsonDecode(r.body) as Map)['access'] as String;
      return accessToken!;
    }
    throw Exception('Token refresh failed: ${r.statusCode}');
  }

  // ─────────────────────────────────────────────────────────────────
  // REGISTER
  // ─────────────────────────────────────────────────────────────────
  static Future<Map<String, dynamic>> registerFarmer({
    required String firstName, required String lastName,
    required String username,  required String email,
    required String password,  required String phoneNumber,
    required String village,   required String taluka,
    required String district,  required String state,
    required String cropType,  required String cropVariety,
    required String plantationDate, required String irrigationType,
  }) async {
    final r = await _post('$baseUrl/api/farmers/register/', {
      'registration': {
        'personal_info': {
          'first_name': firstName, 'last_name': lastName,
          'username':   username,  'email_address': email,
          'password':   password,  'phone_number': phoneNumber,
          'village':    village,   'taluka': taluka,
          'district':   district,  'state': state,
        },
        'crop_details': {
          'crop_type':       cropType,        'crop_variety': cropVariety,
          'plantation_date': plantationDate,  'irrigation_type': irrigationType,
        },
      }
    });

    if (r.statusCode == 200 || r.statusCode == 201) {
      final data = jsonDecode(r.body) as Map<String, dynamic>;
      lastAuthResponse = data;
      if (data['access']  != null) accessToken  = data['access']  as String?;
      if (data['refresh'] != null) refreshToken = data['refresh'] as String?;
      _extractFarmerId(data);
      await saveTokens(); // FIX 3: persist so app survives restart
      dev.log('REGISTER → farmerId=$farmerId  keys=${data.keys.toList()}');
      return data;
    }
    throw Exception('Registration failed (${r.statusCode}): ${r.body}');
  }

  // ─────────────────────────────────────────────────────────────────
  // FORGOT PASSWORD
  // POST /api/farmers/forgot-password/  { "email": "..." }
  // Always returns 200 with a generic message (prevents email enumeration).
  // ─────────────────────────────────────────────────────────────────
  static Future<String> forgotPassword({required String email}) async {
    final r = await _post(
      '$baseUrl/api/farmers/forgot-password/',
      {'email': email},
    );
    if (r.statusCode == 200 || r.statusCode == 201) {
      final data = _safeJson(r.body);
      return data['message']?.toString() ??
          'If an account exists with this email, a reset link has been sent.';
    }
    final err = _safeJson(r.body);
    throw Exception(
        err['detail'] ?? err['message'] ?? 'Request failed (${r.statusCode})');
  }

  // ─────────────────────────────────────────────────────────────────
  // RESET PASSWORD
  // POST /api/farmers/reset-password/  { uid, token, new_password }
  // ─────────────────────────────────────────────────────────────────
  static Future<void> resetPassword({
    required String uid,
    required String token,
    required String newPassword,
  }) async {
    final r = await _post(
      '$baseUrl/api/farmers/reset-password/',
      {'uid': uid, 'token': token, 'new_password': newPassword},
    );
    if (r.statusCode == 200 || r.statusCode == 201) return;
    final err = _safeJson(r.body);
    throw Exception(
        err['detail'] ?? err['message'] ?? 'Password reset failed (${r.statusCode})');
  }

  // ─────────────────────────────────────────────────────────────────
  // ADD PLOT
  // DB schema: { farmer_id, name, field_id,
  //   location: { type: "Point",   coordinates: [lng, lat] },
  //   boundary: { type: "Polygon", coordinates: [[[lng,lat],...,[lng,lat]]] } }
  // NOTE: GeoJSON coordinate order is [lng, lat] — the opposite of LatLng.
  // The app internally stores center as [lat, lng] and polygon as [[lat,lng],...],
  // so we swap here when building the request body.
  // ─────────────────────────────────────────────────────────────────
  static Future<Map<String, dynamic>> addPlot({
    required int    farmerId,
    required String name,
    required List<double> center,          // [lat, lng]  — app convention
    required List<List<double>> polygon,   // [[lat,lng], ...] — app convention
  }) async {

    // ── Build GeoJSON bodies (coordinates in [lng, lat] order) ─────
    final locationGeoJson = {
      'type': 'Point',
      'coordinates': [center[1], center[0]], // [lng, lat]
    };

    // GeoJSON Polygon ring must be closed (first == last point).
    List<List<double>> ring = polygon
        .map((p) => [p[1], p[0]]) // swap to [lng, lat]
        .toList();
    // Close the ring if not already closed
    if (ring.isNotEmpty &&
        (ring.first[0] != ring.last[0] || ring.first[1] != ring.last[1])) {
      ring = [...ring, ring.first];
    }
    final boundaryGeoJson = {
      'type': 'Polygon',
      'coordinates': [ring],
    };

    // All known API endpoints for plot creation (in priority order)
    final endpoints = [
      '$baseUrl/api/farmers/plots/',
      '$baseUrl/api/farmers/plot/',
      '$baseUrl/api/farmers/plots/create/',
      '$baseUrl/api/plot/',
      '$baseUrl/api/plots/',
    ];

    // Body variants — GeoJSON shape first (matches DB), legacy shapes as fallback.
    final variants = [
      // ── Variant 0: Full GeoJSON (matches DB schema exactly) ──
      {
        'farmer_id': farmerId,
        'name':      name,
        'location':  locationGeoJson,
        'boundary':  boundaryGeoJson,
      },
      // ── Variant 1: GeoJSON with farmer key ──
      {
        'farmer':   farmerId,
        'name':     name,
        'location': locationGeoJson,
        'boundary': boundaryGeoJson,
      },
      // ── Variant 2: GeoJSON + both farmer fields ──
      {
        'farmer_id': farmerId,
        'farmer':    farmerId,
        'name':      name,
        'location':  locationGeoJson,
        'boundary':  boundaryGeoJson,
      },
      // ── Variant 3: Legacy flat arrays (farmer_id) ──
      {
        'farmer_id': farmerId,
        'name':      name,
        'center':    center,
        'polygon':   polygon,
      },
      // ── Variant 4: Legacy flat arrays (farmer) ──
      {
        'farmer': farmerId,
        'name':   name,
        'center': center,
        'polygon': polygon,
      },
    ];

    final errors = <String>[];

    for (final ep in endpoints) {
      for (int vi = 0; vi < variants.length; vi++) {
        final body = variants[vi];
        try {
          final hdrs = _authHeaders;
          dev.log('► ADD PLOT [$ep] variant $vi  body=${jsonEncode(body)}');
          final r = await http.post(Uri.parse(ep),
              headers: hdrs, body: jsonEncode(body));
          dev.log('◄ ADD PLOT [${r.statusCode}] $ep v$vi  ${r.body}');

          if (r.statusCode == 200 || r.statusCode == 201) {
            dev.log('✅ ADD PLOT SUCCESS: $ep variant $vi');
            final result = _safeJson(r.body);
            result['_saved_endpoint'] = ep;
            result['_saved_variant']  = vi;
            return result;
          }

          // 404/405 = wrong endpoint → skip all variants, try next endpoint
          if (r.statusCode == 404 || r.statusCode == 405) {
            errors.add('$ep → ${r.statusCode}');
            break;
          }

          // 401/403 = auth issue
          if (r.statusCode == 401 || r.statusCode == 403) {
            throw Exception('Auth error ${r.statusCode} — please login again. Body: ${r.body}');
          }

          // 400/422 = endpoint ok, body wrong → try next variant
          errors.add('$ep v$vi → ${r.statusCode}: ${r.body}');

        } catch (e) {
          if (e is Exception && e.toString().contains('Auth error')) rethrow;
          errors.add('$ep v$vi → exception: $e');
        }
      }
    }

    // All attempts failed — throw detailed error so it shows in debug panel
    throw Exception(
      'addPlot FAILED after ${errors.length} attempts.\n'
      'farmerId=$farmerId  center=$center  polygon.length=${polygon.length}\n'
      'Errors:\n${errors.join('\n')}',
    );
  }

  // ─────────────────────────────────────────────────────────────────
  // GET PLOTS — filtered by current farmer
  // DB shape: { farmer_id, name, field_id,
  //   location: { type:"Point", coordinates:[lng,lat] },
  //   boundary: { type:"Polygon", coordinates:[[[lng,lat],...]] } }
  // Parsing of location/boundary into app [lat,lng] format happens in
  // main.dart _plotToField via _parseCenter / _parsePolygon.
  // ─────────────────────────────────────────────────────────────────
  static Future<List<Map<String, dynamic>>> getPlots() async {
    if (accessToken == null) return [];

    // Build URL list: token-auth first (server filters), then explicit params
    final urls = [
      '$baseUrl/api/farmers/plots/',
      '$baseUrl/api/farmers/plots/list/',
      '$baseUrl/api/farmers/plot/',
      if (farmerId != null) ...[
        '$baseUrl/api/farmers/plots/?farmer=$farmerId',
        '$baseUrl/api/farmers/plots/?farmer_id=$farmerId',
        '$baseUrl/api/farmers/plots/list/?farmer=$farmerId',
        '$baseUrl/api/farmers/plots/list/?farmer_id=$farmerId',
        '$baseUrl/api/farmers/plot/?farmer=$farmerId',
        '$baseUrl/api/plot/?farmer=$farmerId',
      ],
    ];

    for (final url in urls) {
      try {
        final r = await _get(url);
        if (r.statusCode == 200) {
          final all = _parseList(r.body);
          if (all.isEmpty) continue;

          // Client-side filter: only return this farmer's plots.
          // DB stores as farmer_id (int); legacy responses may use farmer.
          if (farmerId != null) {
            final mine = all.where((p) {
              // GeoJSON / new API: farmer_id field
              final fid = p['farmer_id'];
              if (fid is int)    return fid == farmerId;
              if (fid is String) return int.tryParse(fid) == farmerId;
              // Legacy: farmer field (int, string, or nested map)
              final f = p['farmer'];
              if (f is int)    return f == farmerId;
              if (f is String) return int.tryParse(f) == farmerId;
              if (f is Map)    return f['id'] == farmerId;
              return false;
            }).toList();
            if (mine.isNotEmpty) {
              dev.log('GET PLOTS: ${mine.length}/${all.length} plots belong to farmer $farmerId');
              return mine;
            }
            // Server already filtered (all are ours)
            dev.log('GET PLOTS: ${all.length} plots returned (all mine)');
            return all;
          }
          return all;
        }
      } catch (_) {}
    }
    return [];
  }

  // ─────────────────────────────────────────────────────────────────
  // DIAGNOSTIC — call after login to log full response
  // ─────────────────────────────────────────────────────────────────
  static void diagnoseLoginResponse() {
    dev.log('═══ AUTH RESPONSE DIAGNOSIS ═══');
    dev.log('farmerId = $farmerId');
    dev.log('accessToken present: ${accessToken != null}');
    dev.log('All keys: ${lastAuthResponse.keys.toList()}');
    void printMap(Map m, String prefix) {
      m.forEach((k, v) {
        if (v is Map) {
          dev.log('$prefix  "$k": { ... }');
          printMap(v, '$prefix  ');
        } else {
          dev.log('$prefix  "$k": $v  (${v.runtimeType})');
        }
      });
    }
    printMap(lastAuthResponse, '');
    dev.log('═══════════════════════════════');
  }

  // ─────────────────────────────────────────────────────────────────
  // HELPERS
  // ─────────────────────────────────────────────────────────────────
  static List<Map<String, dynamic>> _parseList(String body) {
    try {
      final data = jsonDecode(body);
      if (data is List) return data.cast<Map<String, dynamic>>();
      if (data is Map) {
        for (final key in ['results', 'plots', 'data', 'fields', 'list']) {
          if (data[key] is List) return (data[key] as List).cast<Map<String, dynamic>>();
        }
      }
    } catch (_) {}
    return [];
  }

  static void _extractFarmerId(Map<String, dynamic> data) {
    // Walk every common response shape to find the farmer PK
    final user   = data['user']   is Map ? data['user']   as Map<String, dynamic> : null;
    final farmer = data['farmer'] is Map ? data['farmer'] as Map<String, dynamic> : null;

    // Try in priority order — most specific first
    final candidates = [
      data['farmer_id'],           // { farmer_id: 5 }
      farmer?['id'],               // { farmer: { id: 5 } }
      farmer?['farmer_id'],        // { farmer: { farmer_id: 5 } }
      user?['farmer_id'],          // { user: { farmer_id: 5 } }
      user?['id'],                 // { user: { id: 5 } }
      data['id'],                  // { id: 5 } — if response IS the farmer
      // data['farmer'] as plain int — handled below
    ];

    for (final c in candidates) {
      if (c != null && c is! Map && c is! List) {
        final parsed = c is int ? c : int.tryParse(c.toString());
        if (parsed != null && parsed > 0) {
          farmerId = parsed;
          saveFarmerId(parsed); // persist across sessions
          dev.log('_extractFarmerId → $farmerId (from candidate: $c)');
          return;
        }
      }
    }

    // Last resort: data['farmer'] as a plain integer FK
    final rawFarmer = data['farmer'];
    if (rawFarmer is int && rawFarmer > 0) {
      farmerId = rawFarmer;
      saveFarmerId(rawFarmer);
      dev.log('_extractFarmerId → $farmerId (from data[farmer] int)');
      return;
    }
    if (rawFarmer is String) {
      final parsed = int.tryParse(rawFarmer);
      if (parsed != null && parsed > 0) {
        farmerId = parsed;
        saveFarmerId(parsed);
        dev.log('_extractFarmerId → $farmerId (from data[farmer] string)');
        return;
      }
    }

    dev.log('_extractFarmerId → FAILED. Keys: ${data.keys.toList()}');
  }

  static Map<String, dynamic> _safeJson(String body) {
    try { return jsonDecode(body) as Map<String, dynamic>; } catch (_) { return {}; }
  }

  // ─────────────────────────────────────────────────────────────────
  // DELETE PLOT
  // Tries all known REST patterns for plot deletion.
  // Returns true if the server confirmed deletion (2xx), false otherwise.
  // ─────────────────────────────────────────────────────────────────
  static Future<bool> deletePlot(String plotId) async {
    if (accessToken == null) return false;

    // Build all candidate DELETE URLs.
    // The backend uses field_id (string like "11") as the resource identifier.
    // We try every known URL pattern so whichever the server uses succeeds.
    final fid = farmerId;
    final endpoints = [
      // Standard REST with field_id
      '$baseUrl/api/farmers/plots/$plotId/',
      '$baseUrl/api/farmers/plots/$plotId',
      '$baseUrl/api/farmers/plot/$plotId/',
      '$baseUrl/api/farmers/plot/$plotId',
      // With farmer_id query param
      if (fid != null) ...{
        '$baseUrl/api/farmers/plots/$plotId/?farmer_id=$fid',
        '$baseUrl/api/farmers/plots/$plotId/?farmer=$fid',
      },
      // Generic plot endpoints
      '$baseUrl/api/plots/$plotId/',
      '$baseUrl/api/plots/$plotId',
      '$baseUrl/api/plot/$plotId/',
      '$baseUrl/api/plot/$plotId',
      // POST-based delete (some Django backends use action)
      '$baseUrl/api/farmers/plots/$plotId/delete/',
      '$baseUrl/api/farmers/plot/$plotId/delete/',
    ];

    for (final url in endpoints) {
      try {
        dev.log('► DELETE $url');
        final r = await http.delete(
          Uri.parse(url),
          headers: _authHeaders,
        ).timeout(const Duration(seconds: 15));
        dev.log('◄ ${r.statusCode} DELETE $url  body: ${r.body.length > 200 ? r.body.substring(0,200) : r.body}');
        if (r.statusCode >= 200 && r.statusCode < 300) {
          dev.log('deletePlot $plotId: success via $url');
          return true;
        }
        if (r.statusCode == 401 || r.statusCode == 403) {
          dev.log('deletePlot $plotId: auth error ${r.statusCode}');
          return false;
        }
        // 404/405/500 → try next pattern
      } catch (e) {
        dev.log('deletePlot $plotId: error on $url — $e');
      }
    }

    dev.log('deletePlot $plotId: all endpoints failed');
    return false;
  }
}