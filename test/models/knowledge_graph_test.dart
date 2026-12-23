import 'dart:convert';

import 'package:engram/src/engine/fsrs_engine.dart';
import 'package:engram/src/models/concept.dart';
import 'package:engram/src/models/concept_meeting.dart';
import 'package:engram/src/models/document_metadata.dart';
import 'package:engram/src/models/knowledge_graph.dart';
import 'package:engram/src/models/relationship.dart';
import 'package:engram/src/models/topic.dart';
import 'package:test/test.dart';

import '../helpers/concept_schedule_helpers.dart';

void main() {
  group('Concept', () {
    test('fromJson/toJson round-trips', () {
      final concept = Concept(
        id: 'test-concept',
        name: 'Test Concept',
        description: 'A test concept',
        sourceDocumentId: 'doc-1',
        tags: ['test', 'example'],
      );

      final json = concept.toJson();
      final restored = Concept.fromJson(json);

      expect(restored.id, concept.id);
      expect(restored.name, concept.name);
      expect(restored.description, concept.description);
      expect(restored.sourceDocumentId, concept.sourceDocumentId);
      expect(restored.tags, concept.tags);
    });

    test('fromJson handles missing tags', () {
      final concept = Concept.fromJson({
        'id': 'test',
        'name': 'Test',
        'description': 'Desc',
        'sourceDocumentId': 'doc-1',
      });

      expect(concept.tags, isEmpty);
    });

    test('withSourceDocumentId creates new instance', () {
      final concept = Concept(
        id: 'c1',
        name: 'C1',
        description: 'Desc',
        sourceDocumentId: '',
      );

      final updated = concept.withSourceDocumentId('doc-1');
      expect(updated.sourceDocumentId, 'doc-1');
      expect(updated.id, 'c1');
      expect(concept.sourceDocumentId, ''); // Original unchanged
    });
  });

  group('Relationship', () {
    test('fromJson/toJson round-trips', () {
      const rel = Relationship(
        id: 'r1',
        fromConceptId: 'c1',
        toConceptId: 'c2',
        label: 'depends on',
        description: 'C1 depends on C2',
      );

      final json = rel.toJson();
      final restored = Relationship.fromJson(json);

      expect(restored.id, rel.id);
      expect(restored.fromConceptId, rel.fromConceptId);
      expect(restored.toConceptId, rel.toConceptId);
      expect(restored.label, rel.label);
      expect(restored.description, rel.description);
    });

    test('toJson omits null description', () {
      const rel = Relationship(
        id: 'r1',
        fromConceptId: 'c1',
        toConceptId: 'c2',
        label: 'enables',
      );

      final json = rel.toJson();
      expect(json.containsKey('description'), isFalse);
    });
  });

  group('DocumentMetadata', () {
    test('fromJson/toJson round-trips', () {
      final meta = DocumentMetadata(
        documentId: 'doc-1',
        title: 'Test Doc',
        updatedAt: '2025-01-01T00:00:00.000Z',
        ingestedAt: DateTime.utc(2025, 1, 1, 1),
      );

      final json = meta.toJson();
      final restored = DocumentMetadata.fromJson(json);

      expect(restored.documentId, meta.documentId);
      expect(restored.title, meta.title);
      expect(restored.updatedAt, meta.updatedAt);
      expect(restored.ingestedAt, meta.ingestedAt);
    });
  });

  group('KnowledgeGraph', () {
    Concept concept(String id, {String sourceDocumentId = 'doc-1'}) => Concept(
      id: id,
      name: id.toUpperCase(),
      description: 'Desc',
      sourceDocumentId: sourceDocumentId,
    );

    test('withDocumentCollectionInfo keeps the ingested text', () {
      final graph = KnowledgeGraph(
        documentMetadata: [
          DocumentMetadata(
            documentId: 'doc1',
            title: 'Container Basics',
            updatedAt: '2026-02-20T10:00:00.000Z',
            ingestedAt: DateTime.utc(2026, 2, 24),
            ingestedText: 'Docker is a container runtime...',
          ),
        ],
      );

      final doc =
          graph
              .withDocumentCollectionInfo(
                'doc1',
                collectionId: 'col1',
                collectionName: 'DevOps',
              )
              .documentMetadata
              .single;

      expect(doc.collectionId, 'col1');
      expect(doc.ingestedText, 'Docker is a container runtime...');
    });

    test('empty graph serializes to empty lists', () {
      final graph = KnowledgeGraph();
      final json = graph.toJson();

      expect(json['concepts'], isEmpty);
      expect(json['relationships'], isEmpty);
      expect(json['conceptSchedules'], isEmpty);
      expect(json['conceptMeetings'], isEmpty);
      expect(json['documentMetadata'], isEmpty);
    });

    test('full round-trip through JSON string', () {
      final schedule = masteredSchedule(conceptId: 'c1');
      final meeting = testMeeting(
        'c1',
        id: 'm1',
        metAt: DateTime.utc(2026, 2, 18, 9),
        kind: ConceptMeetingKind.passageRead,
      );
      final graph = KnowledgeGraph(
        concepts: [concept('c1')],
        relationships: [
          const Relationship(
            id: 'r1',
            fromConceptId: 'c1',
            toConceptId: 'c1',
            label: 'self-referential',
          ),
        ],
        conceptSchedules: [schedule],
        conceptMeetings: [meeting],
        documentMetadata: [
          DocumentMetadata(
            documentId: 'doc-1',
            title: 'Doc 1',
            updatedAt: '2025-01-01T00:00:00.000Z',
            ingestedAt: DateTime.utc(2025, 1, 1, 1),
          ),
        ],
      );

      final jsonStr = jsonEncode(graph.toJson());
      final restored = KnowledgeGraph.fromJson(
        jsonDecode(jsonStr) as Map<String, dynamic>,
      );

      expect(restored.concepts.length, 1);
      expect(restored.relationships.length, 1);
      expect(restored.conceptSchedules.toList(), [schedule]);
      expect(restored.conceptMeetings.toList(), [meeting]);
      expect(restored.scheduleOf('c1'), schedule);
      expect(restored.metConceptIds, {'c1'});
      expect(restored.documentMetadata.length, 1);
      expect(restored.concepts.first.id, 'c1');
    });

    test('withNewExtraction adds new data', () {
      final graph = KnowledgeGraph();

      final result = ExtractionResult(
        concepts: [concept('c1', sourceDocumentId: '')],
        relationships: const [],
      );

      final updated = graph.withNewExtraction(
        result,
        documentId: 'doc-1',
        documentTitle: 'Doc 1',
        updatedAt: '2025-01-01',
      );

      expect(updated.concepts.length, 1);
      expect(updated.concepts.first.sourceDocumentId, 'doc-1');
      expect(updated.documentMetadata.length, 1);
    });

    test('withNewExtraction replaces data from same document', () {
      final initial = KnowledgeGraph(
        concepts: [concept('c1')],
        documentMetadata: [
          DocumentMetadata(
            documentId: 'doc-1',
            title: 'Doc 1',
            updatedAt: '2025-01-01',
            ingestedAt: DateTime.utc(2025),
          ),
        ],
      );

      final result = ExtractionResult(
        concepts: [concept('c2', sourceDocumentId: '')],
        relationships: const [],
      );

      final updated = initial.withNewExtraction(
        result,
        documentId: 'doc-1',
        documentTitle: 'Doc 1',
        updatedAt: '2025-01-02',
      );

      expect(updated.concepts.length, 1);
      expect(updated.concepts.first.id, 'c2');
      expect(updated.documentMetadata.length, 1);
    });

    test('withNewExtraction preserves data from other documents', () {
      final initial = KnowledgeGraph(
        concepts: [concept('c1')],
        conceptSchedules: [testSchedule(conceptId: 'c1')],
        conceptMeetings: [testMeeting('c1')],
      );

      final result = ExtractionResult(
        concepts: [concept('c2', sourceDocumentId: '')],
        relationships: const [],
      );

      final updated = initial.withNewExtraction(
        result,
        documentId: 'doc-2',
        documentTitle: 'Doc 2',
        updatedAt: '2025-01-01',
      );

      expect(updated.concepts.length, 2);
      expect(updated.scheduleOf('c1'), isNotNull);
      expect(updated.metConceptIds, {'c1'});
    });

    test('withNewExtraction stores collection info on metadata', () {
      final graph = KnowledgeGraph();

      final result = ExtractionResult(
        concepts: [concept('c1', sourceDocumentId: '')],
        relationships: const [],
      );

      final updated = graph.withNewExtraction(
        result,
        documentId: 'doc-1',
        documentTitle: 'Doc 1',
        updatedAt: '2025-01-01',
        collectionId: 'col-1',
        collectionName: 'Engineering',
      );

      expect(updated.documentMetadata.first.collectionId, 'col-1');
      expect(updated.documentMetadata.first.collectionName, 'Engineering');
    });

    test('withNewExtraction preserves collection info on re-ingestion', () {
      final initial = KnowledgeGraph(
        concepts: [concept('c1')],
        documentMetadata: [
          DocumentMetadata(
            documentId: 'doc-1',
            title: 'Doc 1',
            updatedAt: '2025-01-01',
            ingestedAt: DateTime.utc(2025),
            collectionId: 'col-1',
            collectionName: 'Engineering',
          ),
        ],
      );

      final result = ExtractionResult(
        concepts: [concept('c2', sourceDocumentId: '')],
        relationships: const [],
      );

      // Re-ingest without supplying collection info (e.g. sync)
      final updated = initial.withNewExtraction(
        result,
        documentId: 'doc-1',
        documentTitle: 'Doc 1',
        updatedAt: '2025-01-02',
      );

      // Collection info should be preserved from the existing metadata
      expect(updated.documentMetadata.first.collectionId, 'col-1');
      expect(updated.documentMetadata.first.collectionName, 'Engineering');
    });

    group('withConceptSchedule', () {
      test('adds a schedule for a concept that had none', () {
        final graph = KnowledgeGraph(concepts: [concept('c1')]);
        final schedule = testSchedule(conceptId: 'c1');

        final updated = graph.withConceptSchedule(schedule);

        expect(graph.scheduleOf('c1'), isNull);
        expect(updated.conceptSchedules.toList(), [schedule]);
        expect(updated.scheduleOf('c1'), schedule);
      });

      test("replaces the same concept's schedule and leaves others", () {
        final other = testSchedule(conceptId: 'c2');
        final graph = KnowledgeGraph(
          conceptSchedules: [testSchedule(conceptId: 'c1'), other],
        );
        final reviewed = masteredSchedule(conceptId: 'c1');

        final updated = graph.withConceptSchedule(reviewed);

        expect(updated.conceptSchedules, hasLength(2));
        expect(updated.scheduleOf('c1'), reviewed);
        expect(updated.scheduleOf('c2'), other);
        expect(graph.scheduleOf('c1')!.fsrsState, FsrsState.learning);
      });

      test('keeps topics and meetings', () {
        final topic = Topic(
          id: 'topic-1',
          name: 'Persisted',
          createdAt: DateTime.utc(2026, 2, 18),
        );
        final graph = KnowledgeGraph(
          topics: [topic],
          conceptMeetings: [testMeeting('c1')],
        );

        final updated = graph.withConceptSchedule(testSchedule());

        expect(updated.topics, hasLength(1));
        expect(updated.topics.first.id, 'topic-1');
        expect(updated.metConceptIds, {'c1'});
      });
    });

    group('withConceptMeetings', () {
      test('a new graph has met no concept', () {
        expect(
          KnowledgeGraph(concepts: [concept('c1')]).metConceptIds,
          isEmpty,
        );
      });

      test('adds meetings and reports their concepts as met', () {
        final graph = KnowledgeGraph(
          concepts: [concept('c1'), concept('c2'), concept('c3')],
        );

        final updated = graph.withConceptMeetings(testMeetings(['c1', 'c2']));

        expect(updated.conceptMeetings, hasLength(2));
        expect(updated.metConceptIds, {'c1', 'c2'});
        expect(graph.conceptMeetings, isEmpty);
      });

      test('keeps earlier meetings, and meeting twice counts once', () {
        final graph = KnowledgeGraph(conceptMeetings: [testMeeting('c1')]);

        final updated = graph.withConceptMeetings([
          testMeeting('c1', id: 'm2', kind: ConceptMeetingKind.openingAnswered),
          testMeeting('c2'),
        ]);

        expect(updated.conceptMeetings, hasLength(3));
        expect(updated.metConceptIds, {'c1', 'c2'});
      });
    });

    test('withTopic adds a new topic', () {
      final graph = KnowledgeGraph();
      final topic = Topic(
        id: 'topic-1',
        name: 'Agent Skills',
        documentIds: {'doc-1', 'doc-2'},
        createdAt: DateTime.utc(2026, 2, 18),
      );

      final updated = graph.withTopic(topic);

      expect(updated.topics, hasLength(1));
      expect(updated.topics.first.id, 'topic-1');
      expect(updated.topics.first.documentIds, hasLength(2));
    });

    test('withTopic upserts existing topic by ID', () {
      final topic1 = Topic(
        id: 'topic-1',
        name: 'Version 1',
        createdAt: DateTime.utc(2026, 2, 18),
      );
      final graph = KnowledgeGraph(topics: [topic1]);

      final topic1Updated = Topic(
        id: 'topic-1',
        name: 'Version 2',
        documentIds: {'doc-1'},
        createdAt: DateTime.utc(2026, 2, 18),
      );

      final updated = graph.withTopic(topic1Updated);

      expect(updated.topics, hasLength(1));
      expect(updated.topics.first.name, 'Version 2');
      expect(updated.topics.first.documentIds, hasLength(1));
    });

    test('withoutTopic removes topic by ID', () {
      final graph = KnowledgeGraph(
        topics: [
          Topic(
            id: 'topic-1',
            name: 'Keep',
            createdAt: DateTime.utc(2026, 2, 18),
          ),
          Topic(
            id: 'topic-2',
            name: 'Remove',
            createdAt: DateTime.utc(2026, 2, 18),
          ),
        ],
      );

      final updated = graph.withoutTopic('topic-2');

      expect(updated.topics, hasLength(1));
      expect(updated.topics.first.id, 'topic-1');
    });

    test('topics survive withNewExtraction', () {
      final topic = Topic(
        id: 'topic-1',
        name: 'Persisted Topic',
        createdAt: DateTime.utc(2026, 2, 18),
      );
      final graph = KnowledgeGraph(topics: [topic]);

      final result = ExtractionResult(
        concepts: [concept('c1', sourceDocumentId: '')],
        relationships: const [],
      );

      final updated = graph.withNewExtraction(
        result,
        documentId: 'doc-1',
        documentTitle: 'Doc 1',
        updatedAt: '2025-01-01',
      );

      expect(updated.topics, hasLength(1));
      expect(updated.topics.first.id, 'topic-1');
    });

    test('topics round-trip through JSON', () {
      final graph = KnowledgeGraph(
        topics: [
          Topic(
            id: 'topic-1',
            name: 'Agent Skills',
            description: 'Course',
            documentIds: {'doc-1', 'doc-2'},
            createdAt: DateTime.utc(2026, 2, 18),
            lastIngestedAt: DateTime.utc(2026, 2, 18, 1),
          ),
        ],
      );

      final jsonStr = jsonEncode(graph.toJson());
      final restored = KnowledgeGraph.fromJson(
        jsonDecode(jsonStr) as Map<String, dynamic>,
      );

      expect(restored.topics, hasLength(1));
      expect(restored.topics.first.id, 'topic-1');
      expect(restored.topics.first.name, 'Agent Skills');
      expect(restored.topics.first.documentIds, hasLength(2));
    });

    test('fromJson handles missing topics, schedules and meetings', () {
      final json = {
        'concepts': <dynamic>[],
        'relationships': <dynamic>[],
        'documentMetadata': <dynamic>[],
      };

      final graph = KnowledgeGraph.fromJson(json);

      expect(graph.topics, isEmpty);
      expect(graph.conceptSchedules, isEmpty);
      expect(graph.conceptMeetings, isEmpty);
    });
  });
}
