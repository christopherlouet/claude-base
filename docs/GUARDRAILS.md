# Guardrails — what claude-base enforces that a bare Claude project doesn't

Claude (Opus) is already a strong coder. On a well-scoped task it writes good code
**without** claude-base — our own measurements show that honestly (see
[`eval/value-proof/`](../eval/value-proof/)). So the value of this foundation is
**not** "better code".

The value is the **net of enforced checkpoints that is present by default**. A
fresh `claude` project has *none* of these; you would have to know each one exists,
wire it up, and remember to run it every time. claude-base ships ~25 of them,
active from `init` — a method, specialists on tap, and deterministic guardrails.
Each one targets a real failure mode; together they lower the chance a change ships
broken, insecure, or half-done.

> **How to read the last column.** "Native?" = does a bare Claude project have this
> by default. The answer is **No** for every row — that *is* the point. Native
> Claude *can* do most of these if you ask precisely and remember every time;
> claude-base makes them automatic, consistent, and model-independent.

Everything here is **opt-out** (an env var per gate, noted in
[`reference/hooks-reference.md`](reference/hooks-reference.md)) — guardrails, not
handcuffs.

---

## 1. Method gates — *how the work is done*

The biggest differentiator: a bare session jumps straight to code. claude-base
routes work through a process, and the **artifacts** it produces (a spec, a plan,
tests-first, an audit report, a clean PR) are things a native session never makes.

| Gate | What it prevents | How enforced | Native? |
|------|------------------|--------------|---------|
| **Explore-before-edit** | changing code you don't understand | `work-explore`, workflow rule | No |
| **Specify** (user stories + Given/When/Then) | building the wrong thing | `work-specify` | No |
| **Plan-before-code** | architecture decided mid-implementation | `work-plan` | No |
| **TDD (tests first)** | code with no/After-the-fact tests | `tdd-enforcement` rule, `dev-tdd` | No |
| **Audit-before-commit** | shipping unreviewed (security/a11y/perf) | `qa-loop "score 90"` | No |
| **Conventional commits / PR structure** | unreadable history, thin PRs | `git` rule, `work-commit`/`work-pr` | No |

## 2. Security gates — *blocking, at the moment of the action*

| Gate | What it prevents | How enforced | Native? |
|------|------------------|--------------|---------|
| **Main-branch protection** | committing straight to `main` | PreToolUse (auto-branch) | No |
| **Secret scan** | a hardcoded key/token reaching the repo (writes only: reading `.env` or another secrets file is deliberately not blocked, and its content reaches the transcript) | PreToolUse `secret-scan.sh` (built-in, zero-dep) | No |
| **Command validator** | fork bombs, `curl \| sh`, `--no-verify` gate-bypass, forced `git push`, … | PreToolUse + PreSkillShellCommand `command-validator.sh` | No |
| **Destructive-op confirm** | `DROP`/`TRUNCATE`/`rm -rf` data loss via a command | PreToolUse + PreSkillShellCommand destructive guard | No |
| **Destructive-migration** | destructive DDL written into a migration *file* | PreToolUse `destructive-migration.sh` | No |
| **Config-protection** | weakening a linter/formatter config (ESLint, Prettier, Biome, Ruff, markdownlint — not tsconfig or pyproject) to silence a check | PreToolUse `config-protection.sh` | No |
| **Bash-write guard** | dodging the guards above by writing via Bash (`>`/`tee`/`sed -i`) to a lint config, a secrets file, or a tracked file on `main` | PreToolUse + PreSkillShellCommand `bash-write-guard.sh` | No |
| **Lessons budget** | the personal lessons store (`~/.claude/rules/lessons.md`, loaded into every session) growing past its byte budget — a capture must merge or drop first; any shrink always passes, a `(seen N times)` bump is growth like any other; the history register `~/.claude/lessons-history.md` is never measured | PreToolUse `lessons-budget-guard.sh` (+ `bash-write-guard.sh` refuses shell writes to it) | No |
| **Pre-deploy build** | deploying when the prod build is broken | PreToolUse deploy guard | No |

`PreToolUse` never fires for shell that a skill injects as it loads, a third-party skill's included.
The three Bash safety guards are therefore wired on `PreSkillShellCommand` as well (Claude Code
2.1.332+). The secret scan and the test, push and deploy gates are not.

### The native layer beside them: `permissions.deny`, and what it cannot express

`.claude/settings.json` also ships native `permissions.deny` rules. They are a real refusal — not
a hook — and they cover things no foundation hook does: `git reset --hard`, `git clean -fdx`,
`git push --force`. Keep them. They are prefixes, though: the push rules need the flag right after
`push` or `push origin`. The command validator refuses the rest: `-f`, `--force`, `--mirror` or a `+ref`
wherever it sits in a `git push` (`--force-with-lease` passes). It guards
against an accident, not an evasion: a push hidden in `bash -c "…"`, backticks, an alias, a variable
or a script file still gets through, and an unquoted `echo git push -f` is refused. On the hosting side, a protected branch is what refuses
every form.

But **do not read coverage into a deny rule without checking its shape.** Measured on this
repository (2026-09-01, `specs/guardrail-cleanup/native-coverage.md`): the Bash deny matcher is
**token-boundary aware**. A rule matches a command that continues with a *new* token, never one
that continues the *same* token.

| Rule | Refuses | Does not refuse |
|---|---|---|
| `Bash(rm -rf node_modules:*)` | `rm -rf node_modules`, `rm -rf node_modules foo` | `rm -rf node_modules/.cache` |
| `Bash(rm -rf /:*)` | `rm -rf /` — the bare root, and only that | `rm -rf /home/<user>`, `rm -rf /usr` |
| `Bash(mkfs:*)` | `mkfs …` | `mkfs.ext4 …` — a different token |

Two consequences worth stating plainly:

- **A rule ending mid-token can never fire.** `Bash(dd if=:*)` was measured never to match, because
  the device path continues that token. A rule beginning with a redirection (`Bash(> /dev/sda:*)`)
  cannot fire either — a command's first token is a program, not an operator. Both shapes are now
  refused by `tests/settings-guards.bats`; a rule that cannot fire is worse than an absent one,
  because it reads as protection.
- **`:*` is a wildcard only at the end of a rule.** Measured on 2026-12-22 (CLI 2.1.356):
  `Bash(find:* -delete)` let `find … -delete` run, `Bash(find * -delete)` refused it. The same test
  file refuses this shape in the settings and in the JSON examples of the docs.
- **The hook is what covers the destructive class.** `command-validator.sh` refuses `rm -rf /`,
  several system directories at once, `dd if=/dev/zero of=/dev/sda`, `mkfs.ext4 /dev/sda1` and — since
  the gap was measured on 2026-09-01 — an entire home directory (`/home/<user>`, `/Users/<user>`,
  and the `/home` container itself), while anything *inside* a home stays allowed. All measured.
  The two layers are complementary, and neither replaces the other.

Widening a deny rule is a *widening*, with the usual obligation to measure what it costs in false
blocks first. `scripts/validator-corpus.sh` measures the **hook**, not this list; the instrument for
this layer is `scripts/native-deny-corpus.sh`, which runs a model of the native matcher over the same
corpus:

```bash
scripts/native-deny-corpus.sh --with-rule 'Bash(dd:*)'
```

It prints the delta **and the support** — how many corpus commands the candidate could have caught.
A delta of zero over a support of zero is an absence of measurement, not a cost of nothing, and the
tool says so rather than leaving the zero to speak. Today the corpus holds no `dd`, `mkfs`, `rm` or
`chown` command at all, so for those families it is blind and a wider rule still needs evidence from
somewhere else.

### Path rules and the Bash sandbox: why neither ships

A path rule such as `deny: Read(~/.ssh/**)` looks like it fences a directory off. Measured on
2026-09-27 (CLI 2.1.283, fresh `claude -p` sessions, a witness file standing in for the secret, a
decoy rule as control) and again on 2026-12-22 (CLI 2.1.356, same answers), it does less:

| Read of the denied file | Refused? |
|---|---|
| the `Read` tool | yes |
| `cat <path>` with the path written in the command | yes |
| a script that builds the path, then reads it | **no — the content leaks** |
| `ssh -i <path> …` | **no** |

So the rule refuses the literal read and nothing that goes around it. On `~/.ssh` it would still
leave the key usable, while a literal read of anything under the directory (a public key, the
`config` file) is refused like the key itself. The foundation therefore ships **no** path rule on `~/.ssh`,
`~/.gnupg` or `~/.aws`.

The same split applies to writes. `permissions.blockWritesOutsideWorkingDirectories` (CLI 2.1.314+)
makes Write, Edit and NotebookEdit refuse any path outside the working directories. Measured on
2026-12-22 (CLI 2.1.356): the Write tool was refused, and `echo hi > <same directory>` in Bash went
through. It stops a misdirected edit, not a command, and it also refuses legitimate writes to
`~/.claude/`, such as `/lessons`, unless that directory is added with `/add-dir`, `--add-dir`, or
`additionalDirectories` in user or managed settings (project settings do not lift the block). Per the
[settings reference](https://code.claude.com/docs/en/settings-reference#permissions-blockwritesoutsideworkingdirectories),
it also takes away the `EnterWorktree` and `ExitWorktree` tools. The foundation does not ship it; turn
it on per machine or per project if that trade suits you.

The **Bash sandbox** (`sandbox.enabled`) is designed to close that gap: it limits what a command
and its children can read, write and reach on the network. That was not measured, because on the
host tested (Ubuntu 26.04, CLI 2.1.283, then 2.1.356 with the same error) the sandbox does not start, and it is not enabled in the
shipped settings for that reason:

- Since 24.04, Ubuntu sets `kernel.apparmor_restrict_unprivileged_userns=1`. `bwrap` itself runs,
  but everything it launches drops to a profile that denies capabilities, and Claude Code's seccomp
  helper needs one in a nested user namespace. **Every** Bash command then fails, `echo` included:
  `apply-seccomp: write /proc/self/setgroups (nested userns is capability-restricted …)`.
  `enableWeakerNestedSandbox` does not change it.
- With `allowUnsandboxedCommands` at its default (`true`), a `claude -p` run did **not** fall back
  outside the sandbox: the command simply failed. On 2.1.356, three commands in a row in one session
  all failed the same way, with `failIfUnavailable`, `enableWeakerNestedSandbox` or neither set.

Enabling it by default would break Bash for every user on such a host. On macOS (Seatbelt) or a
Linux without that restriction, it can be enabled per machine in `~/.claude/settings.json` (not
measured there yet); prove it on a harmless command first, since a sandbox that cannot start
turns every Bash call into a failure. Making it start on Ubuntu means
relaxing the user-namespace restriction for a `bwrap` binary, a host-wide trade-off the foundation
does not make for you.

Where the sandbox does start, two later changes matter (from the changelog, not measured here): since
2.1.341 sandboxed commands no longer read saved SSH, cloud and similar logins by default (allow one
path with `sandbox.filesystem.allowRead`; npm, GitHub CLI, Docker and Kubernetes logins stay readable
unless you add them under `sandbox.credentials.files`), and since 2.1.345 auto mode checks sandboxed commands
like any other, so `sandbox.autoAllowBashIfSandboxed` no longer approves them there.

These are observations of CLI 2.1.283 and 2.1.356, not limits of the design: re-test when a later CLI changes
how the sandbox starts its seccomp helper, and revisit the shipped settings if it then starts.

## 3. Verification gates — *proof, not the model's word*

| Gate | What it prevents | How enforced | Native? |
|------|------------------|--------------|---------|
| **Pre-commit tests** | committing with a red suite | PreToolUse (runs tests, blocks) | No |
| **Pre-push CI parity** | a push that fails CI on something runnable locally | `.husky/pre-push` → `preflight.sh` | No |
| **Format + type/lint feedback** | unformatted code; type/lint errors slipping by | PostToolUse (auto-format + tsc/eslint re-injected) | No |
| **Coverage check** | a test edit that drops coverage unnoticed | PostToolUse | No |
| **Substance gate** | hollow tests, stubs, and focused `.only` tests that make a green suite prove nothing | PostToolUse `substance-check.sh` — **advisory**: flags the finding to the agent, never blocks | No |
| **zsh PIPESTATUS guard** | a pipe check that reads `${PIPESTATUS[0]}` under zsh (the Bash tool's shell when yours is zsh, the macOS default), where it expands to an empty string with no error, so a failed stage reads as success | PreToolUse `zsh-pipestatus-guard.sh` (blocks; silent when the shell is bash; fails open on a crash, `onFailure: "continue"`) | No |

## 4. Anti-gaming gates — *stop defeating the gate instead of satisfying it*

| Gate | What it prevents | How enforced | Native? |
|------|------------------|--------------|---------|
| **Counts self-heal** | derived counters drifting into a CI failure | pre-commit `sync-counts.sh` | No |
| **`--no-verify` block** | skipping the whole pre-commit/pre-push stack | command-validator CATEGORY 9 | No |
| **Config-protection** | "passing" the linter by disabling its rule | (see §2) | No |
| **Substance gate** | "passing" tests with assertion-free / `.only` tests — flagged, not blocked | (see §3) | No |

## 5. Audit gates — *on demand, expert-grade*

| Gate | What it prevents | How enforced | Native? |
|------|------------------|--------------|---------|
| **Security audit** | OWASP Top 10 vulnerabilities | `qa-security`, `qa-loop` | No |
| **Accessibility audit** | WCAG 2.1/2.2 violations | `wcag-audit` | No |
| **Performance audit** | Core Web Vitals / bottlenecks | `qa-perf` | No |
| **Audit-fix loop** | shipping below a quality bar | `qa-loop "score 90"` | No |

## 6. Integrity gates — *keep the project honest*

| Gate | What it prevents | How enforced | Native? |
|------|------------------|--------------|---------|
| **Doc/counter integrity** | docs & counters drifting from `.claude/` | PostToolUse `base-integrity-check.sh` | No |
| **`.env` in `.gitignore`** | committing a real `.env` | SessionStart check | No |
| **Dependencies installed** | "works on my machine" / missing `node_modules` | SessionStart check | No |
| **Private names** | an end user's private project names reaching this public repo *in staged paths or staged content* | pre-commit `private-names-check.sh` | No |

> **Private names, in detail.** This foundation is developed against real personal
> projects, so their names slip into docs, specs and fixtures — historically into
> the very checklists meant to catch them. The protected-name list therefore lives
> **outside the repo** (`~/.claude/private-names`, or `CLAUDE_BASE_PRIVATE_NAMES`):
> committing the list would publish exactly what it protects. **No list means a
> silent no-op**, so a fresh clone of the public foundation is never blocked by a
> list it does not have. The gate scans only what a commit *adds*, so a
> pre-existing mention never blocks unrelated work and removing one is always
> allowed. Names are matched as fixed strings, case-insensitively. Prefer a
> distinctive form (`orchid-relay-backup`, not `relay`) — a name that is also an
> ordinary word will block correct commits. An entry **shorter than 4 characters
> is refused and named on stderr**: matched as a substring it would block
> ordinary text (`K` inside `const kilo = 1000;`), and a gate that refuses every
> second commit gets bypassed wholesale. Such a name cannot be protected this
> way — give it a longer distinctive form. The rest of the list keeps working;
> only the short entry is dropped. Deliberate bypass: `SKIP_PRIVATE_NAMES=1`.
>
> **Known limits** — the gate sees the staged *paths* and staged *content*, and
> nothing else. A commit **message** or a **branch name** carrying a private name
> still becomes public on push, and neither is covered here. Treat this gate as
> the floor, not the whole fence.

### The convention behind the gate: name the ROLE, not the machine

A deterministic gate only catches what someone thought to list. The habit it
backs up is this: **in a spec, a plan, a task or a doc, name the role a thing
plays — never the private identity it happens to have.** Write "a self-hosted
homelab host", "the CI runner", "the staging database"; keep the address, the
hostname and the login in personal notes.

This matters because the leak does not arrive through carelessness. It arrives
through *correct documentation of a private fact*: a spec is supposed to record
where a thing deploys, so writing "deployment target is `user@10.x.y.z`" looks
exactly like doing the job well. That is what happened here — a curation-engine
spec recorded its real deployment host, and it sat in this public repo for two
months. No mechanism could have caught it: a project-name checklist does not
cover hosts, and a secret scanner does not consider an RFC1918 address a secret.

What counts as a private identity, in practice:

| Do not write | Write instead |
|--------------|---------------|
| an internal IP or hostname (`192.0.2.10`, `nas.local`) | "the homelab host", "the internal registry" |
| a shell target (`user@host`) | "the deploy account on that host" |
| a personal path (`/home/<you>/src/<project>`) | "the project root" |
| an end user's private project name | "a personal project", `<project-a>` |

Documentation examples are the deliberate exception: RFC5737/RFC1918 sample
addresses in a networking tutorial are content, not identity. The test is
whether the value points at something that actually exists and is yours.

---

## How we know these earn their place (not just exist)

This catalogue is backed by measurement, not assertion — the honest result of the
[`eval/value-proof/`](../eval/value-proof/) work:

- **Deterministic gates are proven by construction + recurrence** — see
  [`eval/value-proof/LEDGER.md`](../eval/value-proof/LEDGER.md) and the executable
  [`gate-demo`](../eval/value-proof/gate-demo/) matrix (each gate catches a planted
  violation **and** spares a clean control).
- **New gates are added only when measured** — a candidate ships only if a casual
  Opus session actually commits the failure it guards (e.g. secret-hardcode and
  focused-`.only` slip ~50% of the time; `.env.example` sync was measured at ~0%
  and **deliberately not built**, to avoid a redundant gate).
- **Honest scope** — on a single bounded task with a capable model the *behavioral*
  delta is small; the value is the *presence and consistency* of this whole net,
  and its insurance value grows on weaker models. We don't oversell "better code".

See [`POSITIONING.md`](POSITIONING.md) for where this sits in the broader value story.
