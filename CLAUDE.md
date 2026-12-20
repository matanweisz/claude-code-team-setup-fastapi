# CLAUDE.md

Full-stack web app: FastAPI + SQLModel + PostgreSQL backend (`backend/`), React + TypeScript + Vite frontend
(`frontend/`), shared Docker Compose stack. Python is managed by `uv` (workspace root `pyproject.toml`, member
`backend`); JavaScript by `bun` (workspaces `frontend`, `packages/*`). Default branch: `master`.

## Commands (all run from the repo root unless the line says `cd backend`)

Setup:
- `docker compose up -d --wait db mailpit` - start Postgres and Mailpit (needed by backend tests).
- `cd backend && uv sync` - install backend dependencies into `.venv` (repo root).
- `cd backend && uv run bash scripts/prestart.sh` - run Alembic migrations and create the first superuser.
- `bun install` - install frontend dependencies.

Backend:
- `uv run --directory backend bash scripts/test.sh` - all tests with coverage (CI requires 90%).
- `cd backend && FASTAPI_ENV=development uv run pytest tests/api/routes/test_items.py -q` - one file. Plain
  `pytest` without `FASTAPI_ENV=development` fails: the app then expects a built frontend in `backend/app/frontend`.
- `cd backend && uv run bash scripts/lint.sh` - mypy (strict), ty, ruff check, ruff format check.
- `cd backend && uv run bash scripts/format.sh` - ruff fix and format.
- `cd backend && uv run fastapi dev` - dev server on http://localhost:8000 (docs at /docs).

Frontend:
- `bun run lint` - Biome check (it writes fixes).
- `bun run build` (in `frontend/`) - type-check and build into `backend/app/frontend`.
- `bun run dev` - Vite dev server on http://localhost:5173.
- `bash scripts/generate-client.sh` - regenerate the typed API client after any backend route or model change.

End-to-end (Playwright) tests need the full Compose stack: see `frontend/README.md`.

## Layout (only what is not obvious)
- `backend/app/models.py` - all SQLModel tables and API schemas in one file.
- `backend/app/crud.py` - DB helpers; `backend/app/api/routes/*.py` - endpoints; `backend/app/api/deps.py` - auth
  and session dependencies; `backend/app/core/config.py` - settings read from `.env`.
- `backend/app/alembic/versions/` - migrations. `backend/tests/` mirrors `app/`.
- `frontend/src/routes/` - TanStack Router file routes. `frontend/src/components/ui/` - shadcn/ui components.
- Generated, never edit by hand: `frontend/src/client/**` (from OpenAPI) and `frontend/src/routeTree.gen.ts`.

## Rules
- Topic rules load from `.claude/rules/`: backend, frontend, git workflow.
- Model change -> Alembic migration (use `/db-migration`) -> regenerate the client.
- Never read, print or edit `.env` or `frontend/.env`; ask the developer for a value instead.
- Never push to `master` or `main`, never force-push, never `git reset --hard`. Work on a feature branch and open
  a pull request. Safety hooks in `.claude/hooks/` catch these mistakes; the Bash sandbox and deny rules in
  `.claude/settings.json` are the next layer (neither is a security boundary). See `claude-code-handbook.md`.
- `docker compose` runs outside the sandbox, so it always asks first. Only `up -d --wait db mailpit`, `ps` and
  `down` are set up that way; ask the developer for anything else.
- Do not change `uv.lock`, `bun.lock`, `.github/` or the compose files without asking.
- Do not run `bash scripts/test.sh` at the repo root or `docker compose down -v`: both delete the local database volume. Run the backend tests only as `uv run --directory backend bash scripts/test.sh`.

## Team skills
- `/backend-test [path]` - start the DB if needed and run backend tests.
- `/review-diff` - review this branch against `master` with the team checklist.
- `/db-migration <message>` - create and check an Alembic migration safely.
