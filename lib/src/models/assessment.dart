import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:meta/meta.dart';

import '../engine/fsrs_engine.dart';

/// How fully a learner's answer meets one rubric criterion.
enum CriterionVerdict {
  met,
  partial,
  missed;

  /// Reads a verdict from the grader's tool output; null for anything else.
  static CriterionVerdict? parse(Object? raw) {
    for (final verdict in values) {
      if (verdict.name == raw) return verdict;
    }
    return null;
  }
}

/// One run of non-whitespace in an answer, with its character offsets.
typedef AnswerToken = ({String text, int start, int end});

/// A learner's answer exactly as written, and the tokens a grader cites it
/// by.
///
/// A token is a maximal run of non-whitespace; its offsets index the
/// untrimmed answer. Nothing is normalized, so a cited token is always
/// byte-for-byte the learner's.
@immutable
final class AnswerText {
  const AnswerText._(this.text, this.tokens);

  factory AnswerText.of(String text) => AnswerText._(
    text,
    [
      for (final m in _token.allMatches(text))
        (text: m[0]!, start: m.start, end: m.end),
    ].lock,
  );

  static const _tokenPattern = r'\S+';
  static final _token = RegExp(_tokenPattern);

  /// The tokenizer's pattern, then how it splits a fixed probe, with
  /// offsets. It is part of the grader version. The pattern catches any
  /// change to the pattern; the probe is a sample that catches changes in
  /// the code around it only where the probe exercises them.
  static final tokenizerFingerprint = jsonEncode([
    _tokenPattern,
    for (final t in AnswerText.of(_probe).tokens) [t.text, t.start, t.end],
  ]);

  // No-break space, em space, zero-width space, byte-order mark, a
  // combining accent and an emoji outside the 16-bit range (so offsets in
  // UTF-16 units and in code points differ), written as code points so the
  // source holds no invisible characters.
  static final _probe =
      ' a  b\tc\nd\r\ne${_char(0x00a0)}f${_char(0x2003)}g${_char(0x200b)}h'
      '${_char(0xfeff)}i "j" (k), -5 x!=y a;b \\l 東京は首都 é e${_char(0x0301)}. '
      '${_char(0x1f600)}z ';

  static String _char(int codePoint) => String.fromCharCode(codePoint);

  final String text;
  final IList<AnswerToken> tokens;

  bool get isBlank => tokens.isEmpty;
}

/// Consecutive tokens of the learner's answer, cited as evidence.
///
/// Only [Span.of] builds one, and only when the grader's position and its
/// copied tokens agree, so a span is always an exact slice of the answer.
@immutable
final class Span {
  const Span._({
    required this.start,
    required this.end,
    required this.charStart,
    required this.charEnd,
    required this.text,
  });

  /// The span whose first token is at [start] in [answer], if the answer's
  /// tokens from there equal [tokens] by raw string equality; otherwise null.
  static Span? of(AnswerText answer, int start, List<String> tokens) {
    final all = answer.tokens;
    // Subtracting keeps both sides small: `start + tokens.length` wraps
    // negative for a start near the int maximum, which the grader can send.
    if (tokens.isEmpty || start < 0 || start > all.length - tokens.length) {
      return null;
    }
    for (final (i, token) in tokens.indexed) {
      if (all[start + i].text != token) return null;
    }
    final first = all[start];
    final last = all[start + tokens.length - 1];
    return Span._(
      start: start,
      end: start + tokens.length,
      charStart: first.start,
      charEnd: last.end,
      text: answer.text.substring(first.start, last.end),
    );
  }

  /// The first token's position; [end] is one past the last token.
  final int start;
  final int end;

  /// Character offsets of [text] in the answer.
  final int charStart;
  final int charEnd;

  /// The cited words exactly as the learner wrote them, spacing included.
  final String text;

  int get length => end - start;

  /// The cited tokens, as the grader copied them.
  List<String> get tokens => [
    for (final t in AnswerText.of(text).tokens) t.text,
  ];

  /// The citation as the grader gave it: a token position and the tokens.
  Map<String, Object?> toJson() => {'start': start, 'tokens': tokens};

  /// Reads a citation written by [toJson] against [answer]; null unless it
  /// resolves to a span of [answer].
  static Span? fromJson(Object? raw, AnswerText answer) {
    if (raw case {
      'start': final int start,
      'tokens': final List<Object?> rawTokens,
    }) {
      final tokens = [
        for (final t in rawTokens)
          if (t case final String token) token,
      ];
      if (tokens.length != rawTokens.length) return null;
      return Span.of(answer, start, tokens);
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is Span &&
      other.start == start &&
      other.end == end &&
      other.charStart == charStart &&
      other.text == text;

  @override
  int get hashCode => Object.hash(start, end, charStart, text);

  @override
  String toString() => 'Span($start..$end: $text)';
}

/// The grader's judgement of one rubric criterion. A met or partial
/// judgement always carries the learner's words that support it.
@immutable
final class CriterionJudgement {
  const CriterionJudgement._(this.criterion, this.verdict, this.evidence);

  const CriterionJudgement.met(String criterion, Span evidence)
    : this._(criterion, CriterionVerdict.met, evidence);

  const CriterionJudgement.partial(String criterion, Span evidence)
    : this._(criterion, CriterionVerdict.partial, evidence);

  const CriterionJudgement.missed(String criterion)
    : this._(criterion, CriterionVerdict.missed, null);

  final String criterion;
  final CriterionVerdict verdict;

  /// Null exactly when [verdict] is [CriterionVerdict.missed].
  final Span? evidence;

  Map<String, Object?> toJson() => {
    'criterion': criterion,
    'verdict': verdict.name,
    'evidence': evidence?.toJson(),
  };

  /// Reads a judgement written by [toJson], resolving its evidence against
  /// [answer]; null when it does not hold one.
  static CriterionJudgement? fromJson(Object? raw, AnswerText answer) {
    if (raw case {
      'criterion': final String criterion,
      'verdict': final Object? rawVerdict,
      'evidence': final Object? evidence,
    }) {
      return switch ((
        CriterionVerdict.parse(rawVerdict),
        Span.fromJson(evidence, answer),
      )) {
        (CriterionVerdict.missed, _) =>
          evidence == null ? CriterionJudgement.missed(criterion) : null,
        (CriterionVerdict.met, final Span span) => CriterionJudgement.met(
          criterion,
          span,
        ),
        (CriterionVerdict.partial, final Span span) =>
          CriterionJudgement.partial(criterion, span),
        (CriterionVerdict.met || CriterionVerdict.partial, null) => null,
        (null, _) => null,
      };
    }
    return null;
  }
}

/// A wrong claim the answer makes, with the learner's words that make it.
@immutable
final class Misconception {
  const Misconception(this.claim, this.evidence);

  /// The grader's description of what is wrong.
  final String claim;
  final Span evidence;

  Map<String, Object?> toJson() => {
    'claim': claim,
    'evidence': evidence.toJson(),
  };

  /// Reads a misconception written by [toJson] against [answer]; null when
  /// it does not hold one.
  static Misconception? fromJson(Object? raw, AnswerText answer) {
    if (raw case {
      'claim': final String claim,
      'evidence': final Object? evidence,
    }) {
      return switch (Span.fromJson(evidence, answer)) {
        final Span span => Misconception(claim, span),
        null => null,
      };
    }
    return null;
  }
}

/// How criterion judgements become an FSRS rating. The grader never picks
/// the rating, and never gives [FsrsRating.easy]: a written answer shows
/// what was recalled, not how effortlessly.
enum RatingPolicy {
  /// [FsrsRating.good] when every criterion is met; [FsrsRating.hard] when
  /// none is missed and at least one is partial; otherwise
  /// [FsrsRating.again]. Any misconception is [FsrsRating.again].
  nothingMissed;

  /// The policy named [name], or null for a name this version doesn't know.
  static RatingPolicy? parse(Object? name) {
    for (final policy in values) {
      if (policy.name == name) return policy;
    }
    return null;
  }

  FsrsRating rate(
    Iterable<CriterionVerdict> verdicts, {
    required bool misconceived,
  }) => switch (this) {
    RatingPolicy.nothingMissed =>
      verdicts.isEmpty ||
              misconceived ||
              verdicts.contains(CriterionVerdict.missed)
          ? FsrsRating.again
          : verdicts.contains(CriterionVerdict.partial)
          ? FsrsRating.hard
          : FsrsRating.good,
  };
}

/// The Claude model the grader runs on.
@immutable
final class GraderModel {
  const GraderModel._(this.id);

  static const opus55 = GraderModel._('claude-opus-5-5');

  static final _shape = RegExp(r'^claude-[a-z0-9][a-z0-9.-]*$');

  /// Reads a model id; null unless it looks like a Claude model id.
  static GraderModel? parse(String raw) =>
      _shape.hasMatch(raw) ? GraderModel._(raw) : null;

  /// The id sent to the API.
  final String id;

  @override
  bool operator ==(Object other) => other is GraderModel && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => id;
}

/// A digest of what the grader model is shown: its prompt, its tool schema
/// and how answers are tokenized. Derived from their bytes, so any edit to
/// them changes it without anyone remembering to.
///
/// It does not cover the rules that read the grader's reply back (which
/// citations resolve, what makes a reply malformed). Code cannot hash
/// itself, so a change to those rules must be treated as a new version by
/// hand.
@immutable
final class PromptDigest {
  const PromptDigest._(this.hex);

  /// The first 12 hex digits of the SHA-256 of [promptBytes].
  factory PromptDigest.of(List<int> promptBytes) =>
      PromptDigest._(sha256.convert(promptBytes).toString().substring(0, 12));

  static final _shape = RegExp(r'^[0-9a-f]{12}$');

  /// Reads a digest written as its [hex]; null unless it is 12 lowercase
  /// hex digits.
  static PromptDigest? parse(String raw) =>
      _shape.hasMatch(raw) ? PromptDigest._(raw) : null;

  final String hex;

  @override
  bool operator ==(Object other) => other is PromptDigest && other.hex == hex;

  @override
  int get hashCode => hex.hashCode;

  @override
  String toString() => hex;
}

/// Which grader produced a receipt and how its judgements are rated, so
/// receipts from a changed prompt, model or policy are never pooled with
/// older ones, and a version that passed acceptance is exactly one version.
typedef GraderVersion =
    ({PromptDigest prompt, GraderModel model, RatingPolicy policy});

/// The JSON shape of a [GraderVersion].
extension GraderVersionJson on GraderVersion {
  Map<String, Object?> toJson() => {
    'prompt': prompt.hex,
    'model': model.id,
    'policy': policy.name,
  };
}

/// Reads a grader version written by [GraderVersionJson.toJson]; null when
/// any part of it is unknown or malformed.
GraderVersion? parseGraderVersion(Object? raw) {
  if (raw case {
    'prompt': final String rawPrompt,
    'model': final String rawModel,
    'policy': final String rawPolicy,
  }) {
    if ((
          PromptDigest.parse(rawPrompt),
          GraderModel.parse(rawModel),
          RatingPolicy.parse(rawPolicy),
        )
        case (
          final PromptDigest prompt,
          final GraderModel model,
          final RatingPolicy policy,
        )) {
      return (prompt: prompt, model: model, policy: policy);
    }
  }
  return null;
}

/// What the blind assessor decided about one answer, and why.
@immutable
final class AssessmentReceipt {
  const AssessmentReceipt({
    required this.judgements,
    required this.misconceptions,
    required this.feedback,
    required this.graderVersion,
    this.parroted = const ISetConst({}),
  });

  /// Reads a receipt written by [toJson] for the reply [answer]; null when
  /// it does not hold one, or a citation does not resolve against [answer].
  static AssessmentReceipt? fromJson(Object? raw, AnswerText answer) {
    if (raw case {
      'judgements': final List<Object?> rawJudgements,
      'misconceptions': final List<Object?> rawMisconceptions,
      'feedback': final String feedback,
      'graderVersion': final Object? rawVersion,
      'parroted': final List<Object?> rawParroted,
    }) {
      final version = parseGraderVersion(rawVersion);
      final judgements = [
        for (final j in rawJudgements) CriterionJudgement.fromJson(j, answer),
      ];
      final misconceptions = [
        for (final m in rawMisconceptions) Misconception.fromJson(m, answer),
      ];
      final parroted = [
        for (final p in rawParroted)
          if (p case final int index
              when index >= 0 && index < rawJudgements.length)
            index,
      ];
      if (version == null ||
          judgements.contains(null) ||
          misconceptions.contains(null) ||
          parroted.length != rawParroted.length) {
        return null;
      }
      return AssessmentReceipt(
        judgements: judgements.nonNulls.toIList(),
        misconceptions: misconceptions.nonNulls.toIList(),
        feedback: feedback,
        graderVersion: version,
        parroted: parroted.toISet(),
      );
    }
    return null;
  }

  /// One judgement per rubric criterion, in rubric order, as the grader
  /// gave it.
  final IList<CriterionJudgement> judgements;

  /// Indexes of the criteria the parroting check overturned: the grader
  /// credited them, but only with words the learner could already see.
  /// They count as missed.
  final ISet<int> parroted;

  /// Wrong claims the answer makes, each cited from it.
  final IList<Misconception> misconceptions;

  /// One line for the learner.
  final String feedback;

  final GraderVersion graderVersion;

  /// Each criterion's verdict once the parroting check has applied.
  List<CriterionVerdict> get verdicts => [
    for (final (i, j) in judgements.indexed)
      parroted.contains(i) ? CriterionVerdict.missed : j.verdict,
  ];

  FsrsRating get rating => graderVersion.policy.rate(
    verdicts,
    misconceived: misconceptions.isNotEmpty,
  );

  /// This receipt with the criteria at [indexes] overturned as parroted.
  AssessmentReceipt withParroted(Iterable<int> indexes) => AssessmentReceipt(
    judgements: judgements,
    misconceptions: misconceptions,
    feedback: feedback,
    graderVersion: graderVersion,
    parroted: indexes.toISet(),
  );

  Map<String, Object?> toJson() => {
    'judgements': [for (final j in judgements) j.toJson()],
    'misconceptions': [for (final m in misconceptions) m.toJson()],
    'feedback': feedback,
    'graderVersion': graderVersion.toJson(),
    'parroted': parroted.toList()..sort(),
  };
}

/// Why the assessor produced no receipt. The caller writes
/// [FsrsRating.again].
enum GradingFailure {
  /// The grader replied without calling the grading tool.
  noToolCall,

  /// The tool call did not hold one valid judgement per criterion.
  malformed,

  /// A citation's tokens are not the answer's tokens at its position.
  unresolvedCitation,

  /// The request to the grader failed.
  requestFailed;

  /// The failure named [name], or null for a name this version doesn't know.
  static GradingFailure? parse(Object? name) {
    for (final failure in values) {
      if (failure.name == name) return failure;
    }
    return null;
  }
}

/// Which of the three outcomes an [AssessmentOutcome] is, as stored.
enum AssessmentOutcomeKind {
  graded,
  unanswered,
  gradingFailed;

  /// The kind named [name], or null for a name this version doesn't know.
  static AssessmentOutcomeKind? parse(Object? name) {
    for (final kind in values) {
      if (kind.name == name) return kind;
    }
    return null;
  }
}

sealed class AssessmentOutcome {
  const AssessmentOutcome();

  /// Reads an outcome stored as its [kind] and [detailJson] for the reply
  /// [answer]; null when the two do not hold one.
  static AssessmentOutcome? parse(
    AssessmentOutcomeKind kind,
    Object? detailJson,
    AnswerText answer,
  ) {
    switch (kind) {
      case AssessmentOutcomeKind.graded:
        final receipt = AssessmentReceipt.fromJson(detailJson, answer);
        return receipt == null ? null : Graded(receipt);
      case AssessmentOutcomeKind.unanswered:
        return detailJson == null ? const Unanswered() : null;
      case AssessmentOutcomeKind.gradingFailed:
        if (detailJson case {
          'failure': final Object? rawFailure,
          'detail': final String text,
        }) {
          final failure = GradingFailure.parse(rawFailure);
          return failure == null ? null : GradingFailed(failure, text);
        }
        return null;
    }
  }

  AssessmentOutcomeKind get kind => switch (this) {
    Graded() => AssessmentOutcomeKind.graded,
    Unanswered() => AssessmentOutcomeKind.unanswered,
    GradingFailed() => AssessmentOutcomeKind.gradingFailed,
  };

  /// What this outcome holds beyond its [kind], as JSON: the receipt, the
  /// failure, or null when unanswered.
  Object? get detailJson => switch (this) {
    Graded(:final receipt) => receipt.toJson(),
    Unanswered() => null,
    GradingFailed(:final failure, :final detail) => {
      'failure': failure.name,
      'detail': detail,
    },
  };

  /// The rating to write to the schedule. Only a successful grading can
  /// lengthen the interval; there is no self-rating fallback.
  FsrsRating get scheduledRating;
}

/// The grader judged the answer.
final class Graded extends AssessmentOutcome {
  const Graded(this.receipt);
  final AssessmentReceipt receipt;

  @override
  FsrsRating get scheduledRating => receipt.rating;
}

/// The answer was blank, so nothing was sent to the grader.
final class Unanswered extends AssessmentOutcome {
  const Unanswered();

  @override
  FsrsRating get scheduledRating => FsrsRating.again;
}

/// The grader could not grade the answer. Again never lengthens the
/// interval, and it takes the concept out of the due queue, so a concept
/// the grader cannot grade is not stuck there.
final class GradingFailed extends AssessmentOutcome {
  const GradingFailed(this.failure, this.detail);
  final GradingFailure failure;
  final String detail;

  @override
  FsrsRating get scheduledRating => FsrsRating.again;
}
