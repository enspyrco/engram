import 'package:drift/native.dart';
import 'package:engram/src/engine/fsrs_engine.dart';
import 'package:engram/src/models/concept.dart';
import 'package:engram/src/models/concept_meeting.dart';
import 'package:engram/src/models/concept_schedule.dart';
import 'package:engram/src/models/document_metadata.dart';
import 'package:engram/src/models/knowledge_graph.dart';
import 'package:engram/src/models/relationship.dart';
import 'package:engram/src/models/topic.dart';
import 'package:engram/src/providers/clock_provider.dart';
import 'package:engram/src/providers/graph_store_provider.dart';
import 'package:engram/src/providers/knowledge_graph_provider.dart';
import 'package:engram/src/storage/drift/drift_graph_repository.dart';
import 'package:engram/src/storage/drift/engram_database.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:test/test.dart';

import '../helpers/concept_schedule_helpers.dart';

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

  Future<ProviderContainer> createContainer({KnowledgeGraph? initial}) async {
    if (initial != null) {
      await repo.seedEmpty(initial);
    }

    final container = ProviderContainer(
      overrides: [
        graphRepositoryProvider.overrideWithValue(repo),
        clockProvider.overrideWithValue(() => DateTime.utc(2026, 3, 1)),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  group('KnowledgeGraphNotifier', () {
    test('build loads empty graph when no file exists', () async {
      final container = await createContainer();
      final graph = await container.read(knowledgeGraphProvider.future);
      expect(graph.concepts, isEmpty);
      expect(graph.conceptSchedules, isEmpty);
      expect(graph.conceptMeetings, isEmpty);
    });

    test('build loads existing graph from disk', () async {
      final graph = KnowledgeGraph(
        concepts: [
          Concept(
            id: 'c1',
            name: 'Concept 1',
            description: 'Desc',
            sourceDocumentId: 'doc1',
          ),
        ],
      );
      final container = await createContainer(initial: graph);
      final loaded = await container.read(knowledgeGraphProvider.future);
      expect(loaded.concepts, hasLength(1));
      expect(loaded.concepts.first.id, 'c1');
    });

    test('updateConceptSchedule persists changes', () async {
      final schedule = testSchedule(conceptId: 'c1');
      final container = await createContainer(
        initial: KnowledgeGraph(conceptSchedules: [schedule]),
      );
      await container.read(knowledgeGraphProvider.future);

      final updated = schedule.withReview(
        FsrsRating.good,
        now: DateTime.utc(2026, 2, 21),
      );
      await container
          .read(knowledgeGraphProvider.notifier)
          .updateConceptSchedule(updated);

      final newGraph = await container.read(knowledgeGraphProvider.future);
      expect(newGraph.scheduleOf('c1'), updated);
      expect(newGraph.scheduleOf('c1')?.reviewCount, 2);

      final reloaded = await repo.load();
      expect(reloaded.scheduleOf('c1'), updated);
    });

    test('updateConceptSchedule adds a first schedule', () async {
      final container = await createContainer();
      await container.read(knowledgeGraphProvider.future);

      final first = ConceptSchedule.firstReview(
        conceptId: 'c1',
        rating: FsrsRating.good,
        now: DateTime.utc(2026, 2, 21),
      );
      await container
          .read(knowledgeGraphProvider.notifier)
          .updateConceptSchedule(first);

      expect(
        (await container.read(knowledgeGraphProvider.future)).conceptSchedules,
        [first],
      );
      expect((await repo.load()).conceptSchedules, [first]);
    });

    test('recordConceptMeetings records one meeting per concept', () async {
      final container = await createContainer();
      await container.read(knowledgeGraphProvider.future);

      await container
          .read(knowledgeGraphProvider.notifier)
          .recordConceptMeetings([
            'c1',
            'c2',
            'c1',
          ], ConceptMeetingKind.storyTaught);

      final graph = await container.read(knowledgeGraphProvider.future);
      expect(graph.conceptMeetings, hasLength(2));
      expect(graph.metConceptIds, {'c1', 'c2'});
      for (final meeting in graph.conceptMeetings) {
        expect(meeting.kind, ConceptMeetingKind.storyTaught);
        expect(meeting.metAt, DateTime.utc(2026, 3, 1));
      }

      final reloaded = await repo.load();
      expect(reloaded.conceptMeetings, unorderedEquals(graph.conceptMeetings));
    });

    test('recordConceptMeetings with no concepts writes nothing', () async {
      final container = await createContainer();
      await container.read(knowledgeGraphProvider.future);

      await container
          .read(knowledgeGraphProvider.notifier)
          .recordConceptMeetings(const [], ConceptMeetingKind.passageRead);

      expect(
        (await container.read(knowledgeGraphProvider.future)).conceptMeetings,
        isEmpty,
      );
      expect((await repo.load()).conceptMeetings, isEmpty);
    });

    test('auto-migrates collections to topics on first load', () async {
      final graph = KnowledgeGraph(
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
            sourceDocumentId: 'doc2',
          ),
          Concept(
            id: 'c3',
            name: 'React',
            description: 'UI library',
            sourceDocumentId: 'doc3',
          ),
        ],
        documentMetadata: [
          DocumentMetadata(
            documentId: 'doc1',
            title: 'Docker Guide',
            updatedAt: '2025-01-01',
            ingestedAt: DateTime.utc(2025),
            collectionId: 'col-infra',
            collectionName: 'Infrastructure',
          ),
          DocumentMetadata(
            documentId: 'doc2',
            title: 'K8s Guide',
            updatedAt: '2025-01-02',
            ingestedAt: DateTime.utc(2025, 1, 2),
            collectionId: 'col-infra',
            collectionName: 'Infrastructure',
          ),
          DocumentMetadata(
            documentId: 'doc3',
            title: 'React Guide',
            updatedAt: '2025-01-03',
            ingestedAt: DateTime.utc(2025, 1, 3),
            collectionId: 'col-frontend',
            collectionName: 'Frontend',
          ),
        ],
        // No topics — triggers auto-migration
      );

      final container = await createContainer(initial: graph);
      final loaded = await container.read(knowledgeGraphProvider.future);

      // Should have 2 auto-generated topics (one per collection)
      expect(loaded.topics, hasLength(2));

      final infraTopic =
          loaded.topics.where((t) => t.name == 'Infrastructure').first;
      expect(infraTopic.id, 'auto-col-infra');
      expect(infraTopic.documentIds, containsAll(['doc1', 'doc2']));
      expect(infraTopic.description, 'Auto-migrated from collection');

      final frontendTopic =
          loaded.topics.where((t) => t.name == 'Frontend').first;
      expect(frontendTopic.id, 'auto-col-frontend');
      expect(frontendTopic.documentIds, contains('doc3'));
    });

    test('does not auto-migrate when topics already exist', () async {
      final graph = KnowledgeGraph(
        documentMetadata: [
          DocumentMetadata(
            documentId: 'doc1',
            title: 'Docker Guide',
            updatedAt: '2025-01-01',
            ingestedAt: DateTime.utc(2025),
            collectionId: 'col-1',
            collectionName: 'Infra',
          ),
        ],
        topics: [
          Topic(
            id: 'existing-topic',
            name: 'Existing',
            createdAt: DateTime.utc(2025),
          ),
        ],
      );

      final container = await createContainer(initial: graph);
      final loaded = await container.read(knowledgeGraphProvider.future);

      // Should keep the existing topic and NOT add auto-migrated ones
      expect(loaded.topics, hasLength(1));
      expect(loaded.topics.first.id, 'existing-topic');
    });

    test('skips metadata without collectionId during auto-migration', () async {
      final graph = KnowledgeGraph(
        documentMetadata: [
          DocumentMetadata(
            documentId: 'doc1',
            title: 'No Collection',
            updatedAt: '2025-01-01',
            ingestedAt: DateTime.utc(2025),
            // No collectionId
          ),
          DocumentMetadata(
            documentId: 'doc2',
            title: 'Has Collection',
            updatedAt: '2025-01-02',
            ingestedAt: DateTime.utc(2025, 1, 2),
            collectionId: 'col-1',
            collectionName: 'Infra',
          ),
        ],
      );

      final container = await createContainer(initial: graph);
      final loaded = await container.read(knowledgeGraphProvider.future);

      // Only one topic for the metadata with a collectionId
      expect(loaded.topics, hasLength(1));
      expect(loaded.topics.first.documentIds, contains('doc2'));
      expect(loaded.topics.first.documentIds, isNot(contains('doc1')));
    });

    test('ingestExtraction adds concepts and persists', () async {
      final container = await createContainer();
      await container.read(knowledgeGraphProvider.future);

      final result = ExtractionResult(
        concepts: [
          Concept(
            id: 'c1',
            name: 'Docker',
            description: 'Container runtime',
            sourceDocumentId: '',
          ),
        ],
        relationships: [
          const Relationship(
            id: 'r1',
            fromConceptId: 'c1',
            toConceptId: 'c1',
            label: 'related to',
          ),
        ],
      );

      await container
          .read(knowledgeGraphProvider.notifier)
          .ingestExtraction(
            result,
            documentId: 'doc1',
            documentTitle: 'Docker Guide',
            updatedAt: '2025-01-01T00:00:00.000Z',
          );

      final graph = await container.read(knowledgeGraphProvider.future);
      expect(graph.concepts, hasLength(1));
      expect(graph.documentMetadata, hasLength(1));

      // Verify persisted
      final reloaded = await repo.load();
      expect(reloaded.concepts, hasLength(1));
    });

    test(
      'topic writes reach storage while the graph is still loading',
      () async {
        final container = await createContainer();
        final notifier = container.read(knowledgeGraphProvider.notifier);
        expect(container.read(knowledgeGraphProvider).value, isNull);

        final topic = Topic(
          id: 't1',
          name: 'Containers',
          documentIds: const {'doc1'},
          createdAt: DateTime.utc(2026, 1, 1),
        );
        notifier.upsertTopic(topic, previous: null);
        notifier.markTopicIngested('t1');
        await container.read(knowledgeGraphProvider.future);
        await Future<void>.delayed(Duration.zero);

        final stored = (await repo.load()).topics.single;
        expect(stored.id, 't1');
        expect(stored.documentIds, {'doc1'});
        expect(stored.lastIngestedAt, isNotNull);
      },
    );
  });
}
