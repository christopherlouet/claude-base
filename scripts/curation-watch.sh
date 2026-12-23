#!/usr/bin/env bash
# =============================================================================
# curation-watch.sh — nightly rot-watch for the marketplace curation engine
# (Slice 3a, specs/marketplace-curation-engine). LLM-FREE → $0 tokens, immune to
# the 2026-06-15 agentic-billing change (EF-012). It re-verifies every recommended
# / pointed vendor skill and emits ONE reviewable digest per run.
#
# This 3a slice PRODUCES the digest only — it performs NO outbound gh mutation.
# The mix-output emission (re-pin draft-PR vs propose-only issue) and the
# sustained-collapse state live in Slice 3b + the deploy recipe (Slice 4).
#
# Per target it flags: archived / abandoned(stale) / below-popularity-bar /
# license change (all via trust-score.sh) and content-DRIFT (the repo's current
# good ref has moved beyond our pinnedRef → a newer version exists). gh failures
# are fail-safe: the target becomes an "error" finding, the run still completes.
# A tag pin whose tag no longer names the commit recorded in tag-commits.json
# (beside the registry) is a "tag-moved" finding, never re-pinned by itself (#730).
#
# It ALSO consistency-checks the graduatable watch-list (awaiting-vendors.json):
# each entry's currentBest prose carries a license stance ("unlicensed" / a named
# SPDX id) that humans hand-edit and that NEVER passes through the 4-source probe,
# so it silently rots. For every entry that asserts a stance we re-probe the repo
# (canonical trust-score cascade) and emit a "license-note" finding when the live
# result disagrees — e.g. a stale "unlicensed" note hiding a README-declared MIT
# (the exact false-negative that understates a candidate against a "+license" bar).
#
# Usage:
#   curation-watch.sh [--dry-run] [--digest-dir DIR]
#                     [--registry FILE] [--presets-dir DIR] [--thresholds FILE]
#                     [--awaiting FILE]
#   --dry-run      do not write lastVerified back to the registry
#   --digest-dir   write digest.json + digest.md here (default: stdout JSON only)
#
# Exit: 0 = run completed (with or without findings); 2 = usage/setup error.
# =============================================================================

set -u

_WATCH_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/curation-common.sh
source "$_WATCH_DIR/lib/curation-common.sh"
# shellcheck source=scripts/lib/trust-score.sh
source "$_WATCH_DIR/lib/trust-score.sh"
# shellcheck source=scripts/lib/curation-safety.sh
source "$_WATCH_DIR/lib/curation-safety.sh"
# shellcheck source=scripts/lib/curation-emit.sh
source "$_WATCH_DIR/lib/curation-emit.sh"

REGISTRY="${CURATION_REGISTRY:-$_WATCH_DIR/../.claude/curation/registry.json}"
PRESETS_DIR="${CURATION_PRESETS_DIR:-$_WATCH_DIR/../.claude/presets}"
AWAITING="${CURATION_AWAITING:-$_WATCH_DIR/../.claude/curation/awaiting-vendors.json}"
STATE_FILE="${CURATION_STATE:-}"
DIGEST_DIR=""
DRY_RUN=false
EMIT_ISSUE=false
EMIT_PR=false
PR_DRAFT=true   # auto-emitted re-pins are DRAFT by default; --no-draft to override

while [ $# -gt 0 ]; do
    case "$1" in
        --dry-run) DRY_RUN=true; shift ;;
        --digest-dir) DIGEST_DIR="${2:-}"; [ -n "$DIGEST_DIR" ] || { echo "--digest-dir requires a path" >&2; exit 2; }; shift 2 ;;
        --registry) REGISTRY="${2:-}"; [ -n "$REGISTRY" ] || { echo "--registry requires a path" >&2; exit 2; }; shift 2 ;;
        --presets-dir) PRESETS_DIR="${2:-}"; [ -n "$PRESETS_DIR" ] || { echo "--presets-dir requires a path" >&2; exit 2; }; shift 2 ;;
        --awaiting) AWAITING="${2:-}"; [ -n "$AWAITING" ] || { echo "--awaiting requires a path" >&2; exit 2; }; shift 2 ;;
        --state-file) STATE_FILE="${2:-}"; [ -n "$STATE_FILE" ] || { echo "--state-file requires a path" >&2; exit 2; }; shift 2 ;;
        --thresholds) CURATION_THRESHOLDS="${2:-}"; [ -n "$CURATION_THRESHOLDS" ] || { echo "--thresholds requires a path" >&2; exit 2; }; export CURATION_THRESHOLDS; shift 2 ;;
        --emit-issue) EMIT_ISSUE=true; shift ;;
        --emit-pr) EMIT_PR=true; shift ;;
        --draft) PR_DRAFT=true; shift ;;        # explicit (default); kept for clarity
        --no-draft) PR_DRAFT=false; shift ;;    # escape hatch: open a ready PR
        -h|--help) sed -nE 's/^# ?//p' "$0" | sed -nE '/^curation-watch/,/^Exit/p'; exit 0 ;;
        *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
done

command -v jq >/dev/null 2>&1 || { echo "[ERROR] jq is required" >&2; exit 2; }
[ -f "$REGISTRY" ] || { echo "[ERROR] registry not found: $REGISTRY" >&2; exit 2; }

# watch-state.json lives beside the registry by default — it is the cross-run
# memory the sustained-collapse / license-change detectors need (a single noisy
# reading must never alarm; only a SUSTAINED signal does — spec edge case).
[ -n "$STATE_FILE" ] || STATE_FILE="$(dirname "$REGISTRY")/watch-state.json"

# The commit each pinned tag named when it was reviewed (#730).
TAG_COMMITS="$(dirname "$REGISTRY")/tag-commits.json"

# Collapse drop threshold (percent below the reference popularity). Read from the
# thresholds file with a documented default so a config typo never silently
# changes sensitivity.
COLLAPSE_PCT=$(jq -r '(.global.collapseDropPct | numbers) // 50' "$CURATION_THRESHOLDS" 2>/dev/null || echo 50)
[ -n "$COLLAPSE_PCT" ] || COLLAPSE_PCT=50

# Days an open re-pin PR may hold the #458 lock before the digest escalates from
# a note to a warning. Same read-with-a-documented-default shape as above, plus
# an INTEGER check: `numbers` lets a float through and `[ 7 -ge 3.5 ]` aborts
# with status 2, which every caller reads as "not stale" — a config typo would
# have turned the escalation off silently, the opposite of failing safe.
LOCK_STALE_DAYS=$(jq -r '(.global.repinLockStaleDays | numbers) // 3' "$CURATION_THRESHOLDS" 2>/dev/null || echo 3)
case "$LOCK_STALE_DAYS" in
    ''|*[!0-9]*) LOCK_STALE_DAYS=3 ;;
esac

# _repo_root <vendorId-or-url> — the scoreable owner/repo (first two path
# segments), derived from a registry vendorId (owner/repo[/subpath…]) or a
# github.com URL. Echoes nothing for a non-github / non-repo identifier.
_repo_root() {
    local s="$1"
    case "$s" in
        https://github.com/*) s="${s#https://github.com/}" ;;
        http://github.com/*)  s="${s#http://github.com/}" ;;
        *://*) return 0 ;;  # some other URL (e.g. claude.com marketplace) → skip
    esac
    s="${s%%[?#]*}"   # drop any ?query / #fragment
    # take the first two slash-separated segments
    local owner="${s%%/*}"; local rest="${s#*/}"; local repo="${rest%%/*}"
    [ -n "$owner" ] && [ -n "$repo" ] && [ "$owner" != "$rest" ] && printf '%s/%s\n' "$owner" "$repo"
}

# _prose_repo <currentBest-prose> — the first owner/repo token in a watch-list
# entry's free-text currentBest ("vp-k/flutter-craft (~10 stars, …)" → vp-k/
# flutter-craft). Echoes nothing when the prose names no repo (e.g. "NO-SUPPLY …").
_prose_repo() {
    printf '%s' "$1" | grep -oE '[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+' | head -n1
}

# _prose_license_stance <currentBest-prose> — classify the license CLAIM the prose
# makes, so the guardrail only fires on a genuine contradiction (silent entries
# make no claim and are never flagged). A named SPDX id wins over an "unlicensed"
# phrase, so "MIT … no LICENSE file" reads as licensed (the README declares MIT;
# the missing FILE is incidental). Echoes: licensed | none | unknown.
_prose_license_stance() {
    local p="$1"
    if printf '%s' "$p" | grep -iqE '(^|[^[:alnum:]-])(MIT|Apache(-| )?2|BSD(-[0-9]-Clause)?|ISC|MPL-2\.0|GPL-[0-9]|AGPL-[0-9]|LGPL-[0-9]|Unlicense|CC0|BSL)([^[:alnum:]-]|$)'; then
        echo "licensed"
    elif printf '%s' "$p" | grep -iqE 'unlicensed|no licen[cs]ed?\b|without (a )?licen[cs]e|licen[cs]e:? *none'; then
        echo "none"
    else
        echo "unknown"
    fi
}

# watch_awaiting_licenses — consistency-check the watch-list (awaiting-vendors).
# For each entry that names a repo AND asserts a license stance, re-probe the repo
# via the canonical trust-score cascade and emit a "license-note" finding when the
# live result disagrees with the prose. LLM-free; fail-safe (a gh outage skips the
# entry rather than raising a false drift alarm). Emits newline-delimited finding
# objects on stdout (none when every note matches its probe).
watch_awaiting_licenses() {
    [ -f "$AWAITING" ] || return 0
    jq -c '.entries[]?' "$AWAITING" 2>/dev/null | while IFS= read -r entry; do
        local prose fs repo stance score reasons probe note
        prose=$(printf '%s' "$entry" | jq -r '.currentBest // ""')
        fs=$(printf '%s' "$entry" | jq -r '.foundationSkill // ""')
        repo=$(_prose_repo "$prose")
        [ -n "$repo" ] || continue
        stance=$(_prose_license_stance "$prose")
        [ "$stance" = "unknown" ] && continue   # no claim → nothing can drift
        # Live probe — reuse the 4-source cascade (manifest/file/README/SPDX). A
        # "missing-license" reason appears IFF all four sources fail.
        score=$(trust_score "$repo" community 2>/dev/null) || continue
        reasons=$(printf '%s' "$score" | jq -r '.reasons | join(",")')
        if printf '%s' "$reasons" | grep -q 'missing-license'; then
            probe="missing"
        else
            probe="licensed"
        fi
        note=""
        if [ "$stance" = "none" ] && [ "$probe" = "licensed" ]; then
            note="note-claims-unlicensed-but-probe-finds-license:$reasons"
        elif [ "$stance" = "licensed" ] && [ "$probe" = "missing" ]; then
            note="note-claims-license-but-probe-finds-none"
        fi
        [ -n "$note" ] || continue
        printf '%s' "$score" | jq -c --arg fs "$fs" --arg note "$note" \
            '{subject:.repo, track:"community", pinnedRef:"(watch-list)",
              currentRef:null, drift:false, type:"license-note", verdict:"flag",
              reasons:[$note], forSkills:(if $fs=="" then null else $fs end),
              stars:.stars, license:.license, ageDays:.ageDays,
              proposedAction:"propose"}'
    done
}

# collect_targets — emit unique {repoRoot,track,pinnedRef} JSON objects gathered
# from the registry records and every preset recommendation, deduped by
# (repoRoot,pinnedRef). gh is NOT called here.
#
# Attribution STARTS repo-level here and is narrowed later, in watch_one. This
# function has no gh call and no idea what moved, so it names every foundation
# skill the repo backs; a drift whose range is known then keeps only the skills
# whose own subpath was touched. Pinning stays per-repo-ref (the records share
# the ref), so a re-pin advances every baseline regardless.
#
# The narrowing was deferred when this was written, on the cost of a per-drift
# `gh compare` call and a single multi-subpath repo. Both premises expired: two
# repos now back eight subpath records, and the subpath drift check makes that
# exact call on the nightly path anyway.
collect_targets() {
    {
        jq -c '.records[] | {repoRoot:.vendorId, track:.trustTrack, pinnedRef:.pinnedRef}' "$REGISTRY"
        local f
        for f in "$PRESETS_DIR"/*.json; do
            [ -f "$f" ] || continue
            jq -c '.recommendedVendorSkills[]? | {repoRoot:(.url // .id), track:.trustTrack, pinnedRef:.pinnedRef}' "$f"
        done
    } | while IFS= read -r line; do
            local root track pin
            root=$(printf '%s' "$line" | jq -r '.repoRoot')
            root=$(_repo_root "$root")
            [ -n "$root" ] || continue
            track=$(printf '%s' "$line" | jq -r '.track')
            pin=$(printf '%s' "$line" | jq -r '.pinnedRef')
            jq -cn --arg r "$root" --arg t "$track" --arg p "$pin" '{repoRoot:$r, track:$t, pinnedRef:$p}'
        done | jq -s 'unique_by([.repoRoot, .pinnedRef])'
}

# resolve_current_ref <repo> <pinnedRef> — the repo's current good ref, compared
# LIKE-WITH-LIKE: a 40-hex SHA pin resolves to HEAD sha; a tag pin resolves to the
# latest release tag. A tag pin on a repo that publishes NO releases stays
# UNRESOLVED (empty) rather than falling back to a sha — comparing a tag to a sha
# would report drift on every run. Echoes the current ref, or nothing when it
# cannot be resolved (gh failure or tag-pin-without-releases).
#
# A plain tag pin resolves to the highest-version stable release of the same
# SHAPE (the prefix before the first digit) published since the pin — not the
# repo's "Latest" badge, which prisma/orm set on another product line (v0.17.0
# beside 7.10.0). See curation_stable_release.
#
# Like-with-like extends to tag FAMILIES: a monorepo releases several packages
# under distinct tag prefixes (`shadcn@4.13.0`, `@shadcn/react@0.2.1`, ...), so
# the repo-global latest release can belong to a DIFFERENT package than the pin
# and would report phantom drift on every run. A `<name>@<version>` pin therefore
# resolves to the newest stable release of ITS OWN family (same `<name>@` prefix,
# drafts/prereleases skipped — releases/latest excludes them too); a family with
# no release in the first page stays UNRESOLVED rather than crossing families.
resolve_current_ref() {
    local repo="$1" pinned="$2"
    if curation_is_sha "$pinned"; then
        curation_gh_api "repos/$repo/commits/HEAD" 2>/dev/null | jq -r '.sha // empty'
        return
    fi
    # Same shape, newest stable by version (curation_stable_release): a family
    # pin `pkg@1.0.0` has the shape "pkg@", so the family rule below holds; a
    # plain tag pin no longer follows the repo-wide "Latest" badge.
    curation_stable_release "$repo" "$pinned"
}

# _repo_has_root_record <owner/repo> <registry> <presets-dir> — true when any
# registry record or preset recommendation watches the repo at its ROOT (no
# subpath): the whole repo is then the skill and every change is relevant, so
# subpath-scoped drift must not engage.
_repo_has_root_record() {
    local want="$1" registry="$2" presets_dir="$3" f
    {
        [ -f "$registry" ] && jq -r '.records[].vendorId // empty' "$registry" 2>/dev/null
        for f in "$presets_dir"/*.json; do
            [ -f "$f" ] || continue
            jq -r '.recommendedVendorSkills[]? | (.id // .url) // empty' "$f" 2>/dev/null
        done
    } | sed -e 's#^https\{0,1\}://github.com/##' -e 's#[?\#].*$##' -e 's#/$##' \
      | grep -qxF "$want"
}

# _subtree_sha <repo> <ref> <subpath> — the git tree SHA of <subpath> at <ref>,
# i.e. a fingerprint of everything the skill actually consumes. Echoes 40 hex
# chars, or NOTHING when it cannot be resolved.
#
# "Nothing" is load-bearing and the emptiness check is not enough on its own:
# `gh api` prints a JSON error BODY on a bad ref, so a caller testing only for
# an empty string would compare two error bodies, find them equal, and suppress
# a real drift. Only a 40-hex string is accepted as an answer; every other shape
# — error body, missing entry, a blob where a tree was expected, a truncated
# listing — resolves to nothing and leaves the caller at "unknown".
_subtree_sha() {
    local repo="$1" ref sub="$3" parent child out
    # The ref is the vendor's tag: raw, a `#` or `&` in it reads another ref (#680).
    ref=$(curation_uri "$2") || return 0
    parent=${sub%/*}; child=${sub##*/}
    if [ "$parent" = "$sub" ]; then
        # top-level subpath: read it out of the root tree, refusing a truncated
        # listing (the trees API caps too, one level down from `compare`).
        out=$(curation_gh_api "repos/$repo/git/trees/$ref" 2>/dev/null) || return 0
        out=$(printf '%s' "$out" | jq -r --arg c "$child" '
            if (.truncated // false) then empty
            else (.tree // [])[]? | select(.path == $c and .type == "tree") | .sha end' 2>/dev/null)
    else
        parent=$(curation_path_uri "$parent") || return 0
        out=$(curation_gh_api "repos/$repo/contents/$parent?ref=$ref" 2>/dev/null) || return 0
        out=$(printf '%s' "$out" | jq -r --arg c "$child" '
            if type == "array" then .[]? | select(.name == $c and .type == "dir") | .sha
            else empty end' 2>/dev/null)
    fi
    case "$out" in
        *[!0-9a-f]* | '') return 0 ;;
    esac
    [ "${#out}" -eq 40 ] || return 0
    printf '%s' "$out"
}

# _drift_subpath_fingerprint <repo> <oldRef> <newRef> <'+'-joined subpaths> —
# WHICH consumed subpaths' TREES changed between the two refs? Echoes the
# '+'-joined subset, empty when none changed. Two calls per subpath and no
# file-count cap, so it answers exactly where the compare file list cannot.
#
# Every subpath is probed, where the yes/no form could stop at the first
# difference: naming the changed skill is the point, and this route only runs
# when the compare could not conclude. Any subpath that fails to resolve at
# either ref yields the FULL set — never a partial answer, and the caller then
# keeps both the drift and the repo-wide attribution.
_drift_subpath_fingerprint() {
    local repo="$1" old="$2" new="$3" subs="$4" sp o n acc="" sps=()
    # Same splitting idiom as curation-safety.sh: an unquoted `for sp in $subs`
    # under IFS='+' would additionally be subject to pathname expansion, so a
    # subpath holding a glob character would be rewritten by whatever happens to
    # match in the CWD, and the reset IFS would still be in effect for the calls
    # made inside the loop.
    IFS='+' read -ra sps <<< "$subs"
    for sp in "${sps[@]}"; do
        [ -n "$sp" ] || continue
        o=$(_subtree_sha "$repo" "$old" "$sp"); [ -n "$o" ] || { printf '%s' "$subs"; return; }
        n=$(_subtree_sha "$repo" "$new" "$sp"); [ -n "$n" ] || { printf '%s' "$subs"; return; }
        [ "$o" = "$n" ] || acc+="$sp+"
    done
    printf '%s' "${acc%+}"
}

# _drift_touched_subpaths <repo> <oldRef> <newRef> <'+'-joined subpaths> — WHICH
# of the subpaths did the old→new range touch? Echoes the '+'-joined subset,
# empty when the range touched none of them.
#
# Two answers come out of one question. Empty means the range changed nothing
# anyone consumes, so it is not a drift. A subset narrower than the full scope
# means the drift is real but belongs to SOME of the repo's skills, which is what
# the digest names.
#
# Two routes, cheapest first. ONE compare call answers most repos outright. It
# cannot answer when the range is unfetchable, or when `.files` comes back at
# the API's 300-file cap — a truncated list showing nothing in scope would be a
# FALSE suppression. Measured on anthropics/claude-code: exactly 300 files
# returned, zero of them under the consumed subpath, and the byte-identical
# subtree was re-pinned anyway (PR #562, 4 of its 9 entries).
#
# So where the file list says "unknown", the subtree FINGERPRINT is asked
# instead — it has no such cap. Anything neither route confirms yields the FULL
# set, which keeps the drift AND the repo-wide attribution: never a narrowing
# built on an answer we did not get. A rename is a touch on BOTH its old and new
# path.
_drift_touched_subpaths() {
    local repo="$1" old="$2" new="$3" subs="$4" body verdict qold qnew
    # $new is the vendor's tag: raw, `v2#x` compares against v2 (#680). Encoded
    # for this URL only ($old/$new stay raw for the fingerprint, which encodes
    # them itself). An encoding failure leaves them empty: the compare fails and
    # the fingerprint route answers instead.
    qold=$(curation_uri "$old") || qold=""
    qnew=$(curation_uri "$new") || qnew=""
    body=$(curation_gh_api "repos/$repo/compare/$qold...$qnew" 2>/dev/null) \
        && verdict=$(printf '%s' "$body" | jq -r --arg subs "$subs" '
            def under($p): . == $p or startswith($p + "/");
            ($subs | split("+")) as $S
            | (.files // []) as $F
            | if ($F | length) >= 300 then "unknown"
              else ([$F[] | .filename, (.previous_filename // empty)]) as $names
                   | "ok:" + ([$S[] | select(. as $s | $names | any(under($s)))]
                              | join("+"))
              end' 2>/dev/null)
    case "${verdict:-unknown}" in
        ok:*) printf '%s' "${verdict#ok:}" ;;
        *) _drift_subpath_fingerprint "$repo" "$old" "$new" "$subs" ;;
    esac
}

# watch_one <repoRoot> <track> <pinnedRef> — emit one finding JSON object.
watch_one() {
    local repo="$1" track="$2" pinned="$3"

    # Provenance: the foundation skill(s) this repo is watched FOR. Carried on the
    # finding so the digest can explain WHY a repo is tracked (empty for a
    # preset-only repo). Computed offline from the registry — no gh call.
    local for_skills; for_skills=$(_skills_for_repo "$repo" "$REGISTRY")

    # Subpath scope, computed ONCE (offline, jq over the registry + presets) and
    # used by both the license probe and the subpath-scoped drift check below.
    # It is set only when EVERY record watching this repo is subpath-scoped: a
    # root record means the whole repo is the skill, and the repo's own root is
    # then the only thing that can answer either question.
    local scope=""
    if ! _repo_has_root_record "$repo" "$REGISTRY" "$PRESETS_DIR"; then
        scope=$(_subpaths_for_repo "$repo" "$REGISTRY" "$PRESETS_DIR")
    fi

    # The license question follows the same scoping: a repo that licenses per
    # SKILL rather than at its root (anthropics/skills ships an Apache-2.0
    # LICENSE.txt inside each skill and has never had a root one) was read as
    # unlicensed and pinned to propose-only forever. Inert for a root-scoped
    # repo, so no record that passes today can change verdict.
    local score verdict
    if ! score=$(trust_score "$repo" "$track" "$scope" 2>/dev/null); then
        # gh unavailable → fail-safe error finding; never abort the run.
        jq -cn --arg repo "$repo" --arg track "$track" --arg pinned "$pinned" \
            --arg forSkills "$for_skills" \
            '{subject:$repo, track:$track, pinnedRef:$pinned, type:"error",
              verdict:"error", reasons:["gh-unavailable"], currentRef:null,
              forSkills:(if $forSkills=="" then null else $forSkills end),
              proposedAction:"propose"}'
        return
    fi
    verdict=$(printf '%s' "$score" | jq -r '.verdict')

    local current drift="false"
    current=$(resolve_current_ref "$repo" "$pinned")
    if [ -n "$current" ] && [ "$current" != "$pinned" ]; then
        drift="true"
    fi

    # Subpath-scoped drift (narrow lift of the #444 "repo-level attribution"
    # doctrine): a sha pin on a subpath skill in a very active monorepo (e.g.
    # anthropics/claude-code/plugins/frontend-design) re-drifts on EVERY repo
    # commit and re-proposed a content-no-op re-pin nightly — which, since the
    # #458 open-PR lock, would also block every other re-pin. When ALL records
    # watching the repo are subpath-scoped, the pinned...current range is asked
    # whether it touched any of those subpaths; untouched → not drift.
    #
    # Two routes answer that, cheapest first (see _drift_subpath_touched): the
    # compare file list, then — only where it cannot conclude — the subpath's
    # tree fingerprint. A root record present still keeps the drift, and so does
    # any range neither route resolves.
    #
    # What that means for a subpath whose tree never changes: its pinnedRef
    # stops advancing for good. That is the intent, not an oversight. Two things
    # make it safe. lastVerified still refreshes every run, because the repo was
    # reached and scored even though no finding was emitted — so the record
    # never looks abandoned. And the pin-time safety screen is itself scoped to
    # the subpath, so re-screening a byte-identical subtree could only ever
    # return the verdict already on file. Repo health (archived, license, stars)
    # is re-scored nightly regardless of drift.
    #
    # Tag pins ask the SAME question. They were excluded while the check was new,
    # on the reading that a release is a publication event rather than a content
    # one — but a release that changes nothing under the consumed subpath changes
    # nothing for the consumer either, and the exclusion is where the volume sat:
    # of the three tag-pinned subpath repos, one carries six records and took 164
    # commits since June for 5 touches on anything consumed. Every release
    # re-pinned all six, and one open re-pin PR blocks every other re-pin.
    # Both routes accept a tag ref, so this is the same call on the same path.
    #
    # The same call also answers WHICH subpath moved, so the finding can stop
    # naming skills that did not change. Attribution was repo-level by design
    # and the reason recorded at collect_targets was the cost of exactly this
    # call; it is now made anyway. Measured on the two-record repo: 18 commits
    # since June, 12 touching one subpath, 0 touching the other, and both skills
    # named every time.
    if [ "$drift" = "true" ] && [ -n "$scope" ]; then
        local touched narrowed
        touched=$(_drift_touched_subpaths "$repo" "$pinned" "$current" "$scope")
        if [ -z "$touched" ]; then
            drift="false"
        elif [ "$touched" != "$scope" ]; then
            narrowed=$(_skills_for_subpaths "$repo" "$REGISTRY" "$touched")
            [ -n "$narrowed" ] && for_skills="$narrowed"
        fi
    fi

    # A tag pin is only as good as the commit behind it (#730): compare the commit
    # the tag names now with the one recorded at review time. A pin with no
    # record (or a tag-commits.json nobody can read) cannot be checked, and is
    # treated like a tag that could not be read: never as an unmoved one.
    local recorded="" moved_to="" tag_state="" rc
    if ! curation_is_sha "$pinned"; then
        recorded=$(curation_recorded_commit "$TAG_COMMITS" "$repo" "$pinned")
        if [ -z "$recorded" ]; then
            tag_state="tag-unrecorded"
        else
            moved_to=$(curation_tag_commit "$repo" "$pinned"); rc=$?
            case "$rc" in
                0) [ "$moved_to" = "$recorded" ] && moved_to="" || tag_state="tag-moved" ;;
                3) tag_state="tag-gone" ;;
                *) tag_state="tag-unreadable" ;;
            esac
        fi
    fi

    # Classify. Only things that need a NEW action are surfaced (see the digest
    # filter): a hard-failing verdict is "rot"; an outdated pin is "drift". A soft
    # "flag" with no drift (e.g. a repo that simply has no license) is a STANDING,
    # already-recorded condition — it is typed "flag" and NOT re-surfaced every
    # run (that would be perpetual noise). Detecting a CHANGE to a soft signal
    # (license removed, popularity collapse) is state-based → Slice 3b.
    #   rot/error → propose-only (digest); drift+pass → re-pin (auto-draftable in 3b).
    # A moved or deleted tag comes first: whoever moved it may also have cut the
    # newer release, so no re-pin of that repo is automatic. A tag that could not
    # be checked holds the re-pin too, as an error — but never hides a rot.
    local type action
    if [ "$tag_state" = "tag-moved" ] || [ "$tag_state" = "tag-gone" ]; then
        type="tag-moved"; action="propose"
    elif [ "$verdict" = "fail" ]; then
        type="rot"; action="propose"
    elif [ -n "$tag_state" ]; then
        type="error"; action="propose"
    elif [ "$drift" = "true" ]; then
        type="drift"; action=$([ "$verdict" = "pass" ] && echo "re-pin" || echo "propose")
    elif [ "$verdict" = "flag" ]; then
        type="flag"; action="none"
    else
        type="clean"; action="none"
    fi

    printf '%s' "$score" | jq -c \
        --arg pinned "$pinned" --arg current "${current:-}" \
        --arg type "$type" --arg drift "$drift" --arg action "$action" \
        --arg forSkills "$for_skills" \
        --arg recorded "$recorded" --arg movedTo "$moved_to" --arg tagState "$tag_state" \
        '{subject:.repo, track:.track, pinnedRef:$pinned,
          currentRef:(if $current=="" then null else $current end),
          drift:($drift=="true"), type:$type, verdict:.verdict, reasons:.reasons,
          forSkills:(if $forSkills=="" then null else $forSkills end),
          stars:.stars, license:.license, ageDays:.ageDays, proposedAction:$action}
         + (if $recorded == "" then {} else {pinnedCommit:$recorded} end)
         + (if $tagState == "" then {} else {tagState:$tagState} end)
         + (if $tagState == "tag-moved" then {movedTo:$movedTo} else {} end)
         | if .tagState
           then .reasons = [.tagState] + (.reasons - ["clean"]) else . end
         | if .type == "error" then .verdict = "error" else . end'
}

# apply_state <finding> <priorSubjectState|null> — fold cross-run state into a
# base finding. Detects two STATE-BASED signals the single-run scorer cannot:
#   * popularity collapse — current stars fell ≥ COLLAPSE_PCT% below the tracked
#     reference; surfaced only once SUSTAINED (collapseStreak ≥ 2) so a single
#     noisy reading / metric reset never alarms (spec edge case). The reference
#     is held steady WHILE collapsed (so consecutive runs keep comparing to the
#     pre-drop level) and re-tracks the current value once recovered.
#   * license change — a previously-recorded real license differs now (removed or
#     swapped); we point, never copy (EF-010), but a license regressing is a
#     review-worthy change.
# Both only ever re-type a soft/drift finding (never a hard rot/error) and force
# proposedAction back to "propose" — neither is safe to auto-re-pin. Echoes a
# JSON object {finding:<augmented>, state:<newSubjectState>}.
apply_state() {
    local finding="$1" prior="$2"
    jq -cn --argjson f "$finding" --argjson prior "$prior" \
        --argjson pct "$COLLAPSE_PCT" --arg now "$NOW" '
        ($f.stars) as $cur
        | ($f.license // "NONE") as $lic
        | (if $prior == null then ($cur // 0) else ($prior.refStars // $prior.stars // $cur // 0) end) as $ref
        # Collapse only when we actually observed a star count this run; an absent
        # reading must NOT fabricate a 0-star "collapse". ≥ COLLAPSE_PCT% drop uses
        # <= so a clean 50% halving (the canonical example) is caught.
        | (($prior != null) and ($cur != null) and ($ref > 0) and (($cur * 100) <= ($ref * (100 - $pct)))) as $collapsed
        | (if $collapsed then (($prior.collapseStreak // 0) + 1) else 0 end) as $streak
        | (if $collapsed then $ref else ($cur // $ref) end) as $newref
        | ($collapsed and ($streak >= 2)) as $collapseActive
        | ($prior.license // null) as $plic
        # A license CHANGE requires a real license on BOTH sides (removed → NONE,
        # or swapped MIT→GPL); NOASSERTION means "present but unclassified" (see
        # trust-score) so MIT→NOASSERTION is not a regression and must not flag.
        | (($plic != null)
           and ($plic | IN("", "NONE", "null", "NOASSERTION") | not)
           and ($lic | IN("", "null", "NOASSERTION") | not)
           and ($plic != $lic)) as $licChanged
        | ($f
           | (if $licChanged then .reasons += ["license-change:\($plic)->\($lic)"] else . end)
           | (if $collapseActive then .reasons += ["collapse:\($cur)<ref\($ref)"] else . end)
           | (if (.type == "clean" or .type == "flag" or .type == "drift") then
                 (if $licChanged then .type = "license" | .proposedAction = "propose"
                  elif $collapseActive then .type = "collapse" | .proposedAction = "propose"
                  else . end)
              else . end)
           | .collapseStreak = $streak) as $nf
        | {finding:$nf,
           state:{stars:$cur, license:$lic, verdict:$f.verdict,
                  refStars:$newref, collapseStreak:$streak, lastSeen:$now}}'
}

# ---------------------------------------------------------------------------
# Run
# ---------------------------------------------------------------------------
NOW=$(curation_now)
targets=$(collect_targets)
n_targets=$(printf '%s' "$targets" | jq 'length')
n_watchlist=$(jq '.entries | length' "$AWAITING" 2>/dev/null || echo 0)

# Prior cross-run state (empty object on first ever run).
if [ -f "$STATE_FILE" ]; then
    OLD_STATE=$(cat "$STATE_FILE" 2>/dev/null)
    printf '%s' "$OLD_STATE" | jq -e . >/dev/null 2>&1 || OLD_STATE='{"subjects":{}}'
else
    OLD_STATE='{"subjects":{}}'
fi

# One pass over the targets; accumulate each finding + its new state entry.
findings_arr=()
state_arr=()
while IFS= read -r t; do
    [ -n "$t" ] || continue
    repo=$(printf '%s' "$t" | jq -r '.repoRoot')
    track=$(printf '%s' "$t" | jq -r '.track')
    pin=$(printf '%s' "$t" | jq -r '.pinnedRef')
    base=$(watch_one "$repo" "$track" "$pin")
    subject=$(printf '%s' "$base" | jq -r '.subject')
    verdict=$(printf '%s' "$base" | jq -r '.verdict')
    prior=$(printf '%s' "$OLD_STATE" | jq -c --arg s "$subject" '.subjects[$s] // null')
    if [ "$verdict" = "error" ]; then
        # No fresh observation this run — surface the error finding but PRESERVE
        # the subject's prior state (streak / reference must survive a transient
        # gh outage, else a flapping API would reset the sustained signal).
        findings_arr+=("$base")
        [ "$prior" != "null" ] && state_arr+=("$(jq -cn --arg s "$subject" --argjson v "$prior" '{subject:$s, state:$v}')")
        continue
    fi
    applied=$(apply_state "$base" "$prior")
    findings_arr+=("$(printf '%s' "$applied" | jq -c '.finding')")
    state_arr+=("$(printf '%s' "$applied" | jq -c --arg s "$subject" '{subject:$s, state:.state}')")
done < <(printf '%s' "$targets" | jq -c '.[]')

# Watch-list license-note consistency check (stateless, no cross-run folding).
# Appended after the scored targets so its findings land in the same digest.
while IFS= read -r af; do
    [ -n "$af" ] || continue
    findings_arr+=("$af")
done < <(watch_awaiting_licenses)

if [ "${#findings_arr[@]}" -gt 0 ]; then
    findings=$(printf '%s\n' "${findings_arr[@]}" | jq -s '.')
else
    findings='[]'
fi

# Rebuild the state object from THIS run's subjects (prunes vanished targets).
if [ "${#state_arr[@]}" -gt 0 ]; then
    new_subjects=$(printf '%s\n' "${state_arr[@]}" | jq -s 'map({(.subject): .state}) | add // {}')
else
    new_subjects='{}'
fi
new_state=$(jq -cn --arg now "$NOW" --argjson subj "$new_subjects" \
    '{version:"1.0.0", updatedAt:$now, subjects:$subj}')

# Counts by type. Only actionable findings (rot / drift / error) are SURFACED to
# the operator; "clean" and standing "flag" conditions are counted but not
# re-alarmed each run (no-noise contract).
counts=$(printf '%s' "$findings" | jq -c 'group_by(.type) | map({(.[0].type): length}) | add // {}')
surfaced=$(printf '%s' "$findings" | jq -c '[.[] | select(.type == "rot" or .type == "drift" or .type == "tag-moved" or .type == "error" or .type == "collapse" or .type == "license" or .type == "license-note")]')
n_surfaced=$(printf '%s' "$surfaced" | jq 'length')

unrecorded=$(printf '%s' "$findings" | jq -c '[.[] | select(.tagState == "tag-unrecorded") | "\(.subject)@\(.pinnedRef)"]')

digest=$(jq -cn \
    --argjson unrecorded "$unrecorded" \
    --arg generatedAt "$NOW" --argjson targets "$n_targets" \
    --argjson watchlist "${n_watchlist:-0}" \
    --argjson counts "$counts" --argjson findings "$surfaced" \
    '{generatedAt:$generatedAt, scope:{targets:$targets, watchlist:$watchlist},
      counts:$counts, findingCount:($findings|length), findings:$findings, unrecordedTags:$unrecorded}')

# The #458 open-PR lock, as reported by emit_repin_pr (empty when the lock was
# not consulted: no --emit-pr, --dry-run, or no re-pin finding to emit).
REPIN_LOCK=""
# The drifts emit_repin_pr held back, for the digest to explain (same rule).
REPIN_HELD='[]'

# render_lock_notice — say, in the digest itself, that the re-pin emission was
# locked out. Without it the table's `re-pin` rows read as actions being taken
# while nothing is being opened: the lock once held for 7 nights on a single
# unreviewed draft and every digest of that week looked like a normal night.
# Past LOCK_STALE_DAYS the note becomes a warning; an unknown age (an undatable
# createdAt) escalates too rather than passing for fresh.
render_lock_notice() {
    [ -n "$REPIN_LOCK" ] || return 0
    local num age url count
    num=$(printf '%s' "$REPIN_LOCK" | jq -r '.number // "?"')
    age=$(printf '%s' "$REPIN_LOCK" | jq -r '.ageDays // "?"')
    url=$(printf '%s' "$REPIN_LOCK" | jq -r '.url // empty')
    count=$(printf '%s' "$REPIN_LOCK" | jq -r '.count // 1')
    local ref="#$num"; [ -n "$url" ] && ref="[#$num]($url)"
    local unit="days"; [ "$age" = "1" ] && unit="day"
    if _lock_is_stale; then
        printf '> ⚠️ **Re-pin emission has been locked for %s %s** by %s.\n' "$age" "$unit" "$ref"
        printf '> No re-pin PR can be opened until it is merged or closed, so the drift below keeps accumulating.\n\n'
    else
        printf -- '- Re-pin emission is **locked** by %s (open %s %s): the `re-pin` rows below are proposals, not opened PRs.\n\n' \
            "$ref" "$age" "$unit"
    fi
    [ "$count" -gt 1 ] 2>/dev/null && printf -- '- %s open re-pin PRs hold the lock; the oldest is shown.\n\n' "$count"
    return 0
}

# _lock_is_stale — true when the lock has been held at least LOCK_STALE_DAYS, or
# when its age could not be determined (fail toward escalation: an unknown age
# must never read as "opened today").
_lock_is_stale() {
    [ -n "$REPIN_LOCK" ] || return 1
    local age; age=$(printf '%s' "$REPIN_LOCK" | jq -r '.ageDays // empty')
    case "$age" in
        ''|*[!0-9]*) return 0 ;;
        *) [ "$age" -ge "$LOCK_STALE_DAYS" ] ;;
    esac
}

# render_unrecorded_tags — tag pins nobody can check for a moved tag. The
# validator refuses them; this says it where the nightly result is read.
render_unrecorded_tags() {
    [ "$unrecorded" != "[]" ] || return 0
    printf -- '- Tag pins **not checked** for a moved tag, and not re-pinned: no commit readable in `tag-commits.json` for %s\n\n' \
        "$(printf '%s' "$unrecorded" | jq -r 'map("`\(.)`") | join(", ")')"
}

# render_moved_tags — the pinned tags that name other code than the one reviewed,
# and how to settle each. Repeated every night until someone does.
render_moved_tags() {
    printf '%s' "$surfaced" | jq -e 'any(.[]; .type == "tag-moved")' >/dev/null 2>&1 || return 0
    printf '\n## Tags moved upstream\n\n'
    printf 'The reviewed code is the recorded commit; the tag no longer names it. No re-pin of these repos is automatic. Read what changed and screen the new commit (`bash scripts/lib/curation-safety.sh <owner/repo> <commit>`, then with `--docs`). To accept it, write that commit in `.claude/curation/tag-commits.json`; otherwise remove the recommendation (pinning the recorded commit is no way out: a commit pin follows the default branch).\n\n'
    printf '%s' "$surfaced" | jq -r '.[] | select(.type == "tag-moved")
        | "- **\(.subject)** `\(.pinnedRef)`: `\(.pinnedCommit)` → "
          + (if .movedTo then "`\(.movedTo)` ([compare](https://github.com/\(.subject)/compare/\(.pinnedCommit)...\(.movedTo)))"
             else "tag deleted upstream" end)
          + ((.reasons - ["tag-moved", "tag-gone"]) as $r
             | if ($r | length) > 0 then "; also: " + ($r | map("`\(.)`") | join(", ")) else "" end)'
}

# render_markdown — the human-readable digest (also the issue body). Defined here
# so the emission step below can reuse it before the file-persistence step runs.
render_markdown() {
    printf '# Curation digest — %s\n\n' "$NOW"
    printf -- '- Targets scored: **%s**\n- Findings: **%s**\n\n' "$n_targets" "$n_surfaced"
    render_lock_notice
    render_unrecorded_tags
    if [ "$n_surfaced" -eq 0 ]; then
        printf 'No rot or drift detected. lastVerified refreshed.\n'
        return
    fi
    printf '| Subject | For | Type | Verdict | Pinned | Current | Action |\n'
    printf '|---|---|---|---|---|---|---|\n'
    printf '%s' "$surfaced" | jq -r 'def esc: tostring | gsub("\\|"; "\\|");
        .[] |
        "| \(.subject|esc) | \((.forSkills // "—")|esc) | \(.type|esc) | \(.verdict|esc) | \(.pinnedRef|esc) | \((.currentRef // "?")|esc) | \(.proposedAction|esc) |"'
    render_moved_tags
    render_held_repins "$REPIN_HELD"
}

# OPT-IN gh emission (Slice 3b). Runs BEFORE the file-persistence step so the
# re-pin PR sees a CLEAN working tree (the lastVerified / state writes below
# would otherwise dirty it). Both paths are no-ops unless their flag is set and
# fully fail-safe. Skipped entirely under --dry-run (no outbound mutation).
#
# Fail-safe means the run exits 0 even when GitHub refused the write, so the
# outcome is recorded per channel for digest.json: ok (accepted), failed
# (attempted and refused, or unable to try), none (nothing to send).
DELIVERY_ISSUE=none
DELIVERY_PR=none
if [ "$DRY_RUN" = false ]; then
    if [ "$EMIT_PR" = true ]; then
        repin_summary=$(emit_repin_pr "$surfaced" "$REGISTRY" "$PRESETS_DIR" "$PR_DRAFT" "$NOW")
        n_drafted=$(printf '%s' "$repin_summary" | jq -r '.drafted | length' 2>/dev/null || echo 0)
        [ "${n_drafted:-0}" -gt 0 ] && echo "[OK] re-pin draft PR: $n_drafted skill(s)" >&2
        # Skips that mean "there was a PR to open and it did not happen" are a
        # failed delivery, and so is a drift demoted only because the screen
        # could not read or scan its new ref (an outage, not a verdict). The
        # lock, or a drift the screen genuinely flagged, is none. `no-changes`
        # is failed too: a drift matching no record is never re-pinned, night
        # after night. An unreadable summary is failed: unknown, not quiet.
        DELIVERY_PR=$(printf '%s' "$repin_summary" | jq -r '
            def unscreened: [.safety.reasons[]?] as $r | ($r | length) > 0
                and all($r[]; IN("content-unfetchable","doc-unreadable","scan-error","scan-blind","screen-output-invalid","archive-unreadable",
                    "tag-unresolved","pages-unlistable","pages-unread","detail-lost","screen-emit-failed","docs-review-failed"));
            if (.drafted | length) > 0 then "ok"
            elif (.skipped // "") | IN("no-git","no-repo","dirty-tree","branch","no-commit","push","pr-create","no-changes","tag-commit") then "failed"
            elif any(.demoted[]?; unscreened) then "failed"
            else "none" end' 2>/dev/null) || DELIVERY_PR=failed
        [ -n "$DELIVERY_PR" ] || DELIVERY_PR=failed
        REPIN_LOCK=$(printf '%s' "$repin_summary" | jq -c '.lock // empty' 2>/dev/null) || REPIN_LOCK=""
        REPIN_HELD=$(printf '%s' "$repin_summary" | jq -c '.demoted // []' 2>/dev/null) || REPIN_HELD='[]'
        # Escalate on stderr as well: the box's journal is the ops channel, and a
        # lock silently starving the auto-heal must be greppable there.
        if _lock_is_stale; then
            curation_warn "re-pin lock is STALE: PR #$(printf '%s' "$REPIN_LOCK" | jq -r '.number // "?"') has held it for $(printf '%s' "$REPIN_LOCK" | jq -r '.ageDays // "?"') day(s) — merge or close it to release the auto-heal"
        fi
    fi
    if [ "$EMIT_ISSUE" = true ] && [ "$n_surfaced" -gt 0 ]; then
        issue_body=$(mktemp 2>/dev/null)
        render_markdown > "$issue_body"
        emit_issue "Curation digest — $NOW" "$issue_body" "watch-digest"
        DELIVERY_ISSUE="${CURATION_ISSUE_DELIVERY:-failed}"
        rm -f "$issue_body"
    fi
elif [ "$EMIT_PR" = true ] \
    && [ "$(printf '%s' "$surfaced" | jq '[.[] | select(.proposedAction == "re-pin")] | length')" -gt 0 ]; then
    # --dry-run still CONSULTS the lock (a `gh pr list` READ, never a mutation).
    # Without this, the one command a maintainer runs to inspect a suspicious
    # digest by hand returns exactly the digest that hid the lock in the first
    # place. Gated on --emit-pr and on there being a re-pin to be locked out of,
    # so an observe-only or quiet preview spends no extra call.
    REPIN_LOCK=$(curation_repin_lock) || REPIN_LOCK=""
fi

# Record the lock in the machine-readable digest too, so a consumer can alert on
# it without parsing the markdown. Absent entirely on an unlocked night.
#
# The merged value is assigned ONLY on success. Written as `digest=$(…) || :`
# the assignment lands FIRST and the `|| :` only swallows the status afterwards,
# so a jq failure would blank the whole digest — a guard that destroys exactly
# what it protects. CURATION_LOCK_MERGE_FILTER is a test seam for that path.
if [ -n "$REPIN_LOCK" ]; then
    lock_stale=false
    _lock_is_stale && lock_stale=true
    # The default is built on its own line: a `}` inside a ${VAR:-default} word
    # closes the expansion early, which would hand jq a truncated program.
    lock_filter="${CURATION_LOCK_MERGE_FILTER:-}"
    [ -n "$lock_filter" ] || lock_filter='.repinLock = ($l + {stale:$s})'
    merged=$(printf '%s' "$digest" | jq -c --argjson l "$REPIN_LOCK" --argjson s "$lock_stale" \
        "$lock_filter" 2>/dev/null) \
        && [ -n "$merged" ] && digest="$merged"
fi

# Delivery outcome, merged the same guarded way: assigned only when jq succeeds.
merged=$(printf '%s' "$digest" | jq -c --arg i "$DELIVERY_ISSUE" --arg p "$DELIVERY_PR" \
    '.delivery = {issue:$i, pr:$p}' 2>/dev/null) \
    && [ -n "$merged" ] && digest="$merged"

# Idempotent lastVerified update — only records whose repo was ACTUALLY verified
# this run (verdict != error) are stamped; a gh-errored target keeps its old
# date so "verified" never lies about a repo we could not reach, nor about a tag
# that moved, is gone or could not be read. The temp file
# is created in the registry's own directory so the mv is an atomic same-fs
# rename. Skipped under --dry-run.
if [ "$DRY_RUN" = false ]; then
    scored_ok=$(printf '%s' "$findings" | jq -c '([.[] | select(.verdict == "error" or .tagState) | .subject]) as $no
        | [.[].subject] - $no | unique')
    reg_dir=$(dirname "$REGISTRY")
    if tmp=$(mktemp "$reg_dir/.registry.XXXXXX" 2>/dev/null) \
        && jq --arg now "$NOW" --argjson ok "$scored_ok" \
            '.records |= map(if (.vendorId | split("/")[0:2] | join("/")) as $r | ($ok | index($r)) then .lastVerified = $now else . end)' \
            "$REGISTRY" > "$tmp" 2>/dev/null \
        && mv "$tmp" "$REGISTRY"; then
        :
    else
        [ -n "${tmp:-}" ] && rm -f "$tmp"
        curation_warn "could not update lastVerified in $REGISTRY"
    fi

    # Persist the cross-run state (atomic same-fs rename). Skipped under
    # --dry-run so a dry run never advances the sustained-collapse counters.
    state_dir=$(dirname "$STATE_FILE")
    if tmp=$(mktemp "$state_dir/.watch-state.XXXXXX" 2>/dev/null) \
        && printf '%s\n' "$new_state" > "$tmp" \
        && mv "$tmp" "$STATE_FILE"; then
        :
    else
        [ -n "${tmp:-}" ] && rm -f "$tmp"
        curation_warn "could not update state file $STATE_FILE"
    fi
fi

# Emit the digest. Markdown form when a digest dir is given; JSON always.
if [ -n "$DIGEST_DIR" ]; then
    mkdir -p "$DIGEST_DIR"
    printf '%s\n' "$digest" > "$DIGEST_DIR/digest.json"
    render_markdown > "$DIGEST_DIR/digest.md"
    echo "[OK] digest written: $DIGEST_DIR/digest.json (+ digest.md) — $n_surfaced finding(s)"
else
    printf '%s\n' "$digest"
fi

exit 0
