import 'dart:async';

import 'package:drift/native.dart';
import 'package:engram/src/crdt/hlc_manager.dart';
import 'package:engram/src/engine/fsrs_engine.dart';
import 'package:engram/src/models/concept.dart';
import 'package:engram/src/models/concept_meeting.dart';
import 'package:engram/src/models/document_metadata.dart';
import 'package:engram/src/models/knowledge_graph.dart';
import 'package:engram/src/models/relationship.dart';
import 'package:engram/src/models/topic.dart';
import 'package:engram/src/storage/drift/drift_graph_repository.dart';
import 'package:engram/src/storage/drift/engram_database.dart';
import 'package:test/test.dart';

import '../../helpers/concept_schedule_helpers.dart';

void main() {
  late EngramDatabase db;
  late DriftGraphRepository repo;

  setUp(() {
    db = EngramDatabase.forTesting(NativeDatabase.memory());
    repo = DriftGraphRepository(db: db);
  });

  tearDown(() async {
    await db.close();
  });

  // ---------------------------------------------------------------------------
  // Test fixtures
  // ---------------------------------------------------------------------------

  /// Builds a realistic graph with all entity types populated.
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
      relationships: const [
        Relationship(
          id: 'r1',
          fromConceptId: 'c2',
          toConceptId: 'c1',
          label: 'depends on',
          description: 'K8s requires Docker or similar runtime',
          type: RelationshipType.prerequisite,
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
        testMeeting('c1'),
        testMeeting('c2', kind: ConceptMeetingKind.openingAnswered),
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

  /// A re-extraction of doc1 that keeps only c1 (renamed), so c2 and r1 are
  /// dropped.
  ExtractionResult keepOnlyC1() => ExtractionResult(
    concepts: [
      Concept(
        id: 'c1',
        name: 'Docker Updated',
        description: 'Updated description',
        sourceDocumentId: 'doc1',
      ),
    ],
    relationships: const [],
  );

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

  // ---------------------------------------------------------------------------
  // load
  // ---------------------------------------------------------------------------

  group('load', () {
    test('returns empty graph when DB is empty', () async {
      final graph = await repo.load();

      expect(graph.concepts, isEmpty);
      expect(graph.relationships, isEmpty);
      expect(graph.conceptSchedules, isEmpty);
      expect(graph.conceptMeetings, isEmpty);
      expect(graph.documentMetadata, isEmpty);
      expect(graph.topics, isEmpty);
    });
  });

  // ---------------------------------------------------------------------------
  // save + load round-trip
  // ---------------------------------------------------------------------------

  group('save + load', () {
    test('round-trips full KnowledgeGraph', () async {
      final original = fullGraph();

      await repo.seedEmpty(original);
      final loaded = await repo.load();

      expect(loaded.concepts.length, original.concepts.length);
      expect(loaded.relationships.length, original.relationships.length);
      expect(
        loaded.conceptSchedules,
        unorderedEquals(original.conceptSchedules),
      );
      expect(loaded.conceptMeetings, unorderedEquals(original.conceptMeetings));
      expect(loaded.documentMetadata.length, original.documentMetadata.length);
      expect(loaded.topics.length, original.topics.length);

      // Verify content
      final c1 = loaded.concepts.firstWhere((c) => c.id == 'c1');
      expect(c1.name, 'Docker');
      expect(c1.tags.toList(), ['devops', 'containers']);
      expect(c1.parentConceptId, isNull);

      final c2 = loaded.concepts.firstWhere((c) => c.id == 'c2');
      expect(c2.parentConceptId, 'c1');

      final r1 = loaded.relationships.first;
      expect(r1.type, RelationshipType.prerequisite);
      expect(r1.description, 'K8s requires Docker or similar runtime');

      final doc = loaded.documentMetadata.first;
      expect(doc.collectionId, 'col1');
      expect(doc.ingestedText, 'Docker is a container runtime...');

      final topic = loaded.topics.first;
      expect(topic.documentIds.length, 1);
      expect(topic.documentIds.contains('doc1'), isTrue);
      expect(topic.lastIngestedAt, DateTime.utc(2026, 2, 20));
    });

    test(
      'seedEmpty writes nothing into a store that already has rows',
      () async {
        expect(await repo.seedEmpty(fullGraph()), isTrue);

        final rust = KnowledgeGraph(
          concepts: [
            Concept(
              id: 'cx',
              name: 'Rust',
              description: 'Systems language',
              sourceDocumentId: 'docX',
            ),
          ],
        );
        expect(await repo.seedEmpty(rust), isFalse);

        final loaded = await repo.load();
        expect(loaded.concepts.map((c) => c.id), unorderedEquals(['c1', 'c2']));
      },
    );

    test(
      'seedEmpty counts a store holding only tombstones as not empty',
      () async {
        await repo.seedEmpty(fullGraph());
        await db.customStatement('UPDATE drift_concepts SET is_deleted = 1');
        await db.customStatement(
          'UPDATE drift_relationships SET is_deleted = 1',
        );
        await db.customStatement('UPDATE concept_schedules SET is_deleted = 1');
        await db.customStatement('DELETE FROM concept_meetings');
        await db.customStatement('UPDATE drift_documents SET is_deleted = 1');
        await db.customStatement('UPDATE drift_topics SET is_deleted = 1');
        await db.customStatement(
          'UPDATE drift_topic_documents SET is_deleted = 1',
        );
        expect((await repo.load()).concepts, isEmpty);

        expect(await repo.seedEmpty(fullGraph()), isFalse);
        expect((await repo.load()).concepts, isEmpty);
      },
    );

    test('seeds an empty graph into an empty store', () async {
      expect(await repo.seedEmpty(KnowledgeGraph()), isTrue);

      final loaded = await repo.load();
      expect(loaded.concepts, isEmpty);
      expect(loaded.relationships, isEmpty);
      expect(loaded.conceptSchedules, isEmpty);
      expect(loaded.conceptMeetings, isEmpty);
      expect(loaded.documentMetadata, isEmpty);
      expect(loaded.topics, isEmpty);
    });

    test('normalizes topic documentIds into join table', () async {
      final graph = KnowledgeGraph(
        topics: [
          Topic(
            id: 't1',
            name: 'Multi-doc topic',
            documentIds: const {'doc1', 'doc2', 'doc3'},
            createdAt: DateTime.utc(2026, 1, 1),
          ),
        ],
      );

      await repo.seedEmpty(graph);
      final loaded = await repo.load();

      final topic = loaded.topics.first;
      expect(topic.documentIds.length, 3);
      expect(topic.documentIds, containsAll(['doc1', 'doc2', 'doc3']));
    });
  });

  // ---------------------------------------------------------------------------
  // saveConceptSchedule
  // ---------------------------------------------------------------------------

  group('saveConceptSchedule', () {
    test('replaces one schedule, others unchanged', () async {
      final graph = fullGraph();
      await repo.seedEmpty(graph);

      final updated = testSchedule(
        conceptId: 'c1',
        difficulty: 6.0,
        stability: 20.0,
        fsrsState: FsrsState.review,
        lapses: 2,
        reviewCount: 8,
        nextReview: DateTime.utc(2026, 3, 15),
        lastReview: DateTime.utc(2026, 2, 24),
      );

      await repo.saveConceptSchedule(updated);
      final loaded = await repo.load();

      expect(loaded.scheduleOf('c1'), updated);
      expect(loaded.scheduleOf('c2'), graph.scheduleOf('c2'));
      expect(loaded.conceptSchedules.length, 2);
      expect(loaded.concepts.length, 2);
      expect(loaded.relationships.length, 1);
    });

    test('inserts a schedule for a concept that had none', () async {
      await repo.seedEmpty(KnowledgeGraph());

      final first = testSchedule(conceptId: 'c9');
      await repo.saveConceptSchedule(first);

      expect((await repo.load()).conceptSchedules, [first]);
    });
  });

  // ---------------------------------------------------------------------------
  // addConceptMeetings
  // ---------------------------------------------------------------------------

  group('addConceptMeetings', () {
    test('adds meetings beside the ones already stored', () async {
      final graph = fullGraph();
      await repo.seedEmpty(graph);

      final added = [
        testMeeting('c1', id: 'm-again', kind: ConceptMeetingKind.passageRead),
        testMeeting('c3', id: 'm-new'),
      ];
      await repo.addConceptMeetings(added);

      final loaded = await repo.load();
      expect(
        loaded.conceptMeetings,
        unorderedEquals([...graph.conceptMeetings, ...added]),
      );
      expect(loaded.metConceptIds, {'c1', 'c2', 'c3'});
    });

    test('adding no meetings writes nothing', () async {
      await repo.addConceptMeetings(const []);

      expect(await db.select(db.conceptMeetings).get(), isEmpty);
    });
  });

  // ---------------------------------------------------------------------------
  // saveSplitData
  // ---------------------------------------------------------------------------

  group('saveSplitData', () {
    test('is additive — originals and new coexist', () async {
      final graph = fullGraph();
      await repo.seedEmpty(graph);

      // Split c1 into sub-concepts
      final newConcepts = [
        Concept(
          id: 'c1-sub1',
          name: 'Docker Images',
          description: 'Immutable app snapshots',
          sourceDocumentId: 'doc1',
          parentConceptId: 'c1',
        ),
        Concept(
          id: 'c1-sub2',
          name: 'Docker Containers',
          description: 'Running image instances',
          sourceDocumentId: 'doc1',
          parentConceptId: 'c1',
        ),
      ];

      const newRelationships = [
        Relationship(
          id: 'r-split1',
          fromConceptId: 'c1-sub1',
          toConceptId: 'c1',
          label: 'is part of',
          type: RelationshipType.composition,
        ),
        Relationship(
          id: 'r-split2',
          fromConceptId: 'c1-sub2',
          toConceptId: 'c1',
          label: 'is part of',
          type: RelationshipType.composition,
        ),
      ];

      await repo.saveSplitData(
        concepts: newConcepts,
        relationships: newRelationships,
      );

      final loaded = await repo.load();

      // Original + new
      expect(loaded.concepts.length, 4); // c1, c2, c1-sub1, c1-sub2
      expect(loaded.relationships.length, 3); // r1, r-split1, r-split2
      expect(loaded.conceptSchedules.length, 2); // unchanged by a split

      // Original concept still exists
      expect(loaded.concepts.any((c) => c.id == 'c1'), isTrue);

      // New sub-concepts have correct parentConceptId
      final sub1 = loaded.concepts.firstWhere((c) => c.id == 'c1-sub1');
      expect(sub1.parentConceptId, 'c1');
    });
  });

  // ---------------------------------------------------------------------------
  // watch
  // ---------------------------------------------------------------------------

  group('watch', () {
    test('emits initial state then reacts to changes', () async {
      await repo.seedEmpty(fullGraph());

      final emissions = <KnowledgeGraph>[];
      final completer = Completer<void>();
      var count = 0;

      final subscription = repo.watch().listen((graph) {
        emissions.add(graph);
        count++;
        // Expect 2 emissions: initial + after save
        if (count >= 2) completer.complete();
      });

      // Wait for initial emission
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(emissions.length, 1);
      expect(emissions.first.concepts.length, 2);

      // Trigger a change
      await reExtractDoc1(repo, keepOnlyC1());

      // Wait for the second emission
      await completer.future.timeout(const Duration(seconds: 5));

      expect(emissions.length, greaterThanOrEqualTo(2));
      final last = emissions.last;
      expect(last.concepts.length, 1);
      expect(last.concepts.first.id, 'c1');

      await subscription.cancel();
    });

    /// The graph [watch] emits after [write], once the initial emission is in.
    Future<KnowledgeGraph> emissionAfter(Future<void> Function() write) async {
      await repo.seedEmpty(fullGraph());
      final emissions = <KnowledgeGraph>[];
      final second = Completer<KnowledgeGraph>();
      final subscription = repo.watch().listen((graph) {
        emissions.add(graph);
        if (emissions.length == 2) second.complete(graph);
      });

      // Let the initial emission land and the table listener start.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(emissions, hasLength(1));

      await write();
      final graph = await second.future.timeout(const Duration(seconds: 5));
      await subscription.cancel();
      return graph;
    }

    test('emits when a schedule is saved', () async {
      final updated = masteredSchedule(conceptId: 'c2');

      final graph = await emissionAfter(
        () => repo.saveConceptSchedule(updated),
      );

      expect(graph.scheduleOf('c2'), updated);
    });

    test('emits when meetings are added', () async {
      final graph = await emissionAfter(
        () => repo.addConceptMeetings([testMeeting('c3', id: 'm3')]),
      );

      expect(graph.metConceptIds, contains('c3'));
    });
  });

  // ---------------------------------------------------------------------------
  // FSRS state
  // ---------------------------------------------------------------------------

  group('FSRS state', () {
    test('full FSRS state survives round-trip', () async {
      final mastered = masteredSchedule(conceptId: 'c1', reviewCount: 12);

      final graph = KnowledgeGraph(
        concepts: [
          Concept(
            id: 'c1',
            name: 'Test',
            description: 'Test',
            sourceDocumentId: 'doc1',
          ),
        ],
        conceptSchedules: [mastered],
      );

      await repo.seedEmpty(graph);
      final loaded = await repo.load();

      final schedule = loaded.conceptSchedules.single;
      expect(schedule, mastered);
      expect(schedule.isMasteredForUnlock, isTrue);
      expect(schedule.fsrsState, FsrsState.review);
      expect(schedule.reviewCount, 12);
    });
  });

  // ---------------------------------------------------------------------------
  // Topic document aggregation
  // ---------------------------------------------------------------------------

  group('topic document aggregation', () {
    test('multiple topics with shared documents aggregate correctly', () async {
      final graph = KnowledgeGraph(
        documentMetadata: [
          DocumentMetadata(
            documentId: 'doc1',
            title: 'Doc 1',
            updatedAt: '2026-01-01',
            ingestedAt: DateTime.utc(2026, 1, 1),
          ),
          DocumentMetadata(
            documentId: 'doc2',
            title: 'Doc 2',
            updatedAt: '2026-01-02',
            ingestedAt: DateTime.utc(2026, 1, 2),
          ),
          DocumentMetadata(
            documentId: 'doc3',
            title: 'Doc 3',
            updatedAt: '2026-01-03',
            ingestedAt: DateTime.utc(2026, 1, 3),
          ),
        ],
        topics: [
          Topic(
            id: 't1',
            name: 'Topic A',
            documentIds: const {'doc1', 'doc2'},
            createdAt: DateTime.utc(2026, 1, 1),
          ),
          Topic(
            id: 't2',
            name: 'Topic B',
            documentIds: const {'doc2', 'doc3'},
            createdAt: DateTime.utc(2026, 1, 1),
          ),
        ],
      );

      await repo.seedEmpty(graph);
      final loaded = await repo.load();

      final topicA = loaded.topics.firstWhere((t) => t.id == 't1');
      final topicB = loaded.topics.firstWhere((t) => t.id == 't2');

      // Each topic gets its own document set
      expect(topicA.documentIds, containsAll(['doc1', 'doc2']));
      expect(topicA.documentIds.length, 2);

      expect(topicB.documentIds, containsAll(['doc2', 'doc3']));
      expect(topicB.documentIds.length, 2);

      // doc2 is shared but each topic independently tracks it
      expect(topicA.documentIds.contains('doc2'), isTrue);
      expect(topicB.documentIds.contains('doc2'), isTrue);
    });
  });

  // ---------------------------------------------------------------------------
  // applyExtraction / upsertTopics — explicit writes
  // ---------------------------------------------------------------------------

  group('explicit writes', () {
    test('a concept the extraction drops is tombstoned, not deleted', () async {
      await repo.seedEmpty(fullGraph()); // c1, c2

      await reExtractDoc1(repo, keepOnlyC1());

      // load() should return only c1
      final loaded = await repo.load();
      expect(loaded.concepts.length, 1);
      expect(loaded.concepts.first.id, 'c1');
      expect(loaded.concepts.first.name, 'Docker Updated');

      // Raw DB should have c2 as tombstoned
      final rawConcepts = await db.select(db.driftConcepts).get();
      expect(rawConcepts.length, 2);
      final tombstoned = rawConcepts.firstWhere((c) => c.id == 'c2');
      expect(tombstoned.isDeleted, isTrue);
      final alive = rawConcepts.firstWhere((c) => c.id == 'c1');
      expect(alive.isDeleted, isFalse);
    });

    test('an extraction that drops everything tombstones its rows and keeps '
        'the document', () async {
      await repo.seedEmpty(fullGraph());

      await reExtractDoc1(
        repo,
        const ExtractionResult(concepts: [], relationships: []),
      );

      final loaded = await repo.load();
      expect(loaded.concepts, isEmpty);
      expect(loaded.relationships, isEmpty);
      expect(loaded.documentMetadata.single.documentId, 'doc1');
      expect(loaded.topics.single.documentIds, {'doc1'});

      final rawConcepts = await db.select(db.driftConcepts).get();
      expect(rawConcepts.length, 2);
      expect(rawConcepts.every((c) => c.isDeleted), isTrue);
      final rawRels = await db.select(db.driftRelationships).get();
      expect(rawRels.single.isDeleted, isTrue);
    });

    test('rows a write does not name keep their clock', () async {
      final hlcRepo = DriftGraphRepository(
        db: db,
        hlcManager: HlcManager(nodeId: 'test-device-001'),
      );
      final graph = fullGraph();
      await hlcRepo.seedEmpty(
        KnowledgeGraph(
          concepts: [
            ...graph.concepts,
            Concept(
              id: 'c3',
              name: 'Terraform',
              description: 'IaC tool',
              sourceDocumentId: 'doc2',
            ),
          ],
          relationships: graph.relationships.toList(),
          conceptSchedules: [
            ...graph.conceptSchedules,
            testSchedule(conceptId: 'c3'),
          ],
          conceptMeetings: graph.conceptMeetings.toList(),
          documentMetadata: graph.documentMetadata.toList(),
          topics: graph.topics.toList(),
        ),
      );
      Future<Map<String, String>> clocks() async => {
        for (final c in await db.select(db.driftConcepts).get()) c.id: c.hlc,
        for (final row in await db.select(db.conceptSchedules).get())
          'schedule|${row.conceptId}': row.hlc,
        for (final m in await db.select(db.conceptMeetings).get()) m.id: m.hlc,
        for (final t in await db.select(db.driftTopics).get()) t.id: t.hlc,
        for (final td in await db.select(db.driftTopicDocuments).get())
          '${td.topicId}|${td.documentId}': td.hlc,
      };
      final before = await clocks();

      await reExtractDoc1(hlcRepo, keepOnlyC1());
      await hlcRepo.setDocumentCollection(
        'doc1',
        collectionId: 'col2',
        collectionName: 'Ops',
      );

      final after = await clocks();
      for (final untouched in [
        'c3',
        'schedule|c1',
        'schedule|c2',
        'schedule|c3',
        'meeting-c1',
        'meeting-c2',
        't1',
        't1|doc1',
      ]) {
        expect(after[untouched], before[untouched], reason: untouched);
      }
      for (final touched in ['c1', 'c2']) {
        expect(after[touched], isNot(before[touched]), reason: touched);
      }
    });

    test('column writes leave the rest of the row as storage has it', () async {
      await repo.seedEmpty(fullGraph());

      // Another device's newer title, text and topic name are already merged.
      await db.customStatement(
        "UPDATE drift_documents SET title = 'Containers, revised', "
        "ingested_text = 'revised text' WHERE document_id = 'doc1'",
      );
      await db.customStatement(
        "UPDATE drift_topics SET name = 'Renamed elsewhere' WHERE id = 't1'",
      );

      await repo.setDocumentCollection(
        'doc1',
        collectionId: 'col2',
        collectionName: 'Ops',
      );
      await repo.markTopicIngested('t1', DateTime.utc(2026, 3, 1));

      final loaded = await repo.load();
      final doc = loaded.documentMetadata.single;
      expect(doc.collectionId, 'col2');
      expect(doc.collectionName, 'Ops');
      expect(doc.title, 'Containers, revised');
      expect(doc.ingestedText, 'revised text');
      final topic = loaded.topics.single;
      expect(topic.lastIngestedAt, DateTime.utc(2026, 3, 1));
      expect(topic.name, 'Renamed elsewhere');
      expect(topic.documentIds, {'doc1'});
    });

    test('re-extracting a tombstoned concept resurrects it', () async {
      await repo.seedEmpty(fullGraph());

      // Tombstone c1 via raw SQL (simulating a merge from another device)
      await db.customStatement(
        "UPDATE drift_concepts SET is_deleted = 1 WHERE id = 'c1'",
      );

      // Verify c1 is hidden
      var loaded = await repo.load();
      expect(loaded.concepts.any((c) => c.id == 'c1'), isFalse);

      await reExtractDoc1(repo, keepOnlyC1());
      loaded = await repo.load();
      expect(loaded.concepts.any((c) => c.id == 'c1'), isTrue);

      // Raw DB should show isDeleted = false
      final rawRow = (await db.select(db.driftConcepts).get()).firstWhere(
        (c) => c.id == 'c1',
      );
      expect(rawRow.isDeleted, isFalse);
    });

    test(
      'an existing tombstone keeps its clock through a re-extraction',
      () async {
        await repo.seedEmpty(fullGraph());

        // Tombstone c2 via raw SQL (simulating a CRDT merge from another device)
        await db.customStatement(
          "UPDATE drift_concepts SET is_deleted = 1, "
          "hlc = 'old-tombstone-hlc' WHERE id = 'c2'",
        );

        await reExtractDoc1(repo, keepOnlyC1());

        final rawConcepts = await db.select(db.driftConcepts).get();
        final c2 = rawConcepts.firstWhere((c) => c.id == 'c2');
        expect(c2.isDeleted, isTrue);
        expect(c2.hlc, 'old-tombstone-hlc');
      },
    );

    test(
      'upsertTopic writes only the links that differ from its previous copy',
      () async {
        final hlcRepo = DriftGraphRepository(
          db: db,
          hlcManager: HlcManager(nodeId: 'test-device-001'),
        );
        final topicA = Topic(
          id: 't1',
          name: 'Topic A',
          documentIds: const {'doc1', 'doc2', 'doc3'},
          createdAt: DateTime.utc(2026, 1, 1),
        );
        await hlcRepo.seedEmpty(
          KnowledgeGraph(
            topics: [
              topicA,
              Topic(
                id: 't2',
                name: 'Topic B',
                documentIds: const {'doc2'},
                createdAt: DateTime.utc(2026, 1, 1),
              ),
            ],
          ),
        );
        final doc1Pair =
            (await db.select(db.driftTopicDocuments).get())
                .firstWhere((r) => r.documentId == 'doc1')
                .hlc;

        // Another device, since this caller took its copy of t1, renamed it,
        // added doc4 to it and removed doc3 from it.
        await db.customStatement(
          "UPDATE drift_topics SET name = 'Renamed elsewhere' WHERE id = 't1'",
        );
        await db.customStatement(
          "INSERT INTO drift_topic_documents (topic_id, document_id, hlc) "
          "VALUES ('t1', 'doc4', 'peer-hlc')",
        );
        await db.customStatement(
          "UPDATE drift_topic_documents SET is_deleted = 1, hlc = 'peer-hlc' "
          "WHERE topic_id = 't1' AND document_id = 'doc3'",
        );

        // The caller removes doc2 from its (stale) copy, which still has doc3.
        await hlcRepo.upsertTopic(
          topicA.withDocumentIds(const {'doc1', 'doc3'}),
          previous: topicA,
        );

        final loaded = await hlcRepo.load();
        final t1 = loaded.topics.firstWhere((t) => t.id == 't1');
        expect(t1.documentIds, {'doc1', 'doc4'});
        // The caller changed only links, so the rename stands.
        expect(t1.name, 'Renamed elsewhere');
        expect(loaded.topics.firstWhere((t) => t.id == 't2').documentIds, {
          'doc2',
        });

        final rawPairs = await db.select(db.driftTopicDocuments).get();
        expect(
          rawPairs
              .where((r) => r.isDeleted)
              .map((r) => '${r.topicId}|${r.documentId}')
              .toSet(),
          {'t1|doc2', 't1|doc3'},
        );
        expect(
          rawPairs
              .firstWhere((r) => r.topicId == 't1' && r.documentId == 'doc3')
              .hlc,
          'peer-hlc',
        );
        expect(
          rawPairs
              .firstWhere((r) => r.topicId == 't1' && r.documentId == 'doc1')
              .hlc,
          doc1Pair,
        );
      },
    );

    test('HLC is stamped on rows an extraction drops', () async {
      final hlcManager = HlcManager(nodeId: 'test-device-001');
      final hlcRepo = DriftGraphRepository(db: db, hlcManager: hlcManager);

      await hlcRepo.seedEmpty(fullGraph()); // c1, c2

      await reExtractDoc1(hlcRepo, keepOnlyC1());

      // Tombstoned c2 should have an HLC from the re-extraction
      final rawConcepts = await db.select(db.driftConcepts).get();
      final c2 = rawConcepts.firstWhere((c) => c.id == 'c2');
      expect(c2.isDeleted, isTrue);
      expect(c2.hlc, isNotEmpty);
      expect(c2.hlc, contains('test-device-001'));

      // c1 should also have an HLC (from the upsert)
      final c1 = rawConcepts.firstWhere((c) => c.id == 'c1');
      expect(c1.hlc, isNotEmpty);
    });
  });

  // ---------------------------------------------------------------------------
  // HLC stamping (#41)
  // ---------------------------------------------------------------------------

  group('HLC stamping', () {
    late HlcManager hlcManager;
    late DriftGraphRepository hlcRepo;

    setUp(() {
      hlcManager = HlcManager(nodeId: 'test-device-001');
      hlcRepo = DriftGraphRepository(db: db, hlcManager: hlcManager);
    });

    test('save stamps all rows with HLC timestamps', () async {
      final graph = KnowledgeGraph(
        concepts: [
          Concept(
            id: 'c1',
            name: 'Test',
            description: 'Test',
            sourceDocumentId: 'doc1',
          ),
        ],
        conceptSchedules: [testSchedule(conceptId: 'c1')],
        conceptMeetings: [testMeeting('c1')],
      );

      await hlcRepo.seedEmpty(graph);

      // Read raw rows to verify HLC was stamped
      final concepts = await db.select(db.driftConcepts).get();
      expect(concepts.first.hlc, isNotEmpty);
      expect(concepts.first.hlc, contains('test-device-001'));

      final schedule = await db.select(db.conceptSchedules).getSingle();
      expect(schedule.hlc, contains('test-device-001'));

      final meeting = await db.select(db.conceptMeetings).getSingle();
      expect(meeting.hlc, contains('test-device-001'));
    });

    test('saveConceptSchedule stamps the updated row with HLC', () async {
      await hlcRepo.seedEmpty(
        KnowledgeGraph(conceptSchedules: [testSchedule(conceptId: 'c1')]),
      );
      final hlcAfterSeed =
          (await db.select(db.conceptSchedules).getSingle()).hlc;

      await hlcRepo.saveConceptSchedule(
        testSchedule(conceptId: 'c1', difficulty: 6.0),
      );

      final hlcAfterUpdate =
          (await db.select(db.conceptSchedules).getSingle()).hlc;
      expect(hlcAfterUpdate.compareTo(hlcAfterSeed), greaterThan(0));
      expect(hlcAfterUpdate, contains('test-device-001'));
    });

    test('addConceptMeetings stamps the new rows with HLC', () async {
      await hlcRepo.addConceptMeetings(testMeetings(['c1', 'c2']));

      final rows = await db.select(db.conceptMeetings).get();
      expect(rows, hasLength(2));
      for (final row in rows) {
        expect(row.hlc, contains('test-device-001'));
      }
    });

    test('saveSplitData stamps new rows with HLC', () async {
      final graph = KnowledgeGraph(
        concepts: [
          Concept(
            id: 'c1',
            name: 'Parent',
            description: 'Parent concept',
            sourceDocumentId: 'doc1',
          ),
        ],
      );
      await hlcRepo.seedEmpty(graph);

      await hlcRepo.saveSplitData(
        concepts: [
          Concept(
            id: 'c1-sub',
            name: 'Child',
            description: 'Child concept',
            sourceDocumentId: 'doc1',
            parentConceptId: 'c1',
          ),
        ],
        relationships: [],
      );

      final concepts = await db.select(db.driftConcepts).get();
      final child = concepts.firstWhere((c) => c.id == 'c1-sub');
      expect(child.hlc, isNotEmpty);
      expect(child.hlc, contains('test-device-001'));
    });

    test('without HlcManager, hlc defaults to empty string', () async {
      // repo (without HlcManager) is the default from outer setUp
      final graph = KnowledgeGraph(
        concepts: [
          Concept(
            id: 'c1',
            name: 'Test',
            description: 'Test',
            sourceDocumentId: 'doc1',
          ),
        ],
      );
      await repo.seedEmpty(graph);

      final concepts = await db.select(db.driftConcepts).get();
      expect(concepts.first.hlc, isEmpty);
    });
  });

  // ---------------------------------------------------------------------------
  // isDeleted tombstone filtering (#41)
  // ---------------------------------------------------------------------------

  group('isDeleted filtering', () {
    test('load excludes rows with isDeleted = true', () async {
      // Insert a concept normally
      await repo.seedEmpty(
        KnowledgeGraph(
          concepts: [
            Concept(
              id: 'c1',
              name: 'Visible',
              description: 'Should appear',
              sourceDocumentId: 'doc1',
            ),
          ],
        ),
      );

      // Tombstone it via raw SQL (simulating a CRDT merge)
      await db.customStatement(
        "UPDATE drift_concepts SET is_deleted = 1 WHERE id = 'c1'",
      );

      final loaded = await repo.load();
      expect(
        loaded.concepts,
        isEmpty,
        reason: 'Tombstoned concept should not appear in load()',
      );
    });

    test('tombstoned rows still exist in raw DB', () async {
      await repo.seedEmpty(
        KnowledgeGraph(
          concepts: [
            Concept(
              id: 'c1',
              name: 'Tombstoned',
              description: 'Hidden but present',
              sourceDocumentId: 'doc1',
            ),
          ],
        ),
      );

      await db.customStatement(
        "UPDATE drift_concepts SET is_deleted = 1 WHERE id = 'c1'",
      );

      // load() should exclude it
      final loaded = await repo.load();
      expect(loaded.concepts, isEmpty);

      // But raw query should find it
      final rawRows = await db.select(db.driftConcepts).get();
      expect(rawRows.length, 1);
      expect(rawRows.first.isDeleted, isTrue);
    });

    test('isDeleted filtering works across all entity types', () async {
      await repo.seedEmpty(
        KnowledgeGraph(
          concepts: [
            Concept(
              id: 'c1',
              name: 'C',
              description: 'C',
              sourceDocumentId: 'doc1',
            ),
          ],
          relationships: const [
            Relationship(
              id: 'r1',
              fromConceptId: 'c1',
              toConceptId: 'c1',
              label: 'self',
            ),
          ],
          conceptSchedules: [testSchedule(conceptId: 'c1')],
          documentMetadata: [
            DocumentMetadata(
              documentId: 'doc1',
              title: 'Doc',
              updatedAt: '2026-01-01',
              ingestedAt: DateTime.utc(2026, 1, 1),
            ),
          ],
        ),
      );

      // Tombstone all rows
      for (final table in [
        'drift_concepts',
        'drift_relationships',
        'concept_schedules',
        'drift_documents',
      ]) {
        await db.customStatement('UPDATE $table SET is_deleted = 1');
      }

      final loaded = await repo.load();
      expect(loaded.concepts, isEmpty);
      expect(loaded.relationships, isEmpty);
      expect(loaded.conceptSchedules, isEmpty);
      expect(loaded.documentMetadata, isEmpty);
    });
  });

  // ---------------------------------------------------------------------------
  // Sync of schedules and meetings
  // ---------------------------------------------------------------------------

  group('schedule and meeting sync', () {
    late HlcManager localClock;
    late DriftGraphRepository local;
    late EngramDatabase peerDb;
    late DriftGraphRepository peer;

    setUp(() {
      localClock = HlcManager(nodeId: 'local-device');
      local = DriftGraphRepository(db: db, hlcManager: localClock);
      peerDb = EngramDatabase.forTesting(NativeDatabase.memory());
      peer = DriftGraphRepository(
        db: peerDb,
        hlcManager: HlcManager(nodeId: 'peer-device'),
      );
    });

    tearDown(() async {
      await peerDb.close();
    });

    test(
      'getChangeset includes schedules and meetings after a clock',
      () async {
        await local.saveConceptSchedule(testSchedule(conceptId: 'c1'));
        await local.addConceptMeetings([testMeeting('c1', id: 'm1')]);
        final mark = await local.getLastModified();

        await local.saveConceptSchedule(testSchedule(conceptId: 'c2'));
        await local.addConceptMeetings([testMeeting('c2', id: 'm2')]);

        final everything = await local.getChangeset(modifiedAfter: '');
        expect(everything.conceptSchedules.map((s) => s.conceptId), {
          'c1',
          'c2',
        });
        expect(everything.conceptMeetings.map((m) => m.id), {'m1', 'm2'});

        final since = await local.getChangeset(modifiedAfter: mark);
        expect(since.conceptSchedules.map((s) => s.conceptId), ['c2']);
        expect(since.conceptMeetings.map((m) => m.id), ['m2']);
      },
    );

    test('getChangeset carries a tombstoned schedule', () async {
      await local.saveConceptSchedule(testSchedule(conceptId: 'c1'));
      await db.customStatement('UPDATE concept_schedules SET is_deleted = 1');

      final changeset = await local.getChangeset(modifiedAfter: '');

      expect(changeset.conceptSchedules.single.isDeleted, isTrue);
    });

    test('mergeChangeset takes the schedule with the newer clock', () async {
      await local.saveConceptSchedule(testSchedule(conceptId: 'c1'));
      final newer = masteredSchedule(conceptId: 'c1');
      await peer.saveConceptSchedule(newer);
      final fromPeer = await peer.getChangeset(modifiedAfter: '');

      expect(await local.mergeChangeset(fromPeer), 1);
      expect((await local.load()).scheduleOf('c1'), newer);

      // A later local review beats the same peer row arriving again.
      final latest = testSchedule(conceptId: 'c1', reviewCount: 9);
      await local.saveConceptSchedule(latest);
      expect(await local.mergeChangeset(fromPeer), 0);
      expect((await local.load()).scheduleOf('c1'), latest);
    });

    test('mergeChangeset keeps the incoming schedule clock', () async {
      await peer.saveConceptSchedule(testSchedule(conceptId: 'c1'));
      final fromPeer = await peer.getChangeset(modifiedAfter: '');

      await local.mergeChangeset(fromPeer);

      expect(
        (await db.select(db.conceptSchedules).getSingle()).hlc,
        fromPeer.conceptSchedules.single.hlc,
      );
    });

    test('mergeChangeset adds meetings beside local ones', () async {
      await local.addConceptMeetings([testMeeting('c1', id: 'm-local')]);
      await peer.addConceptMeetings([
        testMeeting('c2', id: 'm-peer', kind: ConceptMeetingKind.passageRead),
      ]);
      final fromPeer = await peer.getChangeset(modifiedAfter: '');

      expect(await local.mergeChangeset(fromPeer), 1);
      expect(await local.mergeChangeset(fromPeer), 0);

      final loaded = await local.load();
      expect(loaded.conceptMeetings.map((m) => m.id), {'m-local', 'm-peer'});
      expect(loaded.metConceptIds, {'c1', 'c2'});
    });

    test('getLastModified includes schedule and meeting clocks', () async {
      expect(await local.getLastModified(), isEmpty);

      await local.saveConceptSchedule(testSchedule(conceptId: 'c1'));
      expect(
        await local.getLastModified(),
        (await db.select(db.conceptSchedules).getSingle()).hlc,
      );

      await local.addConceptMeetings([testMeeting('c1')]);
      expect(
        await local.getLastModified(),
        (await db.select(db.conceptMeetings).getSingle()).hlc,
      );
    });
  });
}
