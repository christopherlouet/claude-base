# SEO Agent (pointer)

SEO audit and optimization for organic search ranking.

## Context
$ARGUMENTS

## Delegate to the vendor toolkit

`claude-base`'s prior `growth-seo` content is **superseded** by [`AgriciDaniel/claude-seo`](https://github.com/AgriciDaniel/claude-seo) — 28 SKILL.md, business-type auto-detection, 7-category scoring, DataForSEO/Firecrawl/Google integrations. Install + delegate:

```bash
# An older clone at this path: remove it first, or the clone fails
git clone --depth 1 --branch v3.0.0 https://github.com/AgriciDaniel/claude-seo ~/dev/vendor-skills/claude-seo
# Before running: check install.sh's REPO_TAG is v3.0.0 and CLAUDE_SEO_TAG is unset (see the recipe)
~/dev/vendor-skills/claude-seo/install.sh   # user-global into ~/.claude; also pip-installs deps and Chromium
```

Recipe entry: [`docs/recipes/recommended-vendor-skills.md`](../../../docs/recipes/recommended-vendor-skills.md) §"AgriciDaniel — `claude-seo`". Reduction rationale: [`specs/foundation-positioning-review/spec.md`](../../../specs/foundation-positioning-review/spec.md) Wave 1.

For Core Web Vitals work delegate to `/qa:qa-perf`; for accessibility (indirect SEO factor) to `/qa:wcag-audit`; for SEO performance tracking to `/growth:growth-analytics`.

---

NEVER sacrifice user experience for SEO.
