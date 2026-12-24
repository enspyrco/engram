import 'package:engram/src/engine/fsrs_engine.dart';
import 'package:engram/src/models/concept_meeting.dart';
import 'package:engram/src/models/concept_schedule.dart';
import 'package:test/test.dart';

import '../helpers/concept_schedule_helpers.dart';

void main() {
  final now = DateTime.utc(2026, 3, 1);

  group('ConceptSchedule.firstReview', () {
    test('starts from the rating at the time of the review', () {
      final schedule = ConceptSchedule.firstReview(
        conceptId: 'c1',
        rating: FsrsRating.good,
        now: now,
      );
      expect(schedule.conceptId, 'c1');
      expect(schedule.lastReview, now);
      expect(schedule.nextReview.isAfter(now), isTrue);
      expect(schedule.reviewCount, 1);
      expect(schedule.lapses, 0);
      expect(schedule.difficulty, inInclusiveRange(1, 10));
      expect(schedule.stability, greaterThan(0));
    });

    test('a better first rating gives a longer stability and lower '
        'difficulty', () {
      ConceptSchedule first(FsrsRating rating) => ConceptSchedule.firstReview(
        conceptId: 'c1',
        rating: rating,
        now: now,
      );
      final again = first(FsrsRating.again);
      final easy = first(FsrsRating.easy);
      expect(easy.stability, greaterThan(again.stability));
      expect(easy.difficulty, lessThan(again.difficulty));
    });

    test('a first review is not mastered for unlock', () {
      final schedule = ConceptSchedule.firstReview(
        conceptId: 'c1',
        rating: FsrsRating.good,
        now: now,
      );
      expect(schedule.isMasteredForUnlock, isFalse);
    });
  });

  group('withReview', () {
    final first = ConceptSchedule.firstReview(
      conceptId: 'c1',
      rating: FsrsRating.good,
      now: now,
    );

    test('applies one FSRS step and counts the review', () {
      final later = first.nextReview;
      final next = first.withReview(FsrsRating.good, now: later);
      expect(next.conceptId, 'c1');
      expect(next.lastReview, later);
      expect(next.reviewCount, 2);
      expect(next.stability, greaterThan(first.stability));
      expect(next.nextReview.isAfter(later), isTrue);
    });

    test('matches reviewFsrs on the same state', () {
      final later = first.nextReview;
      final result = reviewFsrs(
        rating: FsrsRating.hard,
        difficulty: first.difficulty,
        stability: first.stability,
        fsrsState: first.fsrsState,
        lapses: first.lapses,
        lastReview: first.lastReview,
        now: later,
      );
      final next = first.withReview(FsrsRating.hard, now: later);
      expect(next.difficulty, result.difficulty);
      expect(next.stability, result.stability);
      expect(next.fsrsState, result.fsrsState);
      expect(next.nextReview, result.nextReview);
    });

    test('"again" in the review state is a lapse', () {
      final reviewing = testSchedule(
        stability: 30,
        fsrsState: FsrsState.review,
        lastReview: now,
      );
      final lapsed = reviewing.withReview(
        FsrsRating.again,
        now: now.add(const Duration(days: 30)),
      );
      expect(lapsed.lapses, 1);
      expect(lapsed.stability, lessThan(reviewing.stability));
    });

    group('measured from a meeting', () {
      final reviewing = testSchedule(
        stability: 10,
        fsrsState: FsrsState.review,
        lastReview: now,
      );
      final at = now.add(const Duration(days: 20));
      ConceptSchedule reviewed({DateTime? lastMet}) =>
          reviewing.withReview(FsrsRating.good, now: at, lastMet: lastMet);

      test('a meeting after the last review starts the interval', () {
        final metAt = now.add(const Duration(days: 19));
        final result = reviewFsrs(
          rating: FsrsRating.good,
          difficulty: reviewing.difficulty,
          stability: reviewing.stability,
          fsrsState: reviewing.fsrsState,
          lapses: reviewing.lapses,
          lastReview: metAt,
          now: at,
        );
        final next = reviewed(lastMet: metAt);
        expect(next.stability, result.stability);
        expect(next.nextReview, result.nextReview);
        expect(next.lastReview, at);
      });

      test('a recent meeting gives less stability than none', () {
        expect(
          reviewed(lastMet: now.add(const Duration(days: 19))).stability,
          lessThan(reviewed().stability),
        );
      });

      test('a meeting before the last review is ignored', () {
        expect(
          reviewed(lastMet: now.subtract(const Duration(days: 3))),
          reviewed(),
        );
      });
    });
  });

  group('isMasteredForUnlock and isDueAt', () {
    test('mastered once stability reaches masteryUnlockDays', () {
      expect(
        testSchedule(stability: masteryUnlockDays - 0.1).isMasteredForUnlock,
        isFalse,
      );
      expect(
        testSchedule(
          stability: masteryUnlockDays.toDouble(),
        ).isMasteredForUnlock,
        isTrue,
      );
    });

    test('due at and after nextReview', () {
      final schedule = testSchedule(nextReview: now);
      expect(schedule.isDueAt(now.subtract(const Duration(days: 1))), isFalse);
      expect(schedule.isDueAt(now), isTrue);
      expect(schedule.isDueAt(now.add(const Duration(days: 1))), isTrue);
    });
  });

  group('parse', () {
    ConceptSchedule? parse({
      String conceptId = 'c1',
      double difficulty = 5,
      double stability = 3,
      int fsrsState = 2,
      int lapses = 0,
      int reviewCount = 1,
    }) => ConceptSchedule.parse(
      conceptId: conceptId,
      difficulty: difficulty,
      stability: stability,
      fsrsState: fsrsState,
      lapses: lapses,
      lastReview: now,
      nextReview: now,
      reviewCount: reviewCount,
    );

    test('accepts a valid schedule', () {
      expect(parse()?.fsrsState, FsrsState.review);
    });

    test('rejects an unknown FSRS state', () {
      expect(parse(fsrsState: 0), isNull);
      expect(parse(fsrsState: 4), isNull);
    });

    test('rejects out-of-range numbers', () {
      expect(parse(conceptId: ''), isNull);
      expect(parse(difficulty: 0.5), isNull);
      expect(parse(difficulty: 10.5), isNull);
      expect(parse(stability: 0), isNull);
      expect(parse(lapses: -1), isNull);
      expect(parse(reviewCount: 0), isNull);
    });
  });

  group('JSON', () {
    test('round-trips through toJson and fromJson', () {
      final schedule = ConceptSchedule.firstReview(
        conceptId: 'c1',
        rating: FsrsRating.good,
        now: now,
      ).withReview(FsrsRating.easy, now: now.add(const Duration(days: 3)));
      expect(ConceptSchedule.fromJson(schedule.toJson()), schedule);
    });

    test('fromJson throws FormatException on an invalid schedule', () {
      final json = testSchedule().toJson()..['fsrsState'] = 9;
      expect(() => ConceptSchedule.fromJson(json), throwsFormatException);
      final missing = testSchedule().toJson()..remove('lastReview');
      expect(() => ConceptSchedule.fromJson(missing), throwsFormatException);
    });
  });

  group('ConceptMeeting', () {
    test('round-trips through toJson and fromJson', () {
      final meeting = testMeeting(
        'c1',
        kind: ConceptMeetingKind.openingAnswered,
      );
      expect(ConceptMeeting.fromJson(meeting.toJson()), meeting);
    });

    test('fromJson rejects a kind this version does not know', () {
      final json = testMeeting('c1').toJson()..['kind'] = 'dreamt';
      expect(() => ConceptMeeting.fromJson(json), throwsFormatException);
    });

    test('ConceptMeetingKind.parse reads names and rejects others', () {
      for (final kind in ConceptMeetingKind.values) {
        expect(ConceptMeetingKind.parse(kind.name), kind);
      }
      expect(ConceptMeetingKind.parse('dreamt'), isNull);
    });
  });
}
