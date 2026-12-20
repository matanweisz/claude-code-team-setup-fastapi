---
paths:
  - "backend/**"
---
# Backend rules

- Tables and API schemas live together in `app/models.py` (`XBase`, `XCreate`, `XUpdate`, `X(table=True)`,
  `XPublic`, `XsPublic`). Follow that pattern for a new model.
- Route handlers stay thin: DB writes go through `app/crud.py` or the session dependency in `app/api/deps.py`.
- Settings come from `app/core/config.py` (pydantic-settings, reads the repo `.env`). Add a new setting there with a
  safe default; never hard-code a secret, and never read `.env` to find a value.
- Type checks are strict (`mypy --strict` and `ty`). Ruff bans `print` (T201): use `logging`.
- Every new endpoint or behaviour gets a test under `tests/` in the matching folder (`tests/api/routes/`,
  `tests/crud/`). Use the fixtures in `tests/conftest.py` and helpers in `tests/utils/`.
- CI fails under 90% coverage (`.github/workflows/test-backend.yml`).
- After changing a model: create a migration with `/db-migration`, commit it with the model change, then run
  `bash scripts/generate-client.sh` from the repo root.
- Never edit a migration that is already on `master`; add a new one.
- `pyproject.toml` and `uv.lock` change only with the developer's OK (supply-chain review).
