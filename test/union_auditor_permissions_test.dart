import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/models/app_role.dart';

void main() {
  test('auditor gains only the two viewing permissions', () {
    expect(AppRoleX.fromKey('auditor'), AppRole.auditor);
    expect(Permission.values.where((p) => RolePermissions.can(AppRole.auditor, p)),
        unorderedEquals([Permission.viewReports, Permission.viewAnalytics]));
  });
}
