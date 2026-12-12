#!/usr/bin/env bats

# =============================================================================
# Tests for scripts/hooks/pre-push-ci.sh — the pre-push local-CI gate,
# extracted from the last untested inline settings.json `bash -c` hook.
# Pass-3 audit: the inline form matched `git push` ANYWHERE in the command,
# so a commit message naming "git push" ran (and could block on) the full
# local CI. The script must trigger only on a command-position `git push`.
# Payload on STDIN as JSON (.tool_input.command); block = exit 2.
# =============================================================================

load 'test_helper'

HOOK="$BATS_TEST_DIRNAME/../scripts/hooks/pre-push-ci.sh"

setup() {
    skip_if_no_jq
    setup_test_dir
    # The fixtures sit side by side in TEST_DIR: trust it, so a push to a
    # sibling repo is followed. The trust tests below narrow or unset it.
    export PRE_PUSH_CI_TRUSTED_ROOTS="$TEST_DIR"
}
teardown() { teardown_test_dir; }

# run_in <dir> <command-string>
run_in() {
    local dir="$1" cmd="$2" json
    json=$(jq -n --arg c "$cmd" '{tool_name:"Bash", tool_input:{command:$c}}')
    printf '%s' "$json" > "$TEST_DIR/input.json"
    run bash -c "cd '$dir' && bash '$HOOK' < '$TEST_DIR/input.json' 2>&1"
}

# A Node project whose test suite ALWAYS fails: if the gate runs the local CI
# here, it must exit 2 — and if a payload-only mention triggers it, the
# assertion catches the over-trigger.
mk_red_project() {
    mkdir -p "$TEST_DIR/proj"
    cat > "$TEST_DIR/proj/package.json" <<'JSON'
{ "name": "fixture", "version": "1.0.0",
  "scripts": { "test": "exit 1" } }
JSON
}

mk_empty_project() { mkdir -p "$TEST_DIR/empty"; }

# --- Real pushes trigger the gate -------------------------------------------

@test "pre-push-ci: a real git push runs local CI and blocks on red" {
    mk_red_project
    run_in "$TEST_DIR/proj" "git push origin main"
    [ "$status" -eq 2 ]
    [[ "$output" == *"BLOCKED"* ]]
}

@test "pre-push-ci: git push chained after a commit still triggers" {
    mk_red_project
    run_in "$TEST_DIR/proj" "git commit -m 'wip' && git push"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: git with global options before push still triggers" {
    mk_red_project
    run_in "$TEST_DIR/proj" "git -C . push origin main"
    [ "$status" -eq 2 ]
}

# --- pass-4 F3: real-push forms the extracted matcher used to miss ----------
# All fail-OPEN (the local gate silently skipped), so no security impact —
# but the convenience check must fire on the forms people actually type.

@test "pre-push-ci: git push directly followed by ; still triggers" {
    mk_red_project
    run_in "$TEST_DIR/proj" "git push;echo done"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: env-assignment-prefixed git push still triggers" {
    mk_red_project
    run_in "$TEST_DIR/proj" "GIT_TRACE=1 git push origin main"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: env with assignment before git push still triggers" {
    mk_red_project
    run_in "$TEST_DIR/proj" "env FOO=1 git push"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: absolute-path git push still triggers" {
    mk_red_project
    run_in "$TEST_DIR/proj" "/usr/bin/git push origin main"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: sudo git push still triggers" {
    mk_red_project
    run_in "$TEST_DIR/proj" "sudo git push"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: a message naming 'git push;' does not trigger" {
    mk_red_project
    run_in "$TEST_DIR/proj" "git commit -m 'docs: what git push; does'"
    [ "$status" -eq 0 ]
}

@test "pre-push-ci: a real push in a stackless project passes (nothing to run)" {
    mk_empty_project
    run_in "$TEST_DIR/empty" "git push"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Local CI OK"* ]]
}

# --- Payload mentions must NOT trigger the gate ------------------------------

@test "pre-push-ci: a commit message naming git push does not run CI" {
    mk_red_project
    run_in "$TEST_DIR/proj" 'git commit -m "docs: explain the git push flow"'
    [ "$status" -eq 0 ]
    [[ "$output" != *"Pre-push CI check"* ]]
}

@test "pre-push-ci: a --grep payload naming git push does not run CI" {
    mk_red_project
    run_in "$TEST_DIR/proj" 'git log --grep "git push failures"'
    [ "$status" -eq 0 ]
}

@test "pre-push-ci: an echo mentioning git push mid-sentence does not run CI" {
    mk_red_project
    run_in "$TEST_DIR/proj" "echo now run git push manually"
    [ "$status" -eq 0 ]
}

@test "pre-push-ci: unrelated commands exit 0 fast" {
    mk_red_project
    run_in "$TEST_DIR/proj" "npm test"
    [ "$status" -eq 0 ]
    [[ "$output" != *"Pre-push CI check"* ]]
}

# --- Opt-out and robustness ---------------------------------------------------

@test "pre-push-ci: SKIP_PRE_PUSH_CI=1 disables the gate" {
    mk_red_project
    local json
    json=$(jq -n '{tool_name:"Bash", tool_input:{command:"git push"}}')
    printf '%s' "$json" > "$TEST_DIR/input.json"
    run bash -c "cd '$TEST_DIR/proj' && SKIP_PRE_PUSH_CI=1 bash '$HOOK' < '$TEST_DIR/input.json' 2>&1"
    [ "$status" -eq 0 ]
}

@test "pre-push-ci: empty payload exits 0" {
    mk_empty_project
    printf '{}' > "$TEST_DIR/input.json"
    run bash -c "cd '$TEST_DIR/empty' && bash '$HOOK' < '$TEST_DIR/input.json' 2>&1"
    [ "$status" -eq 0 ]
}

# --- npm's placeholder test script -------------------------------------------
# `npm init -y` writes a test script that ALWAYS exits 1: running it refused
# every push of a freshly initialised project.

NPM_PLACEHOLDER='echo "Error: no test specified" && exit 1'

mk_placeholder_project() {
    mkdir -p "$TEST_DIR/proj"
    jq -n --arg t "$1" '{name:"fixture", version:"1.0.0", scripts:{test:$t}}' \
        > "$TEST_DIR/proj/package.json"
}

@test "pre-push-ci: npm's placeholder test script → push allowed, gate says why" {
    mk_placeholder_project "$NPM_PLACEHOLDER"
    run_in "$TEST_DIR/proj" "git push origin main"
    [ "$status" -eq 0 ]
    [[ "$output" != *"BLOCKED"* ]]
    [[ "$output" == *"placeholder"* ]]
}

@test "pre-push-ci: a failing script that merely CONTAINS the placeholder still blocks" {
    mk_placeholder_project "$NPM_PLACEHOLDER && echo more"
    run_in "$TEST_DIR/proj" "git push origin main"
    [ "$status" -eq 2 ]
}

fake_red_tool() {
    mkdir -p "$TEST_DIR/bin"
    printf '#!/bin/sh\necho "FAKE %s RED"\nexit 1\n' "$1" > "$TEST_DIR/bin/$1"
    chmod +x "$TEST_DIR/bin/$1"
    export PATH="$TEST_DIR/bin:$PATH"
}

@test "pre-push-ci: a red lint still blocks when the placeholder test is skipped" {
    mkdir -p "$TEST_DIR/proj"
    jq -n --arg t "$NPM_PLACEHOLDER" '{name:"fixture", version:"1.0.0", scripts:{lint:"exit 1", test:$t}}' \
        > "$TEST_DIR/proj/package.json"
    run_in "$TEST_DIR/proj" "git push origin main"
    [ "$status" -eq 2 ]
    [[ "$output" == *"FAILED: Lint"* ]]
}

@test "pre-push-ci: placeholder package.json in a Python project still runs the red pytest" {
    mk_placeholder_project "$NPM_PLACEHOLDER"
    touch "$TEST_DIR/proj/pyproject.toml"
    fake_red_tool pytest
    run_in "$TEST_DIR/proj" "git push origin main"
    [ "$status" -eq 2 ]
    [[ "$output" == *"FAKE pytest RED"* ]]
}

@test "pre-push-ci: placeholder package.json in a Go project still runs the red go checks" {
    mk_placeholder_project "$NPM_PLACEHOLDER"
    printf 'module x\n' > "$TEST_DIR/proj/go.mod"
    fake_red_tool go
    run_in "$TEST_DIR/proj" "git push origin main"
    [ "$status" -eq 2 ]
    [[ "$output" == *"FAKE go RED"* ]]
}

@test "pre-push-ci: a placeholder test with a real posttest is a real suite" {
    mkdir -p "$TEST_DIR/proj"
    jq -n --arg t "$NPM_PLACEHOLDER" '{name:"fixture", version:"1.0.0", scripts:{test:$t, posttest:"exit 3"}}' \
        > "$TEST_DIR/proj/package.json"
    run_in "$TEST_DIR/proj" "git push origin main"
    [ "$status" -eq 2 ]
}

# --- What Claude Code actually reads ----------------------------------------
# On exit 2 Claude Code feeds STDERR back and drops stdout: a gate that printed
# its reason on stdout blocked with "No stderr output" — every test above merges
# the two streams (2>&1) and so could never see it. These read stderr ALONE.

# run_stderr_in <dir> <command-string> — like run_in, but $output is stderr only.
run_stderr_in() {
    local dir="$1" cmd="$2" json
    json=$(jq -n --arg c "$cmd" '{tool_name:"Bash", tool_input:{command:$c}}')
    printf '%s' "$json" > "$TEST_DIR/input.json"
    run bash -c "cd '$dir' && bash '$HOOK' < '$TEST_DIR/input.json' 2>&1 >/dev/null"
}

@test "pre-push-ci: a block states its reason and the failing check on stderr" {
    mk_red_project
    run_stderr_in "$TEST_DIR/proj" "git push origin main"
    [ "$status" -eq 2 ]
    [[ "$output" == *"BLOCKED"* ]]
    [[ "$output" == *"FAILED: Tests"* ]]
}

# --- The gate checks the repository being pushed ----------------------------
# The gate used to run the local CI of the hook's own working directory (the
# session's), whatever `cd X && git push` or `git -C X push` targeted: a push
# from another repo was blocked by a red suite it did not touch, and a red
# repo pushed that way went through because the session's dir was green.

# A Node project whose suite passes: "passes" then means checked AND green,
# not "checked nothing" (an empty dir passes whatever the gate does).
mk_green_project() {
    mkdir -p "$TEST_DIR/green"
    cat > "$TEST_DIR/green/package.json" <<'JSON'
{ "name": "green", "version": "1.0.0",
  "scripts": { "test": "echo GREEN-SUITE-RAN" } }
JSON
}

# run_from <dir> <command-string> [json-cwd] — the hook runs in <dir>; the
# payload carries `.cwd` when given, as Claude Code's hook input does.
run_from() {
    local dir="$1" cmd="$2" cwd="${3:-}" json
    if [ -n "$cwd" ]; then
        json=$(jq -n --arg c "$cmd" --arg d "$cwd" '{tool_name:"Bash", cwd:$d, tool_input:{command:$c}}')
    else
        json=$(jq -n --arg c "$cmd" '{tool_name:"Bash", tool_input:{command:$c}}')
    fi
    printf '%s' "$json" > "$TEST_DIR/input.json"
    run bash -c "cd '$dir' && bash '$HOOK' < '$TEST_DIR/input.json' 2>&1"
}

@test "pre-push-ci: cd into a red repo then push blocks, from a green dir" {
    mk_red_project; mk_empty_project
    run_from "$TEST_DIR/empty" "cd '$TEST_DIR/proj' && git push"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: cd into a green repo then push passes, from a red dir" {
    mk_red_project; mk_green_project
    run_from "$TEST_DIR/proj" "cd $TEST_DIR/green && git push origin main"
    [ "$status" -eq 0 ]
    [[ "$output" == *"GREEN-SUITE-RAN"* ]]
    [[ "$output" != *"cannot tell"* ]]
}

@test "pre-push-ci: git -C a red repo blocks, from a green dir" {
    mk_red_project; mk_empty_project
    run_from "$TEST_DIR/empty" "git -C $TEST_DIR/proj push"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: git -C a green repo passes, from a red dir" {
    mk_red_project; mk_green_project
    run_from "$TEST_DIR/proj" "git -C \"$TEST_DIR/green\" push origin main"
    [ "$status" -eq 0 ]
    [[ "$output" == *"GREEN-SUITE-RAN"* ]]
    [[ "$output" != *"cannot tell"* ]]
}

@test "pre-push-ci: a relative cd resolves against the session dir" {
    mk_red_project
    run_from "$TEST_DIR" "cd proj; git push"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: cd and -C compose, in order" {
    mk_red_project
    mkdir -p "$TEST_DIR/proj/sub"
    run_from "$TEST_DIR" "cd proj/sub && cd .. && git -C sub -C .. push"
    [ "$status" -eq 2 ]
}

# Forms the resolver does not follow keep main's behaviour (the session dir)
# and say so; the session dir is red here, so main's gate blocks them.
# A push inside a subshell, `(… git push)`, is not a trigger, as on main: a
# `(` before git also matched prose lines ("(git push from a subdir)").
@test "pre-push-ci: a push closed by a subshell paren is not a trigger, as on main" {
    mk_red_project
    run_from "$TEST_DIR/proj" "(cd $TEST_DIR/proj && git push)"
    [ "$status" -eq 0 ]
    [[ "$output" != *"Pre-push CI check"* ]]
}

@test "pre-push-ci: the payload's cwd is the base, not the hook's own dir" {
    mk_red_project; mk_empty_project
    run_from "$TEST_DIR/empty" "git push" "$TEST_DIR/proj"
    [ "$status" -eq 2 ]
}

# A target it cannot resolve keeps the old behaviour (the session's dir) and
# says so: skipping instead let a red push through that main's gate blocked.
@test "pre-push-ci: an unresolvable target falls back to the session dir, and says so" {
    mk_red_project
    run_from "$TEST_DIR/proj" 'cd "$REPO" && git push'
    [ "$status" -eq 2 ]
    [[ "$output" == *"cannot tell which repository"* ]]
}

@test "pre-push-ci: a cd to a missing dir falls back to the session dir" {
    mk_red_project
    run_from "$TEST_DIR/proj" "cd $TEST_DIR/nope && git push"
    [ "$status" -eq 2 ]
    [[ "$output" == *"cannot tell which repository"* ]]
}

@test "pre-push-ci: a brace group or builtin cd is not followed: session dir" {
    mk_red_project; mk_green_project
    run_from "$TEST_DIR/proj" "{ cd $TEST_DIR/green && git push; }"
    [ "$status" -eq 2 ]
    [[ "$output" == *"cannot tell which repository"* ]]
    run_from "$TEST_DIR/proj" "builtin cd $TEST_DIR/green && git push"
    [ "$status" -eq 2 ]
    [[ "$output" == *"cannot tell which repository"* ]]
}

@test "pre-push-ci: popd is not guessed: the push stays gated" {
    mk_red_project; mk_green_project
    run_from "$TEST_DIR/proj" "pushd $TEST_DIR/green; popd; git push"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: GIT_DIR on the push makes the target unknown" {
    mk_red_project; mk_green_project
    run_from "$TEST_DIR/proj" "GIT_DIR=$TEST_DIR/green/.git git push"
    [[ "$output" == *"cannot tell which repository"* ]]
}

@test "pre-push-ci: every pushed repository is checked, not only the first" {
    mk_red_project; mk_green_project
    run_from "$TEST_DIR/green" "git -C $TEST_DIR/green push && git -C $TEST_DIR/proj push"
    [ "$status" -eq 2 ]
    [[ "$output" == *"GREEN-SUITE-RAN"* ]]
}

@test "pre-push-ci: a push from a subdirectory checks the repository's top level" {
    mk_red_project; mk_green_project
    git -C "$TEST_DIR/proj" init -q
    mkdir -p "$TEST_DIR/proj/scripts"
    run_from "$TEST_DIR/green" "cd $TEST_DIR/proj/scripts && git push"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: a quoted parenthesis is not taken for a subshell" {
    mk_red_project; mk_green_project
    run_from "$TEST_DIR/proj" "(cd $TEST_DIR/green; echo \"(\") && git push"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: a cd in a heredoc, a pipeline or the background does not move the push" {
    mk_red_project; mk_green_project
    run_from "$TEST_DIR/proj" "$(printf 'cat <<EOF\ncd %s\nEOF\ngit push' "$TEST_DIR/green")"
    [ "$status" -eq 2 ]
    run_from "$TEST_DIR/proj" "cd $TEST_DIR/green | git push"
    [ "$status" -eq 2 ]
    run_from "$TEST_DIR/proj" "cd $TEST_DIR/green & git push"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: git -C on an earlier git does not move a later push" {
    mk_red_project; mk_green_project
    run_from "$TEST_DIR/proj" "git -C $TEST_DIR/green status && git push"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: git options taking a value do not hide the push" {
    mk_red_project
    run_from "$TEST_DIR/proj" "git --namespace foo push"
    [ "$status" -eq 2 ]
    [[ "$output" != *"cannot tell"* ]]
}

@test "pre-push-ci: a cd after the push does not move the target" {
    mk_red_project; mk_empty_project
    run_from "$TEST_DIR/proj" "git push && cd $TEST_DIR/empty"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: a prose line starting with '(git push' does not trigger" {
    mk_red_project
    run_in "$TEST_DIR/proj" "$(printf 'gh pr create --title t --body "x\n(git push origin) now checked"')"
    [ "$status" -eq 0 ]
    run_in "$TEST_DIR/proj" "$(printf 'git commit -F - <<EOF\nsubject\n\n(git push from a subdir now gated)\nEOF')"
    [ "$status" -eq 0 ]
}

# Self-application: on the real foundation, `cd <repo> && git push` from an
# unrelated directory resolves to the repo itself, not to the session's dir.
@test "pre-push-ci: the resolver finds the real foundation repo behind cd and -C" {
    local repo
    repo=$(cd "$BATS_TEST_DIRNAME/.." && pwd)
    run bash -c ". '$BATS_TEST_DIRNAME/../scripts/hooks/_policy-triggers.sh'
        git_push_target_dir 'cd $repo && git push origin main' '$TEST_DIR'
        git_push_target_dir 'git -C $repo/scripts -C .. push' '$TEST_DIR'"
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = "$repo" ]
    [ "${lines[1]}" = "$repo" ]
}

@test "pre-push-ci: a cd closed in its own subshell does not move the push" {
    mk_red_project; mk_empty_project
    run_from "$TEST_DIR/proj" "(cd $TEST_DIR/empty) && git push"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: a cd on the right of a pipe does not move the push" {
    mk_red_project; mk_green_project
    run_from "$TEST_DIR/proj" "echo x | cd $TEST_DIR/green; git push"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: a background job before the push is not followed: session dir" {
    mk_red_project; mk_green_project
    run_from "$TEST_DIR/proj" "true & cd $TEST_DIR/green && git push"
    [ "$status" -eq 2 ]
    [[ "$output" == *"cannot tell which repository"* ]]
}

# Second fresh review: each a cd or repository switch the first resolver
# followed wrongly; all now fall back to the session dir (red), as on main.
@test "pre-push-ci: a monorepo app dir keeps its own suite" {
    mkdir -p "$TEST_DIR/mono/app"
    git -C "$TEST_DIR/mono" init -q
    printf '{"name":"app","scripts":{"test":"exit 1"}}' > "$TEST_DIR/mono/app/package.json"
    run_from "$TEST_DIR/mono/app" "git push"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: a cd in a backgrounded list does not move the push" {
    mk_red_project; mk_green_project
    run_from "$TEST_DIR/proj" "cd $TEST_DIR/green && make & git push"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: a cd inside a quoted script does not move the push" {
    mk_red_project; mk_green_project
    run_from "$TEST_DIR/proj" "bash -c 'npm ci; cd $TEST_DIR/green; ls' && git push"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: -C after GIT_DIR or --git-dir does not make the repo known" {
    mk_red_project; mk_green_project
    run_from "$TEST_DIR/proj" "GIT_DIR=$TEST_DIR/proj/.git git -C $TEST_DIR/green push"
    [ "$status" -eq 2 ]
    run_from "$TEST_DIR/proj" "git --git-dir=$TEST_DIR/proj/.git -C $TEST_DIR/green push"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: a cd in a piped brace group does not move the push" {
    mk_red_project; mk_green_project
    run_from "$TEST_DIR/proj" "{ cd $TEST_DIR/green; } | cat; git push"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: a cd in a branch that may not run does not move the push" {
    mk_red_project; mk_green_project
    run_from "$TEST_DIR/proj" "if false; then cd $TEST_DIR/green; fi; git push"
    [ "$status" -eq 2 ]
    run_from "$TEST_DIR/proj" "case x in a) cd $TEST_DIR/green;; esac; git push"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: a quoted tilde is a literal directory, not HOME" {
    mk_red_project
    mkdir -p "$TEST_DIR/proj/~"
    run_from "$TEST_DIR/proj" "cd '~' && git push"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Pre-push CI check: $TEST_DIR/proj/~"* ]] || [[ "$output" == *"/proj/~ ==="* ]]
}

# Third fresh review.
@test "pre-push-ci: a cd that only runs if a test passes is not followed" {
    mk_red_project; mk_green_project
    run_from "$TEST_DIR/proj" "false && cd $TEST_DIR/green; git push"
    [ "$status" -eq 2 ]
    run_from "$TEST_DIR/proj" "[ -d /nope ] && cd $TEST_DIR/green; git push"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: chained cd steps are still followed" {
    mk_red_project
    mkdir -p "$TEST_DIR/proj/sub"
    mk_green_project
    run_from "$TEST_DIR/green" "cd $TEST_DIR/proj/sub && cd .. && git push"
    [ "$status" -eq 2 ]
    [[ "$output" != *"cannot tell"* ]]
}

@test "pre-push-ci: a cd inside a comment is not followed" {
    mk_red_project; mk_green_project
    run_from "$TEST_DIR/proj" "$(printf 'echo hi # note; cd %s\ngit push' "$TEST_DIR/green")"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: cd .. after a symlink goes back the way the shell does" {
    mk_red_project; mk_green_project
    mkdir -p "$TEST_DIR/home"
    mkdir -p "$TEST_DIR/phys/data/proj"
    ln -s "$TEST_DIR/phys/data/proj" "$TEST_DIR/home/link"
    mv "$TEST_DIR/proj" "$TEST_DIR/home/proj"
    # logical: home/link/.. = home -> -C proj = home/proj (red)
    run_from "$TEST_DIR/green" "cd $TEST_DIR/home/link && cd .. && git -C proj push"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: prose naming '(git push' in a PR body does not trigger" {
    mk_red_project
    run_in "$TEST_DIR/proj" 'gh pr create --title t --body "the gate now follows (git push from a subdir)."'
    [ "$status" -eq 0 ]
}

@test "pre-push-ci: one repository is checked once even when two pushes reach it" {
    mk_green_project
    git -C "$TEST_DIR/green" init -q
    mkdir -p "$TEST_DIR/green/scripts"
    run_from "$TEST_DIR/green" "cd scripts; git push origin a; cd ..; git push origin b"
    [[ "$output" != *"cannot tell"* ]]
    [ "$status" -eq 0 ]
    [ "$(grep -c GREEN-SUITE-RAN <<<"$output")" -eq 1 ]
}

# Fourth fresh review.
@test "pre-push-ci: a second push in the same step keeps the old behaviour" {
    mk_red_project; mk_green_project
    run_from "$TEST_DIR/proj" "git -C $TEST_DIR/green push & git -C $TEST_DIR/proj push"
    [ "$status" -eq 2 ]
    run_from "$TEST_DIR/proj" "git -C $TEST_DIR/green push || git -C $TEST_DIR/proj push"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: a repository reached through a symlink runs once" {
    mk_green_project
    git -C "$TEST_DIR/green" init -q
    mkdir -p "$TEST_DIR/green/scripts"
    ln -s "$TEST_DIR/green" "$TEST_DIR/glink"
    run_from "$TEST_DIR/glink/scripts" "git push origin a; cd ..; git push origin b"
    [ "$status" -eq 0 ]
    [ "$(grep -c GREEN-SUITE-RAN <<<"$output")" -eq 1 ]
}

@test "pre-push-ci: a long command resolves fast" {
    mk_green_project
    local cmd i
    cmd=$(for i in $(seq 1 3000); do printf 'echo %s\n' "$i"; done; printf 'git push')
    SECONDS=0
    run_from "$TEST_DIR/green" "$cmd"
    [ "$status" -eq 0 ]
    [ "$SECONDS" -lt 10 ]
}

# Fifth fresh review: the gate runs a suite chosen by the command's text,
# before the user approves the push. Only a repository under the session's
# project or a declared root is followed; any other keeps main's behaviour.
@test "pre-push-ci: a repo outside the session and the trusted roots is not run" {
    mk_red_project; mk_green_project
    unset PRE_PUSH_CI_TRUSTED_ROOTS
    run_from "$TEST_DIR/green" "cd $TEST_DIR/proj && git push" "$TEST_DIR/green"
    [ "$status" -eq 0 ]
    [[ "$output" == *"GREEN-SUITE-RAN"* ]]
    [[ "$output" == *"not in the session's repository"* ]]
    run_from "$TEST_DIR/proj" "git -C $TEST_DIR/green push" "$TEST_DIR/proj"
    [ "$status" -eq 2 ]
    [[ "$output" != *"GREEN-SUITE-RAN"* ]]
}

@test "pre-push-ci: a dir of the session's repository needs no trusted root" {
    mk_green_project
    mkdir -p "$TEST_DIR/green/app"
    printf '{ "scripts": { "test": "exit 1" } }' > "$TEST_DIR/green/app/package.json"
    git -C "$TEST_DIR/green" init -q
    unset PRE_PUSH_CI_TRUSTED_ROOTS
    run_from "$TEST_DIR/green" "cd app && git push" "$TEST_DIR/green"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: a trusted root may start with ~ and a missing root is skipped" {
    mk_red_project; mk_green_project
    HOME="$TEST_DIR" PRE_PUSH_CI_TRUSTED_ROOTS="$TEST_DIR/none:~" \
        run_from "$TEST_DIR/green" "cd $TEST_DIR/proj && git push" "$TEST_DIR/green"
    [ "$status" -eq 2 ]
    [[ "$output" != *"not in the session's repository"* ]]
}

@test "pre-push-ci: a root is a whole directory, not a name prefix" {
    mk_green_project
    mkdir -p "$TEST_DIR/trusted-not"
    printf '{ "scripts": { "test": "exit 1" } }' > "$TEST_DIR/trusted-not/package.json"
    mkdir -p "$TEST_DIR/trusted"
    PRE_PUSH_CI_TRUSTED_ROOTS="$TEST_DIR/trusted" \
        run_from "$TEST_DIR/green" "cd $TEST_DIR/trusted-not && git push" "$TEST_DIR/green"
    [ "$status" -eq 0 ]
    [[ "$output" == *"GREEN-SUITE-RAN"* ]]
}

@test "pre-push-ci: 'push' inside a branch, an option or a path is not a second push" {
    mk_red_project; mk_green_project
    cp -r "$TEST_DIR/proj" "$TEST_DIR/pushkit"
    run_from "$TEST_DIR/green" "cd $TEST_DIR/proj && git push -u origin fix/pre-push-ci"
    [ "$status" -eq 2 ]
    [[ "$output" != *"cannot tell"* ]]
    run_from "$TEST_DIR/green" "cd $TEST_DIR/proj && git push --push-option=ci.skip"
    [ "$status" -eq 2 ]
    [[ "$output" != *"cannot tell"* ]]
    run_from "$TEST_DIR/green" "git -C $TEST_DIR/pushkit push"
    [ "$status" -eq 2 ]
    [[ "$output" != *"cannot tell"* ]]
}

@test "pre-push-ci: a second push in a subshell still keeps the old behaviour" {
    mk_red_project; mk_green_project
    run_from "$TEST_DIR/proj" "git -C $TEST_DIR/green push || (git -C $TEST_DIR/proj push)"
    [ "$status" -eq 2 ]
}

# git -C calls chdir(): `..` is taken from the physical directory, not the
# shell's logical one.
@test "pre-push-ci: git -C .. after a cd through a symlink is physical, as git does" {
    mkdir -p "$TEST_DIR/phys/data/proj" "$TEST_DIR/home"
    printf '{ "scripts": { "test": "exit 1" } }' > "$TEST_DIR/phys/data/package.json"
    printf '{ "scripts": { "test": "echo GREEN-SUITE-RAN" } }' > "$TEST_DIR/home/package.json"
    ln -s "$TEST_DIR/phys/data/proj" "$TEST_DIR/home/link"
    run_from "$TEST_DIR/home" "cd link && git -C .. push" "$TEST_DIR/home"
    [ "$status" -eq 2 ]
    [[ "$output" != *"GREEN-SUITE-RAN"* ]]
}

# Sixth fresh review.
@test "pre-push-ci: a session dir that is no repository trusts nothing below it" {
    mkdir -p "$TEST_DIR/home/evil"
    printf '{ "scripts": { "test": "exit 1" } }' > "$TEST_DIR/home/evil/package.json"
    unset PRE_PUSH_CI_TRUSTED_ROOTS
    run_from "$TEST_DIR/home" "cd evil && git push" "$TEST_DIR/home"
    [ "$status" -eq 0 ]
    [[ "$output" == *"not in the session's repository"* ]]
}

# mk_repo_with_worktree: $TEST_DIR/R (green, one commit) and its worktree
# $TEST_DIR/R-wt beside it, holding a red suite.
mk_repo_with_worktree() {
    mkdir -p "$TEST_DIR/R"
    printf '{ "scripts": { "test": "echo GREEN-SUITE-RAN" } }' > "$TEST_DIR/R/package.json"
    git -C "$TEST_DIR/R" init -q
    git -C "$TEST_DIR/R" add package.json
    git -C "$TEST_DIR/R" -c user.name=t -c user.email=t@t commit -qm init
    git -C "$TEST_DIR/R" worktree add -q "$TEST_DIR/R-wt" -b wt
    printf '{ "scripts": { "test": "exit 1" } }' > "$TEST_DIR/R-wt/package.json"
}

@test "pre-push-ci: a worktree beside the session's repo is followed" {
    mk_repo_with_worktree
    unset PRE_PUSH_CI_TRUSTED_ROOTS
    run_from "$TEST_DIR/R" "cd ../R-wt && git push" "$TEST_DIR/R"
    [ "$status" -eq 2 ]
    [[ "$output" != *"not in the session's repository"* ]]
}

@test "pre-push-ci: a session in a worktree follows a push to the main checkout" {
    mk_repo_with_worktree
    unset PRE_PUSH_CI_TRUSTED_ROOTS
    run_from "$TEST_DIR/R-wt" "git -C ../R push" "$TEST_DIR/R-wt"
    [ "$status" -eq 0 ]
    [[ "$output" == *"GREEN-SUITE-RAN"* ]]
}

@test "pre-push-ci: a push not led by git is reported, not guessed" {
    mk_red_project; mk_green_project
    run_from "$TEST_DIR/green" "echo y | git -C $TEST_DIR/proj push" "$TEST_DIR/green"
    [[ "$output" == *"cannot tell"* ]]
}

@test "pre-push-ci: a push from an app dir also runs the repository's own suite" {
    mkdir -p "$TEST_DIR/R/website"
    git -C "$TEST_DIR/R" init -q
    printf '{ "scripts": { "test": "exit 1" } }' > "$TEST_DIR/R/package.json"
    printf '{ "scripts": { "test": "echo GREEN-SUITE-RAN" } }' > "$TEST_DIR/R/website/package.json"
    run_from "$TEST_DIR/R" "cd website && git push" "$TEST_DIR/R"
    [ "$status" -eq 2 ]
    [[ "$output" == *"GREEN-SUITE-RAN"* ]]
}
