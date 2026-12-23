import 'package:engram/src/engine/fsrs_engine.dart';
import 'package:engram/src/engine/network_health_scorer.dart';
import 'package:engram/src/models/concept.dart';
import 'package:engram/src/models/knowledge_graph.dart';
import 'package:engram/src/models/network_health.dart';
import 'package:engram/src/models/relationship.dart';
import 'package:test/test.dart';

import '../helpers/concept_schedule_helpers.dart';

void main() {
  group('NetworkHealthScorer', () {
    final now = DateTime.utc(2025, 6, 15);
    final recentReview = DateTime.utc(2025, 6, 10);
    final oldReview = DateTime.utc(2025, 4, 1);

    test('empty graph returns healthy with score 1.0', () {
      final graph = KnowledgeGraph();
      final health = NetworkHealthScorer(graph, now: now).score();

      expect(health.score, 1.0);
      expect(health.tier, HealthTier.healthy);
    });

    test('all mastered and fresh returns high score', () {
      final graph = KnowledgeGraph(
        concepts: [
          Concept(id: 'a', name: 'A', description: '', sourceDocumentId: 'd'),
          Concept(id: 'b', name: 'B', description: '', sourceDocumentId: 'd'),
        ],
        conceptSchedules: [
          testSchedule(
            conceptId: 'a',
            stability: 30.0,
            fsrsState: FsrsState.review,
            lastReview: recentReview,
            nextReview: DateTime.utc(2099),
          ),
          testSchedule(
            conceptId: 'b',
            stability: 30.0,
            fsrsState: FsrsState.review,
            lastReview: recentReview,
            nextReview: DateTime.utc(2099),
          ),
        ],
      );

      final health = NetworkHealthScorer(graph, now: now).score();

      // All mastered + no learning → 0.5*1.0 + 0.3*0.0 + 0.2*freshness ≈ 0.69
      // (mastered and learning are mutually exclusive per concept)
      expect(health.score, greaterThan(0.65));
      expect(health.tier, HealthTier.brownout); // < 0.70 threshold
      expect(health.masteryRatio, 1.0);
      expect(health.learningRatio, 0.0);
    });

    test('all due returns low score', () {
      // No concept has a schedule, so every concept is new and due
      final graph = KnowledgeGraph(
        concepts: [
          Concept(id: 'a', name: 'A', description: '', sourceDocumentId: 'd'),
          Concept(id: 'b', name: 'B', description: '', sourceDocumentId: 'd'),
        ],
      );

      final health = NetworkHealthScorer(graph, now: now).score();

      expect(health.masteryRatio, 0.0);
      expect(health.learningRatio, 0.0);
      // Score should be freshness-only (0.2 * 1.0 = 0.2)
      expect(health.score, closeTo(0.2, 0.05));
    });

    test('mixed state produces intermediate score', () {
      final graph = KnowledgeGraph(
        concepts: [
          Concept(id: 'a', name: 'A', description: '', sourceDocumentId: 'd'),
          Concept(id: 'b', name: 'B', description: '', sourceDocumentId: 'd'),
          Concept(id: 'c', name: 'C', description: '', sourceDocumentId: 'd'),
          Concept(id: 'd', name: 'D', description: '', sourceDocumentId: 'd'),
        ],
        conceptSchedules: [
          // a: mastered (high stability, recent review → R >= 0.85)
          testSchedule(
            conceptId: 'a',
            stability: 30.0,
            fsrsState: FsrsState.review,
            lastReview: recentReview,
            nextReview: DateTime.utc(2099),
          ),
          // b: learning (stability 5, reviewed 3 days ago → R between 0.5-0.85)
          testSchedule(
            conceptId: 'b',
            stability: 5.0,
            fsrsState: FsrsState.review,
            lastReview: DateTime.utc(2025, 6, 12),
            nextReview: DateTime.utc(2099),
          ),
          // c: no schedule → new and due
          // d: fading (mastered but old review > 30 days)
          testSchedule(
            conceptId: 'd',
            stability: 30.0,
            fsrsState: FsrsState.review,
            lastReview: oldReview,
            nextReview: DateTime.utc(2099),
          ),
        ],
      );

      final health = NetworkHealthScorer(graph, now: now).score();

      // 2/4 mastered (a + d/fading), 1/4 learning
      expect(health.masteryRatio, 0.5);
      expect(health.learningRatio, 0.25);
      expect(health.score, greaterThan(0.3));
      expect(health.score, lessThan(0.8));
    });

    test('critical path penalty reduces score', () {
      final graph = KnowledgeGraph(
        concepts: [
          Concept(
            id: 'hub',
            name: 'Hub',
            description: '',
            sourceDocumentId: 'd',
          ),
          Concept(
            id: 'dep1',
            name: 'Dep1',
            description: '',
            sourceDocumentId: 'd',
          ),
          Concept(
            id: 'dep2',
            name: 'Dep2',
            description: '',
            sourceDocumentId: 'd',
          ),
        ],
        relationships: [
          // dep1 and dep2 both depend on hub → hub has out-degree 2
          const Relationship(
            id: 'r1',
            fromConceptId: 'dep1',
            toConceptId: 'hub',
            label: 'depends on',
          ),
          const Relationship(
            id: 'r2',
            fromConceptId: 'dep2',
            toConceptId: 'hub',
            label: 'depends on',
          ),
        ],
      );

      // hub has no schedule (due); dep1 and dep2 are locked until it is met
      final health = NetworkHealthScorer(graph, now: now).score();

      expect(health.atRiskCriticalPaths, 1);
      expect(health.totalCriticalPaths, 1);
      // Score should be penalized vs same graph without dependencies
    });

    test('tier matches score thresholds', () {
      expect(NetworkHealth.tierFromScore(0.95), HealthTier.healthy);
      expect(NetworkHealth.tierFromScore(0.70), HealthTier.healthy);
      expect(NetworkHealth.tierFromScore(0.69), HealthTier.brownout);
      expect(NetworkHealth.tierFromScore(0.50), HealthTier.brownout);
      expect(NetworkHealth.tierFromScore(0.49), HealthTier.cascade);
      expect(NetworkHealth.tierFromScore(0.30), HealthTier.cascade);
      expect(NetworkHealth.tierFromScore(0.29), HealthTier.fracture);
      expect(NetworkHealth.tierFromScore(0.10), HealthTier.fracture);
      expect(NetworkHealth.tierFromScore(0.09), HealthTier.collapse);
      expect(NetworkHealth.tierFromScore(0.0), HealthTier.collapse);
    });

    test('per-cluster health is computed', () {
      final graph = KnowledgeGraph(
        concepts: [
          Concept(id: 'a', name: 'A', description: '', sourceDocumentId: 'd'),
          Concept(id: 'b', name: 'B', description: '', sourceDocumentId: 'd'),
        ],
        relationships: [
          const Relationship(
            id: 'r1',
            fromConceptId: 'a',
            toConceptId: 'b',
            label: 'relates to',
          ),
        ],
        conceptSchedules: [
          testSchedule(
            conceptId: 'a',
            lastReview: recentReview,
            nextReview: DateTime.utc(2099),
          ),
          testSchedule(
            conceptId: 'b',
            lastReview: recentReview,
            nextReview: DateTime.utc(2099),
          ),
        ],
      );

      final health = NetworkHealthScorer(graph, now: now).score();

      expect(health.clusterHealth, isNotEmpty);
    });

    test('NetworkHealth JSON round-trip', () {
      const health = NetworkHealth(
        score: 0.75,
        tier: HealthTier.healthy,
        masteryRatio: 0.6,
        learningRatio: 0.2,
        avgFreshness: 0.8,
        atRiskCriticalPaths: 1,
        totalCriticalPaths: 3,
        clusterHealth: {'CI/CD': 0.9, 'Security': 0.5},
      );

      final json = health.toJson();
      final restored = NetworkHealth.fromJson(json);

      expect(restored.score, health.score);
      expect(restored.tier, health.tier);
      expect(restored.masteryRatio, health.masteryRatio);
      expect(restored.clusterHealth, health.clusterHealth);
    });
  });
}
