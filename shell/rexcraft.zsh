# rexcraft.zsh — Rex Terminal shell helpers: PATH, completions, BROWSER, rstatus, rwrap, rhelp

typeset -gx REXCRAFT_DIR="${REXCRAFT_DIR:-${${(%):-%x}:A:h:h}}"

if [[ -n "${REX_BIN_DIR:-}" && ":$PATH:" != *":$REX_BIN_DIR:"* ]]; then
  export PATH="$REX_BIN_DIR:$PATH"
fi

rexcraft() { "$REXCRAFT_DIR/bin/rexcraft" "$@"; }

# runtime toggles come from the cache file, so a new shell never calls rex
_rexcraft_off() {
  local f="${TMPDIR:-/tmp}/rexcraft-panes-$(id -u)/runtime.json"
  [[ -r "$f" ]] && jq -e ".shell.$1 == false" "$f" >/dev/null 2>&1
}

[[ -n "${REX_BLOCK:-}" ]] && ! _rexcraft_off browser && export BROWSER="rex open"

if (( $+functions[compdef] )) && command -v rex >/dev/null 2>&1; then
  eval "$(rex completion zsh 2>/dev/null)" || true
fi

# rstatus <working|blocked|done|error|idle|clear> [message] [kind]
rstatus() {
  [[ -n "${REX_BLOCK:-}" ]] && { : > /dev/tty; } 2>/dev/null || return 0
  local state="${1:-clear}" msg="${2:-}" kind="${3:-}"
  case "$state" in
    working|blocked|done|error|idle|clear) ;;
    *) echo "usage: rstatus <working|blocked|done|error|idle|clear> [message] [kind]" >&2; return 2 ;;
  esac
  if [[ "$state" = clear ]]; then
    printf '\033]7501;state=clear\033\\' > /dev/tty
    return 0
  fi
  local body="state=${state}:app=shell"
  if [[ -n "$kind" && "$state" = blocked ]]; then
    [[ "$kind" =~ '^[a-z]+$' ]] || { echo "rstatus: kind must be lowercase letters" >&2; return 2; }
    body="${body}:kind=${kind}"
  fi
  if [[ -n "$msg" ]]; then
    msg=${msg//[[:cntrl:]]/ }
    body="${body}:msg=$(printf '%s' "$msg" | base64 | tr -d '\r\n')"
  fi
  printf '\033]7501;%s\033\\' "$body" > /dev/tty
}

# rwrap "Label" <command> [args...]: live status while a command runs
rwrap() {
  if [[ $# -lt 2 ]]; then
    echo "Usage: rwrap \"Label\" <command> [args...]" >&2
    return 2
  fi
  setopt local_options local_traps
  local label="$1" ec
  shift
  trap 'rstatus clear; return 130' INT
  trap 'rstatus clear; return 143' TERM
  rstatus working "$label"
  "$@"
  ec=$?
  if (( ec == 0 )); then
    rstatus done "Done: ${label}"
  else
    rstatus error "Failed (${ec}): ${label}"
  fi
  return $ec
}

if ! _rexcraft_off aliases; then
  alias rdo='rex do'
  alias rls='rex ls'
  alias ropen='rex open'
  alias rcap='rex capture --trim --unwrap'
fi
unfunction _rexcraft_off

rwatch() {
  [[ -n "${REX_BLOCK:-}" ]] || { echo "rwatch: run it inside a Rex pane" >&2; return 1; }
  rex events -s "$REX_BLOCK" "$@"
}

rhelp() {
  echo "=== rexcraft keys (your config) ==="
  rex do "$REXCRAFT_DIR/scripts/keytable.lua"
  echo
  echo "The help key (default Alt+Cmd+/) opens the help launcher. Also: rex keymap | rex actions | rwrap \"Label\" <cmd> | ropen <url|file> | rcap -b <id>"
}
