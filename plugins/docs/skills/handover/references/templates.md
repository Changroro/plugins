# Templates

Use these only when creating a file or repairing its shape. Omit empty sections.

## Root or nested AGENTS.md

```markdown
# Project rules

## Required behavior

- <Evidenced behavior every agent in this directory scope must follow.>

## Constraints

- <Compatibility, safety, or environment constraint that cannot be enforced automatically.>
```

Each bullet must direct an agent or developer action. Never restate product behavior, business rules, field/API meaning, UI behavior, or architecture as a constraint, even in imperative wording. When every agent must consult detailed semantics before changing a component, link to the scoped document without copying those semantics into AGENTS.

Do not add purpose, architecture, feature, command, setup, status, or history sections. A nested file contains only the delta for its subtree and does not repeat ancestor rules.

## Local override

Use `AGENTS.override.md`, which Codex recognizes, when a proven external/upstream repository must remain untouched or local behavior intentionally replaces the repository AGENTS file.

```markdown
# Local project rules

## Required behavior

- <Mandatory local behavior.>
```

An override replaces the AGENTS file in the same directory. Include any same-directory rule that must remain effective.

## Claude import

When no Claude file exists, create only the import:

```markdown
@AGENTS.md
```

For an override, use `@AGENTS.override.md`, normally in `CLAUDE.local.md`.

When a CLAUDE file already contains repository instructions, preserve them and add the effective import as a standalone line. Do not rewrite the file into a one-line shim.

## HANDOFF.md

```markdown
# HANDOFF — <Project Name>

## In progress

- <Goal, where work stopped, what was verified and what remains untested.>

## Context

- <A decision and why it matters, a failed approach to avoid, or an edit to preserve.>

## Next up

- <First action, where to start and how to tell whether it worked.>

## Blockers

- <What prevents that action, who can resolve it and what would unblock it.>
```

Use exactly one checkpoint bullet. Choose `In progress` when interrupted, or `Just done` for a completed outcome. Existing `Just done` plus `Next up` notes are valid. Omit `Next up` for a finished task with no pending action. Interrupted or blocked work needs a next action, even if it depends on a decision.

Include `Context` and `Blockers` only when they affect continuation. Record important limits on permission and distinguish user decisions from suggestions. Link to stable evidence with inline Markdown links relative to the note. Keep dates, SHAs, digests, counts, live process state, command output and old milestones out of the handoff.

## Scoped topic document

Match the project's existing document shape when one exists. Otherwise use:

```markdown
# <Topic>

## Current decisions

- <Durable decision or requirement.>

## Procedure

1. <Exact working step, only when this is a runbook.>

## Open questions

- <Unresolved question that affects future work.>
```

Choose a topic-specific filename at the narrowest relevant scope. Planning, development knowledge, and operations procedures should not share a catch-all document.
