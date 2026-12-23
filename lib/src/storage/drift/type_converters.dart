import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';

import '../../engine/fsrs_engine.dart';
import '../../models/concept_meeting.dart';
import '../../models/relationship.dart';
import '../../models/source_passage.dart';

/// Converts an [IList<String>] to/from a JSON-encoded TEXT column.
///
/// Used for the `tags` field on concepts, which is a list of strings that
/// we never query independently — so JSON TEXT is more efficient than a
/// separate join table.
class IListStringConverter extends TypeConverter<IList<String>, String> {
  const IListStringConverter();

  @override
  IList<String> fromSql(String fromDb) {
    final decoded = jsonDecode(fromDb) as List<dynamic>;
    return decoded.map((e) => e as String).toIList();
  }

  @override
  String toSql(IList<String> value) {
    return jsonEncode(value.toList());
  }
}

/// Converts a [RelationshipType] to/from its [name] as a TEXT column.
///
/// Stores the enum's Dart name (e.g. `'prerequisite'`, `'composition'`).
/// On read, falls back to [RelationshipType.relatedTo] for unknown values
/// to handle forward compatibility if new types are added later.
class RelationshipTypeConverter
    extends TypeConverter<RelationshipType, String> {
  const RelationshipTypeConverter();

  @override
  RelationshipType fromSql(String fromDb) {
    return RelationshipType.tryParse(fromDb) ?? RelationshipType.relatedTo;
  }

  @override
  String toSql(RelationshipType value) {
    return value.name;
  }
}

/// Converts a relationship's [SourcePassage] list to/from JSON TEXT.
///
/// Entries that no longer parse are dropped on read, the way
/// [Relationship.fromJson] drops them.
class SourcePassageListConverter
    extends TypeConverter<IList<SourcePassage>, String> {
  const SourcePassageListConverter();

  @override
  IList<SourcePassage> fromSql(String fromDb) => switch (jsonDecode(fromDb)) {
    final List<dynamic> raw => raw.map(SourcePassage.parse).nonNulls.toIList(),
    _ => const IListConst([]),
  };

  @override
  String toSql(IList<SourcePassage> value) =>
      jsonEncode([for (final p in value) p.toJson()]);
}

/// Converts a [FsrsState] to/from its FSRS state number as an INTEGER column.
///
/// Only valid states are ever written, so an unknown number is corruption.
class FsrsStateConverter extends TypeConverter<FsrsState, int> {
  const FsrsStateConverter();

  @override
  FsrsState fromSql(int fromDb) =>
      FsrsState.parse(fromDb) ??
      (throw FormatException('Unknown FSRS state $fromDb'));

  @override
  int toSql(FsrsState value) => value.value;
}

/// Converts a [ConceptMeetingKind] to/from its name as a TEXT column.
///
/// Rows from peers are filtered to known kinds before they are stored, so an
/// unknown name is corruption.
class ConceptMeetingKindConverter
    extends TypeConverter<ConceptMeetingKind, String> {
  const ConceptMeetingKindConverter();

  @override
  ConceptMeetingKind fromSql(String fromDb) =>
      ConceptMeetingKind.parse(fromDb) ??
      (throw FormatException('Unknown concept meeting kind $fromDb'));

  @override
  String toSql(ConceptMeetingKind value) => value.name;
}
