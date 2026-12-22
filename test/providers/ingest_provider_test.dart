import 'dart:convert';

import 'package:engram/src/models/concept.dart';
import 'package:engram/src/models/ingest_state.dart';
import 'package:engram/src/models/knowledge_graph.dart';
import 'package:engram/src/models/quiz_item.dart';
import 'package:engram/src/models/relationship.dart';
import 'package:engram/src/models/sub_concept_suggestion.dart';
import 'package:engram/src/providers/concept_reveal_pause_provider.dart';
import 'package:engram/src/providers/ingest_provider.dart';
import 'package:engram/src/providers/knowledge_graph_provider.dart';
import 'package:engram/src/providers/service_providers.dart';
import 'package:engram/src/providers/settings_provider.dart';
import 'package:engram/src/services/extraction_service.dart';
import 'package:engram/src/services/outline_client.dart';
import 'package:engram/src/storage/settings_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:test/test.dart';

class MockExtractionService extends Mock implements ExtractionService {}

void main() {
  group('IngestNotifier', () {
    late MockClient mockHttpClient;
    late MockExtractionService mockExtraction;
    late SharedPreferences prefs;
    late SettingsRepository settingsRepo;

    setUp(() async {
      mockExtraction = MockExtractionService();
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      settingsRepo = SettingsRepository(prefs);
    });

    ProviderContainer createContainer({
      required http.Client httpClient,
      Future<void> Function()? pauseBetweenReveals,
    }) {
      return ProviderContainer(
        overrides: [
          conceptRevealPauseProvider.overrideWithValue(
            pauseBetweenReveals ?? () async {},
          ),
          sharedPreferencesProvider.overrideWithValue(prefs),
          settingsRepositoryProvider.overrideWithValue(settingsRepo),
          knowledgeGraphProvider.overrideWith(() => _InMemoryGraphNotifier()),
          outlineClientProvider.overrideWithValue(
            OutlineClient(
              apiUrl: 'https://wiki.test.com',
              apiKey: 'test-key',
              httpClient: httpClient,
            ),
          ),
          extractionServiceProvider.overrideWithValue(mockExtraction),
        ],
      );
    }

    test('initial state is idle', () {
      mockHttpClient = MockClient((_) async => http.Response('{}', 200));
      final container = createContainer(httpClient: mockHttpClient);
      final state = container.read(ingestProvider);
      expect(state.phase, IngestPhase.idle);
    });

    test('loadCollections fetches and transitions to ready', () async {
      mockHttpClient = MockClient((request) async {
        if (request.url.path == '/api/collections.list') {
          return http.Response(
            jsonEncode({
              'data': [
                {'id': 'col1', 'name': 'Engineering'},
                {'id': 'col2', 'name': 'Design'},
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });

      final container = createContainer(httpClient: mockHttpClient);
      await container.read(ingestProvider.notifier).loadCollections();

      final state = container.read(ingestProvider);
      expect(state.phase, IngestPhase.topicSelection);
      expect(state.collections, hasLength(2));
    });

    test('loadCollections handles errors', () async {
      mockHttpClient = MockClient((_) async => http.Response('error', 500));

      final container = createContainer(httpClient: mockHttpClient);
      await container.read(ingestProvider.notifier).loadCollections();

      final state = container.read(ingestProvider);
      expect(state.phase, IngestPhase.error);
      expect(state.errorMessage, contains('Failed to load collections'));
    });

    test('selectCollection updates selected', () {
      mockHttpClient = MockClient((_) async => http.Response('{}', 200));
      final container = createContainer(httpClient: mockHttpClient);

      final collection = {'id': 'col1', 'name': 'Engineering'};
      container.read(ingestProvider.notifier).selectCollection(collection);

      final state = container.read(ingestProvider);
      expect(state.selectedCollection?['id'], 'col1');
    });

    test('startIngestion processes documents', () async {
      mockHttpClient = MockClient((request) async {
        if (request.url.path == '/api/documents.list') {
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'id': 'doc1',
                  'title': 'Docker Guide',
                  'updatedAt': '2025-01-01T00:00:00.000Z',
                },
              ],
              'pagination': {'total': 1},
            }),
            200,
          );
        }
        if (request.url.path == '/api/documents.info') {
          return http.Response(
            jsonEncode({
              'data': {
                'id': 'doc1',
                'title': 'Docker Guide',
                'text': '# Docker\nContainers are cool.',
              },
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });

      when(
        () => mockExtraction.extract(
          documentId: any(named: 'documentId'),
          documentTitle: any(named: 'documentTitle'),
          documentContent: any(named: 'documentContent'),
          existingConceptIds: any(named: 'existingConceptIds'),
          predictionAccuracy: any(named: 'predictionAccuracy'),
        ),
      ).thenAnswer(
        (_) async => ExtractionResult(
          concepts: [
            Concept(
              id: 'docker',
              name: 'Docker',
              description: 'Container runtime',
              sourceDocumentId: '',
            ),
          ],
          relationships: const [],
          quizItems: [
            QuizItem.newCard(
              id: 'q1',
              conceptId: 'docker',
              question: 'What is Docker?',
              answer: 'A container runtime',
            ),
          ],
        ),
      );

      final container = createContainer(httpClient: mockHttpClient);
      // Wait for graph to load
      await container.read(knowledgeGraphProvider.future);

      // Select a collection
      container.read(ingestProvider.notifier).selectCollection({
        'id': 'col1',
        'name': 'Engineering',
      });

      await container.read(ingestProvider.notifier).startIngestion();

      final state = container.read(ingestProvider);
      expect(state.phase, IngestPhase.done);
      expect(state.extractedCount, 1);
      expect(state.skippedCount, 0);

      // Verify graph updated
      final graph = await container.read(knowledgeGraphProvider.future);
      expect(graph.concepts, hasLength(1));
      expect(graph.concepts.first.id, 'docker');
    });

    test('commits the whole extraction before revealing any concept', () async {
      mockHttpClient = MockClient((request) async {
        if (request.url.path == '/api/documents.list') {
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'id': 'doc1',
                  'title': 'Seven Things',
                  'updatedAt': '2025-01-01T00:00:00.000Z',
                },
              ],
              'pagination': {'total': 1},
            }),
            200,
          );
        }
        if (request.url.path == '/api/documents.info') {
          return http.Response(
            jsonEncode({
              'data': {'id': 'doc1', 'title': 'Seven Things', 'text': 'x'},
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });

      final ids = [for (var i = 1; i <= 7; i++) 'c$i'];
      when(
        () => mockExtraction.extract(
          documentId: any(named: 'documentId'),
          documentTitle: any(named: 'documentTitle'),
          documentContent: any(named: 'documentContent'),
          existingConceptIds: any(named: 'existingConceptIds'),
          predictionAccuracy: any(named: 'predictionAccuracy'),
        ),
      ).thenAnswer(
        (_) async => ExtractionResult(
          concepts: [
            for (final id in ids)
              Concept(id: id, name: id, description: id, sourceDocumentId: ''),
          ],
          relationships: const [],
          quizItems: [
            QuizItem.newCard(
              id: 'q1',
              conceptId: 'c1',
              question: 'Q?',
              answer: 'A',
            ),
          ],
        ),
      );

      late ProviderContainer container;
      final revealedAtEachPause = <Set<String>>[];
      final graphAtEachPause = <Set<String>>[];
      container = createContainer(
        httpClient: mockHttpClient,
        pauseBetweenReveals: () async {
          revealedAtEachPause.add(
            container.read(ingestProvider).sessionConceptIds.toSet(),
          );
          final graph = container.read(knowledgeGraphProvider).value!;
          graphAtEachPause.add(graph.concepts.map((c) => c.id).toSet());
          // A review made while concepts are still appearing.
          if (revealedAtEachPause.length == 1) {
            final card = graph.quizItems.single;
            await container
                .read(knowledgeGraphProvider.notifier)
                .updateQuizItem(
                  card.withFsrsReview(
                    difficulty: 5,
                    stability: 3,
                    fsrsState: 2,
                    lapses: 0,
                    interval: 3,
                    nextReview: DateTime.utc(2025, 1, 4),
                    now: DateTime.utc(2025, 1, 1),
                  ),
                );
          }
        },
      );
      await container.read(knowledgeGraphProvider.future);
      container.read(ingestProvider.notifier).selectCollection({
        'id': 'col1',
        'name': 'Engineering',
      });

      await container.read(ingestProvider.notifier).startIngestion();

      expect(revealedAtEachPause, [
        {'c1', 'c2', 'c3'},
        {'c1', 'c2', 'c3', 'c4', 'c5', 'c6'},
        ids.toSet(),
      ]);
      expect(graphAtEachPause, everyElement(ids.toSet()));
      final graph = container.read(knowledgeGraphProvider).value!;
      expect(graph.quizItems.single.reviewCount, 1);
    });

    test('reset returns to idle', () {
      mockHttpClient = MockClient((_) async => http.Response('{}', 200));
      final container = createContainer(httpClient: mockHttpClient);

      container.read(ingestProvider.notifier).selectCollection({
        'id': 'col1',
        'name': 'Test',
      });
      container.read(ingestProvider.notifier).reset();

      final state = container.read(ingestProvider);
      expect(state.phase, IngestPhase.idle);
      expect(state.selectedCollection, isNull);
    });

    group('auto-split high-difficulty items', () {
      late MockClient httpClient;

      setUp(() {
        httpClient = MockClient((request) async {
          if (request.url.path == '/api/documents.list') {
            return http.Response(
              jsonEncode({
                'data': [
                  {
                    'id': 'doc1',
                    'title': 'Complex Topic',
                    'updatedAt': '2025-01-01T00:00:00.000Z',
                  },
                ],
                'pagination': {'total': 1},
              }),
              200,
            );
          }
          if (request.url.path == '/api/documents.info') {
            return http.Response(
              jsonEncode({
                'data': {
                  'id': 'doc1',
                  'title': 'Complex Topic',
                  'text': '# Complex\nHard stuff.',
                },
              }),
              200,
            );
          }
          return http.Response('{}', 200);
        });
      });

      test('auto-splits items with predictedDifficulty > 8', () async {
        when(
          () => mockExtraction.extract(
            documentId: any(named: 'documentId'),
            documentTitle: any(named: 'documentTitle'),
            documentContent: any(named: 'documentContent'),
            existingConceptIds: any(named: 'existingConceptIds'),
            predictionAccuracy: any(named: 'predictionAccuracy'),
          ),
        ).thenAnswer(
          (_) async => ExtractionResult(
            concepts: [
              Concept(
                id: 'hard-concept',
                name: 'Hard Concept',
                description: 'Very complex',
                sourceDocumentId: '',
              ),
            ],
            relationships: const [],
            quizItems: [
              QuizItem.newCard(
                id: 'q1',
                conceptId: 'hard-concept',
                question: 'Explain everything?',
                answer: 'Everything is complex.',
                predictedDifficulty: 9.0,
              ),
            ],
          ),
        );

        when(
          () => mockExtraction.generateSubConcepts(
            parentConceptId: any(named: 'parentConceptId'),
            parentName: any(named: 'parentName'),
            parentDescription: any(named: 'parentDescription'),
            quizQuestion: any(named: 'quizQuestion'),
            quizAnswer: any(named: 'quizAnswer'),
            sourceDocumentId: any(named: 'sourceDocumentId'),
          ),
        ).thenAnswer(
          (_) async => SubConceptSuggestion(
            entries: [
              SubConceptEntry(
                concept: Concept(
                  id: 'hard-concept-part-a',
                  name: 'Part A',
                  description: 'First part',
                  sourceDocumentId: 'doc1',
                  parentConceptId: 'hard-concept',
                ),
                quizItems: [
                  QuizItem.newCard(
                    id: 'q-sub-a',
                    conceptId: 'hard-concept-part-a',
                    question: 'What is part A?',
                    answer: 'The first part.',
                    predictedDifficulty: 5.0,
                  ),
                ],
              ),
            ],
          ),
        );

        final container = createContainer(httpClient: httpClient);
        await container.read(knowledgeGraphProvider.future);

        container.read(ingestProvider.notifier).selectCollection({
          'id': 'col1',
          'name': 'Engineering',
        });
        await container.read(ingestProvider.notifier).startIngestion();

        final graph = await container.read(knowledgeGraphProvider.future);
        // Original concept + sub-concept
        expect(graph.concepts, hasLength(2));
        expect(
          graph.concepts.map((c) => c.id),
          containsAll(['hard-concept', 'hard-concept-part-a']),
        );
        // Original quiz item + sub-concept quiz item
        expect(graph.quizItems, hasLength(2));
        // Relationship should be composition (not prerequisite)
        expect(graph.relationships, hasLength(1));
        expect(graph.relationships.first.type, RelationshipType.composition);
        expect(graph.relationships.first.fromConceptId, 'hard-concept-part-a');
        expect(graph.relationships.first.toConceptId, 'hard-concept');

        verify(
          () => mockExtraction.generateSubConcepts(
            parentConceptId: 'hard-concept',
            parentName: 'Hard Concept',
            parentDescription: 'Very complex',
            quizQuestion: 'Explain everything?',
            quizAnswer: 'Everything is complex.',
            sourceDocumentId: 'doc1',
          ),
        ).called(1);
      });

      test('does not split items with predictedDifficulty <= 8', () async {
        when(
          () => mockExtraction.extract(
            documentId: any(named: 'documentId'),
            documentTitle: any(named: 'documentTitle'),
            documentContent: any(named: 'documentContent'),
            existingConceptIds: any(named: 'existingConceptIds'),
            predictionAccuracy: any(named: 'predictionAccuracy'),
          ),
        ).thenAnswer(
          (_) async => ExtractionResult(
            concepts: [
              Concept(
                id: 'easy-concept',
                name: 'Easy Concept',
                description: 'Simple',
                sourceDocumentId: '',
              ),
            ],
            relationships: const [],
            quizItems: [
              QuizItem.newCard(
                id: 'q1',
                conceptId: 'easy-concept',
                question: 'Simple question?',
                answer: 'Simple answer.',
                predictedDifficulty: 6.0,
              ),
            ],
          ),
        );

        final container = createContainer(httpClient: httpClient);
        await container.read(knowledgeGraphProvider.future);

        container.read(ingestProvider.notifier).selectCollection({
          'id': 'col1',
          'name': 'Engineering',
        });
        await container.read(ingestProvider.notifier).startIngestion();

        final graph = await container.read(knowledgeGraphProvider.future);
        expect(graph.concepts, hasLength(1));
        expect(graph.quizItems, hasLength(1));

        verifyNever(
          () => mockExtraction.generateSubConcepts(
            parentConceptId: any(named: 'parentConceptId'),
            parentName: any(named: 'parentName'),
            parentDescription: any(named: 'parentDescription'),
            quizQuestion: any(named: 'quizQuestion'),
            quizAnswer: any(named: 'quizAnswer'),
            sourceDocumentId: any(named: 'sourceDocumentId'),
          ),
        );
      });

      test('continues gracefully when split fails', () async {
        when(
          () => mockExtraction.extract(
            documentId: any(named: 'documentId'),
            documentTitle: any(named: 'documentTitle'),
            documentContent: any(named: 'documentContent'),
            existingConceptIds: any(named: 'existingConceptIds'),
            predictionAccuracy: any(named: 'predictionAccuracy'),
          ),
        ).thenAnswer(
          (_) async => ExtractionResult(
            concepts: [
              Concept(
                id: 'hard-concept',
                name: 'Hard Concept',
                description: 'Very complex',
                sourceDocumentId: '',
              ),
            ],
            relationships: const [],
            quizItems: [
              QuizItem.newCard(
                id: 'q1',
                conceptId: 'hard-concept',
                question: 'Explain everything?',
                answer: 'Everything is complex.',
                predictedDifficulty: 9.0,
              ),
            ],
          ),
        );

        when(
          () => mockExtraction.generateSubConcepts(
            parentConceptId: any(named: 'parentConceptId'),
            parentName: any(named: 'parentName'),
            parentDescription: any(named: 'parentDescription'),
            quizQuestion: any(named: 'quizQuestion'),
            quizAnswer: any(named: 'quizAnswer'),
            sourceDocumentId: any(named: 'sourceDocumentId'),
          ),
        ).thenThrow(Exception('API error'));

        final container = createContainer(httpClient: httpClient);
        await container.read(knowledgeGraphProvider.future);

        container.read(ingestProvider.notifier).selectCollection({
          'id': 'col1',
          'name': 'Engineering',
        });
        await container.read(ingestProvider.notifier).startIngestion();

        // Should complete successfully despite split failure
        final state = container.read(ingestProvider);
        expect(state.phase, IngestPhase.done);

        // Original item kept
        final graph = await container.read(knowledgeGraphProvider.future);
        expect(graph.concepts, hasLength(1));
        expect(graph.quizItems, hasLength(1));
      });

      test('caps at 3 splits per document', () async {
        when(
          () => mockExtraction.extract(
            documentId: any(named: 'documentId'),
            documentTitle: any(named: 'documentTitle'),
            documentContent: any(named: 'documentContent'),
            existingConceptIds: any(named: 'existingConceptIds'),
            predictionAccuracy: any(named: 'predictionAccuracy'),
          ),
        ).thenAnswer(
          (_) async => ExtractionResult(
            concepts: [
              for (int i = 0; i < 5; i++)
                Concept(
                  id: 'hard-$i',
                  name: 'Hard $i',
                  description: 'Complex $i',
                  sourceDocumentId: '',
                ),
            ],
            relationships: const [],
            quizItems: [
              for (int i = 0; i < 5; i++)
                QuizItem.newCard(
                  id: 'q-$i',
                  conceptId: 'hard-$i',
                  question: 'Q $i?',
                  answer: 'A $i.',
                  predictedDifficulty: 9.0,
                ),
            ],
          ),
        );

        when(
          () => mockExtraction.generateSubConcepts(
            parentConceptId: any(named: 'parentConceptId'),
            parentName: any(named: 'parentName'),
            parentDescription: any(named: 'parentDescription'),
            quizQuestion: any(named: 'quizQuestion'),
            quizAnswer: any(named: 'quizAnswer'),
            sourceDocumentId: any(named: 'sourceDocumentId'),
          ),
        ).thenAnswer((_) async => SubConceptSuggestion(entries: const []));

        final container = createContainer(httpClient: httpClient);
        await container.read(knowledgeGraphProvider.future);

        container.read(ingestProvider.notifier).selectCollection({
          'id': 'col1',
          'name': 'Engineering',
        });
        await container.read(ingestProvider.notifier).startIngestion();

        // Only 3 splits attempted despite 5 high-difficulty items
        verify(
          () => mockExtraction.generateSubConcepts(
            parentConceptId: any(named: 'parentConceptId'),
            parentName: any(named: 'parentName'),
            parentDescription: any(named: 'parentDescription'),
            quizQuestion: any(named: 'quizQuestion'),
            quizAnswer: any(named: 'quizAnswer'),
            sourceDocumentId: any(named: 'sourceDocumentId'),
          ),
        ).called(3);
      });

      test(
        'deduplicates by parent concept when multiple quiz items share one',
        () async {
          when(
            () => mockExtraction.extract(
              documentId: any(named: 'documentId'),
              documentTitle: any(named: 'documentTitle'),
              documentContent: any(named: 'documentContent'),
              existingConceptIds: any(named: 'existingConceptIds'),
              predictionAccuracy: any(named: 'predictionAccuracy'),
            ),
          ).thenAnswer(
            (_) async => ExtractionResult(
              concepts: [
                Concept(
                  id: 'hard-concept',
                  name: 'Hard Concept',
                  description: 'Very complex',
                  sourceDocumentId: '',
                ),
              ],
              relationships: const [],
              quizItems: [
                // Two quiz items referencing the same concept, both > 8.0
                QuizItem.newCard(
                  id: 'q1',
                  conceptId: 'hard-concept',
                  question: 'Q1?',
                  answer: 'A1.',
                  predictedDifficulty: 9.0,
                ),
                QuizItem.newCard(
                  id: 'q2',
                  conceptId: 'hard-concept',
                  question: 'Q2?',
                  answer: 'A2.',
                  predictedDifficulty: 8.5,
                ),
              ],
            ),
          );

          when(
            () => mockExtraction.generateSubConcepts(
              parentConceptId: any(named: 'parentConceptId'),
              parentName: any(named: 'parentName'),
              parentDescription: any(named: 'parentDescription'),
              quizQuestion: any(named: 'quizQuestion'),
              quizAnswer: any(named: 'quizAnswer'),
              sourceDocumentId: any(named: 'sourceDocumentId'),
            ),
          ).thenAnswer((_) async => SubConceptSuggestion(entries: const []));

          final container = createContainer(httpClient: httpClient);
          await container.read(knowledgeGraphProvider.future);

          container.read(ingestProvider.notifier).selectCollection({
            'id': 'col1',
            'name': 'Engineering',
          });
          await container.read(ingestProvider.notifier).startIngestion();

          // Only 1 split attempted — same concept deduped
          verify(
            () => mockExtraction.generateSubConcepts(
              parentConceptId: 'hard-concept',
              parentName: any(named: 'parentName'),
              parentDescription: any(named: 'parentDescription'),
              quizQuestion: any(named: 'quizQuestion'),
              quizAnswer: any(named: 'quizAnswer'),
              sourceDocumentId: any(named: 'sourceDocumentId'),
            ),
          ).called(1);
        },
      );
    });
  });
}

class _InMemoryGraphNotifier extends KnowledgeGraphNotifier {
  KnowledgeGraph _graph = KnowledgeGraph.empty;

  @override
  Future<KnowledgeGraph> build() async => _graph;

  @override
  Future<void> updateQuizItem(QuizItem updated) async {
    _graph = _graph.withUpdatedQuizItem(updated);
    state = AsyncData(_graph);
  }

  @override
  Future<void> ingestExtraction(
    ExtractionResult result, {
    required String documentId,
    required String documentTitle,
    required String updatedAt,
    String? collectionId,
    String? collectionName,
    String? documentText,
  }) async {
    _graph = _graph.withNewExtraction(
      result,
      documentId: documentId,
      documentTitle: documentTitle,
      updatedAt: updatedAt,
      collectionId: collectionId,
      collectionName: collectionName,
      documentText: documentText,
    );
    state = AsyncData(_graph);
  }
}
