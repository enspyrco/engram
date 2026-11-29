# TEMPER.md — engram's records on record_sync_journal

**Overall verdict:** RECAST (round 1 of at most 3)
**Struck:** dt-1795930183 on 2026-11-29, against DESIGN.md at https://github.com/enspyrco/engram-history/pull/190 head. Families seated: Maxwell + Noether + Carnot + Tesla (Wu disabled). Bundle: DESIGN.md, engram's `fsrs_engine.dart` and `quiz_item.dart`, and record_sync_journal's README, `unit_write.dart` and `test/fixtures/engram.dart` at fddce20.

## Per-family verdicts

| Family | Verdict | One line |
|---|---|---|
| Maxwell (Claude) | RECAST | Deterministic birth is a cutover property switched on for the whole family; one ordering rule deletes the clock cut-off. |
| Carnot (GPT) | RECAST | The migration confuses wall-clock order with causal coverage, and content-addressed births with an idempotent cutover. |
| Noether (DeepSeek) | RECAST | "Every review counted exactly once" and "the cutover is pure" are both broken, by the cut-off and by salted tombs. |
| Tesla (Grok) | RECAST | `scheduleBeforeReviews` welds a clock into a write-once unit: one future `lastReview` drops every later review, forever. |

## Fatal flaws (deduped, most severe first)

1. **The §4 cut-off drops real reviews.** Raised by all four. A baseline written at cutover holds no journaled review, so the `reviewedAt > lastReview` filter can only drop. Tesla's case: one device that cuts over with its clock in 2030 wins the baseline pick, and then every review on every device is dropped for years. DISPOSITION: fold. The cutover writes its births before the device's first journal pull, and is recorded as done, so it cannot run twice. Replay every live review. Delete the cut-off and §9's first risk.
2. **The baseline pick is by clock, and write-once makes it permanent.** Raised by all four. "Latest `lastReview`" contradicts §1. A write-once unit's contest can never be settled by a later build. DISPOSITION: fold. Pick by higher `reviewCount`, then smaller canonical bytes, and mark the card contested. Take `scheduleBeforeReviews` out of write-once so a later settle can kill the losers. Name the unrecoverable loss (reviews that only one old-build baseline holds) as a tradeoff, with owner Nick.
3. **Deterministic births after cutover break delete-then-re-create.** Raised by Maxwell; Carnot raised the same scope problem. Concept ids are kebab-case names that extraction is told to reuse (`extraction_service.dart:20`). A re-ingested, identical concept produces the bytes of a birth that is already killed, so it comes back `AlreadyHeld` and stays deleted. DISPOSITION: fold. Only the cutover writes deterministic births; every later birth is salted. Add a test: delete, re-create identical content, and the record is live.
4. **Tombs at cutover are salted, so the cutover isn't pure for them.** Raised by Noether, Tesla and Carnot. `topicDocument` is tomb-only, and a restore can't be deterministic. A device that cuts over late writes a restore the delete never saw. DISPOSITION: fold. Give `topicDocument` a constant content unit with a deterministic birth, and make leaving a delete that saw it. Write the hide/ghost rule for a contested `_tomb`. Two live deletes that both say deleted are not a contest (see 9).
5. **The `syntheticReview` payload isn't a function of its identity.** Raised by Tesla and Carnot. Two devices with different clocks or retention settings mint two Agains, and an A→B→A answer cycle is silently `AlreadyHeld`. DISPOSITION: fold. Pin `rating`, `desiredRetention` and `reviewedAt` to the cause, or turn off deterministic birth for this family. Decide whether a content change is an event or a fact.
6. **Fixed-point conversion is unspecified, and the fold runs on doubles.** Raised by all four. DISPOSITION: fold. Write down the exact conversion and test it with golden vectors on the VM, dart2js and dart2wasm, including `0.9 × 10000`. Pin `package:fsrs`. Add a cross-compiler vector for `reviewFsrs`. State that the fold rule is as permanent as an encoding. Tesla's "integer arithmetic on the decimal text" is not taken as given: Drift stores doubles, and `toString` differs between the VM and the web.
7. **Cutover step 1 can overwrite the offline edits that step 2 promises to keep, and a crash mid-cutover isn't covered.** Raised by Carnot and Noether. DISPOSITION: fold. Snapshot local rows before the final legacy pull, or push before pulling. Freeze a durable cutover manifest and resume it after a crash.
8. **`initializeFsrsCard` reads `now`.** Raised by Carnot. An unreviewed card's `nextReview` differs per device and per read. DISPOSITION: fold. Derive the start instant from the card's birth.
9. **"Contested" is undefined for equal values.** Raised by Maxwell. Salted births of identical content are two live writes with one value. DISPOSITION: fold. A record is contested only when the canonical fields of its live values differ.
10. **The `RelationshipType` fallback writes `relatedTo` back.** Raised by Tesla. A newer build's type becomes `relatedTo` on the next save of `body`. DISPOSITION: fold. An unknown name leaves the unit unread and unwritable.

## What holds (all four)

- §5: write only changed units, take `observedLive` when the operation starts, and make deletes explicit.
- No `concept.embedding` yet. `predicted` written only when there is one. `document.updatedAt` kept verbatim.
- Deterministic births at cutover for content rows that really converged: one write, `AlreadyHeld`, and a delete that saw it keeps seeing it.
- The §2 permanence argument about `Refusal.salt`.
- The §8 display-only pick.

## Disposition

RECAST: fold flaws 1–10 into DESIGN.md and re-strike. Flaw 2's lost-review tradeoff needs Nick's sign-off as owner.

---

Per-family strikes, in arrival order:

## MaxwellMergeSlam's Design Strike

**Verdict:** RECAST

**Summary:** The note treats "deterministic birth" as a property of the cutover, but §2 switches it on for the whole family, permanently, and two of the note's own checks (the §4 clock cut-off, the §9 clock-skew worry) guard outcomes that one ordering rule makes impossible.

**Producer first:** Two checks. (1) §4 step 3's cut-off, "drop reviews at or before the start's `lastReview` as already counted", guards against a review counted twice (once inside a baseline, once replayed). The trigger is a review that exists both inside a `scheduleBeforeReviews` and as a journaled `review`. The producer is OURS: a baseline written from a Drift row that has already absorbed journaled reviews. It can be made structurally impossible. Cutover writes the baseline before this device has read or applied a single journal frame, and from then on the device's own reviews only ever become `review` writes. Then no journaled review is in any baseline, by construction, and the cut-off (and the clock it trusts) can be deleted: replay every live review. (2) §6's "rows that converged come back AlreadyHeld" relies on encoder purity, guarded by a golden-bytes test. The producer of the bad outcome (false contest) is any non-determinism in the encoder, which can't be deleted, only kept pure, so the golden test is the right shape there. Review it normally.

**Fatal flaws:**
- **Make double-counting impossible, then delete the clock cut-off (§4, unstated assumption / check whose producer can be removed).** As above. State the invariant: "a baseline counts exactly the reviews that never reached the journal". Enforce it by ordering: the cutover's births are the device's first journal operation, before its first pull. Then §4 step 3 becomes "replay every live review for the card in (reviewedAt, writeId) order", and §9's first risk disappears instead of being bounded. The order of reviews still uses `reviewedAt`, but a skewed clock now only reorders two reviews. It can no longer drop one.
- **Deterministic birth on `concept` silently breaks delete-then-re-create (§2, missing failure mode / under-counted blast radius).** Concept ids are not random: `extraction_service.dart:20` tells Claude ids are "canonical lowercase kebab-case based on the concept name" and to reuse existing ids. Delete a document's concepts, re-ingest it, and extraction produces the same id with (often) the same body. If that re-creation is written as a deterministic birth, its bytes equal the original birth's, which is already held and already killed by the delete, so it comes back `AlreadyHeld` and the concept stays deleted. Nothing errors, and the user's re-ingest does nothing. The same applies to `document` (identity = Outline id) and to any family whose ids repeat. The fix is a rule, not a flag change: **deterministic births are written only by the cutover. Every post-cutover birth is salted.** Since the flag only *permits* unsalted births, this keeps the §2 permanence argument intact. State this in §2 and §5, and add a test: delete, then re-create identical content, leaves the record live.
- **Salted post-cutover births make "two devices extracted the same document offline" a contest of identical values (§8 placeholder pick, missing degenerate case).** With salts, both births are live and both show. If their fields are equal, the reader should treat them as one value, not flag the record as contested. Say in §8 that "contested" means two live values whose *canonical fields* differ, not two live writes.
- **"Latest baseline wins" silently discards the other baseline's reviews (§4 step 1, unstated assumption).** Two devices that both reviewed a card offline under the old build hold two different baselines, each containing reviews the other lacks. Picking one loses the other's reviews. This is the old whole-row LWW's loss carried forward, and it can't be recovered because the history doesn't exist. That's acceptable, but it should be written as a named tradeoff, not left implicit.
- **The rounding risk is narrower than §9 says, so the test can be precise (§9, §6).** `x * 10000` is an IEEE-754 multiply and is identical on the VM and in JS. The only platform-variant step is `.round()`. The golden-bytes test should therefore include ties (values whose ×10000 product ends in exactly .5), negative values (none expected, so assert that), and the extreme values of each field, run under both `dart test` and `dart test -p chrome`.

**What holds:**
- Deterministic births at cutover turn the migration into a set union with no "who goes first". That's the right core idea, and it's cheap here because engram's writers are one person's devices.
- Leaving `concept.embedding` out, writing `predicted` only when present, and keeping `document.updatedAt` verbatim are all correct calls about permanence.
- §5 (write only changed units, explicit deletes) is necessary and correctly reasoned. Without it the journal would turn every save into a kill of concurrent edits.
- Ints for rating, tombstones re-published, and the display-only placeholder pick are all sound as decided.

**If RECAST, what to fold back:**
- §6: cutover writes its births *before* the device's first journal pull. Add this to the list of properties under test.
- §4 step 3: delete the `lastReview` cut-off and replay every live review. Move §9's first risk to "removed by §6 ordering".
- §2 and §5: deterministic births only at cutover, salted afterwards. Add the delete → identical re-create test.
- §8: "contested" means live values whose canonical fields differ.
- §4: name the lost-baseline-reviews tradeoff (owner: Nick; cost: reviews done offline on two old-build devices within one sync gap; no mitigation possible without history).
- §9: narrow the rounding risk to `.round()` and specify the golden cases and both platforms.


## CarnotCodeCarver's Design Strike

**Verdict:** RECAST

**Summary:** The journal foundation holds; the migration and schedule reconstruction do not yet justify permanent schemas. They confuse wall-clock order with causal coverage and deterministic content births with an idempotent cutover. No real engine matches the Carnot cycle; a reviewer's job is to say how far short we are. Here, the irreversible loss is review history. Dijkstra: "Simplicity is prerequisite for reliability."

**Producer first:** The harm is a completed review silently disappearing from the schedule. Clock skew triggers it; §4's reviewedAt > baseline.lastReview filter produces it by declaring an unseen event already counted. Delete that inference: establish an explicit legacy genesis and replay every journal-era event, excluding events only through identified checkpoint coverage. The timestamp check then becomes unnecessary. Separately, admission of untrusted wire bytes cannot be removed because transport crosses a trust boundary; its structural validation remains necessary.

**Fatal flaws:**
- Make review loss impossible: give each card an explicit legacy genesis and replay every journal-era review exactly once, with checkpoint coverage expressed through event identities; then the timestamp cut-off becomes unnecessary. A slow-clock review can precede a baseline that never included it, and an equal-millisecond review is dropped even without skew. Legacy snapshots contain no review identities, so adding a coverage list cannot retrospectively recover their histories; the migration must establish the boundary.
- §4 chooses between incomparable histories using latest lastReview, then reviewCount. Neither proves inclusion: A can contain five reviews absent from B while B contains six absent from A. Selecting B discards A's contributions without enough information to reconstruct them. The snapshots cannot be merged faithfully. Require explicit selection/reconciliation of a legacy genesis, or accept and disclose a lossy migration policy. Determinism does not reverse entropy.
- The claimed fold is not fully specified even before skew. initializeFsrsCard defaults to DateTime.now(), so an unreviewed card gets different nextReview values on different devices and successive reads. It also supplies no lastReview, which reviewFsrs requires. Persist a stable initialization instant, define the first-review transition, and specify how reviewed legacy rows with nullable scheduling fields become valid baselines. The supplied model permits those states.
- §6's purity claim cannot cover its actual migration writes. delete and restore always require random salt; identical topicDocument rows therefore produce distinct writes, never AlreadyHeld. A late migration restore also asserts membership without witnessing journal-era tombstones. Content-birth idempotence does not establish membership migration semantics. Represent imported membership through a deterministic legacy fact and reserve restore/delete for explicit operations, or define a coordinated import boundary.
- Cutover has no durable snapshot or restart protocol. A crash after publishing some units but before recording completion can reread changed Drift rows and publish additional births, baselines, and salted tombstones. Concurrent old-sync updates or local reviews can split one migration across incompatible snapshots. Freeze a durable import manifest, use an atomic local transition with durable outbound writes, and resume that same manifest. A golden encoder test cannot supply transactionality.
- §6 step 1 can destroy the divergence that step 2 promises to preserve. Pulling old clock-resolved changes into the same Drift rows may overwrite an offline edit before it becomes a birth. The trigger is a conflicting legacy changeset; the producer is applying legacy conflict resolution to the only surviving local copy. Preserve the pre-pull local snapshot and pending work before invoking old sync, or prove that its actual merge behavior preserves every candidate. 'Nothing is lost' is currently unsupported.
- Fixed-point encoding needs a normative conversion contract, not only cross-platform golden examples: finite input domain, null normalization, overflow bounds, scales, and exact rounding interpretation. More fundamentally, fuzzing off does not freeze FSRS parameters, package behavior, floating-point math, or timestamp precision across builds. The same event log can produce different schedules after an upgrade. Define a versioned projection algorithm and migration policy, or explicitly abandon the claim that mixed builds derive identical schedules.
- The syntheticReview identity names resulting content, not an occurrence of a change. A→B→A→B revisits the same identity. If event fields are identical, distinct transitions collapse; if reviewedAt or desiredRetention differs between devices, the same transition produces multiple live event values despite deterministic births. Define whether content changes are events or idempotent content facts. For events, derive identity from an identified transition and give it one canonical payload.
- §2 correctly identifies the permanent admission flag, but understates its scope. It permits unsalted births for every present and future unit in that family, not only migration. Late births can introduce fresh alternatives to write-once baselines forever, and those units cannot resolve alternatives by killing them. Personal-device trust addresses hostile writers, not stale imports or buggy future builds. Separate immutable legacy import facts from operational scheduling, and explain why ordinary families need this permanent capability.

**What holds:**
- Content-addressed births correctly deduplicate identical encoded content; an identical birth already killed by an edit stays killed.
- Capturing observed writes when the operation begins, writing only changed units, and making deletes explicit remove the snapshot-save producer of accidental conflict suppression.
- Deferring embeddings avoids an unnecessary permanent encoding commitment. Display-only conflict picks preserve competing writes.
- The deterministic-birth compatibility warning follows from the supplied Door: disallowed unsalted writes receive Refusal.salt, which older readers treat as a dead frame.
- Switching the migrating device to the quantized representation avoids a known precision split between its baseline and its peers.

**If RECAST, what to fold back:**
- Recast cutover around a frozen, restartable legacy import manifest. Preserve local state before the final legacy pull and specify how divergent snapshots are reconciled.
- Establish one explicit scheduling genesis per card. Replay journal-era events without a wall-clock coverage filter; checkpoint only by identified event coverage.
- Separate imported membership from explicit restore/delete operations so migration retries cannot manufacture new membership intentions.
- Specify initialization, numeric conversion, synthetic-event identity, and the versioned FSRS projection before shipping permanent units.
- Validate the revised design with skewed and equal timestamps, incomparable baselines, late device upgrades, interrupted cutovers, repeated content transitions, and mixed projection versions.


## NoetherNullPointer's Design Strike

**Verdict:** RECAST

**Summary:** The design quietly stops conserving “every review is counted exactly once” and “cutover is a pure function of the Drift row” by using a clock-based cut-off and salted tomb writes.

**Producer first:**  
The design adds two mechanisms that act as checks. First, the fold’s `reviewedAt > start.lastReview` cut-off. The harm is a silently dropped review: a card’s schedule never counts a review, so the user sees the wrong interval. The trigger is clock skew; the producer is the cutover encoder writing `scheduleBeforeReviews` with only a `lastReview` watermark, plus the fold using that watermark as a filter. This producer can be deleted: the baseline is written before any `review` records exist, so it never contains any `review` record. Replay all `review`/`syntheticReview` records instead. Second, the cutover’s assumption that tomb writes are pure. The harm is duplicate live tomb writes and contested `_tomb` states that can resurrect deleted records or make them ghosts unpredictably. The trigger is independent cutover on multiple devices; the producer is the use of salted `UnitWriteDraft.delete`/`restore` for cutover. This can be removed by adding deterministic tomb writes to the package. The fixed-point rounding and step‑1 pull are similar producers that can be removed by pinning the conversion and the merge order.

**Fatal flaws:**
- **§4 step 3 — BROKEN INVARIANT (every review counted exactly once).** The cut-off is not merely risky under clock skew; it is conceptually wrong. `scheduleBeforeReviews` is written at cutover from the pre‑journal Drift row, so it never contains any `review` record. Every live `review`/`syntheticReview` is post‑cutover and must be replayed. Dropping one because its `reviewedAt <= start.lastReview` loses a real review. Remove the cut-off entirely.
- **§4 step 1 — BROKEN INVARIANT (nothing picks a winner by clock).** Choosing among multiple `scheduleBeforeReviews` by latest `lastReview` is a clock-based winner, contradicting §1. Use a non-clock deterministic rule (e.g., higher `reviewCount`, then smaller canonical bytes).
- **§6 — BROKEN INVARIANT (cutover encoder is a pure function of the Drift row).** Tombstoned rows and `topicDocument` are cut over with `UnitWriteDraft.delete`/`restore`, which are salted. Two devices therefore produce different bytes; the second device’s write is not `AlreadyHeld` but a new live tomb write. Later restores can leave competing deletes live, creating contested `_tomb` states. The design has no display rule for contested `_tomb`, so a deleted record can be resurrected or become an ambiguous ghost. Fix by adding deterministic tomb writes (unsalted, empty kills) to the package and using them at cutover, or by specifying a deterministic conflict rule for multiple tomb writes.
- **§6 — UNSTATED ASSUMPTION (platform-independent fixed-point).** `(x * scale).round()` is left unspecified across dart2js and the VM. If one value rounds differently, rows that converged look contested on every device. Define the exact conversion (e.g., integer bit manipulation or a tested algorithm) or store fixed-point integers directly in the model.
- **§6 step 1 — MISSING FAILURE MODE (offline edits lost before cutover).** “Pull the old Firestore changesets one last time” assumes the old sync’s pull does not overwrite local unsynced edits. If it does, §9’s claim that offline edits arrive as births is false. Specify push-before-pull or merge-without-loss semantics.
- **§8 — MISSING FAILURE MODE (contested `_tomb`).** The placeholder pick covers only `concept.body` and `quizItem.content`. Cutover can produce contested `_tomb` (live delete and live restore). The design needs a display rule for contested tombstones.

**What holds:**
- The journal’s core model — no clock winner for unit values — is sound.
- Deterministic births for content units are a valid way to avoid duplicates when the flag is set before shipping.
- §5 correctly removes the old save-every-row producer by writing only changed units and making deletes explicit.
- Omitting `concept.embedding` until a vector exists is the right conservation move.
- Writing `predicted` only when there is a prediction avoids locking “no prediction” forever.
- §2’s permanence reasoning for the deterministic-birth flag is correct: the flag must be decided before ship.

**If RECAST, what to fold back:**
- Remove the `reviewedAt after start.lastReview` cut-off from §4 step 3. Replay every live `review` and `syntheticReview` for the card, ordered by `reviewedAt`, then write id.
- Change §4 step 1 to pick among multiple `scheduleBeforeReviews` by a non-clock rule, e.g., higher `reviewCount`, then smaller canonical bytes.
- Extend the package with deterministic tomb writes (`deterministicDelete`, `deterministicRestore`) that are unsalted and kill nothing, and use them for cutover of tombstoned rows and `topicDocument`. Or specify a deterministic conflict resolution for multiple live tomb writes.
- Specify the exact fixed-point conversion and add cross-platform test vectors.
- Specify cutover step 1’s interaction with local unsynced edits: it must push local edits first or merge without loss.
- Add a rule for contested `_tomb` in §8: e.g., if a live delete saw every live content write, the record is hidden even if a concurrent restore exists; otherwise show contested.

## Tesla, the Arc-Prophet's Design Strike

**Verdict:** RECAST

**Summary:** The families can ship, but `scheduleBeforeReviews` is a clock welded into a write-once bell: one future `lastReview` drops every later review on every device, and no write can ever kill that tone.

Tesla: "If you want the secrets of the universe, think in energy, frequency and vibration."

**Producer first:** The §4 cutoff (replay only when `reviewedAt` is after the chosen start's `lastReview`) is there so a review is not applied twice. The harm is a card that stays away too long, or a review the person actually did that never moves the card. The trigger is a clock that lies, or a second snapshot. The producer is ours: the baseline eats an aggregate and does not name the review writes inside it, so the fold guesses membership by timestamp. That producer can be deleted. A baseline that includes a journaled review must carry those write ids; the pre-journal aggregate carries none, because those reviews were never writes. Replay is set membership. The cutoff then has nothing left to do.

The fixed-point step (`(x * scale).round()`, golden-bytes on "both" platforms) is there so two devices that agreed do not birth two writes. The harm is a write-once unit contested for the life of the family. The producer is ours: the encoder multiplies a binary double. Define the wire integer by integer arithmetic on the decimal text the devices already stored, and VM, dart2js, and dart2wasm cannot fall on opposite sides of a tie. The cross-compiler `round()` audit then has nothing left to do.

`RelationshipType.tryParse` → `relatedTo` is there so an unknown name does not fail the read. The harm is a later type quietly becoming `relatedTo` and, on the next save of `body`, the real name dying. The producer is the fallback handing back a value the app is willing to write. An unknown name leaves the unit unread, the same way an unknown unit does, and there is no value to write back.

`Refusal.salt` on an unsalted birth, with the bookmark stepping past it, is a published door (`unit_write.dart`, `Refusal.salt` not in `isNewerSchema`). The harm is a birth skipped once and never read again. That producer cannot be removed: the package at `fddce20631dd484705abbc29b74dbd1296e88ed8` already classifies the frame that way, and any reader that has shipped will dead-frame a reclassification. Turning `allowsDeterministicBirth` on in the first journal build is the right use of a check that must stay. What that permanent bit then admits is below.

**Fatal flaws:**
- Make a dropped or doubled review impossible: `scheduleBeforeReviews` names the review write ids it already contains, and the pre-journal aggregate names none; then the §4 clock cutoff is unnecessary. As specified, one device that cut over with a jumped clock stores `lastReview` in 2030. That birth is write-once, kills nothing, and wins §4's contest because the latest `lastReview` outranks a higher `reviewCount`. Every real `review` and `syntheticReview` falls on or before that watermark and is dropped on every device, for years. §9 hears the hum and leaves it as an open risk; the unit's field set freezes at ship, so an open risk here is the flaw. A second cutover from Drift that the fold has already updated is the other face: the new baseline contains journaled reviews and does not name them, so deleting the cutoff without the id set would double them.
- `scheduleBeforeReviews` and `predicted` are write-once (`DESIGN.md` §3), so the contest those births create can never be settled. A deterministic birth kills nothing (`UnitWriteDraft.deterministicBirth`), and `Refusal.writeOnce` refuses any later write that names them in `kills`. The fold's pick (latest `lastReview`, else higher `reviewCount`, else smaller bytes; largest predicted integer) is not the display pick in §8. It is not written down. It is the start state every future `reviewFsrs` stands on, and a corrected rule in a later build cannot kill the bad birth. §1 said nothing picks a winner by clock. §4 picks the schedule by clock.
- A `syntheticReview` birth is not a pure function of `(quizItemId, contentSha256)`. The identity is (`fixture` `syntheticAgain`). The write-once `event` also carries `reviewedAt` and `desiredRetention` (§3). Two devices that make the same answer-change, with two clocks or two retention settings, mint two write-once events, and the fold replays both Agains. The cycle back to a prior content hash is `AlreadyHeld`, so the later failure is silence. §6's purity sentence covers the cutover encoder only. This birth happens for the rest of the family's life, and §2 just made that birth legal forever.
- `topicDocument` is only `_tomb`, and a tomb cannot be a deterministic birth (`UnitWriteDraft.deterministicBirth` throws; `_shapeOf` refuses an unsalted tomb as `Refusal.salt`, which is already a dead frame in the published door). Cutover therefore writes a salted restore per device (§6 step 2). The convergence proof in §6 — a later identical birth is already held and already killed — never applies. A device that still has the membership and cuts over after another device deleted it writes a `_deleted: false` the delete did not kill. The tomb unit is contested, and the design never states the hide/ghost predicate for a family with no content writes, which is the whole record. The same permanent salt rule means a later package cannot grow a deterministic restore without older readers stepping past it.
- Make platform-split integers impossible, as named above, before this encoding is promised. §3 freezes ×100 and ×10000, and §9 still has not checked `double.round()` on dart2js against the VM. The package's own door is pinned on three compilers, VM, dart2js, and dart2wasm (`README` "Testing on every compiler"). The golden-bytes sentence says both. A one-ulp split on `scheduleBeforeReviews` or `predicted` is a forever contest, because of the write-once flaw. `0.9 * 10000` (the default `desiredRetention` in `reviewFsrs`) is the classic tie that binary multiplication likes to miss.
- The fold's due day never re-enters the journal (§4, `fsrs_engine.dart`). `enableFuzzing: false` removes one oscillator. `package:fsrs` still runs on doubles, and `intervalDays` is `due.difference(currentTime).inDays`. Two compilers can disagree about the due day with no contested write to see. Mixed builds make it worse: the fold is unversioned, so a later build that "fixes" §4 computes a different schedule from the same log as the build that shipped the cutoff. Schema permanence does not cover this, and §7's mixed-version story assumes one log has one meaning.

**What holds:**
- Refusing to ship `concept.embedding` before a vector exists (§3). A wrong permanent encoding there would be the same bell, heard in advance.
- §5: write a unit only when its canonical fields differ, with `observedLive` taken when the gesture starts, and deletes only from the operation that deletes. That is the journal's actual law, and it removes the snapshot-shaped kill.
- Content cutover for a row the devices really agreed on: one unsalted birth, `AlreadyHeld`, and a delete that saw that birth stays seeing it when a later device repeats the cutover (§6, content families).
- `document.updatedAt` kept as Outline's verbatim string (§3).
- §8's display pick for `concept.body` and `quizItem.content`: smallest canonical bytes, writes nothing, kills nothing, same bytes on every device.
- `predicted` omitted when there is no prediction, so a write-once unit is not locked to null (§3).
- `review` as its own family with a fresh nonce, so two reviews are two records and neither kill is required for both to count (§2, §4).

**If RECAST, what to fold back:**
- In §3 and §4, add `countedReviewIds` to `scheduleBeforeReviews` now (sorted write-id hex, empty on the pre-journal birth). Replay every live `review` and `syntheticReview` whose id is outside that set. Delete the `reviewedAt` / `lastReview` cutoff from §4 and the first bullet of §9. State that a birth written from Drift after the fold has been running must list the ids it folded, or cutover refuses to run twice.
- In §4, choose a contested baseline by higher `reviewCount`, then smaller canonical bytes. Take `lastReview` out of the comparator. Mark the card contested the same way §8 marks a body, so the schedule pick is visible.
- Take `scheduleBeforeReviews` out of `writeOnce`. §5 already has no path that writes it on an ordinary save. A settle, later, must be able to kill the contested births. Keep `predicted` write-once only if a contest there is defined as "largest integer stands and is shown as contested," and clamp the integer to 100–1000 before the max, so a single 1000 cannot capture the card.
- In §2 and §3, pin the synthetic `event`: `rating = 1`, `desiredRetention` a constant named in the design, `reviewedAt` taken from the content birth's bytes (or another field of the cause), never from `DateTime.now()`. If a device may honestly use a different retention, that value belongs in the identity, or this family does not get deterministic birth.
- In §3 and §6, give `topicDocument` a content unit with a constant payload and a deterministic birth. Membership cutover writes that birth; leaving writes a delete that saw it. Stop using a salted restore as the birth of a tomb-only record. State the hide rule for a tomb that is contested with a live restore in one sentence, even if this family no longer depends on it.
- In §3, replace `(x * scale).round()` with integer arithmetic on the decimal text. Ship golden vectors for the real FSRS outputs, including `desiredRetention` 0.9 at ×10000, on the VM, `dart test -p chrome`, and `dart test -p chrome -c dart2wasm`. In §4, pin `package:fsrs` and add one cross-compiler vector of `reviewFsrs` (same rating, same integer start, same `reviewedAt` → same `nextReview` ms and same `intervalDays`). State that the fold rule is permanent for mixed builds the way a field encoding is.
- In §3, an unknown `RelationshipType` name leaves `relationship.body` unread. Delete the writable fallback to `relatedTo`.

---

# Round 2

**Overall verdict:** RECAST (round 2 of at most 3; round 3 is the last)
**Struck:** dt-1795931861 on 2026-11-29, against DESIGN.md at https://github.com/enspyrco/engram-history/pull/190 head 3aebd3f. Families seated: Maxwell, Carnot and Noether. **Tesla was dark** (Grok's free usage limit), so this is a 3-way strike, not a 4-way one. Arrival order: Maxwell, Carnot, Noether.
**Bundle:** DESIGN.md, a round-2 brief (round 1's deduped flaw list verbatim, plus what to strike), engram's `fsrs_engine.dart` and `quiz_item.dart`, and record_sync_journal's README, `unit_write.dart`, `view.dart` and `test/fixtures/engram.dart` at fddce20.

> ⚠ **Cited but not sent:** `TEMPER.md` itself. Its round-1 synthesis went in the brief, but the round-1 strikes verbatim did not.

## Round 2: per-family verdicts

| Family | Verdict | One line |
|---|---|---|
| Maxwell (Claude) | RECAST | The fold map closes all ten round-1 flaws. The cutover assumes an online first launch and leaves the old sync's hooks live. |
| Carnot (GPT) | RECAST | Synthetic events are published independently of the answer change, the cutover freezes before it fences the legacy writer, and §5.1 reads intent from value equality. |
| Noether (DeepSeek) | RECAST | "One transition is one lapse" isn't conserved: the identity is a function of what the author observed. |
| Tesla (Grok) | dark | Usage limit. |

## Round 2: fatal flaws (deduped, most severe first)

1. **The `syntheticReview` identity is an observation, not a transition.** Raised by all three. `replaces` is the author's `observedLive`, so two devices that saw different live sets for one logical change mint two records and two lapses. Carnot's case: both devices write A→B as salted b1 and b2, then both write B→C, naming different `replaces`. §3.3's "one transition is one lapse" is false. Round-1 flaw 5 was renamed, not closed. DISPOSITION: round 3. The choice is Nick's (task 40). (a) Key the identity on answer values, `(quizItemId, previousAnswerSha256, answerSha256)`: observers converge, and a repeated identical transition (A→B→A→B) lapses once per distinct transition. (b) Keep the observed set and state that it double-lapses. (c) Carnot: drop the family and derive the lapse from the content history in the fold. That needs a time on the content write, and a time field would make identical concurrent edits contested. Recommendation: (a), because it gives an invariant you can state. Either way, the content write and its synthetic write go in one `transaction()` (Carnot's atomicity point).
2. **A future baseline gives the fold negative elapsed time.** Raised by Carnot and Noether. The pick has no clock in it, so a baseline whose `lastReview` is in 2030 can be the start, and the first journal review then calls `reviewFsrs` with `now` before `lastReview`. DISPOSITION: fold. Each step's `lastReview` is `min(previous instant, reviewedAt)`, so elapsed time is never negative. Add a vector: a future baseline followed by an earlier-clock review.
3. **The legacy writer isn't fenced before the freeze.** Raised by Carnot and Maxwell. `NavigationShell` runs the old `sync()` on init, every 5 minutes, and on resume and pause. A callback after `S0` writes Drift outside the frozen set. DISPOSITION: fold. Cutover takes exclusive ownership first: the old sync provider is a no-op once any cutover phase is recorded, and the final legacy pull is the migration's own call.
4. **§6.1's "unpushed" is checkable, and the check reorders the step.** Raised by Maxwell. The push bookmark (`firestore-sync-log-v2:push`, max HLC pushed) exists (`crdt_sync_provider.dart:16-21`), and `sync()` pushes before it pulls (`:68`). DISPOSITION: fold. Capture the bookmark and `S0` before the final `sync()`. Delete the fallback and its §9.2 bullet.
5. **The reinstall claim in §6.5 is false.** Raised by Noether. Old-build devices keep writing the old changesets, so a reinstalled device pulls fresher rows, writes different births, and gets false contests, including a ghost for a record that was deleted on the journal. DISPOSITION: round 3. Candidate: a device that has no `cutover` record and finds the journal already holding records skips the legacy import, because the journal already has its pre-cutover data.
6. **An offline first launch locks the person out.** Raised by Maxwell. DISPOSITION: fold. Phase 1 starts only after a successful legacy pull. Until then the device runs as an old-build device, and its reviews land inside the eventual baseline.
7. **§5.1 reads intent from value equality.** Raised by Carnot. A settle that picks an already-shown value is skipped, and a concurrent identical arrival swallows an edit that meant to kill A. DISPOSITION: fold. Give explicit semantics for no-op, edit, settle, delete and restore, each relative to the observation captured when the operation began.
8. **The fixture disagrees with §2 and §3.1 point 6.** Raised by Noether. The fixture has `allowsDeterministicBirth: false` for `document` and `topicDocument`, no `member` unit, and the old synthetic identity. DISPOSITION: fold. State that the package fixture is a test example and that engram's family definitions are authoritative, and list the differences.
9. **Phase 1's pull isn't specified as repeatable.** Raised by Noether. DISPOSITION: fold, absorbed by 3 and 6. Phase 1 is one old `sync()` call, re-run whole on resume, because nothing is journaled before phase 2.
10. **`NewCard` ordering by id is a silent product change.** Raised by Maxwell. DISPOSITION: fold. Order by the source document's `ingest.ingestedAt`, then by id.

## Round 2: what holds (all three)

- §10's map closes round-1 flaws 1–4 and 6–10 in mechanism, not only in name. Flaw 5 doesn't close (see 1 above).
- The deterministic-birth rule (cutover only, salted afterwards) and restore-plus-diff re-creation.
- `scheduleBeforeReviews` out of write-once, and the accepted lost-baseline loss (§9.1).
- `topicDocument.member` with no package change.
- The exact fixed-point encoder, with the decimal-text rejection backed by a run.
- The fold is not permanent, because its output never reaches the wire.

## Round 2: disposition

RECAST. Fold flaws 2–4 and 6–10 now. Flaws 1 and 5 need design work, and flaw 1 needs Nick's pick (task 40). Round 3 is the last strike, so a third RECAST means the design ships UN-TEMPERED or is cut down to what survived. It should be struck with Tesla seated.

<!-- Per-family strikes below, in arrival order. -->

## MaxwellMergeSlam's Design Strike

**Verdict:** RECAST

**Summary:** The fold map closes all ten round-1 flaws, and "count records, not writes" is the right new primitive. But the phased cutover assumes a first launch that is online, and an assumption §6.1 marks "must be checked" is checkable now and changes the step order.

`Hans Gruber: "You ask for miracles, Theo, I give you the F.B.I."` The cutover asked for a network and was given a plane.

**Producer first:** The note adds three checks. (1) §6 blocks reviewing and editing until the cutover finishes. The harm it guards against is a review that lands in Drift after the freeze, which no baseline and no journal record would hold, or a review journaled before the baseline, which would be counted twice. The producer is ours: a review path that stays open during the cutover. Blocking it is the structural removal, not a check, so that part is right. But the block turns a second producer, the phase-1 network pull, into a new harm: an offline first launch locks the person out. That producer can be removed (flaw 1). (2) §6.1 step 3's "keep both versions" guards against the old LWW merge overwriting an unpushed offline edit. The trigger is the legacy pull. The producer is calling `sync()`, which pushes then merges LWW, after the snapshot's meaning has already changed. Reorder it and the fallback is deleted (flaw 2). (3) §4.3's "smallest canonical bytes" for a multi-payload synthetic record guards against two lapses for one transition. The producer is a payload with device-varying fields (`reviewedAt`, `desiredRetention`) under one identity. It can't be removed, because no clock is shared by the devices that observed the cause, and the content write carries no time. The tiebreak is the right shape.

**Fatal flaws:**
- **Make an offline first launch impossible to lock out (§6, missing failure mode).** Phase 1 needs the legacy pull, and §6 blocks reviewing until the cutover finishes. A person who updates the app on a plane can't study until they land. The fix is that nothing journal-side has happened before phase 2, so a phase 1 that can't reach the hub simply doesn't start. The app keeps running exactly as the old build does (Drift, old sync, reviews in mutable columns) and tries the cutover again at the next launch or resume while online. Reviews made in the meantime are pre-journal, so they're inside the eventual baseline, and §4.4 still holds. Write this as "phase 1 begins only after a successful legacy pull; until then the device is an old-build device". With that, the block applies only to the short, online phases 2–4.
- **§6.1 step 3 is checkable now, and the check changes the step order (unstated assumption).** The old sync keeps a push bookmark, the max HLC pushed (`crdt_sync_provider.dart:16-21`, `:109-119`), and `sync()` pushes before it pulls (`:68`). So "unpushed" is well defined: a row whose HLC is greater than the push bookmark. But only if `S0` and the bookmark are captured *before* `sync()` runs, because `sync()` advances the bookmark first. Fold: phase 1 = (a) read the push bookmark and copy `S0`, (b) call the old `sync()`, giving `S1`, (c) keep `S0`'s version of each row with HLC > bookmark that `S1` changed. Delete the "if the old sync can't tell" fallback and §9.2's first bullet.
- **The old sync's lifecycle hooks are a second writer during the cutover (§6.5, coupling to remove).** `NavigationShell` runs the old `sync()` on init, every 5 minutes, and on resume and pause. §6.5's invariant ("nothing a journal build does reaches the old changesets") needs those hooks to be unable to fire once phase 1 has captured `S0`. Otherwise a resume during phase 2 pushes and merges again. Phase 2 reads the frozen set, so the manifest stays right, but Drift and the hub drift from it, and a phase-1 resume would then freeze a different `S0`. Make the old sync provider return a no-op once the `cutover` table has any phase recorded, rather than relying on the shell to stop calling it.
- **One answer change can still lapse twice (§3.3, under-counted).** `replaces` is the set of content writes the author's `observedLive` held. Two devices that re-extract the same document offline both see the same set, and one record results. That's the case §3.3 prices. But device 1 may read `observedLive` before a concurrent content write arrives and device 2 after it. They then name different `replaces`, which gives two records and two lapses for what the person would call one change. This is bounded and honest, because a contest really was in progress, but §3.3 should say so, rather than "one transition is one lapse".
- **`NewCard` ordering by quiz item id is a product change (§4.1, under-counted blast radius).** Quiz item ids are UUIDs or kebab-case-derived, so "by id" means effectively random or alphabetical order for new cards. Today new cards come up in the order they were made (`nextReview = createdAt`). That is a silent change to what a new learner sees first, and #78 (interleaving) will want the order to be a choice. Order new cards by their concept's source document `ingest.ingestedAt` (a field already on the journal, same on every device), then by id.

**What holds:**
- **§10 closes all ten round-1 flaws**, each in a mechanism and not only in a name. I checked flaws 1, 3, 4, 5, 9 and 10 against `view.dart` and `unit_write.dart`. Flaw 9 really was already the package's rule (`shown` is distinct values, and `contestedUnits` reads it). Flaw 4's two-delete case really is one shown value, so hidden.
- **One fold step per review record.** It turns "how many writes arrived" into "how many things happened", which is the right conserved quantity. It also let `syntheticReview` drop deterministic birth, which shrinks the permanent surface.
- **Restore-plus-diff re-creation (§5.3) is what `RecordView` actually requires.** A salted birth on a deleted record is a ghost, and a deterministic one stays hidden. Both outcomes are named and tested.
- **`topicDocument.member` dissolves Noether's round-1 package change** with no change to the package.
- **The decimal-text rejection is evidence-based** (`1.0.toString()` differs between the VM and dart2js, checked).
- **The fold is not permanent (§4.5).** Correct, and it's the right pushback on round-1 Tesla: an output that never reaches the wire can't create a contest.

**If RECAST, what to fold back:**
- §6: "phase 1 starts only after a successful legacy pull; until then the device runs as an old-build device". The review block covers phases 2–4 only.
- §6.1: capture the push bookmark and `S0` *before* calling the old `sync()`, and define "unpushed" as HLC > bookmark, citing `crdt_sync_provider.dart`. Delete the fallback and the §9.2 bullet.
- §6.5: the old sync provider becomes a no-op once any cutover phase is recorded.
- §3.3: say that a transition observed at two different `observedLive` sets lapses once per set, and that this is accepted.
- §4.1: order new cards by source document `ingestedAt`, then by id.


## CarnotCodeCarver's Design Strike

**Verdict:** RECAST

**Summary:** The journal model holds; the application protocol still leaks causality and loses operations. Round 2 closes several round-1 defects, but independent synthetic events, an unfenced legacy cutover, and an ambiguous write rule remain release blockers. No real engine matches the Carnot cycle; a reviewer's job is to say how far short we are. Here, extra machinery is producing entropy we can remove.

**Producer first:** Bad outcome: an answer changes without its scheduling lapse, or a lapse survives without the answer change. A crash is the trigger; independently publishing quizItem.content and syntheticReview.event is our producer. Remove that independent publication path: represent the answer transition and its scheduling metadata in one content revision, then derive the lapse during projection. Bad outcome: edits disappear during migration. Concurrent legacy activity is the trigger; freezing a snapshot while leaving the legacy writer active until phase 4 is our producer. Transfer write authority before freezing. Both producers can be restructured. Journal admission checks still need to exist because transported bytes require validation before becoming readable state.

**Fatal flaws:**
- Make answer changes without their corresponding lapse impossible: encode the transition and scheduling metadata in one authoritative content revision and derive the synthetic step; then separate syntheticReview publication and its recovery machinery become unnecessary. §§3.3 and 5 specify two records without an atomic publication contract. One step per review record deduplicates admitted events; it does not establish that every changed answer has exactly one corresponding event. If the separate family stays, the design must instead specify an atomic local operation containing both writes and a durable identity reused across retries.
- §3.3 deduplicates a physical write frontier, not the logical answer transition it claims to identify. Two devices replace A with B using salted content writes b1 and b2. Their first synthetic event shares an identity. Before synchronizing, both replace B with C: one uses replaces=b1, the other replaces=b2. They now produce two synthetic records and two Agains for the same logical progression. Receiving one duplicate B write before the next extraction also changes the frontier and therefore the identity. Define whether these are genuinely separate transitions; if they are not, give logical content revisions stable identities independent of salted write ids.
- §6 freezes data before transferring write authority. The legacy sync is stopped only in phase 4, while S1 becomes authoritative in phase 1. A background legacy pull after S1 can apply an old-build edit to Drift that never enters the frozen manifest. A pending legacy callback can also outlive the nominal stop. Blocking reviewing and editing does not fence those writers. Establish exclusive migration ownership and quiesce legacy callbacks before snapshotting; make the final pull an explicit migration operation, with subsequent legacy changes handled by a stated policy.
- §5.1 confuses value equality with causal intent. Suppose an operation observes A and intends to write B; concurrent B arrives before append. If 'currently shows' means append-time state, the operation is skipped even though it intended to replace A, leaving A contested. Conversely, when a person sees contested A and B and chooses A, the rule always skips because A already appears. Define operations against their captured observation: unchanged input produces no write; an explicit settlement writes the selected value and kills the observed frontier. Do not infer both meanings from equality against the latest projection.
- §4.3 removes the clock cut-off but leaves an undefined temporal boundary at the baseline. A baseline can have lastReview in 2030 while a legitimate post-cutover review is timestamped 2026. The fold then calls reviewFsrs with now earlier than lastReview. This is more than reordering two journal reviews: it supplies negative elapsed time to a scheduler whose supported behavior is not established here. Specify a total replay-time rule that preserves each event while producing valid elapsed intervals, and cover the first event against a future baseline.

**What holds:**
- Round-1 flaws 1 and 2 are substantially addressed: replay has no timestamp cut-off, baselines are settleable, and the losing-baseline history loss is explicitly accepted. That accepted loss is not a finding here.
- Round-1 flaws 3 and 4 are addressed for the stated cases: restore-plus-diff revives identical deleted content, and a deterministic member unit removes the need for migration restores. Concurrent unseen deletes can still produce ghosts, consistently with RecordView.
- Round-1 flaw 5 is only partially closed. Salted event writes avoid deterministic-byte collisions, and one step per record bounds duplicate payloads under one identity. Transition identity and publication integrity remain unresolved.
- Round-1 flaw 6 has a precise encoding specification. The remaining dart2wasm and FSRS cross-compiler vectors are outstanding verification, not proof already supplied. Keeping projection policy changeable is defensible because it does not rewrite journal history.
- Round-1 flaw 7 gains a useful frozen manifest and replayable append phase, but durable phases alone do not fence concurrent legacy writers.
- Round-1 flaws 8–10 are addressed: NewCard removes read-time clock dependence, equal live values are distinguished from contests, and unknown enum names round-trip without destructive substitution.

**If RECAST, what to fold back:**
- Dijkstra: "Simplicity is prerequisite for reliability." Fold the synthetic lapse into the authoritative answer revision and remove the independently authored event family if possible. Specify logical revision identity before freezing permanent family identities.
- Write the cutover as an authority transfer: acquire exclusive ownership, quiesce legacy work, durably preserve S0, perform the controlled final pull, freeze the manifest, append it, and activate journal operation. Specify crash recovery at each boundary.
- Replace §5.1 with explicit operation semantics for no-op, edit, settlement, delete, and restore, all using the observation captured when that operation began.
- Specify replay behavior for timestamps preceding the baseline, and validate a future baseline followed by an earlier-clock review.
- Make the final review examples executable acceptance scenarios: partial answer-change publication, duplicate salted content branches followed by another answer change, a legacy callback crossing the freeze boundary, and selecting an already-shown contested value.


## NoetherNullPointer's Design Strike

**Verdict:** RECAST

**Summary:** The conserved quantity this design claims is "one transition is one lapse" (§3.3/§4.3) — and the syntheticReview identity does not conserve it, because the identity is a function of what the *author observed*, not of the transition; the fold quietly double-counts the lapse whenever two devices observed different live sets.

**Producer first:** The design adds/hardens four guards. Name each producer:

1. **The `syntheticReview` transition identity (§3.3)** — guards against two records for one transition. Bad outcome: the user's card is scheduled as if the answer changed *twice* where it changed once, so the interval, stability and due date are wrong. Producer: engram's own identity derivation, which hashes `replaces` = the observed live content-write ids. This producer is OURS and **cannot be deleted without a compensating mechanism**: hashing the previous content *value* would make concurrent observers converge, but it collapses A→B→A→B into one identity, reintroducing round-1 #5's `AlreadyHeld`. So it becomes Finding 1 — the design must *choose and state* the tradeoff, not claim both.
2. **The `allowsDeterministicBirth` flag (§2)** — guards against a repeated id whose deterministic re-birth comes back `AlreadyHeld` and leaves a record hidden. Producer: the encoder minting a deterministic birth for a reused id. **Structurally removed**: the encoder mints deterministic births only during cutover; every post-cutover birth is salted. No producer left.
3. **Removing write-once from `scheduleBeforeReviews` (§3.1 point 2)** — guards against a baseline contest that can never be settled. Producer: making the baseline write-once. **Structurally removed.** No producer left.
4. **The cutover's durable phases (§6.3)** — guards against duplicate/partial births after a crash. Producer: the cutover re-running. **Structurally removed**: the births are deterministic, so a resumed phase re-appends the same bytes → `AlreadyHeld`. No producer left — except on the reinstall path, Finding 3.

No check added for the fold's baseline pick beyond what §4.1 states.

**Fatal flaws:**

- **The `syntheticReview` identity is an observation, not a transition — "one transition is one lapse" is not conserved (§3.3, §4.3).** Flaw class: broken invariant / identity. `replaces` is the author's `observedLive` at operation start. Two devices that observed *different* live sets for one logical B→C transition (e.g. after an earlier content race, one device has pulled the other's content write and one has not) mint `(quizItemId, {B1,B2}, sha(C))` and `(quizItemId, {B2}, sha(C))` — two records, two fold steps, two lapses. §3.3's "one transition is one lapse" is a wish, not an invariant. Round-1 #5 is renamed, not closed.
- **The fold's first step can compute a negative interval; the ordering invariant it rests on is unenforced (§4.1, §4.3, §4.4).** Flaw class: unstated assumption. §4.4 claims "a skewed clock only reorders two reviews." But the *first* step's `lastReview` is the **picked baseline's** `lastReview`, and the pick is by `reviewCount` then canonical bytes — no clock constraint against the journal reviews' `reviewedAt`. A fast-clock baseline can win and carry a `lastReview` in the future; every journal review then feeds `reviewFsrs` an interval that is negative. This is not "reordering two reviews"; it is a boundary the fold assumes `reviewedAt >= baseline.lastReview` with nothing producing that.
- **§6.5's reinstall claim is false because old-build devices keep writing the old changesets (§6.5, §9.2).** Flaw class: unstated assumption. §6.5 says a reinstalled device's phase-1 pull "rebuilds the rows from the old changesets, which no journal build has touched. So its births equal the originals and come back `AlreadyHeld`." No journal build touched them — but §6.5 *itself* says a device still on the old build keeps writing them. A reinstalled device therefore pulls a *fresher* row than any cutover birth (higher `reviewCount`, edited content), produces a *different* deterministic birth, and gets a false contest — and for a row deleted on a journal device, a birth the delete never saw, i.e. a ghost resurrected from the tombstone. The freeze's purity was stated against the wrong set of writers.
- **The fixture contradicts the design on the very bits the design says it checked (§2 table, §3.1 point 6, `test/fixtures/engram.dart`).** Flaw class: source contradiction. The design says `document`/`topicDocument` allow deterministic births and `topicDocument` has a `member` unit; the fixture sets `allowsDeterministicBirth => false` for both and gives `topicDocument` zero units. If the real families match the fixture, the cutover's unsalted births are refused `Refusal.salt` and its `member` births `Refusal.unknownUnit` — the cutover does not run. The design cannot both "check against the fixture" and override it silently.
- **§6.1's phase-1 pull is not specified as repeatable, and a partial pull leaves `S1` incomplete (§6.1).** Flaw class: missing failure mode. Phase 1 is durable but step 2's pull is the only step that touches the network; the design says a crash "resumes the same phase from the same data," which does not say whether the pull re-runs, and `S1` is not defined against a partially-applied pull (nor against old-build writes arriving mid-pull, per the flaw above).

**What holds:**

- The deterministic-birth encoder rule (§2) genuinely dissolves round-1 #3: the delete-then-re-create path can no longer mint a birth that equals a killed one.
- Taking `scheduleBeforeReviews` out of write-once (§3.1 point 2) genuinely dissolves round-1 #2's *permanence* — a later build can settle the contest.
- `topicDocument.member` (§3.1 point 6) genuinely dissolves round-1 #4: a tomb-only family cannot birth, so a constant content unit is the right shape.
- Unknown enum names round-tripping verbatim (§3.4) genuinely closes round-1 #10.
- The cutover's durable phases plus deterministic, idempotent births (§6.2–6.3) make the crash path structural rather than guarded.
- §4.4's ordering fact — no baseline contains a journaled review — *does* hold for the paths where a device's freeze precedes its first journal pull and the old sync is stopped at phase 4. It is the reinstall path (§6.5) that breaks it.
- The fixed-point encoder (§3.2), with its exact `round()` definition and cross-compiler vectors, is the right shape of fix for round-1 #6.

**If RECAST, what to fold back:**

- **Pick one `syntheticReview` identity and state its loss.** Either (a) hash the previous content *value* and accept that A→B→A→B is one record, or (b) keep the observed write-id set and *state in §3.3* that two devices observing different live sets mint two lapses — deleting the claim "one transition is one lapse."
- **Constrain the fold's first step (§4.3):** when the picked baseline's `lastReview` is after the first step's `reviewedAt`, use `reviewedAt` as `lastReview` (or clamp the interval); add the vector.
- **Rewrite §6.5's reinstall paragraph** against the fact that old-build devices keep writing the old changesets: say the reinstalled device's births need not equal the originals, and define how a deleted-elsewhere record is not resurrected as a ghost.
- **Reconcile the fixture with §2/§3.1 point 6** — `allowsDeterministicBirth` for `document`/`topicDocument`, the `member` unit, and `syntheticReview`'s identity fields (`contentSha256` vs `replaces`/`answerSha256`) — or say explicitly that the fixture is stale and the design is authoritative.
- **Specify phase 1's pull** as repeatable and define `S1` against a partial pull and against old-build writes arriving mid-pull.

## Tesla, the Arc-Prophet's Design Strike

**Dark this round.** grok exited 1: the free Grok Build usage limit was reached. A dark seat is a coverage gap, not a vote.
