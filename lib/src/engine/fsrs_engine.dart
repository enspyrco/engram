import 'package:fsrs/fsrs.dart' as fsrs;

/// FSRS rating for one review (4-point scale).
enum FsrsRating {
  again,
  hard,
  good,
  easy;

  fsrs.Rating _toFsrs() {
    switch (this) {
      case FsrsRating.again:
        return fsrs.Rating.again;
      case FsrsRating.hard:
        return fsrs.Rating.hard;
      case FsrsRating.good:
        return fsrs.Rating.good;
      case FsrsRating.easy:
        return fsrs.Rating.easy;
    }
  }
}

/// The FSRS learning phase a schedule is in.
enum FsrsState {
  learning(1),
  review(2),
  relearning(3);

  const FsrsState(this.value);

  /// The FSRS state number: 1 learning, 2 review, 3 relearning.
  final int value;

  /// The state for [value], or null when it is not 1, 2 or 3.
  static FsrsState? parse(int value) {
    for (final state in values) {
      if (state.value == value) return state;
    }
    return null;
  }

  fsrs.State _toFsrs() => fsrs.State.fromValue(value);

  static FsrsState _fromFsrs(fsrs.State state) => parse(state.value)!;
}

/// Result of one FSRS review.
class FsrsResult {
  const FsrsResult({
    required this.difficulty,
    required this.stability,
    required this.fsrsState,
    required this.lapses,
    required this.intervalDays,
    required this.nextReview,
  });

  /// Difficulty (1.0-10.0). Mean-reverts over time.
  final double difficulty;

  /// Memory stability in days — the interval at which recall = 90%.
  final double stability;

  final FsrsState fsrsState;

  /// Number of times the memory lapsed (review → relearning).
  final int lapses;

  /// Scheduled interval in days.
  final int intervalDays;

  /// When the next review is due.
  final DateTime nextReview;
}

fsrs.Scheduler _scheduler(double desiredRetention) => fsrs.Scheduler(
  desiredRetention: desiredRetention,
  enableFuzzing: false,
  // Empty steps: the first review moves straight to day-based intervals.
  learningSteps: const [],
  relearningSteps: const [],
);

FsrsResult _review({
  required fsrs.Card card,
  required FsrsRating rating,
  required int lapses,
  required DateTime now,
  required double desiredRetention,
}) {
  // A lapse is an "again" while in the review state.
  final newLapses =
      (rating == FsrsRating.again && card.state == fsrs.State.review)
          ? lapses + 1
          : lapses;

  final (card: reviewedCard, reviewLog: _) = _scheduler(
    desiredRetention,
  ).reviewCard(card, rating._toFsrs(), reviewDateTime: now);

  return FsrsResult(
    difficulty: reviewedCard.difficulty!,
    stability: reviewedCard.stability!,
    fsrsState: FsrsState._fromFsrs(reviewedCard.state),
    lapses: newLapses,
    intervalDays: reviewedCard.due.difference(now).inDays,
    nextReview: reviewedCard.due,
  );
}

/// The first FSRS review of something never reviewed before.
///
/// FSRS takes the initial difficulty and stability from [rating].
FsrsResult firstReviewFsrs({
  required FsrsRating rating,
  required DateTime now,
  double desiredRetention = 0.9,
}) => _review(
  card: fsrs.Card(cardId: 0, due: now),
  rating: rating,
  lapses: 0,
  now: now,
  desiredRetention: desiredRetention,
);

/// One FSRS review step from an existing state.
///
/// Pure function: the rest of the codebase never imports `package:fsrs`.
FsrsResult reviewFsrs({
  required FsrsRating rating,
  required double difficulty,
  required double stability,
  required FsrsState fsrsState,
  required int lapses,
  required DateTime lastReview,
  required DateTime now,
  double desiredRetention = 0.9,
}) => _review(
  card: fsrs.Card(
    cardId: 0,
    state: fsrsState._toFsrs(),
    stability: stability,
    difficulty: difficulty,
    due: now,
    lastReview: lastReview,
  ),
  rating: rating,
  lapses: lapses,
  now: now,
  desiredRetention: desiredRetention,
);

/// The probability of recalling something right now.
///
/// Uses the FSRS power-law forgetting curve. Returns 0.0 if stability
/// is zero or negative.
double fsrsRetrievability({
  required double stability,
  required FsrsState fsrsState,
  required DateTime lastReview,
  required DateTime now,
}) {
  if (stability <= 0) return 0.0;

  final scheduler = fsrs.Scheduler();
  final card = fsrs.Card(
    cardId: 0,
    state: fsrsState._toFsrs(),
    stability: stability,
    difficulty: 5.0, // doesn't affect retrievability calculation
    lastReview: lastReview,
    due: now,
  );

  return scheduler.getCardRetrievability(card, currentDateTime: now);
}
