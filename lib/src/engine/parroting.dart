import 'package:fast_immutable_collections/fast_immutable_collections.dart';

import '../models/assessment.dart';

final _edgePunctuation = RegExp(
  r'^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$',
  unicode: true,
);
final _whitespace = RegExp(r'\s+');

/// The words of [text]: whitespace-separated, lowercased, with punctuation
/// trimmed from each end, and empty ones dropped.
List<String> _wordsOf(String text) => [
  for (final token in text.split(_whitespace))
    if (token.replaceAll(_edgePunctuation, '').toLowerCase() case final word
        when word.isNotEmpty)
      word,
];

bool _containsRun(List<String> haystack, List<String> needle) {
  if (needle.isEmpty || needle.length > haystack.length) return false;
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    var all = true;
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        all = false;
        break;
      }
    }
    if (all) return true;
  }
  return false;
}

/// Indexes of the criteria in [receipt] whose cited evidence appears word
/// for word in [visibleText], the text the learner could see when they
/// replied.
///
/// Words are compared ignoring case, spacing and punctuation at their
/// edges. A missed criterion cites nothing, so it is never in the result.
ISet<int> parrotedCriteria(AssessmentReceipt receipt, String visibleText) {
  final visible = _wordsOf(visibleText);
  return {
    for (final (i, judgement) in receipt.judgements.indexed)
      if (judgement.evidence case final Span span
          when _containsRun(visible, _wordsOf(span.text)))
        i,
  }.lock;
}

/// [receipt] with every criterion [parrotedCriteria] finds overturned, so
/// its rating counts them as missed.
AssessmentReceipt checkParroting(
  AssessmentReceipt receipt,
  String visibleText,
) => receipt.withParroted(parrotedCriteria(receipt, visibleText));
