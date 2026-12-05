#!/usr/bin/env bats

# =============================================================================
# An exported variable name must not disarm a hook on a long input (#707).
#
# In bash a variable whose name the caller's environment EXPORTS stays
# exported when the hook assigns it, and so does a `local` that shadows it:
# the whole tool input then rides into the environment of every program the
# hook runs. Past 128 KB (one env string's cap) each exec fails with E2BIG,
# jq returns nothing, and a hook that reads "no input" exits 0: it lets the
# write or command through.
#
# The fix is structural, so the guard is too:
#   - every hook that reads stdin un-exports, before anything else, every name
#     it assigns (derived from its source here, never a hand-kept list);
#   - every `local` under scripts/hooks/ is `local +x`.
# =============================================================================

load 'test_helper'

HOOKS="$BASE_DIR/scripts/hooks"

# The names the planted environment exports: what a user's shell or a CI
# runner may export (the GitHub runner exports CMD).
PLANT="INPUT=x CMD=x CONTENT=x FILE=x RESULT=x"

setup() {
    setup_test_dir
    # ~240 KB of filler: well past one env string's 128 KB cap.
    awk 'BEGIN { for (i = 0; i < 3000; i++) printf "%080d\n", i }' > "$TEST_DIR/pad"
}
teardown() { teardown_test_dir; }

# tool_json <tool> <field> <first line> [path] — tool input JSON on
# $TEST_DIR/in.json: the line, then the filler, as tool_input.<field>.
tool_json() {
    { printf '%s\n' "$3"; cat "$TEST_DIR/pad"; } > "$TEST_DIR/in"
    jq -n --rawfile c "$TEST_DIR/in" --arg t "$1" --arg f "$2" --arg p "${4:-x.txt}" \
        '{tool_name:$t, tool_input:({file_path:$p} + {($f):$c})}' > "$TEST_DIR/in.json"
}

# blocks_both <hook> [env...] — the hook must block (exit 2) on the same input
# with a clean environment (control: the setup really triggers it) AND with
# the planted exported names.
blocks_both() {
    local hook="$1"; shift
    run env "$@" bash "$HOOKS/$hook" < "$TEST_DIR/in.json"
    [ "$status" -eq 2 ] || { echo "control: $hook did not block (status $status)"; echo "$output" | tail -3; false; }
    # shellcheck disable=SC2086  # PLANT is a word list on purpose
    run env "$@" $PLANT bash "$HOOKS/$hook" < "$TEST_DIR/in.json"
    [ "$status" -eq 2 ] || { echo "$hook let it through with exported names (status $status)"; echo "$output" | tail -3; false; }
}

# --- behaviour: each blocking hook, long input, names exported --------------

@test "exported: config-protection blocks a long write to a linter config" {
    skip_if_no_jq
    cd "$TEST_DIR" && echo '{}' > .eslintrc.json
    tool_json Write content '{"rules": {}}' .eslintrc.json
    blocks_both config-protection.sh
}

@test "exported: lessons-budget-guard blocks a long write over the budget" {
    skip_if_no_jq
    mkdir -p "$TEST_DIR/home/.claude/rules"
    echo '- a' > "$TEST_DIR/home/.claude/rules/lessons.md"
    tool_json Write content '- b' "$TEST_DIR/home/.claude/rules/lessons.md"
    blocks_both lessons-budget-guard.sh -u LESSONS_BUDGET HOME="$TEST_DIR/home"
}

@test "exported: zsh-pipestatus-guard blocks a long PIPESTATUS read under zsh" {
    skip_if_no_jq
    tool_json Bash command 'false | true; echo "${PIPESTATUS[0]}"'
    # CLAUDE_CODE_SHELL outranks SHELL in the hook: clear it.
    blocks_both zsh-pipestatus-guard.sh -u CLAUDE_CODE_SHELL SHELL=/usr/bin/zsh
}

@test "exported: pre-commit-tests blocks a long commit when tests fail" {
    skip_if_no_jq
    cd "$TEST_DIR" && printf '{"scripts":{"test":"exit 1"}}\n' > package.json
    tool_json Bash command 'git commit -m x'
    blocks_both pre-commit-tests.sh
}

@test "exported: pre-push-ci blocks a long push when tests fail" {
    skip_if_no_jq
    cd "$TEST_DIR" && printf '{"scripts":{"test":"exit 1"}}\n' > package.json
    tool_json Bash command 'git push origin main'
    blocks_both pre-push-ci.sh
}

@test "exported: pre-deploy-build blocks a long deploy when the build fails" {
    skip_if_no_jq
    cd "$TEST_DIR" && printf '{"scripts":{"build":"exit 1","deploy":"true"}}\n' > package.json
    tool_json Bash command 'npm run deploy'
    blocks_both pre-deploy-build.sh
}

@test "exported: destructive-ops blocks a long DROP TABLE" {
    skip_if_no_jq
    tool_json Bash command "psql -c 'DROP TABLE users'"
    blocks_both destructive-ops.sh
}

@test "exported: destructive-migration blocks a long migration with DROP" {
    skip_if_no_jq
    tool_json Write content 'DROP TABLE users;' migrations/001_x.sql
    blocks_both destructive-migration.sh
}

@test "exported: bash-write-guard blocks a long command writing .env" {
    skip_if_no_jq
    cd "$TEST_DIR" && echo 'A=1' > .env
    tool_json Bash command 'echo hi > .env; :'
    blocks_both bash-write-guard.sh
}

# --- structure: derived names, drift guard ------------------------------------

# assigned_names <file> — every name the file assigns: NAME=, NAME+=, the
# targets of read and for. Names declared `local` are left to the +x check;
# IFS and the standard environment are never un-exported.
assigned_names() {
    local f="$1"
    {
        grep -vE '^[[:space:]]*#' "$f" | grep -oE '^[[:space:]]*[A-Za-z_][A-Za-z0-9_]*\+?=' | tr -d ' \t+='
        grep -vE '^[[:space:]]*#' "$f" | grep -oE '\bfor[[:space:]]+[A-Za-z_][A-Za-z0-9_]*[[:space:]]+in\b' | awk '{ print $2 }'
        # read in command position only (not the word in a message).
        grep -vE '^[[:space:]]*#' "$f" \
            | grep -oE '(^|[;|&]|while|IFS=[^[:space:]]*)[[:space:]]*read([[:space:]]+-[a-zA-Z]+)*([[:space:]]+[A-Za-z_][A-Za-z0-9_]*)+' \
            | sed -E 's/^.*read//' | awk '{ for (i = 1; i <= NF; i++) if ($i !~ /^-/) print $i }'
    } | LC_ALL=C sort -u | grep -vxE 'IFS|PATH|HOME|LANG|LC_ALL|SHELL' \
      | grep -vxF -f <(local_names "$f"; echo '#none#') || true
}

# local_names <file> — names declared with local.
local_names() {
    grep -oE '^[[:space:]]*local([[:space:]]+[-+][a-zA-Z]+)*[[:space:]]+[^;#]*' "$1" \
        | sed -E 's/^[[:space:]]*local([[:space:]]+[-+][a-zA-Z]+)*//' \
        | grep -oE '(^|[[:space:]])[A-Za-z_][A-Za-z0-9_]*' | tr -d ' \t' | LC_ALL=C sort -u
}

# unexported_names <file> — the names on its export -n lines.
unexported_names() {
    grep -E '^export -n ' "$1" | sed -E 's/^export -n //; s/[[:space:]]*2>.*$//' | tr ' ' '\n' | grep . | LC_ALL=C sort -u
}

# exported_name_gaps <hook>... — for each hook that reads stdin, a line per
# problem: no export -n before the stdin read, or an assigned name missing.
exported_name_gaps() {
    local f first_read first_unexport missing
    for f in "$@"; do
        first_read=$(grep -nE '\$\(cat( 2>/dev/null)?( \|\||\)| \|)|^[[:space:]]*cat( 2>/dev/null)? \|' "$f" | head -1 | cut -d: -f1)
        [ -n "$first_read" ] || continue
        first_unexport=$(grep -nE '^export -n ' "$f" | head -1 | cut -d: -f1)
        if [ -z "$first_unexport" ] || [ "$first_unexport" -gt "$first_read" ]; then
            echo "$(basename "$f"): no export -n before the stdin read (line $first_read)"
            continue
        fi
        missing=$(LC_ALL=C comm -23 <(assigned_names "$f") <(unexported_names "$f") | tr '\n' ' ')
        [ -z "$missing" ] || echo "$(basename "$f"): assigned but not un-exported: $missing"
    done
}

# exportable_locals <file>... — local declarations without +x, wherever they
# sit on the line (`f() { local a="$1"; }` included).
exportable_locals() {
    awk '$0 !~ /^[ \t]*#/ {
        s = ";" $0
        while (match(s, /([;{&|(]|then|do|else)[ \t]*local([ \t]+[^;]*|$)/)) {
            m = substr(s, RSTART, RLENGTH)
            if (m !~ /local[ \t]+\+/) print FILENAME ":" FNR ": " m
            s = substr(s, RSTART + RLENGTH)
        }
    }' "$@"
}

@test "exported: the drift scan flags a planted hook and a planted local (control)" {
    cat > "$TEST_DIR/late.sh" <<'EOF'
#!/usr/bin/env bash
INPUT=$(cat 2>/dev/null || true)
export -n INPUT
EOF
    cat > "$TEST_DIR/partial.sh" <<'EOF'
#!/usr/bin/env bash
export -n INPUT 2>/dev/null || true
INPUT=$(cat 2>/dev/null || true)
  CMD="$INPUT"
while IFS= read -r line; do :; done <<<"$CMD"
for seg in a; do :; done
f() { local +x ok="$1"; ok=1; }
EOF
    cat > "$TEST_DIR/locals.sh" <<'EOF'
f() { local a="$1"; local +x b; local -a c; }
g() {
  local d="$1"
  local +x e
  # a comment naming a local variable is prose
}
EOF
    run exported_name_gaps "$TEST_DIR/late.sh" "$TEST_DIR/partial.sh"
    [[ "$output" == *"late.sh: no export -n before the stdin read"* ]] || false
    [[ "$output" == *"partial.sh: assigned but not un-exported: CMD line seg "* ]] || false
    [[ "$output" != *" ok "* ]] || false
    run exportable_locals "$TEST_DIR/locals.sh"
    [ "$(printf '%s\n' "$output" | grep -c .)" -eq 3 ]
    [[ "$output" == *'local a="$1"'* ]] || false
    [[ "$output" == *'local -a c'* ]] || false
    [[ "$output" == *'local d="$1"'* ]] || false
}

@test "exported: every hook that reads stdin un-exports every name it assigns" {
    run exported_name_gaps "$HOOKS"/[!_]*.sh
    [ -z "$output" ] || { echo "$output"; false; }
}

@test "exported: every local under scripts/hooks is local +x" {
    run exportable_locals "$HOOKS"/*.sh
    [ -z "$output" ] || { echo "$output"; false; }
}
