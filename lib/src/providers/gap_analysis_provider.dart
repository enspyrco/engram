import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../engine/gap_analyzer.dart';
import '../models/knowledge_gap.dart';
import '../models/knowledge_graph.dart';
import 'cluster_provider.dart';
import 'graph_structure_provider.dart';
import 'knowledge_graph_provider.dart';

/// Cached gap analysis that only recomputes when the graph's structural
/// elements (concepts or relationships) change.
///
/// Watches [graphStructureProvider] plus the schedules and meetings, not the
/// full graph, so document and topic updates do NOT trigger recomputation.
final gapAnalysisProvider = Provider<List<KnowledgeGap>>((ref) {
  final structure = ref.watch(graphStructureProvider);
  if (structure == null) return [];
  final schedules = ref.watch(
    knowledgeGraphProvider.select(
      (AsyncValue<KnowledgeGraph> av) => av.value?.conceptSchedules,
    ),
  );
  final meetings = ref.watch(
    knowledgeGraphProvider.select(
      (AsyncValue<KnowledgeGraph> av) => av.value?.conceptMeetings,
    ),
  );
  final graph = KnowledgeGraph(
    concepts: structure.concepts.toList(),
    relationships: structure.relationships.toList(),
    conceptSchedules: schedules?.toList() ?? const [],
    conceptMeetings: meetings?.toList() ?? const [],
  );
  final clusters = ref.watch(clusterProvider);
  return GapAnalyzer(graph, clusters: clusters).analyze();
});
