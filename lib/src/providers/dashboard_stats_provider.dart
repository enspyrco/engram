import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../engine/graph_analyzer.dart';
import '../engine/mastery_state.dart';
import '../engine/scheduler.dart';
import '../models/dashboard_stats.dart';
import 'clock_provider.dart';
import 'graph_analysis_provider.dart';
import 'knowledge_graph_provider.dart';

final dashboardStatsProvider = Provider<DashboardStats>((ref) {
  final graphAsync = ref.watch(knowledgeGraphProvider);
  final graph = graphAsync.value;
  if (graph == null || graph.concepts.isEmpty) {
    return const DashboardStats();
  }

  final analyzer = ref.watch(graphAnalysisProvider) ?? GraphAnalyzer(graph);
  final now = ref.read(clockProvider)();

  var newCount = 0;
  var learningCount = 0;
  var masteredCount = 0;

  for (final concept in graph.concepts) {
    if (graph.scheduleOf(concept.id) == null) {
      newCount++;
      continue;
    }
    switch (masteryStateOf(concept.id, graph, analyzer, now: now)) {
      case MasteryState.mastered:
      case MasteryState.fading:
        masteredCount++;
      case MasteryState.locked:
      case MasteryState.due:
      case MasteryState.learning:
        learningCount++;
    }
  }

  return DashboardStats(
    documentCount: graph.documentMetadata.length,
    conceptCount: graph.concepts.length,
    relationshipCount: graph.relationships.length,
    newCount: newCount,
    learningCount: learningCount,
    masteredCount: masteredCount,
    dueCount: scheduleDueConcepts(graph, now: now, maxConcepts: null).length,
    foundationalCount: analyzer.foundationalConcepts.length,
    unlockedCount: analyzer.unlockedConcepts.length,
    lockedCount: analyzer.lockedConcepts.length,
    hasCycles: analyzer.hasCycles(),
  );
});
