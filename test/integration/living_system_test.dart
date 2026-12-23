import 'dart:convert';

import 'package:drift/native.dart';
import 'package:engram/src/engine/fsrs_engine.dart';
import 'package:engram/src/engine/graph_analyzer.dart';
import 'package:engram/src/engine/scheduler.dart';
import 'package:engram/src/models/concept.dart';
import 'package:engram/src/models/concept_meeting.dart';
import 'package:engram/src/models/concept_schedule.dart';
import 'package:engram/src/models/document_metadata.dart';
import 'package:engram/src/models/knowledge_graph.dart';
import 'package:engram/src/models/relationship.dart';
import 'package:engram/src/models/sync_status.dart';
import 'package:engram/src/providers/clock_provider.dart';
import 'package:engram/src/providers/dashboard_stats_provider.dart';
import 'package:engram/src/providers/graph_store_provider.dart';
import 'package:engram/src/providers/knowledge_graph_provider.dart';
import 'package:engram/src/providers/service_providers.dart';
import 'package:engram/src/providers/settings_provider.dart';
import 'package:engram/src/providers/sync_provider.dart';
import 'package:engram/src/services/extraction_service.dart';
import 'package:engram/src/services/outline_client.dart';
import 'package:engram/src/storage/config.dart';
import 'package:engram/src/storage/drift/drift_graph_repository.dart';
import 'package:engram/src/storage/drift/engram_database.dart';
import 'package:engram/src/storage/settings_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:test/test.dart';

import '../helpers/concept_schedule_helpers.dart';

class MockExtractionService extends Mock implements ExtractionService {}

/// A fixed "now" for all test graphs.
final _testNow = DateTime.utc(2026, 1, 15);
final _ingestedAt = _testNow.subtract(const Duration(days: 14));
final _docUpdatedAt =
    _testNow.subtract(const Duration(days: 15)).toIso8601String();

/// Builds a graph modeling: Docker (foundational) → Kubernetes (depends on Docker)
/// → Helm (depends on Kubernetes). This creates a 3-tier dependency chain.
///
/// No concept has a schedule yet. Each concept in [met] has been met in a
/// walk, which unlocks the concepts that depend on it.
KnowledgeGraph buildDependencyGraph({Set<String> met = const {}}) {
  return KnowledgeGraph(
    concepts: [
      Concept(
        id: 'docker',
        name: 'Docker',
        description: 'Container runtime',
        sourceDocumentId: 'doc1',
      ),
      Concept(
        id: 'kubernetes',
        name: 'Kubernetes',
        description: 'Container orchestration',
        sourceDocumentId: 'doc1',
      ),
      Concept(
        id: 'helm',
        name: 'Helm',
        description: 'Kubernetes package manager',
        sourceDocumentId: 'doc1',
      ),
    ],
    relationships: [
      const Relationship(
        id: 'r1',
        fromConceptId: 'kubernetes',
        toConceptId: 'docker',
        label: 'depends on',
      ),
      const Relationship(
        id: 'r2',
        fromConceptId: 'helm',
        toConceptId: 'kubernetes',
        label: 'requires',
      ),
    ],
    conceptMeetings: testMeetings(met),
    documentMetadata: [
      DocumentMetadata(
        documentId: 'doc1',
        title: 'DevOps Guide',
        updatedAt: _docUpdatedAt,
        ingestedAt: _ingestedAt,
      ),
    ],
  );
}

void main() {
  group('Living system integration', () {
    late EngramDatabase db;
    late DriftGraphRepository repo;
    late SharedPreferences prefs;
    late SettingsRepository settingsRepo;

    setUp(() async {
      db = EngramDatabase.forTesting(NativeDatabase.memory());
      repo = DriftGraphRepository(db: db);
      SharedPreferences.setMockInitialValues({
        'outline_api_url': 'https://wiki.test.com',
        'outline_api_key': 'test-key',
        'anthropic_api_key': 'sk-ant-test',
        'ingested_collection_ids': ['col1'],
      });
      prefs = await SharedPreferences.getInstance();
      settingsRepo = SettingsRepository(prefs);
    });

    tearDown(() async {
      await db.close();
    });

    Future<ProviderContainer> createContainer(
      KnowledgeGraph graph, {
      http.Client? httpClient,
      ExtractionService? extraction,
    }) async {
      await repo.seedEmpty(graph);

      final container = ProviderContainer(
        overrides: [
          settingsProvider.overrideWith(() => _FakeSettingsNotifier()),
          graphRepositoryProvider.overrideWithValue(repo),
          sharedPreferencesProvider.overrideWithValue(prefs),
          clockProvider.overrideWithValue(() => _testNow),
          settingsRepositoryProvider.overrideWithValue(settingsRepo),
          if (httpClient != null)
            outlineClientProvider.overrideWithValue(
              OutlineClient(
                apiUrl: 'https://wiki.test.com',
                apiKey: 'test-key',
                httpClient: httpClient,
              ),
            ),
          if (extraction != null)
            extractionServiceProvider.overrideWithValue(extraction),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    test(
      'dependency chain: only foundational concepts are schedulable initially',
      () async {
        final graph = buildDependencyGraph();
        final container = await createContainer(graph);
        await container.read(knowledgeGraphProvider.future);

        final stats = container.read(dashboardStatsProvider);

        // Docker is foundational (no prerequisites)
        expect(stats.foundationalCount, 1);
        // Kubernetes depends on Docker (not met) → locked
        // Helm depends on Kubernetes (not met) → locked
        expect(stats.lockedCount, 2);

        // Only Docker is due (Kubernetes & Helm are locked)
        final loadedGraph = await container.read(knowledgeGraphProvider.future);
        final due = scheduleDueConcepts(loadedGraph);
        expect(due.map((c) => c.id), ['docker']);
      },
    );

    test('meeting a concept unlocks its dependents', () async {
      final graph = buildDependencyGraph(met: {'docker'});
      final container = await createContainer(graph);
      await container.read(knowledgeGraphProvider.future);

      final stats = container.read(dashboardStatsProvider);

      // Docker met → Kubernetes unlocked, Helm still locked
      expect(stats.lockedCount, 1); // only Helm
      expect(stats.unlockedCount, 2); // Docker + Kubernetes

      final loadedGraph = await container.read(knowledgeGraphProvider.future);
      final due = scheduleDueConcepts(loadedGraph);
      expect(due.map((c) => c.id), unorderedEquals(['docker', 'kubernetes']));
    });

    test('a graded review persists the concept schedule', () async {
      final graph = buildDependencyGraph();
      final container = await createContainer(graph);
      await container.read(knowledgeGraphProvider.future);

      await container
          .read(knowledgeGraphProvider.notifier)
          .updateConceptSchedule(
            ConceptSchedule.firstReview(
              conceptId: 'docker',
              rating: FsrsRating.easy,
              now: _testNow,
            ),
          );

      final inMemory = await container.read(knowledgeGraphProvider.future);
      expect(inMemory.scheduleOf('docker')?.lastReview, _testNow);

      final persisted = await repo.load();
      expect(persisted.scheduleOf('docker'), inMemory.scheduleOf('docker'));
      expect(persisted.scheduleOf('kubernetes'), isNull);
    });

    test('dashboard stats recompute after a review', () async {
      final graph = buildDependencyGraph();
      final container = await createContainer(graph);
      await container.read(knowledgeGraphProvider.future);

      final statsBefore = container.read(dashboardStatsProvider);
      expect(statsBefore.newCount, 3); // no concept has a schedule

      await container
          .read(knowledgeGraphProvider.notifier)
          .updateConceptSchedule(
            ConceptSchedule.firstReview(
              conceptId: 'docker',
              rating: FsrsRating.easy,
              now: _testNow,
            ),
          );

      final statsAfter = container.read(dashboardStatsProvider);
      expect(statsAfter.newCount, 2); // Docker moved out of "new"
      // Reviewed just now, so recall is near certain
      expect(statsAfter.masteredCount, 1);
    });

    test('"unlocking next" identifies concepts close to unlocking', () async {
      // Docker met → Kubernetes unlocked but not met
      // Helm depends on Kubernetes (1 prereq not met) → "close to unlocking"
      final graph = buildDependencyGraph(met: {'docker'});

      final analyzer = GraphAnalyzer(graph);

      // Helm is locked (Kubernetes not met)
      expect(analyzer.lockedConcepts, ['helm']);

      // Check Helm's prerequisites
      final helmPrereqs = analyzer.prerequisitesOf('helm');
      expect(helmPrereqs, {'kubernetes'});

      final unmetPrereqs =
          helmPrereqs.where((p) => !analyzer.isConceptMet(p)).toList();
      expect(unmetPrereqs, ['kubernetes']);
    });

    test('full flow: meetings cascade through dependency chain', () async {
      final graph = buildDependencyGraph();
      final container = await createContainer(graph);
      final notifier = container.read(knowledgeGraphProvider.notifier);
      await container.read(knowledgeGraphProvider.future);

      Future<Set<String>> dueIds() async => {
        for (final c in scheduleDueConcepts(
          await container.read(knowledgeGraphProvider.future),
        ))
          c.id,
      };

      // Phase 1: Only Docker is due
      expect(await dueIds(), {'docker'});

      // Phase 2: meeting Docker unlocks Kubernetes, Helm still locked
      await notifier.recordConceptMeetings([
        'docker',
      ], ConceptMeetingKind.storyTaught);
      expect(await dueIds(), {'docker', 'kubernetes'});

      // Phase 3: meeting Kubernetes unlocks Helm
      await notifier.recordConceptMeetings([
        'kubernetes',
      ], ConceptMeetingKind.storyTaught);
      expect(await dueIds(), {'docker', 'kubernetes', 'helm'});

      // The meetings persisted
      final persisted = await repo.load();
      expect(persisted.metConceptIds, {'docker', 'kubernetes'});
    });

    test('sync detection finds stale documents in graph', () async {
      final graph = buildDependencyGraph();
      final mockExtraction = MockExtractionService();

      // Outline returns a newer updatedAt → stale
      final client = MockClient((request) async {
        if (request.url.path == '/api/collections.list') {
          return http.Response(
            jsonEncode({
              'data': [
                {'id': 'col1', 'name': 'DevOps'},
              ],
              'pagination': {'total': 1},
            }),
            200,
          );
        }
        if (request.url.path == '/api/documents.list') {
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'id': 'doc1',
                  'title': 'DevOps Guide',
                  'updatedAt': _testNow.toIso8601String(), // newer than graph
                },
              ],
              'pagination': {'total': 1},
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });

      final container = await createContainer(
        graph,
        httpClient: client,
        extraction: mockExtraction,
      );
      await container.read(knowledgeGraphProvider.future);
      await container.read(syncProvider.notifier).checkForUpdates();

      final syncStatus = container.read(syncProvider);
      expect(syncStatus.phase, SyncPhase.updatesAvailable);
      expect(syncStatus.staleDocumentCount, 1);
    });
  });
}

class _FakeSettingsNotifier extends SettingsNotifier {
  @override
  EngramConfig build() => const EngramConfig(
    outlineApiUrl: 'https://wiki.test.com',
    outlineApiKey: 'test-key',
    anthropicApiKey: 'sk-ant-test',
  );
}
