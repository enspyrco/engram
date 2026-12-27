# Knowledge representation: what engram stores about knowledge, and about a person

Status: design, not yet tempered. It builds on these decisions:

- **Links are useful in context, not true** (https://github.com/enspyrco/engram/issues/207).
- **Rubrics are written for each opening's context**, never stored on a concept (`docs/design/conversations-in-walks/DESIGN.md`).
- **Everything is a walk through a concept graph.**
- **Concepts don't exist outside context** (Nick, 2026-12-27).
- **Engram starts with a placement conversation** that works out what a person already knows (Nick, 2026-12-27).

Engram has to do three things with knowledge: keep track of what a person knows, add to it, and test it. This note says what it stores to do them.

## The claim

**A person's knowledge is a record of what they were seen to do, never a stored claim about what they know.** A ward chart is the model. It doesn't store "patient is fine". It stores observations, each with its time and the circumstances it was taken in, and the assessment is worked out again from them whenever someone needs it. Engram today stores a verdict per concept: a mastery colour and an FSRS schedule. This design stores observations, and works out every verdict from them.

## Three layers

### 1. Passages: what someone wrote

A passage is an exact span of text in a document, as `SourcePassage` already holds it (exact, prefix, suffix, offset hint). Passages are shared by everyone. They are the only layer that is plainly true, because "this book says this" stays a fact even when the book is wrong.

### 2. Handles: names that point at passages

A handle is a name and the passages that use it. It has no definition and no stored relations. A language model works the same way: it keeps one context-free vector per token, which means little beyond "the word spelled m-e-m-o-r-y". Attention builds the meaning fresh in every sentence.

The only link between handles is **"these handles appear together in this passage"**. How two handles relate is worked out when the link is used, for the place where it is used. So the shared graph has passages on one side and handles on the other, with an edge wherever a passage uses a handle.

What changes from today's models:

| Today | Here |
|---|---|
| `Concept.description` | gone: a description is a meaning written without a context |
| `Concept.sourceDocumentId` | gone: a handle points at many passages, in many documents |
| `Relationship.type`, `label`, `description` | gone from the shared layer; they move to a person's own relations (layer 3) |
| `Relationship.passages` | the core of the link: the passages where the two handles meet |

### 3. Evidence: the one thing that belongs to the person

Evidence is an append-only log. Each entry says: at this time, at this point in this walk, with this text visible, they were asked this, replied this, and were graded against this rubric. Or they noticed something, or they made a link. `EvidenceEvent` and `ConceptMeeting` are the first two kinds of entry.

Everything engram shows about a person is worked out from the log:

- **How well they remember a handle:** its FSRS schedule, built from graded replies.
- **How far it reaches:** how many different settings they have used it in.
- **Their own concepts and relations:** see the next section.

An append-only log is also the easiest kind of record to sync, and it suits the shared database module that engram's data is moving to (session task 53).

## A concept lives in a person

If concepts don't exist outside context, the thing a learner carries from one context to the next has to be something the learner made. Gentner, Loewenstein and Thompson (2003, *Journal of Educational Psychology*) found that comparing two cases is what forms the abstraction: people who compared two cases were about three times as likely to use the principle on a new one. The abstraction isn't waiting in the book to be learned. The learner builds it by noticing that the bakery's lag and the shower tap's lag are the same thing.

So **a concept is the set of settings a person has shown they treat as one thing.** The evidence for it is what *connect* and *notice* replies produce. Whether *memory* is one concept or two stops being a question for extraction. It is a fact about each learner. For one reader, computer memory and working memory are separate. For another, who has noticed that both are a small store you manage by chunking, they are one concept.

A person's relations live here too. Each is a relation they have stated or used, tied to the passage where they did it. Relationship types belong only on these. The "learn this first" rules become per-learner rules for how their walks are built, which is the split session task 60 asked for.

## What is tested: a handle in a setting

A reply tests a handle in a setting, never a handle on its own. FSRS stays per handle: it measures how well something lasts, and one schedule per handle keeps that simple. **Each review picks a different setting**, with a rubric written for that setting. Two things follow:

- **Reviews test transfer as well as recall.** Using *delay* at a shower tap after learning it at a bakery is far transfer, which spaced repetition has never measured.
- **Interleaving (#78) comes for free.** Changing the setting makes each recall harder in the moment and the learning more durable (a "desirable difficulty").

## Placement: the first conversation

A new learner starts with a short conversation, about five minutes, that estimates what they already know. Adaptive testing has done this for decades:

- **Item response theory** treats each question as having a difficulty and each answer as moving an estimate of the person. The next question is the one whose answer would narrow that estimate most, and asking stops once the estimate is tight enough. Partial credit has a standard model, the graded response model (Samejima, 1969); rubric criteria are partial credit.
- **Knowledge space theory** (Doignon and Falmagne, 1985, the basis of ALEKS) treats a person's knowledge as the set of things they can do. Knowing some things makes others likely, so one answer tells you about many items.

A model adds what those methods couldn't do:

- **It follows up.** "Why?" and "what if the cache were cold?" show whether understanding sits under the right words. An oral exam beats a written one for this reason.
- **It reads wrong answers.** A wrong answer shows the version of the idea the person actually holds, and that version is their concept. Placement doesn't score someone against the book's *memory*. It finds out what *their* memory is.
- **It asks in settings they haven't seen,** which tests transfer, not recall.

The conversation lights up the parts of the person's graph it gains confidence about. For a new learner like Mary, the first screen becomes a conversation that ends with her own knowledge on screen, instead of an empty graph behind an API-key wall.

### Inferred is not seen

Placement produces two kinds of thing, and they are stored apart:

- **Seen:** a graded reply. It is evidence like any other.
- **Inferred:** "she probably knows replication, because she explained consistency well". It is a starting guess with a confidence attached. **It never creates an FSRS schedule**, because nothing about replication was reviewed. Later seen evidence confirms or revises it.

Inferences spread along handle links (layer 2), with confidence falling at each step. Because those links carry no stored meaning, they are weaker grounds than ALEKS's prerequisite map. So every inference keeps its confidence, and nothing downstream may treat an inference as seen.

## What the grader has to earn

Every verdict in layer 3 depends on the blind assessor grading as a person would. Model graders have known failures: they lean lenient, they reward fluent and long answers, and they can be fooled by the right words in the wrong order. The blind assessor and the parroting check handle part of this. The rest only shows up when the grader is compared with a person.

So **human grading (https://github.com/enspyrco/engram/issues/206) is the foundation, not a later feature.** A kind of reply drives scheduling or placement only once the grader agrees with a person on it often enough. The settings switch already works this way for *apply* replies.

## How the 207 experiment tests this

The experiment in https://github.com/enspyrco/engram/issues/207 already compares ways of teaching about ~10 concepts that recur across Nick's library, with Nick judging blind. This design adds one comparison:

- **Handles only:** the tutor gets the handle and its passages.
- **With descriptions:** the tutor also gets today's stored concept descriptions and typed relations.

If handles-only teaches as well, the descriptions go. The concepts whose meaning shifts most between books (*memory*, *scale*, *invariant*, *boundary*) are the sharpest test of that.

## Limits

- **Talking about something isn't doing it.** Questions mostly measure explaining. *Apply* openings help, because they make the learner use the idea, not describe it.
- **Asking changes what they know.** Being tested strengthens memory. That's good for learning but it blurs the measurement, so placement should be short.
- **Working out relations at the moment of use costs a model call each time.** A cache brings stored relations back by another route. It should hold only relations worked out for a setting, keyed by that setting.

## Open questions

1. **When are two names one handle?** "lag" and "delay"; "working memory" and "short-term memory". Embeddings (#39) can propose merges. Who confirms one, and can a person's own concepts override the shared handles?
2. **What does placement ask about before someone has read anything?** It could use their own library if they bring one, or a bundled demo library otherwise. The bundled one is the activation-gap closer.
3. **Where does the dashboard graph come from?** From the person's concepts (layer 3) with the shared handles faint behind them, or from the handles coloured by the person's evidence?
4. **How should a meeting count?** A story mention isn't a recall. The review rule now restarts FSRS's clock at a meeting; with a log of evidence, a meeting could carry a weight instead.
