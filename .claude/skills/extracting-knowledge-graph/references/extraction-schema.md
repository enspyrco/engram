# Extraction Tool Schema

## Tool: `extract_knowledge`

This is the Claude API tool definition used for structured extraction. Claude is forced to use this tool via `ToolChoice.tool`. Extraction produces concepts and relationships only: quiz cards are retired (`docs/design/retire-quiz-cards/DESIGN.md`), and a concept's review schedule starts at its first graded review.

### Input Schema

```json
{
  "type": "object",
  "required": ["concepts", "relationships"],
  "properties": {
    "concepts": {
      "type": "array",
      "description": "Key concepts found in the document. Extract all significant concepts — let density guide quantity.",
      "items": {
        "type": "object",
        "required": ["id", "name", "description"],
        "properties": {
          "id": {
            "type": "string",
            "description": "Canonical lowercase kebab-case identifier (e.g., 'docker-compose'). REUSE existing IDs when the concept already exists in the graph."
          },
          "name": {
            "type": "string",
            "description": "Human-readable concept name"
          },
          "description": {
            "type": "string",
            "description": "1-3 sentence explanation of the concept"
          },
          "tags": {
            "type": "array",
            "items": { "type": "string" },
            "description": "Optional categorization tags"
          }
        }
      }
    },
    "relationships": {
      "type": "array",
      "description": "Relationships between concepts, including cross-document connections via existing concept IDs",
      "items": {
        "type": "object",
        "required": ["id", "fromConceptId", "toConceptId", "label", "passages"],
        "properties": {
          "id": {
            "type": "string",
            "description": "Unique relationship identifier"
          },
          "fromConceptId": {
            "type": "string",
            "description": "Source concept ID (must match a concept in this extraction or existing graph)"
          },
          "toConceptId": {
            "type": "string",
            "description": "Target concept ID (must match a concept in this extraction or existing graph)"
          },
          "label": {
            "type": "string",
            "description": "Relationship type: 'depends on', 'is a type of', 'enables', 'related to'"
          },
          "description": {
            "type": "string",
            "description": "Optional explanation of the relationship"
          },
          "passages": {
            "type": "array",
            "minItems": 1,
            "maxItems": 3,
            "items": { "type": "string" },
            "description": "Quotes copied exactly from the document that state or show the relationship, each long enough to occur only once (usually a sentence). Engram keeps a quote only if it occurs exactly once, then stores the document's own text plus 32 characters of context on each side."
          }
        }
      }
    }
  }
}
```

## Tool: `suggest_sub_concepts`

Used when splitting a parent concept into sub-concepts.

### Input Schema

```json
{
  "type": "object",
  "required": ["subConcepts"],
  "properties": {
    "subConcepts": {
      "type": "array",
      "description": "2-4 sub-concepts splitting the parent into distinct aspects",
      "items": {
        "type": "object",
        "required": ["id", "name", "description"],
        "properties": {
          "id": {
            "type": "string",
            "description": "Extends parent ID (e.g., 'docker-compose-services')"
          },
          "name": {
            "type": "string",
            "description": "Human-readable sub-concept name"
          },
          "description": {
            "type": "string",
            "description": "1-3 sentence explanation"
          }
        }
      }
    }
  }
}
```

## System Prompt for Extraction

```
You are a knowledge extraction assistant. Given a document:

- Extract all significant concepts. Let document density guide quantity.
- Concept IDs must be canonical lowercase kebab-case (e.g., "docker-compose")
- REUSE existing concept IDs when they appear again (prevents duplicates)
- Create relationships between concepts, including cross-document connections via existing concept IDs
- Use "depends on" for prerequisites; other labels for non-prerequisite relationships
- For each relationship, quote 1-3 passages from the document exactly
```

## System Prompt for Sub-Concept Splitting

```
You are a concept decomposition assistant. Given a parent concept:

- Split into 2-4 sub-concepts, each covering a distinct aspect
- Each sub-concept should be independently understandable
- Sub-concept IDs extend parent (e.g., "docker-compose" -> "docker-compose-services")
```

## API Configuration

| Parameter | Value |
|---|---|
| Model | `claude-sonnet-4-5-20250929` (configurable) |
| Max tokens | 16,384 |
| Tool choice | `ToolChoice.tool` (forced) |
| Timeout | 3 minutes per document |
