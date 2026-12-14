# Sync clocks: what a row's timestamp should mean

Design note for https://github.com/enspyrco/engram/issues/171 and https://github.com/enspyrco/engram/issues/173. Round 2, 2026-11-21, after a 4-of-4 RECAST (`TEMPER.md`). It must settle before the rubric backfill that `docs/crucible/dialogue-sessions/TEMPER.md` lists as a prerequisite for the assessor.

**Where this stands (updated 2026-12-14):**

- **Layer 1 shipped** in https://github.com/enspyrco/engram-history/pull/174 (merged 2026-11-21). `save(graph)` and `_tombstoneOrphans` are gone; every write names its rows. Sections 1 and 2 are the record of why.
- **Layer 2 is no longer the two-table split or a per-field clock.** On 2026-11-23 engram adopted codraw's merge units, from the shared package https://github.com/enspyrco/record_sync_journal, which has no clocks at all. Section 3 describes it. Reviews became write-once records (section 4).
- **Engram moves off Firestore**, following codraw: https://github.com/enspyrco/engram/issues/181. Each device keeps its own journal in place of the shared `sync_log_v2`.
- **Log cleanup and tombstone purge were removed** in https://github.com/enspyrco/engram-history/pull/179: nothing is deleted from the log, and `purgeTombstones` is deleted.

## 1. The producer: where a row gets its timestamp

Sync is last-writer-wins per row. Each row carries one clock string (`hlc`), and when two devices disagree about a row, the one with the later clock wins and replaces the whole row. For that to be correct, a row's clock has to mean **"when this row last changed."**

It doesn't. `DriftGraphRepository.save(graph)` (`lib/src/storage/drift/drift_graph_repository.dart:109`) takes one fresh clock reading and writes it onto **every row in the graph**, changed or not:

```dart
final hlc = _stampHlc();
batch.insertAll(_db.driftQuizItems,
    graph.quizItems.map((q) => q.toCompanion(hlc: hlc)).toList(), ...);
```

So the clock on a row actually means **"when this device last saved anything."** Per-row last-writer-wins becomes per-save last-writer-wins over the whole graph: the device that saved most recently wins every row it holds, including rows it never touched.

The same method also decides deletion from the snapshot's shape: `_tombstoneOrphans` marks every active row missing from the graph it was handed as deleted, with the same fresh clock.

Full-graph `save` runs on every ingest and on several smaller edits:

| Caller | File |
|---|---|
| `ingestExtraction` | `lib/src/providers/knowledge_graph_provider.dart` |
| `splitConcept`, `backfillCollectionInfo`, `upsertTopic` (and topic delete) | same |
| topic auto-migration in `build()` | same |
| `startIngestion`, `startTopicIngestion` (collection backfill) | `lib/src/providers/ingest_provider.dart` |
| Firestore seed | `lib/src/providers/graph_store_provider.dart` |

Reviews are the exception: `updateQuizItem` stamps only the one row (`drift_graph_repository.dart:327`). That makes reviews the main victims, because they are the small precise writes that a broad save then overwrites.

### Shown, not argued

Regression test "an unrelated save on one device keeps a review made on the other" in `test/storage/drift/changeset_test.dart` (two in-memory databases, changesets sent through JSON as `FirestoreSyncTransport` does):

1. A and B start in sync.
2. B reviews card `q1` (stability 12.5 → 40.0).
3. A, before syncing, renames a topic and saves. `q1` is untouched on A.
4. Sync both ways.

Result on unchanged code: `q1` on both devices has stability **12.5**. B's review is gone everywhere. **Control:** the same test with step 3's save skipped, and every assertion still running, passes, so the save is the cause. (The first temper bundled the control variant by mistake; see `TEMPER.md`.)

Today this is an ordinary two-device day: study on the phone on the train, then ingest a document on the laptop before the five-minute sync fires.

### The original design said otherwise

`docs/CRDT_SYNC_ARCHITECTURE.md:51` specifies quiz items as *"Union for creation, last-write-wins for scheduling fields … uses the most recent review timestamp."* That separates the two concerns. The implementation collapsed them into one row clock, and then let any save advance that clock. Issue 171 is the second half of that drift; this section is the first half.

## 2. Layer 1: writes that say what they change (no schema change, no wire change)

Round 1 proposed keeping `save(graph)` and skipping rows equal to the stored ones. All four reviewers rejected it, and they were right: a comparison can't tell "the caller changed this" from "the caller's copy is older than the database". If a sync merges B's review after A took its snapshot, A's stale fields differ from storage, look like a change, get a fresh clock, and erase the review anyway. The caller is the only one who knows what it changed, so the caller says.

**Delete the snapshot write.** `GraphRepository.save(KnowledgeGraph)` is replaced by mutations that each name their rows:

| Caller | Mutation |
|---|---|
| `ingestExtraction` | `applyExtraction(document, upserted concepts/relationships/quiz items, removed ids)` |
| `upsertTopic`, topic delete, topic auto-migration | `upsertTopics(topics)`, `removeTopic(id)` |
| `splitConcept` | already additive: `saveSplitData` |
| `backfillCollectionInfo`, collection backfill in ingest | `updateDocumentMetadata(documents)` |
| Firestore seed into an empty database | `seedEmpty(graph)`, which refuses a non-empty database |

Each mutation runs in one transaction with one clock reading, applied only to the rows it names. Nothing reads meaning from what's missing:

- **Deletion is explicit.** `withNewExtraction` (`lib/src/models/knowledge_graph.dart:91`) already decides which concepts, relationships and cards a re-extraction drops for a document; today it filters them out silently. It will also return their ids, and `applyExtraction` tombstones exactly those. That comparison is old graph vs new graph inside one pure function, not snapshot vs database, so it can only drop rows the caller knew about. `_tombstoneOrphans` is deleted.
- **Staggered ingest persists the extraction, not the last animation frame.** The animation stays in provider state only; the write is `applyExtraction` with the extraction result.
- **Merged rows survive.** Because no write carries rows it didn't change, a peer row merged mid-ingest is neither overwritten nor tombstoned.

**Tests in the same PR, each failing first on unchanged code:**

1. The section 1 regression test.
2. Absence-deletion interleaving: A takes a snapshot, B's new card merges into A, then A commits an unrelated mutation built from the snapshot. B's card stays active on both devices. This is a real path today through the fire-and-forget `upsertTopic` and `backfillCollectionInfo` saves, not only the staggered ingest. **Reproduced on `main`** (2026-11-21): the same scenario written against `save()` leaves A with `['c1']`, B's ingested `c9` tombstoned.
3. Re-extraction of a document removes exactly the cards it replaced and leaves cards from other documents alone.

## 3. Layer 2: merge units from `record_sync_journal` (decided 2026-11-23)

A quiz item is written by two kinds of activity that don't know about each other: extraction and editing write its content, and reviewing writes its schedule. With one row and one clock, a review on one device overwrites a rubric backfill on another, even though the two writes touch different fields. That's issue 171. Issue 177 is the same shape on topics and document rows.

**What replaced the earlier plan.** This section used to propose splitting quiz items into a content table and a schedule table, and section 5a then asked whether every table needed a clock per field. Both answers kept a clock deciding which write wins. The decision on https://github.com/enspyrco/engram/issues/177#issuecomment-7089758665 skipped a fresh temper and adopted the model codraw had already built and tempered. The shared code is https://github.com/enspyrco/record_sync_journal (its own repository, consumed as a git dependency pinned to a ref, not a `path:`). The record types below were agreed with codraw on https://github.com/enspyrco/engram/issues/177#issuecomment-7090483039.

**The model, in plain terms:**

- **A unit** is a named group of a record's fields that is always written whole. Every record also has a `_tomb` unit for deletion.
- **A write names the writes it replaces.** Each unit write lists the live writes its author had seen (`kills`). A unit's value is every write nobody has replaced. There is no clock, and nothing picks a winner: when two devices write the same unit without seeing each other, both values are shown (`contested`) until a write that names them both settles it.
- **Each device keeps its own journal.** A local write *is* the log entry, in place of a shared log every device appends to (https://github.com/enspyrco/engram/issues/181).

This makes issue 171 impossible rather than unlikely. A review and a content edit are writes to different units, so neither can replace the other.

**Engram's units:**

| Record | Units |
|---|---|
| concept | body (name, description, sourceDocumentId, tags, parentConceptId) · embedding · `_tomb` |
| relationship | body (from, to, label, description, type) · `_tomb` |
| quizItem | content (conceptId, question, answer, rubric) · predicted (predictedDifficulty, written once at first extraction) · `_tomb`. There is no schedule unit: the schedule is computed from reviews (section 4) |
| review | event (quizItemId, rating, reviewedAt, desiredRetention) · `_tomb` |
| document | ingest (title, updatedAt, ingestedAt, ingestedText) · collection (collectionId, collectionName) · `_tomb` |
| topic | created · name · description · ingested (lastIngestedAt) · `_tomb` |
| topicDocument | `_tomb` only |

**Still open** (from the agreement comment):

- **Contention on re-extraction.** concept.body and quizItem.content will show two values when two devices re-extract the same document offline. Should re-extraction be one device's job?
- **Fractional numbers on the wire.** The package's canonical JSON has no doubles, so `desiredRetention` and `predictedDifficulty` must travel as fixed-point integers.
- **`predicted` written once per device.** If two devices both do a card's first extraction offline, the unit holds two values. No person edits it, so engram's scheduler picks one deterministically when it reads. The package itself never picks.
- **Identity families** for composite ids (topicDocument) and external ids (the Outline document id).

## 4. Reviews as records (adopted for layer 2)

Scheduling state is really a summary of the reviews that happened. So each review is its own record, written once under a fresh id and never changed. A card's FSRS schedule is computed by replaying its reviews in `reviewedAt` order. Two offline reviews of the same card are two records, and **both count**; neither can overwrite the other.

This was deferred in round 2 as a fix for a rarer harm (two devices reviewing the same card). It was adopted on 2026-11-23 because it also removes the quiz item's schedule fields from anything a content write can touch.

`reviewedAt` is data that the replay sorts by. It is never a rule for deciding which write wins.

## 5. Order of work

1. ~~**Layer 1**~~: shipped in https://github.com/enspyrco/engram-history/pull/174 (closes https://github.com/enspyrco/engram/issues/173).
2. **`record_sync_journal`** is built in its own repository, from codraw's B2 design (step 1a). Engram declares its record types against it early, but doesn't build on any stamp comparison.
3. **Engram onto the journal**: units for every record type, reviews as records, and storage behind the package's `JournalStore`, written over Drift.
4. **Off Firestore** (https://github.com/enspyrco/engram/issues/181): the per-device journal replaces `sync_log_v2`, with whatever transport codraw settles on. The social and team features are shared between people rather than per-device, so they need a decision about where they live before this starts.
5. **Then the rubric backfill**, as quizItem content writes.

## 5a. What the code cage-match found (resolved by section 3)

PR https://github.com/enspyrco/engram-history/pull/174's review found one class of bug four times: a write carrying more than it changed. Each was fixed by making the write cover only the columns it changed. But a column-scoped write still advanced the row's single clock, so an unsynced edit to a *different* field of the same row on another device lost the whole row (issue 177). This section then asked whether every table needed a clock per field, or a table split per writer.

Merge units answer it without either. A write covers exactly one unit, and with no clock there is nothing for an unrelated write to advance.

## 6. Card identity across re-extraction (decided 2026-11-21: middle path)

Today quiz ids are not stable: the extraction prompt reuses concept ids but invents quiz ids, and `withNewExtraction` drops every card on a re-extracted document's concepts, so any edit to a wiki page resets the review history of every card from that page.

Decision: the extraction prompt receives the document's existing cards (as it already receives concept ids) and reuses a card's id when the new card tests the same fact, flagging whether the answer's meaning changed.

- **Reworded, same fact:** keep the schedule. Only the quizItem content unit changes.
- **Answer's meaning changed:** record a lapse, an FSRS "Again" at re-extraction time, which keeps difficulty, shrinks stability by FSRS's post-lapse rule, and brings the card due soon.
- **No match:** a new card with a fresh schedule; the unmatched old card is dropped.

Under layer 2, a reword is a content-unit write only. A changed answer is a content-unit write plus a synthetic "Again" review record. That record's id is derived from the card id and the new content's canonical bytes, so two devices making the same change produce one record and the replay counts one lapse. The open risk is whether Claude judges "same fact" reliably; text comparison can't, because Claude rephrases every time.
