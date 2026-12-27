# Research: testing whether an agent learns, with engram's own mechanism

Status: open research project (Nick, 2026-12-27). Not a spec. It uses the mechanism in `docs/design/knowledge-representation/DESIGN.md` (openings in a setting, rubrics whose criteria cite passages, an evidence log), which doesn't care who replies.

## The question

A model's weights don't change after training, so a model on its own learns nothing between conversations. An **agent** is a model plus what surrounds it: memory files, tools, skills, hooks, handovers. Everything an agent learns lives in that layer. It has learned something when the right note was written, found and applied, or when a hook turns a lesson into something that happens without being remembered.

**Can engram measure that?** Can it teach an agent something in one session, test it in a new setting sessions later, and say what carried forward and what didn't?

## Why an agent is a useful learner to study

**You can open it up.** When a person can't answer, nobody can tell whether they never learned it, learned it and can't recall it, or recalled it and misapplied it. With an agent, you can read its files. Each failure has a cause you can find:

| Failure | What it looks like in the files |
|---|---|
| never written | no note holds it |
| written, not found | a note holds it, but it wasn't loaded or searched for in that session |
| found, misapplied | the note was in context, and the reply still went wrong |

The global "Always links" rule is a clean case of the second: it lived in one project's memory, which only loads in that project, and was missed five times in three repos.

**It learns habits as well as facts.** "Check before asserting" isn't recalled, it's done unprompted in the right situation. An *apply* opening tests it: put the agent in a setting where the habit should act, and see whether it does. The global CLAUDE.md already states the hard finding: "Remembering harder cannot fix it." Some lessons only hold once they become hooks. This project can measure where that line falls.

## Data that already exists

Hooks under `~/.claude/hooks/` log each time they act, with a timestamp, to `metrics.jsonl` (16,940 lines on 2026-12-27), and keep running totals in `counts.json`. For example, `mutating_pipe_head` has acted 3,179 times in about 215,000 checks, and twice in the session that wrote this note.

A hook acting is evidence that the habit it enforces was missing at that moment. If a habit is being learned through memory, its hook should act less often over time, as a share of the times its situation came up. `counts.json` holds that denominator only as a running total, so a per-session rate needs the times its situation came up logged by session too. The `lesson_recall` hook logs the memory it suggested, which measures "found", though not whether it was used.

## Experiments

### 1. A fact across sessions

- **Material:** an invented subject, a made-up book about a made-up field. A model has read real books in training, so knowledge of them leaks in from outside; an invented subject can only be known from what we hand over.
- **Teach** it through a walk in session 1. The agent keeps notes however its memory system normally does.
- **Test** in session N with *apply* openings in settings the walk never used, graded against criteria that cite the invented book.
- **Classify** each failure by reading the agent's files, using the table above.
- **Compare** memory layouts: no memory (baseline), one index file, a linked memory graph, retrieval by search.

### 2. A habit, with and without its hook

In a sandboxed configuration, never on Nick's working setup, switch off one hook and leave its lesson in memory as a note. Put the agent in situations where the habit should act. This tests directly whether a written note carries a habit or only a hook does, which is what "remembering harder cannot fix it" claims.

### 3. Checking placement against known knowledge

Give model learners known slices of the invented subject, run placement on each, and score how well what placement reports matches what each was given. This is the only way to measure placement before it meets a person, because nobody knows exactly what a person knows. It also gives rough question difficulties, which adaptive testing normally estimates from hundreds of people.

## Rules for running these

- **The grader comes from a different model family** from the learner, because graders favour writing from their own family.
- **An agent may notice it's being tested** and behave differently. Tests should run as ordinary work where possible: an opening that arrives in the middle of a real task, not in a session labelled "exam".
- **What a model learner shows is about the machinery, not about people.** A teaching move that works on an agent may not work on Mary, because the two learn by different means. These experiments validate placement, the grader and memory systems; they don't choose how engram teaches people.

## How it relates to engram

Engram is for people. This project shares engram's mechanism and returns two things to it: a check of placement against known knowledge, and grader-agreement data that doesn't need a person's time. Everything else here is research about agents.

## Open questions

1. **Who is the first learner?** Claude Code with Nick's memory setup is the obvious one, and the most useful to Nick. It is also the hardest to keep blind.
2. **How big is the invented subject?** Big enough to have settings that differ (so transfer can be tested), small enough to write and keep consistent.
3. **What counts as a session boundary** for an agent with a long context and auto-summarising? A summary is a memory system too.
4. **Can a hook's own message teach?** A blocked command explains the rule; the agent then follows it for the rest of that session. That is learning within a session, and it says nothing about the next.
