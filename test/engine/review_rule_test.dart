import 'package:engram/src/engine/review_rule.dart';
import 'package:engram/src/models/opening.dart';
import 'package:test/test.dart';

import '../helpers/concept_schedule_helpers.dart';

void main() {
  group('conceptMetSinceLastReview', () {
    final lastReview = DateTime.utc(2026, 12, 1);
    final schedule = testSchedule(conceptId: 'delay', lastReview: lastReview);

    test('a concept with no schedule counts as not met since', () {
      expect(
        conceptMetSinceLastReview(
          conceptId: 'delay',
          schedule: null,
          meetings: [testMeeting('delay', metAt: DateTime.utc(2026, 12, 20))],
        ),
        isFalse,
      );
    });

    test('a meeting after the last review is met since', () {
      expect(
        conceptMetSinceLastReview(
          conceptId: 'delay',
          schedule: schedule,
          meetings: [testMeeting('delay', metAt: DateTime.utc(2026, 12, 2))],
        ),
        isTrue,
      );
    });

    test('meetings before or at the last review are not', () {
      expect(
        conceptMetSinceLastReview(
          conceptId: 'delay',
          schedule: schedule,
          meetings: [
            testMeeting('delay', id: 'm1', metAt: DateTime.utc(2026, 11, 30)),
            testMeeting('delay', id: 'm2', metAt: lastReview),
          ],
        ),
        isFalse,
      );
    });

    test('meetings of other concepts do not count', () {
      expect(
        conceptMetSinceLastReview(
          conceptId: 'delay',
          schedule: schedule,
          meetings: [testMeeting('stock', metAt: DateTime.utc(2026, 12, 20))],
        ),
        isFalse,
      );
    });
  });

  group('exchangeCountsAs', () {
    test('an apply opening on a concept not met since is a review', () {
      expect(
        exchangeCountsAs(OpeningKind.apply, conceptMetSinceLastReview: false),
        ExchangeCountsAs.conceptReview,
      );
    });

    test('an apply opening on a concept met since counts as nothing', () {
      expect(
        exchangeCountsAs(OpeningKind.apply, conceptMetSinceLastReview: true),
        isNull,
      );
    });

    test('no other kind is a concept review', () {
      for (final kind in OpeningKind.values.where(
        (k) => k != OpeningKind.apply,
      )) {
        for (final metSince in [true, false]) {
          expect(
            exchangeCountsAs(kind, conceptMetSinceLastReview: metSince),
            isNot(ExchangeCountsAs.conceptReview),
            reason: '${kind.name}, met since: $metSince',
          );
        }
      }
    });

    test('the other kinds count as what they hide', () {
      expect(
        exchangeCountsAs(OpeningKind.explain, conceptMetSinceLastReview: false),
        ExchangeCountsAs.relationEvidence,
      );
      expect(
        exchangeCountsAs(OpeningKind.connect, conceptMetSinceLastReview: false),
        ExchangeCountsAs.noticing,
      );
      expect(
        exchangeCountsAs(OpeningKind.asking, conceptMetSinceLastReview: false),
        ExchangeCountsAs.asking,
      );
    });
  });
}
