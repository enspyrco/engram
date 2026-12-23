import 'package:meta/meta.dart';

/// How a learner met a concept in one of their walks.
enum ConceptMeetingKind {
  /// A narrated story taught the concept.
  storyTaught,

  /// The learner answered an opening about the concept.
  openingAnswered,

  /// The learner read or marked a passage on the concept.
  passageRead;

  /// The kind named [name], or null for a name this version doesn't know.
  static ConceptMeetingKind? parse(String name) {
    for (final kind in values) {
      if (kind.name == name) return kind;
    }
    return null;
  }
}

/// One time a learner met a concept. A concept is met once it has any
/// meeting, and a concept opens once each of its prerequisites is met.
@immutable
final class ConceptMeeting {
  const ConceptMeeting({
    required this.id,
    required this.conceptId,
    required this.metAt,
    required this.kind,
  });

  /// Reads a meeting from [toJson]'s shape; throws [FormatException] when
  /// the JSON does not hold one.
  factory ConceptMeeting.fromJson(Map<String, dynamic> json) {
    final meeting = switch ((
      json['id'],
      json['conceptId'],
      json['metAt'],
      json['kind'],
    )) {
      (
        final String id,
        final String conceptId,
        final String metAt,
        final String kind,
      ) =>
        switch ((DateTime.tryParse(metAt), ConceptMeetingKind.parse(kind))) {
          (final DateTime at, final ConceptMeetingKind kind) => ConceptMeeting(
            id: id,
            conceptId: conceptId,
            metAt: at,
            kind: kind,
          ),
          _ => null,
        },
      _ => null,
    };
    if (meeting == null) {
      throw FormatException('Not a concept meeting: $json');
    }
    return meeting;
  }

  final String id;
  final String conceptId;
  final DateTime metAt;
  final ConceptMeetingKind kind;

  Map<String, dynamic> toJson() => {
    'id': id,
    'conceptId': conceptId,
    'metAt': metAt.toIso8601String(),
    'kind': kind.name,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ConceptMeeting &&
          other.id == id &&
          other.conceptId == conceptId &&
          other.metAt == metAt &&
          other.kind == kind;

  @override
  int get hashCode => Object.hash(id, conceptId, metAt, kind);

  @override
  String toString() => 'ConceptMeeting($conceptId by ${kind.name})';
}
