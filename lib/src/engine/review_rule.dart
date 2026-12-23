import '../models/concept_meeting.dart';
import '../models/concept_schedule.dart';
import '../models/opening.dart';

/// Whether [conceptId] has been met in any walk after its [schedule]'s last
/// review. A concept with no schedule has had no review to protect, so it
/// counts as not met since.
bool conceptMetSinceLastReview({
  required String conceptId,
  required ConceptSchedule? schedule,
  required Iterable<ConceptMeeting> meetings,
}) {
  if (schedule == null) return false;
  return meetings.any(
    (m) => m.conceptId == conceptId && m.metAt.isAfter(schedule.lastReview),
  );
}

/// What the first reply to an opening of [kind] counts as, or null when it
/// counts as nothing beyond being recorded.
///
/// It is a concept review only for an [OpeningKind.apply] opening whose
/// concept the learner has not met since its last review: a reply about a
/// concept just shown tests the last minute, not the interval FSRS
/// scheduled.
ExchangeCountsAs? exchangeCountsAs(
  OpeningKind kind, {
  required bool conceptMetSinceLastReview,
}) => switch (kind) {
  OpeningKind.apply =>
    conceptMetSinceLastReview ? null : ExchangeCountsAs.conceptReview,
  OpeningKind.explain => ExchangeCountsAs.relationEvidence,
  OpeningKind.connect || OpeningKind.notice => ExchangeCountsAs.noticing,
  OpeningKind.asking => ExchangeCountsAs.asking,
};
