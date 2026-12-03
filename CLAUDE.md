# CLAUDE.md

Read and follow the instructions in the @AGENTS.md file at the project root.

The repository is **public**: everything published stays readable forever. Never a real email
address, personal data, username or machine path, private hostname, secret or credential in a
tracked file, commit, branch, PR, review, CI log or artifact. Use GitHub's `noreply` address,
reserved example values and placeholders such as `<repo-root>`. Before every push run
`bash scripts/check-publication-privacy.sh <base> <head>` on the content (the index and every
commit of the branch) and `bash scripts/check-commit-privacy.sh <base> <head>` on authors and
messages; before publishing an issue or PR body, `bash scripts/check-body-privacy.sh`.

Agents never read `.env` files. No tool signatures in commits and PRs: no agent
`Co-Authored-By` trailer, no "Generated with", no `claude.ai/code/session_…` link and no
`Claude-Session:` trailer.

Everything is written in English, whoever writes it: code, comments, docs, skills, templates,
commit messages, branch names, PR and issue titles and bodies, review comments and replies,
milestones, labels and release notes. This holds even when the conversation with the user is in
another language.

Quick reference — the pipeline skills:

- `/dev-issue <number>` — implements a GitHub issue end to end (worktree → gates → PR)
- `/process-pr [number]` — forced loop on an open PR (DeepSeek feedback + CI fixes)
- `/develop-iteration [iteration]` — delivers a milestone's issues (parallel agents → PR → merge)
- `/scrum-master feature-spec | backlog-refine | iteration-plan` — scrum ceremonies

Rules that override everything else: work only in git worktrees, start from `develop`, never
push to `main` and merge into it only for a release the user asked for (that request covers
the merge, the tag and the publication: see "Release" in `AGENTS.md`), never read `.env` files, no WoW API call in the pure logic modules, no
global leaks, every SavedVariables shape change ships a migration that keeps every recorded
match, no new dependency without an explicit request. A failed privacy check blocks the push
even when lint and tests are all green.
