import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/database/db_factory.dart';
import 'core/theme/app_theme.dart';
import 'screens/auth_gate.dart';
import 'services/cloud_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  initDatabaseFactory();

  // تشخيص مؤقت: نسخة release تعرض عادة مربعًا رماديًا فاضيًا عند أي
  // خطأ أثناء البناء، بدل رسالة الخطأ. هذا السطر يجبرها على عرض نص
  // الخطأ الفعلي بدل الفراغ، لمعرفة سبب الشاشة الفاضية بعد الدخول.
  ErrorWidget.builder = (details) => Material(
        color: Colors.red.shade50,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Text(
            'تعذّر عرض الصفحة. أعد فتح تام وحاول مجددًا.',
            style: const TextStyle(color: Colors.red, fontSize: 12),
            textDirection: TextDirection.ltr,
          ),
        ),
      );

  runApp(const TamApp());
}

class TamApp extends StatelessWidget {
  const TamApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'تام — سجل المنتسبين',
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ThemeMode.system,
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child ?? const SizedBox.shrink(),
      ),
      home: const CloudStartupGate(child: AuthGate()),
    );
  }
}

// Paint Flutter immediately, then initialize the cloud before allowing AuthGate.
// A delayed or failed initialization never grants an offline bypass.
class CloudStartupGate extends StatefulWidget {
  const CloudStartupGate({
    super.key,
    required this.child,
    this.initialize = CloudService.initialize,
  });
  final Widget child;
  final Future<void> Function() initialize;
  @override
  State<CloudStartupGate> createState() => _CloudStartupGateState();
}

class _CloudStartupGateState extends State<CloudStartupGate> {
  late Future<void> _init;
  Timer? _timer;
  bool _slow = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  void _start() {
    _timer?.cancel();
    _slow = false;
    _init = Future<void>.delayed(Duration.zero, widget.initialize);
    _timer = Timer(const Duration(seconds: 25), () {
      if (mounted) setState(() => _slow = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
    future: _init,
    builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.done) _timer?.cancel();
      if (snapshot.connectionState == ConnectionState.done && !snapshot.hasError) {
        return widget.child;
      }
      final failed = snapshot.hasError;
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (!failed) const CircularProgressIndicator(),
              const SizedBox(height: 20),
              Text(
                failed ? 'تعذّر تهيئة الاتصال الآمن بخادم تام.'
                    : 'تم تشغيل الواجهة. جارٍ تهيئة الاتصال بخادم تام…',
                textAlign: TextAlign.center,
              ),
              if (_slow && !failed) const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text('الاتصال يستغرق وقتًا أطول من المعتاد. تحقّق من الشبكة. يمكنك تحديث الصفحة لإعادة المحاولة.',
                  textAlign: TextAlign.center),
              ),
              if (failed) Padding(
                padding: const EdgeInsets.only(top: 12),
                child: FilledButton(onPressed: () => setState(_start), child: const Text('إعادة المحاولة')),
              ),
            ]),
          ),
        ),
      );
    },
  );
}
