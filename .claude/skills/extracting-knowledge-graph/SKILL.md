---
name: extracting-knowledge-graph
description: >
  Extract a knowledge graph (concepts and relationships with source
  passages) from wiki documents or lecture notes. Use when the user asks to
  extract knowledge, build a concept graph, ingest documents, or improve the
  extraction pipeline. Produces dependency-aware concept relationships; each
  concept's FSRS schedule starts at its first graded review. Quiz cards are
  retired (docs/design/retire-quiz-cards/DESIGN.md).
---

# Extracting Knowledge Graph

## Purpose

Transform unstructured wiki/document content into a structured knowledge graph consisting of **concepts** and **relationships**, each relationship quoting the passages that state it. Extraction makes no quiz cards and predicts no difficulty: a concept's FSRS schedule (`ConceptSchedule`) starts at its first graded review, and reviews are conversations in walks (`docs/design/conversations-in-walks/DESIGN.md`).

## When to Use

- Ingesting documents from Outline wiki or other sources
- Generating or refining extraction prompts for Claude API tool-use
- Reviewing or improving extraction quality
- Debugging why concepts or relationships aren't extracting well
- Adding new relationship types

## Extraction Workflow

### Phase 1: Document Preparation

1. Receive document title and full text content
2. Receive list of **existing concept IDs** already in the graph (for reuse, not duplication)
3. Validate content is non-empty before proceeding

### Phase 2: Knowledge Extraction via Claude API

Use Claude with **forced tool calling** (`ToolChoice.tool`) on an `extract_knowledge` tool. The tool schema enforces structured output. See `references/extraction-schema.md` for the full schema.

#### Extraction Rules

**Concepts (quantity driven by document density):**
- Extract all significant concepts. Let document density guide quantity — a brief glossary may yield 2-3, a dense technical article may yield 15-20. Favor precision over volume.
- IDs must be **canonical lowercase kebab-case** (e.g., `docker-compose`, `sm2-algorithm`)
- **REUSE existing concept IDs** when a concept already exists in the graph — this prevents duplicates across documents
- Each concept gets: `id`, `name`, `description` (1-3 sentences), optional `tags`
- Track `sourceDocumentId` to know which document produced each concept

**Relationships:**
- Create relationships between concepts, including **cross-document connections** using existing concept IDs
- Use `"depends on"` label for prerequisites; other labels for non-prerequisite connections
- See `references/relationship-types.md` for the full relationship taxonomy
- Each relationship: `id`, `fromConceptId`, `toConceptId`, `label`, `type`, `passages` (1-3 exact quotes), optional `description`

### Phase 3: Validation

After extraction, **before merging into the graph**:

1. **Skip orphaned relationships** — if `fromConceptId` or `toConceptId` doesn't match any extracted concept **or existing graph concept**, drop the relationship
2. **Drop unlocatable passages** — a quote that doesn't occur exactly once in the document is dropped and counted in `rejectedPassageCount`
3. Log what was skipped for debugging

### Phase 4: Graph Merge

1. If re-extracting a document, **remove all old concepts/relationships** from that document first (concept schedules and meetings are learner state and stay)
2. Add new concepts with `sourceDocumentId` set
3. Add relationships (only if both endpoints exist in the full graph)
4. Update `DocumentMetadata` with collection info and `ingestedAt` timestamp

#### Staggered Ingestion (for UI)

When merging into a live graph with force-directed visualization:
- Reveal concepts in **batches of 3**
- **250ms delay** between batches
- Allows the force-directed layout to settle without O(N^2) rebuilds
- Save only the **final state** to storage (not each batch)

## Quality Guidelines

### Good Concept Examples

| Document Content | Concept ID | Name | Why Good |
|---|---|---|---|
| "Docker Compose orchestrates multi-container apps" | `docker-compose` | Docker Compose | Kebab-case, canonical name |
| "The SM-2 algorithm schedules reviews" | `sm2-algorithm` | SM-2 Algorithm | Reuses existing ID if already in graph |

### Anti-Patterns to Avoid

- **Overly granular concepts**: Don't create a concept for every paragraph. Favor precision over volume.
- **Duplicate concepts**: Always check `existingConceptIds` before creating a new ID. If `kubernetes` already exists, reuse it.

## Sub-Concept Splitting

When a concept covers several distinct ideas, the learner can split it from the dashboard graph:

1. Create **2-4 sub-concepts**, each covering a distinct aspect
2. Sub-concept IDs **extend the parent** (e.g., `docker-compose` -> `docker-compose-services`, `docker-compose-networking`)
3. Sub-concepts should be independently understandable
4. Set `parentConceptId` on each sub-concept

## Iterating on Extraction Quality

When extraction results are poor:

1. **Check concept density** — too many concepts dilute quality, too few miss important ideas
2. **Check relationship labels** — wrong labels break dependency-aware unlocking
3. **Check passages** — a high `rejectedPassageCount` means quotes aren't exact
4. **Check ID reuse** — duplicate concepts fragment the graph
5. **Review the system prompt** — small prompt changes can dramatically affect extraction quality

## File References

- `references/extraction-schema.md` — Full JSON schema for the `extract_knowledge` tool
- `references/relationship-types.md` — Relationship type taxonomy and usage guidelines
- `references/scheduling-constraints.md` — Retired: how predicted card difficulty once seeded FSRS
