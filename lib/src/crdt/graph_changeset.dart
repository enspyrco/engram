import 'dart:convert';

import 'package:fast_immutable_collections/fast_immutable_collections.dart';

import '../engine/fsrs_engine.dart';
import '../models/concept_meeting.dart';
import '../storage/drift/drift_mappers.dart';
import '../storage/drift/engram_database.dart';
import '../storage/drift/type_converters.dart';

/// A typed changeset containing modified rows across all knowledge graph tables.
///
/// Used by the CRDT sync layer to exchange changes between replicas. Each
/// device generates a changeset of rows modified since a given HLC, and
/// merges incoming changesets using last-write-wins per row.
///
/// Internally uses Drift data classes for type safety. Serializes to/from
/// `Map<String, List<Map<String, Object?>>>` (table name → list of column
/// maps) for wire transport — compatible with `package:crdt`'s
/// `CrdtChangeset` typedef.
class GraphChangeset {
  const GraphChangeset({
    this.concepts = const [],
    this.relationships = const [],
    this.conceptSchedules = const [],
    this.conceptMeetings = const [],
    this.evidenceEvents = const [],
    this.documents = const [],
    this.topics = const [],
    this.topicDocuments = const [],
  });

  /// Deserializes from wire format.
  ///
  /// Missing table keys are treated as empty lists (partial changesets are
  /// valid — a device may only have changes in some tables).
  factory GraphChangeset.fromJson(Map<String, dynamic> json) {
    return GraphChangeset(
      concepts: _parseList(json['drift_concepts'], _conceptFromJson),
      relationships: _parseList(
        json['drift_relationships'],
        _relationshipFromJson,
      ),
      conceptSchedules: _parseRows(
        json['concept_schedules'],
        _conceptScheduleFromJson,
      ),
      conceptMeetings: _parseRows(
        json['concept_meetings'],
        _conceptMeetingFromJson,
      ),
      evidenceEvents: _parseRows(
        json['evidence_events'],
        _evidenceEventFromJson,
      ),
      documents: _parseList(json['drift_documents'], _documentFromJson),
      topics: _parseList(json['drift_topics'], _topicFromJson),
      topicDocuments: _parseList(
        json['drift_topic_documents'],
        _topicDocumentFromJson,
      ),
    );
  }

  final List<DriftConcept> concepts;
  final List<DriftRelationship> relationships;
  final List<ConceptScheduleRow> conceptSchedules;
  final List<ConceptMeetingRow> conceptMeetings;
  final List<EvidenceEventRow> evidenceEvents;
  final List<DriftDocument> documents;
  final List<DriftTopic> topics;
  final List<DriftTopicDocument> topicDocuments;

  /// Whether the changeset contains no rows at all.
  bool get isEmpty =>
      concepts.isEmpty &&
      relationships.isEmpty &&
      conceptSchedules.isEmpty &&
      conceptMeetings.isEmpty &&
      evidenceEvents.isEmpty &&
      documents.isEmpty &&
      topics.isEmpty &&
      topicDocuments.isEmpty;

  /// Total number of rows across all tables.
  int get recordCount =>
      concepts.length +
      relationships.length +
      conceptSchedules.length +
      conceptMeetings.length +
      evidenceEvents.length +
      documents.length +
      topics.length +
      topicDocuments.length;

  /// The lexicographically highest HLC across all rows, or empty string if
  /// the changeset is empty.
  ///
  /// Becomes the push bookmark once pushed: every later local write carries
  /// a higher clock. Not a log position, since a late push carries old
  /// clocks.
  String get maxHlc {
    if (isEmpty) return '';

    var best = '';
    for (final c in concepts) {
      if (c.hlc.compareTo(best) > 0) best = c.hlc;
    }
    for (final r in relationships) {
      if (r.hlc.compareTo(best) > 0) best = r.hlc;
    }
    for (final s in conceptSchedules) {
      if (s.hlc.compareTo(best) > 0) best = s.hlc;
    }
    for (final m in conceptMeetings) {
      if (m.hlc.compareTo(best) > 0) best = m.hlc;
    }
    for (final e in evidenceEvents) {
      if (e.hlc.compareTo(best) > 0) best = e.hlc;
    }
    for (final d in documents) {
      if (d.hlc.compareTo(best) > 0) best = d.hlc;
    }
    for (final t in topics) {
      if (t.hlc.compareTo(best) > 0) best = t.hlc;
    }
    for (final td in topicDocuments) {
      if (td.hlc.compareTo(best) > 0) best = td.hlc;
    }
    return best;
  }

  /// Serializes to wire format using SQL column names.
  ///
  /// TypeConverter columns (`tags`, `type`, `passages`, `fsrs_state`, `kind`)
  /// are serialized through their `toSql()` methods so the wire format uses
  /// raw SQL values.
  Map<String, List<Map<String, Object?>>> toJson() {
    return {
      if (concepts.isNotEmpty)
        'drift_concepts': concepts.map(_conceptToJson).toList(),
      if (relationships.isNotEmpty)
        'drift_relationships': relationships.map(_relationshipToJson).toList(),
      if (conceptSchedules.isNotEmpty)
        'concept_schedules':
            conceptSchedules.map(_conceptScheduleToJson).toList(),
      if (conceptMeetings.isNotEmpty)
        'concept_meetings': conceptMeetings.map(_conceptMeetingToJson).toList(),
      if (evidenceEvents.isNotEmpty)
        'evidence_events': evidenceEvents.map(_evidenceEventToJson).toList(),
      if (documents.isNotEmpty)
        'drift_documents': documents.map(_documentToJson).toList(),
      if (topics.isNotEmpty) 'drift_topics': topics.map(_topicToJson).toList(),
      if (topicDocuments.isNotEmpty)
        'drift_topic_documents':
            topicDocuments.map(_topicDocumentToJson).toList(),
    };
  }

  // ---------------------------------------------------------------------------
  // Serialization helpers — Drift data class → JSON map (SQL column names)
  // ---------------------------------------------------------------------------

  static const _tagsConverter = IListStringConverter();
  static const _fsrsStateConverter = FsrsStateConverter();
  static const _meetingKindConverter = ConceptMeetingKindConverter();
  static const _typeConverter = RelationshipTypeConverter();
  static const _passagesConverter = SourcePassageListConverter();

  static Map<String, Object?> _conceptToJson(DriftConcept c) => {
    'id': c.id,
    'name': c.name,
    'description': c.description,
    'source_document_id': c.sourceDocumentId,
    'tags': _tagsConverter.toSql(c.tags),
    'parent_concept_id': c.parentConceptId,
    'embedding': c.embedding != null ? base64Encode(c.embedding!) : null,
    'hlc': c.hlc,
    'is_deleted': c.isDeleted ? 1 : 0,
  };

  static Map<String, Object?> _relationshipToJson(DriftRelationship r) => {
    'id': r.id,
    'from_concept_id': r.fromConceptId,
    'to_concept_id': r.toConceptId,
    'label': r.label,
    'description': r.description,
    'type': _typeConverter.toSql(r.type),
    'passages': _passagesConverter.toSql(r.passages),
    'hlc': r.hlc,
    'is_deleted': r.isDeleted ? 1 : 0,
  };

  static Map<String, Object?> _conceptScheduleToJson(ConceptScheduleRow s) => {
    'concept_id': s.conceptId,
    'difficulty': s.difficulty,
    'stability': s.stability,
    'fsrs_state': _fsrsStateConverter.toSql(s.fsrsState),
    'lapses': s.lapses,
    'last_review': s.lastReview,
    'next_review': s.nextReview,
    'review_count': s.reviewCount,
    'hlc': s.hlc,
    'is_deleted': s.isDeleted ? 1 : 0,
  };

  static Map<String, Object?> _conceptMeetingToJson(ConceptMeetingRow m) => {
    'id': m.id,
    'concept_id': m.conceptId,
    'met_at': m.metAt,
    'kind': _meetingKindConverter.toSql(m.kind),
    'hlc': m.hlc,
  };

  static Map<String, Object?> _evidenceEventToJson(EvidenceEventRow e) => {
    'id': e.id,
    'walk_id': e.walkId,
    'position': e.position,
    'opening_kind': e.openingKind,
    'opening_text': e.openingText,
    'rubric': e.rubric,
    'concept_id': e.conceptId,
    'reply_text': e.replyText,
    'outcome_kind': e.outcomeKind,
    'outcome_detail': e.outcomeDetail,
    'grader_version': e.graderVersion,
    'counts_as': e.countsAs,
    'visible_text_digest': e.visibleTextDigest,
    'concept_met_since_last_review': e.conceptMetSinceLastReview ? 1 : 0,
    'occurred_at': e.occurredAt,
    'hlc': e.hlc,
  };

  static Map<String, Object?> _documentToJson(DriftDocument d) => {
    'document_id': d.documentId,
    'title': d.title,
    'updated_at': d.updatedAt,
    'ingested_at': d.ingestedAt,
    'collection_id': d.collectionId,
    'collection_name': d.collectionName,
    'ingested_text': d.ingestedText,
    'hlc': d.hlc,
    'is_deleted': d.isDeleted ? 1 : 0,
  };

  static Map<String, Object?> _topicToJson(DriftTopic t) => {
    'id': t.id,
    'name': t.name,
    'description': t.description,
    'created_at': t.createdAt,
    'last_ingested_at': t.lastIngestedAt,
    'hlc': t.hlc,
    'is_deleted': t.isDeleted ? 1 : 0,
  };

  static Map<String, Object?> _topicDocumentToJson(DriftTopicDocument td) => {
    'topic_id': td.topicId,
    'document_id': td.documentId,
    'hlc': td.hlc,
    'is_deleted': td.isDeleted ? 1 : 0,
  };

  // ---------------------------------------------------------------------------
  // Deserialization helpers — JSON map → Drift data class
  // ---------------------------------------------------------------------------

  static List<T> _parseList<T>(
    dynamic raw,
    T Function(Map<String, dynamic>) parser,
  ) {
    if (raw == null) return const [];
    final list = raw as List<dynamic>;
    return list.map((e) => parser(e as Map<String, dynamic>)).toList();
  }

  /// Like [_parseList], dropping the rows [parser] returns null for.
  static List<T> _parseRows<T extends Object>(
    dynamic raw,
    T? Function(Map<String, dynamic>) parser,
  ) => _parseList(raw, parser).nonNulls.toList();

  static DriftConcept _conceptFromJson(Map<String, dynamic> m) {
    return DriftConcept(
      id: m['id'] as String,
      name: m['name'] as String,
      description: m['description'] as String,
      sourceDocumentId: m['source_document_id'] as String,
      tags: _tagsConverter.fromSql(m['tags'] as String),
      parentConceptId: m['parent_concept_id'] as String?,
      embedding:
          m['embedding'] != null
              ? base64Decode(m['embedding'] as String)
              : null,
      hlc: m['hlc'] as String,
      isDeleted: _parseBool(m['is_deleted']),
    );
  }

  static DriftRelationship _relationshipFromJson(Map<String, dynamic> m) {
    return DriftRelationship(
      id: m['id'] as String,
      fromConceptId: m['from_concept_id'] as String,
      toConceptId: m['to_concept_id'] as String,
      label: m['label'] as String,
      description: m['description'] as String?,
      type: _typeConverter.fromSql(m['type'] as String),
      // Absent from peers that predate passages.
      passages: switch (m['passages']) {
        final String json => _passagesConverter.fromSql(json),
        _ => const IListConst([]),
      },
      hlc: m['hlc'] as String,
      isDeleted: _parseBool(m['is_deleted']),
    );
  }

  /// A peer's schedule row, or null when its FSRS state is not one this
  /// version knows.
  static ConceptScheduleRow? _conceptScheduleFromJson(Map<String, dynamic> m) {
    final state = FsrsState.parse(m['fsrs_state'] as int);
    if (state == null) return null;
    return ConceptScheduleRow(
      conceptId: m['concept_id'] as String,
      difficulty: (m['difficulty'] as num).toDouble(),
      stability: (m['stability'] as num).toDouble(),
      fsrsState: state,
      lapses: m['lapses'] as int,
      lastReview: m['last_review'] as String,
      nextReview: m['next_review'] as String,
      reviewCount: m['review_count'] as int,
      hlc: m['hlc'] as String,
      isDeleted: _parseBool(m['is_deleted']),
    );
  }

  /// A peer's meeting row, or null when it was met in a way this version
  /// doesn't know.
  static ConceptMeetingRow? _conceptMeetingFromJson(Map<String, dynamic> m) {
    final kind = ConceptMeetingKind.parse(m['kind'] as String);
    if (kind == null) return null;
    return ConceptMeetingRow(
      id: m['id'] as String,
      conceptId: m['concept_id'] as String,
      metAt: m['met_at'] as String,
      kind: kind,
      hlc: m['hlc'] as String,
    );
  }

  /// A peer's evidence row, or null when it is not one, or holds a kind,
  /// rubric, outcome or grader version this version cannot read.
  static EvidenceEventRow? _evidenceEventFromJson(Map<String, dynamic> m) {
    if (m case {
      'id': final String id,
      'walk_id': final String walkId,
      'position': final int position,
      'opening_kind': final String openingKind,
      'opening_text': final String openingText,
      'rubric': final String rubric,
      'concept_id': final String conceptId,
      'reply_text': final String replyText,
      'outcome_kind': final String outcomeKind,
      'outcome_detail': final String? outcomeDetail,
      'grader_version': final String graderVersion,
      'counts_as': final String? countsAs,
      'visible_text_digest': final String visibleTextDigest,
      'concept_met_since_last_review': final Object? metSince,
      'occurred_at': final String occurredAt,
      'hlc': final String hlc,
    }) {
      final row = EvidenceEventRow(
        id: id,
        walkId: walkId,
        position: position,
        openingKind: openingKind,
        openingText: openingText,
        rubric: rubric,
        conceptId: conceptId,
        replyText: replyText,
        outcomeKind: outcomeKind,
        outcomeDetail: outcomeDetail,
        graderVersion: graderVersion,
        countsAs: countsAs,
        visibleTextDigest: visibleTextDigest,
        conceptMetSinceLastReview: _parseBool(metSince),
        occurredAt: occurredAt,
        hlc: hlc,
      );
      return row.toDomain() == null ? null : row;
    }
    return null;
  }

  static DriftDocument _documentFromJson(Map<String, dynamic> m) {
    return DriftDocument(
      documentId: m['document_id'] as String,
      title: m['title'] as String,
      updatedAt: m['updated_at'] as String,
      ingestedAt: m['ingested_at'] as String,
      collectionId: m['collection_id'] as String?,
      collectionName: m['collection_name'] as String?,
      ingestedText: m['ingested_text'] as String?,
      hlc: m['hlc'] as String,
      isDeleted: _parseBool(m['is_deleted']),
    );
  }

  static DriftTopic _topicFromJson(Map<String, dynamic> m) {
    return DriftTopic(
      id: m['id'] as String,
      name: m['name'] as String,
      description: m['description'] as String?,
      createdAt: m['created_at'] as String,
      lastIngestedAt: m['last_ingested_at'] as String?,
      hlc: m['hlc'] as String,
      isDeleted: _parseBool(m['is_deleted']),
    );
  }

  static DriftTopicDocument _topicDocumentFromJson(Map<String, dynamic> m) {
    return DriftTopicDocument(
      topicId: m['topic_id'] as String,
      documentId: m['document_id'] as String,
      hlc: m['hlc'] as String,
      isDeleted: _parseBool(m['is_deleted']),
    );
  }

  /// Parses a boolean that might be encoded as int (SQLite) or bool (JSON).
  static bool _parseBool(dynamic value) {
    if (value is bool) return value;
    if (value is int) return value != 0;
    return false;
  }
}
