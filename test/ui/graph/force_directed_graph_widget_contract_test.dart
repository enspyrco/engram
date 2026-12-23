import 'package:engram/src/engine/force_directed_layout.dart';
import 'package:engram/src/models/concept.dart';
import 'package:engram/src/models/knowledge_graph.dart';
import 'package:engram/src/models/relationship.dart';
import 'package:engram/src/ui/graph/force_directed_graph_widget.dart';
import 'package:material_ui/material_ui.dart';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import '../../helpers/concept_schedule_helpers.dart';

// ── Inline helpers ──────────────────────────────────────────────────────

/// Compute 0.97^n (for recovering initial temperature after n cooling steps).
double _pow097(int n) => math.pow(0.97, n).toDouble();

KnowledgeGraph makeGraph({int conceptCount = 3, bool withEdges = false}) {
  return KnowledgeGraph(
    concepts: List.generate(
      conceptCount,
      (i) => Concept(
        id: 'c$i',
        name: 'Concept $i',
        description: 'Description $i',
        sourceDocumentId: 'doc1',
      ),
    ),
    relationships:
        withEdges
            ? List.generate(
              conceptCount - 1,
              (i) => Relationship(
                id: 'r$i',
                fromConceptId: 'c${i + 1}',
                toConceptId: 'c$i',
                label: 'relates to',
              ),
            )
            : [],
  );
}

Widget wrapWidget(Widget widget) {
  return MaterialApp(home: Scaffold(body: widget));
}

void main() {
  group('Ticker lifecycle', () {
    testWidgets('ticker stops when layout settles (pumpAndSettle completes)', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrapWidget(
          ForceDirectedGraphWidget(
            graph: makeGraph(conceptCount: 3, withEdges: true),
          ),
        ),
      );

      // pumpAndSettle completes because the ticker stops once settled
      await tester.pumpAndSettle();
      expect(find.byType(CustomPaint), findsWidgets);
    });

    testWidgets('ticker restarts when graph changes', (tester) async {
      final graph3 = makeGraph(conceptCount: 3, withEdges: true);

      await tester.pumpWidget(
        wrapWidget(ForceDirectedGraphWidget(graph: graph3)),
      );
      await tester.pumpAndSettle();

      // Update graph with an extra node
      final graph4 = makeGraph(conceptCount: 4, withEdges: true);
      var tickedAfterUpdate = false;

      await tester.pumpWidget(
        wrapWidget(
          ForceDirectedGraphWidget(
            graph: graph4,
            onDebugTick: (_, _, _, _) {
              tickedAfterUpdate = true;
            },
          ),
        ),
      );
      await tester.pump(); // single frame triggers the restarted ticker

      expect(tickedAfterUpdate, isTrue);
      await tester.pumpAndSettle();
    });
  });

  group('onDebugTick callback', () {
    testWidgets('fires with decreasing temperature', (tester) async {
      final temps = <double>[];

      await tester.pumpWidget(
        wrapWidget(
          ForceDirectedGraphWidget(
            graph: makeGraph(conceptCount: 3, withEdges: true),
            onDebugTick: (temp, _, _, _) => temps.add(temp),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(temps.length, greaterThan(2));
      for (var i = 1; i < temps.length; i++) {
        expect(
          temps[i],
          lessThan(temps[i - 1]),
          reason: 'tick $i: ${temps[i]} should be < ${temps[i - 1]}',
        );
      }
    });

    testWidgets('reports correct pinned count after incremental update', (
      tester,
    ) async {
      final graph2 = makeGraph(conceptCount: 2, withEdges: true);

      await tester.pumpWidget(
        wrapWidget(ForceDirectedGraphWidget(graph: graph2)),
      );
      await tester.pumpAndSettle();

      // Update to 4 nodes — first 2 should be pinned as anchors
      final graph4 = makeGraph(conceptCount: 4, withEdges: true);
      int? reportedPinnedCount;

      await tester.pumpWidget(
        wrapWidget(
          ForceDirectedGraphWidget(
            graph: graph4,
            onDebugTick: (_, pinned, _, _) {
              reportedPinnedCount ??= pinned;
            },
          ),
        ),
      );
      await tester.pump();

      expect(reportedPinnedCount, 2);
      await tester.pumpAndSettle();
    });

    testWidgets('reports isSettled=true on final tick', (tester) async {
      final ticks = <(double temp, bool settled)>[];

      await tester.pumpWidget(
        wrapWidget(
          ForceDirectedGraphWidget(
            graph: makeGraph(conceptCount: 3, withEdges: true),
            onDebugTick: (temp, _, _, settled) {
              ticks.add((temp, settled));
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(ticks, isNotEmpty);
      expect(ticks.last.$2, isTrue, reason: 'final tick should report settled');
    });

    testWidgets('reports correct totalCount', (tester) async {
      int? reportedTotal;

      await tester.pumpWidget(
        wrapWidget(
          ForceDirectedGraphWidget(
            graph: makeGraph(conceptCount: 3),
            onDebugTick: (_, _, total, _) {
              reportedTotal ??= total;
            },
          ),
        ),
      );
      await tester.pump();

      expect(reportedTotal, 3);
      await tester.pumpAndSettle();
    });
  });

  group('Layout dimensions', () {
    testWidgets('default layout size is 800x600', (tester) async {
      double? firstTemp;

      await tester.pumpWidget(
        wrapWidget(
          ForceDirectedGraphWidget(
            graph: makeGraph(conceptCount: 3, withEdges: true),
            onDebugTick: (temp, _, _, _) {
              firstTemp ??= temp;
            },
          ),
        ),
      );
      await tester.pump();

      // After pre-settle (60 steps) + first tick, recover initial temp.
      // Initial = min(800,600)/6 = 100, after 61 cooling steps: 100 * 0.97^61
      final initialTemp = firstTemp! / _pow097(61);
      expect(initialTemp, closeTo(100.0, 0.5));
      await tester.pumpAndSettle();
    });

    testWidgets('custom dimensions applied', (tester) async {
      double? firstTemp;

      await tester.pumpWidget(
        wrapWidget(
          ForceDirectedGraphWidget(
            graph: makeGraph(conceptCount: 3, withEdges: true),
            layoutWidth: 1200,
            layoutHeight: 900,
            onDebugTick: (temp, _, _, _) {
              firstTemp ??= temp;
            },
          ),
        ),
      );
      await tester.pump();

      // Initial = min(1200,900)/6 = 150, after 61 cooling steps
      final initialTemp = firstTemp! / _pow097(61);
      expect(initialTemp, closeTo(150.0, 0.5));
      await tester.pumpAndSettle();
    });
  });

  group('Graph updates', () {
    testWidgets('adding a node does not crash', (tester) async {
      final graph3 = makeGraph(conceptCount: 3, withEdges: true);
      await tester.pumpWidget(
        wrapWidget(ForceDirectedGraphWidget(graph: graph3)),
      );
      await tester.pumpAndSettle();

      final graph4 = makeGraph(conceptCount: 4, withEdges: true);
      await tester.pumpWidget(
        wrapWidget(ForceDirectedGraphWidget(graph: graph4)),
      );
      await tester.pumpAndSettle();

      expect(find.byType(ForceDirectedGraphWidget), findsOneWidget);
    });

    testWidgets('removing a node does not crash', (tester) async {
      final graph3 = makeGraph(conceptCount: 3, withEdges: true);
      await tester.pumpWidget(
        wrapWidget(ForceDirectedGraphWidget(graph: graph3)),
      );
      await tester.pumpAndSettle();

      final graph2 = makeGraph(conceptCount: 2, withEdges: true);
      await tester.pumpWidget(
        wrapWidget(ForceDirectedGraphWidget(graph: graph2)),
      );
      await tester.pumpAndSettle();

      expect(find.byType(ForceDirectedGraphWidget), findsOneWidget);
    });

    testWidgets('empty graph renders', (tester) async {
      await tester.pumpWidget(
        wrapWidget(ForceDirectedGraphWidget(graph: KnowledgeGraph.empty)),
      );
      await tester.pumpAndSettle();

      expect(find.byType(CustomPaint), findsWidgets);
    });
  });

  group('Tap interaction', () {
    // Use layout dimensions larger than the auto-scaling threshold
    // (sqrt(nodeCount) * 120) so the seed layout matches the widget's layout.
    const testLayoutSize = 200.0;

    testWidgets('tapping a node shows overlay with concept name', (
      tester,
    ) async {
      // Compute where the node will settle — widget uses seed 42 internally
      // and runs 60 pre-settle steps with gravity before first paint.
      final seedLayout = ForceDirectedLayout(
        nodeCount: 1,
        edges: [],
        width: testLayoutSize,
        height: testLayoutSize,
        seed: 42,
      );
      for (var i = 0; i < 60; i++) {
        if (!seedLayout.step()) break;
      }
      final nodePos = seedLayout.positions[0];

      final graph = KnowledgeGraph(
        concepts: [
          Concept(
            id: 'c0',
            name: 'TestConcept',
            description: 'A test concept',
            sourceDocumentId: 'doc1',
          ),
        ],
        conceptSchedules: [testSchedule(conceptId: 'c0')],
      );

      await tester.pumpWidget(
        wrapWidget(
          ForceDirectedGraphWidget(
            graph: graph,
            layoutWidth: testLayoutSize,
            layoutHeight: testLayoutSize,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap at the node's layout position (relative to widget top-left).
      // With identity transform, localPosition matches content coordinates.
      final widgetTopLeft = tester.getTopLeft(
        find.byType(ForceDirectedGraphWidget),
      );
      await tester.tapAt(widgetTopLeft + nodePos);
      await tester.pumpAndSettle();

      // Overlay card shows the concept name
      expect(find.text('TestConcept'), findsOneWidget);
    });

    Future<void> tapSingleNode(
      WidgetTester tester, {
      void Function(Concept concept)? onSplitConcept,
    }) async {
      final seedLayout = ForceDirectedLayout(
        nodeCount: 1,
        edges: [],
        width: testLayoutSize,
        height: testLayoutSize,
        seed: 42,
      );
      for (var i = 0; i < 60; i++) {
        if (!seedLayout.step()) break;
      }
      final graph = KnowledgeGraph(
        concepts: [
          Concept(
            id: 'c0',
            name: 'TestConcept',
            description: 'A test concept',
            sourceDocumentId: 'doc1',
          ),
        ],
      );

      await tester.pumpWidget(
        wrapWidget(
          ForceDirectedGraphWidget(
            graph: graph,
            layoutWidth: testLayoutSize,
            layoutHeight: testLayoutSize,
            onSplitConcept: onSplitConcept,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final widgetTopLeft = tester.getTopLeft(
        find.byType(ForceDirectedGraphWidget),
      );
      await tester.tapAt(widgetTopLeft + seedLayout.positions[0]);
      await tester.pumpAndSettle();
    }

    testWidgets('the panel offers a split only when onSplitConcept is set', (
      tester,
    ) async {
      await tapSingleNode(tester);

      expect(find.text('TestConcept'), findsOneWidget);
      expect(find.text('Split into sub-concepts'), findsNothing);
    });

    testWidgets('tapping split hands the concept to onSplitConcept', (
      tester,
    ) async {
      Concept? split;
      await tapSingleNode(tester, onSplitConcept: (c) => split = c);

      await tester.tap(find.text('Split into sub-concepts'));
      await tester.pumpAndSettle();

      expect(split?.id, 'c0');
      expect(find.text('Split into sub-concepts'), findsNothing);
    });

    testWidgets('tapping empty space dismisses overlay', (tester) async {
      final seedLayout = ForceDirectedLayout(
        nodeCount: 1,
        edges: [],
        width: testLayoutSize,
        height: testLayoutSize,
        seed: 42,
      );
      for (var i = 0; i < 60; i++) {
        if (!seedLayout.step()) break;
      }
      final nodePos = seedLayout.positions[0];

      final graph = KnowledgeGraph(
        concepts: [
          Concept(
            id: 'c0',
            name: 'TestConcept',
            description: 'A test concept',
            sourceDocumentId: 'doc1',
          ),
        ],
        conceptSchedules: [testSchedule(conceptId: 'c0')],
      );

      await tester.pumpWidget(
        wrapWidget(
          ForceDirectedGraphWidget(
            graph: graph,
            layoutWidth: testLayoutSize,
            layoutHeight: testLayoutSize,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // First, show the overlay by tapping the node
      final widgetTopLeft = tester.getTopLeft(
        find.byType(ForceDirectedGraphWidget),
      );
      await tester.tapAt(widgetTopLeft + nodePos);
      await tester.pumpAndSettle();
      expect(find.text('TestConcept'), findsOneWidget);

      // Now tap empty space (top-left corner, far from node near center)
      await tester.tapAt(widgetTopLeft + const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.text('TestConcept'), findsNothing);
    });
  });
}
