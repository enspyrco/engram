# Retire quiz cards

Status: design. Decided by Nick (2026-12-21/22): quiz cards retire as a way of learning (https://github.com/enspyrco/engram/issues/193#issuecomment-7934651193, corrected at https://github.com/enspyrco/engram/issues/193#issuecomment-7949688281). Three facts follow from those decisions:

- **No card state migrates.** Each concept's schedule starts fresh at its first graded reply.
- **No rubric is stored on a concept.** A rubric is written with each opening, for its context (`docs/design/conversations-in-walks/DESIGN.md`).
- **Reviews are conversations at a point in a walk.** Phase A of that design (session task 42) is the first one.

This note lists what reads card state today and what each piece reads instead.

## What replaces the card

**`ConceptSchedule`**: the FSRS state of one concept. It holds the concept id, difficulty, stability, FSRS state, lapses, last review, next review and review count. It exists only once a concept has had a graded reply. A concept without one is **new**.

It is named for what it is, the schedule of a concept. Nothing about it is card-shaped: no question, no answer, no rubric. A review writes one FSRS step to it, from the rating the grader's policy gives the first reply (`RatingPolicy`, `lib/src/models/assessment.dart`).

Until the shared store exists (the intersyntactic database module, session tasks 53 and 64), it lives in a new Drift table with its own sync changeset entry. Its home moves when the store lands.

## What reads card state today, and what it reads instead

QuizItem reaches 39 files in `lib/`.

| Reads cards today | Instead |
|---|---|
| `masteryStateOf`, `freshnessOf` (`lib/src/engine/mastery_state.dart`): average retrievability over a concept's cards | The concept's own retrievability. **A new concept is `due`**, not `mastered`: the old "no cards means an informational node, so mastered" rule would paint every fresh concept green. |
| `GraphAnalyzer.isConceptGraduated` and unlocking | `ConceptSchedule.fsrsState >= 2`. A new concept hasn't graduated. Locking is an acquisition rule (session task 60); see open question 2. |
| `scheduleDueItems` (`lib/src/engine/scheduler.dart`) | Due concepts. The caller is phase A's story, not a quiz screen. |
| `GapAnalyzer` "has quiz items" | Has a schedule, or has passages. The gap types themselves don't change. |
| Dashboard stats, filtered graph, mastered counts | Counts of concepts by mastery state. |
| `isMasteredForUnlock` (stability ≥ 21 days): challenges, relays, friend cards | The same test on `ConceptSchedule`. |
| Nudges ("remind a friend about overdue") | Overdue concepts. Only the noun changes. |
| Challenges (`quizItemSnapshot`: send a friend a card) | **No card to send.** See open question 1. |

## What is deleted

- **The quiz screen, the quiz session provider and the session state.**
- **`QuizItem`, the `drift_quiz_items` table, and its mappers, changeset entry and Firestore path.** One Drift migration drops the table and creates `concept_schedules`.
- **The card side of extraction.** That is the `quizItems` output and its rubric and predicted-difficulty prompt rules, plus `rejectedRubricCount`. Extraction makes cheaper calls as a result.
- **Predicted difficulty and its calibration loop** (FSRS Phase 4: `difficulty_evaluation`, the dashboard prediction card, the calibration note in the extraction prompt). Claude predicted each card's difficulty, and there are no cards.
  - FSRS's initial difficulty now comes from the first rating, the standard FSRS start.
  - Predicting difficulty could come back per opening, once openings exist.
- **Auto sub-concept splitting by card difficulty** (`predictedDifficulty > 8`). It keyed on a card number that no longer exists.
  - Manual splitting stays. The split sheet stops generating cards for the new sub-concepts.
- **Lab test data and lab screens that build cards.** These are updated to match.

**Archive first, cheaply.** Before the migration drops the table, export each device's cards once to a JSON file in the app's documents folder. Nothing reads the file. It keeps Nick's and Mary's review history recoverable in case a later study wants it.

## The gap this opens, and the order that closes it

**If this ships alone, the app has no way to review anything.** The quiz screen goes and phase A's story openings aren't built yet. Every concept would sit at `due` with nothing to do about it.

So this ships **together with phase A** (session task 42), as one release with two PRs:

1. This PR: schedules move to concepts, cards are deleted.
2. Phase A: story openings write the first reviews.

The PRs merge back to back. Neither goes to Nick's or Mary's devices without the other.

## Open questions for Nick

1. **Challenges.** A challenge sent a friend a card. Without cards, should it retire, or come back later as "open a conversation with a friend about a concept you've mastered"? I'd retire it now and let it return as a walk once phase B (margin conversations) exists. Nudges and relays carry on with the noun changed.
2. **Locking.** With every schedule starting fresh, every concept below the graph's roots is locked until its prerequisites graduate. A walk can't open a conversation about a locked concept. Choose one:
   - keep locking, which means a long climb from the roots for existing graphs;
   - stop locking concepts for review now, ahead of session task 60, where unlocking becomes a per-learner acquisition rule.

   I'd stop locking now. Prerequisites still order which openings come first.
3. **No API key.** With cards gone, every review needs a model call. Without a key, the learner can read and explore the graph but can't review anything. Is that the intended product, or should there be a no-key way in? For example, credits, or a "what does this remind you of?" answer written now and graded later.
