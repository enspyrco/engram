# Questions asked at a point in a walk

Status: design, not yet tempered. This note folds story assessment (https://github.com/enspyrco/engram/issues/194) and margin reviews into one mechanism (Nick, 2026-12-22). It builds on four decisions:

- Quiz cards retire (https://github.com/enspyrco/engram/issues/193#issuecomment-7934651193).
- Engram drops Outline: xflow becomes the reader and engram the data store (session task 64).
- Everything is a walk through a concept graph.
- Links are useful in context, not true (https://github.com/enspyrco/engram/issues/207).

## The idea

Everything a learner does is a walk through a concept graph. A book is a walk an author wrote for everyone. A Primer story is a walk a model writes for one learner. Reading is following a walk and leaving marks.

So there is **one review mechanism: a question asked at a point in a walk.** The learner answers in their own words. The blind assessor grades the answer against what a good answer about the concept should hold. The grade becomes evidence, and some evidence becomes an FSRS review. The two places it shows up are the same thing:

| Where | The walk | The point | What the learner can see |
|---|---|---|---|
| Story beat | a Primer story | a beat in the script | the script so far |
| Margin | a book in xflow | a passage the learner marked, or the page they are on | the page |

## Kinds of question

A closed set, held as an enum:

- **apply.** Use concept X in a situation the walk never described. *"Mira's bakery sells out by noon, so she bakes more…"* Shows up in story beats.
- **explain.** At a passage the learner linked to X, with the link hidden: *"What does this connect to, and how?"* Shows up in the margin.
- **connect.** At a highlight with no link yet: *"What does this connect to?"* Shows up in the margin.
- **notice.** While reading a different book: *"Meadows' delay: does it show up here?"* Shows up in the margin of the current book.

## The rule: a question reviews only what it hides

What a question can count as a review of follows from what the learner could see when it was asked.

1. **It reviews what it hides.** An *explain* question hides the link, so it is evidence about that link and its concept. A *connect* question hides nothing that was stored. It is evidence of noticing and is never a review.
2. **It reviews a concept only if the walk hasn't shown that concept since its last review.** A story that explains *delay* and then asks about *delay* is testing the last minute, not the last three weeks.

Rule 2 changes how Primer stories are written: **the story asks before it tells.** A beat poses an *apply* question about a due concept before the story explains it today. Then the story goes on to teach it, whatever the answer was. This is the pretesting effect: a retrieval attempt before study improves learning even when the attempt fails (Richland, Kornell and Kao, 2009, *Journal of Experimental Psychology: Applied*). The ordering makes the question an honest review and a better lesson.

What each kind can review, today:

| Kind | Concept review (FSRS) | Relation evidence (logged) | New mark |
|---|---|---|---|
| apply, before the concept is told | yes | no | no |
| explain | yes, as cued recall (a card was cued recall too) | yes | if the answer names a different, sound relation |
| connect | no | yes | yes: the answer names the relation |
| notice | yes, the strongest kind | yes | yes, if they say where it shows up |

Relation evidence is only logged for now. Relations become a review unit when the relationship-type design (session task 60) lands.

## Grading

- **The blind assessor (`lib/src/services/blind_assessor.dart`) grades against the concept's rubric, with no reference answer.** A fixed model answer is a card coming back through a side door, so the grader judges against what a good answer should hold. Dropping the reference-answer input changes the prompt, so the prompt digest makes this a new grader version, and its grades are never pooled with the card-shaped ones.
- **The parroting check is a pure function.** A criterion whose only cited evidence (a `Span`) appears word for word in the text the learner could see counts as missed. The visible text is the script so far for a story beat, and the page for the margin. This is slice 1's check, generalised.
- **Grading a stated relation (explain, connect, notice).** The question is whether the relation the learner states holds up, not whether it matches the stored link. An answer that names a different sound connection is not wrong. The grader needs one more output for this: the relation the learner stated, cited from their words. That output is what becomes a new mark.

## What is stored

Every answer is an **evidence event**, one of the core record types of the shared store (session task 64), along with concepts, passages and walks. It holds:

- **the point in the walk:** walk id, position, and the passage for a margin point;
- **the question:** its kind and text;
- **the answer:** the text exactly as written, and the receipt with its grader version;
- **what it counts as:** a concept review, relation evidence, or noticing;
- **cue context:** a hash of the visible text, and whether the concept had been shown since its last review;
- **when it was asked.**

Until the shared store exists, these go in an engram Drift table.

**The switch.** A switch, off by default, decides whether grades drive scheduling. While it is off, evidence is recorded and nothing else changes. It turns on separately for each kind of question once human grading (https://github.com/enspyrco/engram/issues/206) shows that the grader agrees with people on that kind of answer. A story answer and a margin answer read differently, so one kind passing doesn't carry over to another.

## Phases

- **A. The mechanism, with story beats (engram only).**
  - What it contains: question kinds, the review rule, the parroting check, the grader without a reference answer, the evidence table and the switch.
  - The Primer narration asks before it tells.
  - Needs card retirement (session task 63) for the concept rubric and schedule.
  - Replaces slice 1 (session task 42).
- **B. Margin reviews: explain and connect.**
  - **In xflow:** open a book at an anchor, show a margin question, and send the answer back. That work goes through xflow's session.
  - **In engram:** due marks, and turning an answer into a new mark.
  - Needs the shared store (session task 64).
- **C. Notice.** A due concept is cued from the book being read now: is there a passage on the current page that the concept plausibly applies to? This needs context-weighted links, and the experiment in https://github.com/enspyrco/engram/issues/207 informs it.

## Open questions

1. **How often to ask.** A question in every beat turns a story into a quiz. Phase A starts with at most one question per story, about the most overdue concept it touches.
2. **Voice or text.** The margin invites speaking. Speech-to-text output is untrusted text like typed text, and its tokens are what the grader cites, so a transcription error can cost a criterion. Phase A is text only.
3. **Wrong answers in apply-before-tell.** The story teaches the concept next anyway. Should it name the learner's mistake when it does? The grader's misconception output gives what it would need.
4. **Notice without nagging.** How rarely the margin can interrupt reading before it stops being welcome. This is for Nick to feel out in use, not something to decide in advance.
