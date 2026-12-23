#!/usr/bin/env bash
# =============================================================================
# _policy-dangerous-commands.sh — Harness-neutral core of the command guard
# =============================================================================
# CORE side of the core/shell split (specs/agnostic-core/). Holds the 10
# dangerous-command categories and the whole verdict logic; contains NO
# harness plumbing (no stdin envelope, no exit-2, no hook JSON). The Claude
# Code shell is scripts/hooks/command-validator.sh; a future harness shell
# sources this same file and translates the verdict to its own convention.
#
# Verdict contract:
#   validate_command <command-string>
#     allow → return 0, no output
#     deny  → return 1, human-readable reason line(s) on stdout
#
# NOT a hook by itself. Do not register in settings.json.
# macOS bash 3.2 compatible; functions only, no top-level side effects beyond
# sourcing the shared strip helper.
# =============================================================================

# Avoid double-sourcing
if [ -n "${POLICY_DANGEROUS_COMMANDS_LOADED:-}" ]; then return 0 2>/dev/null || true; fi
POLICY_DANGEROUS_COMMANDS_LOADED=1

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

# _pipe_interp_runs_stdin <interpreter> <text-after-it>
# Return 1 ONLY when the word right after the interpreter hands it its program
# as an argument, so the piped download is mere data; return 0 (refuse) for
# everything else. An ALLOW-list on purpose: parsing options to find the
# program let through `bash /dev/stdin`, `bash -euo pipefail`, an empty
# `bash $opts` and option VALUES holding a c or an e — each of which runs the
# download (independent review, 2026-09-26). The list is what 17,093 real
# agent commands showed: `python3 -c`, `python3 -m`, `node -e`, plus the plain
# shapes of the same idea. A script-file operand stays refused, as before.
# Input is lowercased: perl's -E arrives as -e.
_pipe_interp_runs_stdin() {
  local +x interp="$1" rest="$2" tok
  [[ "$rest" =~ ^[[:space:]]+([^[:space:]]+) ]] || return 0
  tok="${BASH_REMATCH[1]}"
  # The shell family gets no -c exemption: its -c program can read the pipe in
  # turn (`sh -c sh`, `bash -c "$(cat)"`), and no real agent command piped a
  # download into `sh -c` (30 days of transcripts, 2026-09-27).
  case "$interp" in
    python*) [[ "$tok" =~ ^-[cm]$ ]] && return 1 ;;
    perl|ruby) [[ "$tok" =~ ^-[nlpa]*e$ ]] && return 1 ;;
    node) [[ "$tok" =~ ^(-e|-p|--eval|--print)$ ]] && return 1 ;;
  esac
  return 0
}

# _pipe_to_shell <lowercased-command>
# Print the downloader (curl or wget) and return 0 when some line pipes its
# download into an interpreter that runs it. Line-scoped, like the grep it
# replaced. Every pipe after the download is examined, not only the first:
# the download flows down the whole pipeline, so neither a harmless
# `| python3 -c` nor a filter (`| jq`, `| tr`) makes a later `| sh` harmless.
# A `||` is not a pipe and is stepped over.
#
# Cost matters: this runs on EVERY command under the hook's timeout. A command
# without curl or wget returns at once (a saving only, no verdict depends on
# it), and lines are split into an array in one linear pass — peeling them one
# by one with ${s#*$'\n'} took 10 s on a 2,000-line heredoc in a UTF-8 locale.
# Not read from a heredoc or here-string either:
# bash serves those from a temp file, and one it cannot create skips the loop
# and ALLOWS the command.
_pipe_to_shell() {
  local +x s="$1" line rest tool interp stage glob_was_on=0 after_or i IFS _PQ_S _PQ_D
  case "$s" in *curl*|*wget*) ;; *) return 1 ;; esac
  local +x dl_re='(curl|wget)[[:space:]](.*)$'
  local +x stage_re='^[[:space:]]*([^[:space:]|]*/)?(sh|bash|zsh|dash|ksh|python[0-9.]*|perl|ruby|node)($|[^a-z0-9].*$)'
  local +x cont=$'\\\n' lines stages
  # A backslash-newline continues the same command: join it before the line
  # split, or a download and the pipe continued below it read as two lines.
  s="${s//"$cont"/ }"
  case "$-" in *f*) ;; *) glob_was_on=1; set -f ;; esac
  IFS=$'\n'
  # shellcheck disable=SC2206  # word-splitting on newlines is the point; globbing is off
  lines=( $s )
  for line in "${lines[@]}"; do
    # Leftmost-longest: the FIRST downloader on the line, so every pipe after
    # any download on it is examined.
    [[ "$line" =~ $dl_re ]] || continue
    tool="${BASH_REMATCH[1]}"
    rest="${BASH_REMATCH[2]}"
    # One split into pipeline stages, linear in the line: re-matching the rest
    # after each pipe was quadratic (4.6 s for 3,000 pipes on one line). An
    # empty stage is the middle of `||`, which is not a pipe.
    IFS='|'
    # shellcheck disable=SC2206  # splitting on | is the point; globbing is off
    stages=( $rest )
    IFS=$'\n'
    # Indexed, not "${stages[@]:1}": an empty array under `set -u` is an
    # unbound-variable error on bash < 4.4 (macOS ships 3.2).
    [ "${#stages[@]}" -gt 1 ] || continue
    _PQ_S=0; _PQ_D=0; after_or=0
    _pq_advance "${stages[0]}"
    i=0
    while [ $((i += 1)) -lt "${#stages[@]}" ]; do
      stage="${stages[$i]}"
      if [ -z "$stage" ]; then after_or=1; continue; fi
      # A | inside a quoted argument (`grep -E 'a|b'`, `sed 's|x|y|'`) is not
      # a pipe: judge a stage only when no quote is open before it. A leading
      # & is the `|&` form, which pipes stderr too.
      if [ "$after_or" = 0 ] && [ "$_PQ_S" = 0 ] && [ "$_PQ_D" = 0 ] \
         && [[ "${stage#&}" =~ $stage_re ]]; then
        # Copy the groups out first: the helper runs its own =~ and
        # overwrites BASH_REMATCH.
        interp="${BASH_REMATCH[2]}"
        if _pipe_interp_runs_stdin "$interp" "${BASH_REMATCH[3]}"; then
          [ "$glob_was_on" = 1 ] && set +f
          printf '%s' "$tool"
          return 0
        fi
      fi
      after_or=0
      _pq_advance "$stage"
    done
  done
  [ "$glob_was_on" = 1 ] && set +f
  return 1
}

# _pq_advance <text>
# Carry the open/closed state of single and double quotes (_PQ_S, _PQ_D)
# across <text>. Only the quote characters are walked, so a stage without
# quotes costs one pattern test. Escaped quotes are not modelled.
_pq_advance() {
  local +x t="$1" q
  case "$t" in *[\'\"]*) ;; *) return 0 ;; esac
  t="${t//[^\'\"]/}"
  while [ -n "$t" ]; do
    q="${t:0:1}"; t="${t:1}"
    if [ "$q" = "'" ]; then
      [ "$_PQ_D" = 0 ] && _PQ_S=$((1 - _PQ_S))
    else
      [ "$_PQ_S" = 0 ] && _PQ_D=$((1 - _PQ_D))
    fi
  done
  return 0
}

# _forced_push <command>
# Return 0 when a `git push` carries -f, --force, --mirror
# or a +refspec, wherever it sits. The command is read character by character,
# as the shell does (quotes, escapes, $(…), redirections, comments, heredocs):
# a first version split it with regexes and a review got a forced push past it
# in seven ways (2026-12-23). Text is not a command: a quoted PR body or grep
# pattern naming one passes. Outside quotes, git may be any word, not only the
# first: listing the prefixes that can precede it (timeout, xargs, find -exec…)
# always missed one. The cost is `echo git push -f` being refused.
# A heredoc body is read only when a shell is on its opening line (`bash <<EOF`,
# `cat <<EOF | sh`); elsewhere it is text, such as a commit message.
# In an option cluster, what follows `o` is its value.
# This guards against an accident, not an evasion. Known to pass: `bash -c "…"`,
# aliases, variables and other expansions ({+main,}, ${F:+--force}), a push
# inside backticks, a script written by a heredoc then run, a `case` inside a
# quoted "$(…)", and what follows a heredoc whose delimiter starts with a digit
# or whose opening line leaves a quote open.
_forced_push() {
  case "$1" in *git*push*) ;; *) return 1 ;; esac
  # A command starting with {" is raw JSON, passed whole by a harness that could
  # not parse it, with the command inside one quoted string. Match loosely there,
  # an extra block beats a bypass.
  if [[ "$1" =~ ^\{[[:space:]]*\" ]]; then
    grep -qE "git([^;&|]|>&|&>)*push([^;&|]|>&|&>)*([[:space:]\"']|\\\\[nt])(--force|--m[a-z]*|-[a-np-zA-Z0-9]*f[a-zA-Z0-9]*|\\+[^[:space:]]+)([^a-zA-Z0-9-]|\$)" <<<"$1"
    [ $? -ne 1 ]; return $?  # only "ran, no match" allows
  fi
  # awk's exit status is the verdict: 3 = forced. Any other failure (awk missing)
  # must not read as "not forced", so only 0 allows.
  # State per nesting level d: q quote, w word being read, has it started,
  # W/N finished words of the current command, redir = next word is a file name.
  local +x rc=0
  printf '%s\n' "$1" | LC_ALL=C awk '
    BEGIN { d = 0; base = 0; hd = 0; hn = 0; body = 0; inbody = 0; cont = 0 }
    function judge(   g, i, n, t) {
      n = N[d]
      for (g = 1; g <= n; g++) {
        if (W[d, g] !~ /^(.*[\/\\])?git(\.exe)?$/) continue
        for (i = g + 1; i <= n && W[d, i] ~ /^-/; i++)
          if (W[d, i] ~ /^(-C|-c|--git-dir|--work-tree|--namespace|--exec-path|--config-env|--attr-source|--super-prefix)$/) i++
        if (i > n || W[d, i] != "push") continue
        for (i++; i <= n; i++) {
          t = W[d, i]
          if (t ~ /^(-[a-np-zA-Z0-9]*o|--push-option|--repo|--receive-pack|--exec)$/ && t !~ /^-[a-np-zA-Z0-9]*f/) { i++; continue }
          if (t == "--force" || t ~ /^--m/ || t ~ /^-[a-np-zA-Z0-9]*f/ || t ~ /^\+./) forced = 1
        }
      }
    }
    function endw() {
      if (has[d]) { if (redir[d]) redir[d] = 0; else W[d, ++N[d]] = w[d] }
      w[d] = ""; has[d] = 0
    }
    function endcmd() { endw(); judge(); N[d] = 0; redir[d] = 0 }
    function open() { d++; q[d] = ""; w[d] = ""; has[d] = 0; N[d] = 0; redir[d] = 0 }
    # Capped: no word that matters is longer, and appending without a bound made
    # one 200 KB quoted string quadratic.
    function add(c) { if (length(w[d]) < 300) w[d] = w[d] c; has[d] = 1 }
    # Read one line; return 1 when a backslash continues it on the next.
    function scan(line,   i, len, c, nx, t) {
      len = length(line)
      for (i = 1; i <= len; i++) {
        c = substr(line, i, 1); nx = substr(line, i + 1, 1)
        if (q[d] == "s") { if (c == "\047") q[d] = ""; else add(c); continue }
        if (c == "\\") { if (i == len) return 1; add(nx); i++; continue }
        if (q[d] == "a") { if (c == "\047") q[d] = ""; else add(c); continue }
        if (c == "$" && nx == "(") { add("Q"); open(); i++; continue }
        if (q[d] == "d") { if (c == "\"") q[d] = ""; else add(c); continue }
        if (c == "`") { if (q[d] == "b") q[d] = ""; else { add("Q"); q[d] = "b" }; continue }
        if (q[d] == "b" || (c == "$" && nx == "\"")) continue
        if (c == "$" && nx == "\047") { q[d] = "a"; has[d] = 1; i++; continue }
        if (c == "\047") { q[d] = "s"; has[d] = 1; continue }
        if (c == "\"") { q[d] = "d"; has[d] = 1; continue }
        if (c == "#" && !has[d]) return 0
        if (c == " " || c == "\t") { endw(); continue }
        if (c == "<" || c == ">") {
          if (w[d] ~ /^[0-9]*$/) { w[d] = ""; has[d] = 0 } else endw()
          redir[d] = 1
          t = substr(line, i)
          if (!body && t !~ /^<<</ && match(t, /^<<-?[ \t]*[^ \t;|&<>()0-9][^ \t;|&<>()]*/)) {
            t = substr(t, 1, RLENGTH); i += RLENGTH - 1
            dash[++hn] = (t ~ /^<<-/); sub(/^<<-?[ \t]*/, "", t)
            gsub(/["\047\\]/, "", t); delim[hn] = t
            code[hn] = (line ~ /(^|[^A-Za-z0-9_.-])(ba|z|da|k|s)?sh([^A-Za-z0-9_.-]|$)/); redir[d] = 0
          } else if (match(t, /^[<>&|]+/)) i += RLENGTH - 1
          continue
        }
        if (c == "(") {
          if (has[d] && nx == ")") { i++; endcmd(); continue }
          if (has[d] || redir[d]) add("Q"); else endcmd()
          open(); continue
        }
        if (c == ")") { endcmd(); if (d > base) d--; continue }
        if (c == "&" && nx == ">") { endw(); continue }
        if (c == ";" || c == "|" || c == "&") { endcmd(); continue }
        add(c)
      }
      return 0
    }
    function finish() { while (d > base) { endcmd(); d-- } }
    function endbody() { finish(); base = keep; inbody = 0 }
    {
      # A heredoc starts once its own command line ends, continuations included.
      if (hd < hn && !cont) {
        t = $0; if (dash[hd + 1]) sub(/^\t+/, "", t)
        if (t == delim[hd + 1]) { if (inbody) endbody(); hd++; next }
        if (!code[hd + 1]) next
        if (!inbody) { keep = base; base = d; open(); inbody = 1 }
        body = 1; more = scan($0); body = 0
        if (!more) endbody()
        next
      }
      cont = scan($0)
      if (cont) next
      if (q[d] != "") add("\n"); else endcmd()
    }
    END { if (inbody) endbody(); finish(); endcmd(); exit forced ? 3 : 0 }' || rc=$?
  [ "$rc" -ne 0 ]
}

validate_command() {
  local +x CMD="$1"
  [ -z "$CMD" ] && return 0

  # Strip git message / --grep / --file VALUES (the quoted string or next token
  # after -m/-am/--message/--file/-F/--grep) BEFORE the pattern scans. A trigger
  # token that appears only as a commit-message or --grep PAYLOAD is data, never
  # executed, so it must not falsely block a benign command (`git commit -m
  # "document mkfs usage"`, `git log --grep "passwd rotation"`). Done on the raw
  # CMD (case preserved) so -F/--grep match precisely, then lowercased for the
  # scans.
  #
  # Heredoc BODIES are deliberately NOT stripped, even when they only quote a
  # command (a note, a PR body). An attempt to strip "data" heredocs (#596,
  # closed 2026-09-26) freed 7 of 3,959 real heredoc commands, and an
  # independent review then found 8 confirmed bypasses: `tee x.sh >/dev/null
  # <<EOF` then `bash x.sh`, `bash -c "$(cat <<EOF…)"`, a `<<EOF` inside a
  # comment hiding the real commands after it, writes to ~/.bashrc or
  # .git/hooks. Telling a heredoc apart with regexes, without a shell parser,
  # leaves one more hole each time. Pass quoted text through a FILE instead
  # (`gh pr create --body-file f`, `git commit -F f`).
  local +x CMD_STRIPPED CMD_LOWER CMD_NQ
  CMD_STRIPPED=$(strip_msg_values "$CMD")
  # Normalize: lowercase, collapse whitespace
  CMD_LOWER=$(printf '%s' "$CMD_STRIPPED" | tr '[:upper:]' '[:lower:]' | tr -s ' ')
  # A quote-stripped copy for the protected-path checks, so a quoted target
  # (`rm -rf '/etc'`, `dd of="/dev/sda"`) can't slip past a regex anchored on the
  # path after the flags.
  CMD_NQ=$(printf '%s' "$CMD_LOWER" | tr -d "\"'")

  # === CATEGORY 1: Fork bombs and resource exhaustion ===
  if grep -qE ':\(\)\{.*\|.*&' <<<"$CMD_LOWER"; then
    printf '%s\n' "BLOCKED: Fork bomb detected."
    return 1
  fi
  # `yes | consumer` — the infinite generator. Matched in COMMAND POSITION
  # (string start, or after a `; & | ( {` separator) rather than as three loose
  # letters, and requiring a REAL pipe: `\|` not followed by another `|`.
  #
  # The previous literal `yes \|` was wrong in both directions. Too broad: it
  # fired on `echo YES || echo NO`, where `yes` is an argument and `||` is
  # logical OR — a benign command blocked as a fork bomb. Too narrow: it demands
  # a space before the pipe, so the real generator escaped as `yes|consumer` and
  # as `yes '' | consumer`. Command-position anchoring also gives word
  # boundaries for free (`yesterday | wc`, `eyes.txt`).
  local +x YES_PIPE='(^|[;&|({])[[:space:]]*yes([[:space:]][^|]*)?\|([^|]|$)'
  if grep -qE "(while true|for \(\(;;|$YES_PIPE)" <<<"$CMD_LOWER"; then
    # Allow if it's a test/watch command
    if ! grep -qE '(jest|vitest|mocha|pytest|watch|poll|retry|timeout)' <<<"$CMD_LOWER"; then
      printf '%s\n' "BLOCKED: Potential infinite loop detected."
      printf '%s\n' "Command: $(echo "$CMD" | head -c 200)"
      return 1
    fi
  fi

  # === CATEGORY 2: Dangerous pipe-to-shell patterns ===
  # Match any interpreter at any pipe after the download, with an optional path
  # prefix (`| /bin/sh`, `| zsh`, `| python3`). The trailing ($|[^a-z0-9]) both
  # terminates the interpreter name and stops `sh` from matching inside
  # `shellcheck`. Scope: the plain `curl … | sh` an agent actually writes;
  # deliberate obfuscation (`\sh`, process substitution `sh <(curl …)`,
  # `python3 -c 'exec(stdin)'`) is out of scope by design. Only an interpreter
  # that takes its PROGRAM from the pipe is refused (see _pipe_interp_runs_stdin):
  # `| python3 -c '…'` parses the download as data, the shape of 79 of 84 blocks
  # measured on real agent commands, none of which executed a download.
  local +x _dl
  if _dl=$(_pipe_to_shell "$CMD_LOWER"); then
    printf '%s\n' "BLOCKED: Pipe-to-shell detected ($_dl | sh). Download first, verify, then execute."
    return 1
  fi

  # === CATEGORY 3: Disk/filesystem destruction ===
  # mkfs matches its filesystem-specific forms too (`mkfs.ext4`, `mkfs.vfat`), the
  # most common real invocation — the bare `mkfs\s` form missed all of them.
  if grep -qE '(mkfs(\.[a-z0-9]+)?|fdisk|parted|wipefs)\s' <<<"$CMD_LOWER"; then
    printf '%s\n' "BLOCKED: Disk formatting/partitioning operation detected."
    return 1
  fi
  # Device write via of=… regardless of argument order (`dd of=/dev/sda if=…` was
  # a bypass — the previous regex required if= to appear before of=).
  if grep -qE 'dd\s+([^&|;]*\s)?of=\s*/dev/(sd|nvme|vd|hd|xvd|mmcblk|loop)' <<<"$CMD_NQ"; then
    printf '%s\n' "BLOCKED: Direct write to device detected (dd)."
    return 1
  fi
  if grep -qE '>\s*/dev/(sd|nvme|vd|hd|xvd)' <<<"$CMD_NQ"; then
    printf '%s\n' "BLOCKED: Redirection to block device detected."
    return 1
  fi

  # === CATEGORY 4: Privilege escalation ===
  # Match `sudo` in COMMAND position: at the start, after a separator (; & |, so
  # && and || are covered too), optionally preceded by env-var assignments
  # (FOO=bar sudo …), a wrapper command (env/command/exec/xargs/nice/… sudo …),
  # and/or an absolute path (/usr/bin/sudo). A leading-only or assignment-only
  # lead-in was bypassable via `env sudo`, `command sudo`, `xargs sudo` or
  # `/usr/bin/sudo`. The command-position anchor still keeps the word `sudo`
  # inside a string or message from matching. Scope: the forms a well-meaning
  # agent types; deliberate obfuscation (`$(sudo …)`, `\sudo`) is out of scope —
  # a best-effort anti-accident guard, not an anti-evasion boundary.
  if grep -qE '(^|[;&|])\s*(([a-z_][a-z0-9_]*=[^[:space:]]*|command|exec|env|xargs|nice|nohup|setsid|time|stdbuf|timeout)\s+)*(/[^[:space:]]*/)?sudo(\s|$)' <<<"$CMD_LOWER"; then
    printf '%s\n' "BLOCKED: Privilege escalation (sudo). Operate without root privileges."
    return 1
  fi
  if grep -qE '(passwd|visudo|usermod|useradd|userdel|groupmod)\s' <<<"$CMD_LOWER"; then
    printf '%s\n' "BLOCKED: System user/group modification detected."
    return 1
  fi

  # === CATEGORY 5: Network reconnaissance (outside pentest context) ===
  if grep -qE '(nmap|masscan|zmap)\s' <<<"$CMD_LOWER"; then
    printf '%s\n' "BLOCKED: Network scanning tool detected. Authorize with SKIP_COMMAND_VALIDATOR=1 for a pentest context."
    return 1
  fi

  # === CATEGORY 6: System service manipulation ===
  if grep -qE 'systemctl\s+(stop|disable|mask|restart)\s' <<<"$CMD_LOWER"; then
    # Allow restart of dev services
    if ! grep -qE '(docker|nginx|postgresql|mysql|redis|node)' <<<"$CMD_LOWER"; then
      printf '%s\n' "BLOCKED: System service manipulation detected."
      return 1
    fi
  fi
  if grep -qE 'kill\s+-9\s+(1|init|systemd)' <<<"$CMD_LOWER"; then
    printf '%s\n' "BLOCKED: Attempt to kill the init process."
    return 1
  fi

  # === CATEGORY 7: Protected system paths ===
  # Any-depth deletion inside a purely-system tree (no legit subdir to delete).
  # The flag group accepts long flags AND hyphenated ones — the [a-z]+ form could
  # not match --no-preserve-root, which is precisely the flag that turns the
  # otherwise-safe bare-root form back into a destructive one.
  # The path may appear ANYWHERE in the argument list, not only first: one system
  # directory alone was refused while the same directory listed after another was
  # not. Bounded by [^;|&]* so a match cannot reach across a command separator.
  # Runs on the dequoted command so a quoted protected path is caught.
  if grep -qE 'rm\s+([^;|&]*\s)?/(etc|boot|sys|proc|usr/lib|lib|s?bin)\b' <<<"$CMD_NQ"; then
    printf '%s\n' "BLOCKED: Deletion in a protected system directory."
    return 1
  fi
  # Whole-tree wipe of a system root that DOES hold legit subdirs (/usr /var /opt):
  # block only the bare root (`rm -rf /var`, optional trailing slash) — a real
  # subpath like /var/www/html stays allowed. Closes the gap where `rm -rf /usr`
  # slipped through while `/usr/lib` was blocked.
  # /root is root's own home: a leaf like /usr rather than a container, so it
  # belongs to the bare-root rule and not to the home rule below.
  if grep -qE 'rm\s+([^;|&]*\s)?/(usr|var|opt|root)/?(\s|$)' <<<"$CMD_NQ"; then
    printf '%s\n' "BLOCKED: Deletion of a system tree root (/usr, /var, /opt or /root)."
    return 1
  fi
  # Home directories. Found by Phase 3 of the guardrail-cleanup pass while
  # measuring the platform's native deny layer: `rm -rf /home/<user>` passed
  # BOTH layers. The native rule `Bash(rm -rf /:*)` ends mid-token, so it covers
  # only the bare root, and this policy had no rule for a home at all.
  #
  # /home and /Users are CONTAINERS of homes, which needs a shape neither
  # neighbour above has — /etc blocks at any depth, /usr blocks only its bare
  # root. Here BOTH the container and one whole home are irreversible, while
  # anything inside a home is ordinary work:
  #
  #   /home              blocked      the container
  #   /home/alice        blocked      one entire home, with or without a
  #                                   trailing slash or a /* glob
  #   /home/alice/build  ALLOWED      the single most common legitimate rm
  #
  # /Users is macOS's spelling of the same tree, and this foundation ships to
  # macOS. It is spelled LOWERCASE here on purpose: CMD_NQ is derived from
  # CMD_LOWER, so the stream this pattern reads has already been case-folded — a
  # capitalised `/Users` in the pattern can never match. (The test for the macOS
  # form is what caught it; the Linux cases passed and hid it.)
  #
  if grep -qE 'rm\s+([^;|&]*\s)?/(home|users)(/[^/[:space:];|&]+)?/?\*?(\s|$)' <<<"$CMD_NQ"; then
    printf '%s\n' "BLOCKED: Deletion of a home directory."
    return 1
  fi
  # The same home through `~`, `~name` and `$HOME` / `${HOME}` / `${HOME:?}`.
  # The shell expands them only AFTER this guard has read the command, so the
  # literal rule above never saw one: the 2026-09-14 audit found `rm -rf $HOME`,
  # `rm -fr $HOME` and `rm -rf ~/` all allowed.
  #
  # Same two-level shape: the whole home (bare, trailing slash, `/*` glob) is
  # refused, anything inside it stays ordinary work. Measured before widening on
  # 611 real agent rm commands: every one aimed at `~` was a subpath, and none
  # changed verdict. The token must START the argument, so `notes.txt~` and
  # `./~draft` are not a home; it must END at whitespace, a separator or the end,
  # so `$HOME_BUILD_DIR` is not one either, while `rm -rf ~;` and `(rm -rf ~)`
  # are. `rm` must be a word of its own (`\rm` and `/bin/rm` still are), or
  # `terraform fmt ~` would read as a home deletion.
  if grep -qE '(^|[^a-z0-9_.-])rm\s+([^;|&]*\s)?(~[a-z0-9_.-]*|\$home|\$\{home(:[?-][^}]*)?\})/?\*?(\s|[;&|)]|$)' <<<"$CMD_NQ"; then
    printf '%s\n' "BLOCKED: Deletion of a home directory."
    return 1
  fi
  # The bare filesystem root, which had no rule at all until the guardrail-cleanup
  # pass probed for it (specs/guardrail-cleanup/inventory.md).
  #
  # `rm` defends itself against the plain form — --preserve-root is the default —
  # but not against the two forms that matter: the GLOB form, which the shell
  # expands to the top-level directories before rm sees a slash at all, and
  # --no-preserve-root, which switches the built-in defence off. The harm is
  # irreversible, so this is refused whatever rm would have done on its own.
  #
  # Narrow on purpose: the slash must END the argument (optionally as a glob), so
  # a real path like /tmp/build or /var/www/html never reaches this rule. It ends
  # at whitespace, a separator or the end, like the home rule above: `rm -rf /*;`
  # used to slip through, caught only by the native deny Bash(rm -rf /*:*) until
  # that rule was dropped (2026-09-25). The glob shapes are `/*`, `//*`, `/*/`,
  # `/.*` and a brace list such as `/{*,.*}`.
  if grep -qE 'rm\s+([^;|&]*\s)?/+(\*|\.\*|\{[^}/]*\})?/?(\s|[;&|)]|$)' <<<"$CMD_NQ"; then
    printf '%s\n' "BLOCKED: Deletion of the filesystem root."
    return 1
  fi
  if grep -qE '(chmod|chown)\s.*/(etc|boot|sys|proc|usr)\b' <<<"$CMD_LOWER"; then
    printf '%s\n' "BLOCKED: Permission change on a system directory."
    return 1
  fi

  # === CATEGORY 8: Environment/secret exfiltration ===
  if grep -qE 'cat\s+.*\.(env|pem|key|cert)\s*\|.*(curl|wget|nc |netcat)' <<<"$CMD_LOWER"; then
    printf '%s\n' "BLOCKED: Potential secret exfiltration detected."
    return 1
  fi
  if grep -qE 'env\s*\|.*(curl|wget|nc |netcat)' <<<"$CMD_LOWER"; then
    printf '%s\n' "BLOCKED: Environment variable exfiltration detected."
    return 1
  fi

  # === CATEGORY 9: Verification bypass (git --no-verify) ===
  # Blocks skipping the pre-commit / pre-push gates. ADVISORY guardrail, not a hard
  # boundary (an agent can still bypass via the Bash tool — `sed -i` a hook,
  # HUSKY=0, …). The command is split into SEGMENTS — first joining backslash-
  # newline continuations, then splitting on newlines and shell separators
  # (; && || | &) — and ONLY the segments that are a git commit/push are
  # inspected. That way a -n/--no-verify belonging to a chained `git log -n 5`, a
  # heredoc BODY line, or hidden across a `\`-continuation is neither misattributed
  # to nor hidden from the commit. Within a segment, message VALUES (after
  # -m/-am/--message/-F/--file) are stripped so a flag NAMED in a commit message is
  # ignored while a real flag AFTER the message is still caught; and commit/push
  # must be the git SUBCOMMAND (only options may precede it) so `git log --grep
  # commit` is not mistaken for a commit. The splitter runs on CMD_STRIPPED (the
  # multiline-aware global strip): a message VALUE spanning newlines is removed
  # BEFORE segmentation, so its lines can neither false-trip the -n scan nor hide
  # a real --no-verify sitting after the closing quote (both happened with the
  # old line-based strip). The per-segment strip below stays as defense in depth
  # for the no-helper fallback path.
  # Granular opt-out: SKIP_NO_VERIFY_CHECK=1 disables ONLY this category.
  local +x _maybe_git
  case "$CMD" in *git*commit*|*git*push*) _maybe_git=1 ;; *) _maybe_git=0 ;; esac
  if [ "${SKIP_NO_VERIFY_CHECK:-0}" != "1" ] && [ "$_maybe_git" = 1 ]; then
    # `git <options...> <subcommand>`: only tokens starting with '-' (and their
    # non-option values) may sit between `git` and the subcommand.
    local +x _git_cp='git[[:space:]]+(-[^[:space:]]+[[:space:]]+([^-][^[:space:]]*[[:space:]]+)?)*(commit|push)([[:space:]]|$)'
    local +x _git_commit='git[[:space:]]+(-[^[:space:]]+[[:space:]]+([^-][^[:space:]]*[[:space:]]+)?)*commit([[:space:]]|$)'
    local +x _nv_hit="" _seg _segf _segq
    while IFS= read -r _seg; do
      grep -qiE "$_git_cp" <<<"$_seg" || continue
      # Message VALUES were already removed by the global multiline-aware strip
      # when the shared helper is present; re-stripping here would misread the
      # token AFTER a now-value-less -m (e.g. a real --no-verify) as its value
      # and swallow it. The per-segment sed runs ONLY on the no-helper fallback
      # path, where values are still in the segment.
      if [ "$POLICY_HAVE_CORE_STRIP" = 1 ]; then
        _segf="$_seg"
      else
        _segf=$(echo "$_seg" \
          | sed -E "s/[[:space:]]-[a-z]*m([[:space:]]+|=)('[^']*'|\"[^\"]*\"|[^[:space:]]+)//g" \
          | sed -E "s/[[:space:]](--message|--file|-F)([[:space:]]+|=)('[^']*'|\"[^\"]*\"|[^[:space:]]+)//g")
      fi
      # --no-verify, tolerating git's unambiguous-abbreviation (--no-veri, --no-ver…).
      if grep -qiE '(^|[[:space:]])--no-ver[a-z]*([[:space:]=]|$)' <<<"$_segf"; then
        _nv_hit="verify"; break
      fi
      # Short -n (no-verify) on commit only. Standalone -n on the stripped flags; a
      # bundled cluster (-nm/-anm/-an) on a QUOTE-STRIPPED copy. The cluster arm
      # allows a TRAILING n (`-an` = -a + --no-verify) — requiring a letter AFTER n
      # missed that reordering — but scanning the quote-stripped copy (not the raw
      # segment) keeps a ` -n ` inside a commit MESSAGE from false-matching, since a
      # real short-flag cluster is never quoted while message text is.
      _segq=$(printf '%s' "$_seg" | sed -E "s/'[^']*'//g; s/\"[^\"]*\"//g")
      if grep -qiE "$_git_commit" <<<"$_seg"; then
        if grep -qE '(^|[[:space:]])-n([[:space:]]|$)' <<<"$_segf" \
           || grep -qE '(^|[[:space:]])-[a-z]*n[a-z]*([[:space:]]|$)' <<<"$_segq"; then
          _nv_hit="n"; break
        fi
      fi
    done < <(printf '%s' "$CMD_STRIPPED" \
      | awk '{ if (sub(/\\$/,"")) printf "%s ", $0; else print }' \
      | awk '{ gsub(/\|\||&&|;|\||&/,"\n"); print }')
    if [ "$_nv_hit" = "verify" ]; then
      printf '%s\n' "BLOCKED: 'git --no-verify' bypasses the pre-commit/pre-push gates. Fix the failing check instead of skipping it."
      return 1
    elif [ "$_nv_hit" = "n" ]; then
      printf '%s\n' "BLOCKED: 'git commit -n' (no-verify) bypasses the pre-commit gate. Fix the failing check instead of skipping it."
      return 1
    fi
  fi

  # === CATEGORY 10: Forced push ===
  # The native deny rules are prefixes and miss a flag placed after the branch.
  # Raw command, not CMD_STRIPPED: that strip can leave a quote open, which would
  # hide a push chained after the commit.
  if _forced_push "$CMD"; then
    printf '%s\n' "BLOCKED: Forced push (-f, --force, --mirror or +ref) can erase commits on the remote. Use --force-with-lease, or ask the user to run it."
    return 1
  fi

  # All checks passed
  return 0
}
