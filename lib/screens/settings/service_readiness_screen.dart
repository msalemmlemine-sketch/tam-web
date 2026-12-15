import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/app_role.dart';
import '../../services/cloud_config.dart';
import '../../services/permission_service.dart';
import '../../services/supabase_service.dart';

class ServiceReadinessScreen extends StatefulWidget {
  const ServiceReadinessScreen({super.key});

  static bool get allowed =>
      PermissionService.currentUser?.isActive == true &&
      PermissionService.currentUser?.mustChangePassword == false &&
      PermissionService.role == AppRole.administrator;

  @override
  State<ServiceReadinessScreen> createState() => _ServiceReadinessScreenState();
}

class _ServiceReadinessScreenState extends State<ServiceReadinessScreen> {
  static const services = <String, String>{
    'notifications': 'الإشعارات الداخلية',
    'inbox_receipts': 'إيصالات الإشعارات',
    'bulletins': 'البلاغات النقابية',
    'support': 'التظلمات والدعم',
    'polls': 'الاستطلاعات',
    'coverage': 'خريطة التغطية',
    'printed_qr': 'QR الداخلي للبطاقات',
    'camera_qr': 'QR التحقق بالكاميرا',
    'card_serials': 'الترقيم التسلسلي للبراكنة',
    'payment_proof': 'مرفقات إثبات الدفع',
    'fiscal_close': 'الإقفال المالي',
    'transfers': 'سجل انتقالات المنتسبين',
    'audit_integrity': 'سلامة سجل التدقيق',
  };

  Map<String, bool>? _availability;
  DateTime? _time;
  String? _message;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    if (!mounted || _busy) return;
    setState(() {
      _busy = true;
      _message = null;
      _availability = null;
      _time = null;
    });
    final uid = SupabaseService.user?.id;
    Map<String, bool>? result;
    String? message;
    try {
      if (!ServiceReadinessScreen.allowed) {
        message = 'هذه الشاشة متاحة لمدير النظام فقط.';
      } else if (!CloudConfig.enabled) {
        message = 'الخادم غير مضبوط في نسخة التطبيق هذه.';
      } else if (uid == null ||
          PermissionService.currentUser?.cloudUserId != uid) {
        message = 'جلسة الخادم غير نشطة. سجّل الدخول ثم أعد الفحص.';
      } else {
        final raw = await SupabaseService.client
            .rpc('tam_service_readiness')
            .timeout(const Duration(seconds: 12));
        if (raw is! Map || services.keys.any((key) => raw[key] is! bool)) {
          message = 'الخادم متصل، لكن نتيجة الفحص غير مكتملة.';
        } else {
          result = {for (final key in services.keys) key: raw[key] as bool};
        }
      }
    } on TimeoutException {
      message = 'انتهت مهلة الاتصال بالخادم. تحقّق من الشبكة ثم أعد الفحص.';
    } on PostgrestException catch (error) {
      message = switch (error.code) {
        'PGRST202' || '42883' =>
          'الخادم متصل، لكن خدمة الفحص غير مفعّلة. تحقّق من ملف إعداد التحديث.',
        '42501' => 'الحساب غير مخوّل بفحص الخدمات.',
        'PGRST301' ||
        'PGRST302' ||
        'PGRST303' => 'جلسة الخادم غير صالحة. أعد تسجيل الدخول.',
        _ => 'ردّ الخادم لكنه لم يُكمل الفحص. أعد المحاولة.',
      };
    } catch (_) {
      message =
          'لم نتمكن من الاتصال بالخادم. تحقّق من الإنترنت أو جرّب شبكة أخرى.';
    } finally {
      if (mounted) {
        final sameAccount =
            ServiceReadinessScreen.allowed &&
            SupabaseService.user?.id == uid &&
            (uid == null || PermissionService.currentUser?.cloudUserId == uid);
        setState(() {
          _availability = sameAccount ? result : null;
          _message = sameAccount
              ? message
              : 'جلسة الفحص غير متاحة لهذا الحساب.';
          _time = sameAccount ? DateTime.now() : null;
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final availability = _availability;
    final time = _time;
    return Scaffold(
      appBar: AppBar(
        title: const Text('حالة الخدمات'),
        actions: [
          IconButton(
            onPressed: _busy ? null : _refresh,
            tooltip: 'إعادة الفحص',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: !ServiceReadinessScreen.allowed
          ? const Center(child: Text('هذه الشاشة متاحة لمدير النظام فقط.'))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_busy) const LinearProgressIndicator(),
                if (_message != null)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Text(_message!),
                    ),
                  ),
                if (availability != null) ...[
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.cloud_done_outlined),
                    title: const Text('الخادم متصل'),
                    subtitle: Text(
                      time == null
                          ? 'فحص القراءة فقط'
                          : 'آخر فحص: ' +
                                MaterialLocalizations.of(
                                  context,
                                ).formatTimeOfDay(TimeOfDay.fromDateTime(time)),
                    ),
                  ),
                  const Text(
                    'وجود الخدمة على الخادم لا يؤكد صلاحيتها لكل دور، ولا يعني أن المزامنة اكتملت.',
                  ),
                  const SizedBox(height: 12),
                  for (final service in services.entries)
                    Card(
                      child: ListTile(
                        leading: Icon(
                          availability[service.key] == true
                              ? Icons.check_circle_outline
                              : Icons.info_outline,
                        ),
                        title: Text(service.value),
                        subtitle: Text(
                          availability[service.key] == true
                              ? 'موجودة على الخادم'
                              : 'غير مفعّلة على الخادم',
                        ),
                      ),
                    ),
                ],
              ],
            ),
    );
  }
}
