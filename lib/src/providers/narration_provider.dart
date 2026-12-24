// ignore_for_file: experimental_member_use
// just_audio's StreamAudioSource API is marked @experimental but is the only
// way to play in-memory audio without writing temp files. The alternative
// (temp file I/O for a ~1.4 MB clip) is worse for both performance and
// cleanup. This suppression is scoped to this file only.
import 'dart:async';

import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:uuid/uuid.dart';

import '../engine/concept_marker_parser.dart';
import '../engine/timestamp_mapper.dart';
import '../models/assessment.dart';
import '../models/concept_meeting.dart';
import '../models/narration_session.dart';
import '../models/opening.dart';
import '../models/timestamped_concept.dart';
import '../services/narration_service.dart';
import 'clock_provider.dart';
import 'knowledge_graph_provider.dart';
import 'opening_review_provider.dart';
import 'service_providers.dart';

/// Minimum position change (in seconds) to trigger a state update when the
/// active concept set hasn't changed. Prevents excessive rebuilds from
/// high-frequency position ticks while keeping the progress bar smooth.
const _kPositionUpdateThreshold = 0.1;

final narrationProvider = NotifierProvider<NarrationNotifier, NarrationSession>(
  NarrationNotifier.new,
);

/// Makes the audio player a narration plays through.
final createAudioPlayerProvider = Provider<AudioPlayer Function()>(
  (ref) => AudioPlayer.new,
);

/// Computes the set of concept IDs active at the given playback [position].
///
/// Extracted as a top-level pure function so it can be tested independently
/// of audio player and Riverpod machinery.
Set<String> computeActiveConcepts(
  List<TimestampedConcept> concepts,
  double position,
) {
  final active = <String>{};
  for (final tc in concepts) {
    if (tc.containsPosition(position)) {
      active.add(tc.conceptId);
    }
  }
  return active;
}

/// When the narration reaches character [position] of its script: the start
/// time of that character, or [durationSeconds] when the position is the
/// script's end.
double openingStartSeconds(
  int position,
  List<double> characterStartTimes,
  double durationSeconds,
) =>
    position < characterStartTimes.length
        ? characterStartTimes[position]
        : durationSeconds;

/// Notifier that drives the narration pipeline:
/// idle → generatingScript → synthesizingAudio → ready → playing ↔ paused → completed | error.
///
/// Follows the same state-machine pattern as [RecommendationNotifier].
///
/// This notifier lives in the global Riverpod container, so audio playback
/// continues when the user navigates away from the narration screen. This is
/// intentional — narration is background audio by design, similar to a podcast
/// player.
class NarrationNotifier extends Notifier<NarrationSession> {
  AudioPlayer? _player;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<PlayerState>? _playerStateSub;

  /// Cached `.toList()` of timestamped concepts, set once in [_preparePlayer]
  /// and reused on every position tick to avoid per-tick allocation.
  List<TimestampedConcept> _timestampedConceptsList = const [];

  /// Whether the current script's concepts have been recorded as met.
  bool _scriptMeetingsRecorded = false;

  /// This playing of the script, as a walk evidence is recorded against.
  String _walkId = '';

  /// Playback position, in seconds, where the story pauses for its opening.
  double? _openingAtSeconds;

  /// Whether the opening has been asked in this walk; it is asked once.
  bool _openingAsked = false;

  /// When the opening's concept was last met since its last review, as of
  /// the moment the opening was asked; null if it hadn't been.
  DateTime? _lastMetSinceLastReviewAtAsk;

  @override
  NarrationSession build() => const NarrationSession();

  /// Run the full narration pipeline for the given concepts.
  ///
  /// [dueConcepts] are the narrated concepts due for review, most overdue
  /// first; the story may open with the first of them.
  Future<void> generateNarration({
    required List<ConceptSummary> concepts,
    required List<RelationshipSummary> relationships,
    List<ConceptSummary> dueConcepts = const [],
  }) async {
    try {
      // Phase 1: Generate script via Claude.
      _disposePlayer();
      state = const NarrationSession(phase: NarrationPhase.generatingScript);

      final narrationService = ref.read(narrationServiceProvider);
      final generated = await narrationService.generateNarrationScript(
        concepts: concepts,
        relationships: relationships,
        dueConcepts: dueConcepts,
      );
      if (generated.rejectedOpeningCount > 0) {
        debugPrint(
          '[Narration] ${generated.rejectedOpeningCount} opening rejected; '
          'the story plays without it',
        );
      }

      // Parse markers from the annotated script.
      final parseResult = parseConceptMarkers(generated.annotatedScript);
      final opening = generated.opening;

      state = state.copyWith(
        scriptText: parseResult.strippedText,
        opening: opening,
      );

      // Phase 2: Synthesize audio via ElevenLabs.
      state = state.copyWith(phase: NarrationPhase.synthesizingAudio);

      final ttsClient = ref.read(elevenLabsClientProvider);
      final ttsResponse = await ttsClient.synthesizeWithTimestamps(
        parseResult.strippedText,
      );

      // Map character offsets to time ranges.
      final timestamped = mapMarkersToTimestamps(
        markers: parseResult.markers,
        characterStartTimes: ttsResponse.characterStartTimes,
        characterEndTimes: ttsResponse.characterEndTimes,
      );

      // Compute duration from the last character end time.
      final duration =
          ttsResponse.characterEndTimes.isNotEmpty
              ? ttsResponse.characterEndTimes.last
              : 0.0;

      // Prepare audio player.
      await _preparePlayer(ttsResponse.audioBytes);
      _timestampedConceptsList = timestamped;
      _walkId = const Uuid().v4();
      _openingAtSeconds = switch (opening) {
        final StoryOpening o => openingStartSeconds(
          o.position,
          ttsResponse.characterStartTimes,
          duration,
        ),
        null => null,
      };

      state = state.copyWith(
        phase: NarrationPhase.ready,
        timestampedConcepts: IList(timestamped),
        audioBytes: ttsResponse.audioBytes,
        durationSeconds: duration,
      );
    } catch (e) {
      state = state.copyWith(
        phase: NarrationPhase.error,
        errorMessage: e.toString(),
      );
    }
  }

  /// Start or resume audio playback.
  ///
  /// The first play of a script records each concept in it as met by a
  /// story, which opens the concepts that build on them. The opening's
  /// concept is left out: it is recorded once the learner has replied, so
  /// the walk never counts as having shown it before it was asked.
  void play() {
    if (_player == null || state.phase == NarrationPhase.awaitingReply) {
      return;
    }
    _player!.play();
    state = state.copyWith(phase: NarrationPhase.playing);
    if (!_scriptMeetingsRecorded) {
      _scriptMeetingsRecorded = true;
      final openingConceptId = state.opening?.conceptId;
      unawaited(
        ref
            .read(knowledgeGraphProvider.notifier)
            .recordConceptMeetings(
              state.timestampedConcepts
                  .map((c) => c.conceptId)
                  .where((id) => id != openingConceptId),
              ConceptMeetingKind.storyTaught,
            ),
      );
    }
  }

  /// Pause audio playback.
  void pause() {
    if (_player == null || state.phase == NarrationPhase.awaitingReply) {
      return;
    }
    _player!.pause();
    state = state.copyWith(phase: NarrationPhase.paused);
  }

  /// Takes [reply] as the learner's first reply to the opening the story
  /// is paused at, then plays on. A blank reply is a skip. Only the first
  /// reply counts: once the story plays on, later calls do nothing.
  ///
  /// The opening's concept is recorded as met now, after the reply. The
  /// reply is graded and recorded as evidence in the background.
  void replyToOpening(String reply) {
    final opening = state.opening;
    if (state.phase != NarrationPhase.awaitingReply || opening == null) {
      return;
    }
    final repliedAt = ref.read(clockProvider)();
    final answered = !AnswerText.of(reply).isBlank;
    unawaited(
      ref.read(knowledgeGraphProvider.notifier).recordConceptMeetings(
        [opening.conceptId],
        answered
            ? ConceptMeetingKind.openingAnswered
            : ConceptMeetingKind.storyTaught,
      ),
    );
    _recordReply(opening, reply, repliedAt);
    _player?.play();
    state = state.copyWith(phase: NarrationPhase.playing);
  }

  void _recordReply(StoryOpening opening, String reply, DateTime repliedAt) {
    unawaited(
      ref
          .read(openingReviewerProvider)
          .recordReply(
            walkId: _walkId,
            opening: opening,
            visibleText: opening.visibleText(state.scriptText),
            lastMetSinceLastReview: _lastMetSinceLastReviewAtAsk,
            reply: reply,
            repliedAt: repliedAt,
          )
          .then<void>(
            (_) {},
            onError: (Object e) {
              debugPrint('[Narration] Recording the reply failed: $e');
            },
          ),
    );
  }

  /// Skips the opening the story is paused at, and plays on.
  void skipOpening() => replyToOpening('');

  /// Pauses at the opening and notes when its concept was last met since
  /// its last review, before anything in this walk records it.
  void _askOpening(StoryOpening opening) {
    _openingAsked = true;
    _lastMetSinceLastReviewAtAsk = ref
        .read(openingReviewerProvider)
        .lastMetSinceLastReviewNow(opening.conceptId);
    _player?.pause();
    state = state.copyWith(phase: NarrationPhase.awaitingReply);
  }

  /// Seek to a specific [position] in the audio.
  void seek(Duration position) {
    _player?.seek(position);
  }

  /// Reset to idle state and dispose the audio player.
  ///
  /// Stopping while the opening waits for a reply records it unanswered.
  /// The story never went on to teach its concept, so no meeting is
  /// recorded.
  void reset() {
    final opening = state.opening;
    if (state.phase == NarrationPhase.awaitingReply && opening != null) {
      _recordReply(opening, '', ref.read(clockProvider)());
    }
    _disposePlayer();
    state = const NarrationSession();
  }

  /// Prepare the audio player with in-memory bytes.
  Future<void> _preparePlayer(Uint8List audioBytes) async {
    _disposePlayer();
    _player = ref.read(createAudioPlayerProvider)();
    _scriptMeetingsRecorded = false;
    _openingAsked = false;
    _lastMetSinceLastReviewAtAsk = null;

    // Load from in-memory bytes via StreamAudioSource.
    await _player!.setAudioSource(_BytesAudioSource(audioBytes));

    // Listen to position changes.
    _positionSub = _player!.positionStream.listen(_onPositionUpdate);

    // Listen to player state for completion detection.
    _playerStateSub = _player!.playerStateStream.listen(_onPlayerStateChange);
  }

  void _onPositionUpdate(Duration position) {
    final seconds = position.inMilliseconds / 1000.0;

    final opening = state.opening;
    final openingAt = _openingAtSeconds;
    if (opening != null &&
        openingAt != null &&
        !_openingAsked &&
        state.phase == NarrationPhase.playing &&
        seconds >= openingAt) {
      _askOpening(opening);
    }

    // Compute which concepts are active at this position.
    final active = computeActiveConcepts(_timestampedConceptsList, seconds);

    // Only update state when the active set or position changes meaningfully.
    final newActiveConcepts = ISet(active);
    if (newActiveConcepts != state.activeConcepts) {
      state = state.copyWith(
        positionSeconds: seconds,
        activeConcepts: newActiveConcepts,
      );
    } else if ((seconds - state.positionSeconds).abs() >
        _kPositionUpdateThreshold) {
      // Update position for progress bar even if concepts haven't changed.
      state = state.copyWith(positionSeconds: seconds);
    }
  }

  void _onPlayerStateChange(PlayerState playerState) {
    if (playerState.processingState == ProcessingState.completed) {
      state = state.copyWith(
        phase: NarrationPhase.completed,
        activeConcepts: const ISetConst({}),
      );
    }
  }

  void _disposePlayer() {
    _positionSub?.cancel();
    _positionSub = null;
    _playerStateSub?.cancel();
    _playerStateSub = null;
    _player?.dispose();
    _player = null;
    _timestampedConceptsList = const [];
    _openingAtSeconds = null;
  }
}

/// StreamAudioSource subclass that reads from in-memory bytes.
///
/// Avoids writing temp files to disk. Suitable for short narrations
/// (~90s at 128kbps ≈ 1.4 MB).
class _BytesAudioSource extends StreamAudioSource {
  _BytesAudioSource(this._bytes);

  final Uint8List _bytes;

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final effectiveStart = start ?? 0;
    final effectiveEnd = end ?? _bytes.length;

    return StreamAudioResponse(
      sourceLength: _bytes.length,
      contentLength: effectiveEnd - effectiveStart,
      offset: effectiveStart,
      stream: Stream.value(_bytes.sublist(effectiveStart, effectiveEnd)),
      contentType: 'audio/mpeg',
    );
  }
}
