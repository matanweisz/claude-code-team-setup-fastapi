---
name: backend-test
description: Run the backend pytest suite, or one test path, against the local Postgres and report the result. Use after backend changes or when asked to run backend tests.
argument-hint: "[test path, e.g. tests/api/routes/test_items.py]"
allowed-tools:
  - "Bash(uv run --directory backend bash scripts/test.sh)"
  - "Bash(FASTAPI_ENV=development uv run pytest *)"
---
# Run backend tests

1. Make sure Postgres and Mailpit run: `docker compose up -d --wait db mailpit`. It is quick when they already
   run. Claude Code asks you first, because Docker runs outside the sandbox.
2. Run the tests from `backend/`:
   - No argument (`$ARGUMENTS` is empty): `uv run --directory backend bash scripts/test.sh` (full suite with coverage).
   - With an argument: `cd backend && FASTAPI_ENV=development uv run pytest $ARGUMENTS -q`.
3. Report in at most 5 lines: passed / failed counts, and for the full suite the coverage `TOTAL` line.
   Coverage under 90% fails CI: say so.
4. If a test fails: show the test name and the assertion, read the test and the code it covers, and propose the
   smallest fix. Never weaken or delete a test to make it pass, and do not edit files unless the developer asks.

If tests fail with "relation does not exist", the DB is behind the migrations: tell the developer to run
`cd backend && uv run bash scripts/prestart.sh` (it asks for confirmation).
