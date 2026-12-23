import 'retired_card_archive_none.dart'
    if (dart.library.io) 'retired_card_archive_io.dart'
    as platform;

/// Receives the retired card table's rows as JSON text, once, before the
/// table is dropped.
typedef RetiredCardArchiveWriter = Future<void> Function(String json);

/// Writes [json] to `retired_cards_archive.json` in the app's documents
/// directory. On the web, which has no documents directory, writes nothing.
Future<void> writeRetiredCardArchiveToDocuments(String json) =>
    platform.writeRetiredCardArchive(json);
