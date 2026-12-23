# Portability Map — scripts/hooks/ classification

> P3 record (US-5). Drift-guarded by `tests/policy-structure.bats`: every
> `scripts/hooks/*.sh` must appear in the table below.

Classification values:
- **core** — pure policy lib, no harness plumbing, directly tested.
- **shell+core** — thin Claude Code shell over an extracted core.
- **shell-env** — thin shell whose remaining body is machine/environment work (stack detection, git state), not policy.
- **assistant-only** — Claude-Code-specific by nature (output-rewriter envelope, CLI probing, self-integrity, install plumbing); not extracted, keeps working as-is.

| File | Classification | Core / notes |
|------|----------------|--------------|
| `_core-helpers.sh` | core | `strip_msg_values` (single canonical copy) |
| `_policy-dangerous-commands.sh` | core | `validate_command` — 10 categories |
| `_policy-secrets.sh` | core | patterns + placeholder allowlist + gitleaks helper |
| `_policy-destructive-sql.sh` | core | command + migration variants (2 shells, 1 core) |
| `_policy-write-targets.sh` | core | write-target extraction |
| `_policy-triggers.sh` | core | commit/push/deploy trigger detection |
| `_policy-zsh-pipestatus.sh` | core | `shell_is_zsh` + `has_pipestatus_expansion` (quote/heredoc-aware lexer) |
| `_sensitive-paths.sh` | core | pre-existing: protected-config / secret-file classifiers |
| `_lessons-store.sh` | core | lessons store path + byte budget, shared with `scripts/lessons.sh` |
| `_vendor-precedence-hint.sh` | core | pre-existing: pure-shell vendor-skill detection |
| `_hook-helpers.sh` | assistant-only | rewriter sentinel/envelope helpers; re-exports the core strip for compat |
| `command-validator.sh` | shell+core | fail-closed on missing core |
| `secret-scan.sh` | shell+core | fail-open on missing core (missing-jq philosophy) |
| `destructive-ops.sh` | shell+core | fail-closed on missing core |
| `destructive-migration.sh` | shell+core | fail-open on missing core |
| `bash-write-guard.sh` | shell+core | env checks (existence/branch/tracked) stay in shell |
| `zsh-pipestatus-guard.sh` | shell+core | outer-shell choice (`CLAUDE_CODE_SHELL`/`SHELL`) stays in shell; fail-open on missing core |
| `pre-commit-tests.sh` | shell-env | trigger from core; body = run the stack's tests |
| `pre-push-ci.sh` | shell-env | trigger from core; body = run the stack's local CI |
| `pre-deploy-build.sh` | shell-env | trigger from core; body = run the prod build |
| `main-branch-guard.sh` | shell-env | git-state guard (branch creation); no pattern tables |
| `config-protection.sh` | shell+core | policy already lives in `_sensitive-paths.sh` |
| `lessons-budget-guard.sh` | shell+core | store + budget from `_lessons-store.sh`; payload sizing (jq) stays in shell; fail-open |
| `log-event.sh` | assistant-only | lifecycle event log (harness event names and payload fields); writes a private per-user log |
| `prompt-context.sh` | assistant-only | context injection via the harness envelope; candidate for a later slice |
| `post-edit-typecheck-and-lint.sh` | assistant-only | output-rewriter envelope (CLI 2.1.121+) |
| `bash-output-filter.sh` | assistant-only | output-rewriter envelope |
| `check-cli-version.sh` | assistant-only | probes the `claude` binary, writes the rewriter sentinel |
| `base-integrity-check.sh` | assistant-only | foundation self-integrity (counters) |
| `substance-check.sh` | assistant-only | wrapper around `scripts/substance-check.sh` via the harness envelope |
| `setup-deps.sh` | assistant-only | install plumbing (deps; delegates the git wiring to `git-hooks-wire.sh`) |
| `git-hooks-wire.sh` | **portable** | pure git/shell: repairs a broken `core.hooksPath` so the committed `.husky/` runs. No harness envelope, no stdin, no exit-2 — any transport can call it verbatim, or a plain shell can |
| `_gate-budget.sh` | **portable** | sourced helper, pure shell: one time budget per blocking gate (`timeout`/`gtimeout` when present); no harness envelope, no stdin |
| `_node-runtime.sh` | **portable** | sourced helper, pure shell: runs a gate's npm checks on the project's own Node (`mise exec` when a mise config is present; skips them, with the reason, below `engines.node`); no harness envelope, no stdin |
| `scratchpad-check.sh` | assistant-only | reads the SessionStart payload (`scratchpad_dir`) to locate Claude Code's temp tree; the size/ownership scan itself is plain shell. Reports only, exit 0 always |

Content categories (context for a future emitter; measured 2026-07-17):
- **skills (53)** — SKILL.md open standard, near drop-in; ~10 carry slash-command cross-refs.
- **agents (44)** — clean bodies (0 slash refs); frontmatter fields are harness-specific (mapping work).
- **rules (32)** — 4 global (~14 KiB, fits a 32 KiB entry-file budget), 28 path-scoped (glob activation has no native equivalent elsewhere).
- **commands (106)** — hardest: 432 internal slash cross-refs; other harnesses converge on skills instead.
- **CLAUDE.md** — ~60% harness-specific; conventions/secrets/anti-patterns sections port cleanly.
