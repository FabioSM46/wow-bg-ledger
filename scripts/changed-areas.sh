#!/usr/bin/env bash
# =============================================================================
# changed-areas.sh — classify a changed-file list into the CI jobs it can affect
#
# Reads newline-separated repository paths on stdin (for renames, feed BOTH the
# new and the previous path). Prints exactly one `key=value` line on stdout, in
# the shape `$GITHUB_OUTPUT` consumes:
#
#   addon=…      run the `addon` job (luacheck, StyLua, busted)
#
# The addon lives at the repository root (the folder WoW loads as `BGLedger`), so
# its files are recognised by extension and by the tool configuration they use.
#
# The `helpers` selector (which gates the `automation` job) is deliberately NOT
# computed here: the automation job runs this script's own tests, so gating it on
# this script's output would let a classifier bug exempt itself. ci.yml always
# sets `helpers=true`.
#
# ci.yml consumes this through `if: … != 'false'`. This script FAILS OPEN:
#
#   * a path no rule recognises sets the flag true, so a new top-level
#     file is tested until someone classifies it here, and
#   * empty input sets the flag true — an empty list means the caller could
#     not produce one, and an unreadable diff must run everything, not nothing.
#
# scripts/test/changed-areas.test.sh pins every rule below.
# =============================================================================

set -euo pipefail

ws_addon=false  # Lua, TOC, XML, locales, libraries, specs and the Lua tool configs
global=false    # affects every workspace, or unrecognised (fail open)

saw_any=false

while IFS= read -r path; do
  [ -n "$path" ] || continue
  saw_any=true
  # First match wins, top to bottom. Addon paths come BEFORE the inert arm on
  # purpose: markdown inside an addon folder is that folder's problem.
  case "$path" in
    # Changes every job's meaning: the workflow itself.
    .github/workflows/ci.yml) global=true ;;
    # Automation helpers: tested by the `automation` job, which always runs.
    scripts/* | .github/scripts/*) : ;;
    # The addon: code and data the game loads, the tests, and the tool configs
    # that decide what the gates check.
    *.lua | *.toc | *.xml | Locales/* | Libs/* | Media/* | spec/* | \
      .luacheckrc | .stylua.toml | stylua.toml | .busted | .pkgmeta) ws_addon=true ;;
    # Inert for the addon gates; automation still verifies these files.
    *.md | docs/* | .github/* | .claude/* | .agents/* | .opencode/* | .vscode/* | \
      .gitignore | .gitattributes | .editorconfig | LICENSE*) : ;;
    # Fail open. Anything unrecognised runs everything; the fix for the cost is
    # to add a rule here WITH a test, never to guess from the workflow.
    *) global=true ;;
  esac
done

if [ "$saw_any" = false ]; then
  echo "changed-areas: empty input — failing open, all jobs run" >&2
  ws_addon=true global=true
fi

flag() { # flag <name> <cond>... — true if ANY listed bucket is true
  local name="$1" value=false bucket
  shift
  for bucket in "$@"; do
    [ "$bucket" = true ] && value=true
  done
  printf '%s=%s\n' "$name" "$value"
}

echo "changed-areas: ws_addon=${ws_addon} global=${global}" >&2

flag addon "$ws_addon" "$global"
