import 'package:meta/meta.dart';

import 'narration_script.dart';
import 'rubric.dart';

/// What an opening asks the learner to do. An opening can be a question, an
/// invitation or a statement; its kind is what it asks for, not its grammar.
enum OpeningKind {
  /// Put a concept to work in a situation the walk never described.
  apply,

  /// Say where a passage the learner linked leads, with the link hidden.
  explain,

  /// Say what a highlight with no link yet reminds them of.
  connect,

  /// Find a due concept on the page of a different book.
  notice,

  /// The learner opened the conversation themselves.
  asking;

  /// The kind named [name], or null for a name this version doesn't know.
  static OpeningKind? parse(Object? name) {
    for (final kind in values) {
      if (kind.name == name) return kind;
    }
    return null;
  }
}

/// What a learner's first reply to an opening counts as.
enum ExchangeCountsAs {
  /// An FSRS review of the opening's concept.
  conceptReview,

  /// Evidence about a relation, logged only.
  relationEvidence,

  /// Evidence that the learner noticed a connection, never a review.
  noticing,

  /// A message the learner started: where their knowledge reaches its edge.
  asking;

  /// The value named [name], or null for a name this version doesn't know.
  static ExchangeCountsAs? parse(Object? name) {
    for (final value in values) {
      if (value.name == name) return value;
    }
    return null;
  }
}

/// The one point where a story turns to the learner before it explains a
/// due concept: an [OpeningKind.apply] opening, its rubric, and where in the
/// script it sits.
///
/// Only [parse] builds one, so an opening always sits before the script's
/// first mention of its concept, and the script mentions the concept after
/// it.
@immutable
final class StoryOpening {
  const StoryOpening._({
    required this.conceptId,
    required this.text,
    required this.rubric,
    required this.position,
  });

  /// Reads the opening Claude wrote about [conceptId] from [raw], placed at
  /// character [position] of the tag-free [script].
  ///
  /// Null unless [raw] names [conceptId], has non-blank text and a valid
  /// [Rubric], the position lies in the script and inside no marker, no
  /// marker of the concept comes before it, and one comes after it.
  static StoryOpening? parse(
    Object? raw, {
    required String conceptId,
    required int position,
    required MarkerParseResult script,
  }) {
    final markers = script.markers;
    if (raw case {
      'concept_id': final String rawConceptId,
      'text': final String text,
      'rubric': final Object? rawRubric,
    }) {
      final rubric = Rubric.parse(rawRubric);
      if (rawConceptId != conceptId ||
          text.trim().isEmpty ||
          rubric == null ||
          position < 0 ||
          position > script.strippedText.length) {
        return null;
      }
      final straddled = markers.any(
        (m) => m.startChar < position && position < m.endChar,
      );
      final toldBefore = markers.any(
        (m) => m.conceptId == conceptId && m.startChar < position,
      );
      final toldAfter = markers.any(
        (m) => m.conceptId == conceptId && m.startChar >= position,
      );
      if (straddled || toldBefore || !toldAfter) return null;
      return StoryOpening._(
        conceptId: conceptId,
        text: text.trim(),
        rubric: rubric,
        position: position,
      );
    }
    return null;
  }

  /// Every story opening puts its concept to work.
  OpeningKind get kind => OpeningKind.apply;

  /// The due concept the opening is about.
  final String conceptId;

  /// What the story says to the learner when it turns to them.
  final String text;

  /// What a good reply holds in this situation, written with the opening.
  final Rubric rubric;

  /// Character offset in the tag-free script where the story pauses.
  final int position;

  /// What the learner could see when they replied: the script up to the
  /// opening, then the opening.
  String visibleText(String strippedScript) =>
      '${strippedScript.substring(0, position)}\n$text';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is StoryOpening &&
          other.conceptId == conceptId &&
          other.text == text &&
          other.rubric == rubric &&
          other.position == position;

  @override
  int get hashCode => Object.hash(conceptId, text, rubric, position);

  @override
  String toString() => 'StoryOpening($conceptId at $position: $text)';
}
