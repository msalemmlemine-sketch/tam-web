import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../models/app_role.dart';
import '../../services/permission_service.dart';
import '../../services/supabase_service.dart';

String? _coverageUid() {
  final user = PermissionService.currentUser;
  final uid = SupabaseService.user?.id;
  if (uid == null || user?.cloudUserId != uid || user?.isActive != true)
    return null;
  return switch (PermissionService.role) {
    AppRole.administrator ||
    AppRole.organizationSecretary ||
    AppRole.regionalCaptain ||
    AppRole.auditor => uid,
    _ => null,
  };
}

bool get _canEdit =>
    PermissionService.role == AppRole.administrator ||
    PermissionService.role == AppRole.organizationSecretary;

class InstitutionCoverageTile extends StatelessWidget {
  const InstitutionCoverageTile({super.key});
  @override
  Widget build(BuildContext context) {
    final uid = _coverageUid();
    if (uid == null) return const SizedBox.shrink();
    return ListTile(
      leading: const Icon(Icons.map_outlined),
      title: const Text('خريطة التغطية المؤسسية'),
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => _CoverageScreen(uid: uid)),
      ),
    );
  }
}

class _Point {
  final String id, name, district;
  final double? lat, lon;
  final DateTime? updated;
  _Point(Map<String, dynamic> row)
    : id = row['id'] as String,
      name = row['institution_name'] as String,
      district = row['district_name'] as String,
      lat = (row['latitude'] as num?)?.toDouble(),
      lon = (row['longitude'] as num?)?.toDouble(),
      updated = DateTime.tryParse(row['gps_updated_at'] as String? ?? '')
          ?.toUtc();

  bool get placed => lat != null && lon != null;
}

class _CoverageScreen extends StatefulWidget {
  final String uid;
  const _CoverageScreen({required this.uid});
  @override
  State<_CoverageScreen> createState() => _CoverageScreenState();
}

class _CoverageScreenState extends State<_CoverageScreen>
    with WidgetsBindingObserver {
  StreamSubscription<dynamic>? _auth;
  List<_Point> _rows = const [];
  bool _busy = true;
  String? _message;
  int _generation = 0;
  bool get _allowed => _coverageUid() == widget.uid;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _auth = SupabaseService.client.auth.onAuthStateChange.listen((_) {
      if (!mounted || _allowed) return;
      _generation++;
      setState(() => _rows = const []);
    });
    unawaited(_load());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _allowed) {
      unawaited(_load());
    } else if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _generation++;
      setState(() => _rows = const []);
    }
  }

  Future<void> _load() async {
    if (!_allowed) return;
    final generation = ++_generation;
    setState(() {
      _busy = true;
      _message = null;
      _rows = const [];
    });
    try {
      final raw = await SupabaseService.client.rpc('tam_institution_coverage');
      if (!mounted || !_allowed || generation != _generation) return;
      setState(() {
        _rows = (raw as List)
            .map((row) => _Point(row as Map<String, dynamic>))
            .toList();
        _busy = false;
      });
    } catch (_) {
      if (!mounted || !_allowed || generation != _generation) return;
      setState(() {
        _message = 'خريطة التغطية غير متاحة الآن. تحقّق من الاتصال أو من تفعيل الميزة.';
        _busy = false;
      });
    }
  }

  Future<void> _edit(_Point point) async {
    if (!_allowed || !_canEdit) return;
    final coordinates = await showDialog<_Coordinates>(
      context: context,
      builder: (_) => _CoordinateDialog(point: point),
    );
    if (!mounted || !_allowed || !_canEdit || coordinates == null) return;
    try {
      await SupabaseService.client.rpc(
        'tam_set_institution_coordinates',
        params: {
          'p_institution': point.id,
          'p_lat': coordinates.lat,
          'p_lon': coordinates.lon,
        },
      );
      if (!mounted || !_allowed) return;
      await _load();
    } catch (_) {
      if (!mounted || !_allowed) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تعذّر حفظ الإحداثيات. لم تُسجَّل العملية محليًا.'),
        ),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_auth?.cancel());
    _generation++;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final placed = _rows.where((point) => point.placed).toList();
    final numbered = {
      for (var i = 0; i < placed.length; i++) placed[i].id: i + 1,
    };
    return Scaffold(
      appBar: AppBar(
        title: const Text('خريطة التغطية المؤسسية'),
        actions: [
          if (_allowed)
            IconButton(
              tooltip: 'تحديث',
              onPressed: _busy ? null : _load,
              icon: const Icon(Icons.refresh),
            ),
        ],
      ),
      body: !_allowed
          ? const Center(child: Text('هذه البيانات غير متاحة لهذا الحساب.'))
          : _busy
          ? const Center(child: CircularProgressIndicator())
          : _message != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(_message!),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text('المواقع المسجّلة: ${placed.length} من ${_rows.length}'),
                if (_rows.length == 500)
                  const Text('تُعرض أول 500 مؤسسة ضمن صلاحيات حسابك.'),
                const Text(
                  'المصدر: الإحداثيات المدخلة في تام. رسم نسبي بلا خريطة طرق أو ملاحة.',
                ),
                if (placed.isNotEmpty)
                  SizedBox(
                    height: 215,
                    child: CustomPaint(
                      painter: _CoveragePlot(
                        placed,
                        Theme.of(context).colorScheme,
                      ),
                    ),
                  )
                else
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text('لا توجد إحداثيات للمؤسسات المعروضة.'),
                  ),
                for (final point in _rows)
                  ListTile(
                    leading: point.placed
                        ? CircleAvatar(child: Text('${numbered[point.id]}'))
                        : const Icon(Icons.location_off_outlined),
                    title: Text(point.name),
                    subtitle: Text(
                      point.placed
                          ? '${point.district}\n${point.lat!.toStringAsFixed(5)}، ${point.lon!.toStringAsFixed(5)}'
                                '${point.updated == null ? '' : ' · ${point.updated!.toIso8601String().split('T').first}'}'
                          : '${point.district} · الموقع غير مسجّل',
                    ),
                    trailing: _canEdit
                        ? IconButton(
                            tooltip: 'تعديل إحداثيات ${point.name}',
                            icon: const Icon(Icons.edit_location_alt_outlined),
                            onPressed: () => _edit(point),
                          )
                        : null,
                  ),
              ],
            ),
    );
  }
}

class _Coordinates {
  final double? lat, lon;
  const _Coordinates(this.lat, this.lon);
}

class _CoordinateDialog extends StatefulWidget {
  final _Point point;
  const _CoordinateDialog({required this.point});
  @override
  State<_CoordinateDialog> createState() => _CoordinateDialogState();
}

class _CoordinateDialogState extends State<_CoordinateDialog> {
  late final _lat = TextEditingController(
    text: widget.point.lat?.toString() ?? '',
  );
  late final _lon = TextEditingController(
    text: widget.point.lon?.toString() ?? '',
  );
  String? _error;

  double? _parse(String input) {
    const arabic = '٠١٢٣٤٥٦٧٨٩';
    const persian = '۰۱۲۳۴۵۶۷۸۹';
    var value = input
        .trim()
        .replaceAll('٫', '.')
        .replaceAll(',', '.')
        .replaceAll('−', '-');
    for (var i = 0; i < 10; i++) {
      value = value.replaceAll(arabic[i], '$i').replaceAll(persian[i], '$i');
    }
    final number = double.tryParse(value);
    return number != null && number.isFinite ? number : null;
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('إحداثيات ${widget.point.name}'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'أدخل إحداثيات المؤسسة بالدرجات العشرية. لإزالة الموقع اترك الحقلين فارغين.',
        ),
        _field(_lat, 'خط العرض'),
        _field(_lon, 'خط الطول'),
        if (_error != null) Text(_error!),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('إلغاء'),
      ),
      FilledButton(
        onPressed: () {
          if (_lat.text.trim().isEmpty && _lon.text.trim().isEmpty) {
            Navigator.pop(context, const _Coordinates(null, null));
            return;
          }
          final lat = _parse(_lat.text), lon = _parse(_lon.text);
          if (lat == null || lon == null || lat.abs() > 90 || lon.abs() > 180) {
            setState(() => _error = 'أدخل خطَي عرض وطول صالحين.');
            return;
          }
          Navigator.pop(context, _Coordinates(lat, lon));
        },
        child: const Text('حفظ'),
      ),
    ],
  );

  Widget _field(TextEditingController controller, String label) => TextField(
    controller: controller,
    keyboardType: const TextInputType.numberWithOptions(
      decimal: true,
      signed: true,
    ),
    textDirection: TextDirection.ltr,
    decoration: InputDecoration(labelText: label),
  );

  @override
  void dispose() {
    _lat.dispose();
    _lon.dispose();
    super.dispose();
  }
}

class _CoveragePlot extends CustomPainter {
  final List<_Point> points;
  final ColorScheme colors;
  const _CoveragePlot(this.points, this.colors);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 60 || size.height <= 60) return;
    const margin = 25.0;
    final minLat = points.map((p) => p.lat!).reduce(math.min);
    final maxLat = points.map((p) => p.lat!).reduce(math.max);
    final minLon = points.map((p) => p.lon!).reduce(math.min);
    final maxLon = points.map((p) => p.lon!).reduce(math.max);
    final box = Rect.fromLTRB(
      margin,
      margin,
      size.width - margin,
      size.height - margin,
    );
    canvas.drawRect(
      box,
      Paint()
        ..color = colors.outline
        ..style = PaintingStyle.stroke,
    );
    for (var i = 0; i < points.length; i++) {
      final p = points[i];
      final x = minLon == maxLon
          ? box.center.dx
          : box.left + (p.lon! - minLon) / (maxLon - minLon) * box.width;
      final y = minLat == maxLat
          ? box.center.dy
          : box.bottom - (p.lat! - minLat) / (maxLat - minLat) * box.height;
      final center = Offset(x, y);
      canvas.drawCircle(center, 10, Paint()..color = colors.primary);
      final text = TextPainter(
        text: TextSpan(
          text: '${i + 1}',
          style: TextStyle(fontSize: 9, color: colors.onPrimary),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      text.paint(canvas, center - Offset(text.width / 2, text.height / 2));
      text.dispose();
    }
  }

  @override
  bool shouldRepaint(covariant _CoveragePlot oldDelegate) =>
      oldDelegate.points != points || oldDelegate.colors != colors;
}
