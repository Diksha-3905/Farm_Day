import 'dart:async';
import 'dart:convert';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../config/app_env.dart';
import '../constants/app_constants.dart';

enum FaceAuthMode { verify, enroll }

class FaceAuthScreen extends StatefulWidget {
  final FaceAuthMode mode;
  final String? username;
  final VoidCallback onSuccess;
  final VoidCallback onSkip;

  const FaceAuthScreen({
    super.key,
    required this.mode,
    required this.onSuccess,
    required this.onSkip,
    this.username,
  });

  @override
  State<FaceAuthScreen> createState() => _FaceAuthScreenState();
}

class _FaceAuthScreenState extends State<FaceAuthScreen>
    with SingleTickerProviderStateMixin {

  CameraController? _cam;
  bool _camReady = false;

  late FaceAuthMode _mode;
  bool _processing = false;
  String? _message;
  bool _isError = false;
  bool _succeeded = false;

  final List<String> _captures = [];
  static const _enrollTarget = 3;

  late TextEditingController _usernameCtrl;
  bool _showRegisterOption = false;

  late AnimationController _pulseCtrl;
  late Animation<double> _pulse;

  @override
  void initState() {
    super.initState();
    _mode = widget.mode;
    _usernameCtrl = TextEditingController(text: widget.username ?? '');
    _pulseCtrl = AnimationController(
        vsync: this, duration: const Duration(seconds: 2))
      ..repeat(reverse: true);
    _pulse = Tween<double>(begin: 0.92, end: 1.0)
        .animate(CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut));
    _initCamera();
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    _usernameCtrl.dispose();
    _disposeCamera();
    super.dispose();
  }

  Future<void> _initCamera() async {
    try {
      final cams = await availableCameras();
      if (cams.isEmpty) {
        _setMsg('No camera found.', error: true);
        return;
      }
      final cam = cams.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
        orElse: () => cams.first,
      );
      _cam = CameraController(cam, ResolutionPreset.medium, enableAudio: false);
      await _cam!.initialize();
      if (mounted) setState(() => _camReady = true);
    } catch (e) {
      _setMsg('Camera error: $e', error: true);
    }
  }

  Future<void> _disposeCamera() async {
    try {
      await _cam?.dispose();
    } catch (_) {}
    _cam = null;
  }

  void _setMsg(String msg, {bool error = false, bool success = false}) {
    if (!mounted) return;
    setState(() {
      _message = msg;
      _isError = error;
      _succeeded = success;
    });
  }

  void _switchToEnroll() {
    setState(() {
      _mode = FaceAuthMode.enroll;
      _captures.clear();
      _message = null;
      _isError = false;
      _showRegisterOption = false;
      _processing = false;
    });
  }

  Future<String?> _capture() async {
    if (_cam == null || !_cam!.value.isInitialized) return null;
    try {
      final xfile = await _cam!.takePicture();
      final bytes = await xfile.readAsBytes();
      return 'data:image/jpeg;base64,${base64Encode(bytes)}';
    } catch (e) {
      _setMsg('Capture failed: $e', error: true);
      return null;
    }
  }

  Future<void> _verify() async {
    if (_processing) return;
    setState(() {
      _processing = true;
      _message = 'Scanning your face...';
      _isError = false;
      _showRegisterOption = false;
    });

    final b64 = await _capture();
    if (b64 == null) {
      setState(() => _processing = false);
      return;
    }

    try {
      final resp = await http.post(
        Uri.parse('${AppEnv.faceAuthUrl}/api/verify-face'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'image': b64}),
      ).timeout(const Duration(seconds: 15));

      final data = jsonDecode(resp.body) as Map<String, dynamic>;

      if (data['success'] == true) {
        _setMsg('Face recognised! Logging in...', success: true);
        await Future.delayed(const Duration(milliseconds: 700));
        widget.onSuccess();
      } else {
        setState(() {
          _message = data['error']?.toString() ??
              'Face not recognised. Not registered yet?';
          _isError = true;
          _showRegisterOption = true;
          _processing = false;
        });
      }
    } on TimeoutException {
      setState(() {
        _message = 'Server not reachable. Is the face server running?';
        _isError = true;
        _processing = false;
      });
    } catch (e) {
      setState(() {
        _message = 'Connection error: $e';
        _isError = true;
        _processing = false;
      });
    }
  }

  Future<void> _captureForEnroll() async {
    if (_processing || _captures.length >= _enrollTarget) return;
    final name = _usernameCtrl.text.trim();
    if (name.isEmpty) {
      _setMsg('Please enter a username first.', error: true);
      return;
    }

    setState(() {
      _processing = true;
      _message = 'Capturing photo ${_captures.length + 1}...';
    });

    final b64 = await _capture();
    if (b64 == null) {
      setState(() => _processing = false);
      return;
    }

    setState(() {
      _captures.add(b64);
      _processing = false;
      _message = _captures.length < _enrollTarget
          ? 'Photo ${_captures.length}/$_enrollTarget done. Move slightly and capture again.'
          : 'All 3 photos captured. Registering...';
      _isError = false;
    });

    if (_captures.length >= _enrollTarget) await _submitEnroll();
  }

  Future<void> _submitEnroll() async {
    setState(() => _processing = true);
    final name = _usernameCtrl.text.trim();
    try {
      final resp = await http.post(
        Uri.parse('${AppEnv.faceAuthUrl}/api/register-face'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'username': name, 'images': _captures}),
      ).timeout(const Duration(seconds: 20));

      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      if (data['success'] == true) {
        _setMsg('Face registered! You can now use Face Login.', success: true);
        await Future.delayed(const Duration(milliseconds: 1200));
        widget.onSuccess();
      } else {
        setState(() {
          _captures.clear();
          _message =
              data['error']?.toString() ?? 'Registration failed. Try again.';
          _isError = true;
          _processing = false;
        });
      }
    } on TimeoutException {
      setState(() {
        _captures.clear();
        _message = 'Server timed out. Make sure the face server is running.';
        _isError = true;
        _processing = false;
      });
    } catch (e) {
      setState(() {
        _captures.clear();
        _message = 'Connection error: $e';
        _isError = true;
        _processing = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEnroll = _mode == FaceAuthMode.enroll;
    return Scaffold(
      backgroundColor: const Color(0xFF080F09),
      body: SafeArea(
        child: SingleChildScrollView(
          child: Column(children: [
            // ── Header ─────────────────────────────────────────────────
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
              child: Row(children: [
                GestureDetector(
                  onTap: widget.onSkip,
                  child: Container(
                    width: 40, height: 40,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white.withOpacity(0.08),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: const Icon(Icons.arrow_back_ios_new_rounded,
                        color: Colors.white60, size: 18),
                  ),
                ),
                const Spacer(),
                Text(isEnroll ? 'Register Face' : 'Face Login',
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w800)),
                const Spacer(),
                const SizedBox(width: 40),
              ]),
            ),
            const SizedBox(height: 6),
            Text(
              isEnroll
                  ? 'Capture 3 photos to register your face'
                  : 'Look at the camera and tap Scan Face',
              style:
                  TextStyle(color: Colors.white.withOpacity(0.5), fontSize: 13),
            ),
            const SizedBox(height: 20),

            // ── Username field (enroll only) ────────────────────────────
            if (isEnroll)
              Padding(
                padding: const EdgeInsets.fromLTRB(28, 0, 28, 16),
                child: TextField(
                  controller: _usernameCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 15),
                  decoration: InputDecoration(
                    hintText: 'Enter a username for face login',
                    hintStyle:
                        TextStyle(color: Colors.white.withOpacity(0.35)),
                    prefixIcon: const Icon(Icons.person_outline,
                        color: AppColors.primary, size: 20),
                    filled: true,
                    fillColor: Colors.white.withOpacity(0.07),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none),
                    focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(
                            color: AppColors.primary, width: 1.5)),
                    contentPadding:
                        const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),

            // ── Camera oval ────────────────────────────────────────────
            AnimatedBuilder(
              animation: _pulse,
              builder: (_, child) => Transform.scale(
                  scale: _processing ? _pulse.value : 1.0, child: child),
              child: Stack(alignment: Alignment.center, children: [
                Container(
                  width: 264, height: 316,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(150),
                    boxShadow: [
                      BoxShadow(
                        color: (_succeeded ? Colors.green : AppColors.primary)
                            .withOpacity(_processing ? 0.5 : 0.25),
                        blurRadius: 28, spreadRadius: 4,
                      )
                    ],
                  ),
                ),
                ClipRRect(
                  borderRadius: BorderRadius.circular(150),
                  child: SizedBox(
                    width: 256, height: 308,
                    child: _camReady
                        ? CameraPreview(_cam!)
                        : Container(
                            color: const Color(0xFF1A2E1B),
                            child: const Center(
                                child: CircularProgressIndicator(
                                    color: AppColors.primary, strokeWidth: 2))),
                  ),
                ),
                Container(
                  width: 256, height: 308,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(150),
                    border: Border.all(
                      color: _succeeded
                          ? Colors.green
                          : AppColors.primary.withOpacity(0.7),
                      width: 2.5,
                    ),
                  ),
                ),
                Positioned(top: 6,    left: 22,  child: _corner(true,  true)),
                Positioned(top: 6,    right: 22, child: _corner(false, true)),
                Positioned(bottom: 6, left: 22,  child: _corner(true,  false)),
                Positioned(bottom: 6, right: 22, child: _corner(false, false)),
              ]),
            ),

            const SizedBox(height: 16),

            // ── Enroll progress dots ────────────────────────────────────
            if (isEnroll)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(
                  _enrollTarget,
                  (i) => AnimatedContainer(
                    duration: const Duration(milliseconds: 300),
                    margin: const EdgeInsets.symmetric(horizontal: 5),
                    width: i < _captures.length ? 14 : 10,
                    height: i < _captures.length ? 14 : 10,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: i < _captures.length
                          ? AppColors.primary
                          : Colors.white24,
                    ),
                  ),
                ),
              ),

            const SizedBox(height: 12),

            // ── Status message ──────────────────────────────────────────
            if (_message != null)
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 28, vertical: 4),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 10),
                  decoration: BoxDecoration(
                    color: _succeeded
                        ? Colors.green.withOpacity(0.12)
                        : _isError
                            ? Colors.red.withOpacity(0.10)
                            : Colors.white.withOpacity(0.06),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _succeeded
                          ? Colors.green.withOpacity(0.4)
                          : _isError
                              ? Colors.red.withOpacity(0.3)
                              : Colors.transparent,
                    ),
                  ),
                  child: Row(children: [
                    Icon(
                      _succeeded
                          ? Icons.check_circle_outline
                          : _isError
                              ? Icons.error_outline
                              : Icons.info_outline,
                      color: _succeeded
                          ? Colors.greenAccent
                          : _isError
                              ? Colors.redAccent
                              : Colors.white54,
                      size: 18,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(_message!,
                          style: TextStyle(
                            color: _succeeded
                                ? Colors.greenAccent
                                : _isError
                                    ? Colors.redAccent
                                    : Colors.white70,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          )),
                    ),
                  ]),
                ),
              ),

            const SizedBox(height: 14),

            // ── Main action button ──────────────────────────────────────
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: SizedBox(
                width: double.infinity, height: 52,
                child: ElevatedButton(
                  onPressed: (_processing || !_camReady)
                      ? null
                      : (isEnroll ? _captureForEnroll : _verify),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    disabledBackgroundColor:
                        AppColors.primary.withOpacity(0.35),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16)),
                    elevation: 0,
                  ),
                  child: _processing
                      ? const SizedBox(
                          width: 22, height: 22,
                          child: CircularProgressIndicator(
                              color: Colors.white, strokeWidth: 2.5))
                      : Text(
                          isEnroll
                              ? (_captures.isEmpty
                                  ? 'Capture Photo 1'
                                  : 'Capture Photo ${_captures.length + 1}')
                              : 'Scan Face',
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w800)),
                ),
              ),
            ),

            const SizedBox(height: 10),

            // ── Register Face Instead (shown after failed verify) ───────
            if (_showRegisterOption && !isEnroll)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: SizedBox(
                  width: double.infinity, height: 48,
                  child: OutlinedButton.icon(
                    onPressed: _switchToEnroll,
                    icon: const Icon(Icons.face_retouching_natural,
                        color: AppColors.primary, size: 20),
                    label: const Text('Register Face Instead',
                        style: TextStyle(
                            color: AppColors.primary,
                            fontWeight: FontWeight.w700)),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: AppColors.primary),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14)),
                    ),
                  ),
                ),
              ),

            // ── Back to password login ──────────────────────────────────
            TextButton(
              onPressed: widget.onSkip,
              child: Text(
                isEnroll ? '← Back to Login' : 'Use Password Instead',
                style: TextStyle(
                    color: Colors.white.withOpacity(0.4), fontSize: 13),
              ),
            ),
            const SizedBox(height: 12),
          ]),
        ),
      ),
    );
  }

  Widget _corner(bool left, bool top) => SizedBox(
    width: 24, height: 24,
    child: CustomPaint(
        painter: _CornerPainter(AppColors.primary, 2.5, left, top)),
  );
}

class _CornerPainter extends CustomPainter {
  final Color color;
  final double thick;
  final bool left, top;
  const _CornerPainter(this.color, this.thick, this.left, this.top);

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = thick
      ..strokeCap = StrokeCap.round;
    final x = left ? 0.0 : size.width;
    final y = top ? 0.0 : size.height;
    final dx = left ? size.width : -size.width;
    final dy = top ? size.height : -size.height;
    canvas.drawLine(Offset(x, y), Offset(x + dx, y), p);
    canvas.drawLine(Offset(x, y), Offset(x, y + dy), p);
  }

  @override
  bool shouldRepaint(_) => false;
}
