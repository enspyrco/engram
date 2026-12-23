import 'package:material_ui/material_ui.dart';

import '../models/knowledge_graph.dart';
import 'graph_analyzer.dart';

/// Mastery state for a concept node, determines its color.
enum MasteryState { locked, due, learning, mastered, fading }

/// Number of days after which a mastered concept starts fading.
const fadingThresholdDays = 30;

/// Maximum days used for freshness linear decay (maps to 0.3 freshness).
const maxDecayDays = 60;

/// FSRS retrievability below which a concept is considered due for review.
const fsrsDueThreshold = 0.5;

/// FSRS retrievability at or above which a concept is considered mastered.
const fsrsMasteredThreshold = 0.85;

/// Color for each mastery state.
const masteryColors = {
  MasteryState.locked: Colors.grey,
  MasteryState.due: Colors.red,
  MasteryState.learning: Colors.amber,
  MasteryState.mastered: Colors.green,
  MasteryState.fading: Color(0xFF81C784),
};

/// Determines the mastery state of a single concept from its own FSRS
/// retrievability.
///
/// - locked → a prerequisite has not been met yet
/// - no schedule (a new concept) → due
/// - R < [fsrsDueThreshold] → due (recall probability too low)
/// - R [fsrsDueThreshold]–[fsrsMasteredThreshold] → learning
/// - R >= [fsrsMasteredThreshold] → mastered, or fading once the last review
///   is more than [fadingThresholdDays] old
MasteryState masteryStateOf(
  String conceptId,
  KnowledgeGraph graph,
  GraphAnalyzer analyzer, {
  DateTime? now,
}) {
  if (!analyzer.isConceptUnlocked(conceptId)) return MasteryState.locked;

  final schedule = graph.scheduleOf(conceptId);
  if (schedule == null) return MasteryState.due;

  final currentTime = now ?? DateTime.now().toUtc();
  final r = schedule.retrievabilityAt(currentTime);

  if (r < fsrsDueThreshold) return MasteryState.due;
  if (r < fsrsMasteredThreshold) return MasteryState.learning;

  final daysSince = currentTime.difference(schedule.lastReview).inDays;
  if (daysSince > fadingThresholdDays) return MasteryState.fading;

  return MasteryState.mastered;
}

/// Freshness of a concept: its FSRS retrievability (1.0 = just reviewed).
///
/// Returns 1.0 for a new concept, which has nothing to forget yet.
double freshnessOf(String conceptId, KnowledgeGraph graph, {DateTime? now}) {
  final schedule = graph.scheduleOf(conceptId);
  if (schedule == null) return 1.0;
  return schedule.retrievabilityAt(now ?? DateTime.now().toUtc());
}
