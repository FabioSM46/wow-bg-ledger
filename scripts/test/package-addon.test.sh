#!/usr/bin/env bash
# =============================================================================
# Tests for scripts/package-addon.sh — the release zip of the addon.
#
# Each case builds a throwaway git repository under a temporary folder, so the
# tests do not depend on what the real addon contains today.
#
# Run: bash scripts/test/package-addon.test.sh
# =============================================================================

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="${ROOT}/scripts/package-addon.sh"

pass=0
fail=0
ok() { echo "  ok   — $1"; pass=$((pass + 1)); }
bad() { echo "  FAIL — $1"; fail=$((fail + 1)); }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# new_repo <dir> <toc-version> — a minimal addon repository with one commit.
new_repo() {
  local dir="$1" version="$2"
  mkdir -p "$dir/scripts" "$dir/spec" "$dir/UI"
  cp "${ROOT}/.gitattributes" "$dir/.gitattributes"
  printf '## Interface: 16001\n## Title: BG Ledger\n## Version: %s\n\nCore.lua\n' "$version" >"$dir/BGLedger.toc"
  printf 'local _ = 1\n' >"$dir/Core.lua"
  printf 'local _ = 2\n' >"$dir/UI/Window.lua"
  printf 'echo dev\n' >"$dir/scripts/dev.sh"
  printf 'describe("x", function() end)\n' >"$dir/spec/x_spec.lua"
  printf 'std = "lua51"\n' >"$dir/.luacheckrc"
  printf '# Agents\n' >"$dir/AGENTS.md"
  printf '# Roadmap\n' >"$dir/ROADMAP.md"
  git -C "$dir" init -q
  git -C "$dir" add -A
  git -C "$dir" -c user.name=test -c user.email=test@example.com commit -q -m init
}

zip_list() {
  python3 - "$1" <<'PY'
import sys, zipfile
for name in sorted(zipfile.ZipFile(sys.argv[1]).namelist()):
    print(name)
PY
}

echo "package-addon — builds the zip"

repo="$WORK/ok"
new_repo "$repo" 1.2.3
if path=$(cd "$repo" && bash "$SCRIPT" v1.2.3 "$WORK/out" 2>/dev/null); then
  ok "a matching tag builds"
else
  bad "a matching tag builds"
  path=""
fi

if [ "$path" = "$WORK/out/BGLedger-1.2.3.zip" ] && [ -f "$path" ]; then
  ok "the zip is named after the addon and the version"
else
  bad "the zip is named after the addon and the version (got '${path}')"
fi

if [ -n "$path" ] && [ -f "$path" ]; then
  listing=$(zip_list "$path")
  expected="BGLedger/
BGLedger/BGLedger.toc
BGLedger/Core.lua
BGLedger/UI/
BGLedger/UI/Window.lua"
  if [ "$listing" = "$expected" ]; then
    ok "only the addon ships, inside one BGLedger/ folder"
  else
    bad "only the addon ships, inside one BGLedger/ folder"
    printf '%s\n' "$listing" | sed 's/^/         /'
  fi
fi

if path=$(cd "$repo" && bash "$SCRIPT" v1.2.3 "$WORK/out2" HEAD 2>/dev/null) && [ -f "$path" ]; then
  ok "an explicit commit is accepted"
else
  bad "an explicit commit is accepted"
fi

echo
echo "package-addon — refuses a mislabelled or malformed release"

if (cd "$repo" && bash "$SCRIPT" v1.2.4 "$WORK/out3" >/dev/null 2>&1); then
  bad "a tag that disagrees with the TOC version is refused"
else
  ok "a tag that disagrees with the TOC version is refused"
fi
if [ -e "$WORK/out3/BGLedger-1.2.4.zip" ]; then
  bad "a refused release writes no zip"
else
  ok "a refused release writes no zip"
fi

for tag in 1.2.3 v1.2 vX.Y.Z "v1.2.3 extra"; do
  if (cd "$repo" && bash "$SCRIPT" "$tag" "$WORK/out4" >/dev/null 2>&1); then
    bad "malformed tag '${tag}' is refused"
  else
    ok "malformed tag '${tag}' is refused"
  fi
done

pre="$WORK/pre"
new_repo "$pre" 1.0.0-beta.1
if (cd "$pre" && bash "$SCRIPT" v1.0.0-beta.1 "$WORK/out5" >/dev/null 2>&1); then
  ok "a pre-release tag that matches the TOC builds"
else
  bad "a pre-release tag that matches the TOC builds"
fi

crlf="$WORK/crlf"
new_repo "$crlf" 2.0.0
printf '## Interface: 16001\r\n## Version: 2.0.0\r\n' >"$crlf/BGLedger.toc"
git -C "$crlf" -c core.autocrlf=false add BGLedger.toc 2>/dev/null
git -C "$crlf" -c user.name=test -c user.email=test@example.com commit -q -m crlf
if (cd "$crlf" && bash "$SCRIPT" v2.0.0 "$WORK/out6" >/dev/null 2>&1); then
  ok "a TOC with CRLF line endings is read correctly"
else
  bad "a TOC with CRLF line endings is read correctly"
fi

notoc="$WORK/notoc"
new_repo "$notoc" 1.0.0
git -C "$notoc" rm -q BGLedger.toc
git -C "$notoc" -c user.name=test -c user.email=test@example.com commit -q -m drop
if (cd "$notoc" && bash "$SCRIPT" v1.0.0 "$WORK/out7" >/dev/null 2>&1); then
  bad "a commit without BGLedger.toc is refused"
else
  ok "a commit without BGLedger.toc is refused"
fi

noversion="$WORK/noversion"
new_repo "$noversion" 1.0.0
printf '## Interface: 16001\n' >"$noversion/BGLedger.toc"
git -C "$noversion" add BGLedger.toc
git -C "$noversion" -c user.name=test -c user.email=test@example.com commit -q -m nover
if (cd "$noversion" && bash "$SCRIPT" v1.0.0 "$WORK/out8" >/dev/null 2>&1); then
  bad "a TOC without a Version line is refused"
else
  ok "a TOC without a Version line is refused"
fi

if (cd "$repo" && bash "$SCRIPT" v1.2.3 >/dev/null 2>&1); then
  bad "a missing output folder argument is a usage error"
else
  ok "a missing output folder argument is a usage error"
fi

echo
echo "${pass} passed, ${fail} failed"
[ "$fail" -eq 0 ]
