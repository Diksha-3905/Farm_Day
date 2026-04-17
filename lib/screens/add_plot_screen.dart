import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import '../constants/app_constants.dart';
import '../constants/crop_data.dart';
import '../services/api_service.dart';
import '../widgets/common_widgets.dart';
import 'map_plot_screen.dart';

class AddPlotScreen extends StatefulWidget {
  final void Function(Map<String, dynamic>?) onComplete;
  final VoidCallback onBack;
  // farmer_id from registration; null = not yet registered (fallback)
  final int? farmerId;

  const AddPlotScreen({
    super.key,
    required this.onComplete,
    required this.onBack,
    this.farmerId,
  });

  @override
  State<AddPlotScreen> createState() => _AddPlotScreenState();
}

class _AddPlotScreenState extends State<AddPlotScreen> {
  final _key = GlobalKey<FormState>();
  bool _showMap = false, _loading = false;
  String? _error;

  String _cropType = '', _cropVariety = '', _irrigation = irrigationTypes[0];
  DateTime _plantDate = DateTime.now();
  final _plotName = TextEditingController();

  @override
  void dispose() {
    _plotName.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _plantDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(
            colorScheme:
                const ColorScheme.light(primary: AppColors.primary)),
        child: child!,
      ),
    );
    if (d != null) setState(() => _plantDate = d);
  }

  Future<void> _onMapDone(List<LatLng> polygon) async {
    setState(() { _loading = true; _error = null; });

    final dateStr = DateFormat('yyyy-MM-dd').format(_plantDate);
    final name = _plotName.text.trim().isNotEmpty
        ? _plotName.text.trim()
        : '${_cropType.isNotEmpty ? _cropType : "New"} Plot';

    // Compute center and polygon coords from LatLng points
    final avgLat = polygon.map((p) => p.latitude).reduce((a, b) => a + b) /
        polygon.length;
    final avgLng = polygon.map((p) => p.longitude).reduce((a, b) => a + b) /
        polygon.length;
    final center = [avgLat, avgLng];
    final polygonCoords =
        polygon.map((p) => [p.latitude, p.longitude]).toList();

    // FIX 9: Correct area using Shoelace + EPSG:3857 projection
    final areaMetrics = PlotAreaCalculator.calculateFromLatLng(polygon);
    final areaLabel = areaMetrics?.displayLabel ?? '0.00 Ac';

    try {
      String? serverPlotId;

      // Use prop farmerId first, then fall back to globally stored one
      final fid = widget.farmerId ?? ApiService.farmerId;

      if (fid != null) {
        final result = await ApiService.addPlot(
          farmerId: fid,
          name: name,
          center: center,
          polygon: polygonCoords,
        );
        serverPlotId = result['id']?.toString();
      }

      // Pass everything back — main.dart will re-fetch the full list
      widget.onComplete({
        'name': name,
        'cropType': _cropType,
        'cropVariety': _cropVariety,
        'plantationDate': dateStr,
        'irrigationType': _irrigation,
        'polygon': polygon,
        'plot_id': serverPlotId,
        'area': areaLabel,  // FIX 9: correct area
      });
    } catch (e) {
      setState(() {
        _loading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
        _showMap = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_showMap) {
      return MapPlotScreen(
        title: 'Draw Your Plot',
        onComplete: _loading ? (_) {} : _onMapDone,
        onBack: () => setState(() => _showMap = false),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Stack(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 0, 28, 0),
            child: Form(
              key: _key,
              child: ListView(children: [
                const SizedBox(height: 72),

                // ─── Header ─────────────────────────────────────────
                Row(children: [
                  Container(
                    width: 44, height: 44,
                    decoration: BoxDecoration(
                      color: AppColors.greenLight,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(Icons.add_location_alt_outlined,
                        color: AppColors.primary, size: 22),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('New Plot',
                            style: TextStyle(
                                fontSize: 32,
                                fontWeight: FontWeight.w900,
                                color: AppColors.textDark,
                                letterSpacing: -0.5)),
                        Text('ADD CROP DETAILS',
                            style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textLight,
                                letterSpacing: 2)),
                      ],
                    ),
                  ),
                ]),
                const SizedBox(height: 32),

                // ─── Error banner ────────────────────────────────────
                if (_error != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 16),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                        color: Colors.red.shade50,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.red.shade200)),
                    child: Row(children: [
                      const Icon(Icons.error_outline,
                          color: Colors.red, size: 18),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(_error!,
                            style: TextStyle(
                                color: Colors.red.shade700, fontSize: 13)),
                      ),
                    ]),
                  ),

                // ─── Plot Name ───────────────────────────────────────
                LabeledField(
                  label: 'Plot Name',
                  controller: _plotName,
                  hint: 'e.g. North Wheat Field',
                ),
                const SizedBox(height: 20),

                // ─── Crop Type ───────────────────────────────────────
                AutocompleteSearchField(
                  label: 'Crop Type',
                  hint: 'Type to search crops...',
                  suggestions: commonCrops,
                  onSelected: (v) => setState(() {
                    _cropType = v;
                    _cropVariety = '';
                  }),
                  initial: _cropType,
                ),
                const SizedBox(height: 20),

                // ─── Crop Variety ────────────────────────────────────
                AutocompleteSearchField(
                  label: 'Crop Variety',
                  hint: 'Type to search variety...',
                  suggestions: (_cropType.isNotEmpty &&
                          commonVarieties.containsKey(_cropType))
                      ? commonVarieties[_cropType]!
                      : commonVarieties.values
                          .expand((v) => v)
                          .toSet()
                          .toList(),
                  onSelected: (v) => setState(() => _cropVariety = v),
                  initial: _cropVariety,
                ),
                const SizedBox(height: 20),

                // ─── Plantation Date ─────────────────────────────────
                Column(crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  const Padding(
                    padding: EdgeInsets.only(left: 8, bottom: 8),
                    child: Text('PLANTATION DATE',
                        style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w900,
                            color: AppColors.textLight,
                            letterSpacing: 1.5)),
                  ),
                  GestureDetector(
                    onTap: _pickDate,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 24, vertical: 16),
                      decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                              color: AppColors.borderLight, width: 2)),
                      child: Row(children: [
                        const Icon(Icons.calendar_today,
                            size: 18, color: AppColors.textLight),
                        const SizedBox(width: 12),
                        Text(
                          DateFormat('dd-MM-yyyy').format(_plantDate),
                          style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              color: AppColors.textDark),
                        ),
                        const Spacer(),
                        const Icon(Icons.chevron_right,
                            color: AppColors.textLight, size: 20),
                      ]),
                    ),
                  ),
                ]),
                const SizedBox(height: 20),

                // ─── Irrigation ──────────────────────────────────────
                IrrigationSelector(
                  options: irrigationTypes,
                  selected: _irrigation,
                  onSelect: (v) => setState(() => _irrigation = v),
                ),
                const SizedBox(height: 32),

                // ─── API info chip ───────────────────────────────────
                if (widget.farmerId != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 20),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppColors.greenLight,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                          color: AppColors.primary.withOpacity(0.2)),
                    ),
                    child: Row(children: [
                      const Icon(Icons.cloud_done_outlined,
                          color: AppColors.primary, size: 16),
                      const SizedBox(width: 8),
                      Text(
                        'Will sync to server (Farmer #${widget.farmerId})',
                        style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primary),
                      ),
                    ]),
                  ),

                // ─── Submit ──────────────────────────────────────────
                PrimaryButton(
                  label: 'Draw Plot on Map',
                  loading: _loading,
                  icon: Icons.map_outlined,
                  onTap: () {
                    if (_cropType.isEmpty) {
                      setState(
                          () => _error = 'Please select a crop type.');
                      return;
                    }
                    setState(() {
                      _error = null;
                      _showMap = true;
                    });
                  },
                ),
                const SizedBox(height: 40),
              ]),
            ),
          ),

          // Back button on top of everything
          Positioned(
            top: 8, left: 16,
            child: BackCircleButton(onTap: widget.onBack),
          ),
        ]),
      ),
    );
  }
}
