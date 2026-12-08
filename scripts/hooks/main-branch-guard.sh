#!/usr/bin/env bash
# =============================================================================
# main-branch-guard.sh — PreToolUse hook (Edit|Write).
#
# Keeps edits off main/master: when the working tree is on main/master, it
# auto-creates a fresh `feature/auto-<timestamp>` branch and switches to it so
# the edit lands there instead. Extracted from an inline settings.json
# `bash -c` gate (which shipped with ZERO test coverage) and fixed:
#
#   the inline version ran `git checkout -b … 2>/dev/null` then unconditionally
#   `exit 0`, so if branch creation FAILED (detached HEAD, name collision,
#   read-only repo) the edit proceeded on main anyway — exactly what the guard
#   exists to prevent. This version BLOCKS (exit 2) when the auto-branch cannot
#   be created.
#
# It also looks at WHAT is being edited. The guard fires on the tool, not on the
# path, so editing a file outside the working tree — a dotfile in $HOME, another
# project — used to branch this repo for a change it will never contain, leaving
# an empty `feature/auto-…` for the user to notice and delete. A guard that
# reacts to what it does not guard is one the user learns to ignore. The same
# holds for a path git IGNORES (a note under an ignored directory, an image, a
# log): nothing there is ever committed. Not exempt, because a commit can still
# carry it: a tracked file under an ignored pattern, a symlink, a new file
# whose ignore rule already covers a force-added file (`git add -f`), and any
# check git cannot answer. An ignored path inside a nested repository
# is left alone, like one outside: this repo's branch cannot hold it.
#
# Payload arrives on STDIN as JSON; the target is .tool_input.file_path (Edit,
# Write, MultiEdit) or .tool_input.notebook_path (NotebookEdit). An UNREADABLE
# target (no jq, no path, unparseable) keeps the old behaviour and guards
# anyway: this hook fails toward protecting main, never toward an edit landing
# on it silently.
#
# One branch per write left dozens of empty feature/auto-* per repository, so
# today's auto branch is reused while it still points at the current commit;
# `claude-base branches prune-auto` (scripts/branches.sh) clears merged ones.
#
# Disable with ALLOW_MAIN_EDIT=1 (edit main/master intentionally).
# =============================================================================
set -euo pipefail
# Un-export every name this hook assigns: one the caller's shell exports
# would carry the tool input into every program run here, and past 128 KB
# each exec fails (E2BIG). tests/hooks-exported-names.bats derives the list.
export -n BRANCH NEW_BRANCH TAB _abs _b _d _file _forced _head _marks _n _now _p _parent _rel _rule _sha _stem _tail _top _up 2>/dev/null || true

[ "${ALLOW_MAIN_EDIT:-0}" = "1" ] && exit 0

TAB=$(printf '\t')

# No git → nothing to guard (a non-repo project edits freely).
command -v git >/dev/null 2>&1 || exit 0

# abs_path <path> — absolute, symlink-free, WITHOUT requiring the path to exist
# (a Write creates its target, and `..` must be resolved rather than compared
# textually). Walk up to the deepest existing ancestor, resolve that with
# `cd -P`, then re-append the tail.
#
# A relative path is resolved against $PWD, NEVER against CLAUDE_PROJECT_DIR:
# the repository this hook reasons about is the one at $PWD (that is where
# `git rev-parse --show-toplevel` and the branch switch happen). Resolving the
# target against a different root places an IN-repo path outside it whenever
# the two diverge — a worktree, a sub-repo, a second project — and the guard
# then falls silent on exactly the edit it exists to catch. Fail-open, so the
# two references must be the same one.
abs_path() {
  _p=$1 _tail="" _parent=""
  case "$_p" in
    /*) ;;
    *) _p="$PWD/$_p" ;;
  esac
  while [ ! -d "$_p" ]; do
    _tail="$(basename "$_p")${_tail:+/$_tail}"
    _parent=$(dirname "$_p")
    [ "$_parent" = "$_p" ] && break
    _p=$_parent
  done
  [ -d "$_p" ] || return 1
  _p=$(cd "$_p" 2>/dev/null && pwd -P) || return 1
  printf '%s' "${_p%/}${_tail:+/$_tail}"
}

# Is the edit aimed somewhere this repository will never track? Unknown → no.
# Two such places: outside the working tree, and a path git IGNORES (a note
# under an ignored directory, an image, a log) — branching for either leaves a
# feature/auto-* equal to main. `git check-ignore` runs WITHOUT --no-index, so
# a tracked file under an ignored pattern counts as tracked and still branches,
# and it matches paths that do not exist yet. Only its explicit "ignored"
# (exit 0) exempts; a failure (128) guards. A symlink is never exempt: the
# write lands on its target, which may be tracked; nor a hard link. Nor is a NEW file that the
# SAME ignore rule as a force-added file covers (`.claude/`, `*.md` or
# `docs/*.md` ignored, some files `git add -f`'d): the user versions that rule's
# files by hand, so this one is headed for a commit too. Force-added files are
# exactly the tracked AND ignored ones (`ls-files -ci --exclude-standard`), so
# an un-ignored `!logs/.gitkeep` does not count. Every git answer other than
# the expected one guards. An ignored path that crosses a nested repository (a
# `.git` below this top: an ignored `.claude/worktrees/` checkout, a vendored
# clone) is that repository's business: like a path outside, branching THIS
# one could not hold the change.
# Reads stdin, so it must be called at most once — and only on main/master,
# which is why the envelope is never even read off a feature branch. Exiting
# without draining stdin is already this hook's normal path (ALLOW_MAIN_EDIT
# and the no-git case both do it).
target_is_untracked_for_good() {
  command -v jq >/dev/null 2>&1 || return 1
  _file=$(cat 2>/dev/null |
    jq -r '.tool_input.file_path // .tool_input.notebook_path // empty' 2>/dev/null ||
    true)
  [ -n "$_file" ] || return 1

  _top=$(git rev-parse --show-toplevel 2>/dev/null || true)
  [ -n "$_top" ] || return 1
  _top=$(cd "$_top" 2>/dev/null && pwd -P) || return 1

  _abs=$(abs_path "$_file") || return 1
  # Quoted patterns: a path is a literal here, never a glob. The trailing `/`
  # keeps a sibling that merely shares a prefix (repo-notes vs repo) outside.
  case "$_abs" in
    "$_top" | "$_top"/*) ;;
    *) return 0 ;;
  esac
  [ ! -L "$_abs" ] || return 1
  # Nor a hard link (link count > 1): the write changes every name of the file,
  # and one of them may be tracked.
  [ ! -e "$_abs" ] || [ -z "$(find "$_abs" -prune -links +1 2>/dev/null)" ] || return 1
  # The rule that ignores the target: "source:line:pattern<TAB>path". Run
  # from the top (-C) so a hook started in a subdirectory sees the same
  # sources and lists every force-added file, not only those below it.
  # -q decides; -v only names the rule. -v alone answers 0 for a path a
  # negation (`!keep`) UN-ignores, printing that `!` rule: never trust it.
  git -C "$_top" check-ignore -q -- "$_abs" 2>/dev/null || return 1
  _rule=$(git -C "$_top" check-ignore -v -- "$_abs" 2>/dev/null) || return 1
  _rule=${_rule%%"$TAB"*}
  [ -n "$_rule" ] || return 1
  _rel=${_abs#"$_top"/} _d=$_top
  while :; do
    case "$_rel" in */*) ;; *) break ;; esac
    _d="$_d/${_rel%%/*}" _rel=${_rel#*/}
    [ ! -e "$_d/.git" ] || return 0
  done
  # Cost, measured: 0.2 s for both calls on a 205,000-entry index with 5,000
  # force-added files, and only on a write to an ignored path on main.
  _forced=$(git -C "$_top" ls-files -ci --exclude-standard 2>/dev/null) || return 1
  [ -n "$_forced" ] || return 0
  _forced=$(printf '%s\n' "$_forced" |
    git -C "$_top" check-ignore -v --no-index --stdin 2>/dev/null) || return 1
  case "
$_forced" in
    *"
$_rule$TAB"*) return 1 ;;
  esac
  return 0
}

BRANCH=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || true)

if [ "$BRANCH" = "main" ] || [ "$BRANCH" = "master" ]; then
  # Scoping is checked HERE, not before the branch test: off main — the common
  # case — the answer is discarded, and a Write envelope carries the file's
  # whole content, so parsing it would cost a multi-megabyte jq pass on every
  # large edit. And wasted work is not merely slow: a PreToolUse hook that
  # outlives its timeout is cut, which lets the edit through unchecked before
  # Claude Code 2.1.295 and refuses a legitimate edit from then on (its
  # onFailure is "block"), so every second spent here costs one way or the other.
  # Same semantics, none of the cost.
  target_is_untracked_for_good && exit 0

  # Reuse today's auto branch while it is exactly as this hook created it:
  # one branch per write left dozens of empty feature/auto-* per repository.
  # On creation the hook records the commit in branch.<name>.autoBase; a
  # candidate is reused only if its tip is still that commit AND the one we
  # are on, so switching moves nothing but the branch name (uncommitted work
  # comes along). Never reused: a branch behind main (the switch would change
  # the working tree under the edit), one that carried work (after a
  # fast-forward merge its tip equals HEAD again, but no longer autoBase), one
  # with a REMOTE upstream (it may back a PR; a local one is only
  # branch.autoSetupMerge=always tracking main), one this hook did not create.
  # A checkout that fails (another worktree holds the branch) falls through
  # to the next candidate, then to a fresh branch. One query gives tip,
  # upstream and name, ':'-separated (a ref name cannot hold one); names come
  # from lstrip=2, never :short, which prefixes "heads/" when a tag shares the
  # name — and checking that out detaches HEAD. The markers are read once.
  _head=$(git rev-parse -q --verify HEAD 2>/dev/null || true)
  if [ -n "$_head" ]; then
    _marks=$(git config --get-regexp '^branch\.feature/auto-.*\.autobase$' 2>/dev/null || true)
    while IFS=: read -r _sha _up _b; do
      [ -n "$_b" ] && [ "$_sha" = "$_head" ] || continue
      case "$_up" in refs/remotes/*) continue ;; esac
      case "
$_marks
" in *"
branch.$_b.autobase $_head
"*) ;; *) continue ;; esac
      if git checkout -q "$_b" 2>/dev/null; then
        echo "Switched to today's branch $_b (you were on $BRANCH)."
        echo "Tip: rename it with git branch -m feature/descriptive-name"
        exit 0
      fi
    done <<EOF
$(git for-each-ref --sort=-refname --format='%(objectname):%(upstream):%(refname:lstrip=2)' \
    "refs/heads/feature/auto-$(date +%Y%m%d)-*" 2>/dev/null || true)
EOF
  fi

  # Create a fresh branch. Named to the second, so two writes in the same
  # second collide — parallel Edit calls fire their hooks at once, on one
  # shared index. A failed attempt is retried under the next suffix, unless
  # a concurrent hook has meanwhile moved this worktree off main, in which
  # case the edit is already safe. The marker is written only on success and
  # never removed: a failed attempt must not touch a branch it did not make.
  _stem="feature/auto-$(date +%Y%m%d-%H%M%S)"
  NEW_BRANCH=$_stem
  _n=1
  while [ "$_n" -le 5 ]; do
    if ! git show-ref -q --verify "refs/heads/$NEW_BRANCH" 2>/dev/null &&
      git checkout -q -b "$NEW_BRANCH" 2>/dev/null; then
      [ -n "$_head" ] && git config "branch.$NEW_BRANCH.autoBase" "$_head" 2>/dev/null || true
      echo "Branch $NEW_BRANCH created automatically (you were on $BRANCH)."
      echo "Tip: rename it with git branch -m feature/descriptive-name"
      exit 0
    fi
    _now=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || true)
    case "$_now" in
      "" | HEAD | main | master) ;;
      *)
        echo "Now on $_now: a concurrent write moved off $BRANCH first."
        exit 0
        ;;
    esac
    _n=$((_n + 1))
    NEW_BRANCH="$_stem-$_n"
    sleep 0.1 2>/dev/null || sleep 1
  done
  # Branch creation failed — do NOT let the edit land on main/master.
  echo >&2 "BLOCKED: on $BRANCH and could not auto-create a feature branch ($NEW_BRANCH)."
  echo >&2 "Create one manually (git checkout -b feature/…) or set ALLOW_MAIN_EDIT=1 to edit $BRANCH intentionally."
  exit 2
fi

exit 0
