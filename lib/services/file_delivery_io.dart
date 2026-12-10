import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

Future<void> deliverFile(String fileName, List<int> bytes, {String? text}) async {
  final root = await getTemporaryDirectory();
  final dir = await root.createTemp('tam-export-');
  final safeName = fileName.replaceAll(RegExp(r'[<>:"/\\|?*]'), '').trim();
  final file = File(p.join(dir.path, safeName));
  await file.writeAsBytes(bytes, flush: true);
  await SharePlus.instance.share(ShareParams(files: [XFile(file.path)], text: text ?? fileName));
}
