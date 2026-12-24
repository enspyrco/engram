import 'package:anthropic_sdk_dart/anthropic_sdk_dart.dart' hide Rubric;
import 'package:drift/native.dart';
import 'package:engram/src/engine/fsrs_engine.dart';
import 'package:engram/src/models/assessment.dart';
import 'package:engram/src/models/concept.dart';
import 'package:engram/src/models/concept_meeting.dart';
import 'package:engram/src/models/concept_schedule.dart';
import 'package:engram/src/models/knowledge_graph.dart';
import 'package:engram/src/models/opening.dart';
import 'package:engram/src/models/relay_challenge.dart';
import 'package:engram/src/models/repair_mission.dart';
import 'package:engram/src/providers/auth_provider.dart';
import 'package:engram/src/providers/catastrophe_provider.dart';
import 'package:engram/src/providers/clock_provider.dart';
import 'package:engram/src/providers/desired_retention_provider.dart';
import 'package:engram/src/providers/graph_store_provider.dart';
import 'package:engram/src/providers/guardian_provider.dart';
import 'package:engram/src/providers/knowledge_graph_provider.dart';
import 'package:engram/src/providers/opening_review_provider.dart';
import 'package:engram/src/providers/relay_provider.dart';
import 'package:engram/src/providers/service_providers.dart';
import 'package:engram/src/providers/settings_provider.dart';
import 'package:engram/src/services/blind_assessor.dart';
import 'package:engram/src/services/narration_service.dart';
import 'package:engram/src/storage/drift/drift_graph_repository.dart';
import 'package:engram/src/storage/drift/engram_database.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/concept_schedule_helpers.dart';

class _MockMessagesResource extends Mock implements MessagesResource {}

class _MockAnthropicClient extends Fake implements AnthropicClient {
  @override
  final _MockMessagesResource messages = _MockMessagesResource();
}

class _FakeMessageCreateRequest extends Fake implements MessageCreateRequest {}

final _now = DateTime.utc(2026, 12, 23, 10);

/// A story that tells about a bakery, then turns to the learner about
/// delay before telling it.
final _generated = readOpening(
  '[CONCEPT:bakery]Mira runs a bakery[/CONCEPT] that sells out by noon. '
  '[OPENING]The [CONCEPT:delay]delay[/CONCEPT] is the lag.',
  {
    'concept_id': 'delay',
    'text': 'She bakes more each day she sells out. What happens next week?',
    'rubric': ['names the lag', 'says she overshoots'],
  },
  openingConceptId: 'delay',
);
final _opening = _generated.opening!;
const _strippedScript =
    'Mira runs a bakery that sells out by noon. The delay is the lag.';
final _visibleText = _opening.visibleText(_strippedScript);

// Tokens: 0 Bread, 1 is, 2 late, 3 so, 4 she, 5 overshoots.
const _reply = 'Bread is late so she overshoots';

Message _grading(List<Map<String, Object?>> judgements) => Message(
  id: 'msg',
  role: MessageRole.assistant,
  stopReason: StopReason.toolUse,
  content: [
    ToolUseBlock(
      id: 'tu',
      name: 'grade_answer',
      input: {
        'judgements': judgements,
        'misconceptions': <Object?>[],
        'feedback': 'Yes.',
      },
    ),
  ],
  model: GraderModel.opus55.id,
  type: 'message',
  usage: const Usage(inputTokens: 1, outputTokens: 1),
);

Map<String, Object?> _met(int index, int start, List<String> tokens) => {
  'criterion_index': index,
  'verdict': 'met',
  'evidence': {'start': start, 'tokens': tokens},
};

final _bothMet = [
  _met(0, 0, ['Bread', 'is', 'late']),
  _met(1, 4, ['she', 'overshoots']),
];

void main() {
  late _MockAnthropicClient client;
  late EngramDatabase db;
  late DriftGraphRepository repo;
  late SharedPreferences prefs;
  late _RecordingRelayNotifier relays;
  late _RecordingCatastropheNotifier catastrophe;
  late ProviderContainer container;

  setUpAll(() => registerFallbackValue(_FakeMessageCreateRequest()));

  Future<void> start({
    List<ConceptSchedule> schedules = const [],
    bool driveScheduling = false,
  }) async {
    SharedPreferences.setMockInitialValues({
      if (driveScheduling) 'grades_drive_scheduling_apply': true,
    });
    prefs = await SharedPreferences.getInstance();
    client = _MockAnthropicClient();
    db = EngramDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    repo = DriftGraphRepository(db: db);
    relays = _RecordingRelayNotifier();
    catastrophe = _RecordingCatastropheNotifier();
    final graph = KnowledgeGraph(
      concepts: [
        for (final id in ['bakery', 'delay'])
          Concept(id: id, name: id, description: '', sourceDocumentId: 'd'),
      ],
      conceptSchedules: schedules,
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        graphRepositoryProvider.overrideWithValue(repo),
        knowledgeGraphProvider.overrideWith(() => _GraphNotifier(graph)),
        blindAssessorProvider.overrideWithValue(
          BlindAssessor(apiKey: 'test', client: client, maxRetries: 0),
        ),
        desiredRetentionProvider.overrideWithValue({'delay': 0.95}),
        catastropheProvider.overrideWith(() => catastrophe),
        relayProvider.overrideWith(() => relays),
        teamRepositoryProvider.overrideWithValue(null),
        authStateProvider.overrideWith((ref) => Stream<User?>.value(null)),
        clockProvider.overrideWithValue(() => _now),
      ],
    );
    addTearDown(container.dispose);
    await container.read(knowledgeGraphProvider.future);
  }

  void gradeWith(List<Map<String, Object?>> judgements) {
    when(
      () => client.messages.create(any()),
    ).thenAnswer((_) async => _grading(judgements));
  }

  Future<void> reply(String text, {DateTime? lastMet}) => container
      .read(openingReviewerProvider)
      .recordReply(
        walkId: 'walk-1',
        opening: _opening,
        visibleText: _visibleText,
        lastMetSinceLastReview: lastMet,
        reply: text,
        repliedAt: _now,
      );

  ConceptSchedule? scheduleOfDelay() =>
      container.read(knowledgeGraphProvider).value!.scheduleOf('delay');

  group('while story grades do not drive scheduling', () {
    test('a graded reply is recorded as evidence and nothing else', () async {
      await start();
      gradeWith(_bothMet);

      await reply(_reply);

      final event = (await repo.loadEvidenceEvents()).single;
      expect(event.conceptId, 'delay');
      expect(event.walkId, 'walk-1');
      expect(event.position, _opening.position);
      expect(event.openingKind, OpeningKind.apply);
      expect(event.openingText, _opening.text);
      expect(event.rubric, _opening.rubric);
      expect(event.reply.text, _reply);
      expect(event.countsAs, ExchangeCountsAs.conceptReview);
      expect(event.conceptMetSinceLastReview, isFalse);
      expect(event.occurredAt, _now);
      expect(event.graderVersion.model, GraderModel.opus55);
      expect((event.outcome as Graded).receipt.rating, FsrsRating.good);

      expect(scheduleOfDelay(), isNull);
      expect((await repo.load()).scheduleOf('delay'), isNull);
      expect(relays.completed, isEmpty);
      expect(catastrophe.reviewed, isEmpty);
      expect(prefs.getString('last_session_date'), isNull);
    });

    test('a skip is recorded unanswered without calling the grader', () async {
      await start();

      await reply('   ');

      final event = (await repo.loadEvidenceEvents()).single;
      expect(event.outcome, isA<Unanswered>());
      expect(event.reply.text, '   ');
      verifyNever(() => client.messages.create(any()));
    });

    test('a failed grading is recorded', () async {
      await start();
      when(() => client.messages.create(any())).thenThrow(Exception('offline'));

      await reply(_reply);

      final event = (await repo.loadEvidenceEvents()).single;
      expect(
        event.outcome,
        isA<GradingFailed>().having(
          (f) => f.failure,
          'failure',
          GradingFailure.requestFailed,
        ),
      );
    });
  });

  group('while story grades drive scheduling', () {
    test('a first review writes a schedule and sets off what a review '
        'does', () async {
      await start(driveScheduling: true);
      container.read(catastropheProvider.notifier);
      catastrophe.missionOn('delay');
      gradeWith(_bothMet);

      await reply(_reply);

      final schedule = scheduleOfDelay()!;
      expect(schedule.reviewCount, 1);
      expect(schedule.lastReview, _now);
      expect(
        schedule,
        ConceptSchedule.firstReview(
          conceptId: 'delay',
          rating: FsrsRating.good,
          now: _now,
          desiredRetention: 0.95,
        ),
      );
      expect((await repo.load()).scheduleOf('delay'), schedule);
      expect(relays.completed, [schedule]);
      expect(catastrophe.reviewed, ['delay']);
      expect(prefs.getString('last_session_date'), '2026-12-23');
      expect(prefs.getInt('current_streak'), 1);
      expect((await repo.loadEvidenceEvents()), hasLength(1));
    });

    test('a later review takes the next FSRS step', () async {
      final existing = testSchedule(
        conceptId: 'delay',
        lastReview: DateTime.utc(2026, 12, 1),
        nextReview: DateTime.utc(2026, 12, 4),
      );
      await start(schedules: [existing], driveScheduling: true);
      gradeWith(_bothMet);

      await reply(_reply);

      expect(
        scheduleOfDelay(),
        existing.withReview(FsrsRating.good, now: _now, desiredRetention: .95),
      );
    });

    test('a parroted criterion counts as missed before the rating', () async {
      await start(driveScheduling: true);
      // "The delay is the lag." is not visible: the opening comes first.
      // "sells out" is, so citing it is parroting.
      gradeWith([
        _met(0, 3, ['too', 'much', 'bread']),
        _met(1, 0, ['sells', 'out,']),
      ]);

      await reply('sells out, then too much bread');

      final event = (await repo.loadEvidenceEvents()).single;
      final receipt = (event.outcome as Graded).receipt;
      expect(receipt.parroted, {1});
      expect(receipt.rating, FsrsRating.again);
      expect(scheduleOfDelay()!.reviewCount, 1);
      expect(
        scheduleOfDelay(),
        ConceptSchedule.firstReview(
          conceptId: 'delay',
          rating: FsrsRating.again,
          now: _now,
          desiredRetention: .95,
        ),
      );
    });

    test('a skip is an again', () async {
      await start(driveScheduling: true);

      await reply('');

      expect(
        scheduleOfDelay(),
        ConceptSchedule.firstReview(
          conceptId: 'delay',
          rating: FsrsRating.again,
          now: _now,
          desiredRetention: .95,
        ),
      );
    });

    test('a concept met since its last review is reviewed, measured from '
        'the meeting', () async {
      final existing = testSchedule(
        conceptId: 'delay',
        lastReview: DateTime.utc(2026, 12, 1),
        nextReview: DateTime.utc(2026, 12, 4),
      );
      final metAt = DateTime.utc(2026, 12, 22);
      await start(schedules: [existing], driveScheduling: true);
      gradeWith(_bothMet);

      await reply(_reply, lastMet: metAt);

      final event = (await repo.loadEvidenceEvents()).single;
      expect(event.countsAs, ExchangeCountsAs.conceptReview);
      expect(event.conceptMetSinceLastReview, isTrue);
      final fromMeeting = existing.withReview(
        FsrsRating.good,
        now: _now,
        lastMet: metAt,
        desiredRetention: .95,
      );
      expect(scheduleOfDelay(), fromMeeting);
      expect(
        fromMeeting.stability,
        lessThan(
          existing
              .withReview(FsrsRating.good, now: _now, desiredRetention: .95)
              .stability,
        ),
      );
    });
  });

  test('the last-met check reads the learner\'s record now', () async {
    await start(
      schedules: [
        testSchedule(conceptId: 'delay', lastReview: DateTime.utc(2026, 12)),
      ],
    );
    final reviewer = container.read(openingReviewerProvider);
    expect(reviewer.lastMetSinceLastReviewNow('delay'), isNull);

    await container.read(knowledgeGraphProvider.notifier).recordConceptMeetings(
      ['delay'],
      ConceptMeetingKind.storyTaught,
    );

    expect(reviewer.lastMetSinceLastReviewNow('delay'), _now);
  });
}

class _GraphNotifier extends KnowledgeGraphNotifier {
  _GraphNotifier(this._graph);

  final KnowledgeGraph _graph;

  @override
  Future<KnowledgeGraph> build() async => _graph;
}

class _RecordingRelayNotifier extends RelayNotifier {
  final completed = <ConceptSchedule>[];

  @override
  Future<List<RelayChallenge>> build() async => [];

  @override
  Future<void> completeLegsMasteredBy(ConceptSchedule schedule) async {
    completed.add(schedule);
  }
}

class _RecordingCatastropheNotifier extends CatastropheNotifier {
  final reviewed = <String>[];

  @override
  CatastropheState build() => CatastropheState();

  void missionOn(String conceptId) {
    state = CatastropheState(
      activeMissions: [
        RepairMission(
          id: 'mission-1',
          conceptIds: [conceptId],
          createdAt: DateTime.utc(2026, 12, 20),
        ),
      ],
    );
  }

  @override
  void recordMissionReview(String conceptId) => reviewed.add(conceptId);
}
