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

# `git`, then a `push` word in the same simple command (a word ending in git
# counts too: the error only keeps the old behaviour).
_PPT_SECOND_PUSH='git[[:space:]]([^;&|]*[[:space:]])?push([[:space:]]|$|[;&|)])'

# Prints, one per line, the directories the `git … push` commands of <cmd> run
# in, starting from <base>. It follows only the plain forms: `cd DIR`/`pushd
# DIR` as a whole `&&`/`;` step before the push, and `git -C DIR … push`.
# Anything else that may change the directory before a push — a quote, a
# subshell, a brace group, a pipe, a background job, a heredoc, a substitution,
# if/case/loops, `popd`, a `cd` it does not parse, GIT_DIR/GIT_WORK_TREE,
# --git-dir/--work-tree, a missing dir — returns 1, and the caller keeps its
# old behaviour (the session's dir). A shell parser here was wrong in a new
# way at every review; the plain forms are what agents actually write.
git_push_target_dir() {
  local +x cmd dir="$2" seg t i n arg prefix="" found="" k lost=0 cond prevcd=0
  local +x -a toks segs
  cmd=$(strip_msg_values "$1")
  # A step joined by && runs only if the one before it succeeded: a cd there
  # is followed only after another followed cd (`cd a && cd b`).
  cmd=${cmd//&&/$'\n\001'}; cmd=${cmd//;/$'\n'}
  n=0
  while IFS= read -r seg; do segs[n]=$seg; n=$((n + 1)); done <<<"$cmd"
  k=0
  while [ "$k" -lt "$n" ]; do
    seg=${segs[k]}; k=$((k + 1))
    cond=0
    case "$seg" in $'\001'*) seg=${seg#$'\001'}; cond=1 ;; esac
    if case "$seg" in *push*) is_git_push_command "$seg" ;; *) false ;; esac; then
      # A second push in the same step (`git push a || git -C b push`,
      # `… & …`, `… | …`, `(git push)`) is not read: keep the old behaviour.
      # Only a `git … push` pair of words counts: `push` inside a branch
      # (`fix/pre-push`), an option (`--push-option`) or a path is no push.
      [[ "${seg#*push}" =~ $_PPT_SECOND_PUSH ]] && return 1
      # Before this push: a dir change it did not follow, or one hidden in a
      # form it does not read?
      [ "$lost" = 0 ] || return 1
      if _ppt_mentions_dir_change "$prefix" && _ppt_is_complex "$prefix"; then return 1; fi
      read -r -a toks <<<"$seg" || true
      i=0
      while [ "$i" -lt "${#toks[@]}" ]; do
        case "${toks[i]}" in
          GIT_DIR=*|GIT_WORK_TREE=*) return 1 ;;
          env|command|nohup|nice|sudo|time|[A-Za-z_]*=*) i=$((i + 1)) ;;
          *) break ;;
        esac
      done
      t=${toks[i]:-}
      if [ "${t##*/}" != git ]; then
        # A push it cannot read (`cd x & git push`, `(git push)`): only safe
        # when nothing in the command could have moved it.
        _ppt_mentions_dir_change "$prefix$seg" && return 1
        arg=$dir
      else
        arg=$dir; i=$((i + 1))
        while [ "$i" -lt "${#toks[@]}" ]; do
          case "${toks[i]}" in
            push) break ;;
            -C) arg=$(_ppt_resolve_dir "$arg" "${toks[i + 1]:-}" -P) || return 1; i=$((i + 2)) ;;
            -c|--namespace|--super-prefix|--config-env) i=$((i + 2)) ;;
            --git-dir|--git-dir=*|--work-tree|--work-tree=*) return 1 ;;
            -*) i=$((i + 1)) ;;
            *) return 1 ;;
          esac
        done
      fi
      case $'\n'"$found" in *$'\n'"$arg"$'\n'*) ;; *) found="$found$arg"$'\n' ;; esac
    else
      read -r -a toks <<<"$seg" || true
      # A whole step `cd DIR` (DIR may be quoted): one word after cd, or two
      # after `cd --`, nothing else in the step.
      arg=""; [ "${toks[1]:-}" = "--" ] && arg=1
      if { [ "${toks[0]:-}" = cd ] || [ "${toks[0]:-}" = pushd ]; } \
         && [ "${#toks[@]}" -le $((arg ? 3 : 2)) ] \
         && { [ "$cond" = 0 ] || [ "$prevcd" = 1 ]; }; then
        arg=${toks[1]:-}
        [ "$arg" = "--" ] && arg=${toks[2]:-}
        dir=$(_ppt_resolve_dir "$dir" "$arg") || return 1
        # Followed: its own quoting is not a hidden form, but a cd split out
        # of a quoted script (`bash -c '…; cd x; …'`) must still be seen.
        prefix="${prefix}cd X"$'\n'
        prevcd=1
        continue
      elif _ppt_mentions_dir_change "$seg"; then
        lost=1   # popd, `xargs cd`, `builtin cd`, GIT_DIR=… exported
      fi
    fi
    prefix="$prefix$seg"$'\n'
    prevcd=0
  done
  [ -n "$found" ] || return 1
  printf '%s' "$found"
}

# _ppt_mentions_dir_change <text>: 0 if <text> names something that can move
# the directory or the repository a push uses.
_ppt_mentions_dir_change() {
  case "$1" in *cd*|*pushd*|*popd*|*GIT_*|*--git-dir*|*--work-tree*) ;; *) return 1 ;; esac
  grep -qE '(^|[^A-Za-z0-9_-])(cd|pushd|popd)([^A-Za-z0-9_-]|$)|GIT_DIR|GIT_WORK_TREE|--git-dir|--work-tree' <<<"$1"
}

# _ppt_is_complex <text>: 0 if <text> holds a shell form the resolver does not
# follow (quotes, subshells, groups, pipes, background, redirections,
# substitutions, heredocs, control flow).
_ppt_is_complex() {
  grep -qE "[#|&(){}<>\`\$'\"\\\\]|(^|[[:space:]])(if|then|else|elif|fi|case|esac|for|while|until|do|done|select|function|exec|eval|source|builtin|\.)([[:space:]]|$)" <<<"$1"
}

# _ppt_resolve_dir <base> <arg> [-P]: absolute path of <arg> from <base>, logical
# as the shell's cd, or physical with -P,
# or 1 if <arg> needs the shell to expand it or names no directory. An empty
# <base> (already unknown) stays unknown unless <arg> is absolute.
_ppt_resolve_dir() {
  local +x base="$1" arg="$2" p
  local +x quoted=0
  case "$arg" in
    \'*\') arg=${arg#\'}; arg=${arg%\'}; quoted=1 ;;
    \"*\") arg=${arg#\"}; arg=${arg%\"}; quoted=1
           case "$arg" in *[\$\`\\\"]*) return 1 ;; esac ;;
  esac
  # A quoted ~ is a literal directory name for the shell, never $HOME.
  [ "$quoted" = 1 ] && case "$arg" in \~*) arg="./$arg" ;; esac
  case "$arg" in
    ""|-|*[\'\"\$\`\\*?\[]*) return 1 ;;
    \~) p=$HOME ;;
    \~/*) p="$HOME/${arg#\~/}" ;;
    \~*) return 1 ;;
    /*) p=$arg ;;
    *) [ -n "$base" ] || return 1; p="$base/$arg" ;;
  esac
  # Logical, as the shell's own cd: a later `cd ..` crosses back a symlink.
  # -P for `git -C`: git calls chdir(), which takes `..` physically.
  if [ "${3:-}" = -P ]; then (cd -P -- "$p" 2>/dev/null && pwd -P)
  else (cd -- "$p" 2>/dev/null && pwd); fi
}

# Trigger on the common deploy invocations. An earlier pattern required the
# word "deploy" TWICE (or a literal deploy.sh), so it was INERT on `npm run
# deploy`, `vercel deploy`, `make deploy`, … — the gate silently never ran.
# Still deliberately scoped (the build is expensive) and matches "deploy" as a
# verb/subcommand, so `npm run build` and other non-deploy commands don't fire.
is_deploy_command() {
  grep -qiE '(^|[[:space:]&|;])((npm|yarn|pnpm)[[:space:]]+(run[[:space:]]+)?deploy|(vercel|netlify|wrangler|serverless|sls|flyctl|fly|firebase|eas|kamal|dokku)[[:space:]]+([^&|;]*[[:space:]])?deploy|make[[:space:]]+([^&|;]*[[:space:]])?deploy|(\./)?deploy\.sh)' <<<"$1"
}
