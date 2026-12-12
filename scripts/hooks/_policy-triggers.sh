#!/usr/bin/env bash
# =============================================================================
# _policy-triggers.sh — Harness-neutral trigger detection for the build gates
# =============================================================================
# CORE side of the core/shell split (specs/agnostic-core/), shared by the
# three gate shells: pre-commit-tests.sh, pre-push-ci.sh, pre-deploy-build.sh.
# Each function answers ONE question about a raw command string — "is this a
# real <commit|push|deploy> invocation?" — so the payload-vs-flag distinction
# (a message merely NAMING the operation) is decided in exactly one place per
# trigger.
#
#   is_git_commit_command <cmd>   0 = a real `git … commit` in command position
#   is_git_push_command <cmd>     0 = a real `git … push` in command position
#                                 (message/--grep values stripped first)
#   is_deploy_command <cmd>       0 = a deploy invocation
#
# What the gates RUN once triggered (npm test, ruff, go build, …) is
# stack detection against the machine, not policy — it stays in the shells.
#
# NOT a hook by itself. Do not register in settings.json.
# macOS bash 3.2 compatible; functions only, no top-level side effects beyond
# sourcing the shared strip helper.
# =============================================================================

# Avoid double-sourcing
if [ -n "${POLICY_TRIGGERS_LOADED:-}" ]; then return 0 2>/dev/null || true; fi
POLICY_TRIGGERS_LOADED=1

# --- policy bootstrap (keep byte-identical across _policy-*.sh; guarded by policy-structure.bats) ---
# Shared message/--grep/--file value strip (single canonical copy in
# _core-helpers.sh). Missing helper file → no-op strip fallback: message
# payloads may then over-block, but a missing file can never turn into a
# silent bypass. POLICY_HAVE_CORE_STRIP keys on CORE_HELPERS_LOADED, NOT on
# `declare -F` alone: a sibling policy lib's no-op fallback also satisfies
# declare -F, and mistaking it for the real strip would skip the per-segment
# defenses that assume values were really stripped (pass-3 false-block class).
_policy_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || true)
# shellcheck source=_core-helpers.sh
if [ -n "$_policy_dir" ] && [ -f "$_policy_dir/_core-helpers.sh" ]; then . "$_policy_dir/_core-helpers.sh"; fi
# shellcheck disable=SC2034  # consumed by dangerous-commands Category 9; set in every copy so the bootstrap stays byte-identical
if [ -n "${CORE_HELPERS_LOADED:-}" ] && declare -F strip_msg_values >/dev/null 2>&1; then
  POLICY_HAVE_CORE_STRIP=1
else
  POLICY_HAVE_CORE_STRIP=0
  declare -F strip_msg_values >/dev/null 2>&1 || strip_msg_values() { printf '%s' "$1"; }
fi
# --- end policy bootstrap ---

# Fire only on an actual `git … commit` at command position, tolerating global
# options (`git -c core.hooksPath=… commit`, `git -C dir commit`). A plain
# substring match both over-blocked read-only commands (`git log --grep "git
# commit"`) and MISSED the `git -c … commit` bypass form.
is_git_commit_command() {
  grep -qE '(^|[;&|])[[:space:]]*git([[:space:]]+-[a-zA-Z]+([[:space:]]+[^[:space:]]+)?)*[[:space:]]+commit([[:space:]]|$)' <<<"$1"
}

# `git [global-opts] push` in COMMAND position: start of a line/segment or
# after ; & | — a message or --grep payload merely NAMING "git push" is data.
# Lead-ins cover wrapper words, `VAR=…` env assignments and sudo; git itself
# may be path-prefixed (/usr/bin/git). Terminator accepts ;&| glued to push
# (`git push;echo done`). Misses fail OPEN (real CI still gates the branch).
is_git_push_command() {
  grep -qE '(^|[;&|])[[:space:]]*((command|env|nohup|nice|sudo)[[:space:]]+|[A-Za-z_][A-Za-z0-9_]*=[^[:space:];&|]*[[:space:]]+)*([^[:space:];&|]*/)?git[[:space:]]+(-[^[:space:]]+[[:space:]]+([^-][^[:space:]]*[[:space:]]+)?)*push([[:space:]]|$|[;&|])' \
    <<<"$(strip_msg_values "$1")"
}

# _ppt_is_base <word> <dir>: 0 when the cd/-C argument <word> names <dir>
# itself: `.`, `./`, `$PWD`, or <dir>'s absolute path (quoted, with a trailing
# slash, or through a symlink). Any other relative name is not <dir>: the
# shell's cd may take it from CDPATH.
_ppt_is_base() {
  local +x a=$1
  case "$a" in \'*\') a=${a#\'}; a=${a%\'} ;; \"*\") a=${a#\"}; a=${a%\"} ;; esac
  case "$a" in .|./|'$PWD'|'${PWD}') return 0 ;; esac
  case "$a" in ""|*[\'\"\$\`\\*?\[~]*) return 1 ;; /*) ;; *) return 1 ;; esac
  [ "$(cd -P -- "$a" 2>/dev/null && pwd -P)" = "$2" ]
}

# git_push_moves_dir <cmd> <dir>: 0 when a `git push` of <cmd> may leave from
# another directory than <dir>. Read step by step, by words, not as a shell
# would: heredoc bodies and message values are dropped; a cd/pushd/popd counts
# only as a step's first word, before the push, and a later cd back to <dir>
# cancels it; -C, --git-dir and --work-tree count only on the pushing git;
# GIT_DIR / GIT_WORK_TREE anywhere. Guessing WHERE a shell lands was wrong in a
# new way at every review, so this only answers "may it leave". A false "yes"
# only skips a local check the real CI still makes; a miss keeps the old
# behaviour (<dir> is checked).
# A heredoc operator and its delimiter word (`<<EOF`, `<<-'END-X'`, `<<\EOF`);
# not `<<<`, nor an arithmetic shift (`1<<2`).
_PPT_HEREDOC='(^|[^<])<<(-?)[[:space:]]*([^[:space:];&|<>()0-9][^[:space:];&|<>()]*)'
git_push_moves_dir() {
  local +x line delim="" dash="" body="" cmd w base want="" skip=0 pos=1 moved=0 ingit=0 gitmove=0
  local +x -a words
  base=$(cd -P -- "$2" 2>/dev/null && pwd -P) || return 0
  while IFS= read -r line; do
    if [ -n "$delim" ]; then
      # Only `<<-` strips the leading tabs of the closing line.
      [ -n "$dash" ] && line=${line#"${line%%[!$'\t']*}"}
      [ "$line" = "$delim" ] && delim=""
      continue
    fi
    body+="$line"$'\n'
    # On the message-stripped line: `-m 'a <<EOF example'` opens nothing.
    case "$line" in *'<<'*) ;; *) continue ;; esac
    if [[ "$(strip_msg_values "$line")" =~ $_PPT_HEREDOC ]]; then
      dash=${BASH_REMATCH[2]}; delim=${BASH_REMATCH[3]}
      delim=${delim//[\'\"\\]/}
    fi
  done <<<"$1"
  cmd=$(strip_msg_values "$body")
  case "$cmd" in *GIT_DIR=*|*GIT_WORK_TREE=*) return 0 ;; esac
  cmd=${cmd//$'\n'/ ; }; cmd=${cmd//[;&|()\{\}]/ ; }
  read -r -d '' -a words <<<"$cmd" || true
  for w in ${words[@]+"${words[@]}"}; do
    if [ "$skip" = 1 ]; then skip=0; continue; fi
    if [ -n "$want" ] && [ "$w" != ";" ]; then
      [ "$w" = -- ] && continue
      if [ "$want" = dir ]; then
        if _ppt_is_base "$w" "$base"; then moved=0; else moved=1; fi
      else
        _ppt_is_base "$w" "$base" || gitmove=1
      fi
      want=""; continue
    fi
    # A bare cd (`cd; git push`) goes HOME.
    [ "$want" = dir ] && moved=1
    want=""
    if [ "$w" = ";" ]; then pos=1; ingit=0; continue; fi
    if [ "$ingit" = 1 ]; then
      case "$w" in
        -C) want=C ;;
        --git-dir|--work-tree) gitmove=1; skip=1 ;;
        --git-dir=*|--work-tree=*) gitmove=1 ;;
        -c|--namespace|--config-env) skip=1 ;;
        -*) ;;
        push) if [ "$moved" = 1 ] || [ "$gitmove" = 1 ]; then return 0; fi; ingit=0 ;;
        *) ingit=0 ;;
      esac
      continue
    fi
    [ "$pos" = 1 ] || continue
    case "$w" in
      sudo|env|command|nohup|nice|time|then|do|else|!|[A-Za-z_]*=*) ;;
      cd|pushd) want=dir; pos=0 ;;
      popd) moved=1; pos=0 ;;
      git|*/git) ingit=1; gitmove=0; pos=0 ;;
      *) pos=0 ;;
    esac
  done
  return 1
}

# Trigger on the common deploy invocations. An earlier pattern required the
# word "deploy" TWICE (or a literal deploy.sh), so it was INERT on `npm run
# deploy`, `vercel deploy`, `make deploy`, … — the gate silently never ran.
# Still deliberately scoped (the build is expensive) and matches "deploy" as a
# verb/subcommand, so `npm run build` and other non-deploy commands don't fire.
is_deploy_command() {
  grep -qiE '(^|[[:space:]&|;])((npm|yarn|pnpm)[[:space:]]+(run[[:space:]]+)?deploy|(vercel|netlify|wrangler|serverless|sls|flyctl|fly|firebase|eas|kamal|dokku)[[:space:]]+([^&|;]*[[:space:]])?deploy|make[[:space:]]+([^&|;]*[[:space:]])?deploy|(\./)?deploy\.sh)' <<<"$1"
}
