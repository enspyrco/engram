import '../models/concept.dart';
import '../models/knowledge_graph.dart';
import 'graph_analyzer.dart';

const maxSessionSize = 20;

/// Returns the unlocked concepts due for review, foundational concepts
/// first, then new concepts, then oldest-due, capped at [maxConcepts]
/// (defaults to [maxSessionSize], pass `null` for no cap).
///
/// A new concept (no schedule yet) is due. When [collectionId] is set, only
/// concepts from documents in that collection are included; unlocking stays
/// graph-wide. When [topicDocumentIds] is set, only concepts from those
/// documents are included, taking precedence over [collectionId].
List<Concept> scheduleDueConcepts(
  KnowledgeGraph graph, {
  DateTime? now,
  int? maxConcepts = maxSessionSize,
  String? collectionId,
  Set<String>? topicDocumentIds,
}) {
  final currentTime = now ?? DateTime.now().toUtc();
  final analyzer = GraphAnalyzer(graph);

  final unlockedIds = analyzer.unlockedConcepts.toSet();
  final foundationalIds = analyzer.foundationalConcepts.toSet();

  final Set<String>? scopedDocumentIds =
      topicDocumentIds ??
      switch (collectionId) {
        final id? =>
          graph.documentMetadata
              .where((m) => m.collectionId == id)
              .map((m) => m.documentId)
              .toSet(),
        null => null,
      };

  final due =
      graph.concepts.where((concept) {
        if (!unlockedIds.contains(concept.id)) return false;
        if (scopedDocumentIds != null &&
            !scopedDocumentIds.contains(concept.sourceDocumentId)) {
          return false;
        }
        return graph.scheduleOf(concept.id)?.isDueAt(currentTime) ?? true;
      }).toList();

  // Foundational first; within a tier, new concepts, then by due date.
  due.sort((a, b) {
    final aFoundational = foundationalIds.contains(a.id);
    final bFoundational = foundationalIds.contains(b.id);
    if (aFoundational != bFoundational) {
      return aFoundational ? -1 : 1;
    }
    return switch ((graph.scheduleOf(a.id), graph.scheduleOf(b.id))) {
      (null, null) => 0,
      (null, _) => -1,
      (_, null) => 1,
      (final sa?, final sb?) => sa.nextReview.compareTo(sb.nextReview),
    };
  });

  if (maxConcepts != null && due.length > maxConcepts) {
    return due.sublist(0, maxConcepts);
  }
  return due;
}
