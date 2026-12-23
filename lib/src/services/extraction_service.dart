import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:anthropic_sdk_dart/anthropic_sdk_dart.dart';

import '../models/concept.dart';
import '../models/knowledge_graph.dart';
import '../models/relationship.dart';
import '../models/source_passage.dart';
import '../models/sub_concept_suggestion.dart';
import 'anthropic_tool_call.dart';
import 'retry.dart';

const _systemPrompt = '''
You are a knowledge extraction engine. Given a wiki document, extract:
1. **Concepts**: Key ideas, terms, entities, or principles. Each gets a unique ID.
2. **Relationships**: How concepts connect, using typed relationships.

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
''';

const _toolName = 'extract_knowledge';

final _extractionTool = Tool(
  name: _toolName,
  description:
      'Extract structured knowledge (concepts and relationships) from a document.',
  inputSchema: InputSchema.fromJson(const {
    'type': 'object',
    'required': ['concepts', 'relationships'],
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
    },
  }),
);

const _splitSystemPrompt = '''
You are a knowledge decomposition engine. Given a concept, suggest how to split it into smaller, independently masterable sub-concepts.

Guidelines:
- Split into 2-4 sub-concepts, each covering a distinct aspect.
- Each sub-concept should be independently understandable and testable.
- Sub-concept IDs must extend the parent ID (e.g. parent "docker-compose" → children "docker-compose-services", "docker-compose-volumes").
''';

const _splitToolName = 'suggest_sub_concepts';

final _splitTool = Tool(
  name: _splitToolName,
  description: 'Suggest how to split a concept into smaller sub-concepts.',
  inputSchema: InputSchema.fromJson(const {
    'type': 'object',
    'required': ['subConcepts'],
    'properties': {
      'subConcepts': {
        'type': 'array',
        'description': 'The suggested sub-concepts.',
        'items': {
          'type': 'object',
          'required': ['id', 'name', 'description'],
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
  }) async {
    final existingIdsNote =
        existingConceptIds.isNotEmpty
            ? '\n\nExisting concept IDs in the knowledge graph (reuse these '
                'when referring to the same concepts):\n'
                '${existingConceptIds.join(', ')}\n'
            : '';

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
              '$existingIdsNote\n\n'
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
              'Description: $parentDescription',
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

  SubConceptSuggestion _parseSplitResult(
    Map<String, dynamic> input,
    String parentConceptId,
    String sourceDocumentId,
  ) {
    final subConcepts = input['subConcepts'] as List<dynamic>? ?? [];

    final entries = <SubConceptEntry>[];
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

      entries.add(SubConceptEntry(concept: concept));
    }

    return SubConceptSuggestion(entries: entries);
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

    return ExtractionResult(
      concepts: concepts,
      relationships: relationships,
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
