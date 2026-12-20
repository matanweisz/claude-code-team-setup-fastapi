#!/usr/bin/env bash
# PreToolUse hook (Bash): block `git push` to main/master, and pushes made while on main/master.
# Follows `cd dir &&` and `git -C dir` to find the branch that would really be pushed.
# Exit 2 blocks the tool call; stderr is shown to Claude. Any failure to parse also blocks (fail closed).
set -u
export GUARD=push
# shellcheck source-path=SCRIPTDIR source=_lib.sh
. "${BASH_SOURCE[0]%/*}/_lib.sh" || { echo "[team-guard] cannot load _lib.sh" >&2; exit 2; }
cmd=$(jget .tool_input.command)
cwd=$HOOK_CWD
protected='^\+?(refs/heads/)?(main|master)$'
has_ansi_c_quote "$cmd" && [[ $cmd == *push* ]] && fail "\$'...' quoting in a push command cannot be checked. Write the command with plain quotes."

while IFS= read -r line; do
  read -ra t <<<"$line"
  [[ ${t[0]} == __NOCMD__ ]] && fail "a wrapper (sudo, env, timeout ...) with no command after it cannot be checked."
  if [[ ${t[0]} == cd ]]; then
    d=${t[1]:-'~'}
    if [[ $d == '~'* || $d == *'$'* || $d == -* ]]; then cwd=/unknown-dir; else cwd=$(normpath "$d" "$cwd"); fi
    continue
  fi
  # parse from the first git word, wherever it is (xargs git ..., sudo -u x git ...)
  i=0
  while ((i < ${#t[@]})) && [[ ${t[i]} != git && ${t[i]} != */git ]]; do i=$((i + 1)); done
  ((i < ${#t[@]})) || continue

  # git global options before the subcommand; -C changes the repo
  dir=$cwd i=$((i + 1))
  while ((i < ${#t[@]})) && [[ ${t[i]} == -* ]]; do
    case ${t[i]} in
      -C)
        i=$((i + 1))
        dir=$(normpath "${t[i]:-.}" "$dir")
        ;;
      -c | --git-dir | --work-tree | --namespace) i=$((i + 1)) ;;
    esac
    i=$((i + 1))
  done
  [[ ${t[i]:-} == push ]] || continue

  args=()
  for w in "${t[@]:i+1}"; do
    [[ $w == --all || $w == --mirror ]] && fail "pushing all branches (--all/--mirror) also pushes main/master. Push your feature branch and open a PR."
    [[ $w == -* ]] || args+=("$w")
  done
  if [[ $dir == /unknown-dir ]]; then
    branch=unknown
  else
    branch=$(git -C "$dir" branch --show-current 2>/dev/null || echo unknown)
  fi
  on_protected=0
  [[ $branch =~ ^(main|master|unknown)$ ]] && on_protected=1

  # args[0] is the remote; the rest are refspecs (src:dst, or one name for both)
  refspecs=("${args[@]:1}")
  for r in "${refspecs[@]}"; do
    has_brace_expansion "$r" && fail "brace expansion in a push refspec ('$r') cannot be checked. Name the branch."
    dst=${r##*:}
    [[ $dst =~ $protected ]] && fail "pushing to '${BASH_REMATCH[2]}' is not allowed. Push a feature branch and open a pull request."
    src=${r%%:*}
    src=${src#+}
    [[ $r != *:* && ($src == HEAD || $src == @) && $on_protected == 1 ]] \
      && fail "the current branch is '$branch'; pushing HEAD would update it. Create a feature branch first."
  done
  if [[ ${#refspecs[@]} -eq 0 && $on_protected == 1 ]]; then
    fail "the current branch is '$branch'; a plain git push would update it. Create a feature branch first (git switch -c <name>)."
  fi
done < <(simple_commands "$cmd")
exit 0
