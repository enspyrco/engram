import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../engine/graph_analyzer.dart';
import 'knowledge_graph_provider.dart';
import 'met_concepts_provider.dart';

final graphAnalysisProvider = Provider<GraphAnalyzer?>((ref) {
  final graphAsync = ref.watch(knowledgeGraphProvider);
  final graph = graphAsync.value;
  if (graph == null || graph.concepts.isEmpty) return null;
  return GraphAnalyzer(
    graph,
    metConceptIds: ref.watch(metConceptIdsProvider).unlockView,
  );
});
