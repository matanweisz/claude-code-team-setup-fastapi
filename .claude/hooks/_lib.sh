# shellcheck shell=bash
# Shared by the guard-*.sh hooks (sourced, not run). Plain bash 3.2+, no GNU-only tools, so it also runs on macOS.
# These hooks guard against accidents. They read command text, so a determined attacker can still get around them.

# fail <message>: block the tool call (exit 2); Claude sees the message.
fail() {
  echo "[team-guard:$GUARD] $1" >&2
  exit 2
}

# Read the hook input once; fail closed when jq is missing or the input is not JSON.
command -v jq >/dev/null 2>&1 || fail "jq is not installed, so the hook cannot check this call. Install jq (see claude-code-handbook.md)."
HOOK_INPUT=$(cat)
jq -e 'type == "object"' >/dev/null 2>&1 <<<"$HOOK_INPUT" || fail "could not read the hook input."
jget() { jq -r "$1 // empty" <<<"$HOOK_INPUT"; }
HOOK_CWD=$(jget .cwd)
HOOK_CWD=${HOOK_CWD:-$PWD}

# normpath <path> <base>: absolute path with . and .. resolved (no filesystem access).
normpath() {
  local p=$1 out="" seg
  [[ $p == /* ]] || p=$2/$p
  local IFS=/
  for seg in $p; do
    case $seg in
      '' | .) ;;
      ..) out=${out%/*} ;;
      *) out=$out/$seg ;;
    esac
  done
  echo "${out:-/}"
}

# physpath <path> <base>: absolute physical path (symlinks resolved), like `realpath -m`. Uses realpath -m where
# it exists (Linux); otherwise resolves the longest existing prefix with `cd -P` (macOS).
physpath() {
  local p rest="" d
  if realpath -m / >/dev/null 2>&1; then
    [[ $1 == /* ]] && p=$1 || p=$2/$1
    realpath -m -- "$p" # resolves each symlink before applying ..
    return
  fi
  p=$(normpath "$1" "$2") # shortcut: macOS fallback applies .. before symlinks; install coreutils for realpath -m
  while [[ $p != / && ! -e $p && ! -L $p ]]; do
    rest=/${p##*/}$rest
    p=${p%/*}
    p=${p:-/}
  done
  if [[ -d $p ]]; then d=$(cd -P -- "$p" 2>/dev/null && pwd -P) || d=$p; else d=$(cd -P -- "${p%/*}/" 2>/dev/null && pwd -P)/${p##*/}; fi
  d=${d%/}$rest
  echo "${d:-/}"
}

# has_brace_expansion <word>: true for {a,b} or {a..b}
has_brace_expansion() { [[ $1 =~ \{[^{}]*(,|\.\.)[^{}]*\} ]]; }

# has_ansi_c_quote <command>: $'...' or $"..." quoting, which simple_commands cannot decode
has_ansi_c_quote() { [[ $1 == *"\$'"* || $1 == *'$"'* ]]; }

# simple_commands <command>: print one simple command per line. Splits on ; & | && || newlines, $( ` ( ),
# removes quotes and backslashes, drops standalone { and } (command groups; ${VAR} and {a,b} stay in their word),
# and drops wrappers (VAR=x, env, command, exec, nohup, time, sudo, nice, timeout, stdbuf, xargs, bash/sh/zsh -c),
# including wrapper options that take a value (sudo -u x, timeout -s 9 5, nice -n 5, xargs -I {}), so
# `sudo -u x bash -c "rm -rf /x"` is checked as `rm -rf /x`. A command run through xargs gets the prefix XARGS,
# because its arguments arrive on stdin. A wrapper with no command after it prints __NOCMD__ (fail closed).
simple_commands() {
  local s=$1 c line xargs wrapped valopts
  local -a w
  # shellcheck disable=SC2016 # literal $( is a separator here
  for c in '$(' '`' '(' ')' ';' '&' '|'; do s=${s//"$c"/$'\n'}; done
  s=${s//\"/}
  s=${s//\'/}
  s=${s//\\/}
  while IFS= read -r line; do
    read -ra w <<<"$line"
    xargs="" wrapped=0
    while ((${#w[@]})); do
      case ${w[0]} in
        '{' | '}') w=("${w[@]:1}") ;;
        env | command | builtin | exec | nohup | time | sudo | nice | timeout | stdbuf | xargs)
          case ${w[0]} in
            sudo) valopts=' -u -g -h -p -C -D -r -t -U -T ' ;;
            timeout) valopts=' -s -k ' ;;
            nice) valopts=' -n ' ;;
            env) valopts=' -u -C -S ' ;;
            stdbuf) valopts=' -i -o -e ' ;;
            xargs) valopts=' -I -n -L -P -d -a -E -s -e -l ' ;;
            *) valopts=' ' ;;
          esac
          [[ ${w[0]} == xargs ]] && xargs="XARGS " || wrapped=1
          w=("${w[@]:1}")
          while ((${#w[@]})); do
            if [[ $valopts == *" ${w[0]} "* ]]; then
              w=("${w[@]:2}")
            elif [[ ${w[0]} == -* || ${w[0]} =~ ^[0-9.]+[smhd]?$ || ${w[0]} == '}' ]]; then
              w=("${w[@]:1}")
            else break; fi
          done
          ;;
        bash | sh | zsh | dash | ksh)
          if [[ ${w[1]:-} == -*c* ]]; then w=("${w[@]:2}"); else break; fi
          ;;
        [A-Za-z_]*=*) w=("${w[@]:1}") ;;
        *) break ;;
      esac
    done
    if ((${#w[@]})); then
      echo "$xargs${w[*]}"
    elif [[ $wrapped == 1 ]]; then
      echo "__NOCMD__"
    fi
  done <<<"$s"
}
