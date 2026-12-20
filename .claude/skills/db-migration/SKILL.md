---
name: db-migration
description: Create an Alembic migration after a SQLModel model change, check it for data loss, then apply it to the local dev database with the developer's confirmation.
argument-hint: "<short message, e.g. add priority to item>"
disable-model-invocation: true
allowed-tools:
  - Read
  - Grep
  - "Bash(git diff *)"
  - "Bash(git status)"
  - "Bash(uv run alembic current)"
  - "Bash(uv run alembic heads)"
  - "Bash(uv run alembic revision --autogenerate -m *)"
---
# Create a database migration safely

Message: `$ARGUMENTS`

Model changes not yet in a migration:
!`git diff master -- backend/app/models.py | head -80`

Rules: local development database only. Never run `alembic downgrade`, `alembic stamp`, or edit a migration that
is already on `master`. Never read `.env`.

1. If the message above is empty, stop and ask for one. If `backend/app/models.py` has no changes, stop and say
   there is nothing to migrate.
2. Make sure Postgres runs: `docker compose up -d --wait db mailpit` (asks first: Docker runs outside the sandbox).
3. In `backend/`, run `uv run alembic current` and `uv run alembic heads`. If current is not the head, stop: the
   developer must run `uv run bash scripts/prestart.sh` first. If there is more than one head, stop and report it.
4. Create the revision: `cd backend && uv run alembic revision --autogenerate -m "$ARGUMENTS"`.
5. Read the new file in `backend/app/alembic/versions/` and check it:
   - **Data loss**: any `op.drop_table`, `op.drop_column`, or a type change that can truncate. Mark it `DANGER`.
   - **Rename seen as drop + add**: a dropped and an added column on the same table. Suggest `op.alter_column(...,
     new_column_name=...)` instead.
   - **NOT NULL without default** on an existing table: needs `server_default` or a data step.
   - **SQLModel types**: string columns use `sqlmodel.sql.sqltypes.AutoString`; the file must `import sqlmodel`.
   - `downgrade()` reverses `upgrade()`. An empty `upgrade()` means Alembic saw no change: say so.
6. Show a 5-line summary: file name, operations, findings. If there is a `DANGER` finding, stop here.
7. Otherwise apply it locally: `cd backend && uv run alembic upgrade head` (Claude Code asks the developer first).
8. Remind the developer: run `/backend-test`, then `bash scripts/generate-client.sh`, and commit the model, the
   migration and the client together.
