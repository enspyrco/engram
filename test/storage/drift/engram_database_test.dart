import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:engram/src/engine/fsrs_engine.dart';
import 'package:engram/src/models/assessment.dart';
import 'package:engram/src/models/concept_meeting.dart';
import 'package:engram/src/models/opening.dart';
import 'package:engram/src/models/relationship.dart';
import 'package:engram/src/models/source_passage.dart';
import 'package:engram/src/storage/drift/drift_mappers.dart';
import 'package:engram/src/storage/drift/engram_database.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:test/test.dart';

import '../../helpers/evidence_event_helpers.dart';

void main() {
  late EngramDatabase db;

  setUp(() {
    db = EngramDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  group('DriftConcepts', () {
    test('insert and select round-trips all fields', () async {
      await db
          .into(db.driftConcepts)
          .insert(
            DriftConceptsCompanion.insert(
              id: 'c1',
              name: 'Docker',
              description: 'Container runtime',
              sourceDocumentId: 'doc1',
              tags: IList(const ['devops', 'containers']),
              parentConceptId: const Value('parent1'),
              hlc: const Value('2026-01-01T00:00:00Z-0001-abc'),
            ),
          );

      final rows = await db.select(db.driftConcepts).get();
      expect(rows, hasLength(1));

      final row = rows.first;
      expect(row.id, 'c1');
      expect(row.name, 'Docker');
      expect(row.description, 'Container runtime');
      expect(row.sourceDocumentId, 'doc1');
      expect(row.tags, IList(const ['devops', 'containers']));
      expect(row.parentConceptId, 'parent1');
      expect(row.embedding, isNull);
      expect(row.hlc, '2026-01-01T00:00:00Z-0001-abc');
    });

    test('tags survive JSON round-trip through IListStringConverter', () async {
      final tags = IList(const ['has "quotes"', 'special\tchars', '']);
      await db
          .into(db.driftConcepts)
          .insert(
            DriftConceptsCompanion.insert(
              id: 'c1',
              name: 'Test',
              description: 'Test concept',
              sourceDocumentId: 'doc1',
              tags: tags,
            ),
          );

      final row =
          await (db.select(db.driftConcepts)
            ..where((t) => t.id.equals('c1'))).getSingle();
      expect(row.tags, tags);
    });

    test('empty tags list round-trips', () async {
      await db
          .into(db.driftConcepts)
          .insert(
            DriftConceptsCompanion.insert(
              id: 'c1',
              name: 'Test',
              description: 'Test concept',
              sourceDocumentId: 'doc1',
              tags: IList(const []),
            ),
          );

      final row =
          await (db.select(db.driftConcepts)
            ..where((t) => t.id.equals('c1'))).getSingle();
      expect(row.tags, isEmpty);
    });

    test('parentConceptId defaults to null', () async {
      await db
          .into(db.driftConcepts)
          .insert(
            DriftConceptsCompanion.insert(
              id: 'c1',
              name: 'Root',
              description: 'Root concept',
              sourceDocumentId: 'doc1',
              tags: IList(const []),
            ),
          );

      final row =
          await (db.select(db.driftConcepts)
            ..where((t) => t.id.equals('c1'))).getSingle();
      expect(row.parentConceptId, isNull);
    });

    test('hlc defaults to empty string', () async {
      await db
          .into(db.driftConcepts)
          .insert(
            DriftConceptsCompanion.insert(
              id: 'c1',
              name: 'Test',
              description: 'Test',
              sourceDocumentId: 'doc1',
              tags: IList(const []),
            ),
          );

      final row =
          await (db.select(db.driftConcepts)
            ..where((t) => t.id.equals('c1'))).getSingle();
      expect(row.hlc, '');
    });

    test('upsert replaces existing row', () async {
      await db
          .into(db.driftConcepts)
          .insert(
            DriftConceptsCompanion.insert(
              id: 'c1',
              name: 'Docker',
              description: 'v1',
              sourceDocumentId: 'doc1',
              tags: IList(const []),
            ),
          );

      await db
          .into(db.driftConcepts)
          .insertOnConflictUpdate(
            DriftConceptsCompanion.insert(
              id: 'c1',
              name: 'Docker Updated',
              description: 'v2',
              sourceDocumentId: 'doc1',
              tags: IList(const ['updated']),
            ),
          );

      final rows = await db.select(db.driftConcepts).get();
      expect(rows, hasLength(1));
      expect(rows.first.name, 'Docker Updated');
      expect(rows.first.tags, IList(const ['updated']));
    });
  });

  group('DriftRelationships', () {
    test('insert and select round-trips all fields', () async {
      await db
          .into(db.driftRelationships)
          .insert(
            DriftRelationshipsCompanion.insert(
              id: 'r1',
              fromConceptId: 'c1',
              toConceptId: 'c2',
              label: 'depends on',
              description: const Value('Docker depends on Linux'),
              type: RelationshipType.prerequisite,
            ),
          );

      final rows = await db.select(db.driftRelationships).get();
      expect(rows, hasLength(1));

      final row = rows.first;
      expect(row.id, 'r1');
      expect(row.fromConceptId, 'c1');
      expect(row.toConceptId, 'c2');
      expect(row.label, 'depends on');
      expect(row.description, 'Docker depends on Linux');
      expect(row.type, RelationshipType.prerequisite);
    });

    test('RelationshipType round-trips all values through the DB', () async {
      for (final type in RelationshipType.values) {
        await db
            .into(db.driftRelationships)
            .insert(
              DriftRelationshipsCompanion.insert(
                id: 'r_${type.name}',
                fromConceptId: 'c1',
                toConceptId: 'c2',
                label: type.name,
                type: type,
              ),
            );
      }

      final rows = await db.select(db.driftRelationships).get();
      expect(rows, hasLength(RelationshipType.values.length));

      for (final type in RelationshipType.values) {
        final row = rows.firstWhere((r) => r.id == 'r_${type.name}');
        expect(row.type, type, reason: '${type.name} should round-trip');
      }
    });
  });

  group('ConceptSchedules', () {
    test('insert and select round-trips all fields', () async {
      await db
          .into(db.conceptSchedules)
          .insert(
            ConceptSchedulesCompanion.insert(
              conceptId: 'c1',
              difficulty: 5.0,
              stability: 10.0,
              fsrsState: FsrsState.review,
              lapses: 1,
              lastReview: '2026-02-20T00:00:00.000Z',
              nextReview: '2026-03-01T00:00:00.000Z',
              reviewCount: 3,
            ),
          );

      final row = await db.select(db.conceptSchedules).getSingle();
      expect(row.conceptId, 'c1');
      expect(row.difficulty, 5.0);
      expect(row.stability, 10.0);
      expect(row.fsrsState, FsrsState.review);
      expect(row.lapses, 1);
      expect(row.lastReview, '2026-02-20T00:00:00.000Z');
      expect(row.nextReview, '2026-03-01T00:00:00.000Z');
      expect(row.reviewCount, 3);
      expect(row.hlc, '');
      expect(row.isDeleted, isFalse);
    });

    test('one row per concept: upsert replaces it', () async {
      ConceptSchedulesCompanion schedule(double stability) =>
          ConceptSchedulesCompanion.insert(
            conceptId: 'c1',
            difficulty: 5.0,
            stability: stability,
            fsrsState: FsrsState.learning,
            lapses: 0,
            lastReview: '2026-02-20T00:00:00.000Z',
            nextReview: '2026-03-01T00:00:00.000Z',
            reviewCount: 1,
          );
      await db.into(db.conceptSchedules).insert(schedule(3));
      await db.into(db.conceptSchedules).insertOnConflictUpdate(schedule(9));

      final rows = await db.select(db.conceptSchedules).get();
      expect(rows.single.stability, 9);
    });
  });

  group('ConceptMeetings', () {
    test('insert and select round-trips all fields', () async {
      for (final kind in ConceptMeetingKind.values) {
        await db
            .into(db.conceptMeetings)
            .insert(
              ConceptMeetingsCompanion.insert(
                id: 'm-${kind.name}',
                conceptId: 'c1',
                metAt: '2026-02-20T00:00:00.000Z',
                kind: kind,
              ),
            );
      }

      final rows = await db.select(db.conceptMeetings).get();
      expect(
        rows.map((r) => r.kind),
        unorderedEquals(ConceptMeetingKind.values),
      );
      expect(rows.first.conceptId, 'c1');
      expect(rows.first.metAt, '2026-02-20T00:00:00.000Z');
    });
  });

  group('DriftDocuments', () {
    test('insert and select round-trips all fields', () async {
      await db
          .into(db.driftDocuments)
          .insert(
            DriftDocumentsCompanion.insert(
              documentId: 'doc1',
              title: 'Container Guide',
              updatedAt: '2026-01-01T00:00:00.000Z',
              ingestedAt: '2026-01-01T12:00:00.000Z',
              collectionId: const Value('col1'),
              collectionName: const Value('DevOps'),
              ingestedText: const Value('# Container Guide\nDocker is...'),
            ),
          );

      final rows = await db.select(db.driftDocuments).get();
      expect(rows, hasLength(1));

      final row = rows.first;
      expect(row.documentId, 'doc1');
      expect(row.title, 'Container Guide');
      expect(row.updatedAt, '2026-01-01T00:00:00.000Z');
      expect(row.ingestedAt, '2026-01-01T12:00:00.000Z');
      expect(row.collectionId, 'col1');
      expect(row.collectionName, 'DevOps');
      expect(row.ingestedText, '# Container Guide\nDocker is...');
    });

    test('nullable fields default to null', () async {
      await db
          .into(db.driftDocuments)
          .insert(
            DriftDocumentsCompanion.insert(
              documentId: 'doc1',
              title: 'Minimal',
              updatedAt: '2026-01-01T00:00:00.000Z',
              ingestedAt: '2026-01-01T12:00:00.000Z',
            ),
          );

      final row =
          await (db.select(db.driftDocuments)
            ..where((t) => t.documentId.equals('doc1'))).getSingle();
      expect(row.collectionId, isNull);
      expect(row.collectionName, isNull);
      expect(row.ingestedText, isNull);
    });
  });

  group('DriftTopics', () {
    test('insert and select round-trips all fields', () async {
      await db
          .into(db.driftTopics)
          .insert(
            DriftTopicsCompanion.insert(
              id: 't1',
              name: 'Containers',
              description: const Value('Everything about containers'),
              createdAt: '2026-01-01T00:00:00.000Z',
              lastIngestedAt: const Value('2026-02-01T00:00:00.000Z'),
            ),
          );

      final rows = await db.select(db.driftTopics).get();
      expect(rows, hasLength(1));

      final row = rows.first;
      expect(row.id, 't1');
      expect(row.name, 'Containers');
      expect(row.description, 'Everything about containers');
      expect(row.createdAt, '2026-01-01T00:00:00.000Z');
      expect(row.lastIngestedAt, '2026-02-01T00:00:00.000Z');
    });
  });

  group('DriftTopicDocuments', () {
    test('insert and select join table rows', () async {
      await db
          .into(db.driftTopicDocuments)
          .insert(
            DriftTopicDocumentsCompanion.insert(
              topicId: 't1',
              documentId: 'doc1',
            ),
          );
      await db
          .into(db.driftTopicDocuments)
          .insert(
            DriftTopicDocumentsCompanion.insert(
              topicId: 't1',
              documentId: 'doc2',
            ),
          );

      final rows =
          await (db.select(db.driftTopicDocuments)
            ..where((t) => t.topicId.equals('t1'))).get();
      expect(rows, hasLength(2));
      expect(rows.map((r) => r.documentId).toSet(), {'doc1', 'doc2'});
    });

    test('composite primary key prevents duplicates', () async {
      await db
          .into(db.driftTopicDocuments)
          .insert(
            DriftTopicDocumentsCompanion.insert(
              topicId: 't1',
              documentId: 'doc1',
            ),
          );

      // Inserting the same (topicId, documentId) pair should fail.
      expect(
        () => db
            .into(db.driftTopicDocuments)
            .insert(
              DriftTopicDocumentsCompanion.insert(
                topicId: 't1',
                documentId: 'doc1',
              ),
            ),
        throwsA(isA<SqliteException>()),
      );
    });

    test('same document can belong to multiple topics', () async {
      await db
          .into(db.driftTopicDocuments)
          .insert(
            DriftTopicDocumentsCompanion.insert(
              topicId: 't1',
              documentId: 'doc1',
            ),
          );
      await db
          .into(db.driftTopicDocuments)
          .insert(
            DriftTopicDocumentsCompanion.insert(
              topicId: 't2',
              documentId: 'doc1',
            ),
          );

      final rows =
          await (db.select(db.driftTopicDocuments)
            ..where((t) => t.documentId.equals('doc1'))).get();
      expect(rows, hasLength(2));
      expect(rows.map((r) => r.topicId).toSet(), {'t1', 't2'});
    });
  });

  group('Schema migration v1→v2', () {
    test('adds is_deleted column with default false to all tables', () async {
      // Create a v1-style database by inserting data, then verify
      // that the is_deleted column exists and defaults to false.
      // (In-memory databases always get the latest schema via createAll(),
      // so the is_deleted column is created fresh. This test verifies the
      // column's default behavior which matches the migration's DEFAULT 0.)
      await db
          .into(db.driftConcepts)
          .insert(
            DriftConceptsCompanion.insert(
              id: 'c1',
              name: 'Test',
              description: 'Test',
              sourceDocumentId: 'doc1',
              tags: IList(const []),
            ),
          );

      final row = (await db.select(db.driftConcepts).get()).first;
      expect(
        row.isDeleted,
        isFalse,
        reason: 'is_deleted should default to false',
      );
    });

    test('is_deleted column exists on all tables', () async {
      // Verify we can query with isDeleted filter on every table.
      // If the column didn't exist, these would throw.
      await (db.select(db.driftConcepts)
        ..where((t) => t.isDeleted.equals(false))).get();
      await (db.select(db.driftRelationships)
        ..where((t) => t.isDeleted.equals(false))).get();
      await (db.select(db.conceptSchedules)
        ..where((t) => t.isDeleted.equals(false))).get();
      await (db.select(db.driftDocuments)
        ..where((t) => t.isDeleted.equals(false))).get();
      await (db.select(db.driftTopics)
        ..where((t) => t.isDeleted.equals(false))).get();
      await (db.select(db.driftTopicDocuments)
        ..where((t) => t.isDeleted.equals(false))).get();
    });

    test('is_deleted can be set to true (tombstone)', () async {
      await db
          .into(db.driftConcepts)
          .insert(
            DriftConceptsCompanion.insert(
              id: 'c1',
              name: 'Test',
              description: 'Test',
              sourceDocumentId: 'doc1',
              tags: IList(const []),
            ),
          );

      // Tombstone via update
      await (db.update(db.driftConcepts)..where(
        (t) => t.id.equals('c1'),
      )).write(const DriftConceptsCompanion(isDeleted: Value(true)));

      final row = (await db.select(db.driftConcepts).get()).first;
      expect(row.isDeleted, isTrue);
    });
  });

  group('Schema migration v4→v5', () {
    late Directory dir;
    late File file;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('engram_migration_');
      file = File('${dir.path}/engram.sqlite');
    });

    tearDown(() => dir.deleteSync(recursive: true));

    /// Writes a database file in the v4 shape: the v5 tables without the
    /// relationship `passages` column, holding one relationship, at
    /// `user_version = 4`.
    Future<void> writeV4Database() async {
      final current = EngramDatabase.forTesting(NativeDatabase(file));
      await current
          .into(current.driftRelationships)
          .insert(
            DriftRelationshipsCompanion.insert(
              id: 'r1',
              fromConceptId: 'c1',
              toConceptId: 'c2',
              label: 'depends on',
              type: RelationshipType.prerequisite,
            ),
          );
      await current.customStatement(
        'ALTER TABLE drift_relationships DROP COLUMN passages',
      );
      await toV5Tables(current);
      await current.customStatement('PRAGMA user_version = 4');
      await current.close();
    }

    test('upgrading adds an empty passages column and keeps rows', () async {
      await writeV4Database();

      final upgraded = EngramDatabase.forTesting(NativeDatabase(file));
      addTearDown(upgraded.close);

      final row =
          await upgraded.select(upgraded.driftRelationships).getSingle();
      expect(row.id, 'r1');
      expect(row.passages, isEmpty);

      final passage =
          SourcePassage.locate(
            documentId: 'doc-1',
            documentText: 'Docker needs Linux to run.',
            quote: 'needs Linux',
          )!;
      await (upgraded.update(upgraded.driftRelationships)..where(
        (t) => t.id.equals('r1'),
      )).write(DriftRelationshipsCompanion(passages: Value(IList([passage]))));
      final updated =
          await upgraded.select(upgraded.driftRelationships).getSingle();
      expect(updated.passages.single, passage);
    });
  });

  group('Schema migration v5→v6', () {
    late Directory dir;
    late File file;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('engram_migration_');
      file = File('${dir.path}/engram.sqlite');
    });

    tearDown(() => dir.deleteSync(recursive: true));

    /// Writes a database file in the v5 shape, holding one concept and the
    /// retired card rows [cardRows] (column name → SQL value), at
    /// `user_version = 5`.
    Future<void> writeV5Database(List<Map<String, Object?>> cardRows) async {
      final current = EngramDatabase.forTesting(NativeDatabase(file));
      await current
          .into(current.driftConcepts)
          .insert(
            DriftConceptsCompanion.insert(
              id: 'c1',
              name: 'Docker',
              description: 'Container runtime',
              sourceDocumentId: 'doc1',
              tags: IList(const []),
            ),
          );
      await toV5Tables(current);
      for (final row in cardRows) {
        await current.customStatement(
          'INSERT INTO drift_quiz_items (${row.keys.join(', ')}) '
          'VALUES (${List.filled(row.length, '?').join(', ')})',
          row.values.toList(),
        );
      }
      await current.customStatement('PRAGMA user_version = 5');
      await current.close();
    }

    const reviewedCard = <String, Object?>{
      'id': 'q1',
      'concept_id': 'c1',
      'question': 'What is Docker?',
      'answer': 'A container runtime',
      'interval': 10,
      'next_review': '2026-03-01T00:00:00.000Z',
      'last_review': '2026-02-20T00:00:00.000Z',
      'difficulty': 5.5,
      'stability': 12.0,
      'fsrs_state': 2,
      'lapses': 1,
      'predicted_difficulty': 6.0,
      'review_count': 4,
      'rubric': '["names the runtime","says what it isolates"]',
      'hlc': '2026-02-20T00:00:00.000Z-0000-node',
      'is_deleted': 0,
    };

    test('archives every card row as JSON before dropping the table', () async {
      await writeV5Database([
        reviewedCard,
        {...reviewedCard, 'id': 'q2', 'is_deleted': 1},
      ]);
      final archives = <String>[];

      final upgraded = EngramDatabase.forTesting(
        NativeDatabase(file),
        writeRetiredCardArchive: (json) async => archives.add(json),
      );
      addTearDown(upgraded.close);
      // Opening runs the migration.
      await upgraded.select(upgraded.driftConcepts).get();

      final archive = jsonDecode(archives.single) as Map<String, dynamic>;
      expect(archive['table'], 'drift_quiz_items');
      final rows = archive['rows'] as List<dynamic>;
      expect(rows, hasLength(2));
      expect(rows.first, reviewedCard);
      expect((rows.last as Map<String, dynamic>)['is_deleted'], 1);
    });

    test('drops the card table, creates the new tables and keeps the '
        'graph', () async {
      await writeV5Database([reviewedCard]);

      final upgraded = EngramDatabase.forTesting(
        NativeDatabase(file),
        writeRetiredCardArchive: (_) async {},
      );
      addTearDown(upgraded.close);

      final concept = await upgraded.select(upgraded.driftConcepts).getSingle();
      expect(concept.id, 'c1');

      final tables =
          await upgraded
              .customSelect(
                "SELECT name FROM sqlite_master WHERE type = 'table'",
              )
              .get();
      final names = tables.map((r) => r.read<String>('name')).toSet();
      expect(names, isNot(contains('drift_quiz_items')));
      expect(names, containsAll(['concept_schedules', 'concept_meetings']));

      // No card state carries over: every concept starts with no schedule.
      expect(await upgraded.select(upgraded.conceptSchedules).get(), isEmpty);
      expect(await upgraded.select(upgraded.conceptMeetings).get(), isEmpty);

      await upgraded
          .into(upgraded.conceptMeetings)
          .insert(
            ConceptMeetingsCompanion.insert(
              id: 'm1',
              conceptId: 'c1',
              metAt: '2026-03-01T00:00:00.000Z',
              kind: ConceptMeetingKind.storyTaught,
            ),
          );
      expect(
        await upgraded.select(upgraded.conceptMeetings).get(),
        hasLength(1),
      );
    });

    test('writes no archive when there are no card rows', () async {
      await writeV5Database(const []);
      var archived = false;

      final upgraded = EngramDatabase.forTesting(
        NativeDatabase(file),
        writeRetiredCardArchive: (_) async => archived = true,
      );
      addTearDown(upgraded.close);
      await upgraded.select(upgraded.driftConcepts).get();

      expect(archived, isFalse);
    });

    test('a failed archive leaves the card table in place', () async {
      await writeV5Database([reviewedCard]);

      final failing = EngramDatabase.forTesting(
        NativeDatabase(file),
        writeRetiredCardArchive: (_) async => throw const FileSystemException(),
      );
      await expectLater(
        failing.select(failing.driftConcepts).get(),
        throwsA(isA<FileSystemException>()),
      );
      await failing.close();

      final retried = <String>[];
      final upgraded = EngramDatabase.forTesting(
        NativeDatabase(file),
        writeRetiredCardArchive: (json) async => retried.add(json),
      );
      addTearDown(upgraded.close);
      await upgraded.select(upgraded.driftConcepts).get();
      expect(retried, hasLength(1));
    });
  });

  group('Schema migration v6→v7', () {
    late Directory dir;
    late File file;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('engram_migration_');
      file = File('${dir.path}/engram.sqlite');
    });

    tearDown(() => dir.deleteSync(recursive: true));

    /// Writes a database file in the v6 shape, holding one concept meeting
    /// and one schedule, at `user_version = 6`.
    Future<void> writeV6Database() async {
      final current = EngramDatabase.forTesting(NativeDatabase(file));
      await current
          .into(current.conceptMeetings)
          .insert(
            ConceptMeetingsCompanion.insert(
              id: 'm1',
              conceptId: 'c1',
              metAt: '2026-12-01T00:00:00.000Z',
              kind: ConceptMeetingKind.storyTaught,
            ),
          );
      await current
          .into(current.conceptSchedules)
          .insert(
            ConceptSchedulesCompanion.insert(
              conceptId: 'c1',
              difficulty: 5,
              stability: 3,
              fsrsState: FsrsState.review,
              lapses: 0,
              lastReview: '2026-12-01T00:00:00.000Z',
              nextReview: '2026-12-04T00:00:00.000Z',
              reviewCount: 1,
            ),
          );
      await toV6Tables(current);
      await current.customStatement('PRAGMA user_version = 6');
      await current.close();
    }

    test('upgrading adds an empty evidence table and keeps the rest', () async {
      await writeV6Database();

      final upgraded = EngramDatabase.forTesting(NativeDatabase(file));
      addTearDown(upgraded.close);

      expect(await upgraded.select(upgraded.evidenceEvents).get(), isEmpty);
      expect(
        (await upgraded.select(upgraded.conceptMeetings).getSingle()).id,
        'm1',
      );
      expect(
        (await upgraded.select(upgraded.conceptSchedules).getSingle())
            .conceptId,
        'c1',
      );

      final indexes =
          await upgraded
              .customSelect(
                "SELECT name FROM sqlite_master WHERE type = 'index' "
                "AND tbl_name = 'evidence_events' AND name LIKE 'idx_%'",
              )
              .get();
      expect(indexes.map((r) => r.read<String>('name')), {
        'idx_evidence_events_concept',
        'idx_evidence_events_hlc',
      });

      final event = testEvidenceEvent();
      await upgraded
          .into(upgraded.evidenceEvents)
          .insert(event.toCompanion(hlc: 'h1'));
      final row = await upgraded.select(upgraded.evidenceEvents).getSingle();
      expect(row.toDomain()?.id, event.id);
      expect(row.hlc, 'h1');
    });
  });

  group('EvidenceEvents', () {
    test('every outcome kind round-trips through a row', () async {
      final events = [
        testEvidenceEvent(id: 'graded'),
        testEvidenceEvent(
          id: 'skipped',
          reply: '',
          outcome: const Unanswered(),
          countsAs: null,
          metSince: true,
        ),
        testEvidenceEvent(
          id: 'failed',
          outcome: const GradingFailed(GradingFailure.noToolCall, 'end turn'),
        ),
      ];
      for (final e in events) {
        await db.into(db.evidenceEvents).insert(e.toCompanion());
      }

      final read = {
        for (final row in await db.select(db.evidenceEvents).get())
          row.id: row.toDomain()!,
      };
      final graded = read['graded']!;
      expect(graded.reply.text, testReplyText);
      expect(graded.rubric, events.first.rubric);
      expect(graded.countsAs, ExchangeCountsAs.conceptReview);
      expect(graded.visibleTextDigest, events.first.visibleTextDigest);
      expect(graded.graderVersion, testGraderVersion);
      expect(graded.occurredAt, events.first.occurredAt);
      final receipt = (graded.outcome as Graded).receipt;
      expect(receipt.parroted, {0});
      expect(receipt.rating, testReceipt().rating);

      expect(read['skipped']!.outcome, isA<Unanswered>());
      expect(read['skipped']!.countsAs, isNull);
      expect(read['skipped']!.conceptMetSinceLastReview, isTrue);
      expect(
        read['failed']!.outcome,
        isA<GradingFailed>().having(
          (f) => f.failure,
          'failure',
          GradingFailure.noToolCall,
        ),
      );
    });

    test('a row this version cannot read maps to no event', () async {
      await db
          .into(db.evidenceEvents)
          .insert(
            testEvidenceEvent().toCompanion().copyWith(
              openingKind: const Value('riddle'),
            ),
          );
      final row = await db.select(db.evidenceEvents).getSingle();
      expect(row.toDomain(), isNull);
    });
  });

  group('Cross-table operations', () {
    test('transaction rolls back on failure', () async {
      await db
          .into(db.driftConcepts)
          .insert(
            DriftConceptsCompanion.insert(
              id: 'c1',
              name: 'Existing',
              description: 'Already here',
              sourceDocumentId: 'doc1',
              tags: IList(const []),
            ),
          );

      try {
        await db.transaction(() async {
          // This succeeds
          await db
              .into(db.driftConcepts)
              .insertOnConflictUpdate(
                DriftConceptsCompanion.insert(
                  id: 'c1',
                  name: 'Modified',
                  description: 'Changed in transaction',
                  sourceDocumentId: 'doc1',
                  tags: IList(const []),
                ),
              );

          // Force a rollback
          throw Exception('Simulated failure');
        });
      } catch (_) {
        // Expected
      }

      // Original row should be unchanged after rollback
      final row =
          await (db.select(db.driftConcepts)
            ..where((t) => t.id.equals('c1'))).getSingle();
      expect(row.name, 'Existing');
    });
  });
}

/// Turns [db]'s current tables back into the v6 set, without the evidence
/// table v7 adds.
Future<void> toV6Tables(EngramDatabase db) async {
  await db.customStatement('DROP TABLE evidence_events');
}

/// Turns [db]'s current tables back into the v5 set: the retired card table
/// as v5 created it, without the tables v6 adds.
Future<void> toV5Tables(EngramDatabase db) async {
  await toV6Tables(db);
  await db.customStatement('DROP TABLE concept_schedules');
  await db.customStatement('DROP TABLE concept_meetings');
  await db.customStatement(
    'CREATE TABLE drift_quiz_items ('
    'id TEXT NOT NULL PRIMARY KEY, '
    'concept_id TEXT NOT NULL, '
    'question TEXT NOT NULL, '
    'answer TEXT NOT NULL, '
    'interval INTEGER NOT NULL, '
    'next_review TEXT NOT NULL, '
    'last_review TEXT NULL, '
    'difficulty REAL NULL, '
    'stability REAL NULL, '
    'fsrs_state INTEGER NULL, '
    'lapses INTEGER NULL, '
    'predicted_difficulty REAL NULL, '
    'review_count INTEGER NOT NULL DEFAULT 0, '
    'rubric TEXT NULL, '
    "hlc TEXT NOT NULL DEFAULT '', "
    'is_deleted INTEGER NOT NULL DEFAULT 0)',
  );
  await db.customStatement(
    'CREATE INDEX idx_drift_quiz_items_hlc ON drift_quiz_items (hlc)',
  );
}
