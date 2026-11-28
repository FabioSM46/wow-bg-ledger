---
name: dev-issue
description: Implements GitHub issues end-to-end. Use to turn an issue into a merge-ready PR.
argument-hint: <issue-number> [--base <branch>]
allowed-tools: Bash(gh *) Bash(git *) Bash(luacheck *) Bash(stylua *) Bash(busted *) Bash(luarocks *) Bash(lua *) Bash(python3 *) Bash(bash *) Bash(cd *) Bash(mkdir *) Bash(mktemp *) Bash(trap *) Bash(ls *) Bash(rm *) Bash(cp *) Bash(mv *) Bash(cat *) Bash(xargs *) Bash(sed *) Bash(awk *) Bash(tr *) Bash(head *) Bash(tail *) Bash(paste *) Bash(find *) Bash(rg *) Bash(date *) Bash(dirname *) Bash(echo *) Bash(set *) Bash(source *) Bash(export *) Bash(jq *) Bash(wc *)
---

# dev-issue — from issue to PR

Trigger: `/dev-issue <issue-number>` or `/dev-issue <issue-url>`, with an optional
`--base <branch>` when the work must be stacked on a feature branch other than `develop`.

## Purpose

Takes a GitHub issue from requirements to PR, statelessly. It exits after opening the PR and
cleaning up the worktree. It does **not** watch the PR: passive monitoring belongs to
`pr-labeler.yml` (event-driven plus a pass every six hours), active fixing belongs to
`/process-pr`.

It uses `git worktree` to isolate the branch, so several issues can progress in parallel
without touching the main working folder.

## Workflow

### Step 1: read the issue

`gh issue view <number> --json title,body,labels`. These fields are read from the body:

| Field | Section in the body | Required | Used for |
|-------|---------------------|----------|----------|
| Area | `### Area` → dropdown | Yes | Working folder and gates |
| Type | `### Type` → dropdown | Yes* | Branch prefix (*bugs have no Type: it is derived from the `bug` label) |
| Priority | `### Priority` → dropdown | Yes* | How much effort (*same exception) |
| User story | `### User story` | Yes* | Goal (*same exception) |
| Acceptance criteria | `### Acceptance criteria` | Yes* | Verification checklist (*same exception) |
| Technical context | `### Technical context` | Yes | Implementation guide |
| Out of scope | `### Out of scope` | Yes | Implementation boundaries |
| Code pointers | `### Code pointers` | No | Files to read first |
| Dependencies | `### Dependencies` | No | Blocking work |
| Test strategy | `### Test strategy` | No | What to test |

Issues opened before the templates were translated carry the old Italian headings (`### Tipo`,
`### Priorità`, `### Criteri di accettazione`, `### Contesto tecnico`, `### Fuori scope`,
`### Riferimenti nel codice`, `### Dipendenze`, `### Strategia di test`, and for bugs
`### Cosa è successo?`, `### Cosa doveva succedere?`, `### Passi per riprodurre`): accept them as
the same fields.

Which fields are required mirrors `.github/ISSUE_TEMPLATE/feature_request.yml`. Bugs
(`bug_report.yml`) have `What happened? / What should have happened? / Steps to reproduce`
instead of Type/Priority/User story/Acceptance criteria: the steps to reproduce are the
acceptance criteria.

Reports opened by players (`01-report-a-bug.yml`, `02-suggest-a-feature.yml`, with the
`needs-triage` label) lack the fields above: a bug report has no Area, Technical context or Out of
scope, and a suggestion has none of the required fields. They are added at triage, from a
reproduction of the report or a refined specification.

If a required field is missing, do not guess: say which one is missing and ask the user whether
to proceed.

### Step 2: validate the area

| Value in the issue | Folder | Gates (Step 6) |
|--------------------|--------|----------------|
| `addon (Lua)` | root: `BGLedger.toc`, `*.lua`, `*.xml`, `Locales/`, `Libs/`, `Media/`, `spec/` | addon |
| `pipeline (CI / automation)` | `scripts/`, `.github/`, `.claude/skills/` | automation only |
| `shared (Cross-cutting)` | root | addon and automation |

**Defensive validation**: if the value is not one of these, do NOT proceed. Ask: "I don't
recognise the area '[value]'. Allowed values: addon (Lua), pipeline (CI / automation),
shared (Cross-cutting). Which one should I use?"

### Step 3: read the context

Before writing code:

1. Read `AGENTS.md` at the root: conventions and the pipeline contract.
2. Read `ROADMAP.md` for the version the issue belongs to and its open questions, and the
   documents in `docs/` that the issue touches (when they exist).
3. Open every **Code pointer** in the issue.
4. Read **Out of scope** and keep it in mind: touch nothing on that list.
5. Look for existing patterns with `rg --files` and `rg`.

### Step 3a: choose the PR base

`BASE_BRANCH=develop`, unless the invocation passes `--base <branch>`. The base decides both
the branch's starting point and the PR's target.

Verify that the remote branch exists before creating the worktree. Refuse an empty base and
refuse `main`: this skill never opens or retargets a PR to `main`. If you reuse an existing
branch or PR, verify that its real base is the requested one instead of silently changing it.

### Step 4: create worktree and branch

**Branch name:**

```
Type (from the dropdown, or from the labels if missing):
  feature     → feature/
  enhancement → feature/
  refactor    → refactor/
  bug label   → fix/

Slug: title → lowercase → non-alphanumeric characters to hyphens
      → consecutive hyphens collapsed → no leading/trailing hyphens
      → at most 5 words

Result: <prefix><issue-number>-<slug>

Examples:
  feature/12-record-match-result
  fix/31-draw-counted-as-loss
  refactor/40-extract-stats-module
```

The worktree path is derived from the repo root, never from `$PWD`: a relative
`../wow-bg-ledger-issue-N` after a `cd UI` would create the worktree *inside* the repo.

```bash
set -euo pipefail

REPO_ROOT=$(git rev-parse --show-toplevel)
cd "$REPO_ROOT"

SLUG=$(echo "<issue-title>" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9]/-/g' | sed 's/-\+/-/g' | sed 's/^-//;s/-$//' | tr '-' '\n' | head -5 | paste -sd '-')
BRANCH="<prefix><issue-number>-${SLUG}"
WORKTREE_DIR="$(dirname "$REPO_ROOT")/wow-bg-ledger-issue-<issue-number>"
BASE_BRANCH="<develop-or-explicit-base>"
[ -n "$BASE_BRANCH" ] && [ "$BASE_BRANCH" != "main" ] || { echo "Refusing PR base: $BASE_BRANCH"; exit 1; }
git fetch origin "$BASE_BRANCH"

# Reuse a worktree already open for this branch.
EXISTING=$(git worktree list --porcelain | awk -v b="refs/heads/$BRANCH" '
  /^worktree /{wt=substr($0,10)}
  /^branch /{if (substr($0,8)==b) {print wt; exit}}')

if [ -n "$EXISTING" ]; then
  echo "Reusing existing worktree: $EXISTING"
  WORKTREE_DIR="$EXISTING"
  cd "$WORKTREE_DIR"
else
  # Three states, not two: the branch can exist without a worktree (Step 10 removes the
  # worktree and keeps the branch, which holds the PR's commits). `worktree add -b`
  # would fail with "A branch named '<branch>' already exists".
  if git show-ref --verify --quiet "refs/heads/$BRANCH"; then
    echo "Branch $BRANCH exists with no worktree — checking it out"
    git worktree add "$WORKTREE_DIR" "$BRANCH"
  else
    git worktree add -b "$BRANCH" "$WORKTREE_DIR" "origin/$BASE_BRANCH"
  fi
  cd "$WORKTREE_DIR"
fi
```

The addon has no package manager and nothing to install per worktree: the gates use the Lua
tools installed on the machine (see "Prerequisites" in `AGENTS.md`).

The worktree is `<repo-parent-folder>/wow-bg-ledger-issue-<number>`:

- main repo: `<workspace>/wow-bg-ledger`
- worktree for issue #12: `<workspace>/wow-bg-ledger-issue-12`

**Verify before modifying anything:**

```bash
[ "$(git rev-parse --show-toplevel)" = "$WORKTREE_DIR" ] || { echo "NOT in worktree — abort"; exit 1; }
```

From here on every change and every git command runs inside `$WORKTREE_DIR`. If the check
fails, stop and go back into the worktree: do not modify the main folder.

The worktree needs no environment file and must not have one: the gates use no key. Agents
never read `.env` files.

### Step 5: decide how many PRs, then implement

**Before writing code, decide how many PRs the issue must be split into.** Step 7 measures the
finished diff against `DEEPSEEK_MAX_DIFF_CHARS` (**90,000** characters): beyond that limit the
reviewer truncates the diff and every unread file becomes a finding that blocks the PR.
Splitting after writing everything is the most expensive moment, because every boundary has to
be cut out of finished work.

Estimate from the issue, not by feel:

- count the **areas** touched (addon, pipeline);
- count the **kinds of surface** the issue names: event handling (match detection), a data
  model, SavedVariables persistence and migration, statistics, a slash command, a window or
  chart. One kind is one PR; two kinds are normally two PRs;
- count the **acceptance criteria**: beyond six or seven, the groups they fall into are already
  the boundaries of the parts;
- remember that tests weigh: a module with real tests is worth about three times the
  production code.

Aim for about 80,000 characters per part, not 90,000: the limit is a truncation point, not a
target. If the issue body already states a number of PRs, it is a minimum to verify, not an
answer: redo the estimate and, if it does not match, say so in the PR description and follow
yours.

**The boundary is one the code already draws**: the pure logic and the event glue that feeds
it, the data model and its persistence, the statistics and the view that shows them. Never a
character count. Each part must load in the game, pass the gates and stand on its own: a
module that no file in the TOC loads yet is dead code, so either list it in the TOC or say in
the PR which part will.

Later parts are opened on the previous part's branch (`--base <previous-branch>`): CI runs on
PRs to any base. Each description says which part it is, how many there are, the exact base and
the direction in which the stack must be closed (the deepest ready leaf merges first into its
base, then the base moves up).

**Write the estimate in the PR description**, next to the Step 7 measurement.

Then implement:

1. **Respect Out of scope to the letter**: if a change touches something on that list, stop and
   reassess.
2. Follow the existing patterns.
3. **Pure logic stays out of the WoW API.** Statistics, result classification, marks and
   aggregation are plain Lua functions that take data and return data, testable with busted
   outside the game. Only the event glue calls the WoW API (see "Addon architecture" in
   `AGENTS.md`).
4. **SavedVariables are a contract.** A change to the stored shape bumps the schema version and
   ships a migration that keeps every match already recorded.
5. No new dependencies (embedded libraries in `Libs/`) without explicit instruction.
6. No secrets in the code, no debug `print` left in production paths (the `/bgl debug` mode is
   the one place for diagnostics).
7. Surgical changes: modify existing files when you can, create new ones only when needed.
8. No global leaks: the addon uses its private table from `local addonName, ns = ...`; the only
   globals are the SavedVariables and the slash command names declared in the TOC.
9. Every change to a window or chart follows the "Interface" section of `AGENTS.md`; the PR
   says in one line how it complies.

### Step 6: quality gates (REQUIRED)

These commands mirror `.github/workflows/ci.yml`. Whatever you skip here becomes a red PR and a
wasted DeepSeek review round: the budget is one round.

Inside the worktree, for **every** area touched by the diff
(`git diff --name-only "origin/$BASE_BRANCH"...HEAD` plus the changes not yet committed):

| Area | Command |
| ---- | ------- |
| addon (`*.lua`, `*.toc`, `*.xml`, `Locales/`, `Libs/`, `Media/`, `spec/`, the Lua tool configs) | `luacheck . && stylua --check . && busted` |

`busted` runs the `spec/**/*_spec.lua` files on Lua 5.1, the language version the game embeds.
Until the first spec exists there is nothing to run; after that a missing `spec/` is a deleted
test suite. The gates cannot load the game: behaviour that needs the client (events, frames)
is verified in game, and the PR says what was checked there and how.

**A gate's verdict is its exit status, and a pipeline's is that of its last command.**
`luacheck . 2>&1 | tail -5 && echo OK` prints `OK` on a failed lint: luacheck exits non-zero,
`tail` exits 0. The chains above use `&&` for this reason: run them as written. If the output
is too long, keep the status and trim the text separately:

```bash
status=0
luacheck . > /tmp/luacheck.txt 2>&1 || status=$?
tail -20 /tmp/luacheck.txt
[ "$status" -eq 0 ]   # ← the verdict, read from the gate and not from the pager
```

`|| status=$?` and not `; status=$?`: with `set -e` active (Step 4 turns it on) a failed
command outside an `||` list closes the shell before `tail` shows why.

**Every PR also runs the automation suite**, documentation-only ones included:

```bash
failed=0
for t in scripts/test/*.test.sh; do
  printf '== %s\n' "$t"
  bash "$t" || { echo "FAILED: $t"; failed=1; }
done
python3 .github/scripts/test_deepseek_review.py || failed=1
[ "$failed" -eq 0 ]  # ← the block's exit status IS the verdict; do not remove this line
```

The glob is the instruction: do not list the files by hand, the list would fall behind the
folder. The last line is load-bearing: with `break` instead of the flag the loop would exit 0
on a failed test.

If you modify a skill in `.claude/skills/`, regenerate the adapters
(`bash scripts/sync-agent-skills.sh`) and commit the three copies together.

Formatting is the most often skipped gate and the one that turns CI red most often. Fix it with
`stylua .`, follow luacheck's messages, then rerun the whole gate.

**Definition of Done (verified before the PR):**

- [ ] Clean formatting (`stylua --check .`)
- [ ] Clean lint (`luacheck .`)
- [ ] Tests green (`busted`)
- [ ] Automation suite green
- [ ] No debug prints in production code
- [ ] No secrets, tokens or keys in the code or the tests
- [ ] SavedVariables shape unchanged, or schema version bumped with a migration
- [ ] Clean publication privacy: `check-publication-privacy.sh` on the index and on every
      commit of the branch, `check-commit-privacy.sh` on author and messages of the branch's
      commits

### Step 7: commit, then measure what the reviewer will have to read

DeepSeek writes its reasoning in the same output budget as the verdict: a diff that is too
large can exhaust it and return nothing. The `DEEPSEEK_MAX_DIFF_CHARS` limit is **90,000**
characters; beyond it, the diff is truncated and every unread file becomes a finding that
blocks the PR until someone reads it and declares so publicly. A human can give this
acknowledgement; `/process-pr` can do it only with its documented, dated, evidence-based
sequence. Neither is an outcome to aim for.

**Commit first, then measure.** `git diff "origin/$BASE_BRANCH"...HEAD` compares commits: on an
uncommitted tree it answers `0` whatever work is pending.

```bash
git add -A
git commit -m "<conventional-commit-type>: <concise description>

Implements #<issue-number>

- <main change>
- <main change>"

# What the reviewer actually sees: generated code and lockfiles are excluded by
# name, so exclude them here too. `wc -m` and not `wc -c`: the limit is in characters.
# Two pathspecs per lockfile: without `:(glob)` a pathspec is anchored at the root, so
# `Cargo.lock` alone does not exclude `sub/Cargo.lock`. The reviewer matches the
# basename at any depth (`is_generated_path` in .github/scripts/deepseek_review.py);
# scripts/test/diff-measure-parity.test.sh keeps the two lists aligned.
REVIEWABLE=$(git diff "origin/$BASE_BRANCH"...HEAD -- . \
  ':(exclude)gen/*' ':(exclude)*/gen/*' ':(exclude)*_generated.*' \
  ':(exclude)Cargo.lock' ':(exclude)*/Cargo.lock' \
  ':(exclude)go.sum' ':(exclude)*/go.sum' \
  ':(exclude)pnpm-lock.yaml' ':(exclude)*/pnpm-lock.yaml' | wc -m)
echo "reviewable diff: ${REVIEWABLE} characters (cap 90,000)"
```

**Measure against the base the part will actually be opened on.** A part born from the
previous part and opened on it measures only itself. Measuring it against `develop` while the
previous part is not merged also counts that part's commits.

**If you have to change a PR's base, do it before the push.** Changing the base generates
`pull_request` with action `edited`, which is not among the default activity types: on its own
it relaunches nothing. Change the base first, then push, so that the push starts CI.

**If the measurement exceeds the limit, the estimate was wrong and the work must be split
before opening any PR**, along a boundary like those in Step 5, into as many parts as needed.
If the parts cannot stand on their own, say so and ask the user instead of opening pieces that
do not compile.

Note the Step 5 estimate in the PR next to the measurement: two numbers make the estimate
verifiable.

### Step 8: push and PR

Before the push, the two privacy checks: the content (the index and every commit the branch
adds, one by one) and the commit metadata (author, committer and message). Before creating the PR, the body. A failed check
blocks publication even with all gates green: remove the data before continuing, without
reprinting it in another message. A PR body describes what you just did, and you did it in a
folder with a name: write `<worktree>` or `<repo-root>`, never the path.

```bash
# From the worktree, with the Step 7 commit already made:
bash scripts/check-publication-privacy.sh "origin/$BASE_BRANCH" HEAD
bash scripts/check-commit-privacy.sh "origin/$BASE_BRANCH" HEAD
git push -u origin HEAD

PR_BODY=$(mktemp)
trap 'rm -f "$PR_BODY"' EXIT
cat >"$PR_BODY" <<'EOF'
## Summary

Closes #<issue-number>

### Changes
- <main changes>

### Review size
- Estimate before implementation: <estimate and reasoning>
- Measured diff: <REVIEWABLE> characters

### Gates run
- [x] luacheck / stylua --check
- [x] busted — all green
- [x] automation suite

### Checked in game
- <what was verified in the WoW Forever client, or "nothing: no in-game behaviour changed">

### Acceptance criteria check
<each criterion, ticked or unticked with the explanation>

### Out of scope (verified)
<confirmation that nothing on the Out of scope list was touched>
EOF

bash scripts/check-body-privacy.sh <"$PR_BODY"
gh pr create \
  --base "$BASE_BRANCH" \
  --title "<issue-title>" \
  --body-file "$PR_BODY"
```

The PR title, the PR body and the commit messages are written in English.

**To fix a PR's title or body do not use `gh pr edit`.** On `gh` 2.45.0 its Projects classic
pre-fetch fails before applying any flag. Use
`bash scripts/gh-automation.sh pr-edit <pr> --title "<title>" --body-file <path>`, which writes
via REST and rereads the fields before declaring success.

Tick only the boxes you actually ran. An empty box with a line of reasoning is useful; a ticked
and false one poisons every later review.

**PR target**: `develop` by default; an explicit `--base` can point at another feature branch.
Never open or retarget a PR to `main`, never push directly to `main`, never merge into `main`.
Merging into bases other than `main` is authorised, but **not by this skill**: `/dev-issue`
exits at PR creation, before CI has said anything.

### Step 9: exit

Report to the user:

- the branch name
- the PR number and URL
- the worktree folder
- that the DeepSeek review will start on its own with `deepseek-pr-review.yml`

Do **NOT** wait for CI, do not check reviews, do not merge.

### Step 10: remove the worktree

```bash
# Go back to the main repo (derived, not hard-coded)
MAIN_REPO=$(git rev-parse --path-format=absolute --git-common-dir)
MAIN_REPO=$(dirname "$MAIN_REPO")
cd "$MAIN_REPO"

git worktree remove "$WORKTREE_DIR"
git worktree prune
```

Confirm: "Worktree removed: `$WORKTREE_DIR`".

If `git worktree remove` fails (uncommitted changes), warn the user and give the command for
manual cleanup.

## References

- Issue templates: `.github/ISSUE_TEMPLATE/`
- Pipeline: `AGENTS.md`
- Gates (source of truth): `.github/workflows/ci.yml`
- Branch protection: `.github/branch-protection.md`
- Helper: `scripts/gh-automation.sh`
