---
sidebar_position: 14
title: "Hooks (Claude Code 2.1+)"
description: "The project includes automatic hooks in `.claude/settings.json`:"
tags:
  - "reference"
---

<!-- Auto-generated from docs/ - DO NOT EDIT -->

# Hooks (Claude Code 2.1+)

The project includes automatic hooks in `.claude/settings.json`:

## Available Hook Events

| Event | Type | Description |
|-------|------|-------------|
| `SessionStart` | command | Triggered at session startup (matchers: `startup`, `resume`, `clear`, `compact`) |
| `UserPromptSubmit` | command | When the user submits a prompt (validation, additional context) |
| `PreToolUse` | command/prompt | Before tool execution (matcher: `Edit\|Write`, `Bash`) |
| `PreSkillShellCommand` | command | Before shell that a skill or command injects as it loads. Can block, not rewrite. `PreToolUse` does not fire for these commands (CLI 2.1.332+; an older CLI shows a warning at session start for the unknown event) |
| `UserPromptExpansion` | command/prompt | When a typed command expands into a prompt, before Claude sees it |
| `PermissionRequest` | command/prompt | When a permission dialog is shown |
| `PostToolUse` | command | After successful tool execution |
| `PostToolUseFailure` | command | After a tool failure |
| `PostToolBatch` | command | After a batch of parallel tool calls resolves, before the next model call |
| `SubagentStart` | command | Sub-agent startup |
| `SubagentStop` | command/prompt | End of sub-agent execution |
| `Stop` | command/prompt | When Claude finishes responding |
| `StopFailure` | command | When a turn ends on an API error (rate limit, auth failure) — CLI 2.1.78+ |
| `Interrupt` | command | When a turn is interrupted; the matcher tells `user`, `session` and `system` apart. Output is ignored (CLI 2.1.335+) |
| `Setup` | command | Project initialization (`init`) and maintenance (`maintenance`) |
| `Notification` | command | Notifications (`permission_prompt`, `idle_prompt`, `auth_success`, `elicitation_dialog`) |
| `PreCompact` | command | Before context compaction (matchers: `manual`, `auto`) |
| `PostCompact` | command | After context compaction |
| `SessionEnd` | command | End of session |
| `TeammateIdle` | command | When a teammate agent becomes idle (Agent Teams) |
| `TaskCreated` | command | When a task is created via `TaskCreate` (CLI 2.1.84+) |
| `TaskCompleted` | command | When a task is marked completed |
| `WorktreeCreate` | http | Hook `type: "http"` invoked on worktree creation, must return `hookSpecificOutput.worktreePath` (CLI 2.1.84+) |
| `WorktreeRemove` | command | When a worktree that a `WorktreeCreate` hook created is being removed |
| `InstructionsLoaded` | command | When CLAUDE.md and rules are loaded |
| `Elicitation` | command | When an MCP server requests structured input |
| `ElicitationResult` | command | When the user responds to an MCP Elicitation |
| `PermissionDenied` | command | After a permission denial by the auto mode classifier. Return `{retry: true}` to retry |
| `ConfigChange` | command | When a configuration file changes during a session. Can block the reload |
| `PreModelSwitch` / `PostModelSwitch` | command | Before and after the session's model changes; they receive `from_model` and `to_model`. `PreModelSwitch` can block the switch |
| `CwdChanged` | command | When the working directory changes |
| `DirectoryAdded` | command | After `/add-dir` (or the SDK `register_repo_root`) registers a new working directory mid-session (CLI 2.1.219+) |
| `FileChanged` | command | When a file is modified |
| `MessageDisplay` | command | Lets a hook transform or hide assistant message text as it is displayed (CLI 2.1.152+) |

### Matcher syntax — exact match on hyphenated identifiers (CLI 2.1.195, June 2026)

A `matcher` with a hyphenated identifier (e.g. an agent `code-reviewer`, a tool `mcp__brave-search`) now **exact-matches** — it previously substring-matched, which could fire unintentionally. To match all tools from a hyphenated MCP server, use an explicit pattern: `mcp__brave-search__.*`. This repo's own matchers (`Edit|Write|Bash|MultiEdit|NotebookEdit` + event names) contain no hyphens, so they are unaffected — but a downstream project matching hyphenated agent/MCP names should use the `.*` form.

### What a `Bash` matcher covers

| Where the shell command comes from | `PreToolUse` with a `Bash` matcher |
|---|---|
| The Bash tool | runs |
| The Monitor tool | runs (CLI 2.1.314+); it can deny or ask, not allow or rewrite |
| A skill or command that injects it as it loads | **does not run**: wire the guard on `PreSkillShellCommand` too |

Measured on 2026-12-22 (CLI 2.1.356) with a hook that refuses one word. The foundation wires the
command validator, the destructive-ops guard and the Bash-write guard on both events. A project
installed earlier gets the second one with `claude-base update --settings --hook-scripts`; `doctor`
and `update` report `hook-skill-shell` until then.

### Input fields added recently

`model` and `context_window.context_window_size` on tool, permission and Stop events (CLI 2.1.345+);
`attachments` on `UserPromptSubmit` (CLI 2.1.348+).

## Hook Types

| Type | Description |
|------|-------------|
| `command` | Executes a bash script (deterministic, fast) |
| `prompt` | Evaluated via a Haiku LLM (contextual, intelligent) - for `Stop`, `SubagentStop`, `PreToolUse` |
| `http` | Sends a JSON POST to a URL (external webhook) - CLI 2.1.70+ |
| `mcp_tool` | Calls a tool of a connected MCP server |
| `agent` | Evaluated by a sub-agent |

## Hook Properties

| Property | Description |
|-----------|-------------|
| `async` | `true` to run in the background without blocking (CLI 2.1.70+) |
| `timeout` | Timeout in **seconds** (not milliseconds: measured, `timeout: 3` lets a 1 s hook finish and `timeout: 2` cuts a 4 s one). A `PreToolUse` guard that times out **does not block** unless it carries `onFailure: "block"` (below). Give blocking guards a wide budget either way (the foundation uses 30 s, 1800 s for test/CI gates): without `block` a cut guard is a silent bypass, with it a cut guard refuses a legitimate call. `tests/settings-guards.bats` enforces both. Not enforced on `async: true` command hooks |
| `onFailure` | `"block"` or `"continue"` (default), on `command` and `http` hooks, Claude Code **2.1.295+** (`mcp_tool` hooks: 2.1.328+). With `"block"`, a hook that cannot start, times out, exits with a code other than 0 or 2, or returns invalid JSON blocks the action instead of letting it through; no effect on `async`, `Stop` and `SubagentStop` hooks. Every foundation `PreToolUse` guard carries `"block"`, so a guard that crashes, is cut or is missing fails closed, except the zsh PIPESTATUS guard: a correctness check, it carries an explicit `"continue"` so its failure never refuses every Bash call (`tests/settings-guards.bats` lists the exceptions); its deliberate fail-open paths (no `jq`, a missing policy core) exit 0 and are unchanged. An older CLI ignores the field (measured on 2.1.292). ⚠️ Any other value (`"ignore"`, which pre-#587 installs carry) on one `PreToolUse` hook **silently disables every `PreToolUse` guard** (measured 2026-10-17 on 2.1.302); `claude-base doctor` reports it as `hook-onfailure-invalid` |
| `if` | Activation condition using permission rules syntax (CLI 2.1.90+) |
| `additionalContext` | Additional context string injected into the PreToolUse hook (CLI 2.1.110+) |

### `defer` permission (PreToolUse)

PreToolUse hooks can return `"defer"` as a permission decision. The headless session pauses at the tool call and can resume with `-p --resume` to re-evaluate the hook. Useful for CI/CD workflows requiring human approval.

### MCP transient retry (CLI 2.1.128+)

When a hook interacts with an MCP server, transient connection failures are auto-retried by the runtime. Hook authors do not need to wrap MCP calls in custom retry logic for transient cases (the typical "server momentarily unavailable" pattern). Permanent failures are not retried.

### `terminalSequence` field (CLI 2.1.141+)

Hook JSON output gained a `terminalSequence` field that emits raw terminal escape sequences — desktop notifications, window-title updates, and the bell — without requiring a controlling terminal. Useful for background or daemonized hooks that want to surface status outside the Claude Code TUI. See the [upstream changelog](https://code.claude.com/docs/en/changelog) for the exact escape codes accepted.

The exact retry bound and the failure-classification heuristics are tuned upstream and may evolve between releases — refer to the [Claude Code changelog](https://github.com/anthropics/claude-code/blob/main/CHANGELOG.md) for the canonical behavior at the version you target.

## Configured Hooks

| Hook | Trigger | Action |
|------|-------------|--------|
| **Session info** | SessionStart (startup) | Displays project information at startup |
| **Check node_modules** | SessionStart (startup) | Checks that node_modules exists if package.json is present |
| **Git hooks wiring** | SessionStart | Repairs a broken `core.hooksPath` so the committed `.husky/` pre-commit (the counts self-heal) actually runs. Covers the two breakages that happen *after* init and so escape `setup-deps.sh`: a **fresh clone** (local config is not cloned, `.husky/` arrives without its wiring) and a **repo rename** (a stale absolute path silently disables every hook). An absolute path that still points at the repo's own `.husky` is made relative before the next rename can break it — only when `.husky` is tracked, since the config is shared by linked worktrees and an untracked target would be missing there. Silent unless it repairs, and it never takes over any other `hooksPath` that points somewhere real — a `.githooks`, a shared hooks dir, a `~` / `~user/` / `%(prefix)/` path is left alone, and so is a working global or system value — with one info line, since this repo's `.husky` hooks then do not run. It reads the value git uses, from every config layer, and repairs a per-worktree (`config.worktree`) value where it lives (`scripts/hooks/git-hooks-wire.sh`) |
| **Scratchpad size** | SessionStart | Claude Code gives every session a temp dir (its scratchpad) and **nothing removes it when the session ends**; where `/tmp` is a tmpfs that is RAM (measured 2026-09-24: one session left 4 GB of `node_modules` there and the OOM killer ended another session). When the whole tree passes `CLAUDE_BASE_SCRATCH_WARN_MB` (default 1024) it prints the total, the three largest other sessions with their rebuildable dirs, and a tmpfs note; it always reports files you do not own (a `docker run -v` without `--user`). A scan that outlives its budget (`CLAUDE_BASE_SCRATCH_SCAN_SECONDS`, default 5, where `timeout` exists) is reported as too large to measure, never skipped. Runs on `startup` only, not on each compaction. **Reports only, never deletes.** To move the tree to disk, set `CLAUDE_CODE_TMPDIR` in `~/.claude/settings.json` `env` — project-level `env` cannot set it since Claude Code 2.1.251 (`scripts/hooks/scratchpad-check.sh`) |
| **Main protection** | PreToolUse (Edit/Write) | Keeps edits off main/master by auto-creating a `feature/auto-<timestamp>` branch first — or switching to today's auto branch when it still points at the current commit, so a day of edits leaves one branch, not one per write (a branch with a commit of its own, or behind main, is never reused); `claude-base branches prune-auto` lists the auto branches already in main and, with `--apply`, deletes them after one confirmation per repository (never the current branch, a worktree's branch, or one whose upstream holds unmerged work); **blocks the edit** (exit 2) if the branch can't be created, instead of letting it land on main. Scoped to the **target path**: an edit aimed outside the working tree (a dotfile in `$HOME`, another project) is left alone, so it no longer strands an empty `feature/auto-…` behind it; so is a path git ignores (`git check-ignore`, existing or not), while a tracked file under an ignored pattern, a symlink, a path a negation (`!…`) un-ignores, a new file whose ignore rule already covers a force-added file (`git add -f`: `.claude/`, `*.md`, `docs/*.md`…; a negated `!logs/.gitkeep` does not count), or an unanswered git check still branches; an ignored path inside a nested repository is left alone like one outside — an unreadable target (no `jq`, no path) still guards. Disable with `ALLOW_MAIN_EDIT=1` (`scripts/hooks/main-branch-guard.sh`) |
| **Secrets detection** | PreToolUse (Write/Edit/MultiEdit) | Built-in zero-dependency scan blocks hardcoded provider secrets (AWS/Stripe/GitHub/Slack/Google/PEM) before writing; also runs gitleaks if installed. Placeholders ignored. Disable with `SKIP_SECRET_SCAN=1` (`scripts/hooks/secret-scan.sh`) |
| **Destructive migration** | PreToolUse (Write/Edit/MultiEdit) | Confirm+backup reminder before destructive DDL (DROP/TRUNCATE) in a migration file — closes the gap the Bash-only destructive guard misses. Disable with `SKIP_DESTRUCTIVE_CHECK=1` (`scripts/hooks/destructive-migration.sh`) |
| **Pre-commit tests** | PreToolUse (Bash git commit) | Runs the stack's test suite (npm/pytest/go) before a commit and **blocks (exit 2) on failure**; npm's `npm init -y` placeholder test script (always exits 1, no pretest/posttest) is skipped with a notice, not run, and the pytest / go test checks still run; detects/repairs Husky if needed. npm runs on the **project's own Node**: through `mise exec` when mise and a `mise.toml` / `.mise.toml` / `.tool-versions` are present (falling back, with a notice, if mise refuses an untrusted config); if the Node it can reach is still below `engines.node`, the npm suite is **skipped with the reason**, never run on the wrong runtime (`scripts/hooks/_node-runtime.sh`). Disable with `SKIP_PRE_COMMIT_TESTS=1` set in the environment Claude Code runs in (a prefix on the command does not reach the hook) (`scripts/hooks/pre-commit-tests.sh`) |
| **Local pre-push CI** | PreToolUse (Bash git push) | Lint + type-check + tests before push; npm's placeholder test script is skipped with a notice, and a package.json holding only that placeholder does not stop the Python / Go checks. npm runs on the project's own Node (mise, `engines.node`), as for the pre-commit tests above (`scripts/hooks/_node-runtime.sh`). It checks the session's directory only: a push that may leave from elsewhere (a `cd OTHER` or `pushd` step before it, `git -C OTHER push`, `--git-dir`, `GIT_DIR`) is not checked here, with a notice (a `cd` scoped to a subshell, a `$(...)` or a `cd sub … cd ..` round trip counts as leaving too); that repository's own hooks and CI check it, and the hook never runs code a command points it to before the command is approved. Disable with `SKIP_PRE_PUSH_CI=1` set in the environment Claude Code runs in (`scripts/hooks/pre-push-ci.sh`) |
| **Pre-deploy build** | PreToolUse (Bash deploy) | Runs the production build (`npm run build` / `go build`) before a deploy command and **blocks (exit 2) on failure** — including a broken Go build. Disable with `SKIP_PRE_DEPLOY_BUILD=1` (`scripts/hooks/pre-deploy-build.sh`) |
| **Destructive ops guard** | PreToolUse + PreSkillShellCommand (Bash) | Blocks destructive DB/filesystem ops — DROP/TRUNCATE, an unscoped `DELETE FROM` (no WHERE), wiping an uploads/media/storage tree, `prisma migrate reset`. Disable with `SKIP_DESTRUCTIVE_CHECK=1` (`scripts/hooks/destructive-ops.sh`) |
| **Command validator** | PreToolUse + PreSkillShellCommand (Bash) | Validates commands against 10 risk categories (fork bombs, pipe-to-shell, disk destruction, privilege escalation, deleting a whole home directory whether spelled as a path, `~` or `$HOME`, **`git --no-verify` / `commit -n` gate-bypass**, a forced `git push`, etc.). Disable all with `SKIP_COMMAND_VALIDATOR=1`, or just the no-verify block with `SKIP_NO_VERIFY_CHECK=1` |
| **Config protection** | PreToolUse (Edit/Write/MultiEdit) | Blocks modifying an *existing* linter/formatter config (`.eslintrc*`, `eslint.config.*`, `.prettierrc*`, `biome.json`, `ruff.toml`, `.markdownlint.*`) so a failing check is fixed in the code, not silenced. Creating a config is allowed; `pyproject.toml`/`tsconfig.json` and test fixtures are exempt. Disable with `SKIP_CONFIG_PROTECTION=1` |
| **Bash-write guard** | PreToolUse + PreSkillShellCommand (Bash) | The Bash-side complement to the guards above: blocks a Bash write (`>`, `>>`, `tee`, `sed -i`) whose target is an *existing* lint/format config, an *existing* secrets file (`.env`, `*.pem`, `*.key`, `credentials`, …), a *tracked* repo file while on `main`/`master`, or the personal lessons store `~/.claude/rules/lessons.md`, existing or not (resolved through `~`/`$HOME`, a preceding `cd`, or a copy into its directory, since a shell write cannot be measured against the store's budget before it runs — use Edit/Write; an interpreter's write is not seen) — closing the gap where a write routed through Bash escaped config-protection/secret-scan/main-branch-guard. New files, temp paths and `/dev/*` pass. Shares the config set via `_sensitive-paths.sh`. Disable with `SKIP_BASH_WRITE_GUARD=1` (or `ALLOW_MAIN_EDIT=1` for the on-main case) |
| **Lessons budget guard** | PreToolUse (Edit/Write/MultiEdit) | Refuses (exit 2) a write that takes the personal lessons store `~/.claude/rules/lessons.md` — loaded into every session — over `LESSONS_BUDGET` bytes (default 4000, the same resolution as `prune-check`, via `_lessons-store.sh`) **and** makes it grow: an over-budget capture must consolidate first (merge or drop a lesson). A write that keeps the size or shrinks it always passes, so a store already over budget can be pruned one edit at a time; a `(seen N times)` bump is growth like any other write. A recurrence goes to the history register `~/.claude/lessons-history.md`, outside `rules/`, never loaded and never measured. The store's size is `wc -c`; the change is computed from the payload (Write content; Edit with `replace_all`, an `old_string` not found literally counted as applied once; MultiEdit in sequence). Path-scoped `lessons-*.md` files carry no budget. Fails open without `jq` or on an invalid budget. Disable with `SKIP_LESSONS_BUDGET_GUARD=1` |
| **zsh PIPESTATUS guard** | PreToolUse (Bash) | Blocks a command that reads `PIPESTATUS` when the Bash tool runs it under zsh (`CLAUDE_CODE_SHELL`, else `SHELL`): zsh has no such array and expands it to an empty string with no error, so a failed pipe stage reads as success. The message points to zsh's `${pipestatus[1]}` (1-indexed), `bash -c '…'` or `set -o pipefail`. Only an expansion zsh performs counts: single quotes, `\$`, the bare word, comments and a quoted-delimiter heredoc body (`<<'EOF'`, writing a script) pass. Silent when the shell is bash. Fails open (`onFailure: "continue"`): a crash or a missing script lets the call through. Disable with `SKIP_ZSH_PIPESTATUS_GUARD=1` (`scripts/hooks/zsh-pipestatus-guard.sh`) |
| **Auto-format TS/JS** | PostToolUse (Edit/Write) | Prettier on TS/JS files |
| **Auto-format Python** | PostToolUse (Edit/Write) | Ruff/Black on .py files |
| **Auto-format Go** | PostToolUse (Edit/Write) | gofmt on .go files |
| **Auto-format Rust** | PostToolUse (Edit/Write) | rustfmt on .rs files |
| **Auto-format Dart** | PostToolUse (Edit/Write) | dart format on .dart files |
| **Auto-format Lua** | PostToolUse (Edit/Write) | stylua on .lua files |
| **Inline edit errors (output rewriter)** | PostToolUse (Edit/Write) | Runs tsc + eslint on edited TS/JS files and adds what they report on that file to Claude's context (`additionalContext`); the tool result is left untouched. Disable: `SKIP_INLINE_EDIT_ERRORS=1`. Replaces the former inline tsc + eslint blocks. |
| **Auto-install** | PostToolUse (Edit package.json) | npm/yarn/pnpm/bun install |
| **Auto-sync Python** | PostToolUse (Edit pyproject.toml) | uv sync or pip install |
| **Auto pub get** | PostToolUse (Edit pubspec.yaml) | flutter/dart pub get |
| **Auto go mod tidy** | PostToolUse (Edit go.mod) | go mod tidy |
| **Auto cargo check** | PostToolUse (Edit Cargo.toml) | cargo check |
| **Coverage check** | PostToolUse (Edit test files) | Checks test coverage |
| **Substance gate** | PostToolUse (Edit/Write/MultiEdit) | Advisory: runs `scripts/substance-check.sh` on the edited test/source file and surfaces hollow tests (no-assertion / always-true / skipped / empty) and implementation stubs (`not implemented`/`NotImplementedError`/`panic("TODO")`) that coverage % misses. Never blocks (exit 0 always). Disable: `SKIP_SUBSTANCE_CHECK=1` |
| **Base integrity check** (`base-integrity-check.sh`) | PostToolUse (Edit/Write/NotebookEdit) | Advisory, foundation-repo only: when the edited file lives in `.claude/skills`/`agents`/`commands`/`rules/` or is `.claude/settings.json`, runs `validate-counts.sh` in warning mode as a reminder to sync counters / catalog / SessionStart message. Never blocks. Disable: `SKIP_BASE_INTEGRITY=1` |
| **Setup init** | Setup (init) | Installs dependencies on first run |
| **Setup maintenance** | Setup (maintenance) | Periodic audit and updates |
| **Lifecycle logs** (`log-event.sh`) | Notification, SubagentStop, TeammateIdle, TaskCompleted, SessionEnd, PreCompact, PostCompact, InstructionsLoaded, Elicitation, ElicitationResult, PermissionDenied, UserPromptSubmit, PostToolUseFailure | One line per event in `~/.local/state/claude-base/<log>.log` (`$XDG_STATE_HOME` honoured, `CLAUDE_BASE_LOG_DIR` overrides), directory 700 and files 600. Records a tag, a UTC timestamp and named scalar fields only (`tool_name`, `notification_type`, `agent_type`, `reason`, `trigger`, `mcp_server_name`) — never the payload's text, so a refused command or a transcript path cannot land in a log. Replaces fourteen inline hooks that wrote to world-readable `/tmp` |
| **Prompt context injection** | UserPromptSubmit | Injects branch, modified files, LOC diff and `/assistant-auto` hint if no slash command (disable: `SKIP_PROMPT_CONTEXT=1`). Also injects a once-per-session **vendor-precedence** hint when a graduated vendor skill is installed (prefer it over the foundation pointer, vendor-precedence T3; pure-shell helper `_vendor-precedence-hint.sh`, disable: `SKIP_VENDOR_PRECEDENCE=1`) |
| **Check .env** | SessionStart | Checks that .env is in .gitignore |
| **Third-party hooks warning** | SessionStart | Warns if custom hooks are detected |
| **CLI version probe** | SessionStart | Probes Claude Code version for the output rewriter (requires 2.1.121+). Writes `/tmp/claude-rewriter-supported` (`1` or `0`) consumed by post-edit and bash-output rewriter hooks |

### Core/shell split (policy libs)

The guard hooks are split into a **harness-neutral policy core** and a thin
**Claude Code shell** (see `specs/agnostic-core/`): the decision logic (pattern
tables, verdicts) lives in sourceable `scripts/hooks/_core-helpers.sh` and
`scripts/hooks/_policy-*.sh` libs — plain string in, data verdict out (return
0 allow / 1 deny + reason on stdout) — while the hook script itself only reads
the stdin envelope and translates a deny into stderr + exit 2. The policy libs
are directly tested by `tests/policy-*.bats` (no envelope), the hook scripts by
their existing contract suites; `tests/policy-structure.bats` enforces the
split (core purity, thin shells, manifest closure) and
`specs/agnostic-core/portability-map.md` classifies every hook file. Do not
register a `_*.sh` lib in `settings.json` — they are not hooks.

## Git-native hooks (`.husky/`)

Distinct from the Claude Code hooks above (which live in `.claude/settings.json`):
these are standard **git** hooks, wired via `core.hooksPath=.husky`. They run for
**every** commit — by a human or an agent, in any tool — not only inside Claude
Code. `scripts/hooks/git-hooks-wire.sh` keeps `core.hooksPath` wired: on Setup
(via `setup-deps.sh`) **and on every SessionStart**, because the two ways the
wiring breaks — a fresh clone, which does not carry local config, and a repo
rename leaving a stale absolute path — both happen after init. An absolute path
that still resolves to this repo's `.husky` is rewritten to the relative `.husky`
too, so the next rename cannot break it — only when `.husky` is tracked, and
only from the main checkout, never from a linked worktree. The
config is shared by every linked worktree while a relative path resolves per
worktree: an untracked target would be missing there. Trade-off, as on a fresh
clone: a worktree on a branch without `.husky` then runs no hooks, where the
absolute value ran the main checkout's. The value judged is the one git
uses, resolved by git itself — local, per-worktree, global or system — and a
global or system value that points somewhere real is never overridden — it
prints one line saying the `.husky` hooks do not run here, and how to use them;
a `git -c` / `GIT_CONFIG_COUNT` value outranks every file, so it is not touched. It is
idempotent and otherwise silent unless it repairs — a repair is announced only
once git reads `.husky` back, and a warning names one it could not make (a value
from an `[include]`d file). A manual `git config core.hooksPath .husky` is no
longer needed after a clone; outside Claude Code, run the script directly.

| Hook | Action |
|------|--------|
| `pre-commit` → **counts self-heal** | When a commit stages a counted artifact (`.claude/{commands,agents,skills,rules,presets}/**`, `docs/**`, `specs/marketplace-audit/**`, the minimal manifest or `VERSION`), runs `scripts/sync-counts.sh`: regenerates the derived count files and `git add`s them, so a stale count can never reach CI. No-op (and node-free) for any other commit. Blocks only if counts drifted and regeneration is unavailable. Disable with `SKIP_COUNTS_SYNC=1`. |
| `pre-push` → **preflight** | Runs the foundation's own CI gates locally before a push (`scripts/preflight.sh --fast`: shellcheck · `validate-counts.sh` · `manifest-hooks-coverage`), so failures surface locally instead of post-push. Mirrors `ci.yml`; `scripts/preflight.sh --full` adds the complete bats suite. A gate whose tool is absent does not run: it prints `SKIPPED` on its own line and the run withholds the "all gates passed" line (non-blocking — CI's Linux job is authoritative). Bypass once with `SKIP_PREFLIGHT=1`. |

`scripts/sync-counts.sh` mirrors the CI **"Counts gate"**: it regenerates and
stages the same derived path set the CI diffs (`counts.json`, `README.md`,
`CLAUDE.md`, `docs/`, `website/docs/`, the Docusaurus config). `--check` runs the
read-only `validate-counts.sh` instead (no regeneration, no staging).

## Output rewriter (CLI 2.1.121+)

Three coordinated hooks that tighten Claude's feedback loop on PostToolUse Bash and Edit/Write events. A replacement (`hookSpecificOutput.updatedToolOutput`) must match the tool's own result shape — Claude Code drops a mismatch **without an error**. Measured: for Bash, the object `{stdout, stderr, interrupted, isImage, noOutputExpected}` replaces the output and a string is ignored; Edit/Write return a structured object with no text field, so a hook ADDS to them through `additionalContext` instead.

| Hook | Event | Role |
|------|-------|------|
| `check-cli-version.sh` | SessionStart | Probes `claude --version` and writes `/tmp/claude-rewriter-supported` (`1` if >= 2.1.121, `0` otherwise). On unsupported CLI, prints a one-line notice. |
| `bash-output-filter.sh` | PostToolUse (Bash) | Trims allowlisted noisy command outputs (`npm`/`pnpm`/`yarn`/`bun` install/audit/test/build, `pytest`, `go test`/`build`, `cargo build`/`test`/`check`) to actionable lines. Outputs below 30 lines pass through unchanged. Reads stdout and stderr together and puts the digest in `stdout` (stderr emptied, the flags kept), inside Bash's own result object; it fires only on success, since a failed command emits `PostToolUseFailure` instead. |
| `post-edit-typecheck-and-lint.sh` | PostToolUse (Edit\\|Write) | Replaces the former inline tsc + eslint blocks. Runs `tsc --noEmit` (TS/TSX) + `eslint` (TS/TSX/JS/JSX), grep filters for the just-edited file, adds the errors to Claude's context (`additionalContext`) in delimited sections. The tool result itself is left untouched. Status stays SUCCESS. |

The Bash filter bails out silently if the sentinel reports unsupported (only `updatedToolOutput` needs it), and every hook does if `jq` is absent or its opt-out env var is set. A digest ends with a line saying how many lines it kept and how to see everything; a digest that would keep nothing is not applied, so the output passes unchanged. The Bash filter and inline-edit hook share the helpers in `_hook-helpers.sh` (sourced, not registered).

Migration path: existing projects must run `claude-base update -f --all <project>` to get the consolidated `.claude/settings.json`. If only `--hook-scripts` ran, `post-edit-typecheck-and-lint.sh` will detect the legacy state at runtime (old `npx tsc --noEmit` references in `.claude/settings.json`) and emit a one-line notice once per session.

## Hook Environment Variables

| Variable | Usage |
|----------|-------|
| `ALLOW_MAIN_EDIT=1` | Disable main branch protection |
| `SKIP_PRE_COMMIT_TESTS=1` | Disable pre-commit tests |
| `SKIP_COUNTS_SYNC=1` | Disable the git pre-commit counts self-heal (`.husky/pre-commit`) |
| `SKIP_PREFLIGHT=1` | Skip the git pre-push foundation gates (`.husky/pre-push` → `scripts/preflight.sh`) |
| `SKIP_COMMAND_VALIDATOR=1` | Disable ALL command security validation (every category) |
| `SKIP_NO_VERIFY_CHECK=1` | Disable ONLY the `git --no-verify`/`-n` gate-bypass block (keeps the other 8 categories active) |
| `SKIP_CONFIG_PROTECTION=1` | Disable the linter/formatter config-protection hook |
| `SKIP_LESSONS_BUDGET_GUARD=1` | Disable the lessons budget guard (an over-budget growth of `~/.claude/rules/lessons.md`) |
| `SKIP_SECRET_SCAN=1` | Disable the built-in hardcoded-secret scan (`scripts/hooks/secret-scan.sh`) |
| `SKIP_SUBSTANCE_CHECK=1` | Disable the substance gate (advisory hollow-test / stub detector) |
| `SKIP_PRE_PUSH_CI=1` | Disable local pre-push CI check |
| `CLAUDE_BASE_GATE_SECONDS=N` | Time budget, shared across all steps, of each blocking gate (pre-commit tests, pre-push CI, pre-deploy build); default 1500, below their 1800 s hook timeout. When it runs out the gate **blocks** (exit 2) with its own message, before the hook timeout cuts it (a cut gate lets the action through on a CLI older than 2.1.295, and is refused with a generic harness error from 2.1.295 under `onFailure: "block"`). Needs `timeout` or `gtimeout`; without either the gate runs unbounded (`scripts/hooks/_gate-budget.sh`) |
| `SKIP_DESTRUCTIVE_CHECK=1` | Disable destructive operations protection |
| `SKIP_PROMPT_CONTEXT=1` | Disable repo context injection on free-form prompts |
| `SKIP_VENDOR_PRECEDENCE=1` | Disable the once-per-session installed-vendor precedence hint |
| `SKIP_BASH_OUTPUT_FILTER=1` | Disable the Bash output filter (output rewriter) |
| `SKIP_INLINE_EDIT_ERRORS=1` | Disable the inline edit errors hook (output rewriter) |
| `BASH_OUTPUT_FILTER_VERBOSE=1` | Keep both filtered and original views in the rewritten output |
| `BASH_OUTPUT_FILTER_THRESHOLD=<N>` | Override the noise threshold (default 30 lines) below which Bash outputs pass through unchanged |
| `HOOK_REWRITER_SENTINEL=<path>` | Override the capability sentinel path (default `/tmp/claude-rewriter-supported`). Used by tests to isolate parallel runs under `$BATS_TEST_TMPDIR` |
| `HOOK_REWRITER_METRIC_LOG=<path>` | Override the bash filter metric log path (default `~/.local/state/claude-base/rewriter.log`, created 600: it holds the start of each command). Same testing rationale |
| `HOOK_LEGACY_NOTICE_SENTINEL=<path>` | Override the legacy notice sentinel base path (default `/tmp/claude-base-legacy-warned`, suffixed with `.PPID`). Same testing rationale |

## Log Files

The lifecycle logging hooks (`log-event.sh`) and the output rewriter append to
`~/.local/state/claude-base/` (`$XDG_STATE_HOME/claude-base/` when set; override with
`CLAUDE_BASE_LOG_DIR`). The directory is 700 and each file 600. A line holds a UTC
timestamp, a tag and named scalar fields, never the payload's text. Earlier versions
wrote `/tmp/claude-*.log`, readable by every account on the machine: delete those.

| File | Content |
|---------|---------|
| `sessions.log` | Instructions loaded, compaction (`trigger`), end of session (`reason`), tasks completed |
| `agents.log` | Sub-agent stops (`agent_type`) and idle teammates |
| `notifications.log` | Permission prompts and user waits (`notification_type`) |
| `mcp.log` | MCP Elicitation requests and results (`mcp_server_name`) |
| `permissions.log` | Permissions denied by the auto mode classifier (`tool_name`) |
| `prompts.log` | User prompt submissions (timestamps only) |
| `failures.log` | Tool failures (`tool_name`) |
| `rewriter.log` | Output rewriter activity (start of the command, original / filtered line counts) |
