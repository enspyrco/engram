import 'package:engram/src/engine/fsrs_engine.dart';
import 'package:engram/src/models/concept.dart';
import 'package:engram/src/models/knowledge_graph.dart';
import 'package:engram/src/models/relationship.dart';
import 'package:engram/src/providers/graph_structure_provider.dart';
import 'package:engram/src/providers/knowledge_graph_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:test/test.dart';

import '../helpers/concept_schedule_helpers.dart';

void main() {
  group('graphStructureProvider', () {
    test('returns non-null when graph has concepts', () async {
      final graph = KnowledgeGraph(
        concepts: [
          Concept(
            id: 'c1',
            name: 'Concept 1',
            description: 'Desc',
            sourceDocumentId: 'doc1',
          ),
        ],
        relationships: [
          const Relationship(
            id: 'r1',
            fromConceptId: 'c1',
            toConceptId: 'c1',
            label: 'self',
          ),
        ],
      );

      final container = ProviderContainer(
        overrides: [
          knowledgeGraphProvider.overrideWith(
            () => _PreloadedGraphNotifier(graph),
          ),
        ],
      );
      addTearDown(container.dispose);

      // Wait for the async notifier to resolve
      await container.read(knowledgeGraphProvider.future);

      final structure = container.read(graphStructureProvider);
      expect(structure, isNotNull);
      expect(structure!.concepts, hasLength(1));
      expect(structure.relationships, hasLength(1));
    });

    test('returns null when graph has no concepts', () async {
      final container = ProviderContainer(
        overrides: [
          knowledgeGraphProvider.overrideWith(
            () => _PreloadedGraphNotifier(KnowledgeGraph()),
          ),
        ],
      );
      addTearDown(container.dispose);

      // Wait for the async notifier to resolve
      await container.read(knowledgeGraphProvider.future);

      final structure = container.read(graphStructureProvider);
      expect(structure, isNull);
    });

    test('schedule and meeting updates do not rebuild the structure', () async {
      final graph = KnowledgeGraph(
        concepts: [
          Concept(
            id: 'c1',
            name: 'Concept 1',
            description: 'Desc',
            sourceDocumentId: 'doc1',
          ),
        ],
        relationships: [
          const Relationship(
            id: 'r1',
            fromConceptId: 'c1',
            toConceptId: 'c1',
            label: 'self',
          ),
        ],
        conceptSchedules: [testSchedule(conceptId: 'c1')],
      );

      final container = ProviderContainer(
        overrides: [
          knowledgeGraphProvider.overrideWith(
            () => _PreloadedGraphNotifier(graph),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(knowledgeGraphProvider.future);

      var structureChanges = 0;
      container.listen(graphStructureProvider, (_, _) => structureChanges++);
      final before = container.read(graphStructureProvider);
      expect(before, isNotNull);

      // setGraph takes the same path as updateConceptSchedule and
      // recordConceptMeetings, without repository I/O.
      final notifier = container.read(knowledgeGraphProvider.notifier);
      final full = container.read(knowledgeGraphProvider).value!;
      final reviewed = full
          .scheduleOf('c1')!
          .withReview(FsrsRating.good, now: DateTime.utc(2026, 2, 21));
      notifier.setGraph(full.withConceptSchedule(reviewed));
      notifier.setGraph(
        container.read(knowledgeGraphProvider).value!.withConceptMeetings([
          testMeeting('c1'),
        ]),
      );

      final latest = container.read(knowledgeGraphProvider).value!;
      expect(latest.scheduleOf('c1'), reviewed);
      expect(latest.metConceptIds, {'c1'});

      expect(structureChanges, 0);
      expect(container.read(graphStructureProvider), same(before));
    });
  });
}

class _PreloadedGraphNotifier extends KnowledgeGraphNotifier {
  _PreloadedGraphNotifier(this._initial);

  final KnowledgeGraph _initial;

  @override
  Future<KnowledgeGraph> build() async => _initial;
}
