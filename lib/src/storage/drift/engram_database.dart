import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';

import '../../engine/fsrs_engine.dart';
import '../../models/concept_meeting.dart';
import '../../models/relationship.dart';
import '../../models/source_passage.dart';
import 'retired_card_archive.dart';
import 'type_converters.dart';

export 'retired_card_archive.dart' show RetiredCardArchiveWriter;

part 'engram_database.g.dart';

// ---------------------------------------------------------------------------
// Table definitions
// ---------------------------------------------------------------------------

/// Stores [Concept] entities.
///
/// Maps 1:1 to the domain model. `tags` is stored as JSON TEXT since it's
/// never queried independently. `embedding` is reserved for future concept
/// embedding support (#39). `hlc` is the Hybrid Logical Clock timestamp
/// for CRDT sync (#41). `isDeleted` is a tombstone flag — deleted rows are
/// hidden from [load] but preserved for changeset propagation.
@TableIndex(name: 'idx_concepts_source_document', columns: {#sourceDocumentId})
@TableIndex(name: 'idx_drift_concepts_hlc', columns: {#hlc})
class DriftConcepts extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get description => text()();
  TextColumn get sourceDocumentId => text()();
  TextColumn get tags => text().map(const IListStringConverter())();
  TextColumn get parentConceptId => text().nullable()();
  BlobColumn get embedding => blob().nullable()();
  TextColumn get hlc => text().withDefault(const Constant(''))();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

/// Stores [Relationship] entities.
///
/// `type` is stored as the enum name string via [RelationshipTypeConverter].
/// Unlike the domain model where [Relationship.type] is nullable (to
/// represent legacy data without an explicit type), this column is
/// non-nullable. This matches [Relationship.toJson], which always stores
/// [Relationship.resolvedType] — so the DB receives a resolved value even
/// for legacy relationships (inferred from the label via
/// [RelationshipType.inferFromLabel]).
@TableIndex(name: 'idx_relationships_from', columns: {#fromConceptId})
@TableIndex(name: 'idx_relationships_to', columns: {#toConceptId})
@TableIndex(name: 'idx_drift_relationships_hlc', columns: {#hlc})
class DriftRelationships extends Table {
  TextColumn get id => text()();
  TextColumn get fromConceptId => text()();
  TextColumn get toConceptId => text()();
  TextColumn get label => text()();
  TextColumn get description => text().nullable()();
  TextColumn get type => text().map(const RelationshipTypeConverter())();
  TextColumn get passages =>
      text()
          .map(const SourcePassageListConverter())
          .withDefault(const Constant('[]'))();
  TextColumn get hlc => text().withDefault(const Constant(''))();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

/// Stores [ConceptSchedule]s: the FSRS state of each concept that has had a
/// graded review, one row per concept.
@DataClassName('ConceptScheduleRow')
@TableIndex(name: 'idx_concept_schedules_next_review', columns: {#nextReview})
@TableIndex(name: 'idx_concept_schedules_hlc', columns: {#hlc})
class ConceptSchedules extends Table {
  TextColumn get conceptId => text()();
  RealColumn get difficulty => real()();
  RealColumn get stability => real()();
  IntColumn get fsrsState => integer().map(const FsrsStateConverter())();
  IntColumn get lapses => integer()();
  TextColumn get lastReview => text()();
  TextColumn get nextReview => text()();
  IntColumn get reviewCount => integer()();
  TextColumn get hlc => text().withDefault(const Constant(''))();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {conceptId};
}

/// Stores [ConceptMeeting]s: each time the learner met a concept in a walk.
///
/// Rows are only ever added, so there is no tombstone column.
@DataClassName('ConceptMeetingRow')
@TableIndex(name: 'idx_concept_meetings_concept', columns: {#conceptId})
@TableIndex(name: 'idx_concept_meetings_hlc', columns: {#hlc})
class ConceptMeetings extends Table {
  TextColumn get id => text()();
  TextColumn get conceptId => text()();
  TextColumn get metAt => text()();
  TextColumn get kind => text().map(const ConceptMeetingKindConverter())();
  TextColumn get hlc => text().withDefault(const Constant(''))();

  @override
  Set<Column> get primaryKey => {id};
}

/// Stores [EvidenceEvent]s: each opening asked in a walk and the learner's
/// first reply to it.
///
/// Enum, rubric, outcome and grader version columns hold their wire text;
/// a row whose text this version cannot read maps to no event. Rows are
/// only ever added, so there is no tombstone column.
@DataClassName('EvidenceEventRow')
@TableIndex(name: 'idx_evidence_events_concept', columns: {#conceptId})
@TableIndex(name: 'idx_evidence_events_hlc', columns: {#hlc})
class EvidenceEvents extends Table {
  TextColumn get id => text()();
  TextColumn get walkId => text()();
  IntColumn get position => integer()();
  TextColumn get openingKind => text()();
  TextColumn get openingText => text()();

  /// The rubric's criteria as a JSON list.
  TextColumn get rubric => text()();
  TextColumn get conceptId => text()();
  TextColumn get replyText => text()();
  TextColumn get outcomeKind => text()();

  /// The receipt or failure as JSON; null for an unanswered opening.
  TextColumn get outcomeDetail => text().nullable()();

  /// The grader version as JSON.
  TextColumn get graderVersion => text()();

  /// What the exchange counts as; null when it counts as nothing.
  TextColumn get countsAs => text().nullable()();
  TextColumn get visibleTextDigest => text()();
  BoolColumn get conceptMetSinceLastReview => boolean()();
  TextColumn get occurredAt => text()();
  TextColumn get hlc => text().withDefault(const Constant(''))();

  @override
  Set<Column> get primaryKey => {id};
}

/// Stores [DocumentMetadata] for ingested Outline wiki documents.
///
/// `ingestedText` can be large (up to 100K chars) but SQLite handles
/// TEXT columns of any size without the 1MB Firestore document limit.
@TableIndex(name: 'idx_drift_documents_hlc', columns: {#hlc})
class DriftDocuments extends Table {
  TextColumn get documentId => text()();
  TextColumn get title => text()();
  TextColumn get updatedAt => text()();
  TextColumn get ingestedAt => text()();
  TextColumn get collectionId => text().nullable()();
  TextColumn get collectionName => text().nullable()();
  TextColumn get ingestedText => text().nullable()();
  TextColumn get hlc => text().withDefault(const Constant(''))();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {documentId};
}

/// Stores [Topic] entities (user-defined document groupings).
///
/// The topic's `documentIds` set is normalized into [DriftTopicDocuments]
/// rather than stored as JSON, since we need to query the relationship
/// from both directions (topic → documents, document → topics).
@TableIndex(name: 'idx_drift_topics_hlc', columns: {#hlc})
class DriftTopics extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get description => text().nullable()();
  TextColumn get createdAt => text()();
  TextColumn get lastIngestedAt => text().nullable()();
  TextColumn get hlc => text().withDefault(const Constant(''))();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

/// Join table linking [Topic]s to their documents.
///
/// Composite primary key (topicId, documentId) ensures uniqueness.
/// Each row carries its own HLC for CRDT sync — the relationship
/// itself is an entity that can be created/deleted independently.
@TableIndex(name: 'idx_drift_topic_documents_hlc', columns: {#hlc})
class DriftTopicDocuments extends Table {
  TextColumn get topicId => text()();
  TextColumn get documentId => text()();
  TextColumn get hlc => text().withDefault(const Constant(''))();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {topicId, documentId};
}

/// Stores per-peer sync metadata for the CRDT transport layer.
///
/// Each row tracks the last HLC we synced with a given peer, so
/// subsequent syncs only exchange the delta. Populated by the future
/// transport layer — the table is created now so the schema is ready.
class DriftSyncMetadata extends Table {
  TextColumn get peerId => text()();
  TextColumn get lastSyncedHlc => text()();
  TextColumn get updatedAt => text()();

  @override
  Set<Column> get primaryKey => {peerId};
}

// ---------------------------------------------------------------------------
// Database
// ---------------------------------------------------------------------------

/// The local-first SQLite database for Engram.
///
/// Contains all knowledge graph data: concepts, relationships, concept
/// schedules and meetings, document metadata, and topics. Designed to be the primary storage with
/// Firestore as a sync peer (see `docs/LOCAL_FIRST.md`).
///
/// Every table includes an `hlc` column for Hybrid Logical Clock timestamps,
/// which will be used by the CRDT sync layer in Phase 3 (#41).
@DriftDatabase(
  tables: [
    DriftConcepts,
    DriftRelationships,
    ConceptSchedules,
    ConceptMeetings,
    EvidenceEvents,
    DriftDocuments,
    DriftTopics,
    DriftTopicDocuments,
    DriftSyncMetadata,
  ],
)
class EngramDatabase extends _$EngramDatabase {
  /// [writeRetiredCardArchive] receives the retired card table's rows as
  /// JSON text once, when a database older than v6 is upgraded.
  EngramDatabase({
    QueryExecutor? executor,
    RetiredCardArchiveWriter writeRetiredCardArchive =
        writeRetiredCardArchiveToDocuments,
  }) : _writeRetiredCardArchive = writeRetiredCardArchive,
       super(executor ?? _openDefault());

  /// Opens [executor], such as an in-memory database in tests.
  EngramDatabase.forTesting(
    super.executor, {
    RetiredCardArchiveWriter writeRetiredCardArchive =
        writeRetiredCardArchiveToDocuments,
  }) : _writeRetiredCardArchive = writeRetiredCardArchive;

  final RetiredCardArchiveWriter _writeRetiredCardArchive;

  @override
  int get schemaVersion => 7;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => m.createAll(),
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        // v1 → v2: Add is_deleted column with default false to all 6 tables.
        for (final table in [
          'drift_concepts',
          'drift_relationships',
          'drift_quiz_items',
          'drift_documents',
          'drift_topics',
          'drift_topic_documents',
        ]) {
          await m.database.customStatement(
            'ALTER TABLE $table ADD COLUMN is_deleted INTEGER '
            'NOT NULL DEFAULT 0',
          );
        }
      }
      if (from < 3) {
        // v2 → v3: Add HLC indexes for efficient changeset queries
        // (`WHERE hlc > ?`) and create sync metadata table.
        for (final table in [
          'drift_concepts',
          'drift_relationships',
          'drift_quiz_items',
          'drift_documents',
          'drift_topics',
          'drift_topic_documents',
        ]) {
          await m.database.customStatement(
            'CREATE INDEX IF NOT EXISTS idx_${table}_hlc '
            'ON $table (hlc)',
          );
        }
        await m.database.customStatement(
          'CREATE TABLE IF NOT EXISTS drift_sync_metadata ('
          'peer_id TEXT NOT NULL PRIMARY KEY, '
          'last_synced_hlc TEXT NOT NULL, '
          'updated_at TEXT NOT NULL'
          ')',
        );
      }
      if (from < 4) {
        // v3 → v4: Add nullable rubric column to quiz items — grading
        // criteria for the blind free-text assessor (#670). Stored as
        // JSON TEXT via IListStringConverter; NULL for pre-rubric cards,
        // which fall back to self-rating rather than assessor grading.
        await m.database.customStatement(
          'ALTER TABLE drift_quiz_items ADD COLUMN rubric TEXT',
        );
      }
      if (from < 5) {
        // v4 → v5: the source passages each relationship was extracted
        // from, as JSON TEXT; '[]' for relationships extracted before.
        await m.database.customStatement(
          "ALTER TABLE drift_relationships ADD COLUMN passages TEXT "
          "NOT NULL DEFAULT '[]'",
        );
      }
      if (from < 6) {
        // v5 → v6: schedules move from cards to concepts. The card table's
        // rows are archived once, then the table is dropped; no card state
        // carries over.
        await _archiveRetiredCards();
        await m.database.customStatement('DROP TABLE drift_quiz_items');
        await m.createTable(conceptSchedules);
        await m.createIndex(idxConceptSchedulesNextReview);
        await m.createIndex(idxConceptSchedulesHlc);
        await m.createTable(conceptMeetings);
        await m.createIndex(idxConceptMeetingsConcept);
        await m.createIndex(idxConceptMeetingsHlc);
      }
      if (from < 7) {
        // v6 → v7: evidence events, one per opening asked in a walk.
        await m.createTable(evidenceEvents);
        await m.createIndex(idxEvidenceEventsConcept);
        await m.createIndex(idxEvidenceEventsHlc);
      }
    },
  );

  /// Writes every row of the retired card table as JSON, if it has any.
  Future<void> _archiveRetiredCards() async {
    final rows = await customSelect('SELECT * FROM drift_quiz_items').get();
    if (rows.isEmpty) return;
    await _writeRetiredCardArchive(
      jsonEncode({
        'table': 'drift_quiz_items',
        'rows': [for (final row in rows) row.data],
      }),
    );
  }

  /// Opens the default on-disk database using drift_flutter.
  ///
  /// The [web] options are required when compiling to the web: drift loads the
  /// sqlite3 WASM module and its background worker from assets in `web/`. They
  /// are ignored on native platforms (macOS/iOS/Android), so passing them
  /// unconditionally is safe.
  static QueryExecutor _openDefault() {
    return driftDatabase(
      name: 'engram',
      web: DriftWebOptions(
        sqlite3Wasm: Uri.parse('sqlite3.wasm'),
        driftWorker: Uri.parse('drift_worker.js'),
      ),
    );
  }
}
