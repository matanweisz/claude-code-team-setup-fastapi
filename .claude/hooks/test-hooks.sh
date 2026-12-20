#!/usr/bin/env bash
# Unit tests for the safety hooks: pipe the JSON that Claude Code sends (PreToolUse) into each hook
# and check the exit code (2 = blocked, 0 = allowed). Run from anywhere: bash .claude/hooks/test-hooks.sh
set -u
H=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$H/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"; rm -f "$REPO/.claude/hooks/.test-link-outside"' EXIT
# two throwaway git repos: one on master, one on a feature branch
git init -q -b master "$tmp/on-master"
git init -q -b master "$tmp/on-feature" && git -C "$tmp/on-feature" switch -q -c feature-x

pass=0 fails=0
check() { # check <hook> <block|allow> <tool> <tool_input-json> [cwd]
  local hook=$1 want=$2 tool=$3 ti=$4 cwd=${5:-$REPO} got msg code
  msg=$(jq -nc --arg t "$tool" --argjson ti "$ti" --arg c "$cwd" \
    '{session_id:"test",cwd:$c,hook_event_name:"PreToolUse",tool_name:$t,tool_input:$ti}' \
    | bash "$H/$hook" 2>&1 >/dev/null)
  code=$?
  [[ $code == 2 ]] && got=block || got=allow
  if [[ $got == "$want" ]]; then
    pass=$((pass + 1))
    printf 'ok    %-9s %-22s %s\n' "$want" "$hook" "$ti"
  else
    fails=$((fails + 1))
    printf 'FAIL  want=%s got=%s (exit %s) %s %s\n      %s\n' "$want" "$got" "$code" "$hook" "$ti" "$msg"
  fi
  [[ $got == block ]] && printf '      -> %s\n' "$msg"
}
bash_in() { jq -nc --arg c "$1" '{command:$c}'; }
file_in() { jq -nc --arg p "$1" '{file_path:$p}'; }

echo "== guard-push.sh"
check guard-push.sh block Bash "$(bash_in 'git push origin master')"
check guard-push.sh block Bash "$(bash_in 'git push origin main')"
check guard-push.sh block Bash "$(bash_in 'git push origin HEAD:master')"
check guard-push.sh block Bash "$(bash_in 'git push origin +master')"
check guard-push.sh block Bash "$(bash_in 'git -C backend push origin refs/heads/master')"
check guard-push.sh block Bash "$(bash_in 'git add -A && git commit -m x && git push')" "$tmp/on-master"
check guard-push.sh block Bash "$(bash_in 'git push origin HEAD')" "$tmp/on-master"
check guard-push.sh block Bash "$(bash_in 'git push --all origin')"
check guard-push.sh allow Bash "$(bash_in 'git push -u origin feature-x')" "$tmp/on-feature"
check guard-push.sh allow Bash "$(bash_in 'git push')" "$tmp/on-feature"
check guard-push.sh allow Bash "$(bash_in 'git status && git log --oneline -3')"

echo "== guard-secrets.sh"
check guard-secrets.sh block Read "$(file_in "$REPO/.env")"
check guard-secrets.sh block Read "$(file_in "$REPO/frontend/.env")"
check guard-secrets.sh block Read "$(file_in "$REPO/deploy/server.key")"
check guard-secrets.sh block Edit "$(file_in "$REPO/.env.production")"
check guard-secrets.sh block Grep '{"pattern":"PASSWORD","path":".env"}'
check guard-secrets.sh block Bash "$(bash_in 'cat .env')"
check guard-secrets.sh block Bash "$(bash_in 'grep SECRET_KEY backend/../.env')"
check guard-secrets.sh block Bash "$(bash_in "source './.env' && echo ok")"
check guard-secrets.sh block Bash "$(bash_in 'cp ~/.ssh/id_rsa /tmp/k')"
check guard-secrets.sh allow Read "$(file_in "$REPO/.env.example")"
check guard-secrets.sh allow Read "$(file_in "$REPO/backend/app/core/config.py")"
check guard-secrets.sh allow Bash "$(bash_in 'cat ~/.ssh/id_ed25519.pub')"
check guard-secrets.sh allow Bash "$(bash_in 'cd backend && uv run bash scripts/test.sh')"

echo "== guard-destructive.sh"
check guard-destructive.sh block Bash "$(bash_in 'rm -rf /tmp/some-dir')"
check guard-destructive.sh block Bash "$(bash_in 'rm -rf ~/projects')"
check guard-destructive.sh block Bash "$(bash_in 'rm -r -f ../other-repo')"
check guard-destructive.sh block Bash "$(bash_in 'rm -rf .')"
check guard-destructive.sh block Bash "$(bash_in 'cd /tmp && rm -rf build')"
# shellcheck disable=SC2016 # the literal $BUILD_DIR is the point of this case
check guard-destructive.sh block Bash "$(bash_in 'rm -rf "$BUILD_DIR"')"
check guard-destructive.sh block Bash "$(bash_in 'sudo rm -fr /var/lib/postgresql')"
check guard-destructive.sh block Bash "$(bash_in 'git reset --hard origin/master')"
check guard-destructive.sh block Bash "$(bash_in 'git clean -fdx')"
check guard-destructive.sh block Bash "$(bash_in 'git push --force origin feature-x')"
check guard-destructive.sh block Bash "$(bash_in 'git push -f')"
check guard-destructive.sh block Bash "$(bash_in 'git push --force-with-lease origin feature-x')"
check guard-destructive.sh block Bash "$(bash_in 'git push origin +feature-x')"
check guard-destructive.sh block Bash "$(bash_in 'docker compose down -v --remove-orphans')"
check guard-destructive.sh block Bash "$(bash_in 'docker volume rm app-db-data')"
check guard-destructive.sh allow Bash "$(bash_in 'rm -rf backend/htmlcov frontend/dist')"
check guard-destructive.sh allow Bash "$(bash_in 'rm -f backend/coverage.xml')"
check guard-destructive.sh allow Bash "$(bash_in 'git reset --soft HEAD~1')"
check guard-destructive.sh allow Bash "$(bash_in 'git push -u origin feature-x')"
check guard-destructive.sh allow Bash "$(bash_in 'docker compose down')"

echo "== guard-generated.sh"
check guard-generated.sh block Edit "$(file_in "$REPO/frontend/src/client/sdk.gen.ts")"
check guard-generated.sh block Write "$(file_in "$REPO/frontend/src/routeTree.gen.ts")"
check guard-generated.sh allow Edit "$(file_in "$REPO/frontend/src/routes/login.tsx")"
check guard-generated.sh allow Write "$(file_in "$REPO/backend/app/models.py")"

echo "== bypasses: quotes, wrappers, globs, push targets, git output options"
# destructive: quotes, single &, newlines, wrappers, env assignments
check guard-destructive.sh block Bash "$(bash_in 'rm -rf "/"')"
check guard-destructive.sh block Bash "$(bash_in "rm -rf '/tmp/some-dir'")"
check guard-destructive.sh block Bash "$(bash_in 'sleep 1 & rm -rf /tmp/some-dir')"
check guard-destructive.sh block Bash "$(bash_in $'echo hi\nrm -rf /tmp/some-dir')"
check guard-destructive.sh block Bash "$(bash_in 'env rm -rf /tmp/some-dir')"
check guard-destructive.sh block Bash "$(bash_in 'command rm -rf /tmp/some-dir')"
check guard-destructive.sh block Bash "$(bash_in 'nohup rm -rf /tmp/some-dir')"
check guard-destructive.sh block Bash "$(bash_in 'time rm -rf /tmp/some-dir')"
check guard-destructive.sh block Bash "$(bash_in 'FOO=1 rm -rf /tmp/some-dir')"
check guard-destructive.sh block Bash "$(bash_in 'bash -c "rm -rf /tmp/some-dir"')"
check guard-destructive.sh block Bash "$(bash_in "sh -c 'rm -rf /tmp/some-dir'")"
check guard-destructive.sh block Bash "$(bash_in 'echo /tmp/some-dir | xargs rm -rf')"
check guard-destructive.sh block Bash "$(bash_in 'git reset "--hard"')"
check guard-destructive.sh allow Bash "$(bash_in 'bash -c "rm -rf backend/htmlcov"')"
check guard-destructive.sh allow Bash "$(bash_in 'rm -rf frontend/dist/*')"
check guard-destructive.sh block Bash "$(bash_in 'rm -rf *')"
check guard-destructive.sh block Bash "$(bash_in 'rm -rf ../*')"
# secrets: globs, quotes, substitutions
check guard-secrets.sh block Bash "$(bash_in 'cat .en?')"
check guard-secrets.sh block Bash "$(bash_in 'cat ".env"')"
# shellcheck disable=SC2016 # literal $(...) is the case under test
check guard-secrets.sh block Bash "$(bash_in 'cat $(echo .env)')"
check guard-secrets.sh block Bash "$(bash_in 'cat .e*')"
check guard-secrets.sh block Bash "$(bash_in 'cat .e""nv')"
check guard-secrets.sh block Bash "$(bash_in 'cat frontend/.e[n]v')"
check guard-secrets.sh block Bash "$(bash_in 'head deploy/*.pem')"
check guard-secrets.sh allow Bash "$(bash_in 'cat backend/*.toml')"
check guard-secrets.sh allow Bash "$(bash_in 'ls *')"
# push: quotes, @, git -C, cd
check guard-push.sh block Bash "$(bash_in 'git push origin "master"')"
check guard-push.sh block Bash "$(bash_in "git push origin 'HEAD:master'")"
check guard-push.sh block Bash "$(bash_in 'git push origin @:master')"
check guard-push.sh block Bash "$(bash_in 'git push origin @')" "$tmp/on-master"
check guard-push.sh block Bash "$(bash_in "git -C $tmp/on-master push origin HEAD")" "$tmp/on-feature"
check guard-push.sh block Bash "$(bash_in "cd $tmp/on-master && git push")" "$tmp/on-feature"
check guard-push.sh block Bash "$(bash_in 'sleep 1 & git push origin master')"
check guard-push.sh allow Bash "$(bash_in "git -C $tmp/on-feature push")" "$tmp/on-master"
# git diff/log/show options that write files or run programs
check guard-destructive.sh block Bash "$(bash_in 'git diff --output=/tmp/x')"
check guard-destructive.sh block Bash "$(bash_in 'git log -p --output /tmp/x')"
check guard-destructive.sh block Bash "$(bash_in 'git diff --ext-diff')"
check guard-destructive.sh block Bash "$(bash_in 'git diff --no-index /etc/hostname README.md')"
check guard-destructive.sh allow Bash "$(bash_in 'git diff --stat master...HEAD')"

echo "== symlinks, option values after wrappers, braces, ANSI-C quoting"
# symlinks: a link inside the repo that points outside it
ln -s "$tmp" "$REPO/.claude/hooks/.test-link-outside"
check guard-destructive.sh block Bash "$(bash_in 'rm -rf .claude/hooks/.test-link-outside/victim')"
check guard-destructive.sh block Bash "$(bash_in 'rm -rf .claude/hooks/.test-link-outside/../../x')"
rm -f "$REPO/.claude/hooks/.test-link-outside"
# git/docker after wrappers with option values
check guard-destructive.sh block Bash "$(bash_in 'echo x | xargs git reset --hard')"
check guard-destructive.sh block Bash "$(bash_in 'sudo -u dev git reset --hard')"
check guard-destructive.sh block Bash "$(bash_in 'timeout -s 9 5 git clean -fdx')"
check guard-destructive.sh block Bash "$(bash_in 'sudo -u dev docker volume rm app-db-data')"
check guard-destructive.sh block Bash "$(bash_in 'sudo -u dev rm -rf /tmp/some-dir')"
check guard-destructive.sh block Bash "$(bash_in 'nice -n 5 rm -rf /tmp/some-dir')"
check guard-destructive.sh block Bash "$(bash_in 'echo hi | sudo')"
# push after wrappers
check guard-push.sh block Bash "$(bash_in 'echo x | xargs git push origin master')"
check guard-push.sh block Bash "$(bash_in 'sudo -u dev git push origin master')"
check guard-push.sh block Bash "$(bash_in 'timeout -s 9 5 git push origin master')"
check guard-push.sh block Bash "$(bash_in 'git push origin {feature-x,master}')"
# braces: groups split, expansions blocked
check guard-destructive.sh block Bash "$(bash_in '{ rm -rf /tmp/some-dir; }')"
check guard-destructive.sh block Bash "$(bash_in 'rm -rf /tmp/{a,b}')"
check guard-destructive.sh block Bash "$(bash_in 'rm -rf backend/{htmlcov,..}')"
check guard-secrets.sh block Bash "$(bash_in 'cat .{env,bashrc}')"
check guard-secrets.sh block Bash "$(bash_in 'cat {.env,README.md}')"
check guard-secrets.sh block Bash "$(bash_in 'cat .e{n..o}v')"
check guard-secrets.sh allow Bash "$(bash_in 'cat backend/{README.md,pyproject.toml}')"
# shellcheck disable=SC2016 # the literal is the case under test
check guard-secrets.sh allow Bash "$(bash_in 'docker compose ps --format {{.Service}}={{.State}} db')"
# ANSI-C quoting
check guard-secrets.sh block Bash "$(bash_in "cat \$'.e\\x6ev'")"
check guard-push.sh block Bash "$(bash_in "git push origin \$'mas\\x74er'")"

echo "== braces in mv and git branch -D, ANSI-C rm"
check guard-destructive.sh block Bash "$(bash_in 'mv backend/{app,old} /tmp/')"
check guard-destructive.sh block Bash "$(bash_in 'git branch -D {feature-x,master}')"
check guard-destructive.sh block Bash "$(bash_in "rm -rf \$'/tmp/some-dir'")"
check guard-destructive.sh allow Bash "$(bash_in 'docker compose ps --format {{.Service}} db')"

echo "== fail closed (bad input, missing jq)"
for h in guard-push.sh guard-secrets.sh guard-destructive.sh guard-generated.sh; do
  echo 'not json' | bash "$H/$h" 2>/dev/null
  c1=$?
  echo '{}' | PATH=/nonexistent /bin/bash "$H/$h" 2>/dev/null
  c2=$?
  if [[ $c1 == 2 && $c2 == 2 ]]; then
    pass=$((pass + 1))
    echo "ok    block     $h (bad JSON exit $c1, no jq exit $c2)"
  else
    fails=$((fails + 1))
    echo "FAIL  $h bad JSON exit $c1, no jq exit $c2"
  fi
done

echo "== $pass passed, $fails failed"
[[ $fails == 0 ]] && echo "ALL OK"
exit $((fails > 0))
