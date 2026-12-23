import 'package:engram/src/engine/graph_analyzer.dart';
import 'package:engram/src/models/concept.dart';
import 'package:engram/src/models/knowledge_graph.dart';
import 'package:engram/src/engine/fsrs_engine.dart';
import 'package:engram/src/models/relationship.dart';
import 'package:test/test.dart';

import '../helpers/concept_schedule_helpers.dart';

Concept _concept(String id) => Concept(
  id: id,
  name: id,
  description: 'desc',
  sourceDocumentId: 'doc1',
  tags: const [],
);

Relationship _rel(
  String from,
  String to, {
  String label = 'depends on',
  RelationshipType? type,
}) => Relationship(
  id: '$from-$to',
  fromConceptId: from,
  toConceptId: to,
  label: label,
  type: type,
);

void main() {
  group('isDependencyEdge', () {
    test('recognises "depends on"', () {
      expect(
        GraphAnalyzer.isDependencyEdge(_rel('a', 'b', label: 'depends on')),
        isTrue,
      );
    });

    test('recognises "requires"', () {
      expect(
        GraphAnalyzer.isDependencyEdge(_rel('a', 'b', label: 'requires')),
        isTrue,
      );
    });

    test('recognises "prerequisite" (substring)', () {
      expect(
        GraphAnalyzer.isDependencyEdge(
          _rel('a', 'b', label: 'is a prerequisite for'),
        ),
        isTrue,
      );
    });

    test('recognises "builds on"', () {
      expect(
        GraphAnalyzer.isDependencyEdge(_rel('a', 'b', label: 'builds on')),
        isTrue,
      );
    });

    test('recognises "assumes"', () {
      expect(
        GraphAnalyzer.isDependencyEdge(
          _rel('a', 'b', label: 'assumes knowledge of'),
        ),
        isTrue,
      );
    });

    test('case insensitive', () {
      expect(
        GraphAnalyzer.isDependencyEdge(_rel('a', 'b', label: 'DEPENDS ON')),
        isTrue,
      );
    });

    test('rejects non-dependency labels', () {
      expect(
        GraphAnalyzer.isDependencyEdge(_rel('a', 'b', label: 'is a type of')),
        isFalse,
      );
      expect(
        GraphAnalyzer.isDependencyEdge(_rel('a', 'b', label: 'enables')),
        isFalse,
      );
      expect(
        GraphAnalyzer.isDependencyEdge(_rel('a', 'b', label: 'related to')),
        isFalse,
      );
    });

    test('uses explicit type over label inference', () {
      // Label says "related to" but type is prerequisite — should be dependency
      expect(
        GraphAnalyzer.isDependencyEdge(
          _rel(
            'a',
            'b',
            label: 'related to',
            type: RelationshipType.prerequisite,
          ),
        ),
        isTrue,
      );
      // Label says "depends on" but type is relatedTo — should NOT be dependency
      expect(
        GraphAnalyzer.isDependencyEdge(
          _rel('a', 'b', label: 'depends on', type: RelationshipType.relatedTo),
        ),
        isFalse,
      );
    });

    test('works with all non-prerequisite types', () {
      for (final type in RelationshipType.values) {
        if (type == RelationshipType.prerequisite) continue;
        expect(
          GraphAnalyzer.isDependencyEdge(
            _rel('a', 'b', label: 'x', type: type),
          ),
          isFalse,
          reason: '$type should not be a dependency',
        );
      }
    });
  });

  group('prerequisitesOf / dependentsOf', () {
    // compose --depends on--> containers --depends on--> images
    final graph = KnowledgeGraph(
      concepts: [
        _concept('compose'),
        _concept('containers'),
        _concept('images'),
      ],
      relationships: [
        _rel('compose', 'containers'),
        _rel('containers', 'images'),
      ],
    );
    final analyzer = GraphAnalyzer(graph);

    test('prerequisitesOf returns direct prerequisites', () {
      expect(analyzer.prerequisitesOf('compose'), {'containers'});
      expect(analyzer.prerequisitesOf('containers'), {'images'});
      expect(analyzer.prerequisitesOf('images'), isEmpty);
    });

    test('dependentsOf returns direct dependents', () {
      expect(analyzer.dependentsOf('images'), {'containers'});
      expect(analyzer.dependentsOf('containers'), {'compose'});
      expect(analyzer.dependentsOf('compose'), isEmpty);
    });

    test('returns empty for unknown concept', () {
      expect(analyzer.prerequisitesOf('nonexistent'), isEmpty);
      expect(analyzer.dependentsOf('nonexistent'), isEmpty);
    });
  });

  group('non-dependency edges ignored', () {
    final graph = KnowledgeGraph(
      concepts: [_concept('a'), _concept('b')],
      relationships: [_rel('a', 'b', label: 'is a type of')],
    );
    final analyzer = GraphAnalyzer(graph);

    test('prerequisitesOf ignores non-dependency relationships', () {
      expect(analyzer.prerequisitesOf('a'), isEmpty);
      expect(analyzer.prerequisitesOf('b'), isEmpty);
    });

    test('dependentsOf ignores non-dependency relationships', () {
      expect(analyzer.dependentsOf('a'), isEmpty);
      expect(analyzer.dependentsOf('b'), isEmpty);
    });
  });

  group('isConceptMet', () {
    test('a concept with a meeting is met', () {
      final graph = KnowledgeGraph(
        concepts: [_concept('a')],
        conceptMeetings: testMeetings(['a']),
      );
      expect(GraphAnalyzer(graph).isConceptMet('a'), isTrue);
    });

    test('a concept without a meeting is not met', () {
      final graph = KnowledgeGraph(concepts: [_concept('a')]);
      expect(GraphAnalyzer(graph).isConceptMet('a'), isFalse);
    });

    test('a schedule alone does not count as meeting', () {
      final graph = KnowledgeGraph(
        concepts: [_concept('a')],
        conceptSchedules: [masteredSchedule(conceptId: 'a')],
      );
      expect(GraphAnalyzer(graph).isConceptMet('a'), isFalse);
    });
  });

  group('isConceptUnlocked (unlock by meeting)', () {
    test('concept with no prerequisites is unlocked', () {
      final graph = KnowledgeGraph(concepts: [_concept('a')]);
      final analyzer = GraphAnalyzer(graph);
      expect(analyzer.isConceptUnlocked('a'), isTrue);
    });

    test('concept unlocked once its prerequisite has been met', () {
      final graph = KnowledgeGraph(
        concepts: [_concept('a'), _concept('b')],
        relationships: [_rel('a', 'b')], // a depends on b
        conceptMeetings: testMeetings(['b']),
      );
      expect(GraphAnalyzer(graph).isConceptUnlocked('a'), isTrue);
    });

    test('concept locked while its prerequisite is unmet', () {
      final graph = KnowledgeGraph(
        concepts: [_concept('a'), _concept('b')],
        relationships: [_rel('a', 'b')],
      );
      expect(GraphAnalyzer(graph).isConceptUnlocked('a'), isFalse);
    });

    test('graduation does not unlock: a graduated but unmet prerequisite '
        'keeps its dependent locked', () {
      final graph = KnowledgeGraph(
        concepts: [_concept('a'), _concept('b')],
        relationships: [_rel('a', 'b')],
        conceptSchedules: [
          testSchedule(conceptId: 'b', fsrsState: FsrsState.review),
        ],
      );
      expect(GraphAnalyzer(graph).isConceptUnlocked('a'), isFalse);
    });

    test('a met prerequisite in the learning state still unlocks', () {
      final graph = KnowledgeGraph(
        concepts: [_concept('a'), _concept('b')],
        relationships: [_rel('a', 'b')],
        conceptSchedules: [
          testSchedule(conceptId: 'b', fsrsState: FsrsState.learning),
        ],
        conceptMeetings: testMeetings(['b']),
      );
      expect(GraphAnalyzer(graph).isConceptUnlocked('a'), isTrue);
    });

    test('every prerequisite must be met', () {
      final graph = KnowledgeGraph(
        concepts: [_concept('a'), _concept('b'), _concept('c')],
        relationships: [_rel('a', 'b'), _rel('a', 'c')],
        conceptMeetings: testMeetings(['b']),
      );
      expect(GraphAnalyzer(graph).isConceptUnlocked('a'), isFalse);
    });

    test('transitive chain: c locked until b is met', () {
      // c depends on b, b depends on a
      final graph = KnowledgeGraph(
        concepts: [_concept('a'), _concept('b'), _concept('c')],
        relationships: [_rel('c', 'b'), _rel('b', 'a')],
        conceptMeetings: testMeetings(['a']),
      );
      final analyzer = GraphAnalyzer(graph);
      expect(analyzer.isConceptUnlocked('a'), isTrue);
      expect(analyzer.isConceptUnlocked('b'), isTrue); // a is met
      expect(analyzer.isConceptUnlocked('c'), isFalse); // b is not met
    });

    test('the met set passed in replaces the graph meetings', () {
      final graph = KnowledgeGraph(
        concepts: [_concept('a'), _concept('b')],
        relationships: [_rel('a', 'b')],
        conceptMeetings: testMeetings(['b']),
      );
      expect(
        GraphAnalyzer(graph, metConceptIds: const {}).isConceptUnlocked('a'),
        isFalse,
      );
      expect(
        GraphAnalyzer(
          KnowledgeGraph(
            concepts: [_concept('a'), _concept('b')],
            relationships: [_rel('a', 'b')],
          ),
          metConceptIds: const {'b'},
        ).isConceptUnlocked('a'),
        isTrue,
      );
    });

    test('a child inherits its parent unlock status', () {
      final graph = KnowledgeGraph(
        concepts: [
          _concept('a'),
          _concept('b'),
          Concept(
            id: 'a-part',
            name: 'a-part',
            description: 'desc',
            sourceDocumentId: 'doc1',
            parentConceptId: 'a',
          ),
        ],
        relationships: [_rel('a', 'b')],
      );
      expect(GraphAnalyzer(graph).isConceptUnlocked('a-part'), isFalse);
      expect(
        GraphAnalyzer(
          graph,
          metConceptIds: const {'b'},
        ).isConceptUnlocked('a-part'),
        isTrue,
      );
    });
  });

  group('parent cycles', () {
    test('a parent chain that loops back terminates', () {
      Concept child(String id, String parent) => Concept(
        id: id,
        name: id,
        description: 'desc',
        sourceDocumentId: 'doc1',
        parentConceptId: parent,
      );
      final graph = KnowledgeGraph(
        concepts: [child('a', 'b'), child('b', 'a')],
      );
      expect(GraphAnalyzer(graph).isConceptUnlocked('a'), isTrue);
    });
  });

  group('foundational / unlocked / locked', () {
    // compose depends on containers, containers depends on images
    final graph = KnowledgeGraph(
      concepts: [
        _concept('compose'),
        _concept('containers'),
        _concept('images'),
      ],
      relationships: [
        _rel('compose', 'containers'),
        _rel('containers', 'images'),
      ],
    );
    final analyzer = GraphAnalyzer(graph);

    test('foundationalConcepts are those with no prerequisites', () {
      expect(analyzer.foundationalConcepts, ['images']);
    });

    test('an empty met set opens only the roots', () {
      expect(analyzer.unlockedConcepts, ['images']);
    });

    test('lockedConcepts are those with an unmet prerequisite', () {
      expect(
        analyzer.lockedConcepts,
        unorderedEquals(['compose', 'containers']),
      );
    });

    test('meeting the root opens the next level only', () {
      final opened = GraphAnalyzer(graph, metConceptIds: const {'images'});
      expect(
        opened.unlockedConcepts,
        unorderedEquals(['images', 'containers']),
      );
      expect(opened.lockedConcepts, ['compose']);
    });
  });

  group('topologicalSort', () {
    test('returns ordered list for acyclic graph', () {
      final graph = KnowledgeGraph(
        concepts: [
          _concept('compose'),
          _concept('containers'),
          _concept('images'),
        ],
        relationships: [
          _rel('compose', 'containers'),
          _rel('containers', 'images'),
        ],
      );
      final analyzer = GraphAnalyzer(graph);
      final sorted = analyzer.topologicalSort();

      expect(sorted, isNotNull);
      // images before containers before compose
      expect(sorted!.indexOf('images'), lessThan(sorted.indexOf('containers')));
      expect(sorted.indexOf('containers'), lessThan(sorted.indexOf('compose')));
    });

    test('returns null for cyclic graph', () {
      final graph = KnowledgeGraph(
        concepts: [_concept('a'), _concept('b')],
        relationships: [_rel('a', 'b'), _rel('b', 'a')],
      );
      final analyzer = GraphAnalyzer(graph);
      expect(analyzer.topologicalSort(), isNull);
    });

    test('graph with no dependency edges sorts all concepts', () {
      final graph = KnowledgeGraph(
        concepts: [_concept('a'), _concept('b'), _concept('c')],
        relationships: [_rel('a', 'b', label: 'is a type of')],
      );
      final analyzer = GraphAnalyzer(graph);
      final sorted = analyzer.topologicalSort();
      expect(sorted, isNotNull);
      expect(sorted, hasLength(3));
    });
  });

  group('hasCycles', () {
    test('false for acyclic graph', () {
      final graph = KnowledgeGraph(
        concepts: [_concept('a'), _concept('b')],
        relationships: [_rel('a', 'b')],
      );
      expect(GraphAnalyzer(graph).hasCycles(), isFalse);
    });

    test('true for cyclic graph', () {
      final graph = KnowledgeGraph(
        concepts: [_concept('a'), _concept('b')],
        relationships: [_rel('a', 'b'), _rel('b', 'a')],
      );
      expect(GraphAnalyzer(graph).hasCycles(), isTrue);
    });

    test('false for empty graph', () {
      expect(GraphAnalyzer(KnowledgeGraph.empty).hasCycles(), isFalse);
    });
  });
}
