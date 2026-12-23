import 'package:engram/src/engine/fsrs_engine.dart';
import 'package:engram/src/models/concept_meeting.dart';
import 'package:engram/src/models/concept_schedule.dart';

/// Creates a test [ConceptSchedule] with sensible defaults: a concept in the
/// learning state, reviewed once on 2026-02-19 and due on 2026-02-20.
ConceptSchedule testSchedule({
  String conceptId = 'c1',
  double difficulty = 5.0,
  double stability = 3.26,
  FsrsState fsrsState = FsrsState.learning,
  int lapses = 0,
  DateTime? lastReview,
  DateTime? nextReview,
  int reviewCount = 1,
}) {
  return ConceptSchedule.parse(
    conceptId: conceptId,
    difficulty: difficulty,
    stability: stability,
    fsrsState: fsrsState.value,
    lapses: lapses,
    lastReview: lastReview ?? DateTime.utc(2026, 2, 19),
    nextReview: nextReview ?? DateTime.utc(2026, 2, 20),
    reviewCount: reviewCount,
  )!;
}

/// Creates a schedule in the FSRS review state with stability past
/// [masteryUnlockDays], so it counts as mastered for unlock.
ConceptSchedule masteredSchedule({
  String conceptId = 'c1',
  DateTime? lastReview,
  DateTime? nextReview,
  int reviewCount = 5,
}) => testSchedule(
  conceptId: conceptId,
  stability: 25.0,
  fsrsState: FsrsState.review,
  lastReview: lastReview ?? DateTime.utc(2026, 2, 20),
  nextReview: nextReview ?? DateTime.utc(2026, 3, 20),
  reviewCount: reviewCount,
);

/// Creates a meeting of [conceptId], by a story unless [kind] says otherwise.
ConceptMeeting testMeeting(
  String conceptId, {
  String? id,
  DateTime? metAt,
  ConceptMeetingKind kind = ConceptMeetingKind.storyTaught,
}) => ConceptMeeting(
  id: id ?? 'meeting-$conceptId',
  conceptId: conceptId,
  metAt: metAt ?? DateTime.utc(2026, 2, 19),
  kind: kind,
);

/// Meetings for each of [conceptIds].
List<ConceptMeeting> testMeetings(Iterable<String> conceptIds) => [
  for (final id in conceptIds) testMeeting(id),
];
