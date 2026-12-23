import 'package:engram/src/engine/scheduler.dart';
import 'package:engram/src/models/concept.dart';
import 'package:engram/src/models/concept_schedule.dart';
import 'package:engram/src/models/document_metadata.dart';
import 'package:engram/src/models/knowledge_graph.dart';
import 'package:engram/src/models/relationship.dart';
import 'package:test/test.dart';

import '../helpers/concept_schedule_helpers.dart';

Concept _concept(String id, {String sourceDocumentId = 'doc1'}) => Concept(
  id: id,
  name: id,
  description: 'desc',
  sourceDocumentId: sourceDocumentId,
  tags: const [],
);

Relationship _dep(String from, String to) => Relationship(
  id: '$from-$to',
  fromConceptId: from,
  toConceptId: to,
  label: 'depends on',
);

/// A schedule for [conceptId] next due at [nextReview].
ConceptSchedule _scheduleDue(String conceptId, DateTime nextReview) =>
    testSchedule(
      conceptId: conceptId,
      lastReview: DateTime.utc(2025, 5, 1),
      nextReview: nextReview,
    );

/// A graph with one concept per schedule and no relationships, so every
/// concept is unlocked.
KnowledgeGraph _graphOf(List<ConceptSchedule> schedules) => KnowledgeGraph(
  concepts: [for (final s in schedules) _concept(s.conceptId)],
  conceptSchedules: schedules,
);

DocumentMetadata _doc(String documentId, String collectionId) =>
    DocumentMetadata(
      documentId: documentId,
      title: documentId,
      updatedAt: '2025-01-01',
      ingestedAt: DateTime.utc(2025),
      collectionId: collectionId,
      collectionName: collectionId,
    );

void main() {
  final now = DateTime.utc(2025, 6, 15, 12, 0);

  group('scheduleDueConcepts (basic)', () {
    test('returns concepts due at or before now', () {
      final graph = _graphOf([
        _scheduleDue('c1', DateTime.utc(2025, 6, 14)),
        _scheduleDue('c2', DateTime.utc(2025, 6, 15, 12)),
        _scheduleDue('c3', DateTime.utc(2025, 6, 16)),
      ]);

      final due = scheduleDueConcepts(graph, now: now);

      expect(due.map((c) => c.id), unorderedEquals(['c1', 'c2']));
    });

    test('sorts oldest due first', () {
      final graph = _graphOf([
        _scheduleDue('c2', DateTime.utc(2025, 6, 14)),
        _scheduleDue('c1', DateTime.utc(2025, 6, 10)),
        _scheduleDue('c3', DateTime.utc(2025, 6, 15)),
      ]);

      final due = scheduleDueConcepts(graph, now: now);

      expect(due.map((c) => c.id), ['c1', 'c2', 'c3']);
    });

    test('a concept without a schedule is due, ahead of scheduled ones', () {
      final graph = KnowledgeGraph(
        concepts: [_concept('old'), _concept('new')],
        conceptSchedules: [_scheduleDue('old', DateTime.utc(2025, 6, 1))],
      );

      final due = scheduleDueConcepts(graph, now: now);

      expect(due.map((c) => c.id), ['new', 'old']);
    });

    test('caps at maxSessionSize', () {
      final graph = _graphOf([
        for (var i = 0; i < 30; i++)
          _scheduleDue('c$i', DateTime.utc(2025, 6, 1)),
      ]);

      final due = scheduleDueConcepts(graph, now: now);

      expect(due.length, maxSessionSize);
    });

    test('returns empty list when nothing is due', () {
      final graph = _graphOf([
        _scheduleDue('c1', DateTime.utc(2025, 6, 16)),
        _scheduleDue('c2', DateTime.utc(2025, 6, 20)),
      ]);

      expect(scheduleDueConcepts(graph, now: now), isEmpty);
    });

    test('returns empty list for an empty graph', () {
      expect(scheduleDueConcepts(KnowledgeGraph.empty, now: now), isEmpty);
    });
  });

  group('scheduleDueConcepts (graph-aware)', () {
    test('filters out locked concepts', () {
      // b depends on a; a not met → b is locked
      final graph = KnowledgeGraph(
        concepts: [_concept('a'), _concept('b')],
        relationships: [_dep('b', 'a')],
        conceptSchedules: [
          _scheduleDue('a', DateTime.utc(2025, 6, 14)),
          _scheduleDue('b', DateTime.utc(2025, 6, 14)),
        ],
      );

      final due = scheduleDueConcepts(graph, now: now);

      expect(due.map((c) => c.id), ['a']);
    });

    test('unlocks dependent when prerequisite has been met', () {
      final graph = KnowledgeGraph(
        concepts: [_concept('a'), _concept('b')],
        relationships: [_dep('b', 'a')],
        conceptSchedules: [
          _scheduleDue('a', DateTime.utc(2025, 6, 14)),
          _scheduleDue('b', DateTime.utc(2025, 6, 14)),
        ],
        conceptMeetings: testMeetings(['a']),
      );

      final due = scheduleDueConcepts(graph, now: now);

      expect(due.map((c) => c.id), unorderedEquals(['a', 'b']));
    });

    test('foundational concepts sort before non-foundational', () {
      // b depends on a; both unlocked and due, b due earlier
      final graph = KnowledgeGraph(
        concepts: [_concept('a'), _concept('b')],
        relationships: [_dep('b', 'a')],
        conceptSchedules: [
          _scheduleDue('b', DateTime.utc(2025, 6, 10)),
          _scheduleDue('a', DateTime.utc(2025, 6, 14)),
        ],
        conceptMeetings: testMeetings(['a']),
      );

      final due = scheduleDueConcepts(graph, now: now);

      expect(due.first.id, 'a');
    });

    test('custom maxConcepts caps correctly', () {
      final graph = _graphOf([
        for (var i = 0; i < 15; i++)
          _scheduleDue('c$i', DateTime.utc(2025, 6, 1)),
      ]);

      expect(scheduleDueConcepts(graph, now: now, maxConcepts: 5).length, 5);
    });

    test('maxConcepts null returns all due', () {
      final graph = _graphOf([
        for (var i = 0; i < 30; i++)
          _scheduleDue('c$i', DateTime.utc(2025, 6, 1)),
      ]);

      expect(
        scheduleDueConcepts(graph, now: now, maxConcepts: null).length,
        30,
      );
    });

    test('non-dependency relationships do not block', () {
      final graph = KnowledgeGraph(
        concepts: [_concept('a'), _concept('b')],
        relationships: [
          const Relationship(
            id: 'r1',
            fromConceptId: 'b',
            toConceptId: 'a',
            label: 'is a type of',
          ),
        ],
        conceptSchedules: [
          _scheduleDue('a', DateTime.utc(2025, 6, 14)),
          _scheduleDue('b', DateTime.utc(2025, 6, 14)),
        ],
      );

      // Both appear: "is a type of" is not a dependency
      expect(scheduleDueConcepts(graph, now: now).length, 2);
    });
  });

  group('scheduleDueConcepts (collection filter)', () {
    KnowledgeGraph twoCollections() => KnowledgeGraph(
      concepts: [
        _concept('a', sourceDocumentId: 'doc1'),
        _concept('b', sourceDocumentId: 'doc2'),
      ],
      conceptSchedules: [
        _scheduleDue('a', DateTime.utc(2025, 6, 14)),
        _scheduleDue('b', DateTime.utc(2025, 6, 14)),
      ],
      documentMetadata: [_doc('doc1', 'col-x'), _doc('doc2', 'col-y')],
    );

    test('filters to concepts from the selected collection', () {
      final due = scheduleDueConcepts(
        twoCollections(),
        now: now,
        collectionId: 'col-x',
      );

      expect(due.map((c) => c.id), ['a']);
    });

    test('null collectionId returns all due concepts', () {
      expect(scheduleDueConcepts(twoCollections(), now: now).length, 2);
    });

    test('collection filter respects graph-wide unlocking', () {
      // b (col-x) depends on a (col-y); a not met → b is locked, so
      // nothing from col-x is due.
      final graph = KnowledgeGraph(
        concepts: [
          _concept('a', sourceDocumentId: 'doc-y'),
          _concept('b', sourceDocumentId: 'doc-x'),
        ],
        relationships: [_dep('b', 'a')],
        conceptSchedules: [
          _scheduleDue('a', DateTime.utc(2025, 6, 14)),
          _scheduleDue('b', DateTime.utc(2025, 6, 14)),
        ],
        documentMetadata: [_doc('doc-y', 'col-y'), _doc('doc-x', 'col-x')],
      );

      expect(
        scheduleDueConcepts(graph, now: now, collectionId: 'col-x'),
        isEmpty,
      );
    });
  });

  group('dueConceptsMostOverdueFirst', () {
    final now = DateTime.utc(2026, 12, 23);

    test('scheduled concepts by how long they have been due, then new '
        'ones', () {
      final graph = KnowledgeGraph(
        concepts: [
          _concept('new'),
          _concept('recent'),
          _concept('old'),
          _concept('future'),
        ],
        conceptSchedules: [
          _scheduleDue('recent', DateTime.utc(2026, 12, 20)),
          _scheduleDue('old', DateTime.utc(2026, 11, 1)),
          _scheduleDue('future', DateTime.utc(2027, 1, 1)),
        ],
      );

      expect(
        dueConceptsMostOverdueFirst(
          graph,
          conceptIds: ['new', 'recent', 'old', 'future'],
          now: now,
        ).map((c) => c.id),
        ['old', 'recent', 'new'],
      );
    });

    test('only the concepts asked about, and only unlocked ones', () {
      final graph = KnowledgeGraph(
        concepts: [_concept('a'), _concept('b'), _concept('c')],
        relationships: [_dep('c', 'a')],
      );

      expect(
        dueConceptsMostOverdueFirst(
          graph,
          conceptIds: ['a', 'c'],
          now: now,
        ).map((c) => c.id),
        ['a'],
      );
    });
  });
}
