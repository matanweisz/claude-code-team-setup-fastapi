#!/usr/bin/env bash
# PreToolUse hook (Read|Edit|Write|Grep|Bash): block access to secret files.
# Covers .env files (except .env.example/.sample/.template), private keys and credential files.
# Bash: every word of every simple command is checked, after removing quotes and backslashes; a word with a
# wildcard is blocked if it could match a secret name or if it matches a secret file on disk.
# File tools: file_path / path / glob are checked.
# Exit 2 blocks the tool call; stderr is shown to Claude. Any failure to parse also blocks (fail closed).
set -u
export GUARD=secrets
# shellcheck source-path=SCRIPTDIR source=_lib.sh
. "${BASH_SOURCE[0]%/*}/_lib.sh" || { echo "[team-guard] cannot load _lib.sh" >&2; exit 2; }
tool=$(jget .tool_name)

# names a wildcard is tested against (one example of each secret kind)
SAMPLES=".env .env.local .env.production app.env server.pem server.key cert.p12 cert.pfx store.jks app.keystore
id_rsa id_ed25519 id_ecdsa id_dsa credentials.json .netrc .pgpass .npmrc .pypirc secrets.json secrets.yaml app.secret"

is_secret_name() {
  case $1 in
    .env.example | .env.sample | .env.template | *.pub) return 1 ;;
    .env | .env.* | *.env) return 0 ;;
    *.pem | *.key | *.p12 | *.pfx | *.jks | *.keystore) return 0 ;;
    id_rsa* | id_ed25519* | id_ecdsa* | id_dsa*) return 0 ;;
    credentials.json | .netrc | .pgpass | .npmrc | .pypirc | secrets.* | *.secret) return 0 ;;
  esac
  return 1
}

# is_secret <word>: the word names a secret file, or is a wildcard or brace expansion that could match one
is_secret() {
  local b=${1##*/} lit n f pre alts rest
  if has_brace_expansion "$1"; then
    # expand one {a,b,c} group and test each result; ranges {a..b} and nested braces are blocked (fail closed)
    [[ $1 =~ \{[^{}]*\.\.[^{}]*\} ]] && return 0
    pre=${1%%\{*}
    rest=${1#*\{}
    alts=${rest%%\}*}
    rest=${rest#*\}}
    [[ $pre$rest == *[{}]* ]] && return 0
    while IFS= read -r n; do is_secret "$pre$n$rest" && return 0; done <<<"${alts//,/$'\n'}"
    return 1
  fi
  [[ -z $b ]] && return 1
  if [[ $b != *[\*\?\[]* ]]; then
    is_secret_name "$b"
    return
  fi
  # wildcard, part 1: could it match a secret name? Only when it has 2+ literal characters, so `*` or `*.*`
  # alone are left to part 2. Like the shell, a pattern not starting with a dot does not match dotfiles.
  lit=${b//[\*\?]/}
  lit=${lit//\[*\]/}
  if ((${#lit} >= 2)); then
    for n in $SAMPLES; do
      [[ $n == .* && $b != .* ]] && continue
      # shellcheck disable=SC2053 # $b is meant as a pattern
      [[ $n == $b ]] && return 0
    done
  fi
  # wildcard, part 2: what it matches on disk right now
  while IFS= read -r f; do
    [[ -n $f ]] && is_secret_name "${f##*/}" && return 0
  done < <(cd "$HOOK_CWD" 2>/dev/null && compgen -G "$1")
  return 1
}

if [[ $tool == Bash ]]; then
  cmd=$(jget .tool_input.command)
  has_ansi_c_quote "$cmd" && fail "\$'...' quoting cannot be checked for secret file names. Write the command with plain quotes."
  while IFS= read -r line; do
    read -ra words <<<"${line//[=<>]/ }"
    for w in "${words[@]}"; do
      [[ $w == XARGS ]] && continue
      is_secret "$w" && fail "'$w' looks like (or could match) a secret file. Claude may not read, print, copy or source it. Ask the developer for the value you need (never paste secrets into the chat)."
    done
  done < <(simple_commands "$cmd")
else
  for f in file_path path glob; do
    v=$(jget ".tool_input.$f")
    [[ -z $v ]] && continue
    is_secret "$v" && fail "'$v' looks like a secret file. Claude may not read or change it. Ask the developer instead."
  done
fi
exit 0
