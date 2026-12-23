import 'package:anthropic_sdk_dart/anthropic_sdk_dart.dart';
import 'package:engram/src/engine/concept_marker_parser.dart';
import 'package:engram/src/models/opening.dart';
import 'package:engram/src/services/narration_service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

class MockMessagesResource extends Mock implements MessagesResource {}

class MockAnthropicClient extends Fake implements AnthropicClient {
  @override
  final MockMessagesResource messages = MockMessagesResource();
}

class FakeMessageCreateRequest extends Fake implements MessageCreateRequest {}

/// Helper to build a Message with a tool use block for generate_narration.
Message _narrationToolUseMessage(Map<String, dynamic> input) {
  return Message(
    id: 'msg-narr-test',
    role: MessageRole.assistant,
    stopReason: StopReason.toolUse,
    content: [
      ToolUseBlock(id: 'tu-1', name: 'generate_narration', input: input),
    ],
    model: 'claude-sonnet-4-5-20250929',
    type: 'message',
    usage: const Usage(inputTokens: 100, outputTokens: 200),
  );
}

void main() {
  late MockAnthropicClient mockClient;
  late NarrationService service;

  setUpAll(() {
    registerFallbackValue(FakeMessageCreateRequest());
  });

  setUp(() {
    mockClient = MockAnthropicClient();
    service = NarrationService(apiKey: 'test-key', client: mockClient);
  });

  group('NarrationService', () {
    test('generates annotated narration script via forced tool use', () async {
      when(() => mockClient.messages.create(any())).thenAnswer(
        (_) async => _narrationToolUseMessage({
          'annotated_script':
              '[CONCEPT:spaced-rep]Spaced repetition[/CONCEPT] is a learning '
              'technique that leverages the [CONCEPT:forgetting-curve]forgetting '
              'curve[/CONCEPT] to optimize review timing.',
        }),
      );

      final result = await service.generateNarrationScript(
        concepts: [
          const ConceptSummary(id: 'spaced-rep', name: 'Spaced Repetition'),
          const ConceptSummary(
            id: 'forgetting-curve',
            name: 'Forgetting Curve',
          ),
        ],
        relationships: [
          const RelationshipSummary(
            fromName: 'Spaced Repetition',
            toName: 'Forgetting Curve',
            label: 'leverages',
          ),
        ],
      );

      expect(result.annotatedScript, contains('[CONCEPT:spaced-rep]'));
      expect(result.annotatedScript, contains('[CONCEPT:forgetting-curve]'));
      expect(result.annotatedScript, contains('[/CONCEPT]'));
      expect(result.opening, isNull);
      expect(result.rejectedOpeningCount, 0);
    });

    test('passes concept names and relationships in prompt', () async {
      MessageCreateRequest? capturedRequest;

      when(() => mockClient.messages.create(any())).thenAnswer((
        invocation,
      ) async {
        capturedRequest =
            invocation.positionalArguments.first as MessageCreateRequest;
        return _narrationToolUseMessage({
          'annotated_script': '[CONCEPT:a]Alpha[/CONCEPT].',
        });
      });

      await service.generateNarrationScript(
        concepts: [
          const ConceptSummary(id: 'a', name: 'Alpha'),
          const ConceptSummary(id: 'b', name: 'Beta'),
        ],
        relationships: [
          const RelationshipSummary(
            fromName: 'Alpha',
            toName: 'Beta',
            label: 'enables',
          ),
        ],
      );

      expect(capturedRequest, isNotNull);
      // Verify the user message contains concept info.
      final userContent = capturedRequest!.messages.first.content;
      final text = switch (userContent) {
        TextMessageContent(text: final text) => text,
        _ => '',
      };
      expect(text, contains('Alpha'));
      expect(text, contains('Beta'));
      expect(text, contains('enables'));
    });

    test('throws NarrationException when Claude returns no tool use', () async {
      when(() => mockClient.messages.create(any())).thenAnswer(
        (_) async => const Message(
          id: 'msg-no-tool',
          role: MessageRole.assistant,
          stopReason: StopReason.endTurn,
          content: [TextBlock(text: 'Here is a narration...')],
          model: 'claude-sonnet-4-5-20250929',
          type: 'message',
          usage: Usage(inputTokens: 10, outputTokens: 10),
        ),
      );

      expect(
        () => service.generateNarrationScript(
          concepts: [const ConceptSummary(id: 'a', name: 'A')],
          relationships: [],
        ),
        throwsA(isA<NarrationException>()),
      );
    });

    test('handles empty concept list gracefully', () async {
      when(() => mockClient.messages.create(any())).thenAnswer(
        (_) async => _narrationToolUseMessage({
          'annotated_script': 'No concepts to narrate.',
        }),
      );

      final result = await service.generateNarrationScript(
        concepts: [],
        relationships: [],
      );

      expect(result.annotatedScript, 'No concepts to narrate.');
    });

    test('uses forced tool choice for generate_narration', () async {
      MessageCreateRequest? capturedRequest;

      when(() => mockClient.messages.create(any())).thenAnswer((
        invocation,
      ) async {
        capturedRequest =
            invocation.positionalArguments.first as MessageCreateRequest;
        return _narrationToolUseMessage({
          'annotated_script': '[CONCEPT:a]A[/CONCEPT].',
        });
      });

      await service.generateNarrationScript(
        concepts: [const ConceptSummary(id: 'a', name: 'A')],
        relationships: [],
      );

      expect(
        capturedRequest!.toolChoice,
        isA<ToolChoiceTool>().having(
          (c) => c.name,
          'name',
          'generate_narration',
        ),
      );
    });
  });

  group('the story asks before it tells', () {
    const told = 'The [CONCEPT:delay]delay[/CONCEPT] is the lag.';
    const before = 'Mira runs a [CONCEPT:bakery]bakery[/CONCEPT]. ';
    const script = '$before$openingTag$told';
    const due = [
      ConceptSummary(id: 'delay', name: 'Delay'),
      ConceptSummary(id: 'bakery', name: 'Bakery'),
    ];
    final rubric = ['names the lag', 'says why it overshoots'];
    Map<String, Object?> openingJson({
      String conceptId = 'delay',
      String text = 'Mira bakes more when she sells out. What happens next?',
      Object? rubric,
    }) => {'concept_id': conceptId, 'text': text, 'rubric': rubric};

    Future<GeneratedNarration> generate(
      Map<String, dynamic> input, {
      List<ConceptSummary> dueConcepts = due,
    }) {
      when(
        () => mockClient.messages.create(any()),
      ).thenAnswer((_) async => _narrationToolUseMessage(input));
      return service.generateNarrationScript(
        concepts: const [
          ConceptSummary(id: 'bakery', name: 'Bakery'),
          ConceptSummary(id: 'delay', name: 'Delay'),
        ],
        relationships: const [],
        dueConcepts: dueConcepts,
      );
    }

    test(
      'a valid opening is kept, placed before the concept is told',
      () async {
        final result = await generate({
          'annotated_script': script,
          'opening': openingJson(rubric: rubric),
        });

        final opening = result.opening!;
        expect(opening.kind, OpeningKind.apply);
        expect(opening.conceptId, 'delay');
        expect(opening.rubric.criteria, rubric);
        expect(opening.position, 'Mira runs a bakery. '.length);
        expect(result.annotatedScript, '$before$told');
        expect(result.rejectedOpeningCount, 0);
        expect(
          opening.visibleText(
            parseConceptMarkers(result.annotatedScript).strippedText,
          ),
          'Mira runs a bakery. \n${opening.text}',
        );
      },
    );

    test(
      'the prompt names the most overdue due concept to open with',
      () async {
        await generate({
          'annotated_script': script,
          'opening': openingJson(rubric: rubric),
        });

        final request =
            verify(
                  () => mockClient.messages.create(captureAny()),
                ).captured.single
                as MessageCreateRequest;
        final text = switch (request.messages.single.content) {
          TextMessageContent(text: final text) => text,
          _ => '',
        };
        expect(text, contains('Open with Delay (id: delay)'));
      },
    );

    test('with nothing due, the prompt asks for no opening', () async {
      final result = await generate({
        'annotated_script': before + told,
      }, dueConcepts: const []);

      final request =
          verify(() => mockClient.messages.create(captureAny())).captured.single
              as MessageCreateRequest;
      final text = switch (request.messages.single.content) {
        TextMessageContent(text: final text) => text,
        _ => '',
      };
      expect(text, contains('write no opening'));
      expect(result.opening, isNull);
      expect(result.rejectedOpeningCount, 0);
    });

    final malformed = <String, (String, Map<String, Object?>?)>{
      'a rubric of one criterion': (script, openingJson(rubric: ['one'])),
      'a rubric of five criteria': (
        script,
        openingJson(rubric: ['a', 'b', 'c', 'd', 'e']),
      ),
      'a blank criterion': (script, openingJson(rubric: ['names it', ' '])),
      'no rubric': (script, openingJson()),
      'blank opening text': (script, openingJson(text: '  ', rubric: rubric)),
      'another concept than the one asked for': (
        script,
        openingJson(conceptId: 'bakery', rubric: rubric),
      ),
      'no tag in the script': (before + told, openingJson(rubric: rubric)),
      'two tags in the script': (
        '$before$openingTag$told$openingTag',
        openingJson(rubric: rubric),
      ),
      'a tag after the concept is told': (
        '$before$told$openingTag',
        openingJson(rubric: rubric),
      ),
      'a tag after the concept is first mentioned': (
        '[CONCEPT:delay]Delay[/CONCEPT] first. $openingTag$told',
        openingJson(rubric: rubric),
      ),
      'a tag inside a concept marker': (
        'Mira runs a [CONCEPT:bakery]bak${openingTag}ery[/CONCEPT]. $told',
        openingJson(rubric: rubric),
      ),
      'a tag with no opening': (script, null),
    };
    for (final MapEntry(key: name, value: (annotated, opening))
        in malformed.entries) {
      test('$name drops the opening and keeps the story', () async {
        final result = await generate({
          'annotated_script': annotated,
          if (opening != null) 'opening': opening,
        });

        expect(result.opening, isNull);
        expect(result.rejectedOpeningCount, 1);
        expect(result.annotatedScript, isNot(contains(openingTag)));
        expect(
          parseConceptMarkers(
            result.annotatedScript,
          ).markers.map((m) => m.conceptId),
          contains('delay'),
        );
      });
    }

    test('an opening that is not an object is dropped', () async {
      final result = await generate({
        'annotated_script': script,
        'opening': 'Mira bakes more.',
      });
      expect(result.opening, isNull);
      expect(result.rejectedOpeningCount, 1);
    });

    test('an opening with nothing due is dropped', () async {
      final result = await generate({
        'annotated_script': script,
        'opening': openingJson(rubric: rubric),
      }, dueConcepts: const []);
      expect(result.opening, isNull);
      expect(result.rejectedOpeningCount, 1);
      expect(result.annotatedScript, '$before$told');
    });

    test('a script that is not a string is a NarrationException', () {
      expect(
        () => generate({'annotated_script': 3}),
        throwsA(isA<NarrationException>()),
      );
    });
  });
}
