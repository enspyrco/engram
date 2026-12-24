import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../engine/fsrs_engine.dart';
import '../engine/parroting.dart';
import '../engine/review_rule.dart';
import '../engine/streak.dart';
import '../models/assessment.dart';
import '../models/concept_schedule.dart';
import '../models/evidence_event.dart';
import '../models/opening.dart';
import 'auth_provider.dart';
import 'catastrophe_provider.dart';
import 'clock_provider.dart';
import 'desired_retention_provider.dart';
import 'graph_store_provider.dart';
import 'guardian_provider.dart';
import 'knowledge_graph_provider.dart';
import 'relay_provider.dart';
import 'service_providers.dart';
import 'settings_provider.dart';

final openingReviewerProvider = Provider<OpeningReviewer>(OpeningReviewer.new);

/// Turns the learner's first reply to an opening into evidence, and, while
/// the opening's kind has grades driving scheduling, into a review.
class OpeningReviewer {
  OpeningReviewer(this._ref);

  final Ref _ref;

  /// When [conceptId] was last met in a walk since its last review, as the
  /// learner's record stands now, or null if it hasn't been. Read when the
  /// opening is asked, before the opening's own meeting is recorded.
  DateTime? lastMetSinceLastReviewNow(String conceptId) {
    final graph = _ref.read(knowledgeGraphProvider).value;
    return lastMetSinceLastReview(
      conceptId: conceptId,
      schedule: graph?.scheduleOf(conceptId),
      meetings: graph?.conceptMeetings ?? const [],
    );
  }

  /// Grades [reply], records it as an [EvidenceEvent], and applies the
  /// rating to the concept's schedule when the exchange counts as a concept
  /// review and grades of [opening]'s kind drive scheduling.
  ///
  /// [visibleText] is what the learner could see when they replied; a
  /// criterion credited only with words from it counts as missed.
  Future<EvidenceEvent> recordReply({
    required String walkId,
    required StoryOpening opening,
    required String visibleText,
    required DateTime? lastMetSinceLastReview,
    required String reply,
    required DateTime repliedAt,
  }) async {
    final answer = AnswerText.of(reply);
    final assessor = _ref.read(blindAssessorProvider);
    final outcome = switch (await assessor.assess(
      opening: opening.text,
      rubric: opening.rubric,
      production: answer,
    )) {
      Graded(:final receipt) => Graded(checkParroting(receipt, visibleText)),
      final Unanswered unanswered => unanswered,
      final GradingFailed failed => failed,
    };
    final countsAs = exchangeCountsAs(opening.kind);
    final event = EvidenceEvent(
      id: const Uuid().v4(),
      walkId: walkId,
      position: opening.position,
      openingKind: opening.kind,
      openingText: opening.text,
      rubric: opening.rubric,
      conceptId: opening.conceptId,
      reply: answer,
      outcome: outcome,
      graderVersion: assessor.graderVersion,
      countsAs: countsAs,
      visibleTextDigest: VisibleTextDigest.of(visibleText),
      conceptMetSinceLastReview: lastMetSinceLastReview != null,
      occurredAt: repliedAt,
    );

    try {
      await _ref.read(graphRepositoryProvider).addEvidenceEvent(event);
    } catch (e) {
      debugPrint('[OpeningReviewer] Storage error in recordReply: $e');
    }

    final drivesScheduling = _ref
        .read(settingsRepositoryProvider)
        .getGradesDriveScheduling(opening.kind);
    if (countsAs == ExchangeCountsAs.conceptReview && drivesScheduling) {
      await _review(
        opening.conceptId,
        outcome.scheduledRating,
        lastMet: lastMetSinceLastReview,
      );
    }
    return event;
  }

  /// Writes one FSRS step for [conceptId], measured from [lastMet] when the
  /// concept was met since its last review, then what a review sets off:
  /// relay legs, repair-mission progress and the streak.
  Future<void> _review(
    String conceptId,
    FsrsRating rating, {
    required DateTime? lastMet,
  }) async {
    final graph = _ref.read(knowledgeGraphProvider).value;
    if (graph == null) return;
    final now = _ref.read(clockProvider)();
    final retention =
        _ref.read(desiredRetentionProvider)[conceptId] ?? standardRetention;
    final schedule = switch (graph.scheduleOf(conceptId)) {
      final ConceptSchedule existing => existing.withReview(
        rating,
        now: now,
        lastMet: lastMet,
        desiredRetention: retention,
      ),
      null => ConceptSchedule.firstReview(
        conceptId: conceptId,
        rating: rating,
        now: now,
        desiredRetention: retention,
      ),
    };
    await _ref
        .read(knowledgeGraphProvider.notifier)
        .updateConceptSchedule(schedule);

    final inMission = _ref
        .read(catastropheProvider)
        .activeMissions
        .any((m) => m.conceptIds.contains(conceptId));
    if (inMission) {
      _ref.read(catastropheProvider.notifier).recordMissionReview(conceptId);
      final teamRepo = _ref.read(teamRepositoryProvider);
      final uid = _ref.read(authStateProvider).value?.uid;
      if (teamRepo != null && uid != null) {
        unawaited(teamRepo.addGloryPoints(uid, missionPoints: 1));
      }
    }

    await _ref.read(relayProvider.notifier).completeLegsMasteredBy(schedule);
    await _persistStreak(now);
  }

  Future<void> _persistStreak(DateTime now) async {
    final repo = _ref.read(settingsRepositoryProvider);
    final update = computeStreakAfterSession(
      lastSessionDateIso: repo.getLastSessionDate(),
      previousStreak: repo.getCurrentStreak(),
      previousLongest: repo.getLongestStreak(),
      now: now,
    );
    await Future.wait([
      repo.setLastSessionDate(update.lastSessionDate),
      repo.setCurrentStreak(update.currentStreak),
      repo.setLongestStreak(update.longestStreak),
    ]);
  }
}
