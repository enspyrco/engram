import 'package:engram/src/engine/review_rule.dart';
import 'package:engram/src/models/opening.dart';
import 'package:test/test.dart';

import '../helpers/concept_schedule_helpers.dart';

void main() {
  group('lastMetSinceLastReview', () {
    final lastReview = DateTime.utc(2026, 12, 1);
    final schedule = testSchedule(conceptId: 'delay', lastReview: lastReview);

    test('a concept with no schedule has none', () {
      expect(
        lastMetSinceLastReview(
          conceptId: 'delay',
          schedule: null,
          meetings: [testMeeting('delay', metAt: DateTime.utc(2026, 12, 20))],
        ),
        isNull,
      );
    });

    test('is the latest meeting after the last review', () {
      expect(
        lastMetSinceLastReview(
          conceptId: 'delay',
          schedule: schedule,
          meetings: [
            testMeeting('delay', id: 'm1', metAt: DateTime.utc(2026, 12, 9)),
            testMeeting('delay', id: 'm2', metAt: DateTime.utc(2026, 12, 2)),
          ],
        ),
        DateTime.utc(2026, 12, 9),
      );
    });

    test('meetings before or at the last review do not count', () {
      expect(
        lastMetSinceLastReview(
          conceptId: 'delay',
          schedule: schedule,
          meetings: [
            testMeeting('delay', id: 'm1', metAt: DateTime.utc(2026, 11, 30)),
            testMeeting('delay', id: 'm2', metAt: lastReview),
          ],
        ),
        isNull,
      );
    });

    test('meetings of other concepts do not count', () {
      expect(
        lastMetSinceLastReview(
          conceptId: 'delay',
          schedule: schedule,
          meetings: [testMeeting('stock', metAt: DateTime.utc(2026, 12, 20))],
        ),
        isNull,
      );
    });
  });

  group('exchangeCountsAs', () {
    test('an apply opening is a concept review', () {
      expect(
        exchangeCountsAs(OpeningKind.apply),
        ExchangeCountsAs.conceptReview,
      );
    });

    test('no other kind is a concept review', () {
      for (final kind in OpeningKind.values.where(
        (k) => k != OpeningKind.apply,
      )) {
        expect(
          exchangeCountsAs(kind),
          isNot(ExchangeCountsAs.conceptReview),
          reason: kind.name,
        );
      }
    });

    test('the other kinds count as what they hide', () {
      expect(
        exchangeCountsAs(OpeningKind.explain),
        ExchangeCountsAs.relationEvidence,
      );
      expect(exchangeCountsAs(OpeningKind.connect), ExchangeCountsAs.noticing);
      expect(exchangeCountsAs(OpeningKind.notice), ExchangeCountsAs.noticing);
      expect(exchangeCountsAs(OpeningKind.asking), ExchangeCountsAs.asking);
    });
  });
}
