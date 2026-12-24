import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:meta/meta.dart';

import 'assessment.dart';
import 'opening.dart';
import 'rubric.dart';

/// The SHA-256 of the text a learner could see when they replied, so a
/// grade can be checked against its cue without storing the cue twice.
@immutable
final class VisibleTextDigest {
  const VisibleTextDigest._(this.hex);

  /// The digest of [visibleText].
  factory VisibleTextDigest.of(String visibleText) =>
      VisibleTextDigest._(sha256.convert(utf8.encode(visibleText)).toString());

  static final _shape = RegExp(r'^[0-9a-f]{64}$');

  /// Reads a digest stored as its [hex]; null unless it is 64 lowercase hex
  /// digits.
  static VisibleTextDigest? parse(String raw) =>
      _shape.hasMatch(raw) ? VisibleTextDigest._(raw) : null;

  final String hex;

  @override
  bool operator ==(Object other) =>
      other is VisibleTextDigest && other.hex == hex;

  @override
  int get hashCode => hex.hashCode;

  @override
  String toString() => hex;
}

/// One opening and the learner's first reply to it: the evidence a review
/// is built from, recorded whether or not it changes a schedule.
@immutable
final class EvidenceEvent {
  const EvidenceEvent({
    required this.id,
    required this.walkId,
    required this.position,
    required this.openingKind,
    required this.openingText,
    required this.rubric,
    required this.conceptId,
    required this.reply,
    required this.outcome,
    required this.graderVersion,
    required this.countsAs,
    required this.visibleTextDigest,
    required this.conceptMetSinceLastReview,
    required this.occurredAt,
  });

  final String id;

  /// The walk the opening was asked in, such as one played story.
  final String walkId;

  /// Where in the walk the opening sits: a character offset in a story's
  /// tag-free script.
  final int position;

  final OpeningKind openingKind;
  final String openingText;

  /// What a good reply holds, written with the opening.
  final Rubric rubric;

  /// The concept the opening is about.
  final String conceptId;

  /// The learner's first reply exactly as written; blank when they skipped.
  final AnswerText reply;

  /// What the grader made of [reply].
  final AssessmentOutcome outcome;

  /// The grader that produced [outcome], or would have for a blank reply.
  final GraderVersion graderVersion;

  /// What the exchange counts as; null when it counts as nothing beyond
  /// this record.
  final ExchangeCountsAs? countsAs;

  final VisibleTextDigest visibleTextDigest;

  /// Whether a walk had shown the concept since its last review when the
  /// opening was asked. Such a reply still counts; FSRS measures its
  /// interval from that meeting.
  final bool conceptMetSinceLastReview;

  final DateTime occurredAt;

  @override
  String toString() =>
      'EvidenceEvent($conceptId by ${openingKind.name}: '
      '${outcome.kind.name}, counts as ${countsAs?.name ?? 'nothing'})';
}
