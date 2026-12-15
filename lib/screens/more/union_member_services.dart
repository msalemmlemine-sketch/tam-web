import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../models/app_role.dart';
import '../../services/permission_service.dart';
import '../../services/supabase_service.dart';

typedef _Row = Map<String, dynamic>;

String? _account() {
  final app = PermissionService.currentUser;
  final cloudId = SupabaseService.user?.id;
  return cloudId != null &&
          app?.cloudUserId == cloudId &&
          app?.isActive == true &&
          app?.mustChangePassword == false
      ? cloudId
      : null;
}

String _id() {
  final rng = Random.secure();
  final bytes = List.generate(16, (_) => rng.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final hex = bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

enum _Section {
  bulletins('البلاغات والاجتماعات', Icons.campaign_outlined),
  tickets('التظلمات والدعم', Icons.support_agent_outlined),
  polls('الاستطلاعات الاستشارية', Icons.poll_outlined);

  const _Section(this.label, this.icon);
  final String label;
  final IconData icon;
}

class UnionMemberServicesTile extends StatelessWidget {
  const UnionMemberServicesTile({super.key});

  @override
  Widget build(BuildContext context) {
    if (_account() == null) return const SizedBox.shrink();
    return Card(
      child: Column(
        children: [
          for (final section in _Section.values)
            ListTile(
              leading: Icon(section.icon),
              trailing: const Icon(Icons.chevron_right),
              title: Text(section.label),
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => _UnionPage(section: section)),
              ),
            ),
        ],
      ),
    );
  }
}

class _UnionPage extends StatefulWidget {
  const _UnionPage({required this.section, this.detail});

  final _Section section;
  final _Row? detail;

  @override
  State<_UnionPage> createState() => _UnionPageState();
}

class _UnionPageState extends State<_UnionPage> {
  late final String? _owner;
  late Future<List<_Row>> _data;
  StreamSubscription<Object?>? _auth;
  bool _closed = false;
  bool _busy = false;
  int? _selected;
  ModalRoute<Object?>? _openDialog;

  bool get _eligible => !_closed && _owner != null && _owner == _account();
  bool get _staff => const {
    AppRole.administrator,
    AppRole.organizationSecretary,
  }.contains(PermissionService.role);

  @override
  void initState() {
    super.initState();
    _owner = _account();
    if (_owner != null) {
      _auth = SupabaseService.client.auth.onAuthStateChange.listen((_) {
        if (mounted && !_eligible && !_closed) {
          setState(() {
            _closed = true;
            _data = Future.value(const []);
          });
          final dialog = _openDialog;
          if (dialog != null && dialog.isActive) {
            dialog.navigator?.removeRoute(dialog);
          }
        }
      });
    }
    _data = _load();
  }

  @override
  void dispose() {
    unawaited(_auth?.cancel());
    super.dispose();
  }

  Future<List<_Row>> _load() async {
    if (!_eligible) return const [];
    final db = SupabaseService.client;
    final detail = widget.detail;
    final List<_Row> rows;
    switch (widget.section) {
      case _Section.bulletins:
        rows = await db
            .from('union_bulletins')
            .select('id,kind,title,body,meeting_at')
            .order('published_at', ascending: false)
            .limit(100);
      case _Section.tickets:
        rows = detail == null
            ? await db
                  .from('union_support_tickets')
                  .select('id,subject,description,status')
                  .order('updated_at', ascending: false)
                  .limit(100)
            : await db
                  .from('union_support_replies')
                  .select('id,from_staff,body,created_at')
                  .eq('ticket_id', detail['id'])
                  .order('created_at', ascending: true)
                  .limit(200);
      case _Section.polls:
        rows = detail == null
            ? await db
                  .from('union_advisory_polls')
                  .select('id,question,closes_at')
                  .order('opens_at', ascending: false)
                  .limit(100)
            : await db
                  .from('union_advisory_poll_options')
                  .select('display_order,label')
                  .eq('poll_id', detail['id'])
                  .order('display_order', ascending: true)
                  .limit(10);
        if (detail != null) {
          final results = await db.rpc(
            'get_union_advisory_poll_results',
            params: {'p_poll': detail['id']},
          );
          final counts = {
            for (final row in (results as List).cast<_Row>())
              row['display_order']: row['vote_count'],
          };
          for (final row in rows) {
            if (counts.containsKey(row['display_order'])) {
              row['vote_count'] = counts[row['display_order']];
            }
          }
        }
    }
    return _eligible ? rows : const [];
  }

  Future<void> _reload() async {
    if (!_eligible) return;
    final next = _load();
    setState(() => _data = next);
    try {
      await next;
    } catch (_) {
      /* FutureBuilder owns error rendering. */
    }
  }

  Future<Object?> _rpc(String name, _Row args) async {
    if (!_eligible) throw StateError('Session unavailable');
    final result = await SupabaseService.client.rpc(name, params: args);
    if (!_eligible) throw StateError('Session unavailable');
    return result;
  }

  void _message(String text) {
    if (mounted && _eligible) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _form(
    String title,
    List<({String label, int length})> fields,
    Future<void> Function(String id, List<String> values) submit, {
    bool withMeetingTime = false,
    String dateLabel = 'اختر تاريخ ووقت الاجتماع',
    Future<void> Function(String id, List<String> values, DateTime date)?
    submitMeeting,
  }) async {
    if (!_eligible) return;
    final key = _id();
    final controllers = fields.map((_) => TextEditingController()).toList();
    var pending = false;
    String? error;
    DateTime? meeting;
    try {
      final saved = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialog) {
          _openDialog = ModalRoute.of(dialog);
          return StatefulBuilder(
            builder: (context, refresh) => AlertDialog(
              title: Text(title),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < fields.length; i++)
                      TextField(
                        controller: controllers[i],
                        enabled: !pending && _eligible,
                        maxLength: fields[i].length,
                        maxLines: fields[i].length > 240 ? 4 : 1,
                        decoration: InputDecoration(labelText: fields[i].label),
                      ),
                    if (withMeetingTime)
                      TextButton(
                        onPressed: pending
                            ? null
                            : () async {
                                final now = DateTime.now();
                                final date = await showDatePicker(
                                  context: context,
                                  initialDate: now,
                                  firstDate: now,
                                  lastDate: DateTime(now.year + 5),
                                );
                                if (date == null || !context.mounted) return;
                                final time = await showTimePicker(
                                  context: context,
                                  initialTime: TimeOfDay.now(),
                                );
                                if (time == null || !context.mounted) return;
                                refresh(
                                  () => meeting = DateTime(
                                    date.year,
                                    date.month,
                                    date.day,
                                    time.hour,
                                    time.minute,
                                  ),
                                );
                              },
                        child: Text(
                          meeting == null
                              ? dateLabel
                              : MaterialLocalizations.of(context)
                                    .formatMediumDate(meeting!),
                        ),
                      ),
                    if (error != null) Text(error!),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: pending ? null : () => Navigator.pop(dialog),
                  child: const Text('إلغاء'),
                ),
                FilledButton(
                  onPressed: pending || !_eligible
                      ? null
                      : () async {
                          final values = controllers
                              .map((c) => c.text.trim())
                              .toList();
                          if (values.any((value) => value.isEmpty) ||
                              (withMeetingTime && meeting == null)) {
                            refresh(() => error = 'أكمل الحقول المطلوبة.');
                            return;
                          }
                          refresh(() {
                            pending = true;
                            error = null;
                          });
                          try {
                            if (withMeetingTime) {
                              await submitMeeting!(key, values, meeting!);
                            } else {
                              await submit(key, values);
                            }
                            if (dialog.mounted) Navigator.pop(dialog, true);
                          } catch (_) {
                            if (dialog.mounted) {
                              refresh(() {
                                pending = false;
                                error = 'لم يؤكد الخادم الحفظ. حاول مرة أخرى.';
                              });
                            }
                          }
                        },
                  child: const Text('حفظ'),
                ),
              ],
            ),
          );
        },
      );
      if (saved == true && mounted && _eligible) await _reload();
    } finally {
      _openDialog = null;
      for (final controller in controllers) {
        controller.dispose();
      }
    }
  }

  Future<void> _bulletin(bool meeting) => _form(
    meeting ? 'إعلان اجتماع' : 'نشر بلاغ',
    const [(label: 'العنوان', length: 140), (label: 'النص', length: 4000)],
    (id, v) async => _publish(id, v, null),
    withMeetingTime: meeting,
    submitMeeting: _publish,
  );

  Future<void> _publish(String id, List<String> v, DateTime? meeting) async {
    await _rpc('publish_union_bulletin', {
      'p_id': id,
      'p_title': v[0],
      'p_body': v[1],
      'p_kind': meeting == null ? 'announcement' : 'meeting',
      'p_meeting_at': meeting?.toUtc().toIso8601String(),
    });
  }

  Future<void> _newPoll() {
    final started = DateTime.now().toUtc();
    return _form(
      'استطلاع استشاري جديد',
      const [
        (label: 'السؤال', length: 240),
        (label: 'الخيار الأول', length: 140),
        (label: 'الخيار الثاني', length: 140),
      ],
      (_, __) async {},
      withMeetingTime: true,
      dateLabel: 'اختر تاريخ ووقت إغلاق التصويت',
      submitMeeting: (id, v, close) async {
        await _rpc('create_union_advisory_poll', {
          'p_id': id,
          'p_question': v[0],
          'p_starts': started.toIso8601String(),
          'p_ends': close.toUtc().toIso8601String(),
          'p_labels': [v[1], v[2]],
        });
      },
    );
  }

  Future<void> _ticket() => _form(
    'تظلم جديد',
    const [(label: 'الموضوع', length: 140), (label: 'التفاصيل', length: 4000)],
    (id, v) async {
      await _rpc('open_union_support_ticket', {
        'p_id': id,
        'p_subject': v[0],
        'p_description': v[1],
      });
    },
  );

  Future<void> _reply(_Row detail) =>
      _form('إضافة رد', const [(label: 'الرد', length: 4000)], (id, v) async {
        await _rpc('add_union_support_reply', {
          'p_id': id,
          'p_ticket': detail['id'],
          'p_body': v[0],
        });
      });

  Future<void> _action(Future<void> Function() run) async {
    if (!_eligible || _busy) return;
    setState(() => _busy = true);
    try {
      await run();
      if (mounted && _eligible) await _reload();
    } catch (_) {
      _message('تعذّر تنفيذ الإجراء الآن.');
    } finally {
      if (mounted && _eligible) setState(() => _busy = false);
    }
  }

  void _open(_Row row) {
    Navigator.of(context)
        .push<void>(
          MaterialPageRoute(
            builder: (_) => _UnionPage(section: widget.section, detail: row),
          ),
        )
        .then((_) {
          if (mounted) unawaited(_reload());
        });
  }

  String _status(Object? status) => switch (status) {
    'in_review' => 'قيد المعالجة',
    'resolved' => 'تمت المعالجة',
    _ => 'جديد',
  };

  List<Widget> _content(List<_Row> rows) {
    final detail = widget.detail;
    switch (widget.section) {
      case _Section.bulletins:
        return [
          if (_staff)
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton(
                  onPressed: () => _bulletin(false),
                  child: const Text('نشر بلاغ'),
                ),
                OutlinedButton(
                  onPressed: () => _bulletin(true),
                  child: const Text('إعلان اجتماع'),
                ),
              ],
            ),
          for (final row in rows)
            Card(
              child: ExpansionTile(
                title: Text(row['title'].toString()),
                subtitle: row['kind'] == 'meeting'
                    ? const Text('اجتماع')
                    : null,
                children: [
                  ListTile(title: SelectableText(row['body'].toString())),
                  if (DateTime.tryParse(row['meeting_at']?.toString() ?? '')
                      case final date?)
                    ListTile(
                      title: Text(
                        '${MaterialLocalizations.of(context).formatMediumDate(date.toLocal())} '
                        '${TimeOfDay.fromDateTime(date.toLocal()).format(context)}',
                      ),
                    ),
                  if (_staff)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => _action(() async {
                              await _rpc('withdraw_union_bulletin', {
                                'p_id': row['id'],
                              });
                            }),
                      child: const Text('سحب البلاغ'),
                    ),
                ],
              ),
            ),
        ];
      case _Section.tickets:
        return [
          if (detail == null)
            FilledButton(
              onPressed: _ticket,
              child: const Text('فتح تظلم جديد'),
            ),
          if (detail != null) ...[
            ListTile(
              title: Text(detail['subject'].toString()),
              subtitle: SelectableText(detail['description'].toString()),
            ),
            OutlinedButton(
              onPressed: () => _reply(detail),
              child: const Text('إضافة رد'),
            ),
            if (_staff)
              PopupMenuButton<String>(
                child: const Padding(
                  padding: EdgeInsets.all(10),
                  child: Text('تحديث حالة التظلم'),
                ),
                onSelected: (status) => _action(() async {
                  await _rpc('update_union_support_status', {
                    'p_id': detail['id'],
                    'p_status': status,
                  });
                  _message(_status(status));
                }),
                itemBuilder: (_) => [
                  for (final status in ['open', 'in_review', 'resolved'])
                    PopupMenuItem(value: status, child: Text(_status(status))),
                ],
              ),
          ],
          for (final row in rows)
            detail == null
                ? ListTile(
                    title: Text(row['subject'].toString()),
                    subtitle: Text(_status(row['status'])),
                    onTap: () => _open(row),
                  )
                : ListTile(
                    title: Text(
                      row['from_staff'] == true ? 'رد إداري' : 'رسالة المنتسب',
                    ),
                    subtitle: SelectableText(row['body'].toString()),
                  ),
        ];
      case _Section.polls:
        final results = rows.any((r) => r.containsKey('vote_count'));
        return [
          const ListTile(
            title: Text('استطلاعات غير ملزمة'),
            subtitle: Text(
              'ليست اقتراعًا سريًا. تُعرض الحصيلة الإجمالية بعد الإغلاق.',
            ),
          ),
          if (detail == null && _staff)
            OutlinedButton(
              onPressed: _newPoll,
              child: const Text('إنشاء استطلاع'),
            ),
          if (detail != null)
            ListTile(title: Text(detail['question'].toString())),
          for (final row in rows)
            detail == null
                ? ListTile(
                    title: Text(row['question'].toString()),
                    onTap: () => _open(row),
                  )
                : results
                ? ListTile(
                    title: Text(row['label'].toString()),
                    trailing: Text(row['vote_count'].toString()),
                  )
                : ListTile(
                    selected: _selected == row['display_order'],
                    title: Text(row['label'].toString()),
                    onTap: _busy
                        ? null
                        : () => setState(
                            () => _selected = row['display_order'] as int,
                          ),
                    leading: Icon(
                      _selected == row['display_order']
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                    ),
                  ),
          if (detail != null && !results)
            FilledButton(
              onPressed: _selected == null || _busy
                  ? null
                  : () => _action(() async {
                      final vote = await _rpc('cast_union_advisory_vote', {
                        'p_poll': detail['id'],
                        'p_option': _selected,
                      });
                      _message(
                        vote == true
                            ? 'تم تسجيل اختيارك.'
                            : 'سبق تسجيل اختيار آخر لهذا الاستطلاع.',
                      );
                    }),
              child: const Text('تأكيد الاختيار'),
            ),
        ];
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.section.label)),
    body: !_eligible
        ? const Center(child: Text('يلزم حساب سحابي نشط.'))
        : FutureBuilder<List<_Row>>(
            future: _data,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(
                  child: TextButton(
                    onPressed: _reload,
                    child: const Text('الخدمة غير متاحة الآن. إعادة المحاولة'),
                  ),
                );
              }
              final rows = snapshot.data ?? const [];
              return RefreshIndicator(
                onRefresh: _reload,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(16),
                  children: [
                    ..._content(rows),
                    if (rows.isEmpty)
                      const ListTile(title: Text('لا توجد عناصر لعرضها.')),
                  ],
                ),
              );
            },
          ),
  );
}
