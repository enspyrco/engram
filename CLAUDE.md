# Engram

Flutter app that reads an Outline wiki (being retired: xflow, `enspyrco/xflow`, becomes the reader and engram the data store), uses Claude API to extract a knowledge graph (concepts + relationships with source passages), and schedules each concept for review with FSRS spaced repetition. Quiz cards are retired (`docs/design/retire-quiz-cards/DESIGN.md`); reviews become conversations in walks (`docs/design/conversations-in-walks/DESIGN.md`). Visual knowledge graph that "lights up" as you learn.

## Architecture
- **Models**: Immutable data classes with `fromJson`/`toJson` and `withXxx()` update methods
- **Scheduling Engine**: FSRS (`fsrs` pub package, pure function, no class state). Scheduling state lives on `ConceptSchedule` (one per concept, `lib/src/models/concept_schedule.dart`), which exists only after a concept's first graded review; a concept without one is new. FSRS's initial difficulty comes from the first rating. Mastery uses the concept's own FSRS retrievability; `masteryStateOf` and `freshnessOf` compute from its schedule, and a new concept is `due`. `ConceptSchedule.isMasteredForUnlock` checks `stability >= 21 days` (relays, guardians, friends' mastery). `scheduleDueConcepts` returns due concepts and supports an optional `collectionId` filter — unlocking remains graph-wide, only concept selection is scoped. `desiredRetentionProvider` computes per-concept retention based on graph position (hub=0.95, leaf=0.85, guardian=0.97, mission=0.95)
- **Graph Analyzer**: Concept unlocking by meeting — a concept opens once each prerequisite has been met in one of the learner's walks (`ConceptMeeting`, `metConceptIdsProvider`); FSRS graduation gates nothing. Meetings are written when a dashboard narration teaches a concept (`ConceptMeetingKind.storyTaught`) or the learner answers an opening about it (`openingAnswered`). Also topological sort and cycle detection
- **Reviews (conversations in walks, phase A)**: A narration asks before it tells: it pauses at a `StoryOpening` (an *apply* opening about a due concept, with a `Rubric` written alongside it for that point in the story) before the story teaches the concept. The learner's first reply is graded by `BlindAssessor`, which sees the opening, the rubric and the reply but no model answer; `checkParroting` marks a criterion missed if it was credited only with words the learner could already see. Every reply is stored as an `EvidenceEvent`; `exchangeCountsAs` (`lib/src/engine/review_rule.dart`) decides what it counts as. It becomes an FSRS step only while Settings' "Story grades drive scheduling" is on for that opening kind (off by default)
- **Storage**: `GraphStore` — Firestore primary (`users/{uid}/data/graph/`), local JSON fallback (migrating to local-first Drift/SQLite — see `docs/LOCAL_FIRST.md`). Firestore save uses upsert + orphan cleanup (not destructive delete-all), batched in 500-op chunks. `SettingsRepository` — API keys + social settings via `shared_preferences`; `UserProfileRepository` — Firestore user profiles; `SocialRepository` — wiki groups, friends, nudges; `TeamRepository` — network health, clusters, guardians, goals, glory board
- **Auth**: Firebase Auth with Google Sign-In + Apple Sign-In; `firestoreProvider` for injectable Firestore instance
- **State Management**: Riverpod (manual, no codegen) — `Notifier`/`AsyncNotifier` classes. Wiki group membership flows through a provider dependency chain: `wikiGroupMembershipProvider` (gated by friend discovery setting, ensures `joinWikiGroup` before any Firestore listener) → `teamRepositoryProvider` → all team notifiers (storms, relays, goals, guardians, glory board). `socialRepositoryProvider` lives in its own file to avoid circular imports
- **Knowledge Graph**: Custom `ForceDirectedGraphWidget` with `CustomPainter` + Fruchterman-Reingold layout, nodes colored by mastery (grey→red→amber→green), team avatar overlay. Incremental layout: existing nodes are pinned as immovable anchors, new nodes animate into position via force simulation. Glow integration: `glowNodeIds` + `glowIntensity` on `GraphPainter` render cyan radial halo (3x radius) + bright ring on nodes and blurred cyan edge underlay; 4s `AnimationController` on widget fades intensity 1.0→0.0, `onGlowComplete` callback clears `glowNodeIdsProvider`
- **Network Health**: `NetworkHealthScorer` computes composite health from mastery + freshness + critical paths; `ClusterDetector` finds concept communities via label propagation
- **Curiosity Engine**: `GapAnalyzer` detects structural gaps (cluster isolation, structural thinness, relationship type gaps, critical bottlenecks). `RecommendationService` searches Outline for documents that would bridge gaps, uses Claude with forced tool use to score candidates. `RecommendationEvaluation` tracks predicted vs actual edges. Providers: `gapAnalysisProvider` (watches `graphStructureProvider`, not full graph), `recommendationProvider` (phase state machine: idle→analyzing→searching→evaluating→done/error, parallelized gap evaluation via `Future.wait`). One-tap ingest: `ingestRecommendation()` on `RecommendationNotifier` (fetch→extract→merge→evaluate), per-card `RecommendationIngestResult` with status enum + evaluation result + `ingestedConceptIds`, double-tap guard, specific `OutlineApiException`/`ExtractionException` handling. Glow integration: "View in Graph" button on completed cards sets `glowNodeIdsProvider` and navigates to Dashboard tab
- **Services**: `OutlineClient` (HTTP), `ExtractionService` (Claude API via `anthropic_sdk_dart`), `RecommendationService` (Claude API for gap-filling evaluation), `NarrationService` (writes story scripts and their openings), `ElevenLabsClient` (TTS), `BlindAssessor` (grades opening replies)
- **Social**: Wiki-URL-based friend discovery (SHA-256 hash of normalized URL), nudge (remind about overdue concepts). Challenges are retired for now
- **Cooperative Game**: Guardian system (volunteer to protect concept clusters), team goals (cooperative targets with contribution tracking), glory board (leaderboard with guardian/mission/goal points), repair mission elevated retention (0.95 `desired_retention` for mission concepts)

## Screens
- **Sign In**: Apple + Google branded sign-in buttons (auth gate before main app)
- **Dashboard**: Stats cards, mastery bar (concepts by mastery state), knowledge graph visualization (tap a concept to split it into sub-concepts), narration (a story pauses at an opening for the learner's reply before teaching that concept; playing it records its concepts as met), curiosity engine card (gap count + top recommendation + scan/explore actions)
- **Ingest**: Collection picker → per-document extraction progress with live animated knowledge graph (new concepts settle into place via pinned force-directed layout). Quick-link to Recommendations screen
- **Recommendations**: Curiosity engine screen — browse detected knowledge gaps (chip list with severity colors), scan wiki for gap-filling documents, view scored recommendations with predicted new edges. One-tap ingest button per card (idle→ingesting→evaluating→completed/error states), post-ingest evaluation badge showing predicted vs actual edge accuracy. "View in Graph" button on completed cards navigates to Dashboard with cyan glow on newly ingested nodes
- **Social** (was Friends): 3-tab layout — Friends (friend list + nudges) | Team (guardians + goals + missions) | Glory (ranked leaderboard)
- **Settings**: API key configuration (Outline URL/key, Anthropic key); "Story grades drive scheduling" switch (off by default)

## Development
```bash
flutter pub get
flutter analyze
flutter test
flutter run -d macos
```

## Visual Lab
```bash
flutter run -d macos -t lib/main_lab.dart
```
Standalone entry point — no Firebase, no auth, no Riverpod. 4-tab layout: Graph (existing `GraphLabScreen`), Overlays (storm/catastrophe), Glow (cyan halo animation), Widgets (scrollable catalog of all visual widget states).

## Testing
Tests mirror lib/src/ structure. Use `mocktail` for mocking HTTP clients. Widget tests override providers with `_PreloadedGraphNotifier` to avoid async I/O. Custom `ForceDirectedGraphWidget` settles via temperature annealing, so `pumpAndSettle()` works in all tests. Always handle all analyzer hints — never use `// ignore` comments; fix the root cause instead.

## Debugging Strategy
When something visual doesn't work, **isolate → simplify → layer back in**:
1. **Isolate** — Create a standalone screen (like `GraphLabScreen`) with hardcoded test data. Remove providers, auth, network, and other moving parts. Wire it as the default tab so it opens immediately.
2. **Simplify** — Start with the absolute minimum: does a colored box render? Does a single node show? Build up from what works.
3. **Layer back in** — Add complexity one piece at a time (edges, labels, animation, interaction) so you can pinpoint exactly which addition breaks things.

This caught a `CustomPaint` sizing bug that was invisible in production (tight constraints from `Expanded` masked a `SizedBox.shrink()` child that collapsed to 0x0 under loose constraints).

## Synaptic Web Game Design

`docs/SYNAPTIC_WEB_GAME_DESIGN.md` contains the full creative vision for the cooperative network game. All phases complete and merged:
- Phases 1-3: Custom canvas + team overlay + catastrophe system (#32)
- Phase 4a: Guardian system + team goals + glory board (#42)
- Phase 4b: Relay challenges + entropy storms (#44)

## Architecture Decision Records

When starting a new session, remind the user about these architectural decisions:

- `docs/GRAPH_STATE_MANAGEMENT.md` — Analysis of graph-based state management options. Decision: stay with Riverpod, normalize incrementally. Split `graphStructureProvider` from schedule and meeting state to avoid wasted recomputation.
- `docs/LOCAL_FIRST.md` — Local-first architecture plan. Decision: migrate to Drift/SQLite as primary storage, Firestore as sync peer. Device is source of truth; server handles compute, sync, and social coordination.
- `docs/CRDT_SYNC_ARCHITECTURE.md` — CRDT sync design for local-first. Knowledge graph operations map naturally to G-Set, LWW-Register, and G-Counter CRDTs. Cooperative game features are accidentally CRDT-native.
- `docs/FSRS_MIGRATION.md` — Migration from SM-2 to FSRS (Phases 1-4 complete; Phase 4's predicted difficulty and auto-splitting retired with quiz cards). Key insight: FSRS has a Difficulty parameter that is a property of the card (not the learner), so Claude can predict it at extraction time — closing the loop between extraction and scheduling. Also enables per-concept `desired_retention` based on graph position, solves ease hell via mean reversion, and gives cooperative game mechanics (guardians, repair missions) a principled scheduling foundation.
- `docs/FUTURE_DIRECTIONS.md` — Research on AI audio/video tools for narration-synced knowledge graph animation. Recommendation: ElevenLabs TTS (character-level timestamps in a single API call), real-time Flutter playback with glow sync as Phase 1, screen-record export as Phase 2, podcast generation as Phase 3, Remotion/Motion Canvas for polished video export as Phase 4-5.
- `docs/design/retire-quiz-cards/DESIGN.md` — Quiz cards retired. Schedules move to concepts (`ConceptSchedule`, Drift `concept_schedules`), unlocking by meeting (`concept_meetings`), challenges and predicted difficulty retired. Ships back to back with conversations-in-walks phase A.
- `docs/design/conversations-in-walks/DESIGN.md` — Reviews are conversations the tutor opens at a point in a walk (a story beat now; a margin in xflow later). The first reply is evidence, graded blind against a rubric written with the opening. Phase A (story beats) merged in #216.
- `docs/P2P_SYNC_ARCHITECTURE.md` — Phase 7: optional peer-to-peer sync for data sovereignty. Adds LAN/Bluetooth transport alongside Firestore, changes tombstone lifecycle from hub-mediated purge to time-based retention, self-hosted relay option for on-prem deployments. Pending data sovereignty review.

## Open Issues

All tracked in GitHub. Key groupings:

**Architecture:** #39 (concept embeddings), #40 (local-first Drift/SQLite), #41 (CRDT sync)
**Graph:** #51 (incremental ingestion), #55 (isolate layout)
**Features:** #48 (mobile + haptics), #49 (teach mode)
**Learning science:** #74 (video sync), #75 (cross-source linking), #76 (elaborative interrogation), #77 (dual coding), #78 (interleaving)

## Implementation Roadmap

Current state: Quiz cards retired (#215); reviews happen as story openings in narration (phase A, #216). Grades are recorded but don't drive scheduling until switched on. Next: margin reviews in xflow (phase B) and retiring Outline.

### Completed
- ✓ Phase 4a — guardian system, team goals, glory board (#42)
- ✓ Quick wins #33-#35 — `fast_immutable_collections`, cached clusters, `graphs` package (#43)
- ✓ Phase 4b — relay challenges, entropy storms (#44)
- ✓ Tech debt sweep — #13, #27, #31, #6 model methods (#45, #46), #47 clockProvider for all DateTime.now() calls (#79)
- ✓ Collection-scoped quiz sessions — `DocumentMetadata` collection fields, scheduler filter, quiz screen dropdown (quiz screen retired with cards in #215)
- ✓ Extraction knowledge graph skill — `.claude/skills/extracting-knowledge-graph/` encodes the full extraction workflow (prompts, tool schemas, relationship taxonomy, scheduling constraints) as a portable agent skill with progressive disclosure
- ✓ Outline wiki updated — `kb.xdeca.com` (was `wiki.xdeca.com`), `.env` updated with new URL and API key. `OutlineClient` still read-only; collection/document creation done via direct API calls
- ✓ Agent Skills course ingested — 11-video Anthropic course on agent skills ingested into Outline collection "Agent Skills with Anthropic". Catalyst for extraction skill and FSRS migration insight
- ✓ FSRS Phase 1 — `fsrs` package added, `difficulty` field on `QuizItem`, FSRS engine alongside SM-2
- ✓ FSRS Phase 2 — Dual-mode scheduling (SM-2 or FSRS based on card state), 4-button FSRS rating UI, `desiredRetentionProvider` for per-concept retention (#59)
- ✓ FSRS Phase 3 — Full SM-2 removal: `fromJson` auto-migrates legacy cards, deleted `sm2.dart`/`review_rating.dart`/`quality_rating_bar.dart`, mastery/freshness use FSRS retrievability, 1.5x interval hack replaced with `desired_retention`, shared `testQuizItem()` helper across 18 test files (`QuizItem` retired in #215)
- ✓ Full-screen static knowledge graph with collection filtering (#58)
- ✓ Incremental graph layout — preserve settled node positions across rebuilds, temperature scaling (#60)
- ✓ Pinned animate-in — existing nodes are immovable anchors, new nodes settle via force simulation. Ingest screen uses animated `ForceDirectedGraphWidget`
- ✓ Renamed "mind map" → "knowledge graph" across codebase and docs (#60)
- ✓ Velocity-based physics — d3-force style velocity integration with momentum and coasting (#63)
- ✓ Viscous edge damping — springs-in-water feel, prevents oscillation without slowing global motion (#67)
- ✓ Circle initial placement + pre-settle — nodes start on a circle, 60-step simulation before first paint (#68)
- ✓ Ingest graph session filtering — live graph shows only concepts from current ingestion session (#69)
- ✓ Centering gravity + dashboard layout sizing + relationship tap — gravity prevents edge drift, LayoutBuilder for responsive sizing, shared EdgePanel, edge tap on animated graph (#70)
- ✓ Typed relationships — `RelationshipType` enum (prerequisite, generalization, composition, enables, analogy, contrast, relatedTo) with type-based graph visualization (color-coded edges, dashed lines, arrowheads) and `tryParse`/`inferFromLabel` backward compat (#80)
- ✓ Wiki group membership provider — shared `wikiGroupMembershipProvider` ensures `joinWikiGroup` before team Firestore listeners start, preventing permission-denied errors. `socialRepositoryProvider` extracted to own file. Missing Firestore rules added for relays/storms. `joinWikiGroup` uses `SetOptions(merge: true)` to preserve `joinedAt` (#81)
- ✓ Tech debt sweep PR 1 — #8 closed (already fixed), #12 `ensureSignedInProvider`, #23 `googleSignInProvider`, #24 Firebase config assertion, #30 `toContentSnapshot()`, #17 test hygiene (#82)
- ✓ Tech debt sweep PR 2 — #29 `StreamNotifier` migration (challenge + nudge), #9 ingest helper extraction, #16 auth_provider tests (#83)
- ✓ **#61** — Preserve team node positions across graph rebuilds (#85)
- ✓ Tech debt sweep PR 3 — #18 closed (all deps active), #14 GraphMigrator doc, #15 non-destructive Firestore save, #25 DateTime timestamps across 12 models, #28 friend discovery opt-in
- ✓ **FSRS Phase 4** — Extraction-informed scheduling (#95): 4a `predictedDifficulty` (write-once) + `reviewCount` on `QuizItem`; 4b `evaluatePredictions()` pure function with MAE + per-band accuracy, dashboard prediction card; 4c calibration feedback loop — extraction prompt receives past prediction accuracy; 4d auto sub-concept splitting for `predictedDifficulty > 8` (capped at 3/doc, non-fatal, deduped by parent concept, composition relationships, UUID IDs). Predicted difficulty and auto-splitting retired with cards in #215
- ✓ **Curiosity Engine Phase 1** — Gap analysis + prescriptive recommendations (#99): `GapAnalyzer` (4 gap types), `RecommendationService` (Claude-scored gap-filling), `RecommendationEvaluation` (predicted vs actual edges), `KnowledgeGap`/`Recommendation` models, `RecommendationsScreen`, dashboard curiosity card. Parallelized gap evaluation via `Future.wait`. Null-byte delimited edge keys in evaluation to avoid name collisions.
- ✓ **Curiosity Engine Phase 2** — One-tap ingest + post-ingest evaluation (#100, #101): `ingestRecommendation()` on `RecommendationNotifier` (fetch→extract→merge→evaluate), `RecommendationIngestStatus`/`RecommendationIngestResult` types, `ingestResults` map on state, `_IngestAction` switch widget (idle/loading/completed/error), `_EvaluationBadge` with color-coded accuracy. `fromJson`/`toJson` on `RecommendationEvaluationResult`. Double-tap guard, `clockProvider` consistency, specific `OutlineApiException`/`ExtractionException` handling.
- ✓ **Glow Integration** — See new nodes connect in the graph (#103): `ingestedConceptIds` on `RecommendationIngestResult`, `glowNodeIdsProvider` bridges recommendations→dashboard, `GraphPainter` cyan radial halo (3x radius) + bright ring + blurred edge underlay, 4s `AnimationController` fade on `ForceDirectedGraphWidget` with `onGlowComplete` callback, "View in Graph" button on completed recommendation cards navigates to Dashboard tab with glow.
- ✓ **Local-first migration (#40)** — Drift/SQLite schema (#111), `DriftGraphRepository` (#112), `DualWriteGraphRepository` (#113), test migration (#115), dead code removal (#116), UX polish (#117)
- ✓ **CRDT sync Phases 1–5 (#41)** — HLC service + node ID (#119), schema v2 with `is_deleted` tombstone + HLC stamping (#121), upsert + orphan tombstoning (#122–#123), changeset generation + LWW merge (#124–#125), `FirestoreSyncTransport` + `CrdtSyncNotifier` with periodic background sync (#126). Lifecycle wired in `NavigationShell`: immediate sync on init, periodic every 5 min, sync on app resume/pause via `WidgetsBindingObserver`
- ✓ **Narration infrastructure (#74)** — Narration models + marker parsing engine (#108), ElevenLabs TTS client + narration script service (#109)
- ✓ **Retire quiz cards** (#215) — `ConceptSchedule` (Drift `concept_schedules`), unlock by meeting (`concept_meetings`), Drift v6, old cards archived to JSON; challenges and predicted difficulty retired
- ✓ **Conversations in walks, phase A** (#216) — story openings, blind assessor with per-opening rubrics, parroting check, `EvidenceEvent` storage, per-kind scheduling switch

### Curiosity Engine — Next Phases
1. **Evaluation feedback loop** — Feed post-ingest evaluation accuracy back into future recommendation prompts (follows FSRS Phase 4c calibration pattern). Persist evaluation results.
2. **Autonomous gap monitoring** — Watch `gapAnalysisProvider` for new/worsening gaps and surface proactive notifications. The system notices gaps without being asked.
3. **Beyond-wiki search** — When Outline wiki doesn't have content that bridges a gap, search the broader internet. Recommend external resources (papers, tutorials, courses) with the same scoring pipeline.
4. **Autonomous ingestion** — With user consent, the system finds, fetches, and ingests gap-filling content automatically. The curiosity engine becomes self-feeding.

### Architecture — Next up
1. **#41 Phase 6** — Firestore optional: personal features work offline with Drift, auth gate becomes optional, sign-in unlocks sync + social
2. **#39** — Concept embeddings (#38 done; embedding similarity could predict confusion-based difficulty for FSRS, and improve gap detection by identifying semantically near-miss clusters)

### Learning Science Features (Issues #74–#78)
8. **#74** — Audio/video-synchronized knowledge graph highlighting — nodes light up in sync with narration, connected nodes glow with relationship explanations. Based on Mayer's signaling principle (g=0.38–0.53) and temporal contiguity (d=1.22). Implementation: ElevenLabs TTS with character-level timestamps → concept-to-timerange mapping → `activeConceptsProvider` → existing `glowNodeIdsProvider`. See `docs/FUTURE_DIRECTIONS.md` for full research on AI audio/video tools. Also investigate **Motion Canvas** (https://motioncanvas.io/) for standalone educational video export (3Blue1Brown-style programmatic animation in TypeScript)
9. **#75** — Cross-source semantic linking + expanded ingestion (podcasts, books) — embedding-based discovery of connections across sources, both at ingestion time and offline. Analogical encoding makes far transfer 3x more likely (Gentner et al., 2003). #38 done, depends on #39
10. **#76** — Elaborative interrogation (how/why deepening, d=0.56) + Ebbinghaus forgetting curve visualization — AI-guided Socratic follow-ups during review, plus visual sawtooth decay curves from FSRS retrievability
11. **#77** — Dual coding — combine verbal review openings with visual representations (diagrams, graph snippets, icons). Mayer's multimedia principle: d=1.35–1.67. Knowledge graph already provides spatial/visual encoding; extend to per-concept visuals
12. **#78** — Interleaving — mix topics within review sessions instead of blocking by collection. Rohrer et al. (2020) classroom RCT: d=0.83, n=787. Random interleaving is a strong baseline. Metacognitive illusion: users prefer blocking, so default to interleaved
