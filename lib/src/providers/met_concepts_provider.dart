import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/concept_meeting.dart';
import '../models/knowledge_graph.dart';
import 'knowledge_graph_provider.dart';

/// The ids of every concept the learner has met in a walk.
///
/// A concept opens once each of its prerequisites is in this set.
final metConceptIdsProvider = Provider<ISet<String>>((ref) {
  final meetings = ref.watch(
    knowledgeGraphProvider.select(
      (AsyncValue<KnowledgeGraph> av) => av.value?.conceptMeetings,
    ),
  );
  return {
    for (final m in meetings ?? const IListConst<ConceptMeeting>([]))
      m.conceptId,
  }.lock;
});
