import 'package:drift/native.dart';
import 'package:engram/src/engine/fsrs_engine.dart';
import 'package:engram/src/models/concept.dart';
import 'package:engram/src/models/concept_meeting.dart';
import 'package:engram/src/models/document_metadata.dart';
import 'package:engram/src/models/relationship.dart';
import 'package:engram/src/models/topic.dart';
import 'package:engram/src/storage/drift/drift_mappers.dart';
import 'package:engram/src/storage/drift/engram_database.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:test/test.dart';

import '../../helpers/concept_schedule_helpers.dart';

/// Round-trip tests: domain → toCompanion() → DB insert → DB select → toDomain() → verify equality.
///
/// Each test inserts via the mapper companion, reads back the Drift data class,
/// and converts back to the domain model to verify nothing is lost.
void main() {
  late EngramDatabase db;

  setUp(() {
    db = EngramDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  group('Concept mapper', () {
    test('round-trips all fields including parentConceptId', () async {
      final concept = Concept(
        id: 'c1',
        name: 'Docker',
        description: 'Container runtime',
        sourceDocumentId: 'doc1',
        tags: const ['devops', 'containers'],
        parentConceptId: 'parent1',
      );

      await db.into(db.driftConcepts).insert(concept.toCompanion());
      final row = await db.select(db.driftConcepts).getSingle();
      final result = row.toDomain();

      expect(result.id, concept.id);
      expect(result.name, concept.name);
      expect(result.description, concept.description);
      expect(result.sourceDocumentId, concept.sourceDocumentId);
      expect(result.tags, concept.tags);
      expect(result.parentConceptId, 'parent1');
      expect(result.isSubConcept, isTrue);
    });

    test('round-trips with null parentConceptId', () async {
      final concept = Concept(
        id: 'c2',
        name: 'Kubernetes',
        description: 'Container orchestration',
        sourceDocumentId: 'doc1',
      );

      await db.into(db.driftConcepts).insert(concept.toCompanion());
      final row = await db.select(db.driftConcepts).getSingle();
      final result = row.toDomain();

      expect(result.parentConceptId, isNull);
      expect(result.isSubConcept, isFalse);
    });

    test('round-trips with empty tags', () async {
      final concept = Concept(
        id: 'c3',
        name: 'Helm',
        description: 'Package manager',
        sourceDocumentId: 'doc1',
      );

      await db.into(db.driftConcepts).insert(concept.toCompanion());
      final row = await db.select(db.driftConcepts).getSingle();
      final result = row.toDomain();

      expect(result.tags, isEmpty);
    });

    test('omits embedding and hlc (uses DB defaults)', () async {
      final concept = Concept(
        id: 'c4',
        name: 'Test',
        description: 'Test',
        sourceDocumentId: 'doc1',
      );

      await db.into(db.driftConcepts).insert(concept.toCompanion());
      final row = await db.select(db.driftConcepts).getSingle();

      // DB defaults
      expect(row.embedding, isNull);
      expect(row.hlc, '');
    });
  });

  group('Relationship mapper', () {
    test('round-trips all fields with explicit type', () async {
      const relationship = Relationship(
        id: 'r1',
        fromConceptId: 'c1',
        toConceptId: 'c2',
        label: 'depends on',
        description: 'Docker depends on Linux namespaces',
        type: RelationshipType.prerequisite,
      );

      await db.into(db.driftRelationships).insert(relationship.toCompanion());
      final row = await db.select(db.driftRelationships).getSingle();
      final result = row.toDomain();

      expect(result.id, relationship.id);
      expect(result.fromConceptId, relationship.fromConceptId);
      expect(result.toConceptId, relationship.toConceptId);
      expect(result.label, relationship.label);
      expect(result.description, relationship.description);
      expect(result.type, RelationshipType.prerequisite);
    });

    test('stores resolvedType for null type (inferred from label)', () async {
      const relationship = Relationship(
        id: 'r2',
        fromConceptId: 'c1',
        toConceptId: 'c2',
        label: 'depends on',
        // type is null — legacy data
      );

      // resolvedType should infer 'prerequisite' from label
      expect(relationship.resolvedType, RelationshipType.prerequisite);

      await db.into(db.driftRelationships).insert(relationship.toCompanion());
      final row = await db.select(db.driftRelationships).getSingle();
      final result = row.toDomain();

      // After round-trip, type is explicitly stored as prerequisite
      expect(result.type, RelationshipType.prerequisite);
    });

    test('round-trips with null description', () async {
      const relationship = Relationship(
        id: 'r3',
        fromConceptId: 'c1',
        toConceptId: 'c2',
        label: 'related',
        type: RelationshipType.relatedTo,
      );

      await db.into(db.driftRelationships).insert(relationship.toCompanion());
      final row = await db.select(db.driftRelationships).getSingle();
      final result = row.toDomain();

      expect(result.description, isNull);
    });
  });

  group('ConceptSchedule mapper', () {
    test('round-trips full FSRS state', () async {
      final schedule = testSchedule(
        conceptId: 'c1',
        difficulty: 4.2,
        stability: 12.5,
        fsrsState: FsrsState.relearning,
        lapses: 1,
        lastReview: DateTime.utc(2026, 2, 24),
        nextReview: DateTime.utc(2026, 3, 1),
        reviewCount: 7,
      );

      await db.into(db.conceptSchedules).insert(schedule.toCompanion());
      final row = await db.select(db.conceptSchedules).getSingle();

      expect(row.toDomain(), schedule);
    });

    test('preserves DateTime precision through ISO 8601', () async {
      final now = DateTime.utc(2026, 2, 24, 15, 30, 45, 123);
      final schedule = testSchedule(
        nextReview: now,
        lastReview: now.subtract(const Duration(days: 3)),
      );

      await db.into(db.conceptSchedules).insert(schedule.toCompanion());
      final result =
          (await db.select(db.conceptSchedules).getSingle()).toDomain();

      expect(result?.nextReview, now);
      expect(result?.lastReview, now.subtract(const Duration(days: 3)));
    });

    test('stamps hlc and defaults isDeleted to false', () async {
      await db
          .into(db.conceptSchedules)
          .insert(testSchedule().toCompanion(hlc: 'hlc-1'));
      final row = await db.select(db.conceptSchedules).getSingle();

      expect(row.hlc, 'hlc-1');
      expect(row.isDeleted, isFalse);
    });

    test('toDomain is null for a row that is not a valid schedule', () async {
      await db.into(db.conceptSchedules).insert(testSchedule().toCompanion());
      await db.customStatement(
        "UPDATE concept_schedules SET last_review = 'not a date'",
      );
      final row = await db.select(db.conceptSchedules).getSingle();

      expect(row.toDomain(), isNull);
    });

    test('toInsertCompanion keeps hlc and isDeleted', () async {
      await db
          .into(db.conceptSchedules)
          .insert(testSchedule().toCompanion(hlc: 'hlc-1'));
      await db.customStatement('UPDATE concept_schedules SET is_deleted = 1');
      final row = await db.select(db.conceptSchedules).getSingle();
      await db.delete(db.conceptSchedules).go();

      await db.into(db.conceptSchedules).insert(row.toInsertCompanion());

      expect(await db.select(db.conceptSchedules).getSingle(), row);
    });
  });

  group('ConceptMeeting mapper', () {
    test('round-trips all fields', () async {
      final meeting = testMeeting(
        'c1',
        id: 'm1',
        metAt: DateTime.utc(2026, 2, 24, 15, 30, 45, 123),
        kind: ConceptMeetingKind.passageRead,
      );

      await db.into(db.conceptMeetings).insert(meeting.toCompanion());
      final row = await db.select(db.conceptMeetings).getSingle();

      expect(row.toDomain(), meeting);
    });

    test('toDomain is null for a row whose time does not parse', () async {
      await db.into(db.conceptMeetings).insert(testMeeting('c1').toCompanion());
      await db.customStatement(
        "UPDATE concept_meetings SET met_at = 'not a date'",
      );
      final row = await db.select(db.conceptMeetings).getSingle();

      expect(row.toDomain(), isNull);
    });

    test('toInsertCompanion keeps hlc', () async {
      await db
          .into(db.conceptMeetings)
          .insert(testMeeting('c1').toCompanion(hlc: 'hlc-1'));
      final row = await db.select(db.conceptMeetings).getSingle();
      await db.delete(db.conceptMeetings).go();

      await db.into(db.conceptMeetings).insert(row.toInsertCompanion());

      final copy = await db.select(db.conceptMeetings).getSingle();
      expect(copy, row);
      expect(copy.hlc, 'hlc-1');
    });
  });

  group('DocumentMetadata mapper', () {
    test('round-trips all fields', () async {
      final doc = DocumentMetadata(
        documentId: 'doc1',
        title: 'Docker Guide',
        updatedAt: '2026-02-20T10:00:00.000Z',
        ingestedAt: DateTime.utc(2026, 2, 24),
        collectionId: 'col1',
        collectionName: 'DevOps',
        ingestedText: 'Docker is a container runtime...',
      );

      await db.into(db.driftDocuments).insert(doc.toCompanion());
      final row = await db.select(db.driftDocuments).getSingle();
      final result = row.toDomain();

      expect(result.documentId, doc.documentId);
      expect(result.title, doc.title);
      expect(result.updatedAt, doc.updatedAt);
      expect(result.ingestedAt, doc.ingestedAt);
      expect(result.collectionId, doc.collectionId);
      expect(result.collectionName, doc.collectionName);
      expect(result.ingestedText, doc.ingestedText);
    });

    test('round-trips with null optional fields', () async {
      final doc = DocumentMetadata(
        documentId: 'doc2',
        title: 'Kubernetes Basics',
        updatedAt: '2026-01-15T08:00:00.000Z',
        ingestedAt: DateTime.utc(2026, 1, 20),
      );

      await db.into(db.driftDocuments).insert(doc.toCompanion());
      final row = await db.select(db.driftDocuments).getSingle();
      final result = row.toDomain();

      expect(result.collectionId, isNull);
      expect(result.collectionName, isNull);
      expect(result.ingestedText, isNull);
    });

    test('updatedAt stays as String (Outline API passthrough)', () async {
      const outlineTimestamp = '2026-02-20T10:00:00.000Z';
      final doc = DocumentMetadata(
        documentId: 'doc3',
        title: 'Test',
        updatedAt: outlineTimestamp,
        ingestedAt: DateTime.utc(2026, 2, 24),
      );

      await db.into(db.driftDocuments).insert(doc.toCompanion());
      final row = await db.select(db.driftDocuments).getSingle();
      final result = row.toDomain();

      // updatedAt should pass through unchanged — it's a String, not DateTime
      expect(result.updatedAt, outlineTimestamp);
    });
  });

  group('Topic mapper', () {
    test('round-trips topic fields (documentIds via join table)', () async {
      final topic = Topic(
        id: 't1',
        name: 'Container Orchestration',
        description: 'Docker + K8s concepts',
        documentIds: const {'doc1', 'doc2', 'doc3'},
        createdAt: DateTime.utc(2026, 1, 15),
        lastIngestedAt: DateTime.utc(2026, 2, 20),
      );

      // Insert topic row
      await db.into(db.driftTopics).insert(topic.toCompanion());

      // Insert join rows (caller responsibility)
      for (final docId in topic.documentIds) {
        await db
            .into(db.driftTopicDocuments)
            .insert(
              DriftTopicDocumentsCompanion.insert(
                topicId: topic.id,
                documentId: docId,
              ),
            );
      }

      // Read back
      final topicRow = await db.select(db.driftTopics).getSingle();
      final joinRows = await db.select(db.driftTopicDocuments).get();
      final docIds = joinRows.map((r) => r.documentId).toSet();

      final result = topicRow.toDomain(documentIds: docIds);

      expect(result.id, topic.id);
      expect(result.name, topic.name);
      expect(result.description, topic.description);
      expect(result.documentIds, ISet(const {'doc1', 'doc2', 'doc3'}));
      expect(result.createdAt, topic.createdAt);
      expect(result.lastIngestedAt, topic.lastIngestedAt);
    });

    test('round-trips with null optional fields', () async {
      final topic = Topic(
        id: 't2',
        name: 'Minimal Topic',
        createdAt: DateTime.utc(2026, 2, 1),
      );

      await db.into(db.driftTopics).insert(topic.toCompanion());
      final topicRow = await db.select(db.driftTopics).getSingle();
      final result = topicRow.toDomain(documentIds: const {});

      expect(result.description, isNull);
      expect(result.documentIds, isEmpty);
      expect(result.lastIngestedAt, isNull);
    });
  });
}
