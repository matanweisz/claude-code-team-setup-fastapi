---
name: review-diff
description: Review this branch's changes against master with the team checklist (bugs, tests, migrations, generated client, secrets, scope). Use before opening a pull request or when asked to review a diff. Read-only.
allowed-tools:
  - Read
  - Grep
  - Glob
  - "Bash(git diff *)"
  - "Bash(git log *)"
  - "Bash(git status)"
  - "Bash(git status --short)"
  - "Bash(git branch --show-current)"
---
# Review the branch diff

- Branch: !`git branch --show-current`
- Commits not on master: !`git log --oneline master..HEAD`
- Changed files: !`git diff --stat master...HEAD`
- Uncommitted: !`git status --short`

Read the full diff with `git diff master...HEAD` (per file if it is long) and the code around each change.
Do not edit any file. Check, in this order:

1. **Bugs**: wrong logic, missing `await`, unhandled `None`, wrong status codes, permission checks missing on a
   route (compare with `backend/app/api/deps.py` and existing routes).
2. **Tests**: every new endpoint or behaviour has a test under `backend/tests/`; frontend flow changes have a
   Playwright spec in `frontend/tests/` or a reason why not.
3. **Migrations**: if `backend/app/models.py` changed, a new file exists in `backend/app/alembic/versions/` and no
   existing migration was edited.
4. **Generated client**: if routes or models changed, `frontend/src/client/` changed too (regenerated, not hand-edited).
5. **Secrets and config**: no keys, tokens or passwords; no `.env` change; no `print` in backend code.
6. **Supply chain and infra**: changes to `pyproject.toml`, `uv.lock`, `bun.lock`, `package.json`, `.github/` or
   `compose*.yml` are flagged as needing the owner's OK.
7. **Scope**: changes unrelated to the branch's purpose.

Answer in this format, nothing else:

```
Verdict: ready | needs changes
Blocking:
- path:line - problem - suggested fix
Should fix:
- ...
Nits:
- ...
```
Write "none" under a heading with no findings. Only report what you checked in the code; no guesses.
