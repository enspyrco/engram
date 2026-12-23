import 'dart:typed_data';

import 'package:engram/src/engine/concept_marker_parser.dart';
import 'package:engram/src/engine/timestamp_mapper.dart';
import 'package:engram/src/models/concept_meeting.dart';
import 'package:engram/src/models/knowledge_graph.dart';
import 'package:engram/src/models/narration_session.dart';
import 'package:engram/src/models/timestamped_concept.dart';
import 'package:engram/src/providers/knowledge_graph_provider.dart';
import 'package:engram/src/providers/narration_provider.dart';
import 'package:engram/src/providers/service_providers.dart';
import 'package:engram/src/services/elevenlabs_client.dart';
import 'package:engram/src/services/narration_service.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

void main() {
  group('computeActiveConcepts', () {
    // Helper: create timestamped concepts.
    final concepts = [
      const TimestampedConcept(conceptId: 'a', startTime: 0.0, endTime: 2.0),
      const TimestampedConcept(conceptId: 'b', startTime: 1.5, endTime: 4.0),
      const TimestampedConcept(conceptId: 'c', startTime: 5.0, endTime: 7.0),
    ];

    test('returns concepts active at current position', () {
      // At t=1.0, only 'a' is active (0.0–2.0)
      final result = computeActiveConcepts(concepts, 1.0);
      expect(result, equals({'a'}));
    });

    test('returns overlapping concepts', () {
      // At t=1.8, both 'a' (0.0–2.0) and 'b' (1.5–4.0) are active
      final result = computeActiveConcepts(concepts, 1.8);
      expect(result, equals({'a', 'b'}));
    });

    test('returns empty set when no concept is active', () {
      // At t=4.5, gap between 'b' (ends 4.0) and 'c' (starts 5.0)
      final result = computeActiveConcepts(concepts, 4.5);
      expect(result, isEmpty);
    });

    test('handles boundary — exact start time', () {
      final result = computeActiveConcepts(concepts, 5.0);
      expect(result, equals({'c'}));
    });

    test('handles boundary — exact end time', () {
      final result = computeActiveConcepts(concepts, 2.0);
      expect(result, contains('a'));
    });

    test('returns empty set for empty concepts list', () {
      final result = computeActiveConcepts([], 1.0);
      expect(result, isEmpty);
    });
  });

  group('NarrationSession pipeline integration', () {
    test('full pipeline: parse → map → session state', () {
      // Simulate the full pipeline without audio player.
      const annotatedText =
          '[CONCEPT:spaced-rep]Spaced repetition[/CONCEPT] is a technique '
          'that uses the [CONCEPT:forgetting-curve]forgetting curve[/CONCEPT].';

      // 1. Parse markers.
      final parseResult = parseConceptMarkers(annotatedText);
      expect(parseResult.markers, hasLength(2));
      expect(parseResult.strippedText, isNot(contains('[CONCEPT')));

      // 2. Fake character-level timing data (1 char = 0.02s).
      final charCount = parseResult.strippedText.length;
      final startTimes = List.generate(charCount, (i) => i * 0.02);
      final endTimes = List.generate(charCount, (i) => (i + 1) * 0.02);

      // 3. Map markers to timestamps.
      final timestamped = mapMarkersToTimestamps(
        markers: parseResult.markers,
        characterStartTimes: startTimes,
        characterEndTimes: endTimes,
      );
      expect(timestamped, hasLength(2));
      expect(timestamped[0].conceptId, 'spaced-rep');
      expect(timestamped[1].conceptId, 'forgetting-curve');

      // 4. Build session state.
      final session = NarrationSession(
        phase: NarrationPhase.ready,
        scriptText: parseResult.strippedText,
        timestampedConcepts: IList(timestamped),
        audioBytes: Uint8List(100), // fake audio
        durationSeconds: endTimes.last,
      );

      expect(session.phase, NarrationPhase.ready);
      expect(session.timestampedConcepts, hasLength(2));

      // 5. Compute active concepts at different positions.
      final midFirst =
          timestamped[0].startTime +
          (timestamped[0].endTime - timestamped[0].startTime) / 2;
      final activeAtMid = computeActiveConcepts(
        session.timestampedConcepts.toList(),
        midFirst,
      );
      expect(activeAtMid, contains('spaced-rep'));
    });
  });

  group('playing a script records its concepts as met', () {
    late _MockAudioPlayer player;
    late _MockNarrationService narrationService;
    late _MockElevenLabsClient ttsClient;
    late _RecordingGraphNotifier graphNotifier;
    late ProviderContainer container;

    setUpAll(() => registerFallbackValue(_FakeAudioSource()));

    setUp(() {
      player = _MockAudioPlayer();
      when(() => player.setAudioSource(any())).thenAnswer((_) async => null);
      when(() => player.positionStream).thenAnswer((_) => const Stream.empty());
      when(
        () => player.playerStateStream,
      ).thenAnswer((_) => const Stream.empty());
      when(() => player.play()).thenAnswer((_) async {});
      when(() => player.pause()).thenAnswer((_) async {});
      when(() => player.dispose()).thenAnswer((_) async {});

      narrationService = _MockNarrationService();
      when(
        () => narrationService.generateNarrationScript(
          concepts: any(named: 'concepts'),
          relationships: any(named: 'relationships'),
        ),
      ).thenAnswer(
        (_) async =>
            '[CONCEPT:spaced-rep]Spaced repetition[/CONCEPT] uses the '
            '[CONCEPT:forgetting-curve]forgetting curve[/CONCEPT], and '
            '[CONCEPT:spaced-rep]spacing[/CONCEPT] again.',
      );

      ttsClient = _MockElevenLabsClient();
      when(() => ttsClient.synthesizeWithTimestamps(any())).thenAnswer((
        invocation,
      ) async {
        final text = invocation.positionalArguments.single as String;
        return TtsResponse(
          audioBytes: Uint8List(10),
          characters: text.split(''),
          characterStartTimes: [for (var i = 0; i < text.length; i++) i * .02],
          characterEndTimes: [
            for (var i = 0; i < text.length; i++) (i + 1) * .02,
          ],
        );
      });

      graphNotifier = _RecordingGraphNotifier();
      container = ProviderContainer(
        overrides: [
          createAudioPlayerProvider.overrideWithValue(() => player),
          narrationServiceProvider.overrideWithValue(narrationService),
          elevenLabsClientProvider.overrideWithValue(ttsClient),
          knowledgeGraphProvider.overrideWith(() => graphNotifier),
        ],
      );
      addTearDown(container.dispose);
    });

    Future<NarrationNotifier> readyNarration() async {
      final notifier = container.read(narrationProvider.notifier);
      await notifier.generateNarration(
        concepts: const [],
        relationships: const [],
      );
      expect(container.read(narrationProvider).phase, NarrationPhase.ready);
      return notifier;
    }

    test('the first play records each concept once, by story', () async {
      final notifier = await readyNarration();
      expect(graphNotifier.recorded, isEmpty);

      notifier.play();

      final recorded = graphNotifier.recorded.single;
      expect(recorded.ids, {'spaced-rep', 'forgetting-curve'});
      expect(recorded.kind, ConceptMeetingKind.storyTaught);
    });

    test('pausing and playing again records nothing more', () async {
      final notifier = await readyNarration();
      notifier.play();
      notifier.pause();
      notifier.play();

      expect(graphNotifier.recorded, hasLength(1));
    });

    test('a newly generated script is recorded when it plays', () async {
      final notifier = await readyNarration();
      notifier.play();
      await notifier.generateNarration(
        concepts: const [],
        relationships: const [],
      );
      notifier.play();

      expect(graphNotifier.recorded, hasLength(2));
    });

    test('a script that never plays records nothing', () async {
      await readyNarration();
      expect(graphNotifier.recorded, isEmpty);
    });
  });
}

class _MockAudioPlayer extends Mock implements AudioPlayer {}

class _FakeAudioSource extends Fake implements AudioSource {}

class _MockNarrationService extends Mock implements NarrationService {}

class _MockElevenLabsClient extends Mock implements ElevenLabsClient {}

/// A graph notifier that records the meetings it is asked to store.
class _RecordingGraphNotifier extends KnowledgeGraphNotifier {
  final recorded = <({Set<String> ids, ConceptMeetingKind kind})>[];

  @override
  Future<KnowledgeGraph> build() async => KnowledgeGraph.empty;

  @override
  Future<void> recordConceptMeetings(
    Iterable<String> conceptIds,
    ConceptMeetingKind kind,
  ) async {
    recorded.add((ids: conceptIds.toSet(), kind: kind));
  }
}
