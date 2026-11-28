#!/usr/bin/env bash
# =============================================================================
# package-addon.sh — build the release zip of the addon from a git commit
#
#   bash scripts/package-addon.sh <tag> <output-dir> [<commit>]
#
# Writes <output-dir>/BGLedger-<version>.zip, where <version> is <tag> without the
# leading `v`. The zip holds one top-level folder, `BGLedger/`, which is what goes
# into `Interface/AddOns`; addon managers that install from a GitHub release expect
# exactly that shape.
#
# The content is `git archive` of the commit, so only tracked files ship, and the
# development files are left out by the `export-ignore` attributes in
# .gitattributes (pipeline, docs, tests, tool configs). Nothing from the working
# folder is read.
#
# Fails when:
#   * the tag is not `v<major>.<minor>.<patch>` (optionally with a `-suffix`);
#   * BGLedger.toc is missing from the commit;
#   * the `## Version:` line of BGLedger.toc does not match the tag — a release
#     whose in-game version disagrees with its name is a mislabelled release.
#
# scripts/test/package-addon.test.sh pins all of this.
# =============================================================================

set -euo pipefail

ADDON=BGLedger

if [ "$#" -lt 2 ] || [ "$#" -gt 3 ]; then
  echo "usage: bash scripts/package-addon.sh <tag> <output-dir> [<commit>]" >&2
  exit 2
fi

tag="$1"
out_dir="$2"
commit="${3:-HEAD}"

if ! [[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$ ]]; then
  echo "package-addon: tag must look like v1.2.3 (got '${tag}')" >&2
  exit 1
fi
version="${tag#v}"

if ! toc=$(git show "${commit}:${ADDON}.toc" 2>/dev/null); then
  echo "package-addon: ${ADDON}.toc is missing from ${commit}" >&2
  exit 1
fi

toc_version=$(printf '%s\n' "$toc" | tr -d '\r' | sed -n 's/^## Version:[[:space:]]*//p' | head -1 | sed 's/[[:space:]]*$//')
if [ "$toc_version" != "$version" ]; then
  echo "package-addon: ${ADDON}.toc says version '${toc_version:-<none>}', tag says '${version}'" >&2
  exit 1
fi

mkdir -p "$out_dir"
zip_path="${out_dir%/}/${ADDON}-${version}.zip"
git archive --format=zip --prefix="${ADDON}/" -o "$zip_path" "$commit"

echo "package-addon: wrote ${zip_path}" >&2
printf '%s\n' "$zip_path"
