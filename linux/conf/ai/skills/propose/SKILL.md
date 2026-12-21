---
name: propose
description:
  Draft and maintain living implementation proposals in ~/.agents/proposals/
  using a standard section template, status frontmatter, RFC 2119 and RFC 8174
  key words, and the write skill.
allowed-tools: Read Write Edit Glob Grep Bash
---

# Propose (`/propose`)

Draft and maintain technical proposals in `~/.agents/proposals/`.

Load and follow the `write` skill (`~/.agents/skills/write/SKILL.md`) on every
proposal creation and edit. Every proposal MUST follow ASD-STE100 rules, pass
`lint-asd-ste100.sh`, and pass `lint-markdown.sh --fix` at 79 columns.

## Storage and Lifecycle

- Save every plan in `~/.agents/proposals/` without waiting for approval, even
  if your harness stores its own copy.
- Pick a clear kebab-case filename, such as `<project>-<topic>.md`. Update the
  same file in place when the work already has a proposal.
- Treat every proposal as a living document. Proactively update `status`,
  `Design`, `Implementation`, `Verification`, `Decisions`, and `Open Questions`
  whenever plans, discoveries, or outcomes change, without waiting for a
  prompt.

## Frontmatter and Normative Language

Start every proposal with YAML frontmatter in this exact format:

```yaml
---
title: "Unify proposal storage"
status: "draft"
authors: ["<model-id> (<effort>)"]
project-dir: "/home/ray/Workspace/dotfiles"
created-at: "26th December 2026 1400"
last-modified-at: "26th December 2026 1400"
last-modified-by: "<model-id> (<effort>)"
---
```

- Set `status` to one of these five values, and update it proactively as the
  proposal progresses:
  - `draft`: open questions or design details still need investigation or human
    input.
  - `ready`: no open questions block execution, and the plan awaits human
    approval.
  - `in-progress`: the human approved the proposal, and implementation has
    started.
  - `completed`: every task and verification check passed with recorded
    evidence.
  - `iceboxed`: you or the user paused or deferred the work.
- Identify yourself as `<model-id> (<effort>)` with your exact model ID and
  effort or reasoning level (such as `gpt-6.3-astra (medium)` or
  `claude-opus-4-7 (high)`). Omit `(<effort>)` only when the model has no
  effort setting.
- Read both values from your system prompt or session transcript (such as
  `transcript.jsonl` in `agy`). If a transcript appends effort to the model
  slug, split it into `<model-id> (<effort>)`. Check harness config
  (`~/.codex/config.toml` or `~/.claude/settings.json`) only if runtime
  metadata omits them, and never guess.
- Format timestamps as `<ordinal-day> <Month> <YYYY> <HHMM>` in local 24-hour
  time (for example, `20th December 2026 1820`).
- Set `project-dir` to the absolute path of the target repository or working
  directory, and preserve `project-dir` and `created-at` on later edits.
- On creation and every content edit, update `last-modified-at` and
  `last-modified-by`. Append your `<model-id> (<effort>)` entry to `authors` if
  absent, and preserve prior authors.
- Enforce RFC 2119 and RFC 8174. Interpret "MUST", "MUST NOT", "REQUIRED",
  "SHALL", "SHALL NOT", "SHOULD", "SHOULD NOT", "RECOMMENDED", "MAY", and
  "OPTIONAL" accordingly. Write these key words in all capitals only for
  normative requirements.

## Proposal Template

Place this body immediately after the YAML frontmatter:

```markdown
# {{Short plan title}}

## Background

{{What exists today, if anything? Why is this work needed? Include relevant
context, references, and evidence.}}

## Goals

- {{What should be true when the work is complete, and why does it matter?}}

## Constraints

- {{What restrictions, requirements, or invariants must be respected
  throughout the work?}}

## Scope

### In Scope

- {{What is included in this plan?}}

### Out of Scope

- {{What is explicitly excluded from this plan?}}

## Design

{{Describe the current intended solution, its architecture, components,
interactions, and relevant implementation details.}}

{{Describe the assumptions, trade-offs, and rationale underlying the design.
Reference relevant decisions where applicable.}}

{{Include diagrams, interfaces, data structures, examples, or other technical
details where appropriate.}}

## Implementation

- [ ] **T1: {{Short task title}}**
  - **Depends on:** {{Prerequisite task IDs, if any.}}
  - **Action:** {{What specifically needs to be done, and where?}}
  - **Check:** {{How to verify this task and what result to expect.}}
  - **Evidence:** {{Observed result or durable reference after verification.}}
  - **Blocked by:** {{Unresolved dependency, missing input, or question ID, if
    applicable.}}

## Verification

- [ ] {{How to establish that the completed implementation satisfies the
          goals.}}
- [ ] {{How to establish that the constraints have been respected.}}
- [ ] {{How to verify relevant edge cases, failure modes, and regressions.}}

## Decisions

### D1: {{Short decision title}}

- **Context:** {{What prompted this decision?}}
- **Decision:** {{What was decided?}}
- **Rationale:** {{Why was this option chosen?}}
- **Alternatives:** {{What other options were considered and why were they
  rejected?}}
- **Consequences:** {{What trade-offs, limitations, or implications follow
  from this decision?}}
- **Supersedes:** {{Previous decision ID, if applicable.}}

## Open Questions

- [ ] **Q1: {{Unresolved question requiring human input}}**
  - **Blocks:** {{Affected task IDs, if any.}}
  - **Recommendation:** {{Proposed resolution, if applicable.}}
  - **Rationale:** {{Reasoning behind the recommendation.}}
  - **Resolution:** {{Agreed resolution or resulting decision ID, once
    resolved.}}
```

## Rules

- Preserve the canonical section ordering.
- Keep goals observable and independently verifiable.
- Explicitly distinguish assumptions from established facts.
- Use stable task identifiers.
- Make task dependencies explicit.
- Prefer independently executable and verifiable tasks.
- Do not record evidence before verification.
- Mark tasks complete only after their checks pass.
- Resolve discoverable questions through investigation.
- Surface unresolved decisions requiring human input.
- Keep plans proportional to the complexity of the work.
- Do not start implementation until the human explicitly approves the proposal.
- Order questions and tasks to minimize human involvement. Front-load human
  decisions during `draft` so agents can execute and verify the plan
  autonomously once `status` is `in-progress`.
- Treat the proposal as a living document and update it proactively as work
  progresses, without waiting for a prompt.
- Ground `Background` and `Design` in files you actually read, with `file:line`
  references where relevant. Mark unverified claims explicitly.
- Put narrow top-to-bottom ASCII diagrams inside fenced code blocks when a
  diagram clarifies `Background` or `Design`.
- Number tasks (`T1`, `T2`), decisions (`D1`, `D2`), and open questions (`Q1`,
  `Q2`) in order, and never reuse or renumber existing IDs.
- Write `None.` for `Depends on`, `Blocks`, `## Decisions`, or
  `## Open Questions` when none exist. Omit `Evidence` before verification,
  `Blocked by` when unblocked, `Supersedes` when no prior decision applies, and
  `Resolution` until resolved.
- After the user answers an open question, mark `[x]`, record `Resolution` (and
  any new `Dn` in `## Decisions`), update `Design`, and clear `Blocked by` on
  affected tasks.

## Workflow

1. Read the relevant code, configs, and project rules before you draft.
2. Load `~/.agents/skills/write/SKILL.md` and write or update the proposal in
   `~/.agents/proposals/<proposal>.md`.
3. Run `lint-markdown.sh --fix` to wrap prose at 79 columns and check line
   width, diagrams, heading names, and shell blocks.
4. Run `lint-asd-ste100.sh` and rewrite any flagged prose violations.
5. Re-run both checks after your edits until the file passes:

```bash
~/.agents/skills/write/scripts/lint-markdown.sh \
  --fix \
  ~/.agents/proposals/<proposal>.md

~/.agents/skills/write/scripts/lint-asd-ste100.sh \
  --check \
  ~/.agents/proposals/<proposal>.md
```
