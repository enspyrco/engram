# Reviews as conversations at a point in a walk

Status: design, not yet tempered. This note folds story assessment (https://github.com/enspyrco/engram/issues/194) and margin reviews into one mechanism (Nick, 2026-12-22). It builds on these decisions:

- **Quiz cards retire** (https://github.com/enspyrco/engram/issues/193#issuecomment-7934651193).
- **Engram drops Outline:** xflow becomes the reader and engram the data store (session task 64).
- **Everything is a walk through a concept graph.**
- **Links are useful in context, not true** (https://github.com/enspyrco/engram/issues/207).
- **A margin message isn't question-and-answer.** Nick, 2026-12-22: "it might be a request or just a statement". xflow's vocabulary is `MarginMessage` / `ConversationEvent` / `Posted`.

## The idea

Everything a learner does is a walk through a concept graph. A book is a walk an author wrote for everyone. A Primer story is a walk a model writes for one learner. Reading is following a walk and leaving marks.

So there is one review mechanism: **the tutor opens a conversation at a point in a walk.** The learner replies in their own words, and the reply is evidence. The blind assessor grades it against what a good answer about the concept should hold. Some evidence becomes an FSRS review.

The surface is xflow's margin conversation (https://github.com/enspyrco/xflow/pull/43). It already sits beside a passage, and a reply is a `MarginMessage` like any other. So the mechanism needs no panel of its own and no path of its own for answers. Engram reads the reply from the conversation.

A Primer story is a walk too. Once xflow reads Primer stories, a story beat that turns to the learner is the same margin conversation, opened at that beat. Until then, Phase A runs story beats inside engram.

| Where | The walk | The point | What the learner can see |
|---|---|---|---|
| Story beat | a Primer story | a beat in the script | the script so far |
| Margin | a book in xflow | a passage the learner marked, or the page they are on | the page |

## Kinds of opening

The kinds are a closed set, held as an enum. An opening can be a question, an invitation or a statement. What makes it a kind is what it asks the learner to do, not its grammar.

- **apply:** put concept X to work in a situation the walk never described. *"Mira's bakery sells out by noon, so she bakes more…"* (story beat)
- **explain:** at a passage the learner linked to X, with the link hidden. *"You marked this on 1 Dec. Where does it lead?"* (margin)
- **connect:** at a highlight with no link yet. *"This one's still loose. What does it remind you of?"* (margin)
- **notice:** while the learner reads a different book. *"Meadows' delay might be hiding on this page."* (margin of the current book)

The learner can also open a conversation. A message the learner starts is **asking**. It is evidence of where their knowledge reaches its edge, and of which relation they are reaching for. It is never graded and never counts as a review.

## The rule: an opening reviews only what it hides

What a reply can count as a review of follows from what the learner could see when they wrote it:

1. **It reviews what the opening hides.** An *explain* opening hides the link, so the reply is evidence about that link and its concept. A *connect* opening hides nothing that was stored, so the reply is evidence of noticing, never a review.
2. **A meeting restarts the forgetting clock.** FSRS sets how much a review strengthens a memory from how long the learner has gone without seeing the concept. When a walk showed the concept after its last review, that interval runs from the meeting, not from the review. A reply about *delay* minutes after a story explained it tests the last few minutes, and FSRS, measuring a few minutes, barely moves stability. A reply three weeks after a story mentioned it is a real three-week review. The meeting is read when the opening is asked, before the opening's own meeting is recorded.

   A meeting is not a retrieval: hearing a story is closer to rereading, which strengthens memory less than recalling does. Treating it as a full restart of the clock therefore understates the interval a little, and so understates the gain from a correct reply. Weighting meetings by how much they expose is left for later.
3. **Only the first reply counts.** It is the learner's first message after the opening, before the tutor says anything more. Later turns carry the tutor's help, so they are logged, not graded.

Rule 2 shapes how Primer stories are written: **the story asks before it tells.** A beat opens an *apply* exchange about a due concept before the story explains that concept today. The story then teaches the concept whatever the reply was. This is the pretesting effect: trying to retrieve something before studying it improves learning even when the attempt fails (Richland, Kornell and Kao, 2009, *Journal of Experimental Psychology: Applied*). The ordering makes the exchange an honest review and also a better lesson.

What each kind can count as, today:

| Kind | Concept review (FSRS) | Relation evidence (logged) | New mark |
|---|---|---|---|
| apply | yes, measured from the last meeting if one came after the last review | no | no |
| explain | no: both concepts are on screen, so neither is recalled unaided | yes | if the reply names a different, sound relation |
| connect | no | yes | yes: the reply names the relation |
| notice | no: evidence of how far the concept reaches | yes | yes, if they say where it shows up |
| asking (learner-opened) | no | no; logged as asking | no |

Only *apply* is a concept review, because an FSRS grade must mean "after this long, they recalled it unaided, when we asked". An *explain* opening shows both concepts, so its reply tests the link between them, and no single concept's schedule owns the grade. A *notice* is the learner's own timing: people only notice what they already remember, so every notice is a success, and feeding only successes into FSRS would overstate stability. In `docs/design/knowledge-representation/DESIGN.md`, explain replies are evidence of a relation the person holds, and notices are evidence of how far a concept reaches. Relation evidence is only logged for now.

## Grading

- **The rubric is written with the opening, for its context.** What a good reply should hold depends on where it is asked. For an *apply* opening at Mira's bakery, a good reply about *delay* names the lag between baking and selling. At a passage on a shower's hot tap, it names the lag between turning the tap and the hot water arriving. So no rubric is stored on the concept. The call that writes an opening also writes its rubric, from the concept, the passages it came from and the point in the walk. It writes both before the learner replies, and never sees the reply.
- **The rubric is stored on the evidence event**, together with the opening, so every grade can be read against the rubric it was given.
- **The grader judges the first reply against that rubric, with no reference answer.** The blind assessor (`lib/src/services/blind_assessor.dart`) is used for this. A fixed model answer would be a card coming back through a side door. Dropping that input changes the prompt digest, which makes this a new grader version.
- **A rubric that varies can also be too easy.** The writer of a rubric could make it lenient, and grades would inflate. Human grading (https://github.com/enspyrco/engram/issues/206) therefore judges two things, which the rubric's own context makes possible to judge: does the grader agree with people on this rubric, and is this rubric a fair test of the concept at this point in the walk.
- **The parroting check is a pure function.** A criterion whose only cited evidence (a `Span`) appears word for word in the text the learner could see counts as missed. That text is the script so far for a story beat, and the page for the margin.
- **Grading a stated relation** (explain, connect, notice). The question is whether the relation the learner states holds up, not whether it matches the stored link. A reply that names a different sound connection is not wrong. This needs one more grader output: the relation the learner stated, cited from their words. That output is what becomes a new mark.

## What is stored

Every opening and its first reply form one **evidence event**. Evidence events are one of the shared store's core record types, alongside concepts, passages and walks (session task 64). An event holds:

- **the point in the walk:** walk id, position, and the passage for a margin point;
- **the opening:** its kind, its text and the rubric written with it;
- **the reply:** the text exactly as written, and the grader's receipt with its version;
- **what it counts as:** concept review, relation evidence, noticing, or asking;
- **cue context:** a hash of the visible text, and whether the concept had been shown since its last review;
- **the time.**

Until the shared store exists, these go in an engram Drift table.

**The switch.** A switch, off by default, decides whether grades drive scheduling. It is set per kind. While a kind's switch is off, its evidence is recorded and nothing else changes. Each kind turns on only after human grading (https://github.com/enspyrco/engram/issues/206) shows the grader agrees with people on that kind of reply. A story reply and a margin reply read differently, so one kind passing doesn't carry over to another.

## Marks have to exist first

Today xflow has highlights only: a list of anchors per document, with no id, no link and no relation. An *explain* opening needs a **mark record**: an id, its passages, and the links the learner made. A mark has to survive a re-import, so it belongs to xflow's `BookId`, not its `DocumentId`, which changes when the importer changes. A saved margin conversation is also anchored on passages and kept with its book (xflow task 116). Marks and saved conversations probably want to be one record. Where that record lives is the shared-store decision (session task 64).

## Phases

- **A. The mechanism, with story beats (engram only).**
  - Contents: the kinds of opening, the review rule, the parroting check, the grader without a reference answer, the evidence table, and the switch.
  - The Primer narration asks before it tells.
  - Needs card retirement (session task 63): concepts carry the schedule, starting fresh at their first graded reply.
  - Replaces slice 1 (session task 42).
- **B. Margin reviews: explain and connect.**
  - **In xflow:** a mark record, the agent opening a margin conversation at a passage, an "open this book at this passage" entry, and a "due today" entry point.
  - **In engram:** due marks, reading the first reply from the conversation, and turning a stated relation into a new mark.
  - xflow's part goes through xflow's session. Needs the shared store (session task 64).
- **C. Notice.** A due concept is cued from the book being read now: is there a passage on the current page that the concept plausibly applies to? This needs context-weighted links. The experiment in https://github.com/enspyrco/engram/issues/207 informs it.

## Open questions

1. **How often to open.** An opening at every beat turns a story into a quiz. Phase A starts with at most one opening per story, for the most overdue concept it touches.
2. **Voice or text.** The margin invites speaking. A transcription is untrusted text like typed text, and its tokens are what the grader cites, so a transcription error can cost a criterion. Phase A is text only.
3. **A wrong reply to an apply-before-tell opening.** The story teaches the concept next anyway. Should it name the learner's mistake? The grader's misconception output gives what that would need.
4. **Notice without nagging.** How rarely the margin can speak up before it stops being welcome. This is for Nick to feel out in use, not to decide in advance.
