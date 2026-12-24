import 'package:meta/meta.dart';

import '../engine/fsrs_engine.dart';

/// Days of FSRS stability at which a concept counts as mastered for
/// relays, guardians and friends' mastery views.
///
/// Stability of three weeks or more marks durable long-term memory
/// (roughly three successful review cycles).
const masteryUnlockDays = 21;

/// The FSRS schedule of one concept.
///
/// A schedule exists only once a concept has had a graded review, so every
/// schedule has a [lastReview]. A concept without one is new.
@immutable
final class ConceptSchedule {
  const ConceptSchedule._({
    required this.conceptId,
    required this.difficulty,
    required this.stability,
    required this.fsrsState,
    required this.lapses,
    required this.lastReview,
    required this.nextReview,
    required this.reviewCount,
  });

  /// The schedule a concept gets from its first graded review, rated
  /// [rating] at [now].
  factory ConceptSchedule.firstReview({
    required String conceptId,
    required FsrsRating rating,
    required DateTime now,
    double desiredRetention = 0.9,
  }) => ConceptSchedule._fromResult(
    conceptId,
    firstReviewFsrs(
      rating: rating,
      now: now,
      desiredRetention: desiredRetention,
    ),
    lastReview: now,
    reviewCount: 1,
  );

  factory ConceptSchedule._fromResult(
    String conceptId,
    FsrsResult result, {
    required DateTime lastReview,
    required int reviewCount,
  }) => ConceptSchedule._(
    conceptId: conceptId,
    difficulty: result.difficulty,
    stability: result.stability,
    fsrsState: result.fsrsState,
    lapses: result.lapses,
    lastReview: lastReview,
    nextReview: result.nextReview,
    reviewCount: reviewCount,
  );

  /// Reads a schedule from [toJson]'s shape; throws [FormatException] when
  /// the JSON does not hold a valid schedule.
  factory ConceptSchedule.fromJson(Map<String, dynamic> json) {
    final schedule = switch ((
      json['conceptId'],
      json['difficulty'],
      json['stability'],
      json['fsrsState'],
      json['lapses'],
      json['lastReview'],
      json['nextReview'],
      json['reviewCount'],
    )) {
      (
        final String conceptId,
        final num difficulty,
        final num stability,
        final int fsrsState,
        final int lapses,
        final String lastReview,
        final String nextReview,
        final int reviewCount,
      ) =>
        switch ((
          DateTime.tryParse(lastReview),
          DateTime.tryParse(nextReview),
        )) {
          (final DateTime last, final DateTime next) => parse(
            conceptId: conceptId,
            difficulty: difficulty.toDouble(),
            stability: stability.toDouble(),
            fsrsState: fsrsState,
            lapses: lapses,
            lastReview: last,
            nextReview: next,
            reviewCount: reviewCount,
          ),
          _ => null,
        },
      _ => null,
    };
    if (schedule == null) {
      throw FormatException('Not a concept schedule: $json');
    }
    return schedule;
  }

  /// Reads a schedule back from storage or JSON; null when any field is
  /// missing or out of range.
  static ConceptSchedule? parse({
    required String conceptId,
    required double difficulty,
    required double stability,
    required int fsrsState,
    required int lapses,
    required DateTime lastReview,
    required DateTime nextReview,
    required int reviewCount,
  }) {
    final state = FsrsState.parse(fsrsState);
    if (state == null ||
        conceptId.isEmpty ||
        difficulty < 1 ||
        difficulty > 10 ||
        stability <= 0 ||
        lapses < 0 ||
        reviewCount < 1) {
      return null;
    }
    return ConceptSchedule._(
      conceptId: conceptId,
      difficulty: difficulty,
      stability: stability,
      fsrsState: state,
      lapses: lapses,
      lastReview: lastReview,
      nextReview: nextReview,
      reviewCount: reviewCount,
    );
  }

  final String conceptId;

  /// FSRS difficulty (1.0-10.0), set by the first rating and mean-reverting.
  final double difficulty;

  /// FSRS stability in days: the interval at which recall is 90%.
  final double stability;

  final FsrsState fsrsState;

  /// Times the concept lapsed from review into relearning.
  final int lapses;

  final DateTime lastReview;
  final DateTime nextReview;

  /// Graded reviews so far, at least one.
  final int reviewCount;

  /// Whether stability has reached [masteryUnlockDays].
  bool get isMasteredForUnlock => stability >= masteryUnlockDays;

  /// Whether a review is due at [now].
  bool isDueAt(DateTime now) => !nextReview.isAfter(now);

  /// The probability of recalling this concept at [now].
  double retrievabilityAt(DateTime now) => fsrsRetrievability(
    stability: stability,
    fsrsState: fsrsState,
    lastReview: lastReview,
    now: now,
  );

  /// This schedule after one more FSRS step, rated [rating] at [now].
  ///
  /// [lastMet] is when a walk last showed the concept, if that was after
  /// [lastReview]. FSRS then measures the interval from that meeting, so a
  /// reply soon after one barely moves stability.
  ConceptSchedule withReview(
    FsrsRating rating, {
    required DateTime now,
    DateTime? lastMet,
    double desiredRetention = 0.9,
  }) => ConceptSchedule._fromResult(
    conceptId,
    reviewFsrs(
      rating: rating,
      difficulty: difficulty,
      stability: stability,
      fsrsState: fsrsState,
      lapses: lapses,
      lastReview:
          lastMet != null && lastMet.isAfter(lastReview) ? lastMet : lastReview,
      now: now,
      desiredRetention: desiredRetention,
    ),
    lastReview: now,
    reviewCount: reviewCount + 1,
  );

  Map<String, dynamic> toJson() => {
    'conceptId': conceptId,
    'difficulty': difficulty,
    'stability': stability,
    'fsrsState': fsrsState.value,
    'lapses': lapses,
    'lastReview': lastReview.toIso8601String(),
    'nextReview': nextReview.toIso8601String(),
    'reviewCount': reviewCount,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ConceptSchedule &&
          other.conceptId == conceptId &&
          other.difficulty == difficulty &&
          other.stability == stability &&
          other.fsrsState == fsrsState &&
          other.lapses == lapses &&
          other.lastReview == lastReview &&
          other.nextReview == nextReview &&
          other.reviewCount == reviewCount;

  @override
  int get hashCode => Object.hash(
    conceptId,
    difficulty,
    stability,
    fsrsState,
    lapses,
    lastReview,
    nextReview,
    reviewCount,
  );

  @override
  String toString() =>
      'ConceptSchedule($conceptId: stability $stability, '
      'next $nextReview)';
}
