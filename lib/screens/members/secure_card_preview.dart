import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../../services/supabase_service.dart';

class SecureCardPreview extends StatefulWidget {
  const SecureCardPreview({
    super.key,
    required this.document,
    required this.canView,
  });
  final Uint8List document;
  final bool Function() canView;

  @override
  State<SecureCardPreview> createState() => _SecureCardPreviewState();
}

class _SecureCardPreviewState extends State<SecureCardPreview> {
  Timer? _timer;
  StreamSubscription<dynamic>? _authentication;
  bool _visible = false;
  int _side = 0;
  @override
  void initState() {
    super.initState();
    _visible = widget.canView();
    _timer = Timer.periodic(
      const Duration(milliseconds: 300),
      (_) => _refresh(),
    );
    _authentication = SupabaseService.client.auth.onAuthStateChange.listen(
      (_) => _refresh(),
    );
  }

  void _refresh() {
    if (!mounted) return;
    final allowed = widget.canView();
    if (allowed != _visible) setState(() => _visible = allowed);
  }

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(_authentication?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('معاينة وجهي البطاقة')),
    body: _visible && widget.canView()
        ? Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(10),
                child: SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 0, label: Text('الوجه الأمامي')),
                    ButtonSegment(value: 1, label: Text('ظهر البطاقة')),
                  ],
                  selected: {_side},
                  onSelectionChanged: (value) =>
                      setState(() => _side = value.single),
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  'المعاينة لا تخصص رقمًا ولا تفعّل رابط QR.',
                  textAlign: TextAlign.center,
                ),
              ),
              Expanded(
                child: PdfPreview(
                  key: ValueKey(_side),
                  pages: [_side],
                  useActions: false,
                  build: (_) async =>
                      widget.canView() ? widget.document : Uint8List(0),
                  allowPrinting: false,
                  allowSharing: false,
                  canChangePageFormat: false,
                  canChangeOrientation: false,
                ),
              ),
            ],
          )
        : const Center(child: Text('يتطلّب عرض البطاقة جلسة نشطة.')),
  );
}
