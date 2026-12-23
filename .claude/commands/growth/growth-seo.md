# SEO Agent (pointer)

SEO audit and optimization for organic search ranking.

## Context
$ARGUMENTS

## Delegate to the vendor toolkit

`claude-base`'s prior `growth-seo` content is **superseded** by [`AgriciDaniel/claude-seo`](https://github.com/AgriciDaniel/claude-seo) — 28 SKILL.md, business-type auto-detection, 7-category scoring, DataForSEO/Firecrawl/Google integrations. Install + delegate:

```bash
# An older clone at this path: remove it first, or the clone fails
git clone --depth 1 --branch v3.0.0 https://github.com/AgriciDaniel/claude-seo ~/dev/vendor-skills/claude-seo
# User-global into ~/.claude; also pip-installs deps and Chromium. The GIT_CONFIG_* variables make
# install.sh, which clones the tag again, clone the copy just verified (see the recipe)
if [ "$(git -C ~/dev/vendor-skills/claude-seo rev-parse HEAD)" = e878b34556f4938158c740868e9eb93a08ccff88 ]; then
  GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="url.$HOME/dev/vendor-skills/claude-seo.insteadOf" \
    GIT_CONFIG_VALUE_0=https://github.com/AgriciDaniel/claude-seo CLAUDE_SEO_TAG=v3.0.0 ~/dev/vendor-skills/claude-seo/install.sh
else echo "STOP: not the reviewed commit (an older clone at this path, or a tag moved upstream)"; fi
```

Recipe entry: [`docs/recipes/recommended-vendor-skills.md`](../../../docs/recipes/recommended-vendor-skills.md) §"AgriciDaniel — `claude-seo`". Reduction rationale: [`specs/foundation-positioning-review/spec.md`](../../../specs/foundation-positioning-review/spec.md) Wave 1.

For Core Web Vitals work delegate to `/qa:qa-perf`; for accessibility (indirect SEO factor) to `/qa:wcag-audit`; for SEO performance tracking to `/growth:growth-analytics`.

---

NEVER sacrifice user experience for SEO.
