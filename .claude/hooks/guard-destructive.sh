#!/usr/bin/env bash
# PreToolUse hook (Bash): block commands that destroy work or data and cannot be undone:
# rm -rf outside the repo, git reset --hard, git clean -f, force-push, wiping the Docker DB volume,
# and git diff/log/show options that write files or run external programs.
# Exit 2 blocks the tool call; stderr is shown to Claude. Any failure to parse also blocks (fail closed).
set -u
export GUARD=destructive
# shellcheck source-path=SCRIPTDIR source=_lib.sh
. "${BASH_SOURCE[0]%/*}/_lib.sh" || { echo "[team-guard] cannot load _lib.sh" >&2; exit 2; }
cmd=$(jget .tool_input.command)
has_ansi_c_quote "$cmd" && fail "\$'...' quoting cannot be checked. Write the command with plain quotes."
cwd=$HOOK_CWD
repo=$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null || echo "${CLAUDE_PROJECT_DIR:-$cwd}")
repo=$(cd -P -- "$repo" && pwd -P) || fail "cannot resolve the repo path."

while IFS= read -r line; do
  read -ra t <<<"$line"
  [[ ${t[0]} == __NOCMD__ ]] && fail "a wrapper (sudo, env, timeout ...) with no command after it cannot be checked."
  via_xargs=0
  if [[ ${t[0]} == XARGS ]]; then
    via_xargs=1
    t=("${t[@]:1}")
  fi
  # follow `cd dir && ...` so relative rm targets resolve where they will really run
  if [[ ${t[0]} == cd ]]; then
    d=${t[1]:-'~'}
    if [[ $d == '~'* || $d == *'$'* || $d == -* ]]; then
      cwd=/unknown-dir # cannot resolve: later relative rm targets count as outside the repo
    else cwd=$(physpath "$d" "$cwd"); fi
    continue
  fi
  for w in "${t[@]}"; do
    has_brace_expansion "$w" && fail "brace expansion ('$w') cannot be checked. Write the paths or names out one by one."
  done
  # git and docker checks start at the first git/docker word, wherever it is
  g=-1 k=-1 i=0
  for w in "${t[@]}"; do
    [[ $g -lt 0 && ($w == git || $w == */git) ]] && g=$i
    [[ $k -lt 0 && ($w == docker || $w == */docker) ]] && k=$i
    i=$((i + 1))
  done

  if [[ $g -ge 0 ]]; then
    s=" ${t[*]:g} "
    [[ $s =~ \ reset\ .*--hard\  ]] && fail "git reset --hard throws away uncommitted work. Use 'git stash' or ask the developer."
    [[ $s =~ \ clean\  && ($s =~ \ -[a-zA-Z]*f || $s =~ \ --force) ]] && fail "git clean -f deletes untracked files for good. Ask the developer to run it."
    if [[ $s =~ \ push\  ]]; then
      [[ $s =~ \ (-f|--force|--force-with-lease[^\ ]*|--force-if-includes)\  || $s =~ \ -[a-zA-Z]*f[a-zA-Z]*\  || $s =~ \ \+[^\ ]+ ]] \
        && fail "force-push rewrites shared history. Push a new commit instead, or ask the developer."
    fi
    if [[ $s =~ \ (diff|log|show|format-patch)\  ]]; then
      [[ $s =~ \ --output || $s =~ \ --ext-diff || $s =~ \ --no-index || $s =~ \ (-o|--output-directory)\  ]] \
        && fail "git --output/--ext-diff/--no-index can write files or read outside the repo. Use plain 'git diff' or 'git log'."
    fi
  fi

  # Docker: wiping the Postgres volume (app-db-data) loses the local database
  [[ $k -ge 0 ]] && s=" ${t[*]:k} "
  [[ $k -ge 0 && $s =~ \ compose\ .*down\ .*(-v|--volumes)\  ]] && fail "docker compose down -v deletes the database volume. Use 'docker compose down' (no -v), or ask the developer."
  [[ $k -ge 0 && $s =~ \ (volume\ +(rm|prune)|system\ +prune)\  ]] && fail "this deletes Docker volumes or data. Ask the developer to run it."

  # rm with both recursive and force flags: every target must resolve inside the repo
  if [[ ${t[0]} == rm || ${t[0]} == */rm ]]; then
    rec=0 force=0 targets=()
    for w in "${t[@]:1}"; do
      case $w in
        --recursive) rec=1 ;;
        --force) force=1 ;;
        --*) ;;
        -*)
          [[ $w == *[rR]* ]] && rec=1
          [[ $w == *f* ]] && force=1
          ;;
        *) targets+=("$w") ;;
      esac
    done
    if [[ $rec == 1 && $force == 1 ]]; then
      [[ $via_xargs == 1 || ${#targets[@]} -eq 0 ]] && fail "rm -rf with targets from xargs or stdin cannot be checked. Use literal paths inside the repo."
      for p in "${targets[@]}"; do
        has_brace_expansion "$p" && fail "rm -rf on '$p' uses brace expansion, which cannot be checked. List the paths one by one."
        [[ $p == *'$'* || $p == '~'* ]] && fail "rm -rf on '$p' cannot be checked (variable or ~). Use a literal path inside the repo."
        if [[ $p == *[\*\?\[]* ]]; then
          # wildcard: check the folder before the first wildcard; it must be inside the repo, not the repo itself
          pre=${p%%[\*\?\[]*}
          [[ $pre == */* ]] && pre=${pre%/*} || pre=.
          abs=$(physpath "$pre" "$cwd")
          [[ $abs == "$repo" || $abs != "$repo"/* ]] && fail "rm -rf '$p' could delete files outside a subfolder of this repo. Use a narrower path."
        fi
        abs=$(physpath "$p" "$cwd")
        [[ $abs == "$repo" || $abs != "$repo"/* ]] && fail "rm -rf '$p' is outside this repo (or is the repo itself). Only delete paths inside the repo."
        [[ $abs == "$repo"/.git || $abs == "$repo"/.git/* ]] && fail "rm -rf on .git would destroy the repo history."
      done
    fi
  fi
done < <(simple_commands "$cmd")
exit 0
