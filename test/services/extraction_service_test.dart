import 'dart:convert';

import 'package:anthropic_sdk_dart/anthropic_sdk_dart.dart';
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

  /// Answers every request with [input] and returns the requests made.
  List<MessageCreateRequest> captureRequests(
    Map<String, dynamic> input, {
    String toolName = 'extract_knowledge',
  }) {
    final requests = <MessageCreateRequest>[];
    when(() => mockClient.messages.create(any())).thenAnswer((
      invocation,
    ) async {
      // cast-ok: mocktail records the request passed to create.
      requests.add(
        invocation.positionalArguments.first as MessageCreateRequest,
      );
      return _toolUseMessage(input, toolName: toolName);
    });
    return requests;
  }

  /// The input schema of the single custom tool in [request].
  InputSchema toolSchemaOf(MessageCreateRequest request) => switch (request
      .tools!
      .single) {
    CustomToolDefinition(:final tool) => tool.inputSchema,
    final other => fail('expected a custom tool, got $other'),
  };

  group('ExtractionService request', () {
    test(
      'the extraction tool asks for concepts and relationships only',
      () async {
        final requests = captureRequests({'concepts': [], 'relationships': []});

        await service.extract(
          documentId: 'doc-1',
          documentTitle: 'Doc',
          documentContent: 'Content',
        );

        final request = requests.single;
        final schema = toolSchemaOf(request);
        expect(schema.required, ['concepts', 'relationships']);
        expect(
          schema.properties!.keys,
          unorderedEquals(['concepts', 'relationships']),
        );

        final wire = jsonEncode(request.toJson());
        expect(wire.toLowerCase(), isNot(contains('quiz')));
        expect(wire, isNot(contains('predictedDifficulty')));
        expect(wire, isNot(contains('rubric')));
      },
    );

    test('the sub-concept tool asks for concepts only', () async {
      final requests = captureRequests(toolName: 'suggest_sub_concepts', {
        'subConcepts': [],
      });

      await service.generateSubConcepts(
        parentConceptId: 'parent',
        parentName: 'Parent',
        parentDescription: 'D',
        sourceDocumentId: 'doc',
      );

      final request = requests.single;
      expect(toolSchemaOf(request).required, ['subConcepts']);
      final wire = jsonEncode(request.toJson());
      expect(wire.toLowerCase(), isNot(contains('quiz')));
      expect(wire, isNot(contains('rubric')));
    });

    test('a result with only concepts and relationships parses', () async {
      captureRequests({
        'concepts': [
          {'id': 'c1', 'name': 'C', 'description': 'D'},
        ],
        'relationships': [],
      });

      final result = await service.extract(
        documentId: 'doc-1',
        documentTitle: 'Doc',
        documentContent: 'Content',
      );

      expect(result.concepts.single.id, 'c1');
    });
  });

  group('ExtractionService sub-concepts', () {
    test('each suggested sub-concept becomes a child of the parent', () async {
      captureRequests(toolName: 'suggest_sub_concepts', {
        'subConcepts': [
          {'id': 'parent-a', 'name': 'A', 'description': 'First part'},
          {'id': 'parent-b', 'name': 'B', 'description': 'Second part'},
        ],
      });

      final suggestion = await service.generateSubConcepts(
        parentConceptId: 'parent',
        parentName: 'Parent',
        parentDescription: 'D',
        sourceDocumentId: 'doc',
      );

      final children = [for (final e in suggestion.entries) e.concept];
      expect(children.map((c) => c.id), ['parent-a', 'parent-b']);
      expect(children.every((c) => c.parentConceptId == 'parent'), isTrue);
      expect(children.every((c) => c.sourceDocumentId == 'doc'), isTrue);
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
