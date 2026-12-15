import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/file_delivery.dart';

import '../../models/subscription_payment.dart';
import '../../services/export_service.dart';
import '../../services/payment_receipt_service.dart';

import '../../services/in_app_notification_service.dart';
import '../../services/permission_service.dart';
import '../../services/supabase_service.dart';

const _unavailable = 'مركز الإشعارات غير متاح الآن. حاول مرة أخرى لاحقًا.';

String? _activeInboxUser() {
  final user = PermissionService.currentUser;
  if (user == null || !user.isActive || user.mustChangePassword) return null;
  final cloudId = SupabaseService.user?.id;
  return user.cloudUserId == cloudId ? cloudId : null;
}

class InAppInboxTile extends StatefulWidget {
  const InAppInboxTile({super.key});

  @override
  State<InAppInboxTile> createState() => _InAppInboxTileState();
}

class _InAppInboxTileState extends State<InAppInboxTile> {
  final _service = InAppNotificationService();
  String? _user;
  StreamSubscription<Object?>? _auth;
  int _count = 0;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _user = _activeInboxUser();
    if (SupabaseService.session != null) {
      _auth = SupabaseService.client.auth.onAuthStateChange.listen((_) {
        final next = _activeInboxUser();
        if (!mounted || next == _user) return;
        setState(() {
          _generation++;
          _user = next;
          _count = 0;
        });
        unawaited(_refresh());
      });
    }
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final user = _user;
    final generation = ++_generation;
    if (user == null) return;
    int count;
    try {
      count = await _service.unreadCount();
    } catch (_) {
      count = 0; // Old servers need not have the inbox migration yet.
    }
    if (!mounted || user != _activeInboxUser() || generation != _generation) {
      return;
    }
    setState(() => _count = count);
  }

  @override
  void dispose() {
    unawaited(_auth?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_user == null || _activeInboxUser() != _user) {
      return const SizedBox.shrink();
    }
    return Card(
      child: ListTile(
        leading: Badge(
          isLabelVisible: _count > 0,
          label: Text(_count > 99 ? '99+' : '$_count'),
          child: const Icon(Icons.notifications_outlined),
        ),
        title: const Text('مركز الإشعارات'),
        subtitle: _count > 0 ? Text('$_count غير مقروءة') : null,
        onTap: () async {
          await Navigator.of(context).push<void>(
            MaterialPageRoute(builder: (_) => const InAppInboxScreen()),
          );
          if (mounted) await _refresh();
        },
      ),
    );
  }
}

enum _InboxFilter {
  all('الكل'),
  unread('غير المقروءة'),
  financial('مالية'),
  reminders('تذكيرات الاشتراك'),
  notices('تعميمات نقابية'),
  replies('ردود إدارية');

  const _InboxFilter(this.label);
  final String label;

  bool matches(InAppNotification item) => switch (this) {
    _InboxFilter.all => true,
    _InboxFilter.unread => !item.isRead,
    _InboxFilter.financial =>
      item.kind == InAppNotificationKind.paymentRecorded ||
          item.kind == InAppNotificationKind.receiptReady,
    _InboxFilter.reminders =>
      item.kind == InAppNotificationKind.arrearsReminder,
    _InboxFilter.notices => item.kind == InAppNotificationKind.unionNotice,
    _InboxFilter.replies =>
      item.kind == InAppNotificationKind.administrativeReply,
  };
}

class InAppInboxScreen extends StatefulWidget {
  const InAppInboxScreen({super.key});

  @override
  State<InAppInboxScreen> createState() => _InAppInboxScreenState();
}

class _InAppInboxScreenState extends State<InAppInboxScreen> {
  final _service = InAppNotificationService();
  late final String? _owner;
  StreamSubscription<Object?>? _auth;
  List<InAppNotification> _items = const [];
  _InboxFilter _filter = _InboxFilter.all;
  int _generation = 0;
  bool _loading = false;
  bool _error = false;
  bool _closed = false;
  bool _marking = false;
  bool _exporting = false;

  bool get _sameUser =>
      !_closed && _owner != null && _owner == _activeInboxUser();

  @override
  void initState() {
    super.initState();
    _owner = _activeInboxUser();
    if (_owner != null) {
      _auth = SupabaseService.client.auth.onAuthStateChange.listen((_) {
        if (!mounted || _sameUser || _closed) return;
        setState(() {
          _generation++;
          _closed = true;
          _items = const [];
        });
      });
      unawaited(_refresh());
    }
  }

  Future<void> _refresh() async {
    if (!_sameUser) return;
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = false;
    });
    try {
      final items = await _service.latest();
      if (!mounted || !_sameUser || generation != _generation) return;
      setState(() {
        _items = items;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || !_sameUser || generation != _generation) return;
      setState(() {
        _items = const [];
        _loading = false;
        _error = true;
      });
    }
  }

  Future<void> _exportOwnedReceipt(InAppNotification item) async {
    if (!_sameUser ||
        _exporting ||
        item.kind != InAppNotificationKind.receiptReady)
      return;
    setState(() => _exporting = true);
    try {
      final result = await SupabaseService.client.rpc(
        'tam_my_inbox_receipt',
        params: {'p_notice': item.id},
      );
      if (!mounted || !_sameUser) return;
      if (result is! Map) throw StateError('Receipt unavailable');
      final receipt = PaymentReceipt(
        payment: SubscriptionPayment.fromMap(
          Map<String, Object?>.from(result['payment'] as Map),
        ),
        receiptNumber: result['receipt_number'] as String,
        memberName: result['member_name'] as String,
        balanceAsOf: DateTime.parse(result['issued_at'] as String).toUtc(),
        remainingDebt: (result['remaining_debt'] as num?)?.toInt(),
        collectionPhone: result['collection_phone'] as String?,
      );
      final bytes = await ExportService().paymentReceiptPdf(receipt);
      if (!mounted ||
          !_sameUser ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed)
        return;
      await deliverFile(receipt.fileName, bytes);
      if (mounted && _sameUser) await _markRead(item);
    } catch (_) {
      if (mounted && _sameUser) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'الوصل غير متاح الآن. تأكّد من الاتصال وأن الدفعة لم تُلغ.',
            ),
          ),
        );
      }
    } finally {
      if (mounted && _sameUser) setState(() => _exporting = false);
    }
  }

  Future<void> _markRead(InAppNotification item) async {
    if (!_sameUser || item.isRead || _marking) return;
    setState(() => _marking = true);
    try {
      final success = await _service.markRead(item.id);
      if (!mounted || !_sameUser) return;
      if (!success) throw StateError('read not confirmed');
      await _refresh();
    } catch (_) {
      if (mounted && _sameUser) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تعذّر تحديث حالة الإشعار.')),
        );
      }
    } finally {
      if (mounted && _sameUser) setState(() => _marking = false);
    }
  }

  @override
  void dispose() {
    unawaited(_auth?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('مركز الإشعارات')),
      body: !_sameUser
          ? const Center(child: Text('يلزم حساب سحابي نشط لعرض الإشعارات.'))
          : _error
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(_unavailable),
                  TextButton(
                    onPressed: _refresh,
                    child: const Text('إعادة المحاولة'),
                  ),
                ],
              ),
            )
          : RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(16),
                children: [
                  DropdownButtonFormField<_InboxFilter>(
                    initialValue: _filter,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'نوع الإشعار'),
                    items: [
                      for (final filter in _InboxFilter.values)
                        DropdownMenuItem(
                          value: filter,
                          child: Text(filter.label),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) setState(() => _filter = value);
                    },
                  ),
                  if (_loading) const LinearProgressIndicator(),
                  if (!_loading && !_items.any(_filter.matches))
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: Text('لا توجد إشعارات هنا.')),
                    ),
                  for (final item in _items.where(_filter.matches))
                    ListTile(
                      leading: Icon(
                        item.isRead
                            ? Icons.mark_email_read_outlined
                            : Icons.markunread_outlined,
                      ),
                      title: Text(item.kind.arabicTitle),
                      subtitle: Text(
                        MaterialLocalizations.of(context)
                            .formatMediumDate(item.createdAt.toLocal()),
                      ),
                      trailing: item.kind == InAppNotificationKind.receiptReady
                          ? IconButton(
                              icon: const Icon(Icons.picture_as_pdf_outlined),
                              tooltip: 'عرض خيارات حفظ الوصل PDF',
                              onPressed: _exporting
                                  ? null
                                  : () => _exportOwnedReceipt(item),
                            )
                          : item.isRead
                          ? const Text('مقروء')
                          : null,
                      onTap: _marking || item.isRead
                          ? null
                          : () => _markRead(item),
                    ),
                ],
              ),
            ),
    );
  }
}
