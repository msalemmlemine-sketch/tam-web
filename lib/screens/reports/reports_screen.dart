import 'package:flutter/material.dart';

import '../fund/fund_screen.dart';
import 'institutions_report_screen.dart';
import 'collection_analysis_screen.dart';
import '../../models/app_role.dart';
import '../../services/permission_service.dart';
import 'members_report_screen.dart';
import 'overdue_report_screen.dart';
import 'payments_report_screen.dart';

class ReportsScreen extends StatelessWidget {
  const ReportsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('التقارير والتحليلات')),
      body: ListView(
        children: [
          if (PermissionService.currentUser?.isActive == true &&
              PermissionService.can(Permission.viewReports) &&
              PermissionService.can(Permission.exportLists))
            ListTile(
              leading: const Icon(Icons.analytics_outlined),
              title: const Text('التقرير المالي التحليلي للاشتراكات'),
              subtitle: const Text('التحصيل، المقاطعات، المؤسسات والديون منذ 2026'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const CollectionAnalysisScreen()),
              ),
            ),

          ListTile(
            leading: const Icon(Icons.people_outline),
            title: const Text('تقرير المنتسبين'),
            subtitle: const Text('قائمة كاملة قابلة للتصفية والتصدير'),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const MembersReportScreen()),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.warning_amber_outlined),
            title: const Text('تقرير المتأخرات'),
            subtitle: const Text('المنتسبون الذين عليهم رصيد متبقٍّ'),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const OverdueReportScreen()),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.receipt_long_outlined),
            title: const Text('كشف الدفعات'),
            subtitle: const Text('الفترة وطريقة الدفع وتصدير الكشف'),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const PaymentsReportScreen()),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.business_outlined),
            title: const Text('تقرير المؤسسات والتحليل'),
            subtitle: const Text(
              'الطاقم، TAM، النقابات الأخرى، غير النقابيين ونسب الانتساب',
            ),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => const InstitutionsReportScreen(),
              ),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.account_balance_wallet_outlined),
            title: const Text('تقرير الصندوق'),
            subtitle: const Text('الرصيد السنوي المرحّل + المصاريف'),
            onTap: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const FundScreen())),
          ),
        ],
      ),
    );
  }
}
