import 'package:engram/src/engine/fsrs_engine.dart';
import 'package:engram/src/engine/graph_analyzer.dart';
import 'package:engram/src/engine/mastery_state.dart';
import 'package:engram/src/models/concept.dart';
import 'package:engram/src/models/concept_schedule.dart';
import 'package:engram/src/models/knowledge_graph.dart';
import 'package:engram/src/models/relationship.dart';
import 'package:material_ui/material_ui.dart';
import 'package:test/test.dart';

import '../helpers/concept_schedule_helpers.dart';

final _now = DateTime.utc(2026, 3, 1);

Concept _concept(String id) =>
    Concept(id: id, name: id, description: 'D', sourceDocumentId: 'doc1');

/// A schedule for 'c1' with [stability], last reviewed [daysAgo] before
/// [_now].
ConceptSchedule _reviewed({required double stability, required int daysAgo}) =>
    testSchedule(
      conceptId: 'c1',
      stability: stability,
      fsrsState: FsrsState.review,
      lastReview: _now.subtract(Duration(days: daysAgo)),
      nextReview: _now,
    );

MasteryState _stateOf(KnowledgeGraph graph, [String id = 'c1']) =>
    masteryStateOf(id, graph, GraphAnalyzer(graph), now: _now);

KnowledgeGraph _single(ConceptSchedule? schedule) => KnowledgeGraph(
  concepts: [_concept('c1')],
  conceptSchedules: [if (schedule != null) schedule],
);

void main() {
  group('masteryStateOf', () {
    test('locked while a prerequisite has not been met', () {
      final graph = KnowledgeGraph(
        concepts: [_concept('prereq'), _concept('dep')],
        relationships: [
          const Relationship(
            id: 'r1',
            fromConceptId: 'dep',
            toConceptId: 'prereq',
            label: 'depends on',
          ),
        ],
        conceptSchedules: [masteredSchedule(conceptId: 'prereq')],
      );
      expect(_stateOf(graph, 'dep'), MasteryState.locked);
    });

    test('not locked once the prerequisite has been met', () {
      final graph = KnowledgeGraph(
        concepts: [_concept('prereq'), _concept('dep')],
        relationships: [
          const Relationship(
            id: 'r1',
            fromConceptId: 'dep',
            toConceptId: 'prereq',
            label: 'depends on',
          ),
        ],
        conceptMeetings: testMeetings(['prereq']),
      );
      expect(_stateOf(graph, 'dep'), MasteryState.due);
    });

    test('a new concept (no schedule) is due, not mastered', () {
      expect(_stateOf(_single(null)), MasteryState.due);
    });

    test('due when retrievability < 0.5', () {
      final schedule = _reviewed(stability: 0.1, daysAgo: 100);
      expect(schedule.retrievabilityAt(_now), lessThan(fsrsDueThreshold));
      expect(_stateOf(_single(schedule)), MasteryState.due);
    });

    test('learning when retrievability is between 0.5 and 0.85', () {
      final schedule = _reviewed(stability: 10, daysAgo: 30);
      final r = schedule.retrievabilityAt(_now);
      expect(r, greaterThanOrEqualTo(fsrsDueThreshold));
      expect(r, lessThan(fsrsMasteredThreshold));
      expect(_stateOf(_single(schedule)), MasteryState.learning);
    });

    test('mastered when retrievability >= 0.85 and recently reviewed', () {
      final schedule = _reviewed(stability: 100, daysAgo: 2);
      expect(
        schedule.retrievabilityAt(_now),
        greaterThanOrEqualTo(fsrsMasteredThreshold),
      );
      expect(_stateOf(_single(schedule)), MasteryState.mastered);
    });

    test('fading when mastered but last reviewed over 30 days ago', () {
      final schedule = _reviewed(stability: 1000, daysAgo: 45);
      expect(_stateOf(_single(schedule)), MasteryState.fading);
    });

    test('reads only the concept’s own schedule', () {
      final graph = KnowledgeGraph(
        concepts: [_concept('c1'), _concept('c2')],
        conceptSchedules: [masteredSchedule(conceptId: 'c2', lastReview: _now)],
      );
      expect(_stateOf(graph, 'c1'), MasteryState.due);
      expect(_stateOf(graph, 'c2'), MasteryState.mastered);
    });
  });

  group('freshnessOf', () {
    test('1.0 for a new concept', () {
      expect(freshnessOf('c1', _single(null), now: _now), 1.0);
    });

    test('close to 1.0 when just reviewed', () {
      final schedule = _reviewed(stability: 10, daysAgo: 0);
      expect(freshnessOf('c1', _single(schedule), now: _now), closeTo(1, .01));
    });

    test('is the concept’s retrievability', () {
      final schedule = _reviewed(stability: 10, daysAgo: 30);
      expect(
        freshnessOf('c1', _single(schedule), now: _now),
        schedule.retrievabilityAt(_now),
      );
    });

    test('falls as time passes', () {
      final recent = freshnessOf(
        'c1',
        _single(_reviewed(stability: 10, daysAgo: 5)),
        now: _now,
      );
      final old = freshnessOf(
        'c1',
        _single(_reviewed(stability: 10, daysAgo: 60)),
        now: _now,
      );
      expect(old, lessThan(recent));
    });
  });

  test('masteryColors has all five states', () {
    expect(masteryColors.keys, containsAll(MasteryState.values));
    expect(masteryColors[MasteryState.locked], Colors.grey);
  });
}
