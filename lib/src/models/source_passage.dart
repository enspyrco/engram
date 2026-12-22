import 'dart:math';

import 'package:meta/meta.dart';

/// Words from a source document that a relationship was extracted from.
///
/// A passage is identified by its quote and the text around it ([exact],
/// [prefix], [suffix]), the shape xflow's text anchors and the W3C
/// TextQuoteSelector use, so the same passage can be found again after the
/// document is edited. [outlineMarkdownOffset] is only a hint to where it was.
///
/// Only [SourcePassage.locate] and [SourcePassage.parse] build one, so
/// [exact], [prefix] and [suffix] are always the document's own text.
@immutable
final class SourcePassage {
  const SourcePassage._({
    required this.documentId,
    required this.exact,
    required this.prefix,
    required this.suffix,
    required this.outlineMarkdownOffset,
  });

  /// The most context kept on each side of [exact], in UTF-16 code units.
  static const contextLength = 32;

  /// The passage in [documentText] that [quote] copies, or null unless it
  /// occurs exactly once.
  ///
  /// Runs of whitespace in the quote match any run of whitespace in the
  /// document, since a model copying text often rewraps it; every other
  /// character must match exactly. [exact] is the document's text at the
  /// match, never the quote, and [prefix] and [suffix] are read from the
  /// document around it.
  static SourcePassage? locate({
    required String documentId,
    required String documentText,
    required String quote,
  }) {
    final words = _word.allMatches(quote).map((m) => m[0]!).toList();
    if (words.isEmpty) return null;
    final pattern = RegExp(words.map(RegExp.escape).join(r'\s+'));

    final first = pattern.firstMatch(documentText);
    if (first == null) return null;
    // Searching again from one past the first match's start also catches a
    // second occurrence that overlaps the first.
    if (pattern.allMatches(documentText, first.start + 1).isNotEmpty) {
      return null;
    }

    final prefixStart = _notInsidePair(
      documentText,
      max(0, first.start - contextLength),
    );
    var suffixEnd = min(documentText.length, first.end + contextLength);
    if (_splitsPair(documentText, suffixEnd)) suffixEnd--;

    return SourcePassage._(
      documentId: documentId,
      exact: documentText.substring(first.start, first.end),
      prefix: documentText.substring(prefixStart, first.start),
      suffix: documentText.substring(first.end, suffixEnd),
      outlineMarkdownOffset: first.start,
    );
  }

  /// Reads a passage stored by [toJson]; null for anything [locate] could
  /// not have produced.
  static SourcePassage? parse(Object? raw) {
    if (raw is! Map) return null;
    final documentId = raw['documentId'];
    final exact = raw['exact'];
    final prefix = raw['prefix'];
    final suffix = raw['suffix'];
    final offset = raw['outlineMarkdownOffset'];
    if (documentId is! String ||
        exact is! String ||
        prefix is! String ||
        suffix is! String ||
        offset is! int) {
      return null;
    }
    if (exact.trim().isEmpty ||
        prefix.length > contextLength ||
        suffix.length > contextLength ||
        offset < 0) {
      return null;
    }
    return SourcePassage._(
      documentId: documentId,
      exact: exact,
      prefix: prefix,
      suffix: suffix,
      outlineMarkdownOffset: offset,
    );
  }

  static final _word = RegExp(r'\S+');

  /// The Outline document the passage is in.
  final String documentId;

  /// The quoted text, exactly as it appears in the document.
  final String exact;

  /// Up to [contextLength] code units of the document before [exact].
  final String prefix;

  /// Up to [contextLength] code units of the document after [exact].
  final String suffix;

  /// Where [exact] began in the Outline document's markdown, as fetched, counted
  /// in UTF-16 code units. A hint only: the document may have changed since.
  /// Named for the text it counts into, since other apps keep hints into
  /// other texts.
  final int outlineMarkdownOffset;

  Map<String, Object> toJson() => {
    'documentId': documentId,
    'exact': exact,
    'prefix': prefix,
    'suffix': suffix,
    'outlineMarkdownOffset': outlineMarkdownOffset,
  };

  @override
  bool operator ==(Object other) =>
      other is SourcePassage &&
      other.documentId == documentId &&
      other.exact == exact &&
      other.prefix == prefix &&
      other.suffix == suffix &&
      other.outlineMarkdownOffset == outlineMarkdownOffset;

  @override
  int get hashCode =>
      Object.hash(documentId, exact, prefix, suffix, outlineMarkdownOffset);

  @override
  String toString() =>
      'SourcePassage($documentId@$outlineMarkdownOffset: $exact)';
}

/// Whether cutting [text] at [index] splits a surrogate pair.
bool _splitsPair(String text, int index) =>
    index > 0 &&
    index < text.length &&
    _isHighSurrogate(text.codeUnitAt(index - 1)) &&
    _isLowSurrogate(text.codeUnitAt(index));

/// [index], moved forward one if starting there would split a surrogate pair.
int _notInsidePair(String text, int index) =>
    _splitsPair(text, index) ? index + 1 : index;

bool _isHighSurrogate(int unit) => unit >= 0xd800 && unit <= 0xdbff;
bool _isLowSurrogate(int unit) => unit >= 0xdc00 && unit <= 0xdfff;
