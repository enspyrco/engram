import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Writes [json] to `retired_cards_archive.json` in the documents directory.
Future<void> writeRetiredCardArchive(String json) async {
  final directory = await getApplicationDocumentsDirectory();
  await File(
    '${directory.path}/retired_cards_archive.json',
  ).writeAsString(json, flush: true);
}
