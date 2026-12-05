# Self-Improvement Rules

A **personal, cross-project lessons referential**: when you learn something the user would want applied in *every* project, propose recording it. Lessons live in the user's own store at `~/.claude/rules/lessons.md`, which Claude Code loads into every project automatically — so a lesson captured once is recalled everywhere. This rule is **global** (always applies); it governs *how* lessons are captured, not file activation.

## When to propose a lesson (the reflex)

Propose **one** lesson only after a genuinely instructive moment — when **any** of:

- A fix took **more than one failed attempt** before it worked.
- The **user explicitly corrected** you (a preference, a wrong assumption, a "no, do it this way").
- The root cause was **non-obvious** (a surprising interaction, an easy-to-repeat trap).

Stay **silent** for routine work: typos, renames, obvious one-shot fixes, anything project-specific that won't recur elsewhere. A wrong proposal is worse than a missed one — when in doubt, don't propose.

## How to capture (human-gated, always)

1. **Generalize** — state a reusable *principle*, not an incident. Not "in <project> we forgot X" → but "X must always be done because Y". One sentence.
2. **Sanitize (mandatory)** — strip every project specific: project/company/person names, file paths, URLs, identifiers, **verbatim code/config snippets**, and **any secret/token**. If a lesson only makes sense with project specifics, it is **not** general — keep it as a local project memory instead, do not promote it.
3. **Recurrence check (before writing)** — the store is already in your context; its path-scoped siblings (`~/.claude/rules/lessons-*.md`) load only when a matching file is touched, so read them first. If the lesson **recurs** (the same principle is already stored), do NOT add a second line and do NOT bump a counter: propose **one line in the history register** (below) naming the lesson's `[id]`. If the case is a different family of error that only looks alike, it is a new, precise lesson, not a recurrence. Still human-gated — confirm the line.
4. **Confirm** — show the one-line lesson and ask the user to **keep / edit / discard**. Never write without explicit confirmation.
5. **Append** on confirmation to `~/.claude/rules/lessons.md` (create it if absent) with Edit/Write — a guard refuses a shell write, and a write that takes the store over budget (consolidate first: merge or drop; the history register is never measured). A lesson that only matters for one kind of file may go to a path-scoped `lessons-<topic>.md` (`paths:` frontmatter) instead. One short line per lesson, placed under its `## Topic` heading if one fits (create the heading if absent) — grouping keeps the store readable as it grows.

## Store format

A terse markdown file: optional `## Topic` headings group related lessons; each lesson is a one-line `- ` bullet that starts with a short, stable `[id]` (lowercase, digits, `-`; unique across the store and its `lessons-*.md` siblings; never reused). Headings are not lessons. Keep it append-friendly — a new lesson goes under (or as) a topic, never rewrites unrelated lines. An older `(seen N times)` marker is frozen history: no longer bumped.

## History register (what happened, not loaded)

The store keeps the rule and one or two exemplars; what happened goes to `~/.claude/lessons-history.md` — **outside `rules/`**, so no session loads it and it carries no budget. One line per event, appended, never rewritten:

```
date | id | FAIL, RECALL, REWRITE or ? | project | what happened (≤ 140 chars, no `|`) | seen by
```

- `FAIL` — the error happened with the lesson loaded. `RECALL` — the lesson was applied and it paid. `REWRITE` — the lesson was reworded, split or merged (the count restarts here). `?` — cause not found: never guess.
- `seen by` — the session itself, another session, a fresh review, a user.
- A count is read from the register (FAILs since its latest `REWRITE`), never kept by hand. Three FAILs after a rewrite: the lesson changes nature (mechanize it, or split it by family), it is not reworded again.
- The register names projects: it is as personal as the store, never committed or synced anywhere public.

## Keep the store small (it costs context everywhere)

The store is loaded into every project, every session, so it must stay terse. The bound defaults to **4,000 bytes**, about as many characters in ASCII (set yours once with `LESSONS_BUDGET` in `settings.json` `env`, which reaches Claude's commands, not the user's own terminal) — the only target and a trigger to prune, not a capacity; the lesson count follows from it (~15 at the default), never a quota to fill, and never strip a lesson's exemplars to fit one more in ([why](https://github.com/christopherlouet/claude-base/blob/main/docs/recipes/personal-lessons-referential.md)). When it approaches the budget, propose pruning (merge near-duplicates, drop superseded lessons, move an exemplar's story to the register) rather than letting it grow. `claude-base lessons prune-check` reports `OVER` budget, `DUP:` for IDENTICAL lines only (section- and `[id]`-aware; near-duplicates are yours to spot, the store being in context), and `RECUR N:` for lessons still carrying a frozen marker.

## Boundaries

- **Personal only.** Lessons are the user's. **Never** write a lesson into a project repo, the foundation, or any committed file — only into `~/.claude/rules/lessons.md` (or a `lessons-*.md` sibling), and their history only into `~/.claude/lessons-history.md`.
- **No automation.** Capture is this in-conversation reflex; there is no background job and no model-spending hook. Bootstrapping from existing notes and pruning are user-invoked via `/lessons`.
