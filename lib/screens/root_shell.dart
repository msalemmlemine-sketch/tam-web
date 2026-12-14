import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../models/app_role.dart';
import '../services/permission_service.dart';
import '../services/automated_reminder_service.dart';
import '../services/cloud_sync_engine.dart';
import '../services/cloud_realtime_sync.dart';
import '../services/report_service.dart';
import 'fund/fund_screen.dart';
import 'home/dashboard_screen.dart';
import 'members/members_list_screen.dart';
import 'members/member_self_status_screen.dart';
import 'more/more_screen.dart';
import 'reports/union_audit_screen.dart';
import 'subscriptions/subscriptions_screen.dart';

class RootShell extends StatefulWidget {
  const RootShell({super.key});
  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> {
  int _index = 0;
  Timer? _syncTimer;

  @override
  void initState() {
    super.initState();
    if (PermissionService.role == AppRole.auditor) return;
    _initializeAutomatedReminders();
    // يُفرِّغ صف انتظار مزامنة Supabase عند كل فتح للتطبيق (بالإضافة
    // لأي نقطة أخرى مستقبلية كـ"سحب للتحديث"). لا يفعل شيئًا إن لم
    // يكن Supabase مهيَّأ في هذا البناء (انظر CloudConfig.enabled).
    CloudRealtimeSync.instance.start();
    CloudSyncEngine().pushPending();
    _syncTimer = Timer.periodic(const Duration(minutes: 2), (_) => CloudSyncEngine().pushPending());
  }

  Future<void> _initializeAutomatedReminders() async {
    // الإشعارات المحلية المجدولة غير مدعومة في المتصفح.
    if (kIsWeb) return;
    final role = PermissionService.role;
    if (role != AppRole.organizationSecretary && role != AppRole.financeSecretary) {
      return;
    }

    final reminders = AutomatedReminderService.instance;
    await reminders.initialize();

    // في يومي 24 و26 نحسب المتأخرات الفعلية لحظة فتح التطبيق،
    // بدل الاعتماد على بيانات قديمة داخل إشعار مجدول.
    final overdue = await ReportService().overdueReport();
    await reminders.checkAndSendAutomatedReminders(overdue);
  }

  List<_Destination> get _destinations {
    final role = PermissionService.role;
    if (role == AppRole.financeSecretary) {
      return const [
        _Destination('الدفعات', Icons.receipt_long_outlined, Icons.receipt_long, SubscriptionsScreen()),
        _Destination('المزيد', Icons.menu_rounded, Icons.menu_rounded, MoreScreen()),
      ];
    }
    if (role == AppRole.regionalCaptain) {
      return const [_Destination('المزيد', Icons.menu_rounded, Icons.menu_rounded, MoreScreen())];
    }
    if (role == AppRole.member) {
      return const [_Destination('وضعيتي المالية', Icons.account_circle_outlined, Icons.account_circle, MemberSelfStatusScreen())];
    }
    return const [
      _Destination('الرئيسية', Icons.dashboard_outlined, Icons.dashboard, DashboardScreen()),
      _Destination('المنتسبون', Icons.people_alt_outlined, Icons.people_alt, MembersListScreen()),
      _Destination('الاشتراكات', Icons.receipt_long_outlined, Icons.receipt_long, SubscriptionsScreen()),
      _Destination('الصندوق', Icons.account_balance_wallet_outlined, Icons.account_balance_wallet, FundScreen()),
      _Destination('المزيد', Icons.menu_rounded, Icons.menu_rounded, MoreScreen()),
    ];
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (PermissionService.role == AppRole.auditor) {
      return const UnionAuditScreen();
    }
    final destinations = _destinations;
    if (_index >= destinations.length) _index = 0;
    return Scaffold(
      body: IndexedStack(index: _index, children: [for (final d in destinations) d.screen]),
      bottomNavigationBar: destinations.length < 2 ? null : NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: [
          for (final d in destinations) NavigationDestination(icon: Icon(d.icon), selectedIcon: Icon(d.selectedIcon), label: d.label),
        ],
      ),
    );
  }
}

class _Destination {
  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final Widget screen;
  const _Destination(this.label, this.icon, this.selectedIcon, this.screen);
}
