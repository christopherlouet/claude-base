---
sidebar_position: 10
title: "Advanced Features"
description: "Use Claude Code's built-in styles first: **Concise**, **Explanatory**, **Learning** and **Proactive** (`/output-style style`). The foundation adds 7 f"
tags:
  - "reference"
---

<!-- Auto-generated from docs/ - DO NOT EDIT -->

# Advanced Features

## Output Styles

Use Claude Code's built-in styles first: **Concise**, **Explanatory**, **Learning** and **Proactive** (`/output-style <style>`). The foundation adds 7 formats they do not cover, in `.claude/output-styles/`: `technical`, `review`, `emoji`, `minimal`, `structured`, `debug`, `metrics`.

## Specification Templates

Templates in `.claude/templates/` for the Explore → Specify → Plan → TDD → Audit → Commit workflow:

| Template | Used by |
|----------|-------------|
| `spec-template.md` | `/work:work-specify` |
| `plan-template.md` | `/work:work-plan` |
| `tasks-template.md` | `/work:work-plan` |

Structure: `specs/[feature]/` contains `spec.md`, `plan.md`, `tasks.md`, `clarifications.md` (opt).

Conventions: `P1`=MVP, `P2`=Important, `P3`=Nice-to-have, `[P]`=parallelizable, `[US1]`=User Story 1.

Proxmox templates (Terraform) available in `.claude/templates/proxmox/`.

## Automatic Memory (CLI 2.1.76+)

Claude Code automatically saves and recalls memories as work progresses (preferences, decisions, project context). Memories are stored in `~/.claude/memory/`.

| To memorize | To put in CLAUDE.md | To put in rules/ |
|-------------|------------------------|---------------------|
| Personal preferences | Project conventions | Per-language/framework rules |
| Architecture decisions | Mandatory workflow | Code patterns |
| Team context | Documentation references | Verification checklist |

Best practices:
- Let Claude memorize preferences and decisions (avoids repetition)
- Keep in CLAUDE.md what is shared with the team (versioned in git)
- Do not duplicate: if it is in CLAUDE.md, no need to memorize it
- Use "remember that..." to force an explicit memorization

## Effort Levels (CLI 2.1.76+)

`/effort` command to control the reasoning level (interactive slider since v2.1.111):

| Level | Command | Use case |
|--------|----------|-------------|
| `low` | `/effort low` | Exploration, formatting, simple tasks |
| `medium` | `/effort medium` | Standard development, fixes |
| `high` | `/effort high` | Architecture, audit, complex refactoring, debug |
| `xhigh` | `/effort xhigh` | Critical system architecture, advanced security audit (Fable 5.2 / 5.1 / 5, Opus 5.6 / 5.5 / 5 / 4.8 / 4.7, Sonnet 5.6 / 5.5 / 5, Haiku 5.5; not Opus 4.6 or Sonnet 4.6) |
| `max` | `/effort max` | The ceiling, above `xhigh` — reserve for the hardest single problem; slowest and most expensive per turn |

Recommendations per foundation workflow:

| Phase | Recommended effort |
|-------|-------------------|
| `/work:work-explore` | low |
| `/work:work-specify`, `/work:work-plan` | high |
| `/dev:dev-tdd` | medium |
| `/qa:qa-audit`, `/qa:qa-security` | high or xhigh |
| `/work:work-commit` | low |

## Named Sessions (CLI 2.1.76+)

`--name` / `-n` flag to name a session at startup:

```bash
claude --name "feature-auth"
claude -n "fix-login-bug"
```

Combine with git worktrees for isolated and identifiable sessions:

```bash
git worktree add ../myapp-auth -b feature/auth
cd ../myapp-auth && claude -n "auth-feature"
```

## VSCode URI Handler (CLI 2.1.76+)

Open a Claude Code tab programmatically from VSCode:

```
vscode://anthropic.claude-code/open
```

Useful for: CI/CD integration, setup scripts, notification hooks.

## Opus 5.6 (recommended default, since 2026-12-21)

`claude-opus-5-6` is the default of the `opus` tier alias since CC 2.1.354 (2026-12-21) on most plans and providers, at the same price as Opus 5.5: `$4/$20` per MTok with cache reads at `$0.20`, 1M context, 128K output, adaptive thinking always on, `medium` effort by default. On the Anthropic API and subscriptions, agent `model: opus` frontmatter picks it up with no change; on Google Cloud's Agent Platform and most Bedrock regions it needs Opus 5.6 quota, or `ANTHROPIC_DEFAULT_OPUS_MODEL` set, else requests fail or hang. An effort level or auto-compact window saved for Opus 5.5 does not carry over (set it again with `/effort` or `/autocompact`). Exceptions: on Enterprise plans an admin turns the 5.6 models on, after which `opus` uses Opus 5.6 but the default model stays on Opus 5.5 for now; the Claude apps gateway stays on the 5.5 models until an admin lists the 5.6 ones under `models`; on cloud providers the resolution depends on provider and region (see the [CHANGELOG 2.1.354](https://github.com/anthropics/claude-code/blob/main/CHANGELOG.md)); `/model claude-opus-5-5` goes back. Fast mode does not run Opus 5.6 on the Claude API (see [Fast Mode](#fast-mode-research-preview)). Opus 5.6 requires 30-day data retention unless the organization is confirmed for zero data retention with it, and Claude Code's default Opus moved to it: a zero-data-retention organization sets `ANTHROPIC_DEFAULT_OPUS_MODEL` to stay on Opus 5.5. For API callers it also changes structured outputs and earlier-turn edits: read [what's new](https://platform.claude.com/docs/en/models/opus-5-6/whats-new-opus-5-6) before switching a pinned ID. ([Opus 5.6](https://platform.claude.com/docs/en/models/opus-5-6/overview), [announcement](https://www.anthropic.com/claude-opus-5-6-and-sonnet-5-6))

## Opus 5.5 (default from 2026-09-22 to 2026-12-21)

`claude-opus-5-5` was the default of the `opus` tier alias since CC 2.1.280 (2026-09-22) on every provider but Microsoft Foundry (where `opus` still resolves to Opus 4.6), and Claude Code's default model on every subscription plan: that release moved Pro and Team Standard from Sonnet to Opus, matching Max, Team Premium and Enterprise. It is **cheaper than the Opus 5 it replaces**: `$4/$20` per MTok with cache reads at `$0.20` (Opus 5: `$5/$25`, `$0.50`), 1M context, 128K output. Agent `model: opus` frontmatter picks it up with no change, but two defaults moved with it: Claude Code runs Opus 5.5 at **`medium` effort by default** (Opus 5 defaults to `high`), and its adaptive thinking is always on. Fast mode on it costs `$8/$40` per MTok (see [Fast Mode](#fast-mode-research-preview)). Opus 5 (released 2026-07-24, within ~0.5% of Fable 5's peak scores, [announcement](https://techcrunch.com/2026/07/24/anthropic-launches-opus-5/)) and Opus 4.8 stay available. ([pricing](https://platform.claude.com/docs/en/about-claude/pricing), [models overview](https://platform.claude.com/docs/en/about-claude/models/overview), [model config](https://code.claude.com/docs/en/model-config))

## Fable 5.2 (above-Opus tier — a deliberate niche)

`claude-fable-5-2` (since 2026-11-09, CC 2.1.321 — the default Fable model behind the `fable` alias, superseding `claude-fable-5-1`, which `/model claude-fable-5-1` still selects): 1M context (default and max), 128K output, `$8/$40` per MTok. Anthropic's own guidance calls Opus 5.6 the model to start with for most workloads, and says to reach for Fable when evals on an Opus model at higher effort still fall short — which is the position this foundation already took. It stays a **rare, deliberate escalation**.

**What changed with 5.2 is the sticker price.** Input and output dropped 20% from 5.1 (`$10/$50`) and cache reads to `$0.20` (5.1: `$0.25`). Against Opus 5.6 (`$4/$20`, `$0.20`, the same as Opus 5.5) Fable 5.2 is **2× on input and output and the same per cache read** — the 5.1 argument that it was dearer on every line of the bill no longer holds, the 2× does. Anthropic reports Fable 5.2 at `high` effort matching Opus 5.5 at `max` on its FrontierCode benchmark for about half the cost per task: a vendor figure on one benchmark, worth your own eval before it changes a default. Fast mode on it costs `$16/$80`. ([pricing](https://platform.claude.com/docs/en/about-claude/pricing), [announcement](https://www.anthropic.com/claude-fable-and-mythos-5-2))

A **`fable` alias exists** in sub-agent `model:` frontmatter (alongside `sonnet`, `opus`, `haiku`, full ids and `inherit`), and it follows the newest Fable model — except in Claude apps gateway sessions, where `fable` and `best` still resolve to Fable 5 (CC 2.1.260), so select `claude-fable-5-2` explicitly there. This foundation still pins no agent to Fable: that is a cost decision, not a limitation of the tool.

If you call it from the SDK: forced tool use (`tool_choice` `any`/`tool`) still returns a 400 and adaptive thinking is always on, as on 5.1. Four changes from 5.1 can break code: a request that fails the prefix check (anything edited before a thinking block) returns a 400; only Fable 5.2, Mythos 5.2 and, since 2026-12-21, Opus 5.6 read Fable 5.2's thinking blocks, so a switch to any other model, Opus 5.5 included, loses that reasoning; the earlier `computer_20251124` tool returns a 400 outside Bedrock (use `computer_toolset_20260801`); and a Fable 5.2 executor needs a Fable 5.2 or Mythos 5.2 advisor. Claude Code, the Agent SDK and Managed Agents keep the prefix intact for you; hand-built `messages` arrays need the history-editing check.

> ✅ **Availability:** the tier has been generally available since 2026-07-01. Mythos 5.2 is restricted to organizations verified through Anthropic's verification programs. ([Fable 5.2 announcement](https://www.anthropic.com/claude-fable-and-mythos-5-2), [what's new](https://platform.claude.com/docs/en/models/fable-5-2/whats-new-fable-5-2))

Behaviourally: thinking is always on (the raw chain of thought is never returned) and individual turns on hard tasks can run several minutes — plan for streaming and async check-ins. Anthropic lists differences from 5.1 that show without any code change: a prompt line asking for less thinking no longer stops it at `medium` and above (lower the effort instead); at `low` and `medium` it more often ends a long task early with a list of what remains; it delegates readily to sub-agents when the harness invites it, and sub-agents can make up a large part of a session's cost; and it can run long chains of tool calls with little user-facing text. ([prompting Fable 5.2](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-fable-5-2)) For the API-level caveats when building with the SDK (no `thinking:{type:"disabled"}`, no assistant prefill, refusal classifiers, 30-day data retention), see the `dev-ai-integration` skill.

## Opus 4.8 (superseded by Opus 5, then Opus 5.5 and 5.6)

Frontier model from 2026-05-28 to 2026-07-24; still available behind Opus 5.6 (`$5/$25`). Introduced **`high` effort by default**, Adaptive Thinking (replaces `budget_tokens`), the effort ladder (`low`–`max`, `xhigh` slotted in below `max` in v2.1.111), 1M context by default and 128k output. Anthropic reported it roughly **4× less likely than Opus 4.7 to let a flaw in code it has written pass unremarked** — the property that made Opus-class models the recommendation for the TDD and Audit phases, which Opus 5 and Opus 5.5 inherit.

**Auto mode (native, July 2026)** — a Claude Code permission mode where a model classifier approves/denies each tool call in place of the human (positioned as the safe alternative to `--dangerously-skip-permissions`; since CLI 2.1.283–2.1.284 (2026-09-25/28), an interactive terminal or VS Code session with nothing else choosing its mode **starts in auto mode** on every plan and provider, except in an organization with the HIPAA configuration, which starts in Manual (2.1.285+). A project's `permissions.defaultMode` overrides it for terminal sessions only, the VS Code extension does not read project settings for its starting mode, and the foundation's `settings.json` sets none; [permission modes](https://code.claude.com/docs/en/permission-modes)). **It composes with — and does not replace — this foundation's hooks**: the classifier is probabilistic and decides *approval*, while the foundation's PreToolUse guards (command-validator, destructive-ops, config-protection, bash-write-guard…) are deterministic *class blockers* that keep running under any permission mode, auto included. Running both is defense in depth: keep the hooks even with auto mode on.

## Sonnet 5.6 (default Sonnet, since 2026-12-21)

`claude-sonnet-5-6` is the default of the `sonnet` tier alias since CC 2.1.354 (2026-12-21) on most plans and providers (on cloud providers, the resolution depends on provider and region: see the [CHANGELOG 2.1.354](https://github.com/anthropics/claude-code/blob/main/CHANGELOG.md)). Same `$2/$10` per MTok and `$0.10` cache reads as Sonnet 5.5, 1M context, 128K output, adaptive thinking always on, `medium` effort by default. **Breaking:** Sonnet 5.6 errors if `CLAUDE_CODE_EXTRA_BODY` sets thinking to `disabled` or `between_tools`; drop that setting (only `between_tools` can instead pin `claude-sonnet-5-5`, which accepts it). ([Sonnet 5.6](https://platform.claude.com/docs/en/models/sonnet-5-6/overview))

## Sonnet 5.5 (default Sonnet from 2026-09-28 to 2026-12-21)

`claude-sonnet-5-5` replaced Sonnet 5 as the default Sonnet on the Anthropic API on 2026-09-28 (CC 2.1.284; on Bedrock, Google Cloud and Foundry `sonnet` then resolved to Sonnet 4.5, on Claude Platform on AWS to Sonnet 4.6): same **`$2/$10` per MTok**, cache reads halved to **`$0.10`**, 1M context, 128K output. It is **no longer Claude Code's default model**: since CC 2.1.280 that is Opus on every subscription plan. (Sonnet 5, released 2026-06-30, stays available at the same price, with cache reads at `$0.20`.)

Agent `model: sonnet` frontmatter follows the `sonnet` tier alias with **no change needed** on the Anthropic API and subscriptions; on cloud providers it needs Sonnet 5.6 quota or a deployment (Foundry), else set `ANTHROPIC_DEFAULT_SONNET_MODEL`. This foundation recommends **Opus 5.6 for complex/critical work** (TDD, Audit, architecture) — see [best-practices.md](/docs/reference/best-practices) — and uses Sonnet 5.6 where its price/perf wins: audits, analyses, and high-volume agentic passes.

## Checkpoint / Rewind

Claude Code automatically saves the state of the code before each modification (checkpoint). To return to a previous state:

| Method | Action |
|---------|--------|
| `Esc` × 2 | Cancel the last modification and return to the checkpoint |
| `/rewind` | Choose a specific checkpoint in the history |
| `/undo` | Alias of `/rewind` (CLI 2.1.108+) |

Recommended in the TDD Refactor phase: if the refactoring breaks the tests, `/rewind` (or `/undo`) is faster than a manual git revert.

## Session Recap (CLI 2.1.108+)

`/recap` generates a structured summary of the session: decisions made, files modified, work state. Configurable in `/config`.

| Situation | Action |
|-----------|--------|
| Return after a break | `/recap` to recover the context |
| After `/compact` | `/recap` to verify what has been kept |
| Resumed session | Automatic recap on resume (if enabled in `/config`) |

## Fast Mode (Research Preview)

Same model at up to ~2.5× faster output, at a premium: `$8/$40` per MTok on Opus 5.5 (the fast mode default on the Claude API since CC 2.1.280, kept there after the 5.6 release; on Google Cloud, `/fast` switches to Opus 5.6 since CC 2.1.354), `$10/$50` on Opus 5, and `$16/$80` on Fable 5.2 (since 2026-11-09). Fast mode on Opus 4.8 was removed on 2026-11-30 (deprecated in CC 2.1.316): a fast-mode request on it now returns an error and does not fall back. Toggle with `/fast`. Fast mode is still a research preview in Claude Code; on the Claude API, Opus 5.5 fast mode no longer needs the beta header. Anthropic API and subscriptions (usage credits), plus Vertex since CC 2.1.322 (global, us and eu regions, falling back to standard speed if Vertex refuses it); not Bedrock. ([fast mode](https://code.claude.com/docs/en/fast-mode), [pricing](https://platform.claude.com/docs/en/about-claude/pricing))

| Use case | Recommendation |
|-------------|----------------|
| Exploration, commits, simple tasks | Fast mode suitable |
| Architecture, audit, complex debug | Standard mode recommended |

## Context Compaction

Compaction automatically summarizes the context when the window approaches its limit. Manual trigger with `/compact`.

| Command | Effect | When to use |
|----------|-------|----------------|
| `/compact` | Summarizes the context, keeps the essentials | Between long workflow phases |
| `/clear` | Erases the entire context | Total topic change |
| _(auto)_ | Automatic compaction if necessary | Long sessions without action required |

Associated hooks: `PreCompact` (before compaction, matcher `manual` or `auto`) and `PostCompact` (after). See `docs/reference/hooks-reference.md`.

## Claude Code Action (GitHub)

Official Anthropic action to integrate Claude into GitHub workflows. Reviews PRs, responds to @claude mentions, implements changes.

| Scenario | Trigger | Template |
|----------|------------|----------|
| Automatic PR reviews | `pull_request: opened, synchronize` | `.claude/templates/github-actions/claude-review.yml` |
| Security review (critical files) | `pull_request: paths: src/auth/**, src/api/**` | `.claude/templates/github-actions/claude-security-review.yml` |
| @claude mention | `issue_comment: @claude` | Included in `claude-review.yml` |

Prerequisites: an **Anthropic API key** (pay-per-use) or a cloud provider (Bedrock, Vertex, Foundry). The Max plan (interactive OAuth) does not work in CI/CD.

Quick setup: `/install-github-app` in Claude Code, or add `ANTHROPIC_API_KEY` in the GitHub secrets then copy the template into `.github/workflows/`.

Source: [anthropics/claude-code-action](https://github.com/anthropics/claude-code-action)

## Agent Teams (Experimental)

Parallel coordination of agent teams. Activation: `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1` in `.claude/settings.json`.

Modes: `auto` (default), `in-process`, `tmux`. Command: `/work:work-team "description"`.

See `.claude/skills/agent-teams/SKILL.md` for the full documentation.

### Subagent reliability (CLI 2.1.113+)

A subagent stuck for more than 10 minutes without progress fails with an explicit error message instead of remaining in a silent hang. Isolated worktrees grant Read/Edit on the files of their own worktree. Permission dialog crashes during tool requests by a teammate are fixed (CLI 2.1.114+).

### Cross-session messaging hardening (CLI 2.1.166+)

Messages relayed via `SendMessage` from other Claude sessions no longer carry user authority: a teammate or remote session cannot approve permissions or trigger privileged actions on the user's behalf. Treat inter-agent messages as data, not as user instructions.

## Dynamic Workflows

Introduced with Opus 4.8 (and inherited by Opus 5): a native **Workflow** capability that orchestrates work across **tens to hundreds of agents in the background** for large, complex tasks. Unlike the two mechanisms above, control flow is **deterministic and scripted** (loops, conditionals, fan-out, fan-in) rather than model-driven — you describe the structure (pipeline, parallel fan-out, adversarial verification) and the harness drives the agents.

The opt-in keyword is **`ultracode`** (highlighted in the prompt input). Since CC 2.1.160 the word *"workflow"* no longer triggers a run — asking in your own words still does, but `ultracode` is the reliable switch, and it can also be left on for a whole session via `/config`. Once triggered, Claude generates a script orchestrating the fleet. Typical shapes:

| Shape | When to use |
|-------|-------------|
| **Pipeline** | Each item flows through N stages independently (migrate → verify per file) — no barrier between stages |
| **Parallel fan-out** | Independent tasks that must all complete before the next step (multi-dimension review) |
| **Adversarial verify** | Spawn N skeptics per finding; keep only what survives a majority refute — kills plausible-but-wrong results |
| **Loop-until-dry** | Unknown-size discovery (bugs, edge cases): keep spawning finders until K rounds find nothing new |

### When to use which mechanism

| Mechanism | Coordination | Best for |
|-----------|-------------|----------|
| Native sub-agents | Claude can delegate on its own or when asked; results return to the session | A handful of independent sub-tasks within one session |
| Agent Teams (experimental) | Inter-agent messaging, live | Long-running collaborative work with a lead + teammates |
| **Dynamic Workflows** | Deterministic script, background | Scale (dozens–hundreds of agents): audits, migrations, exhaustive review |

> Explicit opt-in: dynamic workflows can spawn many agents and consume a large token budget — they run only when you request that scale, not by inference.

## MCP Configuration

`.mcp.json` ships **empty** (`{"mcpServers": {}}`) — no server is active by default. There is **no per-server `enabled` flag**: a server is active iff its block is present in `.mcp.json`. The curated catalogue ships alongside as `.mcp.json.example`. Servers you can copy from it:

| Server | Usage |
|--------|-------|
| `filesystem` | Advanced file access |
| `memory` | Persistent memory |
| `github` | GitHub integration |
| `postgres` | PostgreSQL connection |
| `puppeteer` | Browser automation |
| `slack` | Team communication |
| `sentry` | Error monitoring |
| `linear` | Project management |

To enable a server, copy its block from `.mcp.json.example` into `.mcp.json` (there is no `enabled` flag — presence = active). Provide the referenced environment variables in `.env`.

### MCP Channels

MCP servers can push messages into a session via `--channels`. Available through channel plugins (Telegram, Discord, iMessage) that install as MCP servers.

| Channel | Plugin | Usage |
|---------|--------|-------|
| Telegram | `telegram-channel` | Messages and commands from Telegram |
| Discord | `discord-channel` | Messages from a Discord server |
| iMessage | `imessage-channel` | Messages from iMessage (macOS) |
| Slack | `slack` (native MCP) | Slack notifications and messages |

Activation: `claude --channels` at startup. Channels have access to the filesystem, MCP and git of the local session.

Permission relay: channels declaring the `permission` capability can relay approval requests to your phone.

### MCP Elicitation (CLI 2.1.76+)

MCP servers can request structured input from the user during a task via interactive dialogs. Associated hooks: `Elicitation` (request) and `ElicitationResult` (response).

### Managed Agents — private MCP & sandbox (Enterprise)

As of May 2026, **Claude Managed Agents** can run in a **sandbox you control** and connect to your **private MCP servers** — both the execution environment and the services it reaches stay within your enterprise boundaries. Paired with **Compliance API** integrations (security/compliance tooling), this lets IT and security teams govern Claude across the platform. Enterprise-only; out of scope for the local foundation, listed here as a pointer. See the [Anthropic news feed](https://www.anthropic.com/news).

### MCP OAuth RFC 9728 (CLI 2.1.85+)

Automatic discovery of Protected Resource Metadata for OAuth MCP servers. Simplifies OAuth 2.1 authentication by exposing the authorization server URL via a standard endpoint. Servers can provide a `headersHelper` and use the `CLAUDE_CODE_MCP_SERVER_NAME` and `CLAUDE_CODE_MCP_SERVER_URL` environment variables.

### MCP Step-up Authorization (CLI 2.1.84+)

RFC support for step-up authorization: MCP servers can return a `403 insufficient_scope` to trigger a refresh token with an extended scope. Useful for sensitive operations that require reauthentication without breaking the session.

### MCP Result Size Override (CLI 2.1.84+)

MCP tools can declare `_meta["anthropic/maxResultSizeChars"]` (up to 500K) to override the result persistence limit. Useful for tools that return large payloads (exports, reports, diffs).

## Async Hooks (CLI 2.1.70+)

`"async": true` property to run a hook in the background without blocking the session. Recommended for logging and notification hooks. Security hooks (gitleaks, pre-commit tests) must remain synchronous.

| Hook | Mode | Reason |
|------|------|--------|
| SessionStart, PreToolUse, PostToolUse, Setup | **sync** | Critical actions (security, formatting) |
| SessionEnd, PreCompact, PostCompact, SubagentStop, Notification | **async** | Logging, no impact on the workflow |
| TeammateIdle, TaskCompleted, InstructionsLoaded | **async** | Observability, non-blocking |
| Elicitation, ElicitationResult | **async** | MCP logging |

## HTTP Hooks (CLI 2.1.70+)

`"http"` type to send a JSON POST to an external URL (webhook). Generic webhook configuration example:

```json
{
  "type": "http",
  "url": "https://your-webhook-url.example.com/hook",
  "headers": { "Authorization": "Bearer ${WEBHOOK_TOKEN}" },
  "timeout": 5,
  "async": true
}
```

Recommendation: `async: true`, so an unavailable remote service never delays the session (an `async` hook never blocks, even with `onFailure: "block"`, which applies to synchronous `command` and `http` hooks from Claude Code 2.1.295).

## Model-switch hooks (CLI 2.1.251+)

`PreModelSwitch` and `PostModelSwitch` fire around a model change and can block, confirm, or annotate it. Useful where a project wants the tier pinned: a `PreModelSwitch` hook can refuse an unplanned escalation to the above-Opus tier, which is the deterministic counterpart to the `Agent(model:fable*)` permission rule shown above. The foundation ships neither — both stay opt-in, cost-neutral hardening.

`SessionStart` resume hooks also now receive session staleness and the estimated re-cache cost.

## Skill usage and context costs (Plugins → Stats)

Reports which loaded skills go unused and what each costs in context, so a bloated skill set can be
pruned on measurement rather than on intuition. Introduced as `/skill-doctor` in CLI 2.1.260; **the
report now lives in the `Stats` tab of the Plugins panel** (observed on 2.1.263), and typing
`/skill-doctor` opens it there.

Read the columns before reading the verdict:

| Column | What it measures |
|--------|------------------|
| context | the skill's **one-line listing in the system prompt**, included **every turn**. A dash means the skill is not in the current listing and costs nothing; the full `SKILL.md` loads only when the skill runs |
| 7d tokens | tokens attributed to the skill over the **last 7 days** of sessions on this machine |
| invocations / last used | a **persistent history across sessions**, counted in days since last use — not a snapshot of the session you run it in |

Relevant to any project that installs a large skill set — this foundation ships <!-- count:skills -->52<!-- /count --> — and to the same
question for any always-loaded file: the cost is context, so measure what actually fires before
setting a size budget by argument.

One trap, and it is the whole reason this section names the columns. **The counters are
machine-wide, not scoped to the repository you run them from.** The instinct is the opposite: a
repository that authors skills rarely invokes them, so its own reading looks like it must understate
the catalogue. It does not, because the reading was never about that repository — a skill you have
only ever used in another project still shows its count here. Check it rather than trust the shape of
the argument: pick a skill you know you have never run in the repository you are sitting in, and see
whether the tab counts it anyway.

What follows is that a "never invoked" row is fleet evidence, not local evidence, and that the number
describes **your** use of the catalogue rather than the catalogue's worth to anyone else. Both
matter before removing anything.

## Claude Code Security (Enterprise/Team)

Vulnerability scanning tool that reasons about code beyond traditional static analysis — data flows, interactions between components, and architectural patterns.

**Claude Security** entered **public beta on 2026-05-22** for Claude Enterprise customers: it scans code repositories for vulnerabilities and generates proposed fixes. It is the productized form of **Project Glasswing**, whose first quantified results (also 2026-05-22) reported 10,000+ high/critical-severity vulnerabilities found across widely used internet software via ~50 partner organizations.

Prerequisites: Enterprise or Team plan. Complement to `/qa:qa-security` (local, OWASP-based) for an in-depth audit. See [Anthropic announcement](https://www.anthropic.com/news/claude-code-security).

## CLAUDE.md @imports

`@path/to/file` syntax to import files. Relative and absolute paths supported, recursive imports (max 5 levels). View loaded imports with `/memory`.

## Plugins

Ecosystem of community extensions for Claude Code. A plugin can contain skills, agents, hooks and MCP servers.

| Action | Command |
|--------|----------|
| Load a local plugin (directory or `.zip`) | `claude --plugin-dir ./my-plugin` |
| Load a remote plugin | `claude --plugin-url https://example.com/my-plugin.zip` |
| Namespaced skills | `/my-plugin:skill-name` |
| Plugin executables | Files in `bin/` invocable as Bash commands |

Plugins can be distributed via an Anthropic-managed directory. Setting `disableSkillShellExecution` to disable shell execution in unverified plugins.

### Evaluating a plugin before adoption (CLI 2.1.128+)

Both `--plugin-dir <path>` (local directory or `.zip`) and `--plugin-url <url>` (remote `.zip`) are session-scoped: the plugin is loaded for the current `claude` invocation only and disappears at session end. They are repeatable, so multiple plugins can be combined for a single trial. This is the foundation's recommended way to validate a plugin against your workflow before requesting it for permanent inclusion in a preset's `marketplacePlugins` list — consistent with the validation-first policy described in [`docs/recipes/recommended-vendor-skills.md`](https://github.com/christopherlouet/claude-base/blob/main/docs/recipes/recommended-vendor-skills.md).

Recipe — try a plugin without committing to it:

1. **Get the plugin**. Either clone the repo (`git clone <repo>`) or download the release `.zip` to a temp dir.
2. **Validate the manifest**. Run `claude plugin validate <unzipped-path>`. The validator reads `<path>/.claude-plugin/plugin.json`; pass an unzipped directory, not a `.zip` (the validator reads the path argument as a JSON file). Confirm at minimum `name`, `version`, `description` are present; `author` is recommended.
3. **Load it transiently**. Either `claude --plugin-dir ./plugin/` or `claude --plugin-dir ./plugin.zip` or `claude --plugin-url <url>`. The plugin is active for this session only.
4. **Use the plugin in your real workflow**. Invoke its skills (`/<plugin-name>:<skill>`), trigger its hooks, exercise the surface you care about. Take notes.
5. **Cleanup is automatic**. Exit the session — no installed state remains. Repeat with `--plugin-dir`/`--plugin-url` if you want to compare with another plugin or against the un-augmented baseline.

If after this trial the plugin is worth adopting, raise an issue or pull request against the relevant preset under [`.claude/presets/`](https://github.com/christopherlouet/claude-base/tree/main/.claude/presets) with the validation evidence (the marketplace-audit methodology under [`specs/marketplace-audit/`](https://github.com/christopherlouet/claude-base/tree/main/specs/marketplace-audit) describes the bar).

## Cloud Scheduled Tasks (formerly Routines)

A cloud scheduled task is a saved prompt, one or more repositories and a set of connectors, run on Anthropic's cloud infrastructure on a schedule, through an API call, or on a GitHub event. It runs with your laptop off. Claude Code renamed routines to cloud scheduled tasks in CLI 2.1.332; `/routines` still works as an alias of `/schedule`. Research preview, on Pro, Max, Ultra, Team and Enterprise plans.

| Task | What it does | Foundation equivalent |
|---------|-------------|------------------|
| PR reviews | Review every new PR | `/qa:qa-review` |
| Periodic audit | Weekly security/quality audit | `/qa:qa-audit` |
| Standup | Daily activity summary | `/ops:ops-standup` |
| Dependency check | Audit dependencies every Monday | `/ops:ops-deps` |

Create and manage them with `/schedule` (`/schedule list`, `update`, `run`) or at [claude.ai/code/routines](https://claude.ai/code/routines). `/tasks` does not configure them: it lists the current session's background work.

Which scheduler to use ([official comparison](https://code.claude.com/docs/en/scheduled-tasks#compare-scheduling-options)):

| | Cloud task | Desktop task | `/loop` |
|---|---|---|---|
| Machine on | not needed | needed | needed |
| Open session | not needed | not needed | needed |
| Files | a fresh clone | your local files | your local files |
| Minimum interval | 1 hour | 1 minute (1 hour in the forms) | 1 minute |

A cloud session works on a fresh clone and does not see your personal `~/.claude/`. **The foundation's guards may not run there.** The hooks and the `deny`/`ask` rules of the repository's `.claude/settings.json` load only when the session started with one repository and none was added since. They never load in a thread of a claude.ai project or in a Claude Tag session. The repository's `allow` rules are not applied on Anthropic-hosted environments ([what carries over](https://code.claude.com/docs/en/cloud-environments#what-carries-over-from-your-setup)).

## Computer Use

Direct integration in Claude Code (Pro/Max). Allows opening files, launching dev tools, clicking and navigating in the interface without additional setup.

Useful for: visual tests, UI interactions, workflows requiring a browser or emulator.

## Self-hosted environments (public beta, CLI 2.1.224+)

The cloud features above run on Anthropic's infrastructure. `claude self-hosted-runner` turns your own machines or containers into that compute layer instead: sessions started from web, mobile, desktop or a cloud scheduled task execute **inside your network**, next to internal services, toolchains and security controls.

| Mode | Behaviour |
|------|-----------|
| Fixed | A set number of runners stays up; sessions are distributed across them |
| On-demand | A runner spins up when work is queued and shuts down when finished |

Public beta since 2026-08-06, on Claude Team and Enterprise plans. Relevant to this foundation when a project cannot send its repo to hosted compute: it is the same CLI on different hardware. The repository's hooks and rules are not guaranteed there either: with several repositories at most one `.claude/settings.json` takes effect, and none does in a claude.ai project thread. Put the guards you rely on in `~/.claude/` on the runner host, which every session starts from ([details](https://code.claude.com/docs/en/self-hosted-environments-configuration)).

## Code review: /code-review

The native `/code-review` finds correctness bugs in a change. In a terminal it runs as a background sub-agent, so it does not fill the conversation. `/review` is an alias.

| To review | Type |
|----------|-------------|
| The current branch and uncommitted changes | `/code-review` |
| A pull request | `/code-review 1234` |
| A path, or a range | `/code-review src/auth`, `/code-review main...my-feature` |
| A branch and those it is stacked on (CLI 2.1.352+) | `/code-review --stack` |

- **Scope**: since CLI 2.1.328, on most models, it reports only bugs and `CLAUDE.md` violations. Reuse, simplification and efficiency cleanups moved to `/simplify`.
- **Hidden findings**: below `max` effort, on Fable and Opus 5.5 or later, nits and bugs that predate the change are left out, unless they concern security or break a `REVIEW.md` rule. `--include-nits` and `--include-pre-existing` show them (CLI 2.1.339+), so a clean result does not mean there were none.
- **Effort**: `low` reports the surest findings, `medium` to `max` widen the search. With no level typed, the review reuses the last one you typed, even in an earlier session.
- **`--fix`** applies the findings to the working tree. A background review edits outside the session's checkpoints, so `/rewind` does not undo all of it: commit first, and revert with git. `--comment` posts the findings on the pull request.
- **`REVIEW.md`** at the repository root holds rules for reviews only (CLI 2.1.333+; subdirectories since 2.1.334). It is read from the **default branch**, as of the last fetch, so a change to it has no effect until it is merged. Keep rules that apply to all work in `CLAUDE.md`, which reviews follow too.

The foundation's `/qa:qa-loop` adds the audit score and the fix loop on top. See [the official page](https://code.claude.com/docs/en/code-review-local).

### Cloud review: /code-review ultra

`/code-review ultra` runs a deeper multi-agent review in the cloud. With no argument it bundles the current local branch and needs no GitHub remote; `/code-review ultra <PR#>` targets a GitHub PR. `/ultrareview` is a deprecated alias.

**It is billed separately from the plan**: 3 one-time free runs on Pro, Max and Ultra, none on Team or Enterprise, then usage credits, typically $5 to $25 per review ([pricing](https://code.claude.com/docs/en/ultrareview#pricing-and-free-runs)). Keep it for a large or risky change, and use the local review otherwise.

> **`/ultraplan` was removed in CLI 2.1.222** (2026-08). The cloud-planning half of this pair no longer exists; there is no drop-in replacement. For large features, plan locally with `/work:work-plan` (or the `Plan` agent) — the foundation's Explore → Specify → Plan chain never depended on the cloud editor.

> **Rate limits**: Anthropic **doubled Claude Code rate limits** (May 2026) for developers, startups and enterprises — fewer throttling interruptions on agentic/parallel workloads.

## TUI Fullscreen (Research Preview, CLI 2.1.89+)

Alternative rendering mode that takes control of the terminal surface like `vim` or `htop`. "Fullscreen" refers to taking over the drawing surface, **not** to maximizing the window.

Activation: `/tui fullscreen` (CLI 2.1.110+) or `CLAUDE_CODE_NO_FLICKER=1` before launch. Deactivation: `/tui default`.

### Three key benefits

| Benefit | Impact |
|----------|--------|
| Flicker-free | No more flickering in VS Code terminal, tmux, iTerm2 on long sessions |
| Constant memory | Only visible messages in the render tree → flat RAM even on conversations of several hours |
| Mouse support | Click-to-expand tool results, click URLs/file paths, click-and-drag selection with auto-copy |

Visual signal: in fullscreen, the prompt input stays **fixed at the bottom** instead of scrolling up with the output.

### Associated commands

| Mode | Command | Description |
|------|----------|-------------|
| Fullscreen | `/tui fullscreen` | Activates the mode (persists via the `tui` setting) |
| Default | `/tui default` | Deactivates the mode |
| Status | `/tui` | Displays the active renderer |
| Focus | `/focus` | Condensed view: prompt + 1 line per tool + final response (separable from `/tui`) |
| Transcript | `Ctrl+O` | Toggle transcript mode with `less`-style navigation |

### Navigation in fullscreen

| Shortcut | Action |
|-----------|--------|
| `PgUp` / `PgDn` | Half-screen scroll (or `Fn+↑`/`Fn+↓` on Mac) |
| `Ctrl+Home` / `Ctrl+End` | Start / end of conversation |
| `Ctrl+O` then `/` | Search in the transcript |
| `Ctrl+O` then `[` | Dump the conversation into the terminal's native scrollback |
| `Ctrl+O` then `v` | Open the transcript in `$EDITOR` |

### Environment variables

| Variable | Usage |
|----------|-------|
| `CLAUDE_CODE_NO_FLICKER=1` | Activates fullscreen at startup (equivalent to the `tui` setting) |
| `CLAUDE_CODE_DISABLE_MOUSE=1` | Keeps flicker-free + flat memory, but disables mouse capture (useful in SSH/tmux) |
| `CLAUDE_CODE_SCROLL_SPEED` | Scroll wheel speed multiplier (1-20, terminal-dependent default) |

### tmux compatibility

- Requires `set -g mouse on` in `~/.tmux.conf` for the scroll wheel
- **Incompatible with `tmux -CC`** (iTerm2 integration mode)

## Push Notifications (CLI 2.1.110+)

Claude can send push notifications to mobile when Remote Control is enabled. Useful for long background tasks.

Activation: enable Remote Control + "Push when Claude decides" in `/config`. Claude notifies at task end or when a human decision is necessary.

## `/loop` Command

Run a prompt or command at regular intervals:

```bash
/loop 5m "run tests and report failures"   # every 5 minutes
/loop "check CI status"                     # auto-paced by Claude (CLI 2.1.101+)
```

Alias: `/proactive` (CLI 2.1.105+). A bare `/loop` runs a built-in maintenance prompt, or your own `.claude/loop.md` if there is one.

| | Fixed interval (`/loop 5m …`) | Self-paced (`/loop …`) |
|---|---|---|
| Stops when | you ask Claude to cancel it; `Esc` does **not** stop it | you press `Esc` on an empty prompt, or a turn ends without planning the next one (CLI 2.1.319+) |
| Longest life | 30 days (7 before CLI 2.1.330) | 30 days |

Both need the session to stay open. For work that must outlive it, use a [cloud scheduled task](#cloud-scheduled-tasks-formerly-routines).

Since CLI 2.1.325, a loop or a scheduled task asks before it runs a skill that declares `allowed-tools` or hooks. To run it unattended, add `Skill(name)` to `permissions.allow`.

## `/status`: what Claude Code is ignoring

`/status` shows the version, model and account. It also names configuration that is silently not applied, which makes it the first place to look when a hook, skill or agent does nothing:

- agent, skill, command and output style files that failed to load, permission settings that are ignored, and hook matchers that never match (CLI 2.1.327+);
- project skills, commands and agents not loaded because their frontmatter is over 64 KB (CLI 2.1.340+);
- a `MEMORY.md` over its load limit, 200 lines or 25 KB (CLI 2.1.354+).

`claude-base doctor` covers the other side: known faults in the foundation's hook setup, and security guards that differ from the current version. It does not compare every file; `claude-base update` refreshes them.

## Monitor Tool (CLI 2.1.98+)

Native tool that spawns a watcher in the background and streams its events into the conversation: each event arrives as a new transcript message that Claude reacts to immediately. Replaces `Bash sleep` loops that block an entire turn.

| Use case | Example prompt |
|-------------|-------------------|
| Application log tail | `Tail server.log and notify me as soon as a 5xx appears` |
| Babysit CI on a PR | `Watch the CI of this PR and auto-fix the lints` |
| Watch a dev server | `Watch npm run dev and restart on crash` |
| Track a training run | `Monitor the training log and alert on loss spike` |

Recommended pairing with `/loop` (auto-pace): Claude chooses Monitor over polling when the source emits events directly.

Foundation integration: Monitor is useful in `/qa:qa-loop`, `/ops:ops-ci-fix`, and long-running `/loop` workflows where a bash sleep loop would be the alternative.

## `/autofix-pr` (CLI 2.1.92+)

Enables **PR auto-fix on Claude Code Web** from the terminal for the PR of the current branch. After push, Claude monitors the CI and review comments and pushes fixes until green without requiring an active local session.

```bash
git push -u origin feature/auth
/autofix-pr
```

| When to use | Description |
|----------------|-------------|
| Long CI cycle | Lints, tests, type-check looping on small fixes |
| PR with many review nits | Renames, formats, docstrings requested in review |
| Asynchronous work | You want to leave the terminal and let Claude finish |

Complement to `/work:work-pr`: `/work:work-pr` creates the PR, `/autofix-pr` makes it converge autonomously. Requires Claude Code on the web (Pro/Max/Team/Enterprise).

## `/powerup` Command

Interactive lessons and animated demos to discover Claude Code's features. Useful for onboarding new users.

## `/fewer-permission-prompts`

Scans session transcripts and proposes optimized permission allowlists. Reduces the number of permission prompts without compromising security.

Useful for: onboarding (generating initial permissions), sessions with too many prompts, team configuration optimization.

Since CLI 2.1.166, deny rules accept glob patterns in the tool-name position (e.g., `"*"` denies all tools, `mcp__github__*` denies every GitHub MCP tool) — useful to deny whole tool families instead of listing each tool.

## Advanced Prompt Caching (CLI 2.1.108+)

| Variable | TTL | Description |
|----------|-----|-------------|
| `ENABLE_PROMPT_CACHING_1H` | 1 hour | Extended prompt cache for long sessions (API key, Bedrock, Vertex, Foundry) |
| `FORCE_PROMPT_CACHING_5M` | 5 minutes | Forces 5 min TTL (useful if telemetry is disabled) |

Enable in `.claude/settings.local.json` (not committed):

```json
{
  "env": {
    "ENABLE_PROMPT_CACHING_1H": "1"
  }
}
```

## Advanced Environment Variables

| Variable | Description |
|----------|-------------|
| `CLAUDE_CODE_NO_FLICKER=1` | Alt-screen rendering without flicker (virtualized scrollback) |
| `CLAUDE_CODE_SUBPROCESS_ENV_SCRUB=1` | Strips credentials from subprocess env variables |
| `MCP_CONNECTION_NONBLOCKING=true` | Skip waiting for MCP connection in `-p` mode (headless/CI) |
| `ENABLE_PROMPT_CACHING_1H=1` | 1-hour prompt cache (significant savings) |
| `FORCE_PROMPT_CACHING_5M=1` | Force 5-minute prompt cache |
| `CLAUDE_CODE_USE_POWERSHELL_TOOL` | Opt-in/out of the PowerShell tool on Windows (CLI 2.1.111+) |
| `CLAUDE_CODE_ENABLE_AWAY_SUMMARY=1` | Forces the session recap even if telemetry is disabled (CLI 2.1.108+) |
| `CLAUDE_CODE_PERFORCE_MODE=1` | Edit/Write fail on read-only files with `p4 edit` hint (CLI 2.1.98+) |
| `CLAUDE_STREAM_IDLE_TIMEOUT_MS` | Configures the streaming inactivity watchdog (CLI 2.1.84+) |
| `OTEL_LOG_RAW_API_BODIES=1` | Emits full API request/response bodies via OpenTelemetry (CLI 2.1.113+) |
| `MAX_THINKING_TOKENS=0` | Disables thinking, including on models that think by default — same effect as `--thinking disabled` or the per-model toggle (CLI 2.1.166+) |
| `CLAUDE_CODE_SUBAGENT_MODEL` | Sets the **default** sub-agent model. Since CLI 2.1.248 it no longer overrides everything: an agent definition's `model:` and an explicit per-spawn model win over it — which is why this foundation's 44 pinned agents keep their tier when it is set |
| `CLAUDE_CODE_SUBAGENT_MODEL_FORCE=1` | Applies `CLAUDE_CODE_SUBAGENT_MODEL` (or the main model) to **every** sub-agent, ignoring per-spawn and agent-definition overrides (CLI 2.1.248+). The escape hatch for a whole-fleet cost experiment |

## Advanced Settings

| Setting | Description |
|---------|-------------|
| `fallbackModel` | Up to three fallback models tried in order when the primary is overloaded or unavailable; unexpected API errors retry on the fallback automatically (CLI 2.1.166+) |
| `disableSkillShellExecution` | Disables inline shell execution in skills, commands and plugins |
| `managed-settings.d/` | Drop-in directory for policy fragments (Team/Enterprise) |
| `sandbox.network.deniedDomains` | Blocks specific domains even under a wildcard `allowedDomains` (CLI 2.1.113+) |
| `sandbox.failIfUnavailable` | Exit with error if sandbox enabled but unavailable (CLI 2.1.83+) |
| `modelOverrides` | Maps picker entries to custom model IDs (Bedrock Application Inference Profile ARNs, etc.) (CLI 2.1.84+) |
| `worktree.sparsePaths` | Sparse-checkout for large monorepos with `claude --worktree` (CLI 2.1.76+) |
| `autoScrollEnabled` | Disables auto-scroll in fullscreen mode (CLI 2.1.110+) |
| `showThinkingSummaries` | Generates extended thinking summaries (default now `false` — CLI 2.1.108+) |
| `disableDeepLinkRegistration` | Prevents registration of the `claude-cli://` protocol handler (CLI 2.1.83+) |
| `feedbackSurveyRate` | Admin sample rate of the session quality survey (CLI 2.1.76+) |
| `forceRemoteSettingsRefresh` | Blocks startup until remote managed settings are refreshed (policy) |
| Theme `"Auto (match terminal)"` | Automatically follows the terminal's dark/light mode (CLI 2.1.111+) |
| `attribution.sessionUrl` | Set `false` to omit the claude.ai session link from commits and PRs (web / Remote Control sessions) — the native toggle for the "no AI attribution in commits/PRs" convention (CLI 2.1.183, June 2026) |
| `sandbox.credentials` | Blocks sandboxed commands from reading credential files and secret env vars — defense-in-depth for the secrets-management posture (CLI 2.1.187, June 2026). Saved SSH, cloud and similar logins are blocked by default since 2.1.341, npm, GitHub CLI, Docker and Kubernetes ones are not; `sandbox.credentials.preset: "none"` lifts that |
| `sandbox.filesystem.ask` | Paths that sandboxed commands can't open until you allow them on a prompt (CLI 2.1.354+) |
| `permissions.blockWritesOutsideWorkingDirectories` | Write, Edit and NotebookEdit refuse paths outside the working directories, in every permission mode (CLI 2.1.314+). Bash redirections still write there, and the worktree tools go away: see `docs/GUARDRAILS.md` |
| `permissions.denyInsteadOfPrompting` | A call that would wait on a permission prompt is denied and the turn continues — for unattended sessions. User or managed settings, or `--settings`; ignored in project settings (CLI 2.1.319+) |
| `respondToBashCommands` | Set `false` so `! <cmd>` shell-mode output is not auto-explained by the model (saves a prompt per `!` call) (CLI 2.1.186, June 2026) |

### Permission parameter matching — `Tool(param:value)` (CLI 2.1.178, June 2026)

`permissions.deny` / `permissions.ask` rules can now match a tool's **input parameters**, not just its name, with a `*` wildcard. This gives the foundation's security posture a finer lever than an all-or-nothing tool block:

```json
// .claude/settings.json
{
  "permissions": {
    "ask": [
      "Agent(model:opus)",        // confirm before spawning a costly Opus sub-agent
      "Agent(isolation:remote)"   // confirm before a remote/cloud agent run
    ],
    "deny": [
      "Agent(model:fable*)"        // block the costlier above-Opus Fable tier outright
    ]
  }
}
```

Use it to cap sub-agent cost (gate `model:opus`/`model:fable*`), to require confirmation before `isolation:worktree`/`remote` agents, or to scope any tool by a sensitive parameter. The foundation ships one of them, `ask: Agent(model:fable)`; the others are opt-in hardening a project can add. Since CLI 2.1.352, deny and ask rules also match one parameter of an MCP tool, such as `mcp__github__create_pull_request(repo:acme*)`.

## LSP (Language Server Protocol)

Semantic code navigation via `.lsp.json`. Activation: `export ENABLE_LSP_TOOL=1`.

12 supported languages (TypeScript, Python, Go, Rust, Java, C/C++, C#, PHP, Kotlin, Ruby, HTML, CSS).

LSP for: symbol definitions, references, diagnostics. Grep for: textual searches.
See `.claude/rules/lsp.md` for detailed rules.

## Marketplace Curation Engine

A deterministic, **billing-safe** system that keeps the recommended vendor-skill list
current — observe-and-propose only, never auto-install. Two scheduled jobs:

- **Nightly rot-watch** (`scripts/curation-watch.sh`) — **LLM-free → $0 tokens**. Re-verifies
  every recommended/pointed skill (archived / abandoned / sustained popularity-collapse /
  license-change / **content-drift vs the pinned ref**) and emits ONE digest. Opt-in,
  fail-safe GitHub emission: `--emit-issue` (propose-only) and `--emit-pr --draft` (low-risk
  re-pin, gated by a pin-time safety screen).
- **Monthly discovery** (`scripts/curation-discover.sh`) — model-using under a **hard token
  budget + fail-safe** (the 2026-06-15 agentic-billing change). Trust + safety gates run
  first (LLM-free); only survivors reach the advice-neutrality + fit judge. Flags
  *moat-encroachment* as a strategic signal, never an auto-candidate.

Deploy both as cron/systemd timers — the monthly job uses a **dedicated, capped API key**
in its own env, never mixed with the $0 nightly path. See
[`docs/recipes/curation-bot-deploy.md`](https://github.com/christopherlouet/claude-base/blob/main/docs/recipes/curation-bot-deploy.md). Policy:
advice-neutrality + provenance (not publisher-veto); foundation-vs-vendor precedence in
[`.claude/rules/vendor-precedence.md`](https://github.com/christopherlouet/claude-base/blob/main/.claude/rules/vendor-precedence.md).
