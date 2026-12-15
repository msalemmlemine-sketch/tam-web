import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

const _maxInput = 4 * 1024 * 1024;
const _thumbWidth = 144;

class MemberCardPhoto {
  const MemberCardPhoto({
    FlutterSecureStorage storage = const FlutterSecureStorage(),
  }) : _storage = storage;
  final FlutterSecureStorage _storage;

  static const maxInputBytes = _maxInput;

  static String storageKey(String cloudUserId) {
    final owner = cloudUserId.trim().toLowerCase();
    if (!RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$')
        .hasMatch(owner)) {
      throw const FormatException('Invalid photo owner');
    }
    return 'tam_member_card_photo_v1_$owner';
  }

  Future<Uint8List?> read(String uid) async {
    final saved = await _storage.read(key: storageKey(uid));
    if (saved == null || saved.length > 150000) return null;
    return base64Decode(saved);
  }

  Future<void> put(String uid, Uint8List thumbnail) async {
    if (thumbnail.isEmpty || thumbnail.length > 112000) {
      throw const FormatException('Invalid photo size');
    }
    await _storage.write(key: storageKey(uid), value: base64Encode(thumbnail));
  }

  Future<void> delete(String uid) => _storage.delete(key: storageKey(uid));

  /// Keep only a cropped, downscaled pixel image. EXIF, location, original
  /// filename and source format are never copied to storage.
  static Future<Uint8List> prepare(Uint8List bytes) async {
    if (bytes.isEmpty || bytes.length > _maxInput) {
      throw const FormatException('Invalid photo size');
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    ui.ImageDescriptor? descriptor;
    try {
      final original = await ui.ImageDescriptor.encoded(buffer);
      descriptor = original;
      if (original.width * original.height > 26000000 ||
          original.width < 1 ||
          original.height < 1) {
        throw const FormatException('Unsupported dimensions');
      }
      final codec = await original.instantiateCodec(
        targetWidth: original.width >= original.height ? 432 : null,
        targetHeight: original.height > original.width ? 432 : null,
      );
      try {
        final source = (await codec.getNextFrame()).image;
        try {
          final edge =
              (source.width < source.height ? source.width : source.height)
                  .toDouble();
          final recorder = ui.PictureRecorder();
          final canvas = ui.Canvas(recorder);
          canvas.drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
          canvas.drawImageRect(
            source,
            ui.Rect.fromCenter(
              center: ui.Offset(source.width / 2, source.height / 2),
              width: edge,
              height: edge,
            ),
            const ui.Rect.fromLTWH(0, 0, _thumbWidth * 1.0, _thumbWidth * 1.0),
            ui.Paint()..filterQuality = ui.FilterQuality.high,
          );
          final picture = recorder.endRecording();
          try {
            final image = await picture.toImage(_thumbWidth, _thumbWidth);
            try {
              final data = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              if (data == null)
                throw const FormatException('Cannot encode photo');
              return data.buffer.asUint8List(
                data.offsetInBytes,
                data.lengthInBytes,
              );
            } finally {
              image.dispose();
            }
          } finally {
            picture.dispose();
          }
        } finally {
          source.dispose();
        }
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor?.dispose();
      buffer.dispose();
    }
  }
}
