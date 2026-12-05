#!/usr/bin/env bash
# =============================================================================
# pre-commit-tests.sh — PreToolUse hook (Bash).
#
# Before a `git commit`, run the project's test suite and BLOCK the commit
# (exit 2) if it fails — the "tests must pass before commit" discipline.
# Extracted from an inline settings.json `bash -c` gate (which shipped with
# ZERO test coverage); behaviour preserved, with one latent typo fixed:
# the Husky-installed check tested a bogus path `.husky/_]` (missing space)
# instead of `.husky/_`.
#
# Detects the stack: npm test (package.json "test"), else pytest (pyproject),
# else go test (go.mod). No jq / not a `git commit` / SKIP_PRE_COMMIT_TESTS=1
# → no-op (exit 0). The git pre-commit hook and CI remain the backstops.
# Payload on STDIN as JSON (.tool_input.command).
# =============================================================================
set -u
# Un-export every name this hook assigns: one the caller's shell exports
# would carry the tool input into every program run here, and past 128 KB
# each exec fails (E2BIG). tests/hooks-exported-names.bats derives the list.
export -n BYPASS_HINT CMD NODE_RUN NPM_PLACEHOLDER _dir n rc 2>/dev/null || true

[ "${SKIP_PRE_COMMIT_TESTS:-0}" = "1" ] && exit 0
command -v jq >/dev/null 2>&1 || exit 0

CMD=$(cat | jq -r '.tool_input.command // empty' 2>/dev/null || true)
# Trigger detection lives in the harness-neutral core _policy-triggers.sh
# (specs/agnostic-core/ core/shell split; directly tested by
# tests/policy-triggers.bats). Missing core → no-op, matching this advisory
# gate's missing-jq philosophy (the git pre-commit hook and CI back it up).
_dir=$(cd "$(dirname "$0")" 2>/dev/null && pwd || true)
# shellcheck source=_policy-triggers.sh
if [ -n "$_dir" ] && [ -f "$_dir/_policy-triggers.sh" ]; then
  . "$_dir/_policy-triggers.sh"
else
  echo >&2 "[pre-commit-tests] policy core _policy-triggers.sh missing - pre-commit test gate DISABLED. Run 'claude-base update' to restore."
  exit 0
fi
# One time budget for the whole gate (_gate-budget.sh): it blocks with its own
# message when the budget runs out, before the hook timeout cuts it.
# Missing helper → unbounded, as before.
if [ -n "$_dir" ] && [ -f "$_dir/_gate-budget.sh" ]; then
  # shellcheck source=_gate-budget.sh
  . "$_dir/_gate-budget.sh"
else
  gate_budget_init() { :; }
  gate_run() { "$@"; }
  gate_run_tail() { local +x n="$1"; shift; "$@" 2>&1 | tail -"$n"; return "${PIPESTATUS[0]}"; }
  gate_block_if_timed_out() { :; }
fi
# The project's own Node (_node-runtime.sh): missing helper → inherited Node.
if [ -n "$_dir" ] && [ -f "$_dir/_node-runtime.sh" ]; then
  # shellcheck source=_node-runtime.sh
  . "$_dir/_node-runtime.sh"
else
  node_runtime_select() { NODE_RUN=(); return 0; }
fi
BYPASS_HINT="(Bypass: set SKIP_PRE_COMMIT_TESTS=1 in the environment Claude Code runs in; a prefix on the command does not reach this hook.)"
is_git_commit_command "$CMD" || exit 0
# Claude Code feeds a blocking hook's STDERR back and drops its stdout: all the
# gate prints goes there, or a red suite blocks with "No stderr output".
exec 1>&2
gate_budget_init

# Husky (JS): if configured but not installed, try to repair so the project's
# own git hooks still run. Best-effort — never fatal.
if [ -f package.json ] && grep -q "husky" package.json; then
  if [ ! -d node_modules/husky ] && [ ! -d .husky/_ ]; then
    echo "[WARN] Husky configured but not installed. Installing..."
    gate_run npm install --silent >/dev/null 2>&1 < /dev/null || true
    # `husky install`, not bare `husky`: v9 only deprecates it, while v8 run
    # with no command prints its help and exits 0 having wired nothing.
    # `--no`: if npm install failed, npx must not fetch husky@latest instead.
    gate_run npx --no husky install >/dev/null 2>&1 < /dev/null || true
    [ ! -d node_modules/husky ] && echo "[WARN] Husky cannot be installed. Tests run manually."
  fi
fi

# Run the stack's test suite; block on failure (checked via PIPESTATUS so the
# `| tail` does not mask the real exit status).
#
# `npm init -y` writes a test script that ALWAYS exits 1. It is no npm suite,
# not a red one: running it refused every commit of a fresh project. It means
# "no NPM suite" only — a Python or Go project often carries a package.json
# just for husky, so the pytest / go test checks below still run. Exact match,
# and only when no pretest/posttest makes `npm test` a real suite anyway.
NPM_PLACEHOLDER=0
if [ -f package.json ] && [ "$(jq -r 'if (.scripts.pretest // .scripts.posttest) then "" else (.scripts.test // "") end' package.json 2>/dev/null)" = 'echo "Error: no test specified" && exit 1' ]; then
  NPM_PLACEHOLDER=1
  echo "[pre-commit-tests] npm test skipped: package.json test script is npm's placeholder. Replace it with a real test command to enable this gate."
fi

if [ "$NPM_PLACEHOLDER" = 0 ] && [ -f package.json ] && grep -q '"test"' package.json; then
  if node_runtime_select pre-commit-tests; then
    echo "Running tests before commit..."
    gate_run_tail 20 ${NODE_RUN[@]+"${NODE_RUN[@]}"} npm test
    rc=$?; gate_block_if_timed_out "$rc" "pre-commit-tests"
    [ "$rc" -ne 0 ] && { echo "BLOCKED: Tests failed. Fix before committing. $BYPASS_HINT"; exit 2; }
  fi
elif [ -f pyproject.toml ] && command -v pytest >/dev/null 2>&1; then
  echo "Running tests before commit..."
  gate_run_tail 20 pytest --tb=short -q
  rc=$?; gate_block_if_timed_out "$rc" "pre-commit-tests"
  [ "$rc" -ne 0 ] && { echo "BLOCKED: Tests failed. Fix before committing. $BYPASS_HINT"; exit 2; }
elif [ -f go.mod ] && command -v go >/dev/null 2>&1; then
  echo "Running tests before commit..."
  gate_run_tail 20 go test ./...
  rc=$?; gate_block_if_timed_out "$rc" "pre-commit-tests"
  [ "$rc" -ne 0 ] && { echo "BLOCKED: Tests failed. Fix before committing. $BYPASS_HINT"; exit 2; }
fi

exit 0
