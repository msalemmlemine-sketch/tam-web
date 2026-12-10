import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import '../models/app_role.dart';
import '../services/permission_service.dart';
import '../services/auth_service.dart';
import 'auth_gate.dart';
import '../services/automated_reminder_service.dart';
import '../services/cloud_sync_engine.dart';
import '../services/cloud_realtime_sync.dart';
import '../services/report_service.dart';
import 'fund/fund_screen.dart';
import 'home/dashboard_screen.dart';
import 'members/members_list_screen.dart';
import 'members/member_self_status_screen.dart';
import 'more/more_screen.dart';
import 'subscriptions/subscriptions_screen.dart';

class RootShell extends StatefulWidget {
  const RootShell({super.key});
  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> {
  int _index = 0;
  int _dashboardRefresh = 0;
  int _paymentsRefresh = 0;
  int _fundRefresh = 0;
  Timer? _syncTimer;
  bool _refreshingSession = false;

  @override
  void initState() {
    super.initState();
    _initializeAutomatedReminders();
    // يُفرِّغ صف انتظار مزامنة Supabase عند كل فتح للتطبيق (بالإضافة
    // لأي نقطة أخرى مستقبلية كـ"سحب للتحديث"). لا يفعل شيئًا إن لم
    // يكن Supabase مهيَّأ في هذا البناء (انظر CloudConfig.enabled).
    CloudRealtimeSync.instance.start();
    unawaited(_initialPaymentSync());
    _syncTimer = Timer.periodic(
      const Duration(minutes: 2),
      (_) => _refreshSession(),
    );
  }

  Future<void> _refreshSession() async {
    if (_refreshingSession) return;
    _refreshingSession = true;
    final previous = PermissionService.currentUser;
    final auth = AuthService();
    try {
      final user = await auth.currentUser();
      if (!mounted) return;
      if (user == null) await auth.logout();
      if (!mounted) return;
      if (user == null ||
          user.role != previous?.role ||
          user.mustChangePassword) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const AuthGate()),
          (_) => false,
        );
        return;
      }
      await _syncPaymentViews();
    } catch (_) {
      // The app does not authorize cached privileged use if verification fails.
      if (mounted) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const AuthGate()),
          (_) => false,
        );
      }
    } finally {
      _refreshingSession = false;
    }
  }

  Future<void> _initialPaymentSync() async {
    try {
      await _syncPaymentViews();
    } catch (_) {
      // The existing sync-status screen exposes cloud failures.
    }
  }

  Future<void> _syncPaymentViews() async {
    final result = await CloudSyncEngine().pushPending();
    if (mounted && (result.pulled > 0 || result.pushed > 0)) {
      setState(() {
        _dashboardRefresh++;
        _paymentsRefresh++;
        _fundRefresh++;
      });
    }
  }

  Future<void> _initializeAutomatedReminders() async {
    if (kIsWeb) return;
    final role = PermissionService.role;
    if (role != AppRole.organizationSecretary &&
        role != AppRole.financeSecretary) {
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
      return [
        _Destination(
          'الدفعات',
          Icons.receipt_long_outlined,
          Icons.receipt_long,
          SubscriptionsScreen(refreshVersion: _paymentsRefresh),
        ),
        const _Destination(
          'المزيد',
          Icons.menu_rounded,
          Icons.menu_rounded,
          MoreScreen(),
        ),
      ];
    }
    if (role == AppRole.regionalCaptain) {
      return const [
        _Destination(
          'المزيد',
          Icons.menu_rounded,
          Icons.menu_rounded,
          MoreScreen(),
        ),
      ];
    }
    if (role == AppRole.member) {
      return const [
        _Destination(
          'وضعيتي',
          Icons.account_circle_outlined,
          Icons.account_circle,
          MemberSelfStatusScreen(),
        ),
        _Destination(
          'حسابي',
          Icons.manage_accounts_outlined,
          Icons.manage_accounts,
          MoreScreen(),
        ),
      ];
    }
    return [
      _Destination(
        'الرئيسية',
        Icons.dashboard_outlined,
        Icons.dashboard,
        DashboardScreen(refreshVersion: _dashboardRefresh),
      ),
      const _Destination(
        'المنتسبون',
        Icons.people_alt_outlined,
        Icons.people_alt,
        MembersListScreen(),
      ),
      _Destination(
        'الدفعات',
        Icons.receipt_long_outlined,
        Icons.receipt_long,
        SubscriptionsScreen(refreshVersion: _paymentsRefresh),
      ),
      _Destination(
        'الصندوق',
        Icons.account_balance_wallet_outlined,
        Icons.account_balance_wallet,
        FundScreen(refreshVersion: _fundRefresh),
      ),
      const _Destination(
        'المزيد',
        Icons.menu_rounded,
        Icons.menu_rounded,
        MoreScreen(),
      ),
    ];
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final destinations = _destinations;
    if (_index >= destinations.length) _index = 0;
    final narrow = MediaQuery.sizeOf(context).width < 350;
    final largeLabels = MediaQuery.textScalerOf(context).scale(12) > 15;
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: [for (final d in destinations) d.screen],
      ),
      bottomNavigationBar: destinations.length < 2
          ? null
          : NavigationBar(
              selectedIndex: _index,
              labelBehavior: narrow || largeLabels
                  ? NavigationDestinationLabelBehavior.alwaysHide
                  : NavigationDestinationLabelBehavior.alwaysShow,
              onDestinationSelected: (i) {
                if (i == _index) return;
                setState(() {
                  _index = i;
                  final screen = destinations[i].screen;
                  if (screen is DashboardScreen) _dashboardRefresh++;
                  if (screen is SubscriptionsScreen) _paymentsRefresh++;
                  if (screen is FundScreen) _fundRefresh++;
                });
              },
              destinations: [
                for (final d in destinations)
                  NavigationDestination(
                    icon: Icon(d.icon),
                    selectedIcon: Icon(d.selectedIcon),
                    label: d.label,
                    tooltip: d.label,
                  ),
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
