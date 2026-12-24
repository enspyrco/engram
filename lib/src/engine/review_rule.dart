import '../models/concept_meeting.dart';
import '../models/concept_schedule.dart';
import '../models/opening.dart';

/// When [conceptId] was last met in any walk after its [schedule]'s last
/// review, or null when it hasn't been. A concept with no schedule has had
/// no review to measure from, so it is null too.
DateTime? lastMetSinceLastReview({
  required String conceptId,
  required ConceptSchedule? schedule,
  required Iterable<ConceptMeeting> meetings,
}) {
  if (schedule == null) return null;
  DateTime? latest;
  for (final m in meetings) {
    if (m.conceptId != conceptId || !m.metAt.isAfter(schedule.lastReview)) {
      continue;
    }
    if (latest == null || m.metAt.isAfter(latest)) latest = m.metAt;
  }
  return latest;
}

/// What the first reply to an opening of [kind] counts as, or null when it
/// counts as nothing beyond being recorded.
///
/// An [OpeningKind.apply] opening is always a concept review. A meeting
/// since the last review doesn't stop it counting; it moves the start of
/// the interval FSRS measures (see [ConceptSchedule.withReview]).
ExchangeCountsAs? exchangeCountsAs(OpeningKind kind) => switch (kind) {
  OpeningKind.apply => ExchangeCountsAs.conceptReview,
  OpeningKind.explain => ExchangeCountsAs.relationEvidence,
  OpeningKind.connect || OpeningKind.notice => ExchangeCountsAs.noticing,
  OpeningKind.asking => ExchangeCountsAs.asking,
};
