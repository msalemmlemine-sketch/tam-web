import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/database/app_database.dart';
import '../../models/app_role.dart';
import '../../models/payment_method.dart';
import '../../services/permission_service.dart';
import '../../services/statement_reconciliation.dart';

typedef StatementLookup = Future<List<RecordedTransfer>> Function(
  String provider,
  List<String> references,
);

class StatementPreviewScreen extends StatefulWidget {
  const StatementPreviewScreen({super.key, this.lookup});

  final StatementLookup? lookup;

  static (int, String?)? get userKey {
    final user = PermissionService.currentUser;
    return user == null ? null : (user.id, user.cloudUserId);
  }

  static bool get allowed {
    final user = PermissionService.currentUser;
    return user != null &&
        user.isActive &&
        !user.mustChangePassword &&
        (user.role == AppRole.administrator ||
            user.role == AppRole.financeSecretary) &&
        PermissionService.can(Permission.viewReports);
  }

  @override
  State<StatementPreviewScreen> createState() => _StatementPreviewState();
}

class _StatementPreviewState extends State<StatementPreviewScreen> {
  String _provider = PaymentMethod.bankily.key;
  bool _busy = false;
  (int, String?)? _resultOwner;
  String? _error;
  List<StatementRow> _rows = const [];
  List<StatementMatch> _matches = const [];

  Future<void> _preview() async {
    if (_busy || !StatementPreviewScreen.allowed) return;
    final owner = StatementPreviewScreen.userKey;
    final provider = _provider;
    setState(() {
      _busy = true;
      _error = null;
      _rows = const [];
      _matches = const [];
    });
    bool authorized() =>
        mounted &&
        StatementPreviewScreen.allowed &&
        StatementPreviewScreen.userKey == owner;
    try {
      final pick = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['csv', 'xlsx'],
      );
      if (!authorized() || pick.isEmpty) return;
      final file = pick.single;
      final name = file.name.toLowerCase();
      if ((!name.endsWith('.csv') && !name.endsWith('.xlsx')) ||
          await file.length() > 500000) {
        throw const FormatException('file');
      }
      if (!authorized()) return;
      final bytes = await file.readAsBytes();
      if (bytes.length > 500000) throw const FormatException('size');
      if (!authorized()) return;
      final statement = name.endsWith('.xlsx')
          ? parseTransferWorkbook(bytes)
          : parseTransferStatement(utf8.decode(bytes));
      if (!authorized()) return;
      final refs = statement.map((row) => row.reference).toSet().toList();
      final lookup = widget.lookup;
      final transfers = lookup == null
          ? await _localTransfers(provider, refs, authorized)
          : await lookup(provider, refs);
      if (!authorized()) return;
      setState(() {
        _resultOwner = owner;
        _rows = statement;
        _matches = matchTransferStatement(provider, statement, transfers);
      });
    } on FormatException {
      if (authorized()) {
        setState(() => _error =
            'ملف غير صالح: استخدم CSV أو Excel بالأعمدة reference,date,amount.');
      }
    } catch (_) {
      if (authorized()) {
        setState(() => _error = 'تعذّرت قراءة الملف أو مقارنة السجلات.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<List<RecordedTransfer>> _localTransfers(
    String provider,
    List<String> refs,
    bool Function() authorized,
  ) async {
    final database = await AppDatabase.instance.database;
    if (!authorized()) return [];
    final transfers = <RecordedTransfer>[];
    for (var offset = 0; offset < refs.length; offset += 200) {
      if (!authorized()) return [];
      final group = refs.skip(offset).take(200).toList();
      final placeholders = List.filled(group.length, '?').join(',');
      final existing = await database.rawQuery(
        'SELECT payment_reference,payment_date,total_amount '
        'FROM subscription_payments WHERE voided_at IS NULL AND payment_method=? '
        'AND UPPER(TRIM(payment_reference)) IN ($placeholders) LIMIT 5001',
        [provider, ...group],
      );
      if (existing.length > 5000) throw StateError('cap');
      for (final item in existing) {
        transfers.add(RecordedTransfer(
          provider,
          item['payment_reference'] as String,
          ((item['payment_date'] as String?) ?? '').split('T').first,
          statementMinor('${item['total_amount']}') ?? -1,
        ));
      }
    }
    return transfers;
  }

  String _status(StatementMatch value) => switch (value) {
        StatementMatch.exact => 'مطابقة في السجل المحلي',
        StatementMatch.missing => 'لم يظهر المرجع في السجل المحلي',
        StatementMatch.conflict => 'اختلاف التاريخ أو المبلغ، أو أكثر من حركة',
        StatementMatch.duplicate => 'مرجع مكرّر في الكشف',
      };

  @override
  Widget build(BuildContext context) {
    final canView = StatementPreviewScreen.allowed;
    final isOwner = _resultOwner == StatementPreviewScreen.userKey;
    return Scaffold(
      appBar: AppBar(title: const Text('مطابقة كشف التحويلات')),
      body: !canView
          ? const Center(child: Text('لا توجد صلاحية.'))
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: 1 + (isOwner ? _rows.length : 0),
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                            'معاينة محلية فقط. لا تُسجّل دفعات ولا يُرفع الملف. '
                            'حدّث المزامنة أولًا إن كان السجل المحلي قديمًا.'),
                        const SizedBox(height: 8),
                        const Text(
                            'CSV موحّد: reference,date,amount • التاريخ YYYY-MM-DD • المبلغ بالأوقية.'),
                        DropdownButtonFormField<String>(
                          initialValue: _provider,
                          decoration:
                              const InputDecoration(labelText: 'جهة التحويل'),
                          items: [
                            for (final method in PaymentMethod.all)
                              if (method.key != PaymentMethod.cash.key)
                                DropdownMenuItem(
                                    value: method.key,
                                    child: Text(method.label))
                          ],
                          onChanged: _busy
                              ? null
                              : (value) {
                                  if (value == null) return;
                                  setState(() {
                                    _provider = value;
                                    _rows = const [];
                                    _matches = const [];
                                    _error = null;
                                  });
                                },
                        ),
                        FilledButton.icon(
                            onPressed: _busy ? null : _preview,
                            icon: const Icon(Icons.file_open_outlined),
                            label: const Text('اختر كشف CSV أو Excel')),
                        if (_busy) const LinearProgressIndicator(),
                        if (_error != null) Text(_error!),
                        if (isOwner && _matches.isNotEmpty)
                          for (final status in StatementMatch.values)
                            Text(
                                '${_status(status)}: ${_matches.where((m) => m == status).length}'),
                      ]);
                }
                final row = _rows[i - 1];
                return ListTile(
                  title: Text(row.reference),
                  subtitle: Text(
                      '${row.date} • ${(row.minor / 100).toStringAsFixed(2)} أوقية'),
                  trailing: SizedBox(
                      width: 115, child: Text(_status(_matches[i - 1]))),
                );
              },
            ),
    );
  }
}
