import 'dart:typed_data';

import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:meta/meta.dart';

import 'opening.dart';
import 'timestamped_concept.dart';

/// Phase of the narration pipeline state machine.
///
/// Flow: idle → generatingScript → synthesizingAudio → ready → playing ↔ paused → completed
/// A script with an opening also passes playing → awaitingReply → playing
/// once. Any phase may transition to error on failure.
enum NarrationPhase {
  /// No narration active.
  idle,

  /// Claude is generating the concept-annotated script.
  generatingScript,

  /// ElevenLabs is synthesizing audio with character timestamps.
  synthesizingAudio,

  /// Audio is ready to play.
  ready,

  /// Audio is currently playing.
  playing,

  /// Playback is paused.
  paused,

  /// The story has paused at its opening and waits for the learner's reply.
  awaitingReply,

  /// Playback completed naturally.
  completed,

  /// An error occurred at any stage.
  error,
}

/// Immutable state of a narration session.
///
/// Follows the same `copyWith()` pattern used by [RecommendationState].
/// Drives both audio playback and graph glow via [activeConcepts].
@immutable
class NarrationSession {
  const NarrationSession({
    this.phase = NarrationPhase.idle,
    this.scriptText = '',
    this.timestampedConcepts = const IListConst([]),
    this.audioBytes,
    this.durationSeconds = 0.0,
    this.positionSeconds = 0.0,
    this.activeConcepts = const ISetConst({}),
    this.errorMessage = '',
    this.opening,
  });

  const NarrationSession._raw({
    required this.opening,
    required this.phase,
    required this.scriptText,
    required this.timestampedConcepts,
    required this.audioBytes,
    required this.durationSeconds,
    required this.positionSeconds,
    required this.activeConcepts,
    required this.errorMessage,
  });

  /// Current phase of the narration pipeline.
  final NarrationPhase phase;

  /// The stripped (tag-free) narration script text.
  final String scriptText;

  /// Concept → time-range mappings for glow synchronization.
  final IList<TimestampedConcept> timestampedConcepts;

  /// Raw audio bytes from ElevenLabs TTS.
  final Uint8List? audioBytes;

  /// Total audio duration in seconds.
  final double durationSeconds;

  /// Current playback position in seconds.
  final double positionSeconds;

  /// Concept IDs that are currently being narrated.
  final ISet<String> activeConcepts;

  /// Error description when [phase] is [NarrationPhase.error].
  final String errorMessage;

  /// The opening the story asks before it tells, if it has one. Set with
  /// the script and kept for the session.
  final StoryOpening? opening;

  /// Create a copy with the specified fields replaced.
  NarrationSession copyWith({
    NarrationPhase? phase,
    String? scriptText,
    IList<TimestampedConcept>? timestampedConcepts,
    Uint8List? audioBytes,
    double? durationSeconds,
    double? positionSeconds,
    ISet<String>? activeConcepts,
    String? errorMessage,
    StoryOpening? opening,
  }) {
    return NarrationSession._raw(
      opening: opening ?? this.opening,
      phase: phase ?? this.phase,
      scriptText: scriptText ?? this.scriptText,
      timestampedConcepts: timestampedConcepts ?? this.timestampedConcepts,
      audioBytes: audioBytes ?? this.audioBytes,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      positionSeconds: positionSeconds ?? this.positionSeconds,
      activeConcepts: activeConcepts ?? this.activeConcepts,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }
}
