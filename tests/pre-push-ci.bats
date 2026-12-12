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

# --- A push that may leave from another directory ---------------------------
# The hook runs in the session's directory, before the user approves the
# command. `cd OTHER && git push` was blocked by the SESSION's red suite while
# OTHER was green (seen on a real fleet sync). Guessing OTHER from the text
# failed review after review, and running OTHER's suite would run code the
# command chose, before approval. So: a push that may leave from elsewhere is
# not checked here (its repository's own hooks and CI check it); a push from
# the session's directory is checked as before. A relative name other than
# `.` counts as leaving: the shell's cd may take it from CDPATH.

# A Node project whose suite passes: "passes" then means checked AND green.
mk_green_project() {
    mkdir -p "$TEST_DIR/green"
    cat > "$TEST_DIR/green/package.json" <<'JSON'
{ "name": "green", "version": "1.0.0",
  "scripts": { "test": "echo GREEN-SUITE-RAN" } }
JSON
}

# run_from <dir> <command-string> — the hook runs in <dir>, and the payload
# carries `.cwd` = <dir>, as Claude Code's hook input does.
run_from() {
    local dir="$1" cmd="$2" json
    json=$(jq -n --arg c "$cmd" --arg d "$dir" '{tool_name:"Bash", cwd:$d, tool_input:{command:$c}}')
    printf '%s' "$json" > "$TEST_DIR/input.json"
    run bash -c "cd '$dir' && bash '$HOOK' < '$TEST_DIR/input.json' 2>&1"
}

@test "pre-push-ci: cd into another repo then push is not blocked by the session's suite" {
    mk_red_project; mk_green_project
    run_from "$TEST_DIR/proj" "cd $TEST_DIR/green && git push origin main"
    [ "$status" -eq 0 ]
    [[ "$output" == *"not run here"* ]]
    [[ "$output" != *"GREEN-SUITE-RAN"* ]]
    [[ "$output" != *"BLOCKED"* ]]
}

@test "pre-push-ci: no form that leaves the session's directory runs a suite" {
    mk_red_project; mk_green_project
    local c
    for c in "git -C $TEST_DIR/green push" "pushd $TEST_DIR/green && git push" \
             "cd $TEST_DIR/green&&git push" "cd && git push" "cd - ; git push" \
             "popd; git push" "GIT_DIR=$TEST_DIR/green/.git git push" \
             "git --git-dir=$TEST_DIR/green/.git push" "git --work-tree $TEST_DIR/green push" \
             "(cd $TEST_DIR/green; git push origin main)" "cd sub && git push" \
             "cd '$TEST_DIR/green' && git push" "cd ../proj && git push" \
             "git --version; cd $TEST_DIR/green; git push" \
             "GIT_TRACE=1 git -C $TEST_DIR/green push"; do
        run_from "$TEST_DIR/proj" "$c"
        [ "$status" -eq 0 ] || { echo "ran a suite for: $c"; false; }
        [[ "$output" == *"not run here"* ]] || { echo "no notice for: $c"; false; }
    done
}

@test "pre-push-ci: a cd to the session's own directory still gates the push" {
    mk_red_project
    ln -s "$TEST_DIR/proj" "$TEST_DIR/plink"
    local c
    for c in "cd $TEST_DIR/proj && git push" "cd '$TEST_DIR/proj' && git push" \
             "cd \"$TEST_DIR/proj/\" && git push" "cd . && git push" \
             "cd $TEST_DIR/plink && git push" "git -C . push" "git -C $TEST_DIR/proj push" \
             "cd -- $TEST_DIR/proj && git push"; do
        run_from "$TEST_DIR/proj" "$c"
        [ "$status" -eq 2 ] || { echo "not gated: $c"; false; }
    done
}

@test "pre-push-ci: a cd named only in a commit message does not skip the gate" {
    mk_red_project
    run_from "$TEST_DIR/proj" "git commit -m 'docs: cd elsewhere first' && git push"
    [ "$status" -eq 2 ]
}

# Eighth fresh review: words that do not move the push must not skip it.
@test "pre-push-ci: a cd or -C that does not move the push still gates it" {
    mk_red_project
    local c
    for c in "git commit --amend -C HEAD && git push" "git push && cd .." \
             "git push origin main && make -C build" "grep -C 3 foo f && git push" \
             "git rev-parse --git-dir && git push" "echo cd x && git push" \
             "gh pr create --body 'run cd x' && git push" \
             "cd \"\$PWD\" && git push" "cd ./ && git push" "git -C ./ push" \
             "cd $TEST_DIR/proj/ && git push" "cd /tmp && cd $TEST_DIR/proj && git push" \
             "git -C /tmp status && git push" "git -C /tmp tag push && git push"; do
        run_from "$TEST_DIR/proj" "$c"
        [ "$status" -eq 2 ] || { echo "not gated: $c"; false; }
    done
}

@test "pre-push-ci: a cd inside a heredoc body does not skip the gate" {
    mk_red_project
    run_from "$TEST_DIR/proj" "$(printf "git commit -F - <<'EOF'\ncd elsewhere\nEOF\ngit push")"
    [ "$status" -eq 2 ]
    run_from "$TEST_DIR/proj" "$(printf 'cat <<-X >f\n\tcd elsewhere\n\tX\ngit push')"
    [ "$status" -eq 2 ]
}

@test "pre-push-ci: a cd on a line after a heredoc still counts" {
    mk_red_project; mk_green_project
    run_from "$TEST_DIR/proj" "$(printf "cat <<'EOF' >f\nx\nEOF\ncd $TEST_DIR/green\ngit push")"
    [ "$status" -eq 0 ]
    [[ "$output" == *"not run here"* ]]
    run_from "$TEST_DIR/proj" "$(printf 'cat <<-X >f\n\tx\n\tX\ncd %s\ngit push' "$TEST_DIR/green")"
    [ "$status" -eq 0 ]
    [[ "$output" == *"not run here"* ]]
}

@test "pre-push-ci: the real foundation repo, pushed by cd to itself, is gated" {
    local repo
    repo=$(cd "$BATS_TEST_DIRNAME/.." && pwd)
    run bash -c "source '$repo/scripts/hooks/_policy-triggers.sh' && git_push_moves_dir 'cd $repo && git push' '$repo'"
    [ "$status" -eq 1 ]
    run bash -c "source '$repo/scripts/hooks/_policy-triggers.sh' && git_push_moves_dir 'cd $repo/website && git push' '$repo'"
    [ "$status" -eq 0 ]
}

# Ninth fresh review: heredoc forms the skipper misread.
@test "pre-push-ci: heredoc delimiters are read as the shell reads them" {
    mk_red_project; mk_green_project
    # Body lines are not commands: the push stays gated.
    run_from "$TEST_DIR/proj" "$(printf 'cat <<\\EOF >f\ncd /tmp\nEOF\ngit push')"
    [ "$status" -eq 2 ] || { echo "<<\\EOF"; false; }
    run_from "$TEST_DIR/proj" "$(printf 'cat <<EOF >f\n\tEOF\ncd /tmp\nEOF\ngit push')"
    [ "$status" -eq 2 ] || { echo "tab without <<-"; false; }
    # The body ends where the shell ends it: a cd after it counts.
    run_from "$TEST_DIR/proj" "$(printf "cat <<'END-OF-TEXT' >f\nx\nEND-OF-TEXT\ncd %s\ngit push" "$TEST_DIR/green")"
    [ "$status" -eq 0 ] || { echo "dashed delimiter"; false; }
    [[ "$output" == *"not run here"* ]]
    run_from "$TEST_DIR/proj" "$(printf "git commit -m 'see a <<EOF example'\ncd %s\ngit push" "$TEST_DIR/green")"
    [ "$status" -eq 0 ] || { echo "<<EOF in a message"; false; }
    [[ "$output" == *"not run here"* ]]
    run_from "$TEST_DIR/proj" "$(printf 'echo $((1<<2))\ncd %s\ngit push' "$TEST_DIR/green")"
    [ "$status" -eq 0 ] || { echo "arithmetic shift"; false; }
}
