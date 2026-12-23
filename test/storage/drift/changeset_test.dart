import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:engram/src/crdt/graph_changeset.dart';
import 'package:engram/src/crdt/hlc_manager.dart';
import 'package:engram/src/engine/fsrs_engine.dart';
import 'package:engram/src/models/assessment.dart';
import 'package:engram/src/models/concept.dart';
import 'package:engram/src/models/document_metadata.dart';
import 'package:engram/src/models/knowledge_graph.dart';
import 'package:engram/src/models/relationship.dart';
import 'package:engram/src/models/concept_meeting.dart';
import 'package:engram/src/models/source_passage.dart';
import 'package:engram/src/models/topic.dart';
import 'package:engram/src/storage/drift/drift_graph_repository.dart';
import 'package:engram/src/storage/drift/engram_database.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:test/test.dart';

import '../../helpers/concept_schedule_helpers.dart';
import '../../helpers/evidence_event_helpers.dart';

void main() {
  // -------------------------------------------------------------------------
  // Two-device simulation setup
  // -------------------------------------------------------------------------

  late EngramDatabase dbA;
  late EngramDatabase dbB;
  late HlcManager hlcA;
  late HlcManager hlcB;
  late DriftGraphRepository repoA;
  late DriftGraphRepository repoB;

  setUp(() {
    dbA = EngramDatabase.forTesting(NativeDatabase.memory());
    dbB = EngramDatabase.forTesting(NativeDatabase.memory());
    hlcA = HlcManager(nodeId: 'device-A');
    hlcB = HlcManager(nodeId: 'device-B');
    repoA = DriftGraphRepository(db: dbA, hlcManager: hlcA);
    repoB = DriftGraphRepository(db: dbB, hlcManager: hlcB);
  });

  tearDown(() async {
    await dbA.close();
    await dbB.close();
  });

  // -------------------------------------------------------------------------
  // Test fixtures
  // -------------------------------------------------------------------------

  KnowledgeGraph fullGraph() {
    return KnowledgeGraph(
      concepts: [
        Concept(
          id: 'c1',
          name: 'Docker',
          description: 'Container runtime',
          sourceDocumentId: 'doc1',
          tags: const ['devops', 'containers'],
        ),
        Concept(
          id: 'c2',
          name: 'Kubernetes',
          description: 'Container orchestration',
          sourceDocumentId: 'doc1',
          parentConceptId: 'c1',
        ),
      ],
      relationships: [
        Relationship(
          id: 'r1',
          fromConceptId: 'c2',
          toConceptId: 'c1',
          label: 'depends on',
          description: 'K8s requires Docker or similar runtime',
          type: RelationshipType.prerequisite,
          passages: IList([
            SourcePassage.locate(
              documentId: 'doc1',
              documentText:
                  'Kubernetes schedules containers that a '
                  'runtime such as Docker runs.',
              quote: 'a runtime such as Docker',
            )!,
          ]),
        ),
      ],
      conceptSchedules: [
        testSchedule(
          conceptId: 'c1',
          difficulty: 4.2,
          stability: 12.5,
          fsrsState: FsrsState.review,
          lapses: 1,
          reviewCount: 7,
        ),
        testSchedule(conceptId: 'c2'),
      ],
      conceptMeetings: [
        testMeeting('c1', id: 'm1'),
        testMeeting('c2', id: 'm2', kind: ConceptMeetingKind.openingAnswered),
      ],
      documentMetadata: [
        DocumentMetadata(
          documentId: 'doc1',
          title: 'Container Basics',
          updatedAt: '2026-02-20T10:00:00.000Z',
          ingestedAt: DateTime.utc(2026, 2, 24),
          collectionId: 'col1',
          collectionName: 'DevOps',
          ingestedText: 'Docker is a container runtime...',
        ),
      ],
      topics: [
        Topic(
          id: 't1',
          name: 'Containers',
          description: 'Docker and K8s',
          documentIds: const {'doc1'},
          createdAt: DateTime.utc(2026, 1, 15),
          lastIngestedAt: DateTime.utc(2026, 2, 20),
        ),
      ],
    );
  }

  /// A re-extraction of doc1 that keeps only c1, so c2 and r1 are dropped.
  ExtractionResult keepOnlyC1() => ExtractionResult(
    concepts: [
      Concept(
        id: 'c1',
        name: 'Docker',
        description: 'Container runtime',
        sourceDocumentId: 'doc1',
      ),
    ],
    relationships: const [],
  );

  /// A re-extraction of doc1 that yields just c1 with [description].
  ExtractionResult onlyC1(String description) => ExtractionResult(
    concepts: [
      Concept(
        id: 'c1',
        name: 'Docker',
        description: description,
        sourceDocumentId: 'doc1',
      ),
    ],
    relationships: const [],
  );

  const dropEverything = ExtractionResult(concepts: [], relationships: []);

  /// Re-extracts doc1 as [result] on [target], the way ingest does.
  Future<void> reExtractDoc1(
    DriftGraphRepository target,
    ExtractionResult result,
  ) async {
    final current = await target.load();
    await target.applyExtraction(
      current
          .withExtraction(
            result,
            documentId: 'doc1',
            documentTitle: 'Container Basics',
            updatedAt: '2026-02-21T10:00:00.000Z',
          )
          .patch,
    );
  }

  // -------------------------------------------------------------------------
  // getChangeset
  // -------------------------------------------------------------------------

  group('getChangeset', () {
    test('returns empty changeset on empty DB', () async {
      final changeset = await repoA.getChangeset(modifiedAfter: '');
      expect(changeset.isEmpty, isTrue);
      expect(changeset.recordCount, 0);
    });

    test('returns full state when modifiedAfter is empty string', () async {
      await repoA.seedEmpty(fullGraph());

      final changeset = await repoA.getChangeset(modifiedAfter: '');

      expect(changeset.concepts.length, 2);
      expect(changeset.relationships.length, 1);
      expect(changeset.conceptSchedules.length, 2);
      expect(changeset.conceptMeetings.length, 2);
      expect(changeset.documents.length, 1);
      expect(changeset.topics.length, 1);
      expect(changeset.topicDocuments.length, 1);
      expect(changeset.recordCount, 10);
    });

    test('returns incremental changes after a given HLC', () async {
      await repoA.seedEmpty(fullGraph());

      // Record the HLC after the first save
      final afterFirstSave = await repoA.getLastModified();

      // Make a second change — a review writes c1's schedule
      final updated = testSchedule(
        conceptId: 'c1',
        difficulty: 6.0,
        reviewCount: 8,
      );
      await repoA.saveConceptSchedule(updated);

      // Changeset since first save should only contain q1
      final changeset = await repoA.getChangeset(modifiedAfter: afterFirstSave);

      expect(changeset.conceptSchedules.single.conceptId, 'c1');
      expect(changeset.conceptMeetings, isEmpty);
      expect(changeset.concepts, isEmpty);
      expect(changeset.relationships, isEmpty);
    });

    test('includes tombstoned rows in changeset', () async {
      await repoA.seedEmpty(fullGraph());
      final afterFirstSave = await repoA.getLastModified();

      // Tombstone c2 by re-extracting doc1 without it
      await reExtractDoc1(repoA, keepOnlyC1());

      final changeset = await repoA.getChangeset(modifiedAfter: afterFirstSave);

      // Should include tombstoned c2
      final tombstoned = changeset.concepts.where((c) => c.id == 'c2').toList();
      expect(tombstoned.length, 1);
      expect(tombstoned.first.isDeleted, isTrue);
    });

    test('returns empty changeset for future HLC', () async {
      await repoA.seedEmpty(fullGraph());

      const futureHlc = '9999-12-31T23:59:59.999Z-ffff-future';
      final changeset = await repoA.getChangeset(modifiedAfter: futureHlc);

      expect(changeset.isEmpty, isTrue);
    });
  });

  // -------------------------------------------------------------------------
  // mergeChangeset
  // -------------------------------------------------------------------------

  group('mergeChangeset', () {
    test('newer incoming row wins over existing (LWW)', () async {
      // Device A saves the full graph
      await repoA.seedEmpty(fullGraph());

      // Device B saves the same concept with a different description
      await repoB.seedEmpty(
        KnowledgeGraph(
          concepts: [
            Concept(
              id: 'c1',
              name: 'Docker',
              description: 'Updated by device B',
              sourceDocumentId: 'doc1',
            ),
          ],
        ),
      );

      // Device B's HLC is newer because it wrote after A
      final changesetFromB = await repoB.getChangeset(modifiedAfter: '');

      final written = await repoA.mergeChangeset(changesetFromB);
      expect(written, greaterThan(0));

      // Verify B's version won on device A
      final loaded = await repoA.load();
      final c1 = loaded.concepts.firstWhere((c) => c.id == 'c1');
      expect(c1.description, 'Updated by device B');
    });

    test('a review on another device reaches this one', () async {
      // B receives A's graph, reviews c1, and A merges B's newer schedule.
      // Changesets go through JSON as they do in FirestoreSyncTransport.
      GraphChangeset overTheWire(GraphChangeset changeset) =>
          GraphChangeset.fromJson(changeset.toJson());

      await repoA.seedEmpty(fullGraph());
      await repoB.mergeChangeset(
        overTheWire(await repoA.getChangeset(modifiedAfter: '')),
      );

      final onB = (await repoB.load()).scheduleOf('c1')!;
      final reviewed = onB.withReview(
        FsrsRating.good,
        now: DateTime.utc(2026, 3, 1),
      );
      await repoB.saveConceptSchedule(reviewed);

      final sinceA = await repoA.getLastModified();
      await repoA.mergeChangeset(
        overTheWire(await repoB.getChangeset(modifiedAfter: sinceA)),
      );

      expect((await repoA.load()).scheduleOf('c1'), reviewed);
    });

    test('meetings recorded on two devices are both kept', () async {
      await repoA.addConceptMeetings([testMeeting('c1', id: 'on-a')]);
      await repoB.addConceptMeetings([testMeeting('c2', id: 'on-b')]);

      await repoA.mergeChangeset(await repoB.getChangeset(modifiedAfter: ''));
      await repoB.mergeChangeset(await repoA.getChangeset(modifiedAfter: ''));

      for (final repo in [repoA, repoB]) {
        final graph = await repo.load();
        expect(graph.metConceptIds, {'c1', 'c2'});
      }
    });

    test('older incoming row is skipped', () async {
      // Device A saves first
      await repoA.seedEmpty(
        KnowledgeGraph(
          concepts: [
            Concept(
              id: 'c1',
              name: 'Docker',
              description: 'Original by A',
              sourceDocumentId: 'doc1',
            ),
          ],
        ),
      );

      // Get changeset from A (older)
      final changesetFromA = await repoA.getChangeset(modifiedAfter: '');

      // Device B saves a newer version
      await repoB.seedEmpty(
        KnowledgeGraph(
          concepts: [
            Concept(
              id: 'c1',
              name: 'Docker',
              description: 'Updated by B (newer)',
              sourceDocumentId: 'doc1',
            ),
          ],
        ),
      );

      // Merge A's older changeset into B — should be skipped
      final written = await repoB.mergeChangeset(changesetFromA);
      expect(written, 0);

      // B's version should survive
      final loaded = await repoB.load();
      final c1 = loaded.concepts.firstWhere((c) => c.id == 'c1');
      expect(c1.description, 'Updated by B (newer)');
    });

    test('idempotent — re-merging same changeset has no effect', () async {
      await repoA.seedEmpty(fullGraph());
      final changeset = await repoA.getChangeset(modifiedAfter: '');

      // First merge into B
      final written1 = await repoB.mergeChangeset(changeset);
      expect(written1, 10); // all rows new

      // Second merge — same data, should be skipped
      final written2 = await repoB.mergeChangeset(changeset);
      expect(written2, 0);

      // Data should be identical
      final loadedB = await repoB.load();
      expect(loadedB.concepts.length, 2);
      expect(loadedB.relationships.length, 1);
    });

    test('tombstone propagates via merge', () async {
      // Both devices start with the same graph
      await repoA.seedEmpty(fullGraph());
      final initialChangeset = await repoA.getChangeset(modifiedAfter: '');
      await repoB.mergeChangeset(initialChangeset);

      // Device A tombstones c2
      await reExtractDoc1(repoA, keepOnlyC1());

      // Get delta from A (includes the tombstone)
      final afterInitial = initialChangeset.concepts.first.hlc;
      final delta = await repoA.getChangeset(modifiedAfter: afterInitial);

      // Merge into B
      await repoB.mergeChangeset(delta);

      // B should no longer see c2
      final loaded = await repoB.load();
      expect(loaded.concepts.any((c) => c.id == 'c2'), isFalse);
      expect(loaded.concepts.length, 1);
      expect(loaded.concepts.first.id, 'c1');

      // But c2 should exist as tombstone in raw DB
      final rawConcepts = await dbB.select(dbB.driftConcepts).get();
      final c2 = rawConcepts.where((c) => c.id == 'c2');
      expect(c2.length, 1);
      expect(c2.first.isDeleted, isTrue);
    });

    test('resurrection — newer alive row overwrites tombstone', () async {
      // Device A has c1 tombstoned
      await repoA.seedEmpty(fullGraph());
      await reExtractDoc1(repoA, dropEverything);

      // Device B resurrects c1 with a newer HLC
      await reExtractDoc1(
        repoB,
        ExtractionResult(
          concepts: [
            Concept(
              id: 'c1',
              name: 'Docker Resurrected',
              description: 'Back from the dead',
              sourceDocumentId: 'doc1',
            ),
          ],
          relationships: const [],
        ),
      );

      final changesetFromB = await repoB.getChangeset(modifiedAfter: '');
      await repoA.mergeChangeset(changesetFromB);

      // c1 should be alive on device A
      final loaded = await repoA.load();
      final c1 = loaded.concepts.where((c) => c.id == 'c1');
      expect(c1.length, 1);
      expect(c1.first.name, 'Docker Resurrected');
    });

    test('HLC advances on merge (causal ordering)', () async {
      await repoA.seedEmpty(fullGraph());
      await reExtractDoc1(repoA, dropEverything);
      final hlcBeforeMerge = hlcB.canonicalTime.toString();

      final changeset = await repoA.getChangeset(modifiedAfter: '');
      await repoB.mergeChangeset(changeset);

      final hlcAfterMerge = hlcB.canonicalTime.toString();

      // B's clock should have advanced
      expect(hlcAfterMerge.compareTo(hlcBeforeMerge), greaterThan(0));
    });

    test('a seeded row loses to any real write of the same row', () async {
      // B's fresh install seeds an old copy of the graph; A has edited c1.
      await repoA.seedEmpty(fullGraph());
      await reExtractDoc1(
        repoA,
        ExtractionResult(
          concepts: [
            Concept(
              id: 'c1',
              name: 'Docker, edited',
              description: 'Edited on A',
              sourceDocumentId: 'doc1',
            ),
          ],
          relationships: const [],
        ),
      );
      await repoB.seedEmpty(fullGraph());

      await repoA.mergeChangeset(await repoB.getChangeset(modifiedAfter: ''));
      await repoB.mergeChangeset(await repoA.getChangeset(modifiedAfter: ''));

      for (final repo in [repoA, repoB]) {
        final c1 = (await repo.load()).concepts.singleWhere(
          (c) => c.id == 'c1',
        );
        expect(c1.name, 'Docker, edited');
      }
    });

    test('merges all table types correctly', () async {
      await repoA.seedEmpty(fullGraph());
      final changeset = await repoA.getChangeset(modifiedAfter: '');

      final written = await repoB.mergeChangeset(changeset);
      expect(written, 10); // 2c + 1r + 2s + 2m + 1d + 1t + 1td

      final loaded = await repoB.load();
      expect(loaded.concepts.length, 2);
      expect(loaded.relationships.length, 1);
      expect(loaded.conceptSchedules.length, 2);
      expect(loaded.conceptMeetings.length, 2);
      expect(loaded.documentMetadata.length, 1);
      expect(loaded.topics.length, 1);
      expect(loaded.topics.first.documentIds.length, 1);

      // Verify content fidelity
      final c1 = loaded.scheduleOf('c1')!;
      expect(c1.difficulty, 4.2);
      expect(c1.stability, 12.5);
      expect(c1.fsrsState, FsrsState.review);
      expect(c1.lapses, 1);
      expect(c1.reviewCount, 7);
      expect(
        loaded.conceptMeetings,
        unorderedEquals(fullGraph().conceptMeetings),
      );

      final doc = loaded.documentMetadata.first;
      expect(doc.collectionId, 'col1');
      expect(doc.ingestedText, 'Docker is a container runtime...');

      final r1 = loaded.relationships.first;
      expect(r1.type, RelationshipType.prerequisite);
      expect(r1.description, 'K8s requires Docker or similar runtime');
    });

    test('watch() fires after merge', () async {
      // Set up a watch on device B
      final emissions = <KnowledgeGraph>[];
      final completer = Completer<void>();
      var count = 0;

      final subscription = repoB.watch().listen((graph) {
        emissions.add(graph);
        count++;
        if (count >= 2) completer.complete();
      });

      // Wait for initial empty emission
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(emissions.length, 1);
      expect(emissions.first.concepts, isEmpty);

      // Merge a changeset from A
      await repoA.seedEmpty(fullGraph());
      final changeset = await repoA.getChangeset(modifiedAfter: '');
      await repoB.mergeChangeset(changeset);

      await completer.future.timeout(const Duration(seconds: 5));
      expect(emissions.length, greaterThanOrEqualTo(2));
      expect(emissions.last.concepts.length, 2);

      await subscription.cancel();
    });

    test('empty changeset returns 0 without error', () async {
      final written = await repoA.mergeChangeset(const GraphChangeset());
      expect(written, 0);
    });
  });

  // -------------------------------------------------------------------------
  // Serialization round-trip
  // -------------------------------------------------------------------------

  group('serialization', () {
    test(
      'a relationship from a peer that predates passages has none',
      () async {
        await repoA.seedEmpty(fullGraph());
        final json = (await repoA.getChangeset(modifiedAfter: '')).toJson();
        for (final row in json['drift_relationships']! as List<dynamic>) {
          (row as Map<String, Object?>).remove('passages');
        }

        final restored = GraphChangeset.fromJson(json);
        expect(restored.relationships.single.passages, isEmpty);
      },
    );

    test('relationship passages survive the wire', () async {
      await repoA.seedEmpty(fullGraph());
      final original = await repoA.getChangeset(modifiedAfter: '');
      final restored = GraphChangeset.fromJson(original.toJson());

      expect(
        restored.relationships.single.passages.single.exact,
        'a runtime such as Docker',
      );
    });

    test('toJson/fromJson round-trips all column types', () async {
      await repoA.seedEmpty(fullGraph());
      final original = await repoA.getChangeset(modifiedAfter: '');

      final json = original.toJson();
      final restored = GraphChangeset.fromJson(json);

      expect(restored.recordCount, original.recordCount);

      // Concepts
      expect(restored.concepts.length, original.concepts.length);
      final c1 = restored.concepts.firstWhere((c) => c.id == 'c1');
      expect(c1.name, 'Docker');
      expect(c1.tags.toList(), ['devops', 'containers']);
      expect(c1.parentConceptId, isNull);
      expect(c1.hlc, isNotEmpty);
      expect(c1.isDeleted, isFalse);

      final c2 = restored.concepts.firstWhere((c) => c.id == 'c2');
      expect(c2.parentConceptId, 'c1');

      // Relationships
      final r1 = restored.relationships.first;
      expect(r1.type, RelationshipType.prerequisite);
      expect(r1.description, 'K8s requires Docker or similar runtime');

      // Concept schedules — FSRS state
      final s1 = restored.conceptSchedules.firstWhere(
        (s) => s.conceptId == 'c1',
      );
      expect(s1.difficulty, 4.2);
      expect(s1.stability, 12.5);
      expect(s1.fsrsState, FsrsState.review);
      expect(s1.lapses, 1);
      expect(s1.reviewCount, 7);

      // Concept meetings
      final m2 = restored.conceptMeetings.firstWhere((m) => m.id == 'm2');
      expect(m2.conceptId, 'c2');
      expect(m2.kind, ConceptMeetingKind.openingAnswered);

      // Documents
      final doc = restored.documents.first;
      expect(doc.documentId, 'doc1');
      expect(doc.collectionId, 'col1');
      expect(doc.ingestedText, 'Docker is a container runtime...');

      // Topics
      final t1 = restored.topics.first;
      expect(t1.name, 'Containers');
      expect(t1.description, 'Docker and K8s');

      // Topic documents
      final td = restored.topicDocuments.first;
      expect(td.topicId, 't1');
      expect(td.documentId, 'doc1');
    });

    test('toJson/fromJson preserves every column of every row', () async {
      // Drift data classes compare every column, so a column the wire format
      // drops fails here even if no field-level assertion above names it.
      await repoA.seedEmpty(fullGraph());
      final original = await repoA.getChangeset(modifiedAfter: '');
      final restored = GraphChangeset.fromJson(original.toJson());

      expect(restored.concepts, unorderedEquals(original.concepts));
      expect(restored.relationships, unorderedEquals(original.relationships));
      expect(
        restored.conceptSchedules,
        unorderedEquals(original.conceptSchedules),
      );
      expect(
        restored.conceptMeetings,
        unorderedEquals(original.conceptMeetings),
      );
      expect(restored.documents, unorderedEquals(original.documents));
      expect(restored.topics, unorderedEquals(original.topics));
      expect(restored.topicDocuments, unorderedEquals(original.topicDocuments));
      expect(
        original.conceptSchedules,
        isNotEmpty,
        reason: 'fixture must hold schedules for this test to cover them',
      );
      expect(
        original.conceptMeetings,
        isNotEmpty,
        reason: 'fixture must hold meetings for this test to cover them',
      );
    });

    test('fromJson handles missing table keys gracefully', () {
      final partial = GraphChangeset.fromJson({
        'drift_concepts': [
          {
            'id': 'c1',
            'name': 'Test',
            'description': 'Test',
            'source_document_id': 'doc1',
            'tags': '[]',
            'parent_concept_id': null,
            'embedding': null,
            'hlc': 'some-hlc',
            'is_deleted': 0,
          },
        ],
        // Other tables missing — should default to empty
      });

      expect(partial.concepts.length, 1);
      expect(partial.relationships, isEmpty);
      expect(partial.conceptSchedules, isEmpty);
      expect(partial.conceptMeetings, isEmpty);
      expect(partial.documents, isEmpty);
      expect(partial.topics, isEmpty);
      expect(partial.topicDocuments, isEmpty);
    });

    test('is_deleted handles both bool and int encoding', () {
      final withInt = GraphChangeset.fromJson({
        'drift_concepts': [
          {
            'id': 'c1',
            'name': 'Test',
            'description': 'Test',
            'source_document_id': 'doc1',
            'tags': '[]',
            'parent_concept_id': null,
            'embedding': null,
            'hlc': 'hlc1',
            'is_deleted': 1,
          },
        ],
      });
      expect(withInt.concepts.first.isDeleted, isTrue);

      final withBool = GraphChangeset.fromJson({
        'drift_concepts': [
          {
            'id': 'c2',
            'name': 'Test',
            'description': 'Test',
            'source_document_id': 'doc1',
            'tags': '[]',
            'parent_concept_id': null,
            'embedding': null,
            'hlc': 'hlc2',
            'is_deleted': true,
          },
        ],
      });
      expect(withBool.concepts.first.isDeleted, isTrue);
    });

    test('concept schedules travel under concept_schedules with SQL '
        'column names', () async {
      await repoA.saveConceptSchedule(
        testSchedule(
          conceptId: 'c1',
          difficulty: 4.2,
          stability: 12.5,
          fsrsState: FsrsState.relearning,
          lapses: 2,
          lastReview: DateTime.utc(2026, 2, 19),
          nextReview: DateTime.utc(2026, 2, 20),
          reviewCount: 3,
        ),
      );
      final json = (await repoA.getChangeset(modifiedAfter: '')).toJson();

      final row = json['concept_schedules']!.single;
      expect(row, {
        'concept_id': 'c1',
        'difficulty': 4.2,
        'stability': 12.5,
        'fsrs_state': 3,
        'lapses': 2,
        'last_review': '2026-02-19T00:00:00.000Z',
        'next_review': '2026-02-20T00:00:00.000Z',
        'review_count': 3,
        'hlc': row['hlc'],
        'is_deleted': 0,
      });
      expect(row['hlc'], isNotEmpty);
    });

    test('concept meetings travel under concept_meetings with SQL column '
        'names', () async {
      await repoA.addConceptMeetings([
        testMeeting(
          'c1',
          id: 'm1',
          metAt: DateTime.utc(2026, 2, 19),
          kind: ConceptMeetingKind.passageRead,
        ),
      ]);
      final json = (await repoA.getChangeset(modifiedAfter: '')).toJson();

      final row = json['concept_meetings']!.single;
      expect(row, {
        'id': 'm1',
        'concept_id': 'c1',
        'met_at': '2026-02-19T00:00:00.000Z',
        'kind': 'passageRead',
        'hlc': row['hlc'],
      });
      expect(row['hlc'], isNotEmpty);
    });

    test('rows from a peer in a state or way this version does not know '
        'are dropped', () {
      Map<String, Object?> schedule(String conceptId, int fsrsState) => {
        'concept_id': conceptId,
        'difficulty': 5.0,
        'stability': 3.0,
        'fsrs_state': fsrsState,
        'lapses': 0,
        'last_review': '2026-01-01T00:00:00.000Z',
        'next_review': '2026-01-02T00:00:00.000Z',
        'review_count': 1,
        'hlc': 'hlc-$conceptId',
        'is_deleted': 0,
      };
      Map<String, Object?> meeting(String id, String kind) => {
        'id': id,
        'concept_id': 'c1',
        'met_at': '2026-01-01T00:00:00.000Z',
        'kind': kind,
        'hlc': 'hlc-$id',
      };

      final changeset = GraphChangeset.fromJson({
        'concept_schedules': [schedule('known', 2), schedule('unknown', 7)],
        'concept_meetings': [
          meeting('known', 'storyTaught'),
          meeting('unknown', 'dreamt'),
        ],
      });

      expect(changeset.conceptSchedules.map((s) => s.conceptId), ['known']);
      expect(changeset.conceptMeetings.map((m) => m.id), ['known']);
    });

    test('evidence events travel under evidence_events with SQL column '
        'names', () async {
      final event = testEvidenceEvent();
      await repoA.addEvidenceEvent(event);
      final json = (await repoA.getChangeset(modifiedAfter: '')).toJson();

      final row = json['evidence_events']!.single;
      expect(row.keys, {
        'id',
        'walk_id',
        'position',
        'opening_kind',
        'opening_text',
        'rubric',
        'concept_id',
        'reply_text',
        'outcome_kind',
        'outcome_detail',
        'grader_version',
        'counts_as',
        'visible_text_digest',
        'concept_met_since_last_review',
        'occurred_at',
        'hlc',
      });
      expect(row['opening_kind'], 'apply');
      expect(row['outcome_kind'], 'graded');
      expect(row['counts_as'], 'conceptReview');
      expect(row['reply_text'], testReplyText);
      expect(row['concept_met_since_last_review'], 0);
      expect(row['hlc'], isNotEmpty);
    });

    test('an evidence event survives the wire to another device', () async {
      final events = [
        testEvidenceEvent(id: 'graded'),
        testEvidenceEvent(
          id: 'skipped',
          reply: '',
          outcome: const Unanswered(),
          countsAs: null,
          metSince: true,
        ),
      ];
      for (final e in events) {
        await repoA.addEvidenceEvent(e);
      }

      final wire =
          jsonDecode(
                jsonEncode(
                  (await repoA.getChangeset(modifiedAfter: '')).toJson(),
                ),
              )
              as Map<String, dynamic>;
      final written = await repoB.mergeChangeset(GraphChangeset.fromJson(wire));
      expect(written, 2);

      final onB = {for (final e in await repoB.loadEvidenceEvents()) e.id: e};
      final graded = onB['graded']!;
      expect(graded.reply.text, testReplyText);
      expect(graded.rubric, events.first.rubric);
      expect(graded.visibleTextDigest, events.first.visibleTextDigest);
      expect((graded.outcome as Graded).receipt.parroted, {0});
      expect(onB['skipped']!.outcome, isA<Unanswered>());
      expect(onB['skipped']!.countsAs, isNull);
      expect(onB['skipped']!.conceptMetSinceLastReview, isTrue);

      // Merging the same rows again writes nothing.
      expect(await repoB.mergeChangeset(GraphChangeset.fromJson(wire)), 0);
    });

    test('evidence rows this version cannot read are dropped', () async {
      await repoA.addEvidenceEvent(testEvidenceEvent());
      final row =
          (await repoA.getChangeset(
            modifiedAfter: '',
          )).toJson()['evidence_events']!.single;

      final changeset = GraphChangeset.fromJson({
        'evidence_events': [
          row,
          {...row, 'id': 'riddle', 'opening_kind': 'riddle'},
          {...row, 'id': 'no-receipt', 'outcome_detail': null},
          {...row, 'id': 'foreign-reply', 'reply_text': 'other words'},
          {...row, 'id': 'no-version', 'grader_version': '{}'},
          {...row, 'id': 'missing-column'}..remove('rubric'),
        ],
      });

      expect(changeset.evidenceEvents.map((e) => e.id), [row['id']]);
    });

    test('composite key handling for topic-documents', () async {
      // Save a topic with multiple documents
      await repoA.seedEmpty(
        KnowledgeGraph(
          topics: [
            Topic(
              id: 't1',
              name: 'Multi-doc',
              documentIds: const {'doc1', 'doc2', 'doc3'},
              createdAt: DateTime.utc(2026, 1, 1),
            ),
          ],
        ),
      );

      final changeset = await repoA.getChangeset(modifiedAfter: '');
      final json = changeset.toJson();
      final restored = GraphChangeset.fromJson(json);

      expect(restored.topicDocuments.length, 3);
      final topicIds = restored.topicDocuments.map((td) => td.topicId).toSet();
      expect(topicIds, {'t1'});
      final docIds = restored.topicDocuments.map((td) => td.documentId).toSet();
      expect(docIds, {'doc1', 'doc2', 'doc3'});
    });
  });

  // -------------------------------------------------------------------------
  // getLastModified
  // -------------------------------------------------------------------------

  group('getLastModified', () {
    test('returns empty string on empty DB', () async {
      final hlc = await repoA.getLastModified();
      expect(hlc, isEmpty);
    });

    test('returns the highest HLC across all tables', () async {
      await repoA.seedEmpty(fullGraph());
      final afterSave = await repoA.getLastModified();
      expect(afterSave, isNotEmpty);
      expect(afterSave, contains('device-A'));

      // Write a schedule — should produce a newer HLC
      final updated = testSchedule(conceptId: 'c1', difficulty: 6.0);
      await repoA.saveConceptSchedule(updated);

      final afterUpdate = await repoA.getLastModified();
      expect(afterUpdate.compareTo(afterSave), greaterThan(0));
    });
  });

  // -------------------------------------------------------------------------
  // Two-way sync scenario (integration)
  // -------------------------------------------------------------------------

  group('two-way sync', () {
    test(
      'both devices converge after bidirectional changeset exchange',
      () async {
        // Device A adds concepts c1, c2
        await repoA.seedEmpty(
          KnowledgeGraph(
            concepts: [
              Concept(
                id: 'c1',
                name: 'Docker',
                description: 'Container runtime',
                sourceDocumentId: 'doc1',
              ),
              Concept(
                id: 'c2',
                name: 'Kubernetes',
                description: 'Orchestration',
                sourceDocumentId: 'doc1',
              ),
            ],
          ),
        );

        // Device B adds concepts c3, c4 (independently)
        await repoB.seedEmpty(
          KnowledgeGraph(
            concepts: [
              Concept(
                id: 'c3',
                name: 'Terraform',
                description: 'IaC tool',
                sourceDocumentId: 'doc2',
              ),
              Concept(
                id: 'c4',
                name: 'Ansible',
                description: 'Configuration mgmt',
                sourceDocumentId: 'doc2',
              ),
            ],
          ),
        );

        // Exchange changesets
        final fromA = await repoA.getChangeset(modifiedAfter: '');
        final fromB = await repoB.getChangeset(modifiedAfter: '');

        await repoA.mergeChangeset(fromB);
        await repoB.mergeChangeset(fromA);

        // Both should have all 4 concepts
        final loadedA = await repoA.load();
        final loadedB = await repoB.load();

        expect(loadedA.concepts.length, 4);
        expect(loadedB.concepts.length, 4);

        final idsA = loadedA.concepts.map((c) => c.id).toSet();
        final idsB = loadedB.concepts.map((c) => c.id).toSet();
        expect(idsA, idsB);
        expect(idsA, {'c1', 'c2', 'c3', 'c4'});
      },
    );

    test(
      'an unrelated save on one device keeps a review made on the other',
      () async {
        GraphChangeset overTheWire(GraphChangeset changeset) =>
            GraphChangeset.fromJson(changeset.toJson());

        await repoA.seedEmpty(fullGraph());
        await repoB.mergeChangeset(
          overTheWire(await repoA.getChangeset(modifiedAfter: '')),
        );
        final sinceA = await repoA.getLastModified();
        final sinceB = await repoB.getLastModified();

        final onB = (await repoB.load()).scheduleOf('c1')!;
        final reviewed = onB.withReview(
          FsrsRating.easy,
          now: DateTime.utc(2026, 3, 1),
        );
        await repoB.saveConceptSchedule(reviewed);

        // A, before syncing, renames a topic. c1's schedule is unchanged on
        // A. The
        // delay puts A's clock strictly after B's review.
        await Future<void>.delayed(const Duration(milliseconds: 5));
        final onA = await repoA.load();
        await repoA.upsertTopic(
          onA.topics.single.copyWith(name: 'Containers 101'),
          previous: onA.topics.single,
        );

        final fromA = overTheWire(
          await repoA.getChangeset(modifiedAfter: sinceA),
        );
        final fromB = overTheWire(
          await repoB.getChangeset(modifiedAfter: sinceB),
        );
        await repoA.mergeChangeset(fromB);
        await repoB.mergeChangeset(fromA);

        for (final repo in [repoA, repoB]) {
          final graph = await repo.load();
          expect(graph.scheduleOf('c1'), reviewed);
          expect(graph.topics.single.name, 'Containers 101');
        }
      },
    );

    test(
      'a write built from a stale snapshot keeps rows merged since',
      () async {
        GraphChangeset overTheWire(GraphChangeset changeset) =>
            GraphChangeset.fromJson(changeset.toJson());

        await repoA.seedEmpty(fullGraph());
        await repoB.mergeChangeset(
          overTheWire(await repoA.getChangeset(modifiedAfter: '')),
        );
        final sinceB = await repoB.getLastModified();

        // A takes its snapshot, as a provider holds the graph in memory.
        final snapshotOnA = await repoA.load();

        // B ingests a second document and reviews its concept; A merges it
        // after taking the snapshot.
        final onB = await repoB.load();
        await repoB.applyExtraction(
          onB
              .withExtraction(
                ExtractionResult(
                  concepts: [
                    Concept(
                      id: 'c9',
                      name: 'Terraform',
                      description: 'IaC tool',
                      sourceDocumentId: 'doc2',
                    ),
                  ],
                  relationships: const [],
                ),
                documentId: 'doc2',
                documentTitle: 'Infrastructure',
                updatedAt: '2026-02-21T10:00:00.000Z',
              )
              .patch,
        );
        await repoB.saveConceptSchedule(testSchedule(conceptId: 'c9'));
        await repoA.mergeChangeset(
          overTheWire(await repoB.getChangeset(modifiedAfter: sinceB)),
        );

        // A now writes a re-extraction of doc1 computed from the stale
        // snapshot, which has never seen c9 or its schedule.
        await repoA.applyExtraction(
          snapshotOnA
              .withExtraction(
                keepOnlyC1(),
                documentId: 'doc1',
                documentTitle: 'Container Basics',
                updatedAt: '2026-02-22T10:00:00.000Z',
              )
              .patch,
        );

        final onA = await repoA.load();
        expect(onA.concepts.map((c) => c.id), contains('c9'));
        expect(onA.scheduleOf('c9'), isNotNull);
      },
    );
  });

  // -------------------------------------------------------------------------
  // 3-device convergence
  // -------------------------------------------------------------------------

  group('3-device convergence', () {
    late EngramDatabase dbC;
    late HlcManager hlcC;
    late DriftGraphRepository repoC;

    setUp(() {
      dbC = EngramDatabase.forTesting(NativeDatabase.memory());
      hlcC = HlcManager(nodeId: 'device-C');
      repoC = DriftGraphRepository(db: dbC, hlcManager: hlcC);
    });

    tearDown(() async {
      await dbC.close();
    });

    test(
      'A, B, C edit same concept — different merge orders — all converge',
      () async {
        // All three start with the same concept
        final base = KnowledgeGraph(
          concepts: [
            Concept(
              id: 'c1',
              name: 'Docker',
              description: 'Base',
              sourceDocumentId: 'doc1',
            ),
          ],
        );
        await repoA.seedEmpty(base);
        final seed = await repoA.getChangeset(modifiedAfter: '');
        await repoB.mergeChangeset(seed);
        await repoC.mergeChangeset(seed);

        // Each device edits c1 at staggered times (A first, C last = newest)
        await reExtractDoc1(repoA, onlyC1('Edit by A'));
        await reExtractDoc1(repoB, onlyC1('Edit by B'));
        await reExtractDoc1(repoC, onlyC1('Edit by C'));

        final fromA = await repoA.getChangeset(modifiedAfter: '');
        final fromB = await repoB.getChangeset(modifiedAfter: '');
        final fromC = await repoC.getChangeset(modifiedAfter: '');

        // Apply in different orders to each device
        await repoA.mergeChangeset(fromB);
        await repoA.mergeChangeset(fromC);

        await repoB.mergeChangeset(fromC);
        await repoB.mergeChangeset(fromA);

        await repoC.mergeChangeset(fromA);
        await repoC.mergeChangeset(fromB);

        // All should converge — C's edit wins (newest HLC)
        final loadA = await repoA.load();
        final loadB = await repoB.load();
        final loadC = await repoC.load();

        expect(loadA.concepts.first.description, 'Edit by C');
        expect(loadB.concepts.first.description, 'Edit by C');
        expect(loadC.concepts.first.description, 'Edit by C');
      },
    );
  });

  // -------------------------------------------------------------------------
  // Error paths
  // -------------------------------------------------------------------------

  group('error paths', () {
    test('mergeChangeset without HlcManager throws StateError', () async {
      final repoNoHlc = DriftGraphRepository(db: dbA);

      await repoA.seedEmpty(fullGraph());
      final changeset = await repoA.getChangeset(modifiedAfter: '');

      expect(
        () => repoNoHlc.mergeChangeset(changeset),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('HlcManager'),
          ),
        ),
      );
    });
  });

  // -------------------------------------------------------------------------
  // a device's own rows coming back
  // -------------------------------------------------------------------------

  group('own rows', () {
    test('restore a row this device no longer has', () async {
      await reExtractDoc1(repoA, onlyC1('Written on A'));
      final pushed = await repoA.getChangeset(modifiedAfter: '');

      // A's database is lost; the same node id starts again.
      final dbReset = EngramDatabase.forTesting(NativeDatabase.memory());
      final repoReset = DriftGraphRepository(db: dbReset, hlcManager: hlcA);
      expect(await repoReset.mergeChangeset(pushed), greaterThan(0));

      final c1 = (await repoReset.load()).concepts.single;
      expect(c1.description, 'Written on A');
      await dbReset.close();
    });

    test('lose to a newer local write of the same row', () async {
      await reExtractDoc1(repoA, onlyC1('First'));
      final older = await repoA.getChangeset(modifiedAfter: '');
      await reExtractDoc1(repoA, onlyC1('Second'));

      expect(await repoA.mergeChangeset(older), 0);
      expect((await repoA.load()).concepts.single.description, 'Second');
    });

    test('never move this device\'s clock backwards', () async {
      await reExtractDoc1(repoA, onlyC1('Written on A'));
      final pushed = await repoA.getChangeset(modifiedAfter: '');
      final freshClock = HlcManager(nodeId: hlcA.nodeId);
      final dbReset = EngramDatabase.forTesting(NativeDatabase.memory());
      final repoReset = DriftGraphRepository(
        db: dbReset,
        hlcManager: freshClock,
      );

      await repoReset.mergeChangeset(pushed);

      expect(
        freshClock.canonicalTime.toString().compareTo(pushed.maxHlc),
        greaterThanOrEqualTo(0),
      );
      await dbReset.close();
    });
  });

  // -------------------------------------------------------------------------
  // maxHlc
  // -------------------------------------------------------------------------

  group('maxHlc', () {
    test('returns empty string for empty changeset', () {
      const changeset = GraphChangeset();
      expect(changeset.maxHlc, isEmpty);
    });

    test('returns the highest HLC across all tables', () async {
      // Save graph with multiple entities — each gets the same HLC from save()
      await repoA.seedEmpty(fullGraph());
      final afterSave = await repoA.getLastModified();

      // Write a single schedule — stamps a newer HLC
      final updated = testSchedule(conceptId: 'c1', difficulty: 6.0);
      await repoA.saveConceptSchedule(updated);

      final changeset = await repoA.getChangeset(modifiedAfter: '');

      // maxHlc should equal the schedule's newer HLC
      final scheduleHlc =
          changeset.conceptSchedules.firstWhere((s) => s.conceptId == 'c1').hlc;
      expect(changeset.maxHlc, scheduleHlc);
      expect(changeset.maxHlc.compareTo(afterSave), greaterThan(0));
    });

    test('works with single-table changeset', () async {
      await repoA.seedEmpty(fullGraph());
      final afterSave = await repoA.getLastModified();

      // Write only a schedule
      final updated = testSchedule(conceptId: 'c1', difficulty: 7.0);
      await repoA.saveConceptSchedule(updated);

      // Get only the incremental changeset (just the schedule)
      final changeset = await repoA.getChangeset(modifiedAfter: afterSave);
      expect(changeset.conceptSchedules.length, 1);
      expect(changeset.concepts, isEmpty);
      expect(changeset.maxHlc, changeset.conceptSchedules.first.hlc);
    });
  });

  // -------------------------------------------------------------------------
  // Schema migration v2 → v3
  // -------------------------------------------------------------------------

  group('schema migration', () {
    test('fresh v3 DB has HLC indexes and sync metadata table', () async {
      // Fresh DB goes through onCreate → createAll, which creates
      // @TableIndex annotations. Verify all 6 HLC indexes exist.
      final result =
          await dbA
              .customSelect(
                "SELECT name FROM sqlite_master WHERE type='index' "
                "AND name LIKE 'idx_%_hlc'",
              )
              .get();

      final indexNames = result.map((r) => r.data['name'] as String).toSet();
      expect(
        indexNames,
        containsAll([
          'idx_drift_concepts_hlc',
          'idx_drift_relationships_hlc',
          'idx_concept_schedules_hlc',
          'idx_concept_meetings_hlc',
          'idx_drift_documents_hlc',
          'idx_drift_topics_hlc',
          'idx_drift_topic_documents_hlc',
        ]),
      );

      // Verify sync metadata table exists
      final tables =
          await dbA
              .customSelect(
                "SELECT name FROM sqlite_master WHERE type='table' "
                "AND name='drift_sync_metadata'",
              )
              .get();
      expect(tables.length, 1);
    });
  });
}
