import 'package:engram/src/engine/graph_analyzer.dart';
import 'package:engram/src/models/concept.dart';
import 'package:engram/src/models/knowledge_graph.dart';
import 'package:engram/src/models/relationship.dart';
import 'package:test/test.dart';

import '../helpers/concept_schedule_helpers.dart';

Concept _concept(String id, {String? parentConceptId}) => Concept(
  id: id,
  name: id,
  description: 'desc',
  sourceDocumentId: 'doc1',
  parentConceptId: parentConceptId,
);

void main() {
  group('sub-concept parent-child relationships', () {
    test('childrenOf returns child concept IDs', () {
      final graph = KnowledgeGraph(
        concepts: [
          _concept('parent'),
          _concept('child1', parentConceptId: 'parent'),
          _concept('child2', parentConceptId: 'parent'),
        ],
      );
      final analyzer = GraphAnalyzer(graph);

      expect(analyzer.childrenOf('parent'), {'child1', 'child2'});
      expect(analyzer.childrenOf('child1'), isEmpty);
    });

    test('hasChildren is true for split concepts', () {
      final graph = KnowledgeGraph(
        concepts: [
          _concept('parent'),
          _concept('child1', parentConceptId: 'parent'),
        ],
      );
      final analyzer = GraphAnalyzer(graph);

      expect(analyzer.hasChildren('parent'), isTrue);
      expect(analyzer.hasChildren('child1'), isFalse);
    });

    test('hasChildren is false for concepts without children', () {
      final graph = KnowledgeGraph(concepts: [_concept('solo')]);
      final analyzer = GraphAnalyzer(graph);
      expect(analyzer.hasChildren('solo'), isFalse);
    });
  });

  group('child unlock inherits parent status', () {
    test('children inherit unlock from parent prerequisites', () {
      // prereq → parent → child1, child2
      final graph = KnowledgeGraph(
        concepts: [
          _concept('prereq'),
          _concept('parent'),
          _concept('child1', parentConceptId: 'parent'),
          _concept('child2', parentConceptId: 'parent'),
        ],
        relationships: [
          const Relationship(
            id: 'r1',
            fromConceptId: 'parent',
            toConceptId: 'prereq',
            label: 'depends on',
          ),
        ],
      );
      final analyzer = GraphAnalyzer(graph);

      // prereq not met → parent locked → children also locked
      expect(analyzer.isConceptUnlocked('parent'), isFalse);
      expect(analyzer.isConceptUnlocked('child1'), isFalse);
      expect(analyzer.isConceptUnlocked('child2'), isFalse);
    });

    test('children unlocked when parent prerequisites have been met', () {
      final graph = KnowledgeGraph(
        concepts: [
          _concept('prereq'),
          _concept('parent'),
          _concept('child1', parentConceptId: 'parent'),
        ],
        relationships: [
          const Relationship(
            id: 'r1',
            fromConceptId: 'parent',
            toConceptId: 'prereq',
            label: 'depends on',
          ),
        ],
        conceptMeetings: testMeetings(['prereq']),
      );
      final analyzer = GraphAnalyzer(graph);

      expect(analyzer.isConceptUnlocked('parent'), isTrue);
      expect(analyzer.isConceptUnlocked('child1'), isTrue);
    });
  });
}
