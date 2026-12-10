import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:share_plus/share_plus.dart';

import '../../services/backup_service.dart';

class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key});

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  final _backupService = BackupService();
  bool _busy = false;
  String? _message;

  Future<String?> _passphrase({required bool creating}) async {
    var value = '';
    var repeat = '';
    return showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(creating ? 'تشفير النسخة' : 'فتح النسخة المشفّرة'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (creating)
                const Text(
                    'اختر عبارة مرور مستقلة من 12 حرفًا على الأقل. احتفظ بها في مكان آمن، فلا يمكن استردادها من التطبيق.'),
              TextField(
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(labelText: 'عبارة المرور'),
                  onChanged: (s) => update(() => value = s)),
              if (creating)
                TextField(
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration:
                        const InputDecoration(labelText: 'تأكيد العبارة'),
                    onChanged: (s) => update(() => repeat = s)),
            ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('إلغاء')),
            FilledButton(
                onPressed: (creating
                        ? value.length >= 12 && repeat == value
                        : value.isNotEmpty)
                    ? () => Navigator.pop(context, value)
                    : null,
                child: Text(creating ? 'تشفير' : 'متابعة')),
          ],
        ),
      ),
    );
  }

  Future<void> _createBackup() async {
    final password = await _passphrase(creating: true);
    if (!mounted || password == null) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    final result = await _backupService.createBackup(password: password);
    if (!mounted) return;
    setState(() => _busy = false);
    if (result.success) {
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(result.filePath!)],
          text: 'نسخة احتياطية من سجل منتسبي تام',
        ),
      );
    } else {
      setState(() => _message = 'فشل إنشاء النسخة: ${result.error}');
    }
  }

  Future<void> _restoreBackup() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.any,
      withData: false,
    );
    if (picked.isEmpty || picked.single.path == null) return;
    final path = picked.single.path!;

    if (!mounted) return;
    final encrypted =
        await _backupService.isEncrypted(path).catchError((_) => false);
    final isValid = encrypted || await _backupService.isValidSqliteFile(path);
    if (!mounted) return;
    if (!isValid) {
      setState(() => _message = 'الملف المختار ليس نسخة قاعدة بيانات صالحة');
      return;
    }
    final sizeBytes = await _backupService.fileSizeBytes(path);
    final sizeKb = (sizeBytes / 1024).toStringAsFixed(0);

    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('تأكيد الاستعادة'),
        content: Text(
          'حجم الملف: $sizeKb كيلوبايت.\n'
          '${encrypted ? '' : 'الملف نسخة قديمة غير مشفّرة.\n'}\n'
          'سيتم استبدال جميع البيانات الحالية بهذه النسخة. '
          'سيُنشأ تلقائيًا نسخة أمان من البيانات الحالية قبل الاستبدال.\n\n'
          'هل تريد المتابعة؟',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('استعادة')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final password = encrypted ? await _passphrase(creating: false) : null;
    if (!mounted || (encrypted && password == null)) return;

    setState(() => _busy = true);
    final result = await _backupService.restoreBackup(path, password: password);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = result.success
          ? 'تمت الاستعادة بنجاح. أعد تشغيل التطبيق لضمان تحميل البيانات الجديدة بالكامل.'
          : 'فشلت الاستعادة: ${result.error}';
    });
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) {
      return Scaffold(
        appBar: AppBar(title: const Text('النسخ الاحتياطي والاستعادة')),
        body: const Padding(
          padding: EdgeInsets.all(16),
          child: Text('النسخ الاحتياطي المشفّر والاستعادة متاحان في تطبيق أندرويد فقط. راجع حالة المزامنة قبل مسح بيانات المتصفح؛ التغييرات غير المزامنة قد تضيع.'),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('النسخ الاحتياطي والاستعادة')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Card(
              child: ListTile(
                leading: const Icon(Icons.backup_outlined),
                title: const Text('إنشاء نسخة احتياطية'),
                subtitle:
                    const Text('يُنشئ ملف .tambak مشفّرًا بعبارة مرور تختارها'),
                onTap: _busy ? null : _createBackup,
              ),
            ),
            const SizedBox(height: 8),
            Card(
              child: ListTile(
                leading: const Icon(Icons.restore_outlined),
                title: const Text('استعادة نسخة احتياطية'),
                subtitle: const Text('يستبدل البيانات الحالية بملف نسخة سابقة'),
                onTap: _busy ? null : _restoreBackup,
              ),
            ),
            if (_busy) ...[
              const SizedBox(height: 16),
              const Center(child: CircularProgressIndicator()),
            ],
            if (_message != null) ...[
              const SizedBox(height: 16),
              Text(_message!, textAlign: TextAlign.center),
            ],
          ],
        ),
      ),
    );
  }
}
