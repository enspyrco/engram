import '../../../engine/fsrs_engine.dart';
import '../../../models/concept.dart';
import '../../../models/concept_meeting.dart';
import '../../../models/concept_schedule.dart';
import '../../../models/relationship.dart';

/// Shared graph test data for the visual lab.
///
/// Extracted from `GraphLabScreen` so that the graph lab, overlay lab, and glow
/// lab tabs can all reuse the same concept topology without duplication.

/// Reference timestamp for schedule and meeting fields.
final labNow = DateTime.now().toUtc();

// ---------------------------------------------------------------------------
// Initial graph: 6 concepts, 5 relationships, 4 schedules.
//
// Topology:
//   A (mastered)  <-depends on-  B (learning)
//   A  --relates to-->  C (due)
//   C  <-depends on-  D (locked -- C has not been met)
//   A  <-relates to-  E (fading)
//   E  <-relates to-  F (mastered)
//
// Start with 3 (A, B, C), add D/E/F one at a time via "Add Node".
// ---------------------------------------------------------------------------

final labInitialConcepts = [
  Concept(
    id: 'a',
    name: 'Spaced Repetition',
    description:
        'Reviewing material at increasing intervals to combat forgetting',
    sourceDocumentId: 'doc-lab',
  ),
  Concept(
    id: 'b',
    name: 'Leitner System',
    description: 'Card-box system that sorts flashcards by mastery level',
    sourceDocumentId: 'doc-lab',
  ),
  Concept(
    id: 'c',
    name: 'Active Recall',
    description:
        'Actively retrieving information from memory rather than re-reading',
    sourceDocumentId: 'doc-lab',
  ),
  Concept(
    id: 'd',
    name: 'FSRS Algorithm',
    description: 'Free Spaced Repetition Scheduler — modern successor to SM-2',
    sourceDocumentId: 'doc-lab',
  ),
  Concept(
    id: 'e',
    name: 'Forgetting Curve',
    description: 'Ebbinghaus curve showing exponential memory decay over time',
    sourceDocumentId: 'doc-lab',
  ),
  Concept(
    id: 'f',
    name: 'Memory Palace',
    description: 'Method of loci — placing items in imagined spatial locations',
    sourceDocumentId: 'doc-lab',
  ),
];

final labInitialRelationships = [
  const Relationship(
    id: 'r1',
    fromConceptId: 'b',
    toConceptId: 'a',
    label: 'depends on',
  ),
  const Relationship(
    id: 'r2',
    fromConceptId: 'd',
    toConceptId: 'c',
    label: 'depends on',
  ),
  const Relationship(
    id: 'r3',
    fromConceptId: 'c',
    toConceptId: 'a',
    label: 'relates to',
  ),
  const Relationship(
    id: 'r4',
    fromConceptId: 'e',
    toConceptId: 'a',
    label: 'relates to',
  ),
  const Relationship(
    id: 'r5',
    fromConceptId: 'f',
    toConceptId: 'e',
    label: 'relates to',
  ),
];

/// A schedule for the lab, reviewed [reviewedDaysAgo] days ago.
ConceptSchedule labSchedule(
  String conceptId, {
  required double stability,
  required FsrsState fsrsState,
  required int reviewedDaysAgo,
  required int dueInDays,
}) =>
    ConceptSchedule.parse(
      conceptId: conceptId,
      difficulty: 5.0,
      stability: stability,
      fsrsState: fsrsState.value,
      lapses: 0,
      lastReview: labNow.subtract(Duration(days: reviewedDaysAgo)),
      nextReview: labNow.add(Duration(days: dueInDays)),
      reviewCount: 1,
    )!;

/// A lab meeting of [conceptId] by a story.
ConceptMeeting labMeeting(String conceptId) => ConceptMeeting(
  id: 'met-$conceptId',
  conceptId: conceptId,
  metAt: labNow,
  kind: ConceptMeetingKind.storyTaught,
);

final labInitialSchedules = [
  // A -> mastered: review state, high stability, recent review
  labSchedule(
    'a',
    stability: 100.0,
    fsrsState: FsrsState.review,
    reviewedDaysAgo: 2,
    dueInDays: 30,
  ),
  // B -> learning: learning state, low stability
  labSchedule(
    'b',
    stability: 5.0,
    fsrsState: FsrsState.learning,
    reviewedDaysAgo: 1,
    dueInDays: 7,
  ),
  // C -> due: no schedule (new). D -> locked: C has not been met.
  // E -> fading: review state but last review > 30 days ago
  labSchedule(
    'e',
    stability: 1000.0,
    fsrsState: FsrsState.review,
    reviewedDaysAgo: 45,
    dueInDays: 0,
  ),
  // F -> mastered: review state, high stability, recent review
  labSchedule(
    'f',
    stability: 80.0,
    fsrsState: FsrsState.review,
    reviewedDaysAgo: 3,
    dueInDays: 25,
  ),
];

/// Every scheduled concept in the initial graph has been met; C has not.
final labInitialMeetings = [
  for (final id in ['a', 'b', 'e', 'f']) labMeeting(id),
];

// ---------------------------------------------------------------------------
// Batch 2: simulated second document ingestion — "Learning Techniques".
//
// 5 new concepts that connect to existing nodes A and C.
// Topology:
//   G (learning)  ──relates to──>  A
//   H (due)       ──relates to──>  C
//   I (locked)    ──depends on──>  C  (C is due, so I is locked)
//   J (locked)    ──depends on──>  H  (H is due, so J is locked)
//   K (due)       ──relates to──>  G
// ---------------------------------------------------------------------------

final labBatch2Concepts = [
  Concept(
    id: 'g',
    name: 'Interleaving',
    description: 'Mixing different topics during study sessions',
    sourceDocumentId: 'doc-lab-2',
  ),
  Concept(
    id: 'h',
    name: 'Desirable Difficulty',
    description: 'Making learning harder to improve long-term retention',
    sourceDocumentId: 'doc-lab-2',
  ),
  Concept(
    id: 'i',
    name: 'Testing Effect',
    description: 'Taking tests improves long-term retention more than re-study',
    sourceDocumentId: 'doc-lab-2',
  ),
  Concept(
    id: 'j',
    name: 'Elaborative Interrogation',
    description: 'Asking "why" and "how" questions to deepen understanding',
    sourceDocumentId: 'doc-lab-2',
  ),
  Concept(
    id: 'k',
    name: 'Dual Coding',
    description:
        'Combining verbal and visual information for stronger encoding',
    sourceDocumentId: 'doc-lab-2',
  ),
];

final labBatch2Relationships = [
  const Relationship(
    id: 'r6',
    fromConceptId: 'g',
    toConceptId: 'a',
    label: 'relates to',
  ),
  const Relationship(
    id: 'r7',
    fromConceptId: 'h',
    toConceptId: 'c',
    label: 'relates to',
  ),
  const Relationship(
    id: 'r8',
    fromConceptId: 'i',
    toConceptId: 'c',
    label: 'depends on',
  ),
  const Relationship(
    id: 'r9',
    fromConceptId: 'j',
    toConceptId: 'h',
    label: 'depends on',
  ),
  const Relationship(
    id: 'r10',
    fromConceptId: 'k',
    toConceptId: 'g',
    label: 'relates to',
  ),
];

final labBatch2Schedules = [
  // G -> learning: learning state
  labSchedule(
    'g',
    stability: 5.0,
    fsrsState: FsrsState.learning,
    reviewedDaysAgo: 1,
    dueInDays: 7,
  ),
  // H, K -> due: no schedule. I -> locked (C not met). J -> locked (H not
  // met).
];

final labBatch2Meetings = [labMeeting('g')];
