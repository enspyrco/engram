import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../models/concept.dart';
import '../models/concept_meeting.dart';
import '../models/concept_schedule.dart';
import '../models/knowledge_graph.dart';
import '../models/relationship.dart';
import '../models/topic.dart';
import 'clock_provider.dart';
import 'graph_store_provider.dart';

final knowledgeGraphProvider =
    AsyncNotifierProvider<KnowledgeGraphNotifier, KnowledgeGraph>(
      KnowledgeGraphNotifier.new,
    );

class KnowledgeGraphNotifier extends AsyncNotifier<KnowledgeGraph> {
  @override
  Future<KnowledgeGraph> build() async {
    // Seed from Firestore for pre-sync users (no-op if Drift already has data).
    await seedFromFirestoreIfNeeded(ref);

    final repo = ref.watch(graphRepositoryProvider);
    var graph = await repo.load();

    // Auto-migrate: generate one topic per collection from existing
    // document metadata if no topics exist yet.
    if (graph.topics.isEmpty && graph.documentMetadata.isNotEmpty) {
      graph = _autoMigrateTopics(graph);
      // Persist the migration
      unawaited(
        Future.wait(graph.topics.map(repo.upsertTopic)).catchError((e) {
          debugPrint('[KnowledgeGraph] Failed to persist topic migration: $e');
          return const <void>[];
        }),
      );
    }

    return graph;
  }

  /// Generate one topic per collection from existing document metadata.
  KnowledgeGraph _autoMigrateTopics(KnowledgeGraph graph) {
    final collectionDocs = <String, List<String>>{};
    final collectionNames = <String, String>{};
    final now = ref.read(clockProvider)();

    for (final meta in graph.documentMetadata) {
      final cId = meta.collectionId;
      final cName = meta.collectionName;
      if (cId != null && cName != null) {
        collectionDocs.putIfAbsent(cId, () => []).add(meta.documentId);
        collectionNames.putIfAbsent(cId, () => cName);
      }
    }

    var result = graph;
    for (final entry in collectionDocs.entries) {
      final topic = Topic(
        id: 'auto-${entry.key}',
        name: collectionNames[entry.key]!,
        description: 'Auto-migrated from collection',
        documentIds: entry.value.toSet(),
        createdAt: now,
      );
      result = result.withTopic(topic);
    }

    debugPrint(
      '[KnowledgeGraph] Auto-migrated ${collectionDocs.length} '
      'collection(s) to topics',
    );
    return result;
  }

  Future<void> reload() async {
    final repo = ref.read(graphRepositoryProvider);
    state = const AsyncLoading();
    state = AsyncData(await repo.load());
  }

  /// Puts [schedule] on the graph and persists it.
  Future<void> updateConceptSchedule(ConceptSchedule schedule) async {
    final current = state.value;
    if (current == null) return;

    state = AsyncData(current.withConceptSchedule(schedule));

    // Storage is best-effort — in-memory state is already correct.
    try {
      final repo = ref.read(graphRepositoryProvider);
      await repo.saveConceptSchedule(schedule);
    } catch (e) {
      // Swallow storage errors so callers using unawaited() don't leak
      // uncaught futures. Log so failures are visible during debugging.
      debugPrint('[KnowledgeGraph] Storage error in updateConceptSchedule: $e');
    }
  }

  /// Records that the learner met each of [conceptIds] now, by [kind], and
  /// persists the meetings.
  Future<void> recordConceptMeetings(
    Iterable<String> conceptIds,
    ConceptMeetingKind kind,
  ) async {
    final metAt = ref.read(clockProvider)();
    final meetings = [
      for (final conceptId in conceptIds.toSet())
        ConceptMeeting(
          id: const Uuid().v4(),
          conceptId: conceptId,
          metAt: metAt,
          kind: kind,
        ),
    ];
    if (meetings.isEmpty) return;

    final current = state.value;
    if (current != null) {
      state = AsyncData(current.withConceptMeetings(meetings));
    }

    // Storage is best-effort — in-memory state is already correct.
    try {
      final repo = ref.read(graphRepositoryProvider);
      await repo.addConceptMeetings(meetings);
    } catch (e) {
      debugPrint('[KnowledgeGraph] Storage error in recordConceptMeetings: $e');
    }
  }

  Future<void> ingestExtraction(
    ExtractionResult result, {
    required String documentId,
    required String documentTitle,
    required String updatedAt,
    String? collectionId,
    String? collectionName,
    String? documentText,
  }) async {
    final current = await future;

    final change = current.withExtraction(
      result,
      documentId: documentId,
      documentTitle: documentTitle,
      updatedAt: updatedAt,
      collectionId: collectionId,
      collectionName: collectionName,
      documentText: documentText,
    );

    // Commit before publishing, so memory never shows a graph storage
    // rejected.
    final repo = ref.read(graphRepositoryProvider);
    await repo.applyExtraction(change.patch);
    state = AsyncData(change.graph);
  }

  Future<void> splitConcept({
    required List<Concept> children,
    required List<Relationship> childRelationships,
  }) async {
    final current = await future;

    final newGraph = current.withConceptSplit(
      children: children,
      childRelationships: childRelationships,
    );
    state = AsyncData(newGraph);

    final repo = ref.read(graphRepositoryProvider);
    await repo.saveSplitData(
      concepts: children,
      relationships: childRelationships,
    );
  }

  /// Update a document's metadata with its collection info and persist
  /// only its collection columns.
  void backfillCollectionInfo(
    String documentId, {
    required String collectionId,
    required String collectionName,
  }) {
    final current = state.value;
    if (current == null) return;

    final newGraph = current.withDocumentCollectionInfo(
      documentId,
      collectionId: collectionId,
      collectionName: collectionName,
    );
    if (identical(newGraph, current)) return;
    state = AsyncData(newGraph);

    // Fire-and-forget — in-memory state is already correct.
    final repo = ref.read(graphRepositoryProvider);
    repo
        .setDocumentCollection(
          documentId,
          collectionId: collectionId,
          collectionName: collectionName,
        )
        .catchError((e) {
          debugPrint(
            '[KnowledgeGraph] Storage error in backfillCollectionInfo: $e',
          );
        });
  }

  /// Upsert [topic] into the graph and persist it. [previous] is the copy
  /// the caller edited [topic] from (null for a new topic); only the
  /// document links that differ between the two are written.
  void upsertTopic(Topic topic, {required Topic? previous}) {
    final current = state.value;
    if (current != null) state = AsyncData(current.withTopic(topic));

    // Storage is written whether or not the graph has loaded into memory.
    final repo = ref.read(graphRepositoryProvider);
    repo.upsertTopic(topic, previous: previous).catchError((e) {
      debugPrint('[KnowledgeGraph] Storage error in upsertTopic: $e');
    });
  }

  /// Record that [topicId] finished ingesting now, persisting only that
  /// column.
  void markTopicIngested(String topicId) {
    final now = ref.read(clockProvider)();
    final current = state.value;
    final topic = current?.topics.where((t) => t.id == topicId).firstOrNull;
    if (current != null && topic != null) {
      state = AsyncData(current.withTopic(topic.withLastIngestedAt(now)));
    }

    // Storage is written whether or not the graph has loaded into memory.
    final repo = ref.read(graphRepositoryProvider);
    repo.markTopicIngested(topicId, now).catchError((e) {
      debugPrint('[KnowledgeGraph] Storage error in markTopicIngested: $e');
    });
  }

  void setGraph(KnowledgeGraph graph) {
    state = AsyncData(graph);
  }
}
