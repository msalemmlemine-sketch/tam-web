import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/app_role.dart';
import '../repositories/user_repository.dart';
import 'cloud_config.dart';
import 'payment_analysis.dart';
import 'permission_service.dart';
import 'supabase_service.dart';

enum RegionalSealKind {
  regional('المنسق الجهوي'),
  organization('أمين التنظيم'),
  finance('أمين المالية');

  const RegionalSealKind(this.label);
  final String label;
}

/// Web builds are public static assets. Never bundle, upload, persist, or
/// cache the original seal images. They belong only to the verified admin's
/// current browser session. Reloading the page intentionally clears them.
class BraknaDocumentSeal {
  static const maxBytes = 2 * 1024 * 1024;
  static AppUser? _owner;
  static final _images = <RegionalSealKind, Uint8List>{};
  static const _brakna = {
    'ألاك', 'امباني', 'بابابي', 'بوكي', 'مال', 'مقطع لحجار',
  };

  static bool get canManage {
    final actor = PermissionService.currentUser;
    return CloudConfig.enabled &&
        actor != null &&
        actor.isActive &&
        !actor.mustChangePassword &&
        actor.role == AppRole.administrator &&
        actor.cloudUserId != null &&
        actor.cloudUserId == SupabaseService.user?.id;
  }

  static void clear() {
    _images.clear();
    _owner = null;
  }

  static bool _sameActor(AppUser? actor) =>
      actor != null && identical(actor, PermissionService.currentUser) && canManage;

  static bool has(RegionalSealKind kind) =>
      _sameActor(_owner) && _images.containsKey(kind);

  static Future<bool> _verified(AppUser? actor) async {
    if (!_sameActor(actor)) return false;
    final profile = await SupabaseService.client
        .from('profiles')
        .select('role,is_active,must_change_password')
        .eq('id', actor!.cloudUserId!)
        .maybeSingle()
        .timeout(const Duration(seconds: 10));
    return _sameActor(actor) &&
        profile?['role'] == 'administrator' &&
        profile?['is_active'] == true &&
        profile?['must_change_password'] != true;
  }

  static Future<void> set(RegionalSealKind kind, Uint8List bytes) async {
    final actor = PermissionService.currentUser;
    if (!await _verified(actor)) throw StateError('الحساب غير مخوّل.');
    if (bytes.isEmpty || bytes.length > maxBytes) throw StateError('صورة غير صالحة.');
    final png = bytes.length >= 8 && bytes[0] == 137 && bytes[1] == 80 &&
        bytes[2] == 78 && bytes[3] == 71;
    final jpg = bytes.length >= 3 && bytes[0] == 255 && bytes[1] == 216 &&
        bytes[2] == 255;
    if (!png && !jpg) throw StateError('اختر صورة PNG أو JPEG.');
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      final frame = await codec.getNextFrame();
      try {
        if (frame.image.width < 100 || frame.image.height < 100 ||
            frame.image.width > 2400 || frame.image.height > 2400) {
          throw StateError('أبعاد الصورة غير صالحة.');
        }
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
    if (!_sameActor(actor)) throw StateError('تغيّر الحساب.');
    if (!identical(actor, _owner)) clear();
    _owner = actor;
    _images[kind] = Uint8List.fromList(bytes);
  }

  static bool scopeIsBrakna(Set<String> ids, Iterable<String> names) {
    final list = names.toList();
    return ids.isNotEmpty && list.length == ids.length &&
        list.toSet().length == list.length &&
        list.every((n) => _brakna.contains(n.trim()));
  }

  static Future<List<pw.MemoryImage>> loadRoster(CollectionAnalysis report) async {
    final actor = _owner;
    if (!report.sealEligible || !await _verified(actor) ||
        report.accountId != actor?.cloudUserId ||
        _images.length != RegionalSealKind.values.length) return const [];
    final ids = report.districtSyncIds;
    final reportNames = report.districts.where((d) => d.known).map((d) => d.name).toSet();
    if (!scopeIsBrakna(ids, reportNames)) return const [];
    final rows = await SupabaseService.client.from('districts')
        .select('sync_uuid,name')
        .inFilter('sync_uuid', ids.toList())
        .timeout(const Duration(seconds: 10));
    final actualIds = rows.map((r) => r['sync_uuid']?.toString() ?? '').toSet();
    final actualNames = rows.map((r) => r['name']?.toString() ?? '').toSet();
    if (!_sameActor(actor) || !identical(actor, _owner) ||
        rows.length != ids.length || !actualIds.containsAll(ids) ||
        !actualNames.containsAll(reportNames) ||
        !scopeIsBrakna(actualIds, actualNames) ||
        _images.length != RegionalSealKind.values.length) return const [];
    return [for (final kind in RegionalSealKind.values) pw.MemoryImage(_images[kind]!)];
  }

  static pw.Widget widget(pw.MemoryImage seal, {double diameterMm = 32}) =>
      pw.Container(
        alignment: pw.Alignment.center,
        padding: const pw.EdgeInsets.only(top: 6),
        child: pw.Image(seal, width: diameterMm * PdfPageFormat.mm,
          height: diameterMm * PdfPageFormat.mm, fit: pw.BoxFit.contain),
      );
}
