# Personal cross-project lessons referential

A **personal memory of lessons** that carries across **all your projects** (and machines), so you never repeat the same mistake from scratch. It is yours: claude-base ships the *mechanism*, never your lessons.

> Mechanism: the [`self-improvement`](../../.claude/rules/self-improvement.md) rule (the capture reflex) + the [`/lessons`](../../.claude/commands/lessons.md) command. The lessons themselves live only in your home directory.

## How it works

- **The store** is `~/.claude/rules/lessons.md`, loaded everywhere (a lesson that only matters for one kind of file can live in a [path-scoped sibling](#lessons-for-one-kind-of-file-path-scoped) instead). It is created the first time you confirm a lesson. Each lesson is a one-line `- ` bullet, optionally grouped under a `## Topic` heading so the file stays readable as it grows.
- **Recall is automatic.** Claude Code loads everything under `~/.claude/rules/` into *every* project session, so a lesson you confirm once is in context everywhere — no import, no command. One exception: when `CLAUDE_CONFIG_DIR` is set, Claude Code (since 2.1.347) no longer loads the instructions under `~/.claude/`, lessons included. To keep them, link the `rules` folder of that config directory to `~/.claude/rules`.
- **Capture is a human-gated reflex.** After a genuinely instructive moment (a fix that took several attempts, an explicit correction from you, a non-obvious root cause), the assistant proposes **one** short, generalized, sanitized lesson and asks you to keep / edit / discard it. Nothing is stored without your confirmation.
- **Recurring mistakes are recorded, not duplicated.** If the same lesson comes up again, you are offered one line in the [history register](#the-history-register) naming the lesson's `[id]`, instead of a second copy in the store.
- **It stays small.** The store is loaded into every session, so it is bounded — **4,000 characters** by default, yours to set — see [Why the bound is a character count](#why-the-bound-is-a-character-count) below. When it fills up, you are prompted to prune (`/lessons --prune` reports over-budget, duplicate lessons and reused ids).

## Why the bound is a character count

The cost is context, so **characters are the bound** and the lesson count is a *consequence* of it —
never a second target, and never a quota to fill.

A lesson that actually fires carries a one-line principle **plus the two or three exemplars that make
it recognizable in the moment**. Measured on a real store after three months of use, that averages
~260 characters, and a lesson that recurs grows longer than one that does not: each recurrence
used to add an exemplar. So the default of **4,000 characters holds roughly 15 lessons**.

Compressing below that to fit more in is a false economy: the exemplars are precisely what let you
recognize the trap when you are in it. A store of twenty abstract one-liners costs the same context
and fires less often.

**The bound is a trigger, not a capacity.** Reaching it means "prune now", so pick a value your
store can sit under between pruning passes. A bound that is over budget every day gets ignored, and
then it protects nothing. Set yours once in `~/.claude/settings.json`:

```json
{ "env": { "LESSONS_BUDGET": "6800" } }
```

That `env` block reaches only the processes Claude Code starts, so `/lessons --prune` and any
`prune-check` Claude runs use it, but your own terminal does not. For a manual run, also
`export LESSONS_BUDGET=6800` in your shell profile, or pass the budget as an argument (which always
wins): `claude-base lessons prune-check ~/.claude/rules/lessons.md 6800`. The check counts bytes, which
matches characters for mostly-ASCII text.

> **Where the numbers come from.** The first bound, ~2,000, was borrowed from Hermes (~2,200) and
> never measured against a Claude Code store. It was first paired with "~15–20 lessons", which
> needed 100–133 chars per lesson (corrected 2026-08-25 to 8–13). The one real store then stayed
> over it through two pruning passes and settled at ~5,200 characters for 17 lessons. The default
> moved to 4,000 in 2026-09. It is still a starting point, not an optimum: whether a lesson in
> context actually changes behaviour is the open measurement.

## The history register

The store holds the rule and the one or two exemplars that make it recognizable. What happened each
time a lesson came back goes to a second file, `~/.claude/lessons-history.md`. It sits **outside
`rules/`**, so no session loads it, and no budget applies to it. One line per event, appended:

```
2026-12-05 | empty-check | FAIL | <project> | a head cut the list to 10 lines, "no link found" was concluded | next session
```

| Field | Values |
|-------|--------|
| date | ISO, `YYYY-MM-DD` |
| id | the lesson's `[id]` in the store, without the brackets |
| kind | `FAIL` (the error happened with the lesson loaded), `RECALL` (the lesson was applied and paid), `REWRITE` (reworded, split or merged: the count restarts), `?` (cause not found: never guessed) |
| project | where it happened |
| what | 140 characters at most, no `|` (it is the separator) |
| seen by | the session itself, another session, a fresh review, the user |

**Why a register and not a counter.** A `(seen N times)` marker lived in the store. Read back over
three months on a real store, it had four defects:

- it mixed failures and recalls, so no threshold on it meant anything;
- a merge of two lessons erased their counts;
- the cause of a bump could not be found again a few weeks later, for about one bump in three;
- two sessions bumping the same line raced, and one worked from a stale copy.

On top of that, the budget guard let a bump through but refused a new line. That steered a
recurrence into the biggest lesson that looked alike, instead of a precise new lesson. An
appended line fixes all four, and the guard no longer offers that shortcut.

**Reading it.** Count the `FAIL` lines for an id since its latest `REWRITE` line. Three of
them means the text does not change behaviour: mechanize the lesson (a hook, a test, a skill step),
or split it by family of error. Do not reword it again. `RECALL` lines with no `FAIL` mean it
works. A lesson with neither for a long time is a candidate for review, not for deletion. Its age
proves nothing.

**Ids.** Each lesson in the store starts with a short, stable `[id]` (`- [empty-check] WHEN a check
answers NOTHING…`), unique across the store and its path-scoped siblings, and never reused. A store
that still carries `(seen N times)` markers keeps them as frozen history. To move to the register,
write one line per marked lesson with `?` as kind and the old count in `what`, then drop the marker.
Do it in a single Write that adds the ids and drops the markers: a marker (~16 bytes) pays for an
id, but a store with many unmarked lessons still grows by the ids' size. If that takes it over
budget, the ids are the cost of the format: raise `LESSONS_BUDGET` by that much, once, and write
down why. `prune-check` reports an id used twice as `DUPID:`.

The register names projects and incidents, so it is as personal as the store: never commit it, and
sync it only somewhere private.

## The bound refuses an over-budget write

Reporting `OVER` was not enough: nothing refused the next append, so the one real store drifted
past its bound between every pruning pass. In a project set up with claude-base, two guards now
hold it:

- **lessons-budget-guard** refuses an Edit, Write or MultiEdit that takes `~/.claude/rules/lessons.md`
  over the budget **and** makes it grow. The capture then has to make room first: merge two
  lessons or drop a superseded one. A write that keeps the size or shrinks it always passes, so a
  store already over budget can be pruned one edit at a time. A `(seen N times)` bump is growth
  like any other write: a recurrence goes to the [history register](#the-history-register),
  which neither guard measures.
- **bash-write-guard** refuses the shell writes to the store it can see: a redirect, `tee`,
  `sed -i`, `cp`/`mv`/`install` or `dd of=` onto the store's path, by any spelling of `~` or
  `$HOME`, relative after a `cd`, or a copy of a `lessons.md` into its directory. A shell write
  cannot be measured before it runs, so the store is written through Edit/Write only.

Both use the budget `prune-check` uses (`LESSONS_BUDGET`, else 4,000). Limits: they are project
hooks, so a session outside a claude-base project is not guarded, and a write by an interpreter
(`python -c "open(...)"`) is not seen, nor is a `~user/` spelling of the path.
`SKIP_LESSONS_BUDGET_GUARD=1` lifts the budget guard.

## Lessons for one kind of file (path-scoped)

A lesson about Terraform state does nothing in a Python service, yet the single store pays for it
in every session. Claude Code applies a rule's `paths:` frontmatter to user-level rules too, so such
a lesson can move to a sibling file that loads only when the session touches a matching file:

```markdown
---
paths:
  - "**/*.tf"
  - "**/*.tfvars"
---

# Lessons — terraform

- …
```

Save it as `~/.claude/rules/lessons-<topic>.md`. The patterns are relative to the session's main
working directory; the file loads on a Read, Write or Edit of a matching file (verified with two
fresh sessions: present after reading a `.tf`, absent after reading a `.txt`). Path-scoped files
carry no budget, since they are not in every session.

Two limits. A lesson triggered by an *action* (a commit, a command) rather than a file cannot be
scoped and stays in the main store. And a scoped file is not in context until it loads, so before
proposing a lesson, read the scoped files too: the recurrence check must see them.

## Privacy

- Lessons are **personal**. They are written only to `~/.claude/rules/lessons.md` and its `lessons-*.md` siblings — **never** into a project repo, the foundation, or any committed file.
- Every lesson is **sanitized** before it is written: project names, file paths, URLs, identifiers, and secrets are stripped. A lesson is a reusable *principle*, not an incident.
- If you sync the store (below), prefer a **private** destination.

## Starting from what you already learned (bootstrap)

If you used Claude Code before this feature, your past lessons already exist as per-project `feedback` memories. A one-time backfill proposes the general, recurring ones for promotion:

```
/lessons --bootstrap
```

It scans your existing per-project memories and proposes candidates (each generalized, sanitized, and confirmed by you). It is a one-off action you trigger — never a background job. A brand-new user simply starts on the reflex.

## Keeping it small (prune)

```
/lessons --prune
```

Reports whether the store is over budget and proposes merges (near-duplicates) and drops (superseded lessons); nothing deleted without your confirmation. The script's `DUP:` lines only catch IDENTICAL lessons; near-duplicates in different words are found by the assistant, which has the store in context.

## Syncing across machines (bring your own transport)

`~/.claude/` is local to each machine — Claude Code does not sync it. claude-base does **not** provide a sync service; the store is one file (plus any path-scoped siblings), so point any transport at it. Recommended, in order of fit:

| Transport | Cloud? | Repo? | Notes |
|-----------|--------|-------|-------|
| **Private git repo** (recommended) | optional | yes (private) | Versioned history of your lessons; free on GitHub/GitLab. Track only `~/.claude/rules/lessons*.md` (and any other files you want), keep the repo **private**. |
| **Syncthing** | no | no | Peer-to-peer folder sync between your machines, no cloud, no repo, encrypted in transit. Best fit for "private, multi-machine, no repo, no cloud". |
| **Cloud-drive folder** (iCloud / Dropbox / Drive) | yes | no | Simplest if you already use one; the provider handles conflicts. |

Whatever you choose, the store stays a few relocatable files — the transport owns conflict resolution. Because the file is append-mostly, conflicts are rare.

## When a lesson keeps recurring (opt-in hook)

A lesson that recurs while it is loaded is not short of words — prose did not move the model at
the moment of the slip. One such lesson ships as an **opt-in** mechanism instead: the
positive-control hook, which speaks right after a search or check answers "nothing" (empty, a bare
`0`, a short "OK / no … found") and asks for a known positive before trusting it. Measured on one
task: Haiku 0/15 → 3/5 with the hook, where the same lesson as a rule moved neither Haiku nor Opus;
on a month of real sessions it fires on ~1.5% of Bash calls, about a quarter of them noise
([findings](../../eval/rule-efficacy/FINDINGS.md)). It is not on by default for that reason.

To enable it for yourself, copy
[`positive-control.sh`](../../eval/rule-efficacy/tasks/blind-probe-hook/CANDIDATE/.claude/hooks/positive-control.sh)
to `~/.claude/hooks/` and register it in `~/.claude/settings.json`:

```json
{
  "hooks": {
    "PostToolUse": [
      { "matcher": "Bash",
        "hooks": [{ "type": "command", "command": "bash \"$HOME/.claude/hooks/positive-control.sh\"", "timeout": 5 }] }
    ]
  }
}
```

It is advisory (never blocks) and needs `jq`; `SKIP_POSITIVE_CONTROL=1` silences it.

## What this is NOT

- Not a community/shared lessons list — it is **personal**.
- Not a conversation-history search ("how did we do X last time").
- Not a background agent — capture is in-conversation, prune/bootstrap are commands you run.
- Not a replacement for Claude Code's native per-project memory or its consolidation (Auto Dream) — it adds the *cross-project* layer those don't provide.
