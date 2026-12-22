import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:anthropic_sdk_dart/anthropic_sdk_dart.dart' hide Rubric;

import '../engine/difficulty_evaluation.dart';
import '../models/concept.dart';
import '../models/knowledge_graph.dart';
import '../models/quiz_item.dart';
import '../models/relationship.dart';
import '../models/rubric.dart';
import '../models/source_passage.dart';
import '../models/sub_concept_suggestion.dart';
import 'anthropic_tool_call.dart';
import 'retry.dart';

const _systemPrompt = '''
You are a knowledge extraction engine. Given a wiki document, extract:
1. **Concepts**: Key ideas, terms, entities, or principles. Each gets a unique ID.
2. **Relationships**: How concepts connect, using typed relationships.
3. **Quiz items**: Flashcard-style questions that test understanding of each concept.

Guidelines:
- Extract all significant concepts. Let document density guide quantity — a brief glossary may yield 2-3, a dense technical article may yield 15-20. Favor precision over volume.
- Concept IDs must be canonical lowercase kebab-case based on the concept name (e.g. "docker-compose", "dependency-injection"). If existing concept IDs are provided, reuse them for the same concepts instead of creating new IDs.
- Create relationships between concepts. You may reference existing concept IDs to build cross-document connections.
- Each relationship must have a `type` from this taxonomy:
  - `prerequisite`: A cannot be understood without B. Drives concept unlocking order.
  - `generalization`: A is a subtype or specific instance of B.
  - `composition`: A is a component or part of B.
  - `enables`: A makes B possible or practical, but B can be understood without A.
  - `analogy`: Cross-discipline semantic similarity between A and B.
  - `contrast`: Explicit difference between similar concepts A and B.
  - `relatedTo`: General association when no other type fits. Use sparingly.
- The `label` field should be a natural-language description (e.g. "depends on", "is a type of"), while `type` is the canonical enum value.
- For each relationship, give `passages`: 1-3 quotes from the document that state or show it. Copy each quote exactly as written in the document, character for character, and make it long enough to occur only once in the document (usually a whole sentence). Never paraphrase, never add or remove formatting, and never join words from different places into one quote: when two separate sentences together make the relationship, give them as two quotes.
- Create 1-3 quiz items per concept. Questions should test understanding, not just recall.
- Use clear, concise language. Answers should be 1-3 sentences.
- The `question` is a free-recall PROBE: it must NOT contain or leak the answer, and must never be yes/no or multiple-choice.
- For each quiz item, provide a `rubric`: 2-4 short, checkable grading criteria an independent grader uses to score a learner's free-text answer (e.g. "names both terms", "explains WHY normalization is needed"). Write them as an exam grader would — concrete enough to test mechanism, not vibes. Omit the rubric only when the item is pure single-token recall of an arbitrary fact.
- For each quiz item, predict its difficulty on a 1-10 scale:
  1-3 = pure fact recall, single prerequisite or none
  4-6 = explain a mechanism or process, 2-3 prerequisites
  7-10 = synthesize across multiple concepts, abstract reasoning
''';

const _toolName = 'extract_knowledge';

final _extractionTool = Tool(
  name: _toolName,
  description:
      'Extract structured knowledge (concepts, relationships, quiz items) from a document.',
  inputSchema: InputSchema.fromJson(const {
    'type': 'object',
    'required': ['concepts', 'relationships', 'quizItems'],
    'properties': {
      'concepts': {
        'type': 'array',
        'description': 'Key concepts extracted from the document.',
        'items': {
          'type': 'object',
          'required': ['id', 'name', 'description'],
          'properties': {
            'id': {
              'type': 'string',
              'description':
                  'Unique ID in kebab-case, e.g. "dependency-injection"',
            },
            'name': {
              'type': 'string',
              'description': 'Human-readable concept name',
            },
            'description': {
              'type': 'string',
              'description': '1-3 sentence description of the concept',
            },
            'tags': {
              'type': 'array',
              'items': {'type': 'string'},
              'description': 'Optional categorization tags',
            },
          },
        },
      },
      'relationships': {
        'type': 'array',
        'description': 'How concepts relate to each other.',
        'items': {
          'type': 'object',
          'required': [
            'id',
            'fromConceptId',
            'toConceptId',
            'label',
            'type',
            'passages',
          ],
          'properties': {
            'id': {'type': 'string', 'description': 'Unique relationship ID'},
            'fromConceptId': {
              'type': 'string',
              'description': 'Source concept ID',
            },
            'toConceptId': {
              'type': 'string',
              'description': 'Target concept ID',
            },
            'label': {
              'type': 'string',
              'description':
                  'Natural-language description, e.g. "depends on", "enables", "is a type of"',
            },
            'type': {
              'type': 'string',
              'enum': [
                'prerequisite',
                'generalization',
                'composition',
                'enables',
                'analogy',
                'contrast',
                'relatedTo',
              ],
              'description': 'The semantic type of the relationship',
            },
            'description': {
              'type': 'string',
              'description': 'Optional description of the relationship',
            },
            'passages': {
              'type': 'array',
              'minItems': 1,
              'maxItems': 3,
              'items': {'type': 'string'},
              'description':
                  'Quotes copied exactly from the document that state or '
                  'show this relationship, each occurring only once in it',
            },
          },
        },
      },
      'quizItems': {
        'type': 'array',
        'description': 'Flashcard-style questions testing understanding.',
        'items': {
          'type': 'object',
          'required': ['id', 'conceptId', 'question', 'answer'],
          'properties': {
            'id': {'type': 'string', 'description': 'Unique quiz item ID'},
            'conceptId': {
              'type': 'string',
              'description': 'ID of the concept being tested',
            },
            'question': {
              'type': 'string',
              'description':
                  'A free-recall probe. Must not contain or leak the answer; never yes/no or multiple-choice.',
            },
            'answer': {
              'type': 'string',
              'description': 'The expected answer (1-3 sentences)',
            },
            'predictedDifficulty': {
              'type': 'number',
              'description':
                  'Predicted difficulty (1-10). 1=single fact recall, 5=mechanism, 10=synthesis across concepts. Used as FSRS initial D₀.',
            },
            'rubric': {
              'type': 'array',
              'items': {'type': 'string'},
              'minItems': Rubric.minCriteria,
              'maxItems': Rubric.maxCriteria,
              'description':
                  '2-4 short grading criteria an independent grader checks a free-text answer against (e.g. "names both terms", "explains why X is needed"). Omit only for pure single-token recall.',
            },
          },
        },
      },
    },
  }),
);

const _splitSystemPrompt = '''
You are a knowledge decomposition engine. Given a concept and its quiz question/answer, suggest how to split it into smaller, independently masterable sub-concepts.

Guidelines:
- Split into 2-4 sub-concepts, each covering a distinct aspect.
- Each sub-concept should be independently understandable and testable.
- Sub-concept IDs must extend the parent ID (e.g. parent "docker-compose" → children "docker-compose-services", "docker-compose-volumes").
- Create 1-2 quiz items per sub-concept that test understanding of that specific aspect.
- Use clear, concise language. Answers should be 1-3 sentences.
- The `question` is a free-recall PROBE: it must NOT contain or leak the answer, and must never be yes/no or multiple-choice.
- For each quiz item, provide a `rubric`: 2-4 short, checkable grading criteria an independent grader uses to score a learner's free-text answer. Concrete enough to test mechanism, not vibes.
- Sub-concept items should have difficulty in the 4-6 range, as they decompose complex concepts into manageable pieces.
''';

const _splitToolName = 'suggest_sub_concepts';

final _splitTool = Tool(
  name: _splitToolName,
  description:
      'Suggest how to split a concept into smaller sub-concepts with quiz items.',
  inputSchema: InputSchema.fromJson(const {
    'type': 'object',
    'required': ['subConcepts'],
    'properties': {
      'subConcepts': {
        'type': 'array',
        'description': 'The suggested sub-concepts.',
        'items': {
          'type': 'object',
          'required': ['id', 'name', 'description', 'quizItems'],
          'properties': {
            'id': {
              'type': 'string',
              'description':
                  'Unique ID extending the parent ID, e.g. "parent-id-aspect"',
            },
            'name': {
              'type': 'string',
              'description': 'Human-readable sub-concept name',
            },
            'description': {
              'type': 'string',
              'description': '1-3 sentence description',
            },
            'quizItems': {
              'type': 'array',
              'description': 'Quiz items for this sub-concept.',
              'items': {
                'type': 'object',
                'required': ['id', 'question', 'answer'],
                'properties': {
                  'id': {
                    'type': 'string',
                    'description': 'Unique quiz item ID',
                  },
                  'question': {
                    'type': 'string',
                    'description':
                        'A free-recall probe. Must not contain or leak the answer; never yes/no or multiple-choice.',
                  },
                  'answer': {
                    'type': 'string',
                    'description': 'The expected answer (1-3 sentences)',
                  },
                  'predictedDifficulty': {
                    'type': 'number',
                    'description':
                        'Predicted difficulty (1-10). Sub-concept items should target 4-6.',
                  },
                  'rubric': {
                    'type': 'array',
                    'items': {'type': 'string'},
                    'minItems': Rubric.minCriteria,
                    'maxItems': Rubric.maxCriteria,
                    'description':
                        '2-4 short grading criteria an independent grader checks a free-text answer against. Omit only for pure single-token recall.',
                  },
                },
              },
            },
          },
        },
      },
    },
  }),
);

/// Default model used for extraction and sub-concept splitting.
const defaultExtractionModel = 'claude-sonnet-4-5-20250929';

class ExtractionService {
  ExtractionService({
    required String apiKey,
    AnthropicClient? client,
    String model = defaultExtractionModel,
  }) : _client = client ?? anthropicClientWithKey(apiKey),
       _model = model;

  final AnthropicClient _client;
  final String _model;

  Future<ExtractionResult> extract({
    required String documentId,
    required String documentTitle,
    required String documentContent,
    List<String> existingConceptIds = const [],
    DifficultyEvaluationResult? predictionAccuracy,
  }) async {
    final existingIdsNote =
        existingConceptIds.isNotEmpty
            ? '\n\nExisting concept IDs in the knowledge graph (reuse these '
                'when referring to the same concepts):\n'
                '${existingConceptIds.join(', ')}\n'
            : '';

    final calibrationNote = _buildCalibrationNote(predictionAccuracy);

    final response = await retryWithBackoff(
      () => _client.messages.create(
        MessageCreateRequest(
          model: _model,
          maxTokens: 16384,
          system: SystemPrompt.text(_systemPrompt),
          tools: [ToolDefinition.custom(_extractionTool)],
          toolChoice: ToolChoice.tool(_toolName),
          messages: [
            InputMessage.user(
              'Extract knowledge from this document.'
              '$existingIdsNote$calibrationNote\n\n'
              '# $documentTitle\n\n'
              '$documentContent',
            ),
          ],
        ),
      ),
    );

    // Find the tool use block
    final toolInput = toolInputNamed(response, _toolName);

    if (toolInput == null) {
      throw ExtractionException(
        'Claude did not return a tool use block for $_toolName',
      );
    }

    return _parseResult(
      toolInput,
      documentTitle,
      documentId: documentId,
      documentContent: documentContent,
      existingConceptIds: existingConceptIds.toSet(),
    );
  }

  /// Ask Claude to suggest sub-concepts for splitting a parent concept.
  Future<SubConceptSuggestion> generateSubConcepts({
    required String parentConceptId,
    required String parentName,
    required String parentDescription,
    required String quizQuestion,
    required String quizAnswer,
    required String sourceDocumentId,
  }) async {
    final response = await retryWithBackoff(
      () => _client.messages.create(
        MessageCreateRequest(
          model: _model,
          maxTokens: 4096,
          system: SystemPrompt.text(_splitSystemPrompt),
          tools: [ToolDefinition.custom(_splitTool)],
          toolChoice: ToolChoice.tool(_splitToolName),
          messages: [
            InputMessage.user(
              'Split this concept into sub-concepts.\n\n'
              'Concept ID: $parentConceptId\n'
              'Concept name: $parentName\n'
              'Description: $parentDescription\n\n'
              'Quiz question: $quizQuestion\n'
              'Quiz answer: $quizAnswer',
            ),
          ],
        ),
      ),
    );

    // Find the tool use block
    final toolInput = toolInputNamed(response, _splitToolName);

    if (toolInput == null) {
      throw ExtractionException(
        'Claude did not return a tool use block for $_splitToolName',
      );
    }

    return _parseSplitResult(toolInput, parentConceptId, sourceDocumentId);
  }

  /// Builds a calibration note from past prediction accuracy data.
  ///
  /// Returns empty string when there's no meaningful data to share.
  String _buildCalibrationNote(DifficultyEvaluationResult? evaluation) {
    if (evaluation == null || evaluation.evaluatedCount == 0) return '';

    final mae = evaluation.meanAbsoluteError;
    final buf =
        StringBuffer()
          ..writeln()
          ..writeln()
          ..writeln(
            'Difficulty calibration from your past predictions on this graph:',
          )
          ..writeln(
            '- Evaluated ${evaluation.evaluatedCount} cards with 5+ reviews',
          );
    if (mae != null) {
      buf.writeln('- Mean absolute error: ${mae.toStringAsFixed(1)}/10');
    }
    for (final band in DifficultyBand.values) {
      final accuracy = evaluation.bandAccuracy[band];
      if (accuracy != null) {
        buf.writeln(
          '- ${band.label} band (${band.range}): '
          '${accuracy.correct}/${accuracy.predicted} correct',
        );
      }
    }
    buf.write('Adjust your difficulty predictions accordingly.');
    return buf.toString();
  }

  SubConceptSuggestion _parseSplitResult(
    Map<String, dynamic> input,
    String parentConceptId,
    String sourceDocumentId,
  ) {
    final subConcepts = input['subConcepts'] as List<dynamic>? ?? [];

    final entries = <SubConceptEntry>[];
    var rejectedRubricCount = 0;
    for (final sc in subConcepts) {
      final map = sc as Map<String, dynamic>;
      final conceptId = map['id'] as String;

      final concept = Concept(
        id: conceptId,
        name: map['name'] as String,
        description: map['description'] as String,
        sourceDocumentId: sourceDocumentId,
        parentConceptId: parentConceptId,
      );

      final quizItemsList = map['quizItems'] as List<dynamic>? ?? [];
      final quizItems =
          quizItemsList.map((q) {
            final qMap = q as Map<String, dynamic>;
            final rubric = Rubric.parse(qMap['rubric']);
            if (rubric == null && qMap['rubric'] != null) rejectedRubricCount++;
            return QuizItem.newCard(
              id: qMap['id'] as String,
              conceptId: conceptId,
              question: qMap['question'] as String,
              answer: qMap['answer'] as String,
              predictedDifficulty:
                  (qMap['predictedDifficulty'] as num?)?.toDouble(),
              rubric: rubric,
            );
          }).toList();

      entries.add(SubConceptEntry(concept: concept, quizItems: quizItems));
    }

    return SubConceptSuggestion(
      entries: entries,
      rejectedRubricCount: rejectedRubricCount,
    );
  }

  ExtractionResult _parseResult(
    Map<String, dynamic> input,
    String documentTitle, {
    required String documentId,
    required String documentContent,
    Set<String> existingConceptIds = const {},
  }) {
    final conceptsList = input['concepts'] as List<dynamic>? ?? [];
    final relationshipsList = input['relationships'] as List<dynamic>? ?? [];
    final quizItemsList = input['quizItems'] as List<dynamic>? ?? [];

    // Build a set of valid concept IDs: newly extracted + existing graph
    final extractedIds = <String>{};

    final concepts =
        conceptsList.map((c) {
          final map = c as Map<String, dynamic>;
          final id = map['id'] as String;
          extractedIds.add(id);
          return Concept(
            id: id,
            name: map['name'] as String,
            description: map['description'] as String,
            sourceDocumentId: '', // Will be set by caller via withNewExtraction
            tags:
                (map['tags'] as List<dynamic>?)
                    ?.map((e) => e as String)
                    .toList() ??
                const [],
          );
        }).toList();

    final validIds = {...extractedIds, ...existingConceptIds};

    final relationships = <Relationship>[];
    var rejectedPassageCount = 0;
    for (final r in relationshipsList) {
      final map = r as Map<String, dynamic>;
      final fromId = map['fromConceptId'] as String;
      final toId = map['toConceptId'] as String;

      // Skip relationships with orphaned concept references
      if (!validIds.contains(fromId) || !validIds.contains(toId)) {
        continue;
      }

      final passages = <SourcePassage>[];
      for (final quote in map['passages'] as List<dynamic>? ?? const []) {
        final passage = switch (quote) {
          final String text => SourcePassage.locate(
            documentId: documentId,
            documentText: documentContent,
            quote: text,
          ),
          _ => null,
        };
        if (passage == null) {
          rejectedPassageCount++;
        } else if (!passages.contains(passage)) {
          passages.add(passage);
        }
      }

      relationships.add(
        Relationship(
          id: map['id'] as String,
          fromConceptId: fromId,
          toConceptId: toId,
          label: map['label'] as String,
          description: map['description'] as String?,
          type: switch (map['type'] as String?) {
            final s? => RelationshipType.tryParse(s),
            null => null,
          },
          passages: passages.lock,
        ),
      );
    }

    final quizItems = <QuizItem>[];
    var rejectedRubricCount = 0;
    for (final q in quizItemsList) {
      final map = q as Map<String, dynamic>;
      final conceptId = map['conceptId'] as String;

      if (!validIds.contains(conceptId)) {
        continue;
      }

      final rubric = Rubric.parse(map['rubric']);
      if (rubric == null && map['rubric'] != null) rejectedRubricCount++;

      quizItems.add(
        QuizItem.newCard(
          id: map['id'] as String,
          conceptId: conceptId,
          question: map['question'] as String,
          answer: map['answer'] as String,
          predictedDifficulty: (map['predictedDifficulty'] as num?)?.toDouble(),
          rubric: rubric,
        ),
      );
    }

    return ExtractionResult(
      concepts: concepts,
      relationships: relationships,
      quizItems: quizItems,
      rejectedRubricCount: rejectedRubricCount,
      rejectedPassageCount: rejectedPassageCount,
    );
  }
}

class ExtractionException implements Exception {
  ExtractionException(this.message);

  final String message;

  @override
  String toString() => 'ExtractionException: $message';
}
