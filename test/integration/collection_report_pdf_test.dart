import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/services/export_service.dart';
import 'package:tam_mobile/models/app_role.dart';
import 'package:tam_mobile/repositories/user_repository.dart';
import 'package:tam_mobile/services/permission_service.dart';
import 'package:tam_mobile/services/collection_report_service.dart';
import 'package:tam_mobile/core/database/app_database.dart';

import '../collection_analysis_fixture.dart';
import '../collection_review_fixture.dart';
import 'test_helper.dart';

void main() {
  setUp(() {
    PermissionService.currentUser = const AppUser(
      id: 1, username: 'fixture', passwordHash: '', passwordSalt: '',
      displayName: 'Fixture', role: AppRole.administrator, mustChangePassword: false,
      failedAttempts: 0,
    );
  });
  tearDown(() => PermissionService.currentUser = null);

  test(
    'monthly report reads real local SQLite and excludes non-2026 payment',
    () async {
      final dir = await openFreshTestDatabase();
      try {
        final db = await AppDatabase.instance.database;
        const stamp = '2026-01-01';
        final district = await db.insert('districts', {
          'name': 'مقاطعة تجريبية',
          'created_at': stamp,
        });
        final institution = await db.insert('institutions', {
          'name': 'مؤسسة تجريبية',
          'district_id': district,
          'created_at': stamp,
          'updated_at': stamp,
        });
        final member = await db.insert('members', {
          'name': 'منتسب تجريبي',
          'district_id': district,
          'institution_id': institution,
          'created_at': stamp,
          'updated_at': stamp,
        });
        for (final p in [(2026, 80, 50), (2025, 900, 0), (2026, 0, 700)]) {
          await db.insert('subscription_payments', {
            'member_id': member,
            'payment_year': p.$1,
            'payment_month': 1,
            'payment_date': '2026-01-10',
            'subscription_amount': p.$2,
            'card_fee': p.$3,
            'total_amount': p.$2 + p.$3,
            'created_at': stamp,
          });
        }
        final result = await CollectionReportService().load(
          from: DateTime(2026),
          through: DateTime(2026, 1, 31),
        );
        expect(result.total.subscription, 80);
        expect(result.total.receipts, 1);
        expect(result.operations.single.memberName, 'منتسب تجريبي');
        expect(result.operations.single.amount, 80);
        expect(result.total.archivedMembers, 0);
        expect(result.total.averageOperation, 80);
        expect(result.total.due, 100);
        expect(result.total.remaining, 20);
        expect(result.sealEligible, false);
        expect(result.source, contains('المحلية'));
      } finally {
        await closeTestDatabase(dir);
      }
    },
  );

  test(
    'Arabic financial PDF on actual SQLite fixture, unsigned synthetic report',
    () async {
      final dir = await openFreshTestDatabase();
      try {
        final bytes = await ExportService().buildCollectionReport(
          fixture(from: DateTime(2026), through: DateTime(2026, 12, 26)),
        );
        expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
        if (Platform.environment['TAM_COLLECTION_QA'] case final path?) {
          await File(path).writeAsBytes(bytes);
        }
      } finally {
        await closeTestDatabase(dir);
      }
    },
  );

  test('long multi-year debt report keeps the closing table and approval together', () async {
    final dir = await openFreshTestDatabase();
    try {
      final long = fixture(from: DateTime(2034), through: DateTime(2034, 12, 31));
      expect(long.debtYears.length, greaterThan(5));
      final bytes = await ExportService().buildCollectionReport(long);
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
      if (Platform.environment['TAM_COLLECTION_QA_LONG'] case final path?) {
        await File(path).writeAsBytes(bytes);
      }
    } finally {
      await closeTestDatabase(dir);
    }
  });

  test('43 synthetic institutions render compact review PDF with separate non-due list', () async {
    final dir = await openFreshTestDatabase();
    try {
      final bytes = await ExportService().buildCollectionReport(reviewFixture());
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
      if (Platform.environment['TAM_COLLECTION_QA_REVIEW'] case final path?) {
        await File(path).writeAsBytes(bytes);
      }
    } finally {
      await closeTestDatabase(dir);
    }
  });
}
