# Engram's records on record_sync_journal: families, units, encodings, cutover

Design note for task 15: engram adopts [record_sync_journal](https://github.com/enspyrco/record_sync_journal) at `fddce20631dd484705abbc29b74dbd1296e88ed8`. It starts from the units table agreed with codraw in https://github.com/enspyrco/engram/issues/177#issuecomment-7090483039 and the package's `test/fixtures/engram.dart`, and checks both against engram's real models and Drift tables.

**Why this comes before code.** Once a build ships, its families and units are permanent. A newer build may *add* families and units. It may never change a shipped unit's fields, a field's encoding, its write-once bit, or a family's name, identity fields, key, `resolve`, or (see §2) whether it allows deterministic births. Every name and encoding below is a promise that every future build keeps.

## 1. What the journal is, in one paragraph

A record is a set of **units**. A unit is a group of fields that is always written whole. Each write is a canonical JSON object whose id is the SHA-256 of its bytes. A write names the earlier writes it replaces (`kills`). A unit's value is every write that nobody has replaced. One value means settled. Two or more means two devices wrote without seeing each other, and both values are shown. Nothing picks a winner by clock. The write carries the record's identity (`unit_write.dart:204`), so a receiving device can read back the app-level id, such as a concept's id string, from it.

## 2. Families

| Family | Identity fields | Key | Deterministic birth | Record type |
|---|---|---|---|---|
| `concept` | `nonce` = engram's concept id (extraction id, or UUID for split children) | hashed | **yes** | concept |
| `relationship` | `nonce` = relationship id | hashed | **yes** | relationship |
| `quizItem` | `nonce` = quiz item id | hashed | **yes** | quizItem |
| `review` | `nonce` = fresh UUID v4 per review | hashed | no | review |
| `syntheticReview` | `quizItemId`, `contentSha256` | hashed | yes | review |
| `document` | `outlineId` | the Outline id, parsed | **yes** | document |
| `topic` | `nonce` = topic id | hashed | **yes** | topic |
| `topicDocument` | `topicId`, `documentId` | length-prefixed pair | no | topicDocument |

**Change from the fixture: deterministic birth is on for every family the cutover writes (§6).** A deterministic birth has no salt and kills nothing, so two devices that write the same content produce the same bytes, which is one write (`unit_write.dart:156`). That is what lets every device migrate on its own with no coordination.

The flag can't be added later. A door refuses an unsalted write on a family that disallows it with `Refusal.salt` (`unit_write.dart:461`), which is not a newer-schema refusal. An older build would treat a newer build's unsalted birth as a dead frame, step its bookmark past it, and never read it again. The package's README now lists this bit as one that never changes (https://github.com/enspyrco/record_sync_journal/pull/14).

Cost: a deterministic birth's id can be computed from its content, so it is no evidence of having held it. That protection matters for codraw's untrusted writers. Engram's writers are one person's devices.

## 3. Units and their encodings

Every write carries every field of its unit, with null for absent. Times are integer milliseconds since the epoch, UTC. A double crosses as a fixed-point integer, because the wire carries no doubles. Enums cross as their name strings, which makes those names permanent: never rename an enum value that has shipped. A reader that meets an unknown name falls back rather than failing (`RelationshipType.tryParse` → `relatedTo`).

| Type | Unit | Fields → encoding | Write-once |
|---|---|---|---|
| concept | `body` | `name` str · `description` str · `sourceDocumentId` str · `tags` list of str, in model order · `parentConceptId` str/null | |
| relationship | `body` | `from` str · `to` str · `label` str · `description` str/null · `type` RelationshipType name (resolved, never null) | |
| quizItem | `content` | `conceptId` str · `question` str · `answer` str · `rubric` list of str/null | |
| quizItem | `predicted` | `predictedDifficulty` int ×100 (1.00–10.00 → 100–1000) | yes |
| quizItem | `scheduleBeforeReviews` | `difficulty` int ×10000 · `stability` int ×10000 · `fsrsState` int · `lapses` int · `reviewCount` int · `interval` int days · `lastReview` ms/null · `nextReview` ms | yes |
| review | `event` | `quizItemId` str · `rating` int 1–4 (FSRS Again..Easy) · `reviewedAt` ms · `desiredRetention` int ×10000 | yes |
| document | `ingest` | `title` str · `updatedAt` **str, Outline's text kept verbatim** · `ingestedAt` ms · `ingestedText` str/null | |
| document | `collection` | `collectionId` str/null · `collectionName` str/null | |
| topic | `created` | `createdAt` ms | yes |
| topic | `name` | `name` str | |
| topic | `description` | `description` str/null | |
| topic | `ingested` | `lastIngestedAt` ms/null | |
| topicDocument | (none) | membership is its `_tomb`: born by a restore, left by a delete | |

Changes from the issue-177 table and the fixture, with reasons:

1. **No `concept.embedding` unit yet.** Engram has no embedding: `Concept` has no field and the Drift column is always null. Shipping the unit now would fix a vector's encoding (dimension, model, scale) before anyone has made one. It's allowed to add it later, when #39 lands. Shipping it wrong can't be undone.
2. **New `quizItem.scheduleBeforeReviews`.** Engram has no review history today. The schedule is mutable columns on the card. The fold in §4 needs a starting point for every card that has already been reviewed. It's written once, at cutover, and only for cards with `reviewCount > 0`.
3. **`document.updatedAt` is a string.** The model keeps Outline's text as-is, and parsing it to milliseconds could change what is stored.
4. **`predicted` is written only when there is a prediction.** Writing null to a write-once unit would lock the card to "no prediction" forever.
5. **`topic.created` is write-once.** Nothing edits it.

## 4. The schedule is a fold over reviews

A card's FSRS state is never synced. Each device works it out from the card's records:

1. **Start.** If `scheduleBeforeReviews` has a value, start from it. If it has several (two devices cut over with different histories), take the one with the latest `lastReview`, then the higher `reviewCount`, then the smaller canonical bytes. Otherwise start from `initializeFsrsCard(predictedDifficulty)`.
2. **Predicted.** If `predicted` has several values, which happens when two devices did a first extraction offline, take the **largest** integer. This follows the convention in task 15. The issue-177 comment said "smaller canonical bytes"; the later rule wins.
3. **Replay** every live `review` and `syntheticReview` for the card with `reviewedAt` after the start's `lastReview`. Order by `reviewedAt`, then by write id. Each step is `reviewFsrs(rating, …, now: reviewedAt, desiredRetention)`.

This is deterministic because `reviewFsrs` runs with fuzzing off and no learning steps (`fsrs_engine.dart:78`). Two offline reviews of one card are two records, and both count.

The device that does the cutover must also switch to the fold. It must not keep its Drift doubles. Otherwise it would schedule from more precision than the ×10000 integers the other devices see.

## 5. Writing only what changed

Today `DriftGraphRepository.save(graph)` writes every row on each save, and it infers deletes from whichever rows are missing (`docs/crucible/sync-clocks/DESIGN.md` §1). Under the journal that would be a new write per unit per save. Each one would kill the live value it read, so a concurrent edit from another device would be dropped as if it had been seen. Two rules instead:

- **A unit is written only when its canonical fields differ from its current shown value.** `observedLive` is read when the operation starts (when extraction begins, or when the review card is shown), not when it is appended.
- **Deletes are explicit** and come from the operation that deletes. Nothing is inferred from a snapshot's shape.

## 6. Cutover: each device, once, on its own

On a device's first launch of the journal build:

1. Pull the old Firestore changesets one last time, so this device's rows are as up to date as the hub's.
2. For each Drift row, write a **deterministic birth** of each unit from §3. For a tombstoned row, also write a delete that saw those births. For a `topicDocument` row, write a restore, or a delete if tombstoned.
3. Record that the cutover is done. The old clock-based sync stops reading and writing.

Why this works without coordination:

- **Rows that every device agreed on** encode to the same bytes, so the second device's births come back `AlreadyHeld`. No duplicates, no contest.
- **A row edited on the journal after one device cut over:** a later device's identical birth is already held and already killed. The edit stands.
- **A row that really diverged** (a device that was offline when the old sync last ran) becomes two births that neither saw. Both are shown, which is the honest result. For a tombstoned row, a birth the delete didn't see makes a ghost instead of quietly bringing the record back.

This rests on one property, and it gets a golden-bytes test: **the cutover encoder is a pure function of the Drift row.** No device id, no clock reading, no local-only field, and lists in a stable order.

## 7. Store and transport (constraints from task 15, unchanged)

- The Drift `JournalStore` keys its log table by `seq`. The write id is a plain column with no unique constraint: one write can sit at two seqs after `relay`. The projection stays keyed by write id. Provenance is stored by name and read back with `Provenance.fromStoredName`.
- `transaction()` is the only lock. It isolates reads, never nests, and its body may run again.
- Bookmark rule: a newer-schema `NotAdmitted` holds the bookmark just before that entry. Any other `NotAdmitted` is a dead frame: step past it and report it.
- The transport must be replayable from the start, because mixed app versions rely on it. Which transport is task 31's question, not this note's.

## 8. Decided

- **A placeholder pick for contested content.** Task 17 settled that contested content shows both, but engram has no screen that does. Until it has one, a reader that finds several live values of `concept.body` or `quizItem.content` shows the one with the smallest canonical bytes and marks the record contested. The pick happens only at display time. It writes nothing and kills nothing, so every value stays in the journal for the show-both screen. Every device picks the same value.
- **Tombstones are re-published at cutover** as a birth plus a delete that saw it (§6 step 2). A device that missed the delete then shows a ghost instead of bringing the record back. The cost is accepted: deleted content, such as a deleted document's `ingestedText`, enters the journal.
- **The rating crosses as an int 1–4** (Again..Easy), matching the FSRS spec and the fixture. It's permanent once shipped.

## 9. Known risks, for the temper

- **The fold's cut-off trusts clocks (§4 step 3).** A review at or before the chosen start's `lastReview` is dropped as already counted. That's right when the start really did count it. It's wrong when the review came from a device whose clock was behind, which would make it look older than a baseline that never saw it. Bounding this needs either a list, in `scheduleBeforeReviews`, of the reviews it already counts, or an argument that the case can't happen.
- **Fixed-point rounding has to agree everywhere (§3, §6).** A double becomes an integer by `(x * scale).round()`, which rounds to nearest with ties away from zero. If web and the VM disagree on one value, rows that converged look contested on every device. I haven't checked that `double.round()` behaves the same on dart2js and the VM for every value. The golden-bytes test runs on both platforms.
- **A device still on the old build after others cut over.** Its edits go to the old Firestore changesets, which nothing reads any more, so they stay invisible until it upgrades. At upgrade, §6 step 1 pulls the old changesets and step 2 publishes its rows. Its offline edits then arrive as births that the journal's edits didn't see, and they show as contested. Nothing is lost, but the old build gets no warning that its edits have stopped syncing.
