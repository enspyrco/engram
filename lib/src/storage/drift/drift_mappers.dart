import 'dart:convert';

import 'package:drift/drift.dart';

import '../../models/assessment.dart';
import '../../models/concept.dart';
import '../../models/document_metadata.dart';
import '../../models/concept_meeting.dart';
import '../../models/concept_schedule.dart';
import '../../models/evidence_event.dart';
import '../../models/opening.dart';
import '../../models/relationship.dart';
import '../../models/rubric.dart';
import '../../models/topic.dart';
import 'engram_database.dart';

// ---------------------------------------------------------------------------
// Concept ↔ DriftConcept
// ---------------------------------------------------------------------------

/// Maps a domain [Concept] to a Drift companion for insertion.
///
/// Pass [hlc] to stamp the row with a CRDT timestamp. If omitted, the
/// database default (empty string) is used. `embedding` is omitted
/// (reserved for #39).
extension ConceptToCompanion on Concept {
  DriftConceptsCompanion toCompanion({String hlc = ''}) {
    return DriftConceptsCompanion.insert(
      id: id,
      name: name,
      description: description,
      sourceDocumentId: sourceDocumentId,
      tags: tags,
      parentConceptId:
          parentConceptId != null
              ? Value(parentConceptId)
              : const Value.absent(),
      hlc: Value(hlc),
    );
  }
}

/// Maps a Drift row back to a domain [Concept].
///
/// `embedding` and `hlc` are storage-only columns and are not surfaced
/// in the domain model.
extension DriftConceptToDomain on DriftConcept {
  Concept toDomain() {
    return Concept(
      id: id,
      name: name,
      description: description,
      sourceDocumentId: sourceDocumentId,
      tags: tags.toList(),
      parentConceptId: parentConceptId,
    );
  }

  /// Produces a companion that preserves all columns including `hlc` and
  /// `isDeleted`. Used by [mergeChangeset] to re-insert incoming rows
  /// with their original HLC timestamps (not re-stamped).
  DriftConceptsCompanion toInsertCompanion() => DriftConceptsCompanion.insert(
    id: id,
    name: name,
    description: description,
    sourceDocumentId: sourceDocumentId,
    tags: tags,
    parentConceptId:
        parentConceptId != null ? Value(parentConceptId) : const Value.absent(),
    embedding: embedding != null ? Value(embedding) : const Value.absent(),
    hlc: Value(hlc),
    isDeleted: Value(isDeleted),
  );
}

// ---------------------------------------------------------------------------
// Relationship ↔ DriftRelationship
// ---------------------------------------------------------------------------

/// Maps a domain [Relationship] to a Drift companion for insertion.
///
/// Always stores [Relationship.resolvedType] (never null) — the DB column
/// is non-nullable, matching [Relationship.toJson] behaviour.
extension RelationshipToCompanion on Relationship {
  DriftRelationshipsCompanion toCompanion({String hlc = ''}) {
    return DriftRelationshipsCompanion.insert(
      id: id,
      fromConceptId: fromConceptId,
      toConceptId: toConceptId,
      label: label,
      description:
          description != null ? Value(description) : const Value.absent(),
      type: resolvedType,
      passages: Value(passages),
      hlc: Value(hlc),
    );
  }
}

/// Maps a Drift row back to a domain [Relationship].
///
/// The `type` column is always populated in the database, so we pass it
/// through as an explicit type (not null).
extension DriftRelationshipToDomain on DriftRelationship {
  Relationship toDomain() {
    return Relationship(
      id: id,
      fromConceptId: fromConceptId,
      toConceptId: toConceptId,
      label: label,
      description: description,
      type: type,
      passages: passages,
    );
  }

  /// Produces a companion preserving all columns including `hlc` and
  /// `isDeleted` for CRDT merge.
  DriftRelationshipsCompanion toInsertCompanion() =>
      DriftRelationshipsCompanion.insert(
        id: id,
        fromConceptId: fromConceptId,
        toConceptId: toConceptId,
        label: label,
        description:
            description != null ? Value(description) : const Value.absent(),
        type: type,
        passages: Value(passages),
        hlc: Value(hlc),
        isDeleted: Value(isDeleted),
      );
}

// ---------------------------------------------------------------------------
// ConceptSchedule ↔ ConceptScheduleRow
// ---------------------------------------------------------------------------

/// Maps a [ConceptSchedule] to a Drift companion for insertion.
///
/// DateTime fields are stored as ISO 8601 strings.
extension ConceptScheduleToCompanion on ConceptSchedule {
  ConceptSchedulesCompanion toCompanion({String hlc = ''}) =>
      ConceptSchedulesCompanion.insert(
        conceptId: conceptId,
        difficulty: difficulty,
        stability: stability,
        fsrsState: fsrsState,
        lapses: lapses,
        lastReview: lastReview.toIso8601String(),
        nextReview: nextReview.toIso8601String(),
        reviewCount: reviewCount,
        hlc: Value(hlc),
      );
}

/// Maps a Drift row back to a [ConceptSchedule].
extension ConceptScheduleRowToDomain on ConceptScheduleRow {
  /// The schedule this row holds, or null if the row is not a valid one.
  ConceptSchedule? toDomain() => switch ((
    DateTime.tryParse(lastReview),
    DateTime.tryParse(nextReview),
  )) {
    (final DateTime last, final DateTime next) => ConceptSchedule.parse(
      conceptId: conceptId,
      difficulty: difficulty,
      stability: stability,
      fsrsState: fsrsState.value,
      lapses: lapses,
      lastReview: last,
      nextReview: next,
      reviewCount: reviewCount,
    ),
    _ => null,
  };

  /// Produces a companion preserving all columns including `hlc` and
  /// `isDeleted` for CRDT merge.
  ConceptSchedulesCompanion toInsertCompanion() =>
      ConceptSchedulesCompanion.insert(
        conceptId: conceptId,
        difficulty: difficulty,
        stability: stability,
        fsrsState: fsrsState,
        lapses: lapses,
        lastReview: lastReview,
        nextReview: nextReview,
        reviewCount: reviewCount,
        hlc: Value(hlc),
        isDeleted: Value(isDeleted),
      );
}

// ---------------------------------------------------------------------------
// ConceptMeeting ↔ ConceptMeetingRow
// ---------------------------------------------------------------------------

/// Maps a [ConceptMeeting] to a Drift companion for insertion.
extension ConceptMeetingToCompanion on ConceptMeeting {
  ConceptMeetingsCompanion toCompanion({String hlc = ''}) =>
      ConceptMeetingsCompanion.insert(
        id: id,
        conceptId: conceptId,
        metAt: metAt.toIso8601String(),
        kind: kind,
        hlc: Value(hlc),
      );
}

/// Maps a Drift row back to a [ConceptMeeting].
extension ConceptMeetingRowToDomain on ConceptMeetingRow {
  /// The meeting this row holds, or null if its time does not parse.
  ConceptMeeting? toDomain() => switch (DateTime.tryParse(metAt)) {
    final DateTime at => ConceptMeeting(
      id: id,
      conceptId: conceptId,
      metAt: at,
      kind: kind,
    ),
    null => null,
  };

  /// Produces a companion preserving all columns including `hlc` for CRDT
  /// merge.
  ConceptMeetingsCompanion toInsertCompanion() =>
      ConceptMeetingsCompanion.insert(
        id: id,
        conceptId: conceptId,
        metAt: metAt,
        kind: kind,
        hlc: Value(hlc),
      );
}

// ---------------------------------------------------------------------------
// EvidenceEvent ↔ EvidenceEventRow
// ---------------------------------------------------------------------------

/// Maps an [EvidenceEvent] to a Drift companion for insertion.
extension EvidenceEventToCompanion on EvidenceEvent {
  EvidenceEventsCompanion toCompanion({String hlc = ''}) =>
      EvidenceEventsCompanion.insert(
        id: id,
        walkId: walkId,
        position: position,
        openingKind: openingKind.name,
        openingText: openingText,
        rubric: jsonEncode(rubric.toJson()),
        conceptId: conceptId,
        replyText: reply.text,
        outcomeKind: outcome.kind.name,
        outcomeDetail: Value(switch (outcome.detailJson) {
          final Object detail => jsonEncode(detail),
          null => null,
        }),
        graderVersion: jsonEncode(graderVersion.toJson()),
        countsAs: Value(countsAs?.name),
        visibleTextDigest: visibleTextDigest.hex,
        conceptMetSinceLastReview: conceptMetSinceLastReview,
        occurredAt: occurredAt.toIso8601String(),
        hlc: Value(hlc),
      );
}

/// The JSON value [text] holds, wrapped so a JSON null is told apart from
/// text that is not JSON, which gives null.
({Object? value})? _decodeJson(String text) {
  try {
    return (value: jsonDecode(text));
  } on FormatException {
    return null;
  }
}

/// Maps a Drift row back to an [EvidenceEvent].
extension EvidenceEventRowToDomain on EvidenceEventRow {
  /// The event this row holds, or null when any column holds text this
  /// version cannot read.
  EvidenceEvent? toDomain() {
    final reply = AnswerText.of(replyText);
    final openingKind = OpeningKind.parse(this.openingKind);
    final outcomeKind = AssessmentOutcomeKind.parse(this.outcomeKind);
    final detail = switch (outcomeDetail) {
      final String text => _decodeJson(text),
      null => (value: null),
    };
    final outcome = switch ((outcomeKind, detail)) {
      (final AssessmentOutcomeKind kind, (:final value)) =>
        AssessmentOutcome.parse(kind, value, reply),
      _ => null,
    };
    final countsAs = switch (this.countsAs) {
      final String name => ExchangeCountsAs.parse(name),
      null => null,
    };
    final rubric = Rubric.parseJsonText(this.rubric);
    final version = parseGraderVersion(_decodeJson(graderVersion)?.value);
    final digest = VisibleTextDigest.parse(visibleTextDigest);
    final at = DateTime.tryParse(occurredAt);
    if (openingKind == null ||
        outcome == null ||
        (this.countsAs != null && countsAs == null) ||
        rubric == null ||
        version == null ||
        digest == null ||
        at == null) {
      return null;
    }
    return EvidenceEvent(
      id: id,
      walkId: walkId,
      position: position,
      openingKind: openingKind,
      openingText: openingText,
      rubric: rubric,
      conceptId: conceptId,
      reply: reply,
      outcome: outcome,
      graderVersion: version,
      countsAs: countsAs,
      visibleTextDigest: digest,
      conceptMetSinceLastReview: conceptMetSinceLastReview,
      occurredAt: at,
    );
  }

  /// Produces a companion preserving all columns including `hlc` for CRDT
  /// merge.
  EvidenceEventsCompanion toInsertCompanion() => EvidenceEventsCompanion.insert(
    id: id,
    walkId: walkId,
    position: position,
    openingKind: openingKind,
    openingText: openingText,
    rubric: rubric,
    conceptId: conceptId,
    replyText: replyText,
    outcomeKind: outcomeKind,
    outcomeDetail: Value(outcomeDetail),
    graderVersion: graderVersion,
    countsAs: Value(countsAs),
    visibleTextDigest: visibleTextDigest,
    conceptMetSinceLastReview: conceptMetSinceLastReview,
    occurredAt: occurredAt,
    hlc: Value(hlc),
  );
}

// ---------------------------------------------------------------------------
// DocumentMetadata ↔ DriftDocument
// ---------------------------------------------------------------------------

/// Maps a domain [DocumentMetadata] to a Drift companion for insertion.
///
/// Note: [DocumentMetadata.updatedAt] is already a String (Outline API
/// passthrough), so it maps directly. [DocumentMetadata.ingestedAt] is a
/// DateTime that we convert to ISO 8601.
extension DocumentMetadataToCompanion on DocumentMetadata {
  DriftDocumentsCompanion toCompanion({String hlc = ''}) {
    return DriftDocumentsCompanion.insert(
      documentId: documentId,
      title: title,
      updatedAt: updatedAt,
      ingestedAt: ingestedAt.toIso8601String(),
      collectionId:
          collectionId != null ? Value(collectionId) : const Value.absent(),
      collectionName:
          collectionName != null ? Value(collectionName) : const Value.absent(),
      ingestedText:
          ingestedText != null ? Value(ingestedText) : const Value.absent(),
      hlc: Value(hlc),
    );
  }
}

/// Maps a Drift row back to a domain [DocumentMetadata].
extension DriftDocumentToDomain on DriftDocument {
  DocumentMetadata toDomain() {
    return DocumentMetadata(
      documentId: documentId,
      title: title,
      updatedAt: updatedAt,
      ingestedAt: DateTime.parse(ingestedAt),
      collectionId: collectionId,
      collectionName: collectionName,
      ingestedText: ingestedText,
    );
  }

  /// Produces a companion preserving all columns including `hlc` and
  /// `isDeleted` for CRDT merge.
  DriftDocumentsCompanion toInsertCompanion() => DriftDocumentsCompanion.insert(
    documentId: documentId,
    title: title,
    updatedAt: updatedAt,
    ingestedAt: ingestedAt,
    collectionId:
        collectionId != null ? Value(collectionId) : const Value.absent(),
    collectionName:
        collectionName != null ? Value(collectionName) : const Value.absent(),
    ingestedText:
        ingestedText != null ? Value(ingestedText) : const Value.absent(),
    hlc: Value(hlc),
    isDeleted: Value(isDeleted),
  );
}

// ---------------------------------------------------------------------------
// Topic ↔ DriftTopic + DriftTopicDocuments
// ---------------------------------------------------------------------------

/// Maps a domain [Topic] to a Drift companion for insertion.
///
/// Only produces the [DriftTopicsCompanion] — the caller is responsible for
/// creating [DriftTopicDocumentsCompanion] rows for each document ID in the
/// topic's [Topic.documentIds] set.
extension TopicToCompanion on Topic {
  DriftTopicsCompanion toCompanion({String hlc = ''}) {
    return DriftTopicsCompanion.insert(
      id: id,
      name: name,
      description:
          description != null ? Value(description) : const Value.absent(),
      createdAt: createdAt.toIso8601String(),
      lastIngestedAt:
          lastIngestedAt != null
              ? Value(lastIngestedAt!.toIso8601String())
              : const Value.absent(),
      hlc: Value(hlc),
    );
  }
}

/// Maps a Drift row back to a domain [Topic].
///
/// Requires [documentIds] to be passed in, since topic–document
/// relationships are stored in the separate [DriftTopicDocuments] join table.
extension DriftTopicToDomain on DriftTopic {
  Topic toDomain({required Set<String> documentIds}) {
    return Topic(
      id: id,
      name: name,
      description: description,
      documentIds: documentIds,
      createdAt: DateTime.parse(createdAt),
      lastIngestedAt:
          lastIngestedAt != null ? DateTime.parse(lastIngestedAt!) : null,
    );
  }

  /// Produces a companion preserving all columns including `hlc` and
  /// `isDeleted` for CRDT merge.
  DriftTopicsCompanion toInsertCompanion() => DriftTopicsCompanion.insert(
    id: id,
    name: name,
    description:
        description != null ? Value(description) : const Value.absent(),
    createdAt: createdAt,
    lastIngestedAt:
        lastIngestedAt != null ? Value(lastIngestedAt) : const Value.absent(),
    hlc: Value(hlc),
    isDeleted: Value(isDeleted),
  );
}

/// Produces a companion preserving all columns including `hlc` and
/// `isDeleted` for CRDT merge.
extension DriftTopicDocumentToInsertCompanion on DriftTopicDocument {
  DriftTopicDocumentsCompanion toInsertCompanion() =>
      DriftTopicDocumentsCompanion.insert(
        topicId: topicId,
        documentId: documentId,
        hlc: Value(hlc),
        isDeleted: Value(isDeleted),
      );
}
