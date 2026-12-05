#!/usr/bin/env bats

# =============================================================================
# A guard must not miss a match because its input is LONG.
#
# The policies run under `set -euo pipefail` (command-validator.sh sets it).
# Written `echo "$x" | grep -q RE`, a check fails OPEN on a large input: grep
# matches early and exits, the writer dies of SIGPIPE, pipefail turns the
# pipeline into a failure, and the `if` reads "no match". A `sudo` followed by
# a big heredoc was let through 0 times out of 20 before the fix.
#
# Inputs go through FILES: one argv or env string is capped at 128 KB, and an
# input that size would fail with "Argument list too long" instead of
# replaying the bug.
# =============================================================================

load 'test_helper'

HOOKS="$BASE_DIR/scripts/hooks"

setup() {
    setup_test_dir
    # ~400 KB of filler: far past the 64 KB pipe buffer, so the writer is
    # still writing when grep exits.
    awk 'BEGIN { for (i = 0; i < 5000; i++) printf "%080d\n", i }' > "$TEST_DIR/pad"
}
teardown() { teardown_test_dir; }

# long_input <first line> [last line] — writes $TEST_DIR/in: the line, the
# filler, then the optional last line.
long_input() {
    { printf '%s\n' "$1"; cat "$TEST_DIR/pad"; [ -z "${2:-}" ] || printf '%s\n' "$2"; } > "$TEST_DIR/in"
}

# in_pipefail <file to source> <function> — call it on $TEST_DIR/in the way the
# hooks run: sourced under set -euo pipefail.
#
# The caller's shell EXPORTS the names the guards use (CI runners export CMD).
# In bash a local shadowing an exported name is exported too, so without
# `local +x` the whole input rides into every exec and fails it (E2BIG).
in_pipefail() {
    run env CMD=x CONTENT=x INPUT=x FILE=x \
        bash -c "set -euo pipefail; . '$1'; $2 \"\$(cat '$TEST_DIR/in')\""
}

@test "sigpipe: the filler is past the pipe buffer (control)" {
    [ "$(wc -c < "$TEST_DIR/pad")" -gt 300000 ]
}

@test "sigpipe: command-validator blocks sudo followed by a long heredoc (exit 2)" {
    skip_if_no_jq
    long_input "sudo rm -rf /tmp/x"
    jq -n --rawfile c "$TEST_DIR/in" '{tool_name:"Bash", tool_input:{command:$c}}' > "$TEST_DIR/input.json"
    run bash -c "env CMD=x INPUT=x bash '$HOOKS/command-validator.sh' < '$TEST_DIR/input.json' 2>&1"
    [ "$status" -eq 2 ]
    [[ "$output" == *BLOCKED* ]] || false
}

@test "sigpipe: secret-scan blocks a key in a long write when the shell exports INPUT" {
    # Exported INPUT made jq fail E2BIG, CONTENT came back empty, and the
    # hook exited 0: a long file holding a key was written unscanned.
    skip_if_no_jq
    # A fake key, assembled at run time so this file holds none.
    long_input "aws_key = AKIA$(printf 'Q%.0s' 1 2 3 4 5 6 7 8 9 0 1 2 3 4 5 6)"
    jq -n --rawfile c "$TEST_DIR/in" '{tool_name:"Write", tool_input:{file_path:"x.txt", content:$c}}' > "$TEST_DIR/input.json"
    run bash -c "env INPUT=x CONTENT=x bash '$HOOKS/secret-scan.sh' < '$TEST_DIR/input.json' 2>&1"
    [ "$status" -eq 2 ]
    [[ "$output" == *"AWS access key"* ]] || false
}

@test "sigpipe: dangerous-commands policy denies long sudo, passwd, mkfs, systemctl stop" {
    local c
    for c in "sudo ls" "passwd root" "mkfs.ext4 /dev/sdz" "systemctl stop sshd"; do
        long_input "$c"
        in_pipefail "$HOOKS/_policy-dangerous-commands.sh" validate_command
        # Status 1 alone would also be a crash under set -eu: require the verdict.
        [ "$status" -eq 1 ] && [[ "$output" == *BLOCKED* ]] \
            || { echo "not denied: $c (status $status)"; printf '%s\n' "$output" | tail -5; false; }
    done
}

@test "sigpipe: destructive-sql policy denies a long DROP TABLE" {
    long_input "psql -c 'drop table users'"
    in_pipefail "$HOOKS/_policy-destructive-sql.sh" check_destructive_command
    [ "$status" -eq 1 ]
    [[ "$output" == *BLOCKED* ]] || false
}

@test "sigpipe: is_git_commit_command sees a commit before a long tail" {
    long_input "git commit -m x"
    in_pipefail "$HOOKS/_policy-triggers.sh" is_git_commit_command
    [ "$status" -eq 0 ]
}

@test "sigpipe: is_git_push_command sees a push before a long tail" {
    long_input "git push origin main"
    in_pipefail "$HOOKS/_policy-triggers.sh" is_git_push_command
    [ "$status" -eq 0 ]
}

@test "sigpipe: hook_command_uses_legacy_contract reads a long modern hook as modern" {
    # A stdin read first, a TOOL_INPUT mention after the filler: the stdin
    # check must win, so the hook is NOT legacy (return 1).
    long_input 'input=$(cat)' 'echo $TOOL_INPUT'
    in_pipefail "$BASE_DIR/scripts/lib/common.sh" hook_command_uses_legacy_contract
    [ "$status" -eq 1 ]
}

# piped_greps <file>... — echo/printf piped into grep whose exit status is
# used. Backslash-continued lines are joined first, so a pipe split over two
# lines is still one statement. A pipeline whose status is discarded with
# `|| true` (only its OUTPUT is read) is allowed: SIGPIPE cannot flip it.
piped_greps() {
    awk '{ while (/\\$/ && (getline nxt) > 0) { sub(/\\$/, ""); $0 = $0 " " nxt } print FILENAME ":" FNR ": " $0 }' "$@" \
        | grep -E '(^|[^a-zA-Z_])(echo|printf)([[:space:]][^|]*)?\|[[:space:]]*grep([[:space:]]|$)' \
        | grep -vF '|| true'
}

@test "sigpipe: the drift scan flags a planted pipe, split or not (control)" {
    cat > "$TEST_DIR/bad.sh" <<'EOF'
f() {
  printf '%s' "$(g "$1")" \
    | grep -qE 'x'
}
if echo "$x" | grep -E -q y; then :; fi
m=$(printf '%s' "$c" | grep -oE z | head -n1 || true)
EOF
    run piped_greps "$TEST_DIR/bad.sh"
    [ "$(printf '%s\n' "$output" | grep -c .)" -eq 2 ]
    [[ "$output" == *"grep -qE"* ]] || false
    [[ "$output" == *"grep -E -q"* ]] || false
}

@test "sigpipe: no echo/printf piped into grep remains in the guards" {
    # Drift guard: the class is fixed by construction, not case by case.
    run piped_greps "$HOOKS"/*.sh "$BASE_DIR/scripts/lib/common.sh"
    [ -z "$output" ] || { echo "$output"; false; }
}
