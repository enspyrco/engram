import 'package:anthropic_sdk_dart/anthropic_sdk_dart.dart';
import 'package:engram/src/engine/difficulty_evaluation.dart';
import 'package:engram/src/models/relationship.dart';
import 'package:engram/src/services/extraction_service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

class MockMessagesResource extends Mock implements MessagesResource {}

class MockAnthropicClient extends Fake implements AnthropicClient {
  @override
  final MockMessagesResource messages = MockMessagesResource();
}

class FakeMessageCreateRequest extends Fake implements MessageCreateRequest {}

/// Helper to build a Message with a tool use block containing the given input.
Message _toolUseMessage(
  Map<String, dynamic> input, {
  String toolName = 'extract_knowledge',
}) {
  return Message(
    id: 'msg-test',
    role: MessageRole.assistant,
    stopReason: StopReason.toolUse,
    content: [ToolUseBlock(id: 'tu-1', name: toolName, input: input)],
    model: 'claude-sonnet-4-5-20250929',
    type: 'message',
    usage: const Usage(inputTokens: 10, outputTokens: 10),
  );
}

void main() {
  late MockAnthropicClient mockClient;
  late ExtractionService service;

  setUpAll(() {
    registerFallbackValue(FakeMessageCreateRequest());
  });

  setUp(() {
    mockClient = MockAnthropicClient();
    service = ExtractionService(apiKey: 'test-key', client: mockClient);
  });

  group('ExtractionService rubrics', () {
    test('keeps valid rubrics and counts the ones it rejects', () async {
      Map<String, dynamic> item(String id, Object? rubric) => {
        'id': id,
        'conceptId': 'c1',
        'question': 'Q?',
        'answer': 'A.',
        'rubric': rubric,
      };
      when(() => mockClient.messages.create(any())).thenAnswer(
        (_) async => _toolUseMessage({
          'concepts': [
            {'id': 'c1', 'name': 'C', 'description': 'D'},
          ],
          'quizItems': [
            item('valid', ['names both terms', 'explains why']),
            item('too-many', ['a', 'b', 'c', 'd', 'e']),
            item('not-a-string', ['names both terms', 7]),
            item('absent', null),
          ],
        }),
      );

      final result = await service.extract(
        documentId: 'doc-1',
        documentTitle: 'Doc',
        documentContent: 'Content',
      );

      final byId = {for (final q in result.quizItems) q.id: q.rubric};
      expect(byId.keys, ['valid', 'too-many', 'not-a-string', 'absent']);
      expect(byId['valid']?.criteria, ['names both terms', 'explains why']);
      expect(byId['too-many'], isNull);
      expect(byId['not-a-string'], isNull);
      expect(byId['absent'], isNull);
      expect(result.rejectedRubricCount, 2);
    });

    test('sub-concept split counts rejected rubrics too', () async {
      when(() => mockClient.messages.create(any())).thenAnswer(
        (_) async => _toolUseMessage(toolName: 'suggest_sub_concepts', {
          'subConcepts': [
            {
              'id': 'parent-a',
              'name': 'A',
              'description': 'D',
              'quizItems': [
                {
                  'id': 'qa',
                  'question': 'Q?',
                  'answer': 'A.',
                  'rubric': ['names both terms', 'explains why'],
                },
                {
                  'id': 'qb',
                  'question': 'Q?',
                  'answer': 'A.',
                  'rubric': ['only one'],
                },
              ],
            },
          ],
        }),
      );

      final suggestion = await service.generateSubConcepts(
        parentConceptId: 'parent',
        parentName: 'Parent',
        parentDescription: 'D',
        quizQuestion: 'Q?',
        quizAnswer: 'A.',
        sourceDocumentId: 'doc',
      );

      final items = suggestion.entries.single.quizItems;
      expect(items.first.rubric, isNotNull);
      expect(items.last.rubric, isNull);
      expect(suggestion.rejectedRubricCount, 1);
    });
  });

  group('ExtractionService cross-document relationships', () {
    test('preserves relationships referencing existing concept IDs', () async {
      // Claude returns a concept "new-concept" and a relationship from
      // "new-concept" to "existing-concept" (which is already in the graph).
      when(() => mockClient.messages.create(any())).thenAnswer(
        (_) async => _toolUseMessage({
          'concepts': [
            {
              'id': 'new-concept',
              'name': 'New Concept',
              'description': 'A newly extracted concept',
            },
          ],
          'relationships': [
            {
              'id': 'r1',
              'fromConceptId': 'new-concept',
              'toConceptId': 'existing-concept',
              'label': 'depends on',
            },
          ],
          'quizItems': [
            {
              'id': 'q1',
              'conceptId': 'new-concept',
              'question': 'What is new concept?',
              'answer': 'A newly extracted concept.',
            },
          ],
        }),
      );

      final result = await service.extract(
        documentId: 'doc-1',
        documentTitle: 'Test Doc',
        documentContent: 'Test content',
        existingConceptIds: ['existing-concept', 'other-concept'],
      );

      expect(result.concepts, hasLength(1));
      expect(result.relationships, hasLength(1));
      expect(result.relationships.first.fromConceptId, 'new-concept');
      expect(result.relationships.first.toConceptId, 'existing-concept');
    });

    test('drops relationships referencing unknown concept IDs', () async {
      when(() => mockClient.messages.create(any())).thenAnswer(
        (_) async => _toolUseMessage({
          'concepts': [
            {'id': 'c1', 'name': 'Concept 1', 'description': 'Desc'},
          ],
          'relationships': [
            {
              'id': 'r1',
              'fromConceptId': 'c1',
              'toConceptId': 'totally-unknown',
              'label': 'depends on',
            },
          ],
          'quizItems': [],
        }),
      );

      final result = await service.extract(
        documentId: 'doc-1',
        documentTitle: 'Test Doc',
        documentContent: 'Test content',
      );

      expect(result.relationships, isEmpty);
    });

    test('allows relationships between two existing concept IDs', () async {
      // Claude might create a relationship between two concepts already in
      // the graph (neither is newly extracted in this document).
      when(() => mockClient.messages.create(any())).thenAnswer(
        (_) async => _toolUseMessage({
          'concepts': [
            {
              'id': 'new-concept',
              'name': 'New',
              'description': 'Newly extracted',
            },
          ],
          'relationships': [
            {
              'id': 'r1',
              'fromConceptId': 'existing-a',
              'toConceptId': 'existing-b',
              'label': 'related to',
            },
          ],
          'quizItems': [],
        }),
      );

      final result = await service.extract(
        documentId: 'doc-1',
        documentTitle: 'Test Doc',
        documentContent: 'Test content',
        existingConceptIds: ['existing-a', 'existing-b'],
      );

      expect(result.relationships, hasLength(1));
      expect(result.relationships.first.fromConceptId, 'existing-a');
      expect(result.relationships.first.toConceptId, 'existing-b');
    });

    test('quiz items referencing existing concepts are preserved', () async {
      when(() => mockClient.messages.create(any())).thenAnswer(
        (_) async => _toolUseMessage({
          'concepts': [],
          'relationships': [],
          'quizItems': [
            {
              'id': 'q1',
              'conceptId': 'existing-concept',
              'question': 'Review question',
              'answer': 'Review answer',
              'predictedDifficulty': 4,
            },
          ],
        }),
      );

      final result = await service.extract(
        documentId: 'doc-1',
        documentTitle: 'Test Doc',
        documentContent: 'Test content',
        existingConceptIds: ['existing-concept'],
      );

      expect(result.quizItems, hasLength(1));
      expect(result.quizItems.first.conceptId, 'existing-concept');
    });

    test('quiz items referencing unknown concepts are dropped', () async {
      when(() => mockClient.messages.create(any())).thenAnswer(
        (_) async => _toolUseMessage({
          'concepts': [
            {'id': 'c1', 'name': 'C1', 'description': 'Desc'},
          ],
          'relationships': [],
          'quizItems': [
            {
              'id': 'q1',
              'conceptId': 'c1',
              'question': 'Q valid?',
              'answer': 'Yes.',
            },
            {
              'id': 'q2',
              'conceptId': 'orphan-id',
              'question': 'Q orphan?',
              'answer': 'Should be dropped.',
            },
          ],
        }),
      );

      final result = await service.extract(
        documentId: 'doc-1',
        documentTitle: 'Test Doc',
        documentContent: 'Test content',
      );

      expect(result.quizItems, hasLength(1));
      expect(result.quizItems.first.id, 'q1');
    });

    test(
      'without existing IDs, only intra-document relationships pass',
      () async {
        when(() => mockClient.messages.create(any())).thenAnswer(
          (_) async => _toolUseMessage({
            'concepts': [
              {'id': 'c1', 'name': 'C1', 'description': 'D1'},
              {'id': 'c2', 'name': 'C2', 'description': 'D2'},
            ],
            'relationships': [
              {
                'id': 'r1',
                'fromConceptId': 'c1',
                'toConceptId': 'c2',
                'label': 'depends on',
              },
              {
                'id': 'r2',
                'fromConceptId': 'c1',
                'toConceptId': 'external',
                'label': 'related to',
              },
            ],
            'quizItems': [],
          }),
        );

        final result = await service.extract(
          documentId: 'doc-1',
          documentTitle: 'Test Doc',
          documentContent: 'Test content',
          // No existing IDs — so 'external' is unknown
        );

        expect(result.relationships, hasLength(1));
        expect(result.relationships.first.id, 'r1');
      },
    );
  });

  group('ExtractionService typed relationships', () {
    test('parses explicit type from extraction result', () async {
      when(() => mockClient.messages.create(any())).thenAnswer(
        (_) async => _toolUseMessage({
          'concepts': [
            {'id': 'c1', 'name': 'C1', 'description': 'D1'},
            {'id': 'c2', 'name': 'C2', 'description': 'D2'},
          ],
          'relationships': [
            {
              'id': 'r1',
              'fromConceptId': 'c1',
              'toConceptId': 'c2',
              'label': 'depends on',
              'type': 'prerequisite',
            },
            {
              'id': 'r2',
              'fromConceptId': 'c1',
              'toConceptId': 'c2',
              'label': 'is a type of',
              'type': 'generalization',
            },
            {
              'id': 'r3',
              'fromConceptId': 'c1',
              'toConceptId': 'c2',
              'label': 'analogous to',
              'type': 'analogy',
            },
          ],
          'quizItems': [],
        }),
      );

      final result = await service.extract(
        documentId: 'doc-1',
        documentTitle: 'Test Doc',
        documentContent: 'Test content',
      );

      expect(result.relationships, hasLength(3));
      expect(result.relationships[0].type, RelationshipType.prerequisite);
      expect(result.relationships[1].type, RelationshipType.generalization);
      expect(result.relationships[2].type, RelationshipType.analogy);
    });

    test(
      'handles missing type field gracefully (falls back to inference)',
      () async {
        when(() => mockClient.messages.create(any())).thenAnswer(
          (_) async => _toolUseMessage({
            'concepts': [
              {'id': 'c1', 'name': 'C1', 'description': 'D1'},
              {'id': 'c2', 'name': 'C2', 'description': 'D2'},
            ],
            'relationships': [
              {
                'id': 'r1',
                'fromConceptId': 'c1',
                'toConceptId': 'c2',
                'label': 'enables',
                // no 'type' field
              },
            ],
            'quizItems': [],
          }),
        );

        final result = await service.extract(
          documentId: 'doc-1',
          documentTitle: 'Test Doc',
          documentContent: 'Test content',
        );

        expect(result.relationships, hasLength(1));
        expect(result.relationships.first.type, isNull);
        expect(
          result.relationships.first.resolvedType,
          RelationshipType.enables,
        );
      },
    );
  });

  group('ExtractionService calibration feedback', () {
    test(
      'includes calibration note when predictionAccuracy is provided',
      () async {
        MessageCreateRequest? capturedRequest;

        when(() => mockClient.messages.create(any())).thenAnswer((
          invocation,
        ) async {
          capturedRequest =
              invocation.positionalArguments.first as MessageCreateRequest;
          return _toolUseMessage({
            'concepts': [],
            'relationships': [],
            'quizItems': [],
          });
        });

        const evaluation = DifficultyEvaluationResult(
          evaluatedCount: 10,
          totalPredicted: 15,
          meanAbsoluteError: 1.5,
          bandAccuracy: {
            DifficultyBand.low: BandAccuracy(correct: 3, predicted: 4),
            DifficultyBand.medium: BandAccuracy(correct: 4, predicted: 5),
            DifficultyBand.high: BandAccuracy(correct: 0, predicted: 1),
          },
        );

        await service.extract(
          documentId: 'doc-1',
          documentTitle: 'Test Doc',
          documentContent: 'Test content',
          predictionAccuracy: evaluation,
        );

        expect(capturedRequest, isNotNull);
        final message = capturedRequest!.messages.first;
        final text = (message.content as TextMessageContent).text;

        expect(text, contains('Difficulty calibration'));
        expect(text, contains('10 cards'));
        expect(text, contains('1.5'));
        expect(text, contains('Low band (1-3): 3/4 correct'));
        expect(text, contains('Medium band (4-6): 4/5 correct'));
        expect(text, contains('High band (7-10): 0/1 correct'));
      },
    );

    test('omits calibration note when predictionAccuracy is null', () async {
      MessageCreateRequest? capturedRequest;

      when(() => mockClient.messages.create(any())).thenAnswer((
        invocation,
      ) async {
        capturedRequest =
            invocation.positionalArguments.first as MessageCreateRequest;
        return _toolUseMessage({
          'concepts': [],
          'relationships': [],
          'quizItems': [],
        });
      });

      await service.extract(
        documentId: 'doc-1',
        documentTitle: 'Test Doc',
        documentContent: 'Test content',
      );

      expect(capturedRequest, isNotNull);
      final message = capturedRequest!.messages.first;
      final text = (message.content as TextMessageContent).text;
      expect(text, isNot(contains('Difficulty calibration')));
    });

    test('omits calibration note when evaluatedCount is 0', () async {
      MessageCreateRequest? capturedRequest;

      when(() => mockClient.messages.create(any())).thenAnswer((
        invocation,
      ) async {
        capturedRequest =
            invocation.positionalArguments.first as MessageCreateRequest;
        return _toolUseMessage({
          'concepts': [],
          'relationships': [],
          'quizItems': [],
        });
      });

      await service.extract(
        documentId: 'doc-1',
        documentTitle: 'Test Doc',
        documentContent: 'Test content',
        predictionAccuracy: DifficultyEvaluationResult.empty(),
      );

      expect(capturedRequest, isNotNull);
      final message = capturedRequest!.messages.first;
      final text = (message.content as TextMessageContent).text;
      expect(text, isNot(contains('Difficulty calibration')));
    });
  });

  group('ExtractionService relationship passages', () {
    const content =
        'Docker runs containers. Docker needs Linux to run containers. '
        'Linux is a kernel. Linux is a kernel.';

    Future<Relationship> extractWithQuotes(
      List<Object?> quotes, {
      void Function(int rejected)? onRejected,
    }) async {
      when(() => mockClient.messages.create(any())).thenAnswer(
        (_) async => _toolUseMessage({
          'concepts': [
            {'id': 'docker', 'name': 'Docker', 'description': 'D'},
            {'id': 'linux', 'name': 'Linux', 'description': 'L'},
          ],
          'relationships': [
            {
              'id': 'r1',
              'fromConceptId': 'docker',
              'toConceptId': 'linux',
              'label': 'depends on',
              'type': 'prerequisite',
              'passages': quotes,
            },
          ],
          'quizItems': [],
        }),
      );
      final result = await service.extract(
        documentId: 'doc-7',
        documentTitle: 'Docker',
        documentContent: content,
      );
      onRejected?.call(result.rejectedPassageCount);
      return result.relationships.single;
    }

    test('a quote found once becomes a passage in that document', () async {
      final relationship = await extractWithQuotes([
        'Docker needs Linux to run containers.',
      ]);

      final passage = relationship.passages.single;
      expect(passage.documentId, 'doc-7');
      expect(passage.exact, 'Docker needs Linux to run containers.');
      expect(passage.prefix, 'Docker runs containers. ');
      expect(passage.outlineMarkdownOffset, content.indexOf('Docker needs'));
    });

    test('missing, repeated and non-string quotes are counted, not kept, '
        'and the relationship survives', () async {
      late int rejected;
      final relationship = await extractWithQuotes([
        'Docker needs Linux to run containers.',
        'Docker needs Windows.',
        'Linux is a kernel.',
        7,
      ], onRejected: (n) => rejected = n);

      expect(relationship.passages, hasLength(1));
      expect(rejected, 3);
    });

    test('a quote given twice is kept once', () async {
      final relationship = await extractWithQuotes([
        'Docker needs Linux to run containers.',
        'Docker needs Linux to run containers.',
      ]);

      expect(relationship.passages, hasLength(1));
    });

    test(
      'no passages field leaves the relationship without passages',
      () async {
        when(() => mockClient.messages.create(any())).thenAnswer(
          (_) async => _toolUseMessage({
            'concepts': [
              {'id': 'docker', 'name': 'Docker', 'description': 'D'},
              {'id': 'linux', 'name': 'Linux', 'description': 'L'},
            ],
            'relationships': [
              {
                'id': 'r1',
                'fromConceptId': 'docker',
                'toConceptId': 'linux',
                'label': 'depends on',
                'type': 'prerequisite',
              },
            ],
            'quizItems': [],
          }),
        );
        final result = await service.extract(
          documentId: 'doc-7',
          documentTitle: 'Docker',
          documentContent: content,
        );

        expect(result.relationships.single.passages, isEmpty);
        expect(result.rejectedPassageCount, 0);
      },
    );
  });
}
