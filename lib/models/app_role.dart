enum AppRole {
  organizationSecretary,
  financeSecretary,
  regionalCaptain,
  administrator,
  member,
  auditor,
}

extension AppRoleX on AppRole {
  String get key => switch (this) {
        AppRole.organizationSecretary => 'organization_secretary',
        AppRole.financeSecretary => 'finance_secretary',
        AppRole.regionalCaptain => 'regional_captain',
        AppRole.administrator => 'administrator',
        AppRole.member => 'member',
        AppRole.auditor => 'auditor',
      };

  String get label => switch (this) {
        AppRole.organizationSecretary => 'أمين التنظيم',
        AppRole.financeSecretary => 'أمين المالية',
        AppRole.regionalCaptain => 'النقيب الجهوي',
        AppRole.administrator => 'مدير النظام',
        AppRole.member => 'منتسب',
        AppRole.auditor => 'مراقب عام (قراءة فقط)',
      };

  // A cloud auditor is a linked member with the explicit server flag.
  static AppRole fromCloudProfile(Map<String, dynamic> profile) =>
      switch (profile['role']) {
        'member' when profile['is_union_auditor'] == true => AppRole.auditor,
        'organization_secretary' => AppRole.organizationSecretary,
        'finance_secretary' => AppRole.financeSecretary,
        'regional_captain' => AppRole.regionalCaptain,
        'administrator' || 'admin' => AppRole.administrator,
        _ => AppRole.member,
      };

  static AppRole fromKey(String? key) => switch (key) {
        'organization_secretary' => AppRole.organizationSecretary,
        'finance_secretary' => AppRole.financeSecretary,
        'regional_captain' => AppRole.regionalCaptain,
        'administrator' => AppRole.administrator,
        'member' => AppRole.member,
        'auditor' => AppRole.auditor,
        _ => AppRole.organizationSecretary,
      };
}

enum Permission {
  manageMembers,
  freezeMembers,
  deleteMembers,
  viewReports,
  viewAnalytics,
  addPayments,
  editPayments,
  deletePayments,
  manageInstitutions,
  editInstitutionStats,
  manageFund,
  exportLists,
  importData,
  manageSettings,
}

class RolePermissions {
  static bool can(AppRole role, Permission permission) {
    if (role == AppRole.administrator) return true;
    return switch (role) {
      AppRole.organizationSecretary => const {
          Permission.manageMembers,
          Permission.freezeMembers,
          Permission.deleteMembers,
          Permission.viewReports,
          Permission.viewAnalytics,
          Permission.addPayments,
          Permission.editPayments,
          Permission.deletePayments,
          Permission.manageInstitutions,
          Permission.editInstitutionStats,
          Permission.manageFund,
          Permission.exportLists,
          Permission.importData,
        }.contains(permission),
      AppRole.financeSecretary => const {
          Permission.addPayments,
          Permission.editPayments,
          Permission.viewReports,
          Permission.viewAnalytics,
          Permission.exportLists,
        }.contains(permission),
      AppRole.regionalCaptain => const {
          Permission.viewReports,
          Permission.viewAnalytics,
          Permission.exportLists,
          // وفق المواصفة: المنسق/النقيب الجهوي يعدّل الطواقم وإحصائيات
          // المؤسسات، لكن لا يضيف أو يحذف مؤسسات (ذاك محصور بأمين
          // التنظيم/المدير عبر Permission.manageInstitutions).
          Permission.editInstitutionStats,
        }.contains(permission),
      AppRole.administrator => true,
      AppRole.member => false,
      AppRole.auditor => permission == Permission.viewReports ||
          permission == Permission.viewAnalytics,
    };
  }
}
