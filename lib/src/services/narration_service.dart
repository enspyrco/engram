import 'package:anthropic_sdk_dart/anthropic_sdk_dart.dart' hide Rubric;
import 'package:meta/meta.dart';

import '../engine/concept_marker_parser.dart';
import '../models/opening.dart';
import '../models/rubric.dart';
import 'anthropic_tool_call.dart';
import 'retry.dart';

/// Summary of a concept for the narration prompt.
@immutable
class ConceptSummary {
  const ConceptSummary({required this.id, required this.name});

  final String id;
  final String name;
}

/// Summary of a relationship for the narration prompt.
@immutable
class RelationshipSummary {
  const RelationshipSummary({
    required this.fromName,
    required this.toName,
    required this.label,
  });

  final String fromName;
  final String toName;
  final String label;
}

/// A narration script, the opening it asks before it tells, if any, and
/// how many openings Claude wrote that failed validation and were dropped.
typedef GeneratedNarration =
    ({String annotatedScript, StoryOpening? opening, int rejectedOpeningCount});

/// The tag Claude puts in the script where the story turns to the learner.
const openingTag = '[OPENING]';

const _systemPrompt = '''
You are an educational narrator for a knowledge graph. Given a set of concepts
and their relationships, produce a flowing, conversational narration script that
explains each concept and how they connect.

Rules:
- Wrap every concept mention with [CONCEPT:id]concept text[/CONCEPT] markers.
- Mention EVERY concept at least once using its marker.
- Keep the narration under 90 seconds when read aloud (~225 words).
- Use natural, engaging language — as if explaining to a curious friend.
- Flow logically from foundational concepts to more advanced ones.
- When describing relationships, make the connection clear and intuitive.
- Do NOT include any preamble, headers, or meta-commentary — just the script.

When the request names a concept to open with, the story asks before it tells:
- Write one opening: a short invitation that asks the learner to put that
  concept to work in a concrete situation the script never describes. The
  learner replies in writing, in their own words.
- The opening must not explain the concept or give away what a good reply says.
- Put the tag $openingTag in the script exactly once, at the point where the
  story turns to the learner. It must come BEFORE any marker for that concept:
  the script must not mention the concept before the tag.
- After the tag, the script teaches the concept as usual, whatever the reply.
- Write a rubric of 2 to 4 short criteria: what a good reply holds in THIS
  situation, judged from the learner's words alone.
- Never write an opening about any other concept.
''';

const _toolName = 'generate_narration';

final _narrationTool = Tool(
  name: _toolName,
  description:
      'Generate a concept-annotated narration script for knowledge graph audio, '
      'with at most one opening that asks before it tells.',
  inputSchema: InputSchema.fromJson(const {
    'type': 'object',
    'required': ['annotated_script'],
    'properties': {
      'annotated_script': {
        'type': 'string',
        'description':
            'The narration script with [CONCEPT:id]...[/CONCEPT] markers '
            'around every concept mention. Plain flowing text, no headers. '
            'Holds $openingTag once when there is an opening.',
      },
      'opening': {
        'type': 'object',
        'description':
            'The one opening, only when the request names a concept to open '
            'with.',
        'additionalProperties': false,
        'required': ['concept_id', 'text', 'rubric'],
        'properties': {
          'concept_id': {
            'type': 'string',
            'description': 'The id of the concept the request names.',
          },
          'text': {
            'type': 'string',
            'description':
                'What the story says to the learner at $openingTag: a '
                'situation the script never describes, where the concept is '
                'put to work.',
          },
          'rubric': {
            'type': 'array',
            'minItems': Rubric.minCriteria,
            'maxItems': Rubric.maxCriteria,
            'items': {'type': 'string'},
            'description': 'What a good reply holds in this situation.',
          },
        },
      },
    },
  }),
);

/// Default model for narration script generation.
const defaultNarrationModel = 'claude-sonnet-4-5-20250929';

/// Generates concept-annotated narration scripts using Claude.
///
/// Follows the same forced-tool-use pattern as [ExtractionService]. Given
/// the concepts it narrates and which are due, the same call can write one
/// opening about the most overdue of them, placed before the script
/// explains it.
class NarrationService {
  NarrationService({
    required String apiKey,
    AnthropicClient? client,
    String model = defaultNarrationModel,
  }) : _client = client ?? anthropicClientWithKey(apiKey),
       _model = model;

  final AnthropicClient _client;
  final String _model;

  /// Generate a narration script that mentions all [concepts] with markers.
  ///
  /// [dueConcepts] are the narrated concepts due for review, most overdue
  /// first; when there are any, the script may open with the first of
  /// them.
  Future<GeneratedNarration> generateNarrationScript({
    required List<ConceptSummary> concepts,
    required List<RelationshipSummary> relationships,
    List<ConceptSummary> dueConcepts = const [],
  }) async {
    final conceptList = concepts
        .map((c) => '- ${c.name} (id: ${c.id})')
        .join('\n');

    final relationshipList =
        relationships.isEmpty
            ? 'None'
            : relationships
                .map((r) => '- ${r.fromName} --${r.label}--> ${r.toName}')
                .join('\n');

    final openingConcept = dueConcepts.firstOrNull;
    final openingRequest = switch (openingConcept) {
      final ConceptSummary c =>
        '\n\nDue for review, most overdue first:\n'
            '${dueConcepts.map((d) => '- ${d.name} (id: ${d.id})').join('\n')}'
            '\n\nOpen with ${c.name} (id: ${c.id}): ask before you tell.',
      null => '\n\nNo concept is due: write no opening and no $openingTag.',
    };

    final response = await retryWithBackoff(
      () => _client.messages.create(
        MessageCreateRequest(
          model: _model,
          maxTokens: 4096,
          system: SystemPrompt.text(_systemPrompt),
          tools: [ToolDefinition.custom(_narrationTool)],
          toolChoice: ToolChoice.tool(_toolName),
          messages: [
            InputMessage.user(
              'Generate a narration script for these concepts:\n\n'
              'Concepts:\n$conceptList\n\n'
              'Relationships:\n$relationshipList'
              '$openingRequest',
            ),
          ],
        ),
      ),
    );

    final toolInput = toolInputNamed(response, _toolName);
    if (toolInput == null) {
      throw NarrationException(
        'Claude did not return a tool use block for $_toolName',
      );
    }
    final script = toolInput['annotated_script'];
    if (script is! String) {
      throw NarrationException('$_toolName returned no annotated_script');
    }
    return readOpening(
      script,
      toolInput['opening'],
      openingConceptId: openingConcept?.id,
    );
  }
}

/// Reads the opening Claude wrote, if any, out of [annotatedScript] and
/// [rawOpening], keeping the script whatever happens to the opening.
///
/// The returned script never holds [openingTag]. The opening is kept only
/// when [openingConceptId] names a concept to open with, the script holds
/// the tag exactly once, and [StoryOpening.parse] accepts it there. Any
/// other attempt at an opening is dropped and counted as rejected.
GeneratedNarration readOpening(
  String annotatedScript,
  Object? rawOpening, {
  required String? openingConceptId,
}) {
  final script = annotatedScript.replaceAll(openingTag, '');
  final tagAt = annotatedScript.indexOf(openingTag);
  final attempted = rawOpening != null || tagAt >= 0;
  if (!attempted) {
    return (annotatedScript: script, opening: null, rejectedOpeningCount: 0);
  }

  final onlyOneTag =
      tagAt >= 0 && annotatedScript.indexOf(openingTag, tagAt + 1) < 0;
  final opening = switch ((openingConceptId, onlyOneTag)) {
    (final String conceptId, true) => StoryOpening.parse(
      rawOpening,
      conceptId: conceptId,
      position:
          parseConceptMarkers(
            annotatedScript.substring(0, tagAt),
          ).strippedText.length,
      script: parseConceptMarkers(script),
    ),
    _ => null,
  };
  return (
    annotatedScript: script,
    opening: opening,
    rejectedOpeningCount: opening == null ? 1 : 0,
  );
}

class NarrationException implements Exception {
  NarrationException(this.message);

  final String message;

  @override
  String toString() => 'NarrationException: $message';
}
