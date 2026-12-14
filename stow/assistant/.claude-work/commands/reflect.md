---
name: reflect
description: Review session logs and extract learnings into instinct files
---

## Instructions

Analyze session logs in `~/.claude-work/learnings/sessions/` and extract recurring patterns and learnings.

## Workflow

1. **Load logs**: Read the last 7 days of logs from `~/.claude-work/learnings/sessions/`
2. **Extract patterns**: Analyze from these perspectives:
   - Recurring errors and their solutions
   - Frequently used workflows and command patterns
   - Tasks that took a long time and their root causes
   - Approaches that worked well
3. **Check existing instincts**: Verify no duplicates exist in `~/.claude-work/learnings/instincts/`
4. **Create/update instincts**: Create instinct files for any new patterns

## Instinct File Format

Filename: `~/.claude-work/learnings/instincts/<topic>.md`

```markdown
---
created: YYYY-MM-DD
updated: YYYY-MM-DD
confidence: [low/medium/high]
source_sessions: [N]
---

# <Topic>

## Pattern
[When and under what conditions this occurs]

## Solution
[What to do, specifically]

## Example
[Concrete example encountered in practice]
```

## Principles

- Confidence is based on strength of evidence:
  - high: Same pattern observed 3+ times
  - medium: Observed 2 times
  - low: Observed once but an important learning
- If new information contradicts an existing instinct, update the instinct and adjust confidence
- Report instincts that are stale (no update for 30+ days) and low confidence as deletion candidates
- Keep instincts short and specific. Do not write overly generic rules
