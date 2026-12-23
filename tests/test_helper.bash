#!/bin/bash

# =============================================================================
# Test Helper - Utility functions for bats tests
# =============================================================================

# Load the foundation's common library
BASE_DIR="$(cd "$(dirname "$BATS_TEST_DIRNAME")" && pwd)"
source "$BASE_DIR/scripts/lib/common.sh"

# Create a temporary directory for tests
setup_test_dir() {
    TEST_DIR=$(mktemp -d)
    export TEST_DIR
}

# Clean up the temporary directory
teardown_test_dir() {
    if [[ -d "$TEST_DIR" ]]; then
        rm -rf "$TEST_DIR"
    fi
}

# Create a minimal project structure
create_minimal_project() {
    local dir="${1:-$TEST_DIR}"
    mkdir -p "$dir/.claude/commands"
    mkdir -p "$dir/.claude/skills"
    echo '{}' > "$dir/.claude/settings.json"
    echo "# Test Project" > "$dir/CLAUDE.md"
}

# Create a test command file
create_test_command() {
    local name="$1"
    local dir="${2:-$TEST_DIR}"
    cat > "$dir/.claude/commands/$name.md" << EOF
# Agent $name

Test description for $name.

## Instructions

Do something.
EOF
}

# Create a command file in a subdirectory (new structure)
create_test_command_in_subdir() {
    local category="$1"
    local name="$2"
    local dir="${3:-$TEST_DIR}"
    mkdir -p "$dir/.claude/commands/$category"
    cat > "$dir/.claude/commands/$category/$name.md" << EOF
# Agent $name

Test description for $name.

## Instructions

Do something.
EOF
}

# Create a test skill
create_test_skill() {
    local name="$1"
    local dir="${2:-$TEST_DIR}"
    mkdir -p "$dir/.claude/skills/$name"
    cat > "$dir/.claude/skills/$name/SKILL.md" << EOF
---
name: $name
description: Test skill
---

# Skill $name

Skill instructions.
EOF
}

# Create a settings.json with hooks
create_settings_with_hooks() {
    local dir="${1:-$TEST_DIR}"
    cat > "$dir/.claude/settings.json" << EOF
{
  "permissions": {
    "allow": ["Edit", "Write"],
    "deny": ["Bash(rm -rf:*)"]
  },
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Edit",
        "command": "echo pre-edit"
      }
    ],
    "PostToolUse": [
      {
        "matcher": "Edit",
        "command": "echo post-edit"
      }
    ]
  }
}
EOF
}

# Build a local git repo that stands in for the foundation remote, so install.sh
# can clone/update it offline (point CLAUDE_BASE_REPO_URL at "file://$repo").
# Layout: an executable bin/claude-base (install.sh's dispatcher check) and two
# tags — v1.0.0 (older) and v2.0.0 (the default-branch tip). v2.0.0 sits on the
# tip on purpose: a plain (non-pinned) clone lands on a tagged commit, which is
# exactly why "was this pinned?" must be tracked explicitly, not inferred.
create_fake_foundation_repo() {
    local repo="$1"
    mkdir -p "$repo/bin"
    git -C "$repo" init -q
    # Pin the default branch name deterministically (host git may default to
    # master or main); symbolic-ref works on every git version, pre-commit.
    git -C "$repo" symbolic-ref HEAD refs/heads/main
    git -C "$repo" config user.email test@example.com
    git -C "$repo" config user.name "Test"
    git -C "$repo" config commit.gpgsign false
    printf '#!/usr/bin/env bash\necho dispatcher\n' > "$repo/bin/claude-base"
    chmod +x "$repo/bin/claude-base"
    echo "1.0.0" > "$repo/VERSION"
    git -C "$repo" add -A
    git -C "$repo" commit -q -m "v1"
    git -C "$repo" tag v1.0.0
    echo "2.0.0" > "$repo/VERSION"
    git -C "$repo" add -A
    git -C "$repo" commit -q -m "v2"
    git -C "$repo" tag v2.0.0
}

# Prepend a stub `claude` CLI to PATH so doctor.sh's "Claude Code CLI" check
# passes deterministically. The foundation is meant to run in a claude-equipped
# environment, but CI runners (and fresh checkouts) have no `claude` binary — so
# doctor.sh would count that as a hard FAILURE and exit 1 on an otherwise-healthy
# target, making its exit code environment-dependent. That non-determinism is
# exactly why the doctor self-application tests used to accept "status in {0,1,2}".
# Mocking an external dependency (the claude CLI) is permitted by the testing
# rules. Must be called after setup_test_dir (needs $TEST_DIR); the PATH change is
# confined to the current @test by bats' per-test process isolation.
stub_claude_on_path() {
    local bindir="$TEST_DIR/_stub_bin"
    mkdir -p "$bindir"
    cat > "$bindir/claude" << 'EOF'
#!/bin/sh
echo "2.1.0 (stub)"
EOF
    chmod +x "$bindir/claude"
    PATH="$bindir:$PATH"
    export PATH
}

# Check if gitleaks is installed
skip_if_no_gitleaks() {
    if ! command -v gitleaks &>/dev/null; then
        skip "gitleaks is not installed"
    fi
}

# Check if jq is installed
skip_if_no_jq() {
    if ! command -v jq &>/dev/null; then
        skip "jq is not installed"
    fi
}

# Returns current time in milliseconds since epoch.
# Portable across GNU coreutils (Ubuntu) and BSD utilities (macOS):
# - GNU `date +%s%N` works (nanoseconds, divided by 1e6 for ms)
# - BSD `date` does NOT support %N
# - Both have python3 preinstalled on CI runners
# - Fallback to second-level precision multiplied by 1000 if neither
#   python3 nor gdate is available (loses sub-second accuracy)
now_ms() {
    if command -v python3 &>/dev/null; then
        python3 -c 'import time; print(int(time.time()*1000))'
    elif command -v gdate &>/dev/null; then
        gdate +%s%3N
    elif date +%s%N 2>/dev/null | grep -qE '^[0-9]+$'; then
        # GNU date with nanosecond support (Linux without coreutils renamed)
        echo $(($(date +%s%N) / 1000000))
    else
        # Last resort: second-level precision (loses sub-second granularity).
        # Tests asserting < 1s thresholds will fail on this fallback.
        echo $(( $(date +%s) * 1000 ))
    fi
}

# install_fake_tags — write $TEST_DIR/fakebin/tags.sh, sourced by a fake `gh`
# whose fixtures are keyed by tag. The curation engine resolves a new tag to its
# commit once and reads THAT (#730): fake_tag_commit answers the lookup with a
# commit derived from the tag, and fake_untag turns it back into the tag in a
# later path, so a fixture registered for a tag serves the reads of its commit.
# A read by tag name still works here: tests/curation-tag-commits.bats forbids it.
install_fake_tags() {
    mkdir -p "$TEST_DIR/fakebin"
    printf 'FAKE_TAG_MAP="%s/tag.map"\n' "$TEST_DIR" > "$TEST_DIR/fakebin/tags.sh"
    cat >> "$TEST_DIR/fakebin/tags.sh" <<'FAKE'
fake_tag_commit() { # <api path> — the commit body, or status 1 when not a tag lookup
    case "$1" in */commits/refs%2Ftags%2F*) ;; *) return 1 ;; esac
    local tag="${1##*/commits/refs%2Ftags%2F}" sha
    sha="$(printf '%s' "$tag" | od -An -tx1 | tr -d ' \n')0000000000000000000000000000000000000000"
    sha="${sha:0:40}"
    printf '%s %s\n' "$sha" "$tag" >> "$FAKE_TAG_MAP"
    printf '{"sha":"%s"}' "$sha"
}
fake_untag() { # <api path> — the path with every known commit back to its tag
    local p="$1" sha tag
    if [ -f "$FAKE_TAG_MAP" ]; then
        while read -r sha tag; do p="${p//$sha/$tag}"; done < "$FAKE_TAG_MAP"
    fi
    printf '%s' "$p"
}
FAKE
}

# record_fake_tags <registry> <presets-dir> — a tag-commits.json beside the
# registry holding, for every tag pinned there, the commit fake_tag_commit gives.
record_fake_tags() {
    local f repo ref body
    . "$TEST_DIR/fakebin/tags.sh"
    {
        jq -r '.records[] | "\(.vendorId)\t\(.pinnedRef)"' "$1"
        for f in "$2"/*.json; do
            [ -f "$f" ] && jq -r '.recommendedVendorSkills[]? | "\(.url // .id)\t\(.pinnedRef)"' "$f"
        done
    } | sed 's#https://github.com/##' | while IFS=$'\t' read -r repo ref; do
        body=$(fake_tag_commit "x/commits/refs%2Ftags%2F$(jq -rn --arg s "$ref" '$s|@uri')")
        printf '%s' "$body" | jq -c --arg r "$(printf '%s' "$repo" | cut -d/ -f1-2)" --arg t "$ref" '{repo:$r, ref:$t, commit:.sha}'
    done | jq -s '{version:"1.0.0", pins:unique}' > "$(dirname "$1")/tag-commits.json"
}
