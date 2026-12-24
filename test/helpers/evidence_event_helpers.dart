import 'package:engram/src/models/assessment.dart';
import 'package:engram/src/models/evidence_event.dart';
import 'package:engram/src/models/opening.dart';
import 'package:engram/src/models/rubric.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';

final testGraderVersion = (
  prompt: PromptDigest.of([1, 2, 3]),
  model: GraderModel.opus55,
  policy: RatingPolicy.nothingMissed,
);

const testReplyText = 'The bread arrives  a day late, so she overshoots.';

/// A graded receipt for [testReplyText]: one criterion met, one parroted.
AssessmentReceipt testReceipt() {
  final reply = AnswerText.of(testReplyText);
  return AssessmentReceipt(
    judgements:
        [
          CriterionJudgement.met(
            'names the lag',
            Span.of(reply, 1, ['bread', 'arrives', 'a', 'day', 'late,'])!,
          ),
          CriterionJudgement.partial(
            'says what the lag causes',
            Span.of(reply, 7, ['she', 'overshoots.'])!,
          ),
        ].lock,
    misconceptions: const IListConst([]),
    feedback: 'Good, name the overshoot.',
    graderVersion: testGraderVersion,
    parroted: {0}.lock,
  );
}

/// An evidence event for an apply opening about [conceptId], graded with
/// [testReceipt] unless [outcome] says otherwise.
EvidenceEvent testEvidenceEvent({
  String id = 'e1',
  String conceptId = 'delay',
  AssessmentOutcome? outcome,
  String? reply,
  ExchangeCountsAs? countsAs = ExchangeCountsAs.conceptReview,
  bool metSince = false,
  DateTime? occurredAt,
}) => EvidenceEvent(
  id: id,
  walkId: 'walk-1',
  position: 42,
  openingKind: OpeningKind.apply,
  openingText: 'Mira bakes more when she sells out. What happens?',
  rubric: Rubric.parse(['names the lag', 'says what the lag causes'])!,
  conceptId: conceptId,
  reply: AnswerText.of(reply ?? testReplyText),
  outcome: outcome ?? Graded(testReceipt()),
  graderVersion: testGraderVersion,
  countsAs: countsAs,
  visibleTextDigest: VisibleTextDigest.of('Mira runs a bakery.\nMira bakes'),
  conceptMetSinceLastReview: metSince,
  occurredAt: occurredAt ?? DateTime.utc(2026, 12, 23, 9),
);
