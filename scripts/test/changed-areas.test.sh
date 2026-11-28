#!/usr/bin/env bash
# =============================================================================
# Regression tests for scripts/changed-areas.sh — the classifier behind ci.yml's
# `detect` job.
#
# This flag decides whether ci-gate permits the addon job to report SKIPPED. A
# wrong `false` is therefore a silently untested PR — so every rule is pinned
# here, and the fail-open behaviours (unrecognised paths, empty input) are
# pinned hardest.
#
# Each assertion compares the classifier's ENTIRE stdout, not one flag: the
# detect job appends it verbatim to $GITHUB_OUTPUT.
#
# Run: bash scripts/test/changed-areas.test.sh
# =============================================================================

set -uo pipefail

SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/changed-areas.sh"

pass=0
fail=0

# expect <name> <addon> <<'EOF'
#   one changed path per line
# EOF
expect() {
  local name="$1" out expected
  expected="addon=$2"
  out=$(bash "$SCRIPT" 2>/dev/null)
  if [ "$out" = "$expected" ]; then
    echo "  ok   — ${name}"
    pass=$((pass + 1))
  else
    echo "  FAIL — ${name}"
    echo "         expected: $(echo "$expected" | tr '\n' ' ')"
    echo "         got:      $(echo "$out" | tr '\n' ' ')"
    fail=$((fail + 1))
  fi
}

echo "changed-areas — addon files run the addon job"

expect "a Lua file at the root runs the addon job" true <<'EOF'
Core.lua
EOF

expect "a Lua file in a subfolder runs the addon job" true <<'EOF'
UI/Charts.lua
EOF

expect "the TOC runs the addon job" true <<'EOF'
BGLedger.toc
EOF

expect "XML, locales, libraries and media run the addon job" true <<'EOF'
UI/Window.xml
Locales/enUS.lua
Libs/LibStub/LibStub.lua
Media/icon.tga
EOF

expect "specs run the addon job" true <<'EOF'
spec/stats_spec.lua
EOF

expect "the Lua tool configs run the addon job" true <<'EOF'
.luacheckrc
.stylua.toml
.busted
.pkgmeta
EOF

echo
echo "changed-areas — markdown is inert only OUTSIDE the addon folders"

expect "root AGENTS.md runs nothing" false <<'EOF'
AGENTS.md
EOF

expect "docs / agent skills / README bundle runs nothing" false <<'EOF'
ROADMAP.md
docs/decisions.md
.claude/skills/dev-issue/SKILL.md
.agents/skills/dev-issue/SKILL.md
.opencode/skills/dev-issue/SKILL.md
README.md
EOF

expect "markdown inside an addon folder still runs the addon job" true <<'EOF'
Libs/LibStub/README.md
EOF

echo
echo "changed-areas — automation helpers are the automation job's problem"

expect "gh-automation.sh and its tests trigger no addon job" false <<'EOF'
scripts/gh-automation.sh
scripts/test/pr-status-frozen-rule.test.sh
EOF

expect "a Lua-looking helper under scripts/ triggers no addon job" false <<'EOF'
scripts/tools/helper.lua
EOF

expect "deepseek_review.py triggers no addon job" false <<'EOF'
.github/scripts/deepseek_review.py
EOF

echo
echo "changed-areas — global paths run everything"

expect "ci.yml runs everything (the jobs' own meaning changed)" true <<'EOF'
.github/workflows/ci.yml
EOF

expect "a workflow that is not ci.yml runs nothing" false <<'EOF'
.github/workflows/pr-labeler.yml
EOF

expect ".gitignore and .editorconfig run nothing" false <<'EOF'
.gitignore
.editorconfig
EOF

echo
echo "changed-areas — fail open"

expect "an unrecognised path runs everything" true <<'EOF'
tools/new-top-level-thing.sh
EOF

expect "empty input runs everything" true <<'EOF'
EOF

expect "one unrecognised path among inert ones still runs everything" true <<'EOF'
AGENTS.md
tools/new-top-level-thing.sh
EOF

echo
echo "changed-areas — mixes and renames"

expect "ci.yml as the old side of a rename still runs everything" true <<'EOF'
.github/workflows/ci-renamed.yml
.github/workflows/ci.yml
EOF

expect "an addon file moved into docs still runs the addon job" true <<'EOF'
docs/old-core.lua
Core.lua
EOF

echo
echo "${pass} passed, ${fail} failed"
[ "$fail" -eq 0 ]
