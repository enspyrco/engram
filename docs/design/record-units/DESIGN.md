# Engram's records on record_sync_journal: families, units, encodings, cutover

Design note for task 15: engram adopts [record_sync_journal](https://github.com/enspyrco/record_sync_journal) at `fddce20631dd484705abbc29b74dbd1296e88ed8`. It starts from the units table agreed with codraw in https://github.com/enspyrco/engram/issues/177#issuecomment-7090483039 and the package's `test/fixtures/engram.dart`, and checks both against engram's real models and Drift tables.

**Round 2.** This version folds the ten flaws from round 1 (`TEMPER.md`, run dt-1795930183, 4/4 RECAST). §10 maps each flaw to where it went.

**Why this comes before code.** Once a build ships, its families and units are permanent. A newer build may *add* families and units. It may never change a shipped unit's fields, a field's encoding, its write-once bit, or a family's name, identity fields, key, `resolve`, or (see §2) whether it allows deterministic births. Every name and encoding below is a promise that every future build keeps. The fold in §4 is *not* in that list: its output never enters the journal, so a later build may change it (§4.5).

## 1. What the journal is, in one paragraph

A record is a set of **units**. A unit is a group of fields that is always written whole. Each write is a canonical JSON object whose id is the SHA-256 of its bytes. A write names the earlier writes it replaces (`kills`). A unit's live writes are those nobody has replaced, and its shown value is the set of *distinct* field values among them (`README`, "A unit's value"). One distinct value means settled, even if two writes carry it. Two or more means two devices wrote different things without seeing each other, and both are shown. Nothing picks a winner by clock. A delete carries `saw`, and a deleted record is hidden only when the live deletes saw every live content write and no live restore disagrees. Otherwise it is a ghost (`view.dart`, `RecordView.of`). The write carries the record's identity (`unit_write.dart:204`), so a receiving device can read the app-level id back from it.

## 2. Families

| Family | Identity fields | Key | Deterministic birth allowed | Record type |
|---|---|---|---|---|
| `concept` | `nonce` = engram's concept id (extraction id, or UUID for split children) | hashed | yes | concept |
| `relationship` | `nonce` = relationship id | hashed | yes | relationship |
| `quizItem` | `nonce` = quiz item id | hashed | yes | quizItem |
| `review` | `nonce` = fresh UUID v4 per review | hashed | no | review |
| `syntheticReview` | `quizItemId`, `replaces`, `answerSha256` (§3.3) | hashed | **no** | review |
| `document` | `outlineId` | the Outline id, parsed | yes | document |
| `topic` | `nonce` = topic id | hashed | yes | topic |
| `topicDocument` | `topicId`, `documentId` | length-prefixed pair | yes | topicDocument |

**The flag permits; only the cutover uses it.** A deterministic birth has no salt and kills nothing, so two devices that write the same content produce the same bytes, which is one write (`unit_write.dart:156`). That is what lets every device migrate on its own (§6). After a device's cutover, **every birth it writes is salted.** This is a rule of engram's encoder, not of the family. Without it, a record whose id repeats breaks. Concept ids are kebab-case names that extraction is told to reuse (`extraction_service.dart:20`). A deterministic re-birth of a deleted concept would equal the original birth's bytes, come back `AlreadyHeld`, and leave the concept deleted with no error. §5.3 says what re-creating a record writes instead.

**The flag can't be added later.** A door refuses an unsalted write on a family that disallows it with `Refusal.salt` (`unit_write.dart:461`), which is not a newer-schema refusal. An older build would treat a newer build's unsalted birth as a dead frame, step its bookmark past it, and never read it again. The package's README lists this bit as one that never changes (https://github.com/enspyrco/record_sync_journal/pull/14). It is on for exactly the families the cutover writes, and off for `syntheticReview`, which the cutover never writes and which no longer needs it (§3.3).

**Cost.** A deterministic birth's id can be computed from its content, so it is no evidence of having held it. That protection matters for codraw's untrusted writers. Engram's writers are one person's devices.

## 3. Units and their encodings

Every write carries every field of its unit, with null for absent. Times are integer milliseconds since the epoch, UTC. Enums cross as their name strings, which makes those names permanent: never rename an enum value that has shipped.

| Type | Unit | Fields → encoding | Write-once |
|---|---|---|---|
| concept | `body` | `name` str · `description` str · `sourceDocumentId` str · `tags` list of str, in model order · `parentConceptId` str/null | |
| relationship | `body` | `from` str · `to` str · `label` str · `description` str/null · `type` str, a RelationshipType name (§3.4) | |
| quizItem | `content` | `conceptId` str · `question` str · `answer` str · `rubric` list of str/null | |
| quizItem | `predicted` | `predictedDifficulty` int ×100, clamped to 100–1000 | yes |
| quizItem | `scheduleBeforeReviews` | `difficulty` int ×10000 · `stability` int ×10000 · `fsrsState` int · `lapses` int · `reviewCount` int · `interval` int days · `lastReview` ms · `nextReview` ms | **no** |
| review | `event` | `quizItemId` str · `rating` int 1–4 (FSRS Again..Easy) · `reviewedAt` ms · `desiredRetention` int ×10000 | yes |
| document | `ingest` | `title` str · `updatedAt` **str, Outline's text kept verbatim** · `ingestedAt` ms · `ingestedText` str/null | |
| document | `collection` | `collectionId` str/null · `collectionName` str/null | |
| topic | `created` | `createdAt` ms | yes |
| topic | `name` | `name` str | |
| topic | `description` | `description` str/null | |
| topic | `ingested` | `lastIngestedAt` ms/null | |
| topicDocument | `member` | `member` bool, always `true` | yes |

### 3.1 Changes from the issue-177 table and the fixture

1. **No `concept.embedding` unit yet.** Engram has no embedding: `Concept` has no field and the Drift column is always null. Shipping the unit now would fix a vector's encoding (dimension, model, scale) before anyone has made one. It can be added when #39 lands. Shipping it wrong can't be undone.
2. **New `quizItem.scheduleBeforeReviews`**, the fold's starting point for a card reviewed under the old build. Written only by the cutover, only for cards with `reviewCount > 0`. It is **not write-once**. A write-once unit's contest can never be settled, because `Refusal.writeOnce` refuses any write that names its values in `kills`. A later build must be able to settle two devices' baselines. Nothing outside the cutover writes it, because §5 has no path that does. `lastReview` is not nullable here: a card with `reviewCount > 0` and a null `lastReview` gets the cutover's repair in §6.4.
3. **`document.updatedAt` is a string.** The model keeps Outline's text as-is, and parsing it to milliseconds could change what is stored.
4. **`predicted` is written only when there is a prediction.** Writing null to a write-once unit would lock the card to "no prediction" forever. It is clamped before encoding, so no out-of-range value can capture the card in §4.2.
5. **`topic.created` is write-once.** Nothing edits it.
6. **`topicDocument` gets a constant content unit, `member`.** It used to be tomb-only. A tomb can't be a deterministic birth (`UnitWriteDraft.deterministicBirth` throws, and an unsalted tomb is `Refusal.salt`), so two devices' cutovers wrote two salted restores, and a late device's restore was one that an earlier delete never saw. With `member`, membership is born like any content row, and leaving is a delete that saw it (§6.3). No package change is needed.

### 3.2 Fixed-point encoding

A double crosses as an integer, because the wire carries no doubles. The encoder is, exactly:

```
encode(x, scale) = (x * scale).round()
```

Here `x` is a finite double, `scale` is 100 or 10000 as the table says, `*` is one IEEE-754 binary64 multiply, and `round()` is Dart's `double.round()`, which rounds to nearest with ties away from zero. The encoder throws on a non-finite or negative `x`, and on a result outside `0..2^53 − 1`. Decoding is `n / scale`, one IEEE-754 divide.

The multiply is the same bits on every platform. Only `round()` could differ, so it gets golden vectors on the VM, dart2js and dart2wasm: the retentions 0.85, 0.9, 0.95 and 0.97 (`0.9 × 10000` is the classic near-tie), every default FSRS stability, the tie cases `12345.5` and `1234.5`, `0.00005 × 10000 = 0.5`, and each field's extremes. On 2026-11-29, `dart run` and dart2js under node agreed on all of these except the stability defaults, which weren't run (`1.23455 × 10000` → 12346, `0.12345 × 10000` → 1235, `2.5.round()` → 3, `(-2.5).round()` → −3). dart2wasm is not yet checked.

Integer arithmetic on the decimal text (Tesla's proposal) is rejected. Drift stores doubles, not text, and `double.toString` differs between platforms: `1.0.toString()` is `"1.0"` on the VM and `"1"` under dart2js (checked 2026-11-29).

### 3.3 `syntheticReview`: one event per answer change

When re-extraction changes a card's answer, the card lapses (task 10, https://github.com/enspyrco/engram/issues/175). That lapse is a synthetic Again. Its identity is the **transition**, not the resulting content:

- `quizItemId`: the card.
- `replaces`: the sorted hex ids of the `content` writes that the new `content` write kills, joined with `,`. These are the writes the author saw.
- `answerSha256`: SHA-256 of the new `answer` string.

Two devices that re-extract the same document offline both saw the same `content` write and both produce the same new answer, so they derive one identity, which is one record. An A→B→A→B cycle is four transitions, because each one replaces a different write, so the second A→B is a new record, not `AlreadyHeld`.

The `event` payload is `rating = 1`, `reviewedAt` = the writing device's clock, and `desiredRetention` = that card's retention on that device. Two devices can therefore write two different payloads under one record. That's allowed. The fold takes one step per record (§4.3), so one transition is one lapse, whichever payload is used. Because the identity already names the cause, the family needs no deterministic birth: its writes are salted like any other.

### 3.4 Unknown names stay as they were

A reader that meets an enum name it doesn't know keeps the name rather than replacing it. `relationship.body.type` decodes to a sealed value, either a known `RelationshipType` or `UnknownRelationshipType(name)`. The graph draws an unknown type as `relatedTo` does. When the relationship is re-encoded, for instance because its label is edited, the unknown name goes back on the wire verbatim. A newer build's type can't silently become `relatedTo`, because nothing ever turns the unknown name into `relatedTo`. The same rule covers every enum that crosses the wire.

## 4. The schedule is a fold over review records

A card's FSRS state is never synced. Each device works it out from the card's records.

### 4.1 Start

- **`scheduleBeforeReviews` has one shown value:** start from it.
- **It has several** (two devices reviewed the card offline under the old build and cut over with different histories): take the one with the higher `reviewCount`, then the smaller canonical bytes, and mark the card's schedule contested. No clock field is in the comparison. Reviews held only by the baseline that wasn't picked are lost; §9.1 records this tradeoff.
- **It has none:** the card is a **new card**. A new card has no due time. The scheduler treats it as due and orders new cards after overdue reviews, by quiz item id. This replaces `initializeFsrsCard`'s `now`, which would give every device and every read a different `nextReview`. The card's start state is `initializeFsrsCard`'s difficulty, stability and `learning` state, with no `nextReview` and no `lastReview`. The scheduler's card state is a sealed type, either `NewCard` or `ScheduledCard(nextReview, lastReview)`, so a new card with a due time can't be built.

### 4.2 Predicted

If `predicted` has several values (two devices did a first extraction offline), take the **largest** integer. This follows the convention in task 15. The issue-177 comment said "smaller canonical bytes"; the later rule wins. `predicted` stays write-once, so this contest is permanent and the largest value is permanent. That's acceptable because the values are clamped (§3.1 point 4) and only seed difficulty before the first review.

### 4.3 Replay

Replay **every** live `review` and `syntheticReview` record for the card. There is no cut-off. A record whose `event` has several live values contributes one step, using the value with the smallest canonical bytes. Order the steps by `reviewedAt`, then by record id. Each step is `reviewFsrs(rating, …, lastReview: previous step's reviewedAt, or the baseline's lastReview, or this step's reviewedAt for a new card's first review, now: reviewedAt, desiredRetention)`. That matches today's `lastReview ?? now` (`quiz_session_provider.dart:112`).

### 4.4 Why nothing is counted twice or dropped

No baseline contains a journaled review. That is an ordering fact, not a clock comparison. A baseline is written only by the cutover, from Drift rows frozen before the device's first journal pull (§6.1). From then on, that device's reviews only become `review` records, and nothing a journal build does reaches the old Firestore changesets (§6.5). So every live review record is one the baseline never saw, and replaying all of them counts each exactly once. A skewed clock now only reorders two reviews. It can't drop one.

### 4.5 Determinism, and what may change later

`reviewFsrs` runs with fuzzing off and no learning steps (`fsrs_engine.dart:78`). Pin `package:fsrs` to an exact version. Add one cross-compiler vector: the same integer start, rating and `reviewedAt` must give the same `nextReview` ms and `intervalDays` on the VM, dart2js and dart2wasm. `package:fsrs` uses `pow` and `exp`, which can differ by one ulp between platforms. The fold's output never enters the journal, so such a split creates no contested write. At worst, two devices disagree about which day a card is due when `inDays` sits on a boundary.

The fold rule is **not** permanent the way an encoding is (contrary to round 1's Tesla). A later build may change it, for example to settle a contested baseline differently. Devices on different builds then show different schedules for the same log until both upgrade. Nothing is written, so nothing is contested or lost.

The device that does the cutover must also switch to the fold and drop its Drift doubles. Otherwise it would schedule from more precision than the ×10000 integers the other devices see.

## 5. Writing only what changed

Today `DriftGraphRepository.save(graph)` writes every row on each save, and it infers deletes from whichever rows are missing (`docs/crucible/sync-clocks/DESIGN.md` §1). Under the journal that would be a new write per unit per save. Each one would kill the live value it read, so a concurrent edit from another device would be dropped as if it had been seen. Instead:

1. **A unit is written only when its canonical fields differ from every value it currently shows.** `observedLive` is read when the operation starts (when extraction begins, or when the review card is shown), not when it is appended.
2. **Deletes are explicit** and come from the operation that deletes. Nothing is inferred from a snapshot's shape.
3. **Re-creating a record that exists but is deleted** (a re-ingested concept whose id extraction reused) writes a salted **restore** that kills `_tomb`'s live set, and then applies rule 1 to each unit. A delete doesn't kill content, so if the content is identical, the restore is the only write, and the record is drawn again. A salted birth without a restore would be a content write that no delete saw, which gives a ghost. A deterministic birth would come back `AlreadyHeld`, which leaves the record hidden. Both get a test: delete, re-create with identical content and with changed content, and the record is drawn with the expected value.
4. **A birth of an unknown id** after cutover is salted (§2).

## 6. Cutover: each device, once, on its own

The cutover runs on a device's first launch of the journal build. Reviewing and editing are blocked until it finishes. It is a sequence of durable phases, recorded in a local `cutover` table, so a crash resumes the same phase from the same data instead of re-reading Drift.

### 6.1 Freeze (phase 1)

1. Copy the Drift rows to a snapshot, `S0`.
2. Pull the old Firestore changesets one last time, so this device's rows are as up to date as the hub's, giving `S1`.
3. For each row whose `S0` version carries a local, unpushed change that the pull replaced, keep both versions. The old LWW merge would otherwise have dropped this device's offline edit before it could become a birth. Which rows are unpushed comes from the old sync's own HLC node id and push watermark. **This must be checked against the CRDT sync code before the build.** If the old sync can't tell, the fallback is to keep `S0`'s version of every row that differs, accepting false contests on rows where this device was merely behind.
4. Store the frozen set (rows of `S1` plus the kept `S0` versions) and mark phase 1 done.

This device has not pulled from the journal at any point in phase 1.

### 6.2 Manifest (phase 2)

Encode the frozen set into writes, in order, and store their bytes as the manifest:

- For each content row: a **deterministic birth** of each unit from §3 that has a value. `scheduleBeforeReviews` only for `reviewCount > 0`, and `predicted` only when present.
- For a kept `S0` version: its births too. They differ from `S1`'s, so the unit is contested, and both are shown.
- For a tombstoned row: its births, then a **salted delete** whose `saw` is those births.

The salted deletes get their salt here, once, and it is stored with their bytes. Mark phase 2 done. The manifest is a pure function of the frozen set apart from those salts, and the births, which are what convergence needs, are pure.

### 6.3 Append and finish (phases 3 and 4)

Append every manifest write. An already-held write is success, so a resumed phase 3 simply appends the same bytes again. Then mark the cutover done, stop the old sync, and start the journal pull.

### 6.4 Rows the old model allows but §3 doesn't

A card with `reviewCount > 0` but a null `lastReview` (the old model allows it) gets `lastReview = nextReview − interval days`. A row whose required field is null and has no repair gets no birth. It is reported in the cutover log, not invented. Every repair is a pure function of the row and is part of the golden-bytes test.

### 6.5 Why this works without coordination

- **Rows that every device agreed on** encode to the same births, so a later device's births come back `AlreadyHeld`. No duplicates and no contest.
- **A row edited on the journal after one device cut over:** a later device's identical birth is already held and already killed. The edit stands.
- **A row that really diverged** (a device that was offline when the old sync last ran) becomes two births that neither saw. Both are shown.
- **A tombstoned row cut over on two devices:** one birth (deterministic), two salted deletes that both say deleted and both saw it. One distinct shown value, so the row is hidden and not contested.
- **A membership left on one device and still held on another:** both write the same `member` birth. The leave is a delete that saw it, so the record is hidden whichever device cuts over first.
- **Nothing a journal build does reaches the old changesets.** The old sync is stopped at phase 4 and never restarted. This is what §4.4 rests on. A device still on the old build writes only to the old changesets, and those reviews reach the journal only as part of its own baseline when it upgrades.
- **A reinstalled device** has an empty Drift and no `cutover` record. Its phase 1 pull rebuilds the rows from the old changesets, which no journal build has touched. So its births equal the originals and come back `AlreadyHeld`.

The births' purity gets a golden-bytes test: **the cutover encoder is a pure function of the frozen row.** No device id, no clock reading, no local-only field, and lists in a stable order. The test runs on the VM, dart2js and dart2wasm.

## 7. Store and transport (constraints from task 15, unchanged)

- The Drift `JournalStore` keys its log table by `seq`. The write id is a plain column with no unique constraint: one write can sit at two seqs after `relay`. The projection stays keyed by write id. Provenance is stored by name and read back with `Provenance.fromStoredName`.
- `transaction()` is the only lock. It isolates reads, never nests, and its body may run again.
- Bookmark rule: a newer-schema `NotAdmitted` holds the bookmark just before that entry. Any other `NotAdmitted` is a dead frame: step past it and report it.
- The transport must be replayable from the start, because mixed app versions rely on it. Which transport is task 31's question, not this note's.

## 8. Decided

- **A placeholder pick for contested content.** Task 17 settled that contested content shows both, but engram has no screen that does. Until it has one, a reader that finds several shown values of `concept.body` or `quizItem.content` shows the one with the smallest canonical bytes and marks the record contested. "Several shown values" is the package's `contestedUnits`: distinct field values, so two live writes with the same fields are not a contest. The pick happens only at display time. It writes nothing and kills nothing, so every value stays in the journal for the show-both screen, and every device picks the same one.
- **Tombstones are re-published at cutover** as a birth plus a delete that saw it (§6.2). A device that missed the delete then shows a ghost instead of bringing the record back. The cost is accepted: deleted content, such as a deleted document's `ingestedText`, enters the journal.
- **Deleted, ghost and contested tombs follow the package's `RecordView`.** A record is hidden only when the live deletes saw every live content write and no live restore disagrees. Otherwise it is a ghost, listing the unseen writes and whether the tomb is contested. Engram draws a ghost like a contested record until the show-both screen exists.
- **The rating crosses as an int 1–4** (Again..Easy), matching the FSRS spec and the fixture. It's permanent once shipped.

## 9. Tradeoffs and risks, for the temper

### 9.1 Reviews held only by a losing baseline are lost (owner: Nick, task 39, **not yet signed**)

Two devices that both reviewed a card offline under the old build, within one old-sync gap, hold two baselines. Each one may contain reviews the other lacks. §4.1 keeps one. The other's reviews can't be recovered, because the old build kept no review history, only the card's current state. This is the old whole-row LWW's loss, carried forward once and never again: every review after cutover is its own record. The cost is one card's schedule that is somewhat off, which FSRS corrects at the card's next reviews. The contested mark makes it visible.

### 9.2 Remaining risks

- **The old sync's notion of "unpushed" (§6.1 step 3)** is assumed, not checked. If it doesn't exist, the fallback creates false contests.
- **Fixed-point `round()` on dart2wasm** is unchecked (§3.2).
- **A device still on the old build after others cut over.** Its edits go to the old Firestore changesets, which no journal build reads, so they stay invisible until it upgrades. At upgrade, §6 publishes its rows, and its offline edits arrive as births the journal's edits didn't see, shown as contested. Nothing is lost, but the old build gets no warning that its edits have stopped syncing.

## 10. Round-1 flaws: where each went

| # | Flaw | Folded into |
|---|---|---|
| 1 | The cut-off drops real reviews | §4.3 (no cut-off), §4.4 (ordering invariant), §6.1 (freeze before first pull), §6.5 (old changesets untouched) |
| 2 | Baseline picked by clock, made permanent by write-once | §3.1 point 2 (not write-once), §4.1 (reviewCount, then bytes, contested mark), §9.1 (tradeoff, pending Nick) |
| 3 | Deterministic births break delete-then-re-create | §2 (cutover-only rule), §5.3 (re-create is a restore plus a diff), §5.4 |
| 4 | Salted tombs make the cutover impure | §3.1 point 6 (`topicDocument.member`), §6.5 (two deletes, one value), §8 (package's hide/ghost rule) |
| 5 | `syntheticReview` payload isn't a function of its identity | §3.3 (transition identity, salted), §4.3 (one step per record) |
| 6 | Fixed-point unspecified, and the fold runs on doubles | §3.2 (exact encoder, vectors, decimal text rejected with evidence), §4.5 (pinned fsrs, cross-compiler vector, fold not permanent) |
| 7 | Step 1 can overwrite offline edits, and a crash isn't covered | §6.1 (snapshot, keep both), §6.2–6.3 (durable phases and manifest) |
| 8 | `initializeFsrsCard` reads `now` | §4.1 (`NewCard` has no due time) |
| 9 | "Contested" is undefined for equal values | §1 and §8: already the package's rule (distinct values) |
| 10 | The `RelationshipType` fallback writes `relatedTo` back | §3.4 (unknown names round-trip verbatim) |
