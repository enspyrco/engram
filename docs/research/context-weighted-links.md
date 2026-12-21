# Research: links whose strength depends on context, and teaching through the relations a learner has

Status: open research project (Nick, 2026-12-21). Not a spec. It decides whether engram stores relation types at all, and what a link must record from its first build.

## The question

Engram's graph stores a link as a fixed fact: `A --prerequisite--> B`, with one of seven types. Two things are wrong with that.

1. **A relation is useful in some contexts and not others.** "Delay causes oscillation" is the right thing to say while reading Meadows on stocks and flows, and misleading about a delay line in a circuit that is designed not to ring. There are always exceptions and clarifications. The graph should not try to map what is true. It should hold what relates to what, so that it can produce statements that are more or less useful in a given context.
2. **The stored types mix two jobs.** Generalization and composition describe the knowledge. Prerequisite describes how one learner should walk through it: someone who knows calculus doesn't need it. Enables and analogy could be either, and relatedTo is neither. See the split below.

## The analogy: how a language model does it

A transformer stores no fact edges. Its weights hold tendencies (what tends to go with what), and attention works out how strongly each thing bears on each other thing fresh, for each context. "Bank" next to "river" and "bank" next to "loan" are related to different things, and nothing stores either relation; the sentence produces it.

Carried over to the graph:

- A **link** is a tendency plus where it came from: "these two concepts met here, in this passage".
- Its **strength and kind in a situation** are worked out when the link is used, by a model reading the passage it came from together with the current context. They are never stored.
- The radical version stores **no relation types at all**. The relation is produced in context: reading Meadows ch. 3, the model says "delay is what turns a balancing loop into an oscillating one"; reading a control-systems text, it says something else.

## The split that still holds

| | Knowledge relations | Acquisition rules |
|---|---|---|
| What it says | how two concepts relate, in some context | learn A before B, for this learner |
| Open or closed | open-ended; a relation can itself be a concept | a small closed set the tutor acts on (an enum) |
| Who owns it | the graph | the learner, or their walk through the graph |
| Stored? | as a tendency + provenance; the kind is produced in context | worked out where possible (B is defined in terms of A, and this learner doesn't know A) |

Today `RelationshipType` (`lib/src/models/relationship.dart:7`) holds both. Unlocking and topological order read stored prerequisite edges; under this split they read worked-out acquisition rules.

## Teaching: start from the relations a person already has

Nick: "Teaching should be about knowing the relations that a person has and using those relations to expand what is known." This is close to Ausubel (1968), "ascertain what the learner already knows and teach accordingly", but it is about relations, not facts.

So the most important context for a link is **the learner's own graph**. A new concept hangs off a strong relation they already have: stock and flow through a bank balance for one person, through fluid balance for a nurse. Analogy becomes the main teaching move, and prerequisites are worked out per learner.

Evidence of the relations a learner has, from weakest to strongest:

1. read the passage;
2. highlighted it: in xflow a highlight is a `mark` with no target yet, a relation being formed but not yet named, so the tutor can ask "what does this connect to?";
3. gave a mark its target (xflow): the relation now has an end, if not yet a kind;
4. passed or failed a review **of the link**, not just of a concept;
5. stated the relation in their own words.

The cheapest strong evidence is to ask: **"what does this remind you of?"** One answer both tests what they know and maps it. The blind assessor can grade a stated relation the same way it grades a story answer (https://github.com/enspyrco/engram/issues/194): the learner's words, cited as exact spans.

"Knowing how two ideas relate is often the real understanding" (Nick) is why reviews should cover links, not only concepts.

## What counts as evidence of knowledge

Nick: knowledge is shown by answering questions, refined to *questions you haven't seen before, including the ones nobody asks out loud*. The three unasked kinds are noticing, doing and asking. Roughly from weakest to strongest:

1. **Answering asked questions.** Often only recall ("what is a stock?").
2. **Answering unseen transfer questions** ("a savings account and a bathtub: how are they alike?"). These can't be memorised. Story assessment slice 1 (https://github.com/enspyrco/engram/issues/194) sits here: its beat asks the learner to apply a concept in a situation the story never narrated.
3. **Noticing.** A relation made unprompted: a mark linking a passage in a new book to a concept learned months ago. A highlight with no target is noticing before it has a name. Knowing *when* an idea applies is knowledge too, and any question gives that part away.
4. **Doing.** Building something that uses the idea ("we know more than we can tell", Polanyi). This mostly happens outside the reader. Whether engram looks at what the learner builds is Nick's call, and a later one.
5. **Asking.** The questions a learner puts to the tutor mark the edges of what they know, and the passage where a question is asked shows which relation they are reaching for.

So the tutor is mostly an observer: it watches noticing, invites doing and welcomes asking. Its own questions should provoke noticing ("where else have you seen this?") more than check recall, since they are the weakest and cheapest evidence.

### Unprompted evidence and scheduling

Counting an unprompted mark as a review event is right in principle: it is a retrieval that happened in the wild. Four cautions before it touches FSRS:

- **Only successes are ever seen.** Nobody records the passage where the learner *didn't* notice the concept. Unprompted marks can only push stability up, so they can't replace the scheduled check. They can only stretch it.
- **Cued or not.** A mark made while the concept is on screen, or right after the tutor named it, is recognition, not retrieval. The event has to record what was visible when it was made.
- **Self-selection.** Learners notice what's already strong. The concepts that most need review are the ones that never produce marks.
- **Asking is not a lapse.** A question at the edge of a concept shows it is being extended, not forgotten. It belongs to the relation being reached for, not to the concept's FSRS state.

The candidate rule: an uncued mark counts as a Good review of the concept (or of the relation, if the mark names one) at the time it was made. It never counts as Easy, and at most one counts per scheduled interval, so a burst of marks in one reading session is one review, not ten. Whether it should count for more than a passed card is an empirical question, and the human-grading data from https://github.com/enspyrco/engram/issues/206 is where to answer it.

## First experiment

Take about 10 concepts that recur across Nick's library (feedback, delay, abstraction, state, …) and gather every passage where each appears. xflow's importer and its text anchors can supply the passages.

For each of several in-context questions ("reading Meadows ch. 3: how does delay relate to oscillation?"), produce four answers:

- **(a)** from engram's stored typed links;
- **(b)** from the model alone, with no passages;
- **(c)** from the model with the passages, ranked by how close each passage's context is to what the reader is reading now;
- **(d)** hung off a relation Nick already has.

Nick judges which is most useful, blind to which arm produced it. The result decides whether stored relation types are worth having before xflow's shared `mark` record ships (book note §7 and §9, https://github.com/enspyrco/xflow/pull/40).

What would change the plan:

- (c) clearly beats (a): stop storing types; links keep provenance only.
- (a) is as good as (c): keep a small set of stored types as a cache, with provenance underneath.
- (d) beats the rest: the learner's graph is the context that matters most, and the tutor should collect relations ("what does this remind you of?") before it teaches.

## What can't wait: every link keeps the passage it came from

Whatever the experiment finds, a link without its source can't be re-read in a new context. xflow has put this in its book note §7 (https://github.com/enspyrco/xflow/pull/40).

Engram's own extracted links keep **nothing** of where they came from today. `Relationship` holds `id`, the two concept ids, `label`, `description` and `type`, and no document or passage. A `Concept` keeps one `sourceDocumentId`. Engram can add a column with a migration, so the field isn't locked out. But every link extracted before the column exists has lost its source for good: the cost is in data, and it grows with each ingest.

### The passage shape, shared with xflow

One shape for both apps, after xflow's `TextAnchor` (xflow `packages/reading_document/lib/src/text_anchor.dart`) and the W3C Web Annotation TextQuoteSelector:

- **Identity:** document id, `exact`, `prefix`, `suffix` (prefix and suffix up to 32 characters each). Short quotes repeat ("feedback loop" appears dozens of times in Meadows), so a passage is identified by its quote *and* its surroundings, not by the quote alone.
- **Position hint:** its form belongs to the document. For an xflow import it is xflow's `DocumentPoint` (block id + offset), carried unchanged. For anything else, such as an Outline page, it is a flat offset. All offsets count UTF-16 code units (Dart `String` indices), so the two apps agree on text outside the Basic Multilingual Plane, such as emoji.
- **Placing it, shared rule:** use the hint if `exact` plus its context still sit there; otherwise the single match of prefix + exact + suffix; otherwise keep the passage, unplaced. Several matches never pick one.

### How extraction fills it

The extraction tool quotes the passage behind each relationship, and engram checks the quote the way the blind assessor checks evidence (`Span.of`, `lib/src/models/assessment.dart`), so a stored passage is always the document's own words. Two choices follow from that:

- **Claude quotes; engram computes the rest.** The model quotes a stretch long enough to occur once in the document, typically a sentence. Engram searches for it, rejects it if it is missing or occurs more than once, and then takes `prefix` and `suffix` from the document text around the match. The model never writes context, so the stored context can't be misquoted.
- **A relationship cites a list of passages.** A relation is often made by two separate sentences together, so extraction may quote several, each placed by the same rule, as an xflow `mark` can.
- **Found by search, not by position.** The assessor locates a citation by token position, which means sending the whole token list; for a long document that doubles the prompt.

## Hazards this project has to face

- **Concept identity is a name.** A concept id is a slug the model writes from the concept's name, reusing an existing id when it judges the concept the same (`lib/src/services/extraction_service.dart:21`). The judgement is never recorded and can't be undone. Two ideas that share a name ("feedback" in control systems and in teaching) silently become one concept. Context-weighted links make this worse in one way, because more of the graph's meaning rides on short common words, and better in another, because the stored passage shows which "feedback" a link meant. The identity design is tracked separately, with the relationship-type split.
- **Cost and latency.** Working out a relation at use means a model call per use. Caching the answer per (link, context) is the obvious mitigation; whether the cache is just stored types again is part of what the experiment answers.
- **Judging "useful".** One judge (Nick) on ~10 concepts is a pilot, not a measure. Blind arm labels are the minimum.

## Related

- Story assessment, which grades answers inside a story: https://github.com/enspyrco/engram/issues/193, https://github.com/enspyrco/engram/issues/194.
- Human grading, the validity check for the assessor: https://github.com/enspyrco/engram/issues/206.
- The shared `mark` record with xflow (a list of passages, an optional target, an optional relation concept id), and the decisions recorded on https://github.com/enspyrco/engram/issues/189.
- Interleaving, where analogy and contrast pairs become a learning rule: https://github.com/enspyrco/engram/issues/78.
