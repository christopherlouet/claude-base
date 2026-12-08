#!/usr/bin/env bats

# =============================================================================
# Tests for scripts/hooks/main-branch-guard.sh — PreToolUse (Edit|Write) hook
# that keeps edits off main/master by auto-creating a feature branch first.
# Extracted from an inline settings.json `bash -c` gate (ZERO coverage) and
# fixed: the inline version `exit 0`'d even when `git checkout -b` FAILED, so
# an edit would then land directly on main. The extracted hook BLOCKS (exit 2)
# when the auto-branch cannot be created.
# =============================================================================

load 'test_helper'

GUARD="$BATS_TEST_DIRNAME/../scripts/hooks/main-branch-guard.sh"

setup() {
    setup_test_dir
    # The ignored-path cases read ignore rules: a developer's own global
    # excludes (core.excludesFile, ~/.config/git/ignore) must not join them.
    export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 XDG_CONFIG_HOME="$TEST_DIR/xdg"
}
teardown() { teardown_test_dir; }

# init_repo <dir> <branch> — a minimal git repo with one commit on <branch>.
init_repo() {
    local dir="$1" branch="$2"
    git init -q -b "$branch" "$dir"
    git -C "$dir" config user.email t@t.t
    git -C "$dir" config user.name t
    echo x > "$dir/f.txt"
    git -C "$dir" add -A
    git -C "$dir" commit -qm init
}

@test "main-branch-guard: on main → auto-creates a feature branch and allows (exit 0)" {
    init_repo "$TEST_DIR/repo" main
    run bash -c "cd '$TEST_DIR/repo' && bash '$GUARD' </dev/null 2>&1"
    [ "$status" -eq 0 ]
    local cur
    cur=$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)
    [[ "$cur" == feature/auto-* ]]
}

@test "main-branch-guard: also triggers on master" {
    init_repo "$TEST_DIR/repo" master
    run bash -c "cd '$TEST_DIR/repo' && bash '$GUARD' </dev/null 2>&1"
    [ "$status" -eq 0 ]
    local cur
    cur=$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)
    [[ "$cur" == feature/auto-* ]]
}

@test "main-branch-guard: on a feature branch → no-op (exit 0, no new branch)" {
    init_repo "$TEST_DIR/repo" main
    git -C "$TEST_DIR/repo" checkout -q -b feature/x
    run bash -c "cd '$TEST_DIR/repo' && bash '$GUARD' </dev/null 2>&1"
    [ "$status" -eq 0 ]
    local cur
    cur=$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)
    [ "$cur" = "feature/x" ]
}

@test "main-branch-guard: ALLOW_MAIN_EDIT=1 bypasses even on main (stays on main)" {
    init_repo "$TEST_DIR/repo" main
    run bash -c "cd '$TEST_DIR/repo' && ALLOW_MAIN_EDIT=1 bash '$GUARD' </dev/null 2>&1"
    [ "$status" -eq 0 ]
    local cur
    cur=$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)
    [ "$cur" = "main" ]
}

@test "main-branch-guard: BLOCKS (exit 2) when on main and branch creation fails" {
    # Fake git: reports 'main' for rev-parse but fails 'checkout -b'.
    local fake="$TEST_DIR/bin"; mkdir -p "$fake"
    cat > "$fake/git" <<'SH'
#!/usr/bin/env bash
[ "$1" = "rev-parse" ] && { echo main; exit 0; }
[ "$1" = "checkout" ] && exit 1
exit 0
SH
    chmod +x "$fake/git"
    run bash -c "PATH=\"$fake:\$PATH\" bash '$GUARD' </dev/null 2>&1"
    [ "$status" -eq 2 ]
    [[ "$output" == *"BLOCKED"* ]]
}

@test "main-branch-guard: no git available → exit 0 (nothing to guard)" {
    local fake="$TEST_DIR/nogit"; mkdir -p "$fake"
    local b
    for b in bash cat; do ln -sf "$(command -v "$b")" "$fake/$b"; done
    run bash -c "PATH='$fake' bash '$GUARD' </dev/null 2>&1"
    [ "$status" -eq 0 ]
}

# --- Target scoping ---------------------------------------------------------
# The guard fires on the TOOL, not on the path. An edit aimed outside the
# working tree (a dotfile in $HOME, a second project) branched the repo for a
# change it will never contain, leaving an empty feature/auto-* the user had to
# notice and delete. A guard that reacts to what it does not guard is one the
# user learns to ignore. The tests above deliberately keep feeding an EMPTY
# stdin: an unreadable target must still guard, so they pin that fallback.

# guard_on <repo> <file-path> — feed a PreToolUse Edit envelope on stdin.
guard_on() {
    local json
    json=$(jq -n --arg f "$2" '{tool_name:"Edit", tool_input:{file_path:$f}}')
    printf '%s' "$json" > "$TEST_DIR/in.json"
    run bash -c "cd '$1' && bash '$GUARD' < '$TEST_DIR/in.json' 2>&1"
}

@test "main-branch-guard: editing a file INSIDE the repo still branches" {
    skip_if_no_jq
    init_repo "$TEST_DIR/repo" main
    guard_on "$TEST_DIR/repo" "$TEST_DIR/repo/f.txt"
    [ "$status" -eq 0 ]
    [[ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" == feature/auto-* ]]
}

@test "main-branch-guard: a not-yet-existing path inside the repo still branches" {
    skip_if_no_jq
    init_repo "$TEST_DIR/repo" main
    guard_on "$TEST_DIR/repo" "$TEST_DIR/repo/sub/new.py"
    [ "$status" -eq 0 ]
    [[ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" == feature/auto-* ]]
}

@test "main-branch-guard: a relative path resolves against the repo and branches" {
    skip_if_no_jq
    init_repo "$TEST_DIR/repo" main
    guard_on "$TEST_DIR/repo" "f.txt"
    [ "$status" -eq 0 ]
    [[ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" == feature/auto-* ]]
}

@test "main-branch-guard: a relative path ignores CLAUDE_PROJECT_DIR" {
    # The dangerous direction: the hook reads the branch and switches it in the
    # repo at $PWD, so a relative target must resolve against that same root.
    # Resolving against CLAUDE_PROJECT_DIR put an IN-repo path outside the tree
    # whenever the two differ (worktree, sub-repo, second project) and the
    # guard fell silent on the edit it exists to catch. Green in any shell
    # where CLAUDE_PROJECT_DIR is unset — which is every shell except the one
    # the hook actually runs in.
    skip_if_no_jq
    init_repo "$TEST_DIR/repo" main
    mkdir -p "$TEST_DIR/another-project"
    local json
    json=$(jq -n '{tool_name:"Edit", tool_input:{file_path:"f.txt"}}')
    printf '%s' "$json" > "$TEST_DIR/in.json"
    run bash -c "cd '$TEST_DIR/repo' && CLAUDE_PROJECT_DIR='$TEST_DIR/another-project' bash '$GUARD' < '$TEST_DIR/in.json' 2>&1"
    [ "$status" -eq 0 ]
    [[ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" == feature/auto-* ]]
}

@test "main-branch-guard: editing a file OUTSIDE the repo leaves the branch alone" {
    skip_if_no_jq
    init_repo "$TEST_DIR/repo" main
    mkdir -p "$TEST_DIR/elsewhere"
    echo x > "$TEST_DIR/elsewhere/dotfile"
    guard_on "$TEST_DIR/repo" "$TEST_DIR/elsewhere/dotfile"
    [ "$status" -eq 0 ]
    [ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" = "main" ]
}

@test "main-branch-guard: a path climbing out with .. is outside" {
    skip_if_no_jq
    init_repo "$TEST_DIR/repo" main
    guard_on "$TEST_DIR/repo" "$TEST_DIR/repo/../elsewhere.txt"
    [ "$status" -eq 0 ]
    [ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" = "main" ]
}

@test "main-branch-guard: a sibling sharing a name prefix is outside" {
    skip_if_no_jq
    init_repo "$TEST_DIR/repo" main
    mkdir -p "$TEST_DIR/repo-notes"
    echo x > "$TEST_DIR/repo-notes/note.md"
    guard_on "$TEST_DIR/repo" "$TEST_DIR/repo-notes/note.md"
    [ "$status" -eq 0 ]
    [ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" = "main" ]
}

@test "main-branch-guard: an envelope with no path still guards" {
    skip_if_no_jq
    init_repo "$TEST_DIR/repo" main
    printf '%s' '{"tool_name":"Edit","tool_input":{}}' > "$TEST_DIR/in.json"
    run bash -c "cd '$TEST_DIR/repo' && bash '$GUARD' < '$TEST_DIR/in.json' 2>&1"
    [ "$status" -eq 0 ]
    [[ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" == feature/auto-* ]]
}

@test "main-branch-guard: NotebookEdit's notebook_path is read too" {
    skip_if_no_jq
    init_repo "$TEST_DIR/repo" main
    mkdir -p "$TEST_DIR/elsewhere"
    jq -n --arg f "$TEST_DIR/elsewhere/n.ipynb" \
        '{tool_name:"NotebookEdit", tool_input:{notebook_path:$f}}' > "$TEST_DIR/in.json"
    run bash -c "cd '$TEST_DIR/repo' && bash '$GUARD' < '$TEST_DIR/in.json' 2>&1"
    [ "$status" -eq 0 ]
    [ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" = "main" ]
}

# --- Ignored targets ----------------------------------------------------------
# A write git will never commit (a note under an ignored directory, an image,
# a log) branched the repository all the same, leaving a feature/auto-* equal
# to main and a session context announcing a work branch with nothing to
# commit. Only a path git IGNORES is left alone; a tracked file under an
# ignored pattern is still tracked, so it still branches.

# ignore_repo <dir> — init_repo plus ignored paths: notes/ and *.log cover
# nothing tracked; data/ (a dir rule) and docs/*.md (a FILE rule) each cover
# one FORCE-added file (`git add -f`); logs/* keeps logs/.gitkeep through a
# negation, and un-ignores logs/keep.md the same way.
ignore_repo() {
    init_repo "$1" main
    printf 'notes/\ndata/\n*.log\ndocs/*.md\nlogs/*\n!logs/.gitkeep\n!logs/keep.md\n' > "$1/.gitignore"
    mkdir -p "$1/data" "$1/notes" "$1/docs" "$1/logs"
    echo s > "$1/data/tracked.md"
    echo s > "$1/docs/a.md"
    : > "$1/logs/.gitkeep"
    git -C "$1" add .gitignore logs/.gitkeep
    git -C "$1" add -f data/tracked.md docs/a.md
    git -C "$1" commit -qm ignore
}

@test "main-branch-guard: a write under an ignored directory leaves main alone" {
    skip_if_no_jq
    ignore_repo "$TEST_DIR/repo"
    guard_on "$TEST_DIR/repo" "$TEST_DIR/repo/notes/note.md"
    [ "$status" -eq 0 ]
    [ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" = "main" ]
    [ -z "$(git -C "$TEST_DIR/repo" for-each-ref 'refs/heads/feature/auto-*')" ]
}

@test "main-branch-guard: an ignored path not created yet, given relative, leaves main alone" {
    skip_if_no_jq
    ignore_repo "$TEST_DIR/repo"
    guard_on "$TEST_DIR/repo" "notes/new/deep.md"
    [ "$status" -eq 0 ]
    [ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" = "main" ]
}

@test "main-branch-guard: an ignored file pattern (*.log) leaves main alone" {
    skip_if_no_jq
    ignore_repo "$TEST_DIR/repo"
    guard_on "$TEST_DIR/repo" "$TEST_DIR/repo/run.log"
    [ "$status" -eq 0 ]
    [ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" = "main" ]
}

@test "main-branch-guard: a TRACKED file under an ignored pattern still branches" {
    # check-ignore WITHOUT --no-index: git commits a change to a tracked file
    # whatever .gitignore says, so this edit is one the guard exists for.
    skip_if_no_jq
    ignore_repo "$TEST_DIR/repo"
    guard_on "$TEST_DIR/repo" "$TEST_DIR/repo/data/tracked.md"
    [ "$status" -eq 0 ]
    [[ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" == feature/auto-* ]]
}

@test "main-branch-guard: a NEW file in an ignored dir that holds tracked files still branches" {
    # The force-add workflow: `.claude/` ignored, its rules `git add -f`'d.
    # A new file there is headed for a commit, so it is guarded like any other.
    skip_if_no_jq
    ignore_repo "$TEST_DIR/repo"
    guard_on "$TEST_DIR/repo" "$TEST_DIR/repo/data/sub/new.md"
    [ "$status" -eq 0 ]
    [[ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" == feature/auto-* ]]
}

@test "main-branch-guard: a FILE-glob rule in a force-added dir still branches" {
    # docs/b.md is ignored by the same docs/*.md rule as the force-added
    # docs/a.md: that rule's files are versioned by hand, so it still branches.
    skip_if_no_jq
    ignore_repo "$TEST_DIR/repo"
    guard_on "$TEST_DIR/repo" "$TEST_DIR/repo/docs/b.md"
    [ "$status" -eq 0 ]
    [[ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" == feature/auto-* ]]
}

@test "main-branch-guard: an ignored path inside a NESTED repository leaves this one alone" {
    # Like a path outside: branching THIS repo could not hold the change
    # (an ignored .claude/worktrees/ checkout, a vendored clone).
    skip_if_no_jq
    ignore_repo "$TEST_DIR/repo"
    init_repo "$TEST_DIR/repo/notes/inner" main
    guard_on "$TEST_DIR/repo" "$TEST_DIR/repo/notes/inner/f.txt"
    [ "$status" -eq 0 ]
    [ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" = "main" ]
}

@test "main-branch-guard: a nested repo under a FORCE-ADDED rule still leaves this one alone" {
    # The motivating layout: .claude/ ignored with force-added rules, and a
    # .claude/worktrees/<wt> checkout inside. The nested-repo test must run
    # before the force-added one, or the outer repo branches for nothing.
    skip_if_no_jq
    ignore_repo "$TEST_DIR/repo"
    init_repo "$TEST_DIR/repo/data/wt" main
    guard_on "$TEST_DIR/repo" "$TEST_DIR/repo/data/wt/f.txt"
    [ "$status" -eq 0 ]
    [ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" = "main" ]
}

@test "main-branch-guard: an ignored HARD LINK to a tracked file still branches" {
    skip_if_no_jq
    ignore_repo "$TEST_DIR/repo"
    ln "$TEST_DIR/repo/f.txt" "$TEST_DIR/repo/notes/f.txt"
    guard_on "$TEST_DIR/repo" "$TEST_DIR/repo/notes/f.txt"
    [ "$status" -eq 0 ]
    [[ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" == feature/auto-* ]]
}

@test "main-branch-guard: an untracked, NOT ignored file still branches (control)" {
    skip_if_no_jq
    ignore_repo "$TEST_DIR/repo"
    guard_on "$TEST_DIR/repo" "$TEST_DIR/repo/new.md"
    [ "$status" -eq 0 ]
    [[ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" == feature/auto-* ]]
}

@test "main-branch-guard: an ignored SYMLINK still branches (the write lands on its target)" {
    skip_if_no_jq
    ignore_repo "$TEST_DIR/repo"
    ln -s ../f.txt "$TEST_DIR/repo/notes/link.md"
    guard_on "$TEST_DIR/repo" "$TEST_DIR/repo/notes/link.md"
    [ "$status" -eq 0 ]
    [[ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" == feature/auto-* ]]
}

# guard_failing_git <sh-case-pattern> <target> — run the guard with a git
# that exits 128 when its arguments match the pattern, real git otherwise.
guard_failing_git() {
    local real_git
    real_git=$(command -v git)
    mkdir -p "$TEST_DIR/bin"
    printf '#!/bin/sh\ncase "$*" in %s) exit 128 ;; esac\nexec "%s" "$@"\n' "$1" "$real_git" > "$TEST_DIR/bin/git"
    chmod +x "$TEST_DIR/bin/git"
    jq -n --arg f "$2" '{tool_name:"Write", tool_input:{file_path:$f}}' > "$TEST_DIR/in.json"
    run bash -c "cd '$TEST_DIR/repo' && PATH='$TEST_DIR/bin:$PATH' bash '$GUARD' < '$TEST_DIR/in.json' 2>&1"
}

# Fail toward protection: each git call the exemption rests on is failed in
# turn (exit 128), alone, on a target the real git would exempt.
@test "main-branch-guard: check-ignore -q that cannot answer still branches" {
    skip_if_no_jq
    ignore_repo "$TEST_DIR/repo"
    guard_failing_git '*"check-ignore -q -- "*' "$TEST_DIR/repo/notes/note.md"
    [ "$status" -eq 0 ]
    [[ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" == feature/auto-* ]]
}

@test "main-branch-guard: check-ignore -v that cannot answer still branches" {
    skip_if_no_jq
    ignore_repo "$TEST_DIR/repo"
    guard_failing_git '*"check-ignore -v -- "*' "$TEST_DIR/repo/notes/note.md"
    [ "$status" -eq 0 ]
    [[ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" == feature/auto-* ]]
}

@test "main-branch-guard: an ls-files that cannot answer still branches" {
    skip_if_no_jq
    ignore_repo "$TEST_DIR/repo"
    guard_failing_git '*ls-files*' "$TEST_DIR/repo/notes/note.md"
    [ "$status" -eq 0 ]
    [[ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" == feature/auto-* ]]
}

@test "main-branch-guard: the force-added rules check that cannot answer still branches" {
    skip_if_no_jq
    ignore_repo "$TEST_DIR/repo"
    guard_failing_git '*--no-index*' "$TEST_DIR/repo/notes/note.md"
    [ "$status" -eq 0 ]
    [[ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" == feature/auto-* ]]
}

@test "main-branch-guard: with the real git, that same target leaves main (control)" {
    skip_if_no_jq
    ignore_repo "$TEST_DIR/repo"
    guard_failing_git 'no-such-call*' "$TEST_DIR/repo/notes/note.md"
    [ "$status" -eq 0 ]
    [ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" = "main" ]
}

@test "main-branch-guard: a log beside a kept .gitkeep (logs/* + !logs/.gitkeep) leaves main alone" {
    # .gitkeep is tracked but NOT ignored (the negation): it is no force-add.
    skip_if_no_jq
    ignore_repo "$TEST_DIR/repo"
    guard_on "$TEST_DIR/repo" "$TEST_DIR/repo/logs/run.log"
    [ "$status" -eq 0 ]
    [ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" = "main" ]
}

@test "main-branch-guard: a NEW file a negation un-ignores still branches" {
    # `check-ignore -v` answers 0 for it, printing the `!` rule: -q decides.
    skip_if_no_jq
    ignore_repo "$TEST_DIR/repo"
    guard_on "$TEST_DIR/repo" "$TEST_DIR/repo/logs/keep.md"
    [ "$status" -eq 0 ]
    [[ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" == feature/auto-* ]]
}

@test "main-branch-guard: a root-level glob with a force-added file still branches" {
    # *.cfg ignores files anywhere, the top included; a.cfg is force-added.
    skip_if_no_jq
    ignore_repo "$TEST_DIR/repo"
    printf '*.cfg\n' >> "$TEST_DIR/repo/.gitignore"
    echo s > "$TEST_DIR/repo/a.cfg"
    git -C "$TEST_DIR/repo" add .gitignore && git -C "$TEST_DIR/repo" add -f a.cfg
    git -C "$TEST_DIR/repo" commit -qm cfg
    guard_on "$TEST_DIR/repo" "$TEST_DIR/repo/sub/b.cfg"
    [ "$status" -eq 0 ]
    [[ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" == feature/auto-* ]]
}

@test "main-branch-guard: a hook started in a subdirectory still sees force-added files above it" {
    # ls-files lists only the cwd's subtree unless run from the top (-C).
    skip_if_no_jq
    ignore_repo "$TEST_DIR/repo"
    mkdir -p "$TEST_DIR/repo/notes"
    jq -n --arg f "$TEST_DIR/repo/docs/b.md" '{tool_name:"Write", tool_input:{file_path:$f}}' > "$TEST_DIR/in.json"
    run bash -c "cd '$TEST_DIR/repo/notes' && bash '$GUARD' < '$TEST_DIR/in.json' 2>&1"
    [ "$status" -eq 0 ]
    [[ "$(git -C "$TEST_DIR/repo" rev-parse --abbrev-ref HEAD)" == feature/auto-* ]]
}


# --- Reuse today's empty auto branch -----------------------------------------
# One branch per write left ~80 empty feature/auto-* behind across a fleet: the
# hook fires on the first write of every task, and most of those branches never
# received a commit. The hook records the commit it created each branch at
# (branch.<name>.autoBase) and reuses today's branch only while its tip is
# still that commit AND the commit we are on. Anything else — another day, a
# commit of its own, a fast-forward merge, behind main, a pushed branch, a
# branch it did not create — keeps the old behaviour: a fresh branch.

auto_count() { git -C "$1" for-each-ref 'refs/heads/feature/auto-*' | wc -l | tr -d ' '; }
cur_branch() { git -C "$1" rev-parse --abbrev-ref HEAD; }

# first_branch <repo> — let the hook create today's branch, return to main,
# and print the branch's name.
first_branch() {
    (cd "$1" && bash "$GUARD" </dev/null >/dev/null 2>&1)
    cur_branch "$1"
    git -C "$1" checkout -q main
}

# guard_again <repo> — the next write made on main.
guard_again() { run bash -c "cd '$1' && bash '$GUARD' </dev/null 2>&1"; }

@test "main-branch-guard: the second write of the day reuses the first branch" {
    init_repo "$TEST_DIR/repo" main
    local b; b=$(first_branch "$TEST_DIR/repo")
    [[ "$b" == feature/auto-* ]] || false
    guard_again "$TEST_DIR/repo"
    [ "$status" -eq 0 ]
    [ "$(cur_branch "$TEST_DIR/repo")" = "$b" ]
    [ "$(auto_count "$TEST_DIR/repo")" -eq 1 ]
}

@test "main-branch-guard: reuse carries the uncommitted work along" {
    init_repo "$TEST_DIR/repo" main
    local b; b=$(first_branch "$TEST_DIR/repo")
    echo dirty > "$TEST_DIR/repo/f.txt"
    guard_again "$TEST_DIR/repo"
    [ "$status" -eq 0 ]
    [ "$(cur_branch "$TEST_DIR/repo")" = "$b" ]
    [ "$(cat "$TEST_DIR/repo/f.txt")" = "dirty" ]
}

@test "main-branch-guard: a branch with a commit of its own is NOT reused" {
    init_repo "$TEST_DIR/repo" main
    local b; b=$(first_branch "$TEST_DIR/repo")
    git -C "$TEST_DIR/repo" checkout -q "$b"
    echo y > "$TEST_DIR/repo/g.txt"; git -C "$TEST_DIR/repo" add -A; git -C "$TEST_DIR/repo" commit -qm own
    git -C "$TEST_DIR/repo" checkout -q main
    guard_again "$TEST_DIR/repo"
    [ "$status" -eq 0 ]
    [[ "$(cur_branch "$TEST_DIR/repo")" == feature/auto-* ]] || false
    [ "$(cur_branch "$TEST_DIR/repo")" != "$b" ]
}

@test "main-branch-guard: a branch fast-forwarded INTO main is NOT reused" {
    # Its tip equals HEAD again, but it carried work (maybe a merged PR).
    init_repo "$TEST_DIR/repo" main
    local b; b=$(first_branch "$TEST_DIR/repo")
    git -C "$TEST_DIR/repo" checkout -q "$b"
    echo y > "$TEST_DIR/repo/g.txt"; git -C "$TEST_DIR/repo" add -A; git -C "$TEST_DIR/repo" commit -qm own
    git -C "$TEST_DIR/repo" checkout -q main
    git -C "$TEST_DIR/repo" merge -q --ff-only "$b"
    guard_again "$TEST_DIR/repo"
    [ "$status" -eq 0 ]
    [[ "$(cur_branch "$TEST_DIR/repo")" == feature/auto-* ]] || false
    [ "$(cur_branch "$TEST_DIR/repo")" != "$b" ]
}

@test "main-branch-guard: a branch BEHIND main is NOT reused (no rollback)" {
    init_repo "$TEST_DIR/repo" main
    local b; b=$(first_branch "$TEST_DIR/repo")
    echo z > "$TEST_DIR/repo/h.txt"; git -C "$TEST_DIR/repo" add -A; git -C "$TEST_DIR/repo" commit -qm advance
    guard_again "$TEST_DIR/repo"
    [ "$status" -eq 0 ]
    [ "$(cur_branch "$TEST_DIR/repo")" != "$b" ]
    [ -f "$TEST_DIR/repo/h.txt" ]
}

@test "main-branch-guard: a branch with an upstream is NOT reused" {
    init_repo "$TEST_DIR/repo" main
    git init -q --bare "$TEST_DIR/origin.git"
    git -C "$TEST_DIR/repo" remote add origin "$TEST_DIR/origin.git"
    local b; b=$(first_branch "$TEST_DIR/repo")
    git -C "$TEST_DIR/repo" push -q -u origin "$b" 2>/dev/null
    guard_again "$TEST_DIR/repo"
    [ "$status" -eq 0 ]
    [[ "$(cur_branch "$TEST_DIR/repo")" == feature/auto-* ]] || false
    [ "$(cur_branch "$TEST_DIR/repo")" != "$b" ]
}

@test "main-branch-guard: a branch held by another worktree → a fresh branch" {
    init_repo "$TEST_DIR/repo" main
    local b; b=$(first_branch "$TEST_DIR/repo")
    git -C "$TEST_DIR/repo" worktree add -q "$TEST_DIR/wt" "$b"
    guard_again "$TEST_DIR/repo"
    [ "$status" -eq 0 ]
    [[ "$(cur_branch "$TEST_DIR/repo")" == feature/auto-* ]] || false
    [ "$(cur_branch "$TEST_DIR/repo")" != "$b" ]
}

@test "main-branch-guard: an empty auto branch from ANOTHER day is NOT reused" {
    init_repo "$TEST_DIR/repo" main
    local old=feature/auto-20000101-000000
    git -C "$TEST_DIR/repo" branch "$old"
    git -C "$TEST_DIR/repo" config "branch.$old.autoBase" "$(git -C "$TEST_DIR/repo" rev-parse HEAD)"
    guard_again "$TEST_DIR/repo"
    [ "$status" -eq 0 ]
    [[ "$(cur_branch "$TEST_DIR/repo")" == feature/auto-* ]] || false
    [ "$(cur_branch "$TEST_DIR/repo")" != "$old" ]
}

@test "main-branch-guard: a today-named branch the hook did not create is NOT reused" {
    init_repo "$TEST_DIR/repo" main
    local b; b="feature/auto-$(date +%Y%m%d)-000001"
    git -C "$TEST_DIR/repo" branch "$b"
    guard_again "$TEST_DIR/repo"
    [ "$status" -eq 0 ]
    [[ "$(cur_branch "$TEST_DIR/repo")" == feature/auto-* ]] || false
    [ "$(cur_branch "$TEST_DIR/repo")" != "$b" ]
}

@test "main-branch-guard: a tag named like today's branch never detaches HEAD" {
    init_repo "$TEST_DIR/repo" main
    local b; b=$(first_branch "$TEST_DIR/repo")
    git -C "$TEST_DIR/repo" tag "$b"
    guard_again "$TEST_DIR/repo"
    [ "$status" -eq 0 ]
    # Full ref: --short itself prints "heads/<b>" while a tag shares the name.
    [ "$(git -C "$TEST_DIR/repo" symbolic-ref -q HEAD)" = "refs/heads/$b" ]
}

@test "main-branch-guard: reuse survives branch.autoSetupMerge=always" {
    # Every new branch then tracks the LOCAL main: that upstream is no PR.
    init_repo "$TEST_DIR/repo" main
    git -C "$TEST_DIR/repo" config branch.autoSetupMerge always
    local b; b=$(first_branch "$TEST_DIR/repo")
    guard_again "$TEST_DIR/repo"
    [ "$status" -eq 0 ]
    [ "$(cur_branch "$TEST_DIR/repo")" = "$b" ]
}

@test "main-branch-guard: two concurrent writes on main both pass" {
    # Parallel Edit calls fire their hooks at once: same second, same name,
    # one shared index. The loser must not block its edit, nor erase the
    # winner's reuse marker.
    init_repo "$TEST_DIR/repo" main
    local i rc1 rc2
    for i in 1 2 3 4 5; do
        git -C "$TEST_DIR/repo" checkout -q main
        (cd "$TEST_DIR/repo" && bash "$GUARD" </dev/null >/dev/null 2>&1) & local p1=$!
        (cd "$TEST_DIR/repo" && bash "$GUARD" </dev/null >/dev/null 2>&1) & local p2=$!
        rc1=0; wait "$p1" || rc1=$?
        rc2=0; wait "$p2" || rc2=$?
        [ "$rc1" -eq 0 ] && [ "$rc2" -eq 0 ] || { echo "trial $i: rc $rc1/$rc2"; false; }
        [[ "$(cur_branch "$TEST_DIR/repo")" == feature/auto-* ]] || false
        local cur; cur=$(cur_branch "$TEST_DIR/repo")
        [ -n "$(git -C "$TEST_DIR/repo" config --get "branch.$cur.autoBase")" ] || { echo "trial $i: $cur lost its marker"; false; }
        git -C "$TEST_DIR/repo" checkout -q main
        git -C "$TEST_DIR/repo" for-each-ref --format='%(refname:lstrip=2)' 'refs/heads/feature/auto-*' |
            while read -r x; do git -C "$TEST_DIR/repo" branch -q -D "$x"; done
    done
}
