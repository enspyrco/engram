import 'package:engram/src/engine/fsrs_engine.dart';
import 'package:engram/src/engine/parroting.dart';
import 'package:engram/src/models/assessment.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:test/test.dart';

final _version = (
  prompt: PromptDigest.of([1]),
  model: GraderModel.opus55,
  policy: RatingPolicy.nothingMissed,
);

const _visible =
    'Mira sells out by noon, so she bakes more.\n'
    'The bread takes a day to arrive. What happens next?';

void main() {
  // Tokens: 0 She'll, 1 bake, 2 too, 3 much, 4 because, 5 the, 6 bread,
  // 7 takes, 8 a, 9 day, 10 to, 11 arrive.
  final reply = AnswerText.of(
    "She'll bake too much because the bread takes a day to arrive.",
  );
  Span span(int start, List<String> tokens) => Span.of(reply, start, tokens)!;

  AssessmentReceipt receipt(List<CriterionJudgement> judgements) =>
      AssessmentReceipt(
        judgements: judgements.lock,
        misconceptions: const IListConst([]),
        feedback: 'ok',
        graderVersion: _version,
      );

  test('a criterion cited only with words the learner could see is '
      'overturned', () {
    final r = receipt([
      CriterionJudgement.met(
        'names the lag',
        span(6, ['bread', 'takes', 'a', 'day', 'to', 'arrive.']),
      ),
      CriterionJudgement.met(
        'says she overshoots',
        span(0, ["She'll", 'bake', 'too', 'much']),
      ),
    ]);

    expect(parrotedCriteria(r, _visible), {0});
    final checked = checkParroting(r, _visible);
    expect(checked.parroted, {0});
    expect(checked.verdicts, [CriterionVerdict.missed, CriterionVerdict.met]);
    expect(checked.rating, FsrsRating.again);
    // The grader's own judgements are kept for audit.
    expect(checked.judgements, r.judgements);
  });

  test('case and punctuation at word edges do not hide parroting', () {
    final r = receipt([
      CriterionJudgement.partial('names the lag', span(5, ['the', 'bread'])),
    ]);
    expect(parrotedCriteria(r, 'THE BREAD, it takes a while'), {0});
  });

  test('words of the learner\'s own are not overturned', () {
    final r = receipt([
      CriterionJudgement.met(
        'says she overshoots',
        span(0, ["She'll", 'bake', 'too', 'much']),
      ),
    ]);
    expect(parrotedCriteria(r, _visible), isEmpty);
    expect(checkParroting(r, _visible).rating, FsrsRating.good);
  });

  test('the visible words must be consecutive, in order', () {
    final r = receipt([
      CriterionJudgement.met('names the lag', span(7, ['takes', 'a', 'day'])),
    ]);
    expect(parrotedCriteria(r, 'a day takes'), isEmpty);
    expect(parrotedCriteria(r, 'it takes a day'), {0});
  });

  test('missed criteria cite nothing and are never overturned', () {
    final r = receipt([const CriterionJudgement.missed('names the lag')]);
    expect(parrotedCriteria(r, _visible), isEmpty);
  });
}
