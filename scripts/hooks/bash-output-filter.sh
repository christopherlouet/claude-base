#!/usr/bin/env bash
# =============================================================================
# bash-output-filter.sh — PostToolUse Bash hook
# =============================================================================
# Trims noisy outputs of allowlisted package-manager / build / test commands
# before Claude reads them. Keeps the actionable lines (errors, warnings,
# severity counts, totals, exit code), drops progress/spinner/banner noise.
#
# Allowlist-only: any command not on the list passes through untouched.
# Outputs below a configurable threshold (default 30 lines) also pass through.
#
# Disable: SKIP_BASH_OUTPUT_FILTER=1
# Verbose (keep both views): BASH_OUTPUT_FILTER_VERBOSE=1
# Custom threshold: BASH_OUTPUT_FILTER_THRESHOLD=<N>
# =============================================================================

set -u
# Un-export every name this hook assigns: one the caller's shell exports
# would carry the tool input into every program run here, and past 128 KB
# each exec fails (E2BIG). tests/hooks-exported-names.bats derives the list.
export -n CLEAN CMD EXIT_CODE INPUT KEPT LINE_COUNT NEW_LINES ORIG_LINES OUTPUT SCRIPT_DIR SHORT_CMD THRESHOLD TOTAL TRIMMED cmd exit_code output 2>/dev/null || true

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_hook-helpers.sh
source "$SCRIPT_DIR/_hook-helpers.sh"

# Bail-out chain
hook_bail_if_unsupported
hook_bail_if_disabled SKIP_BASH_OUTPUT_FILTER
command -v jq >/dev/null 2>&1 || exit 0

INPUT=$(cat 2>/dev/null || true)
[ -z "$INPUT" ] && exit 0

CMD=$(printf '%s' "$INPUT" | jq -r '.tool_input.command // empty' 2>/dev/null) || exit 0
[ -z "$CMD" ] && exit 0

# -----------------------------------------------------------------------------
# Allowlist
# -----------------------------------------------------------------------------
is_allowlisted() {
    case "$1" in
        "npm install"*|"npm ci"*|"npm audit"*|"npm test"*|"npm run build"*) return 0 ;;
        "pnpm install"*|"pnpm audit"*|"pnpm test"*|"pnpm run build"*) return 0 ;;
        "yarn install"*|"yarn add"*|"yarn test"*|"yarn run build"*) return 0 ;;
        "bun install"*|"bun add"*|"bun test"*|"bun run build"*) return 0 ;;
        "pytest"*) return 0 ;;
        "go test"*|"go build"*) return 0 ;;
        "cargo build"*|"cargo test"*|"cargo check"*) return 0 ;;
    esac
    return 1
}

is_allowlisted "$CMD" || exit 0

# Bash's result is {stdout, stderr, interrupted, isImage, noOutputExpected}
# (measured). The filter reads stdout AND stderr together — cargo writes all of
# its output to stderr, npm its warnings — and replaces them with one digest
# in stdout (stderr emptied): reading one field and writing another would
# duplicate or lose lines. A plain-string result is read, and replaced, as is.
# An interrupted command is left untouched. The result carries no exit code (a
# failed command fires PostToolUseFailure, not this hook), so none is invented:
# it is reported only when a field provides it.
OUTPUT=$(printf '%s' "$INPUT" | jq -r '.tool_response
    | if type == "string" then .
      elif type == "object" then [.stdout, .stderr] | map(select(type == "string" and . != "")) | join("\n")
      else empty end' 2>/dev/null)
[ "$(printf '%s' "$INPUT" | jq -r '.tool_response | objects | .interrupted // false' 2>/dev/null)" = "true" ] && exit 0
EXIT_CODE=$(printf '%s' "$INPUT" | jq -r '.tool_response | objects | (.exit_code // .exitCode) // empty' 2>/dev/null)


# -----------------------------------------------------------------------------
# Threshold guard
# -----------------------------------------------------------------------------
THRESHOLD="${BASH_OUTPUT_FILTER_THRESHOLD:-30}"
LINE_COUNT=$(printf '%s\n' "$OUTPUT" | wc -l | tr -d ' ')
if [ "$LINE_COUNT" -lt "$THRESHOLD" ]; then
    exit 0
fi

# -----------------------------------------------------------------------------
# ANSI strip
# -----------------------------------------------------------------------------
CLEAN=$(printf '%s' "$OUTPUT" | hook_strip_ansi)

# -----------------------------------------------------------------------------
# Per-shape extraction
# -----------------------------------------------------------------------------
append_fail_context() {
    # Append last 20 lines as "Failure context" if exit_code != 0.
    local +x output="$1" exit_code="$2"
    if [ -n "$exit_code" ] && [ "$exit_code" != "0" ]; then
        echo ""
        echo "--- Failure context (last 20 lines) ---"
        printf '%s\n' "$output" | tail -20
    fi
}

extract_install() {
    {
        grep -E '^(npm warn |npm err|added [0-9]+|removed [0-9]+|changed [0-9]+|added [0-9]+ packages|removed [0-9]+ packages|.*audited [0-9]+|.*found [0-9]+ vulnerab|error |warning )' <<<"$1" | head -10
        append_fail_context "$1" "$2"
    }
}

extract_audit() {
    {
        printf '%s\n' "$1" | head -1 | grep -E '#|npm audit report' || true
        grep -E '^Severity:' <<<"$1" | head -10
        grep -E '[0-9]+ vulnerabilit' <<<"$1" | head -3
    }
}

extract_test_or_build() {
    {
        grep -E '^(FAIL |ERROR |error |TypeError|SyntaxError|✗|×|  ●)' <<<"$1" | head -20
        grep -E '(Test Suites:|Tests:|Snapshots:|Time:|[0-9]+ passing|[0-9]+ failing|[0-9]+ pending)' <<<"$1" | head -10
        append_fail_context "$1" "$2"
    }
}

extract_pytest() {
    {
        grep -E '(=== FAILURES ===|FAILED |ERROR |AssertionError|^E   |^>   |==================)' <<<"$1" | head -25
        grep -E '^[0-9]+ (passed|failed|error|warning|skipped)' <<<"$1" | head -3
    }
}

extract_go() {
    {
        grep -E '(--- FAIL|^FAIL|^ok |^PASS|^panic:|\.go:[0-9]+)' <<<"$1" | head -25
        append_fail_context "$1" "$2"
    }
}

extract_cargo() {
    {
        grep -E '(error\[E[0-9]+\]:|^warning:|^error:|^  --> |^test result:|running [0-9]+ tests)' <<<"$1" | head -25
    }
}

dispatch_extract() {
    local +x cmd="$1" output="$2" exit_code="$3"
    case "$cmd" in
        "npm install"*|"npm ci"*|"pnpm install"*|"yarn install"*|"yarn add"*|"bun install"*|"bun add"*)
            extract_install "$output" "$exit_code" ;;
        "npm audit"*|"pnpm audit"*)
            extract_audit "$output" "$exit_code" ;;
        "npm test"*|"npm run build"*|"pnpm test"*|"pnpm run build"*|"yarn test"*|"yarn run build"*|"bun test"*|"bun run build"*)
            extract_test_or_build "$output" "$exit_code" ;;
        "pytest"*)
            extract_pytest "$output" "$exit_code" ;;
        "go test"*|"go build"*)
            extract_go "$output" "$exit_code" ;;
        "cargo build"*|"cargo test"*|"cargo check"*)
            extract_cargo "$output" "$exit_code" ;;
        *)
            printf '%s\n' "$output" ;;
    esac
}

TRIMMED=$(dispatch_extract "$CMD" "$CLEAN" "$EXIT_CODE")
# Nothing kept means nothing to replace: an empty digest would hand Claude a
# blank result for a build whose lines merely matched no pattern (its stderr
# warnings with it), and say nothing about it.
if ! grep -q '[^[:space:]]' <<<"$TRIMMED"; then
    exit 0
fi
if [ -n "$EXIT_CODE" ]; then
    TRIMMED="${TRIMMED}
(exit code: $EXIT_CODE)"
fi

# A digest says it is one, and how to get the whole output back. One that is
# not shorter than the output (the failure context repeats its last lines) is
# not applied: it would only hide the original order.
KEPT=$(printf '%s\n' "$TRIMMED" | wc -l | tr -d ' ')
TOTAL=$(printf '%s\n' "$CLEAN" | wc -l | tr -d ' ')
[ "$KEPT" -lt "$TOTAL" ] || exit 0
TRIMMED="${TRIMMED}
[output filtered: ${KEPT} of ${TOTAL} lines kept; rerun with SKIP_BASH_OUTPUT_FILTER=1 to see everything]"

# -----------------------------------------------------------------------------
# Verbose mode: keep both views
# -----------------------------------------------------------------------------
if [ "${BASH_OUTPUT_FILTER_VERBOSE:-0}" = "1" ]; then
    TRIMMED=$(printf '%s\n\n--- Original output ---\n%s' "$TRIMMED" "$CLEAN")
fi

# -----------------------------------------------------------------------------
# Emit envelope
# -----------------------------------------------------------------------------
# In Bash's own result shape: the digest of stdout+stderr goes to stdout,
# stderr is emptied (it is in the digest), the flags are kept. A string here
# was dropped by Claude Code without a word (#685). The two streams arrive
# separately, so the digest lists stdout's lines before stderr's: their real
# interleaving is not recoverable. No replacement it can
# apply means no reduction to report, so the metric log is skipped too.
hook_emit_updated_output "$INPUT" "$TRIMMED" clear-stderr || exit 0

# -----------------------------------------------------------------------------
# Metric log (best effort)
# -----------------------------------------------------------------------------
ORIG_LINES=$(printf '%s\n' "$CLEAN" | wc -l | tr -d ' ')
NEW_LINES=$(printf '%s\n' "$TRIMMED" | wc -l | tr -d ' ')
SHORT_CMD=$(printf '%s' "$CMD" | head -c 50)
# It holds the start of each command, so it is created private: the append runs
# under the same umask as the mkdir (a 700 directory alone left a 664 file).
(
    umask 077
    mkdir -p "$(dirname "$HOOK_REWRITER_METRIC_LOG")" || exit 0
    printf '%s tool=Bash cmd=%s orig=%s filtered=%s\n' \
        "$(date -u +%FT%TZ)" "$SHORT_CMD" "$ORIG_LINES" "$NEW_LINES" \
        >> "$HOOK_REWRITER_METRIC_LOG" && chmod 600 "$HOOK_REWRITER_METRIC_LOG"
) 2>/dev/null || true

exit 0
