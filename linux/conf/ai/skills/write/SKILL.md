---
name: write
description:
  Write and lint technical prose, proposals, and documentation in ASD-STE100
  Simplified Technical English (strict or STE-flavored mode) with the bundled
  lint-asd-ste100.sh and lint-markdown.sh checkers.
allowed-tools: Read Write Edit Glob Grep Bash
---

# Write (`/write`)

Write prose in ASD-STE100 Simplified Technical English (STE).

## Scope

Use this skill for every piece of writing that produces an artifact:

- Agent proposals (`~/.agents/proposals/*.md`, with the `propose` skill)
- Commit messages
- Markdown files (`README.md`, `CHANGELOG.md`, `AUDIT.md`, `AGENTS.md`, docs,
  and skills)
- Research notes, PR descriptions, release notes, and error messages
- Longer code comments, such as file-level or module-level comments that
  explain what a file or module does

Do not apply this skill to:

- Chat replies
- Short inline code comments
- Code, identifiers, or command syntax

## Semantic Rules

The bundled linters check mechanical prose and Markdown rules. Apply these
semantic rules while you write:

### Words and Meaning

- Use one name for one thing. Do not call the same item by two different names.
- Give each word one meaning. For example, `fall` means to move down, not to
  decrease.
- Prefer short, plain words over formal synonyms or marketing adjectives.

### Verbs and Sentences

- Use active voice with the real actor as subject. Write
  `the parser reads the file`, not `the file is read by the parser`.
- Use a plain verb for an action instead of a noun phrase, phrasal verb, or
  auxiliary hedge.
- Put one instruction in each sentence, and put a condition before its command.
- Use articles (`a`, `an`, `the`, `this`, `these`) instead of telegraphic
  shorthand.

### Structure

- Keep one topic per paragraph.
- For steps, use a numbered vertical list with one imperative action per item.
- Write only the requested text. Omit preambles, filler summaries, and closing
  remarks.

## Preserving Technical Meaning

Shortening sentences must never change technical meaning. Follow these rules
when you rewrite specs, docs, changelogs, or skills:

- **Keep RFC 2119 and RFC 8174 strength:** Preserve all-caps RFC 2119 key words
  and `only`, and never lowercase them. When you split a sentence, repeat the
  key word in each clause that needs it.
- **Name the right actor:** Never turn a passive rule into an imperative aimed
  at the wrong actor. Distinguish `the engine`, `the CLI`, `agents`, and
  `human operators`.
- **Keep qualifiers attached:** Keep `unless`, `until`, `only when`,
  `for example`, and version or hardware qualifiers bound to their exact
  clause. Never attach a temporary condition to a permanent invariant.
- **Keep exact domain terms:** Preserve precise verbs and types (`unlocks` vs.
  `decrypts`, `becomes eligible` vs. `executes`, `Function` vs. `Component`).
  Never drop an active check (write `verifies and extracts`, not
  `extracts the verified`).
- **Keep heading accuracy:** When you shorten a heading, never invert the
  subject, object, or cause-and-effect relation.

## Modes

- **strict**: Apply every rule and sentence-length cap. Use this mode for
  procedures, runbooks, safety text, error messages, and instructions where a
  mistake costs something.
- **STE-flavored**: Apply the sentence, paragraph, active-voice, punctuation,
  and plain-verb rules. Relax the ~900-word dictionary lockdown so general
  technical prose keeps the precision it needs.

Default to **STE-flavored**. Switch to **strict** when the text tells a person
what to do or when a mistake costs something.

## Semantic Self-Check

Verify the parts a linter cannot check before you finish:

1. Same thing named two ways? Pick one name.
2. Multiple instructions in one sentence, or a condition placed after its
   command? Reorder or split it.
3. Passive clause rewritten as active? Confirm you named the true actor.
4. Split a sentence? Repeat any RFC 2119 key word that each clause needs, and
   keep actors, qualifiers, and domain terms exact.

## STE Linter

The bundled [scripts/lint-asd-ste100.sh](./scripts/lint-asd-ste100.sh) script
(with `strip-code.awk` and `analyze-structure.awk`) checks sentence and
paragraph length, American spelling, and plain verbs. It also flags passive and
`-ing` verbs, contractions, semicolons, em and en dashes, banned words,
marketing adjectives, and modal hedges.

Print full JSON metrics and sample hits for a single file or standard input:

```bash
~/.agents/skills/write/scripts/lint-asd-ste100.sh \
  --json \
  path/to/file.md

~/.agents/skills/write/scripts/lint-asd-ste100.sh < draft.md
```

Print one summary line per file or across a directory:

```bash
~/.agents/skills/write/scripts/lint-asd-ste100.sh path/to/file.md
~/.agents/skills/write/scripts/lint-asd-ste100.sh ~/.agents/proposals
```

Check for violations (`--check` exits `1` on violations, and `--count` prints
how many targets failed):

```bash
~/.agents/skills/write/scripts/lint-asd-ste100.sh \
  --check \
  path/to/file.md

~/.agents/skills/write/scripts/lint-asd-ste100.sh \
  --check \
  < commit-msg.txt

~/.agents/skills/write/scripts/lint-asd-ste100.sh \
  --count \
  ~/.agents/proposals
```

Do not chase a score of zero. A quoted error string, proper noun, or fixed
technical term can trip a check and still be correct.

## Markdown Linter and Formatter

The bundled [scripts/lint-markdown.sh](./scripts/lint-markdown.sh) script
formats Markdown at 79 columns with Prettier (`lint-markdown.mise.toml`). It
then runs `check-line-width.awk`, `check-markdown-rules.awk`, and
`check-shell-blocks.awk` to check line width, `#`-heading project names, fenced
ASCII diagrams, and shell blocks.

Format prose in place and verify all Markdown checks:

```bash
~/.agents/skills/write/scripts/lint-markdown.sh \
  --fix \
  path/to/file.md

~/.agents/skills/write/scripts/lint-markdown.sh \
  --fix \
  ~/.agents/proposals
```

Check formatting and Markdown rules without modifying files:

```bash
~/.agents/skills/write/scripts/lint-markdown.sh path/to/file.md

~/.agents/skills/write/scripts/lint-markdown.sh \
  --check \
  < draft.md

~/.agents/skills/write/scripts/lint-markdown.sh \
  --count \
  ~/.agents/proposals
```

## Workflow

1. Draft the text with the semantic rules above.
2. For Markdown files, run `scripts/lint-markdown.sh --fix` and resolve any
   reported width, diagram, heading-name, or shell-block errors.
3. Run `scripts/lint-asd-ste100.sh --json` (or pipe non-file drafts on `stdin`)
   and rewrite flagged violations.
4. Re-run `lint-markdown.sh --check` (for Markdown) and
   `lint-asd-ste100.sh --check`.

Official standard reference: https://asd-ste100.org
