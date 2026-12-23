import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:meta/meta.dart';

import 'concept.dart';
import 'concept_meeting.dart';
import 'concept_schedule.dart';
import 'document_metadata.dart';
import 'relationship.dart';
import 'topic.dart';

/// Each schedule list's index by concept id, built once per list.
final _schedulesByConcept = Expando<Map<String, ConceptSchedule>>();

/// Result from a single document extraction.
class ExtractionResult {
  const ExtractionResult({
    required this.concepts,
    required this.relationships,
    this.rejectedPassageCount = 0,
  });

  final List<Concept> concepts;
  final List<Relationship> relationships;

  /// Relationship quotes that did not occur exactly once in the document,
  /// so no passage was kept for them.
  final int rejectedPassageCount;
}

/// The rows one document's extraction writes, and the ids it drops.
///
/// Storage writes exactly these rows, so a row the extraction didn't touch
/// keeps its sync clock.
typedef ExtractionPatch =
    ({
      List<Concept> concepts,
      List<Relationship> relationships,
      DocumentMetadata document,
      Set<String> removedConceptIds,
      Set<String> removedRelationshipIds,
    });

@immutable
class KnowledgeGraph {
  KnowledgeGraph({
    List<Concept> concepts = const [],
    List<Relationship> relationships = const [],
    List<ConceptSchedule> conceptSchedules = const [],
    List<ConceptMeeting> conceptMeetings = const [],
    List<DocumentMetadata> documentMetadata = const [],
    List<Topic> topics = const [],
  }) : concepts = IList(concepts),
       relationships = IList(relationships),
       conceptSchedules = IList(conceptSchedules),
       conceptMeetings = IList(conceptMeetings),
       documentMetadata = IList(documentMetadata),
       topics = IList(topics);

  const KnowledgeGraph._raw({
    required this.concepts,
    required this.relationships,
    required this.conceptSchedules,
    required this.conceptMeetings,
    required this.documentMetadata,
    required this.topics,
  });

  factory KnowledgeGraph.fromJson(Map<String, dynamic> json) {
    return KnowledgeGraph._raw(
      concepts:
          (json['concepts'] as List<dynamic>?)
              ?.map((e) => Concept.fromJson(e as Map<String, dynamic>))
              .toIList() ??
          const IListConst([]),
      relationships:
          (json['relationships'] as List<dynamic>?)
              ?.map((e) => Relationship.fromJson(e as Map<String, dynamic>))
              .toIList() ??
          const IListConst([]),
      conceptSchedules:
          (json['conceptSchedules'] as List<dynamic>?)
              ?.map((e) => ConceptSchedule.fromJson(e as Map<String, dynamic>))
              .toIList() ??
          const IListConst([]),
      conceptMeetings:
          (json['conceptMeetings'] as List<dynamic>?)
              ?.map((e) => ConceptMeeting.fromJson(e as Map<String, dynamic>))
              .toIList() ??
          const IListConst([]),
      documentMetadata:
          (json['documentMetadata'] as List<dynamic>?)
              ?.map((e) => DocumentMetadata.fromJson(e as Map<String, dynamic>))
              .toIList() ??
          const IListConst([]),
      topics:
          (json['topics'] as List<dynamic>?)
              ?.map((e) => Topic.fromJson(e as Map<String, dynamic>))
              .toIList() ??
          const IListConst([]),
    );
  }

  static final empty = KnowledgeGraph();

  final IList<Concept> concepts;
  final IList<Relationship> relationships;

  /// One schedule per concept that has had a graded review.
  final IList<ConceptSchedule> conceptSchedules;

  /// Every time the learner met a concept in a walk.
  final IList<ConceptMeeting> conceptMeetings;
  final IList<DocumentMetadata> documentMetadata;
  final IList<Topic> topics;

  /// The schedule of [conceptId], or null for a new concept.
  ConceptSchedule? scheduleOf(String conceptId) =>
      (_schedulesByConcept[conceptSchedules] ??= {
        for (final s in conceptSchedules) s.conceptId: s,
      })[conceptId];

  /// The ids of every concept the learner has met.
  Set<String> get metConceptIds => {
    for (final m in conceptMeetings) m.conceptId,
  };

  /// Merge an extraction result into this graph, replacing data from the
  /// same document if it was previously ingested.
  KnowledgeGraph withNewExtraction(
    ExtractionResult result, {
    required String documentId,
    required String documentTitle,
    required String updatedAt,
    DateTime? now,
    String? collectionId,
    String? collectionName,
    String? documentText,
  }) =>
      withExtraction(
        result,
        documentId: documentId,
        documentTitle: documentTitle,
        updatedAt: updatedAt,
        now: now,
        collectionId: collectionId,
        collectionName: collectionName,
        documentText: documentText,
      ).graph;

  /// [withNewExtraction], plus the [ExtractionPatch] that persists it: the
  /// rows the extraction adds or replaces, and the ids it drops from this
  /// graph.
  ({KnowledgeGraph graph, ExtractionPatch patch}) withExtraction(
    ExtractionResult result, {
    required String documentId,
    required String documentTitle,
    required String updatedAt,
    DateTime? now,
    String? collectionId,
    String? collectionName,
    String? documentText,
  }) {
    // Remove old data from the same document
    final oldConceptIds =
        concepts
            .where((c) => c.sourceDocumentId == documentId)
            .map((c) => c.id)
            .toSet();

    // IDs from the new extraction — used to deduplicate when Claude reuses
    // existing concept IDs from other documents (cross-document linking).
    final newConceptIds = result.concepts.map((c) => c.id).toSet();
    final newRelationshipIds = result.relationships.map((r) => r.id).toSet();

    final extractedConcepts =
        result.concepts.map((c) => c.withSourceDocumentId(documentId)).toList();
    final newConcepts =
        [
          ...concepts.where(
            (c) =>
                c.sourceDocumentId != documentId &&
                !newConceptIds.contains(c.id),
          ),
          ...extractedConcepts,
        ].lock;

    final newRelationships =
        [
          // Keep relationships not referencing old concepts from this doc
          // and not replaced by the new extraction.
          ...relationships.where(
            (r) =>
                !oldConceptIds.contains(r.fromConceptId) &&
                !oldConceptIds.contains(r.toConceptId) &&
                !newRelationshipIds.contains(r.id),
          ),
          ...result.relationships,
        ].lock;

    // Update or add document metadata — preserve existing collection info
    // if new values are not supplied (e.g. during sync re-ingestion).
    final currentTime = now ?? DateTime.now().toUtc();
    final existingIndex = documentMetadata.indexWhere(
      (m) => m.documentId == documentId,
    );
    final existing =
        existingIndex >= 0 ? documentMetadata[existingIndex] : null;
    final meta = DocumentMetadata(
      documentId: documentId,
      title: documentTitle,
      updatedAt: updatedAt,
      ingestedAt: currentTime,
      collectionId: collectionId ?? existing?.collectionId,
      collectionName: collectionName ?? existing?.collectionName,
      ingestedText:
          DocumentMetadata.capText(documentText) ?? existing?.ingestedText,
    );
    final newMetadata =
        existingIndex >= 0
            ? documentMetadata.replace(existingIndex, meta)
            : documentMetadata.add(meta);

    Set<String> dropped(Iterable<String> before, Iterable<String> after) =>
        before.toSet().difference(after.toSet());

    return (
      graph: KnowledgeGraph._raw(
        concepts: newConcepts,
        relationships: newRelationships,
        conceptSchedules: conceptSchedules,
        conceptMeetings: conceptMeetings,
        documentMetadata: newMetadata,
        topics: topics,
      ),
      patch: (
        concepts: extractedConcepts,
        relationships: result.relationships,
        document: meta,
        removedConceptIds: dropped(
          concepts.map((c) => c.id),
          newConcepts.map((c) => c.id),
        ),
        removedRelationshipIds: dropped(
          relationships.map((r) => r.id),
          newRelationships.map((r) => r.id),
        ),
      ),
    );
  }

  /// Backfill collection info on an existing document's metadata.
  /// Returns `this` unchanged if the document is not found or already has
  /// collection info.
  KnowledgeGraph withDocumentCollectionInfo(
    String documentId, {
    required String collectionId,
    required String collectionName,
  }) {
    final idx = documentMetadata.indexWhere((m) => m.documentId == documentId);
    if (idx < 0) return this;
    final existing = documentMetadata[idx];
    if (existing.collectionId != null) return this;
    final updated = DocumentMetadata(
      documentId: existing.documentId,
      title: existing.title,
      updatedAt: existing.updatedAt,
      ingestedAt: existing.ingestedAt,
      collectionId: collectionId,
      collectionName: collectionName,
      ingestedText: existing.ingestedText,
    );
    return KnowledgeGraph._raw(
      concepts: concepts,
      relationships: relationships,
      conceptSchedules: conceptSchedules,
      conceptMeetings: conceptMeetings,
      documentMetadata: documentMetadata.replace(idx, updated),
      topics: topics,
    );
  }

  /// Return a new graph with [schedule] added, or replacing its concept's
  /// schedule.
  KnowledgeGraph withConceptSchedule(ConceptSchedule schedule) {
    final idx = conceptSchedules.indexWhere(
      (s) => s.conceptId == schedule.conceptId,
    );
    return KnowledgeGraph._raw(
      concepts: concepts,
      relationships: relationships,
      conceptSchedules:
          idx >= 0
              ? conceptSchedules.replace(idx, schedule)
              : conceptSchedules.add(schedule),
      conceptMeetings: conceptMeetings,
      documentMetadata: documentMetadata,
      topics: topics,
    );
  }

  /// Return a new graph with [meetings] added.
  KnowledgeGraph withConceptMeetings(Iterable<ConceptMeeting> meetings) {
    return KnowledgeGraph._raw(
      concepts: concepts,
      relationships: relationships,
      conceptSchedules: conceptSchedules,
      conceptMeetings: conceptMeetings.addAll(meetings),
      documentMetadata: documentMetadata,
      topics: topics,
    );
  }

  /// Add child concepts from a split operation. Purely additive — the parent
  /// concept remains and children are added with "is part of" relationships.
  KnowledgeGraph withConceptSplit({
    required List<Concept> children,
    required List<Relationship> childRelationships,
  }) {
    return KnowledgeGraph._raw(
      concepts: concepts.addAll(children),
      relationships: relationships.addAll(childRelationships),
      conceptSchedules: conceptSchedules,
      conceptMeetings: conceptMeetings,
      documentMetadata: documentMetadata,
      topics: topics,
    );
  }

  /// Upsert a topic by ID. If a topic with the same ID exists, it is replaced.
  KnowledgeGraph withTopic(Topic topic) {
    final idx = topics.indexWhere((t) => t.id == topic.id);
    final newTopics = idx >= 0 ? topics.replace(idx, topic) : topics.add(topic);
    return KnowledgeGraph._raw(
      concepts: concepts,
      relationships: relationships,
      conceptSchedules: conceptSchedules,
      conceptMeetings: conceptMeetings,
      documentMetadata: documentMetadata,
      topics: newTopics,
    );
  }

  /// Remove a topic by ID.
  KnowledgeGraph withoutTopic(String topicId) {
    return KnowledgeGraph._raw(
      concepts: concepts,
      relationships: relationships,
      conceptSchedules: conceptSchedules,
      conceptMeetings: conceptMeetings,
      documentMetadata: documentMetadata,
      topics: topics.removeWhere((t) => t.id == topicId),
    );
  }

  Map<String, dynamic> toJson() => {
    'concepts': concepts.map((c) => c.toJson()).toList(),
    'relationships': relationships.map((r) => r.toJson()).toList(),
    'conceptSchedules': conceptSchedules.map((s) => s.toJson()).toList(),
    'conceptMeetings': conceptMeetings.map((m) => m.toJson()).toList(),
    'documentMetadata': documentMetadata.map((m) => m.toJson()).toList(),
    'topics': topics.map((t) => t.toJson()).toList(),
  };
}
