# Review instructions

Rules for code reviews only. Conventions for all work live in `CLAUDE.md` and `.claude/rules/`.

## What Important means here

This repository ships guard hooks, scripts and instructions into other people's projects. Keep
Important for a change that:

- lets a guard pass something it used to block, or makes it block legitimate work;
- loses or overwrites a user's files during `init`, `update` or an uninstall;
- leaks a secret or a personal detail, or runs third-party code nobody reviewed;
- makes a script, a hook or a documented command fail or give a wrong result.

Naming, wording and formatting are nits at most.

## Always check

- **Weakened tests.** Report as Important any existing test the change deletes, skips, or loosens
  (assertion removed, expected value changed to match the new output, broader pattern), unless the
  pull request says why the old expectation was wrong or no longer applies. A test that moved or
  was replaced by a stricter one is fine. In a local review with no pull request, look for the
  reason in the commit messages.
- **Tests that cannot fail.** In bats, a `! command` line that is not the last line of its test
  never fails it.
- **Guards tested both ways.** A changed guard needs one test where it blocks and one where it lets
  a legitimate case through. Some guards let the call through on purpose when `jq` or a policy file
  is missing: that is documented, not a finding. A new way to pass unchecked is one.
- **Stale copies.** When a mechanism, option or path changes, search the docs, skills, commands and
  templates for text that still describes the old one.

## Evidence

Cite `file:line` for each finding, with the input or state that triggers it. If you could not
confirm it, say so.

## Do not report

- Style in generated files: pages of `website/docs/` marked "Auto-generated", `counts.json`,
  `scripts/lib/pristine-hashes.txt`. Do report one edited by hand without its source, and any line
  removed from `pristine-hashes.txt`, which only grows.
- What CI already enforces: ShellCheck findings, documentation counts, pull request title format.
- More than five nits per review: give the count of the others in one line.
