#!/usr/bin/env bash
# =============================================================================
# pre-push-ci.sh — PreToolUse hook (Bash).
#
# Runs the project's local CI (lint / type-check / tests, per detected stack)
# before a REAL `git push`, and blocks the push (exit 2) when it is red — a
# red push wastes a CI round-trip and, with required status checks, a merge
# slot. Extracted from the last big inline settings.json `bash -c` gate, which
# shipped with zero test coverage and fired on PAYLOADS: its whole-command
# `grep -q "git push"` ran the full local CI for
# `git commit -m "docs: explain the git push flow"` — and blocked the commit
# if CI was red. Now message values are stripped (shared helper) and
# `git push` must be in COMMAND position.
#
# Stacks: Node (package.json scripts: lint / typecheck / tsc / test),
# Python (ruff / mypy / pytest when present), Go (vet + test).
# Disable with SKIP_PRE_PUSH_CI=1.
# =============================================================================
set -u
# Un-export every name this hook assigns: one the caller's shell exports
# would carry the tool input into every program run here, and past 128 KB
# each exec fails (E2BIG). tests/hooks-exported-names.bats derives the list.
export -n CMD FAILED INPUT NODE_RUN NPM_PLACEHOLDER _base _dir _dirs _done _session _session_git _target _targets _top c d n rc root roots 2>/dev/null || true

[ "${SKIP_PRE_PUSH_CI:-0}" = "1" ] && exit 0
command -v jq >/dev/null 2>&1 || exit 0

INPUT=$(cat 2>/dev/null || true)
CMD=$(jq -r '.tool_input.command // empty' <<<"$INPUT" 2>/dev/null || true)
# The session's directory as Claude Code reports it; the hook's own cwd is the
# fallback. Only the base: the push may target another repo (below).
_base=$(jq -r '.cwd // empty' <<<"$INPUT" 2>/dev/null || true)
[ -z "$CMD" ] && exit 0

# Trigger detection (incl. the message-value strip so a payload NAMING
# "git push" never runs the full local CI) lives in the harness-neutral core
# _policy-triggers.sh (specs/agnostic-core/ core/shell split; directly tested
# by tests/policy-triggers.bats). Missing core → no-op: misses fail OPEN, the
# real CI still gates the branch.
_dir=$(cd "$(dirname "$0")" 2>/dev/null && pwd || true)
# shellcheck source=_policy-triggers.sh
if [ -n "$_dir" ] && [ -f "$_dir/_policy-triggers.sh" ]; then
  . "$_dir/_policy-triggers.sh"
else
  echo >&2 "[pre-push-ci] policy core _policy-triggers.sh missing - pre-push CI gate DISABLED. Run 'claude-base update' to restore."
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
is_git_push_command "$CMD" || exit 0
# Check the repositories being PUSHED, not the session's directory: `cd X &&
# git push` and `git -C X push` push X, from the repository's top level. When
# the resolver cannot tell, or a core without it (older copy) is installed,
# the gate keeps its old behaviour: the session's directory.
declare -F git_push_target_dir >/dev/null 2>&1 \
  || git_push_target_dir() { return 1; }
if ! _targets=$(git_push_target_dir "$CMD" "${_base:-$PWD}"); then
  echo >&2 "[pre-push-ci] cannot tell which repository this push runs in (a variable, a heredoc, popd, a quoted path with a space...): checking the session's directory, as before."
  _targets=${_base:-$PWD}
fi
# Claude Code feeds a blocking hook's STDERR back and drops its stdout: all the
# gate prints goes there, or a red push blocks with "No stderr output".
exec 1>&2
gate_budget_init

run_local_ci() {
echo "=== Pre-push CI check: $PWD ==="

# `npm init -y` writes a test script that ALWAYS exits 1 — no npm suite, not a
# red one: running it refused every push of a fresh project. It means "no NPM
# suite" only: a package.json holding nothing else (husky in a Python or Go
# repo) does not claim the project, so the Python / Go checks still run. Exact
# match, and only when no pretest/posttest makes `npm test` a real suite.
NPM_PLACEHOLDER=0
if [ -f package.json ] && [ "$(jq -r 'if (.scripts.pretest // .scripts.posttest) then "" else (.scripts.test // "") end' package.json 2>/dev/null)" = 'echo "Error: no test specified" && exit 1' ]; then
  NPM_PLACEHOLDER=1
  echo "[npm] tests skipped: package.json test script is npm's placeholder. Replace it with a real test command."
fi

if [ -f package.json ] && { grep -q '"lint"' package.json || grep -q '"typecheck"' package.json \
     || { [ -f tsconfig.json ] && [ -f node_modules/.bin/tsc ]; } \
     || { [ "$NPM_PLACEHOLDER" = 0 ] && grep -q '"test"' package.json; }; }; then
  if node_runtime_select pre-push-ci; then
    if grep -q '"lint"' package.json; then
      echo "[1/3] Lint..."
      gate_run_tail 5 ${NODE_RUN[@]+"${NODE_RUN[@]}"} npm run lint --silent
      rc=$?; gate_block_if_timed_out "$rc" "pre-push-ci"
      [ "$rc" -ne 0 ] && { echo "FAILED: Lint"; FAILED=1; }
    fi
    if grep -q '"typecheck"' package.json; then
      echo "[2/3] Type-check..."
      gate_run_tail 5 ${NODE_RUN[@]+"${NODE_RUN[@]}"} npm run typecheck --silent
      rc=$?; gate_block_if_timed_out "$rc" "pre-push-ci"
      [ "$rc" -ne 0 ] && { echo "FAILED: Type-check"; FAILED=1; }
    elif [ -f tsconfig.json ] && [ -f node_modules/.bin/tsc ]; then
      echo "[2/3] tsc --noEmit..."
      gate_run_tail 5 ${NODE_RUN[@]+"${NODE_RUN[@]}"} npx tsc --noEmit
      rc=$?; gate_block_if_timed_out "$rc" "pre-push-ci"
      [ "$rc" -ne 0 ] && { echo "FAILED: TypeScript"; FAILED=1; }
    fi
    if [ "$NPM_PLACEHOLDER" = 0 ] && grep -q '"test"' package.json; then
      echo "[3/3] Tests..."
      gate_run_tail 10 ${NODE_RUN[@]+"${NODE_RUN[@]}"} npm test --silent
      rc=$?; gate_block_if_timed_out "$rc" "pre-push-ci"
      [ "$rc" -ne 0 ] && { echo "FAILED: Tests"; FAILED=1; }
    fi
  fi
elif [ -f pyproject.toml ] || [ -f requirements.txt ]; then
  if command -v ruff >/dev/null 2>&1; then
    echo "[1/3] Ruff..."
    gate_run_tail 5 ruff check .
    rc=$?; gate_block_if_timed_out "$rc" "pre-push-ci"
    [ "$rc" -ne 0 ] && FAILED=1
  fi
  if command -v mypy >/dev/null 2>&1; then
    echo "[2/3] Mypy..."
    gate_run_tail 5 mypy . --ignore-missing-imports
    rc=$?; gate_block_if_timed_out "$rc" "pre-push-ci"
    [ "$rc" -ne 0 ] && FAILED=1
  fi
  if command -v pytest >/dev/null 2>&1; then
    echo "[3/3] Pytest..."
    gate_run_tail 10 pytest --tb=short -q
    rc=$?; gate_block_if_timed_out "$rc" "pre-push-ci"
    [ "$rc" -ne 0 ] && FAILED=1
  fi
elif [ -f go.mod ]; then
  echo "[1/2] Go vet..."
  gate_run_tail 5 go vet ./...
  rc=$?; gate_block_if_timed_out "$rc" "pre-push-ci"
  [ "$rc" -ne 0 ] && FAILED=1
  echo "[2/2] Go test..."
  gate_run_tail 10 go test ./...
  rc=$?; gate_block_if_timed_out "$rc" "pre-push-ci"
  [ "$rc" -ne 0 ] && FAILED=1
fi
}

# Where the suites run for a push from <dir>: <dir> itself when it holds a
# stack file (a monorepo's app/), and the repository's top level, since the
# push sends the whole repository. Physical paths, so one repository reached
# through a symlink runs once.
ci_dirs_for() {
  local +x d
  if [ -f "$1/package.json" ] || [ -f "$1/pyproject.toml" ] \
     || [ -f "$1/requirements.txt" ] || [ -f "$1/go.mod" ]; then
    (cd -P -- "$1" 2>/dev/null && pwd -P)
  fi
  d=$(git -C "$1" rev-parse --show-toplevel 2>/dev/null) || d=$1
  (cd -P -- "$d" 2>/dev/null && pwd -P)
}

# The repository's object store, shared by all its worktrees (physical).
git_common_dir() {
  local +x c
  c=$(git -C "$1" rev-parse --git-common-dir 2>/dev/null) || return 1
  case "$c" in /*) ;; *) c=$1/$c ;; esac
  (cd -P -- "$c" 2>/dev/null && pwd -P)
}

# The hook runs before the user approves the command, so the command's text
# must not pick which code runs: a repository is followed only when it is the
# session's repository (any of its worktrees) or lies under a root listed in
# PRE_PUSH_CI_TRUSTED_ROOTS (colon-separated, a leading ~ is HOME). A session
# directory that is no repository trusts nothing by itself. Any other target
# is checked in the session's directory, as before.
_session=$(cd -P -- "${_base:-$PWD}" 2>/dev/null && pwd -P) || _session=${_base:-$PWD}
_session_git=$(git_common_dir "$_session") || _session_git=""
is_trusted_dir() {
  local +x root roots=${PRE_PUSH_CI_TRUSTED_ROOTS:-}
  if [ -n "$_session_git" ] && [ "$(git_common_dir "$1")" = "$_session_git" ]; then
    return 0
  fi
  while IFS= read -r root; do
    # shellcheck disable=SC2088  # a literal ~ from the setting, expanded here
    case "$root" in "~") root=$HOME ;; "~/"*) root=$HOME/${root#"~/"} ;; esac
    [ -n "$root" ] || continue
    root=$(cd -P -- "$root" 2>/dev/null && pwd -P) || continue
    case "$1/" in "${root%/}/"*) return 0 ;; esac
  done <<<"${roots//:/$'\n'}"
  return 1
}

FAILED=0
_done=""
# fds 3 and 4, not stdin: a test suite reading stdin would eat the lists.
while IFS= read -r _target <&3; do
  [ -n "$_target" ] || continue
  _dirs=$(ci_dirs_for "$_target")
  if [ -z "$_dirs" ] || ! is_trusted_dir "${_dirs##*$'\n'}"; then
    echo "[pre-push-ci] $_target is not in the session's repository or under PRE_PUSH_CI_TRUSTED_ROOTS: checking the session's directory, as before."
    _dirs=$(ci_dirs_for "$_session")
  fi
  while IFS= read -r _top <&4; do
    [ -n "$_top" ] || continue
    case $'\n'"$_done" in *$'\n'"$_top"$'\n'*) continue ;; esac
    _done="$_done$_top"$'\n'
    cd -- "$_top" 2>/dev/null || continue
    run_local_ci
  done 4<<<"$_dirs"
done 3<<<"$_targets"

if [ "$FAILED" -ne 0 ]; then
  echo "BLOCKED: Local CI failed. Fix before pushing. (Bypass: set SKIP_PRE_PUSH_CI=1 in the environment Claude Code runs in; a prefix on the command does not reach this hook.)"
  exit 2
fi
echo "=== Local CI OK ==="
exit 0
