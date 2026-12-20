# Claude Code handbook for this repo

Everyone on the team gets the same Claude Code setup from git. This page explains what is set up, how to start,
what the safety hooks block, and how to change things. Set up and tested with Claude Code 2.1.353 on 2026-12-20.

## What is set up

| File | What it does |
|---|---|
| `CLAUDE.md` | Commands, layout and rules Claude reads at the start of every session. |
| `.claude/rules/*.md` | Topic rules. `backend.md` loads for `backend/**`, `frontend.md` for `frontend/**`. |
| `.claude/settings.json` | Shared permissions (allow, ask, deny), the Bash sandbox, and the hook registration. |
| `.claude/hooks/guard-*.sh` | Four safety hooks (below), sharing `_lib.sh`. `test-hooks.sh` tests them. |
| `.claude/skills/*/SKILL.md` | Team commands: `/backend-test`, `/review-diff`, `/db-migration`. |
| `.mcp.json` | Two MCP servers: `postgres` (read-only local DB) and `playwright` (browser). |

The `fastapi`, `sqlmodel` and `library-skills` skills came with the template. The first two are links into
`.venv`, so they work only after `uv sync`.

## Install and first run (about 15 minutes)

1. Install the tools: Claude Code (`claude --version`), Docker, `uv`, `bun`, and `jq`. For the sandbox on Linux:
   `sudo apt-get install bubblewrap socat`. On Ubuntu 24.04 and newer, also add the AppArmor profile from
   https://code.claude.com/docs/en/sandbox-troubleshooting.md#add-an-apparmor-profile-for-bubblewrap (needs sudo).
   Without it every sandboxed Bash command fails with `apply-seccomp: ... Permission denied` (seen in our test). The hooks are Bash scripts
   that need `bash` (3.2 or newer) and `jq`; they use no GNU-only tools. Tested on Linux; on Windows, use WSL.
   Without `jq`, every guarded tool call is blocked on purpose.
2. Clone the repo, then install and start the services:
   ```bash
   docker compose up -d --wait db mailpit
   cd backend && uv sync && uv run bash scripts/prestart.sh && cd ..
   bun install
   ```
3. Check the hooks on your machine: `bash .claude/hooks/test-hooks.sh`. The last line must be `ALL OK`.
4. Start `claude` in the repo root. Accept the folder trust prompt: the `allow` rules work only after that.
   Approve the two MCP servers when asked (or later with `/mcp`).
5. Optional, for the `postgres` MCP server (runs in Docker, read-only): create a read-only role in your local DB
   once, then export its URL in your shell profile, never in a file in the repo. Use `host.docker.internal`, not
   `localhost`: with `localhost` the server's start-up log prints the full URL, password included.
   ```bash
   docker compose exec -T db psql -U postgres -d app \
     -c "CREATE ROLE mcp_readonly LOGIN PASSWORD 'pick-a-local-password'; GRANT pg_read_all_data TO mcp_readonly;"
   export DATABASE_URI="postgresql://mcp_readonly:pick-a-local-password@host.docker.internal:5432/app"
   ```
   Without `DATABASE_URI`, the `postgres` server fails to start; everything else still works.
   Known issue (seen in testing): the postgres container does not always stop when a Claude Code session ends.
   Clean up with `docker ps --filter ancestor=crystaldba/postgres-mcp:0.3.0` and `docker stop <id>`.
6. Check: `claude mcp list` shows `postgres` and `playwright` as `Connected`. In a session, `/status` shows the
   project settings, and `/hooks` lists the four guard hooks.

## Daily use

- Ask for work as usual. Claude runs tests, lint and git commits without asking (the `allow` list), and asks
  you first for pushes, dependency changes, migrations and anything in the `ask` list.
- `/backend-test` or `/backend-test tests/api/routes/test_items.py` runs backend tests and summarises them.
- `/review-diff` reviews your branch against `master` before you open a PR. It never edits files.
- `/db-migration add priority to item` creates and checks an Alembic migration after you change
  `backend/app/models.py`. It stops on data-loss operations, and applying the migration asks you first.

## Three layers: sandbox, deny rules, hooks

1. **Bash sandbox** (`sandbox` in `settings.json`): Claude's shell commands can write only inside the repo (plus the
   uv, bun and npm caches) and reach only PyPI and npm. `Read` deny rules also stop sandboxed commands from reading
   `.env` and key files. `allowUnsandboxedCommands: false` means Claude cannot retry a command outside it.
2. **Deny rules** (`permissions.deny`): Read and Edit deny `.env*`, keys and credential files. For Grep, Glob and the
   Bash file commands Claude Code recognises (cat, head, tail, sed, tee) the Read rules apply only "best-effort"; in the
   docs' words, "In Bash, some commands can still read or change a denied file." (A `Grep(...)` rule matches nothing.)
3. **Hooks** (below): readable messages that catch common mistakes early.

The hooks catch accidents. The sandbox and the deny rules are the next layer. String parsing cannot cover every shell
trick, so never count on a hook alone. The official docs add: "Bash sandboxing isn't a security boundary." It covers
Bash only; Read, Edit and Write run outside it. For untrusted code, run Claude Code in a container or VM.

What runs outside the sandbox, on purpose:
- `docker compose up -d --wait db mailpit`, `docker compose ps` and `docker compose down` (exact commands, no
  wildcards). Docker cannot work inside the sandbox. They are in the `ask` list, so you approve each one, because
  Docker can do anything on your machine.
- Hooks and MCP servers (Claude Code runs them itself).

Known gaps: on Linux a sandboxed command gets its own `localhost`, so backend tests and migrations cannot reach the
Postgres container from inside the sandbox (docs: sandbox-troubleshooting, "can't reach a server on localhost").
On macOS, `allowLocalBinding: true` covers it. On Linux, until that changes, run tests with the sandbox off for
your machine only: put `{"sandbox": {"enabled": false}}` in `.claude/settings.local.json` (git-ignored) and know
that only the hooks and deny rules guard Bash then.

## What the hooks block, and why

Each hook runs before a tool call (`PreToolUse`). It exits with code 2 to block, and Claude sees the reason.
If a hook cannot read its input or `jq` is missing, it blocks (fails closed).

| Hook | Blocks | Why |
|---|---|---|
| `guard-push.sh` | `git push` to `master`/`main` (`HEAD:master`, `+master`, `--all`), and a plain `git push` while on `master` | All changes reach `master` through a reviewed PR. |
| `guard-secrets.sh` | Reading, editing, grepping or naming in a shell command: `.env`, `.env.*` (not `.env.example`), `*.pem`, `*.key`, SSH keys, `credentials.json`, `.netrc`, `.pgpass`, `.npmrc` | Secret values must not enter the chat, logs or commits. |
| `guard-destructive.sh` | `rm -rf` outside the repo (or with a variable, `~`, or a wildcard at repo level such as `rm -rf *`; `rm -rf frontend/dist/*` is allowed), `git reset --hard`, `git clean -f`, any force-push, `docker compose down -v`, `docker volume rm/prune`, `docker system prune` | These lose work or the local DB with no undo. |
| `guard-generated.sh` | Edits to `frontend/src/client/**` and `frontend/src/routeTree.gen.ts` | They are generated; hand edits are overwritten. |

`guard-destructive.sh` also blocks `git diff/log/show` with `--output`, `--ext-diff` or `--no-index` (they write
files or read outside the repo).

The hooks understand quotes, `&&`, `;`, `&`, pipes, newlines, `$(...)`, `cd dir &&`, `git -C dir`, and wrappers
such as `env`, `sudo`, `nohup`, `time`, `xargs` and `bash -c "..."`. A wildcard that could match a secret
(`cat .e*`) is blocked too.

Limits, so nobody over-trusts them: **the hooks guard against accidents, not against a determined attacker.**
They read the command text. A command hidden in a script file, built from variables (`f=.e; cat ${f}nv`), run by
`find -exec`/`-delete`, `python -c` or `eval`, or a secret reached by an indirect route (for example `grep -r` over
the whole repo in a shell) is not caught. Parsing limits we know of and leave to the sandbox: options of
`xargs -e/-l`, `env -S/-C` and `sudo -D` that take a value are not all understood. The `deny` rules in `settings.json` are a second layer, and code review is
the third. For hard isolation, use a container or VM; the hooks are guard rails, not isolation.

## Add or change a rule

- A permission: edit `permissions` in `.claude/settings.json`. Use exact commands (`Bash(bun run lint)`) or a
  narrow prefix (`Bash(git log *)`); never a broad one like `Bash(uv run *)`. Order is deny, then ask, then allow.
  The one allowed test command is `uv run --directory backend bash scripts/test.sh`; the root `scripts/test.sh` runs
  `docker compose down -v` and deletes the DB volume, so it stays in the `ask` list.
- Just for you: put it in `.claude/settings.local.json` (git-ignored).
- A hook rule: edit the `guard-*.sh` script, add a `check` line for it in `test-hooks.sh`, and run
  `bash .claude/hooks/test-hooks.sh` until it prints `ALL OK`. Commit both files in one PR.
- A coding rule: add a line to the matching `.claude/rules/*.md` file. Keep `CLAUDE.md` under about 150 lines.
- A skill: create `.claude/skills/<name>/SKILL.md` with `name` and `description` frontmatter. It becomes `/<name>`.

## After a Claude Code update

1. `claude --version`, then read the changelog entries for hooks, permissions, skills and MCP.
2. `bash .claude/hooks/test-hooks.sh` must print `ALL OK`. In a session, `/sandbox` and `/status` must not show
   `Sandbox not running`.
3. In a session, try one blocked action (for example ask Claude to `git push origin master`); it must be blocked
   with a `[team-guard:push]` message.
4. `claude mcp list` still shows both servers `Connected`.
5. Bump the pinned MCP versions in `.mcp.json` (`crystaldba/postgres-mcp:0.3.0@sha256:...`, `@playwright/mcp@0.0.88`) on purpose,
   in a PR, after reading their release notes.

## Who to ask

The team lead owns this setup. Changes to `.claude/` and `.mcp.json` go through a normal PR with one reviewer.
