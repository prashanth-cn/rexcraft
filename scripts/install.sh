#!/usr/bin/env bash
# install.sh — interactive, idempotent rexcraft installer; run via the root install.sh or directly
# Usage: install.sh [--yes] [--components=lua,shell,claude,agy,codex,opencode,pi,omp,copilot,droid,guardian,service] [--projects-dir <dir>]
#        [--agent <name>] [--agent-leader <key>] [--layout-leader <key>] [--no-reload]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=lib.sh
. "$SCRIPT_DIR/lib.sh"

AGENT_COMPS="claude agy codex opencode pi omp copilot droid"
ALL_COMPONENTS="lua shell $AGENT_COMPS guardian service"
AGENTS="agy agy_plan claude claude_plan codex opencode pi omp copilot droid shell"
CFG_BEGIN="-- >>> rexcraft installer >>>"
CFG_END="-- <<< rexcraft installer <<<"
INIT_BEGIN="-- >>> rexcraft >>>"
INIT_END="-- <<< rexcraft <<<"
ZSH_BEGIN="# >>> rexcraft >>>"
ZSH_END="# <<< rexcraft <<<"

YES=0
RELOAD=1
OPT_COMPONENTS="" OPT_PROJECTS="" OPT_AGENT="" OPT_AGENT_LEADER="" OPT_LAYOUT_LEADER=""

usage() { sed -n '2,4p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }
while [ $# -gt 0 ]; do
  case "$1" in
    --yes) YES=1 ;;
    --no-reload) RELOAD=0 ;;
    --components=*) OPT_COMPONENTS="${1#*=}" ;;
    --projects-dir|--agent|--agent-leader|--layout-leader)
      [ $# -ge 2 ] || { echo "Error: $1 needs a value" >&2; exit 2; }
      case "$1" in
        --projects-dir) OPT_PROJECTS="$2" ;;
        --agent) OPT_AGENT="$2" ;;
        --agent-leader) OPT_AGENT_LEADER="$2" ;;
        --layout-leader) OPT_LAYOUT_LEADER="$2" ;;
      esac
      shift ;;
    *) usage ;;
  esac
  shift
done

if [ "$YES" = 0 ] && ! { : < /dev/tty; } 2>/dev/null; then
  echo "Error: no terminal to ask questions on. Re-run with --yes to accept the defaults." >&2
  exit 1
fi

ask() { # <prompt> <default>: print the answer
  local ans
  if [ "$YES" = 1 ]; then printf '%s' "$2"; return 0; fi
  printf '%s [%s] ' "$1" "$2" > /dev/tty
  read -r ans < /dev/tty || ans=""
  printf '%s' "${ans:-$2}"
}

ask_yn() { # <prompt> <y|n>: succeed on yes
  local ans
  ans="$(ask "$1 (y/n)" "$2")"
  case "$ans" in y|Y|yes) return 0 ;; *) return 1 ;; esac
}

choose() { # <prompt> <default> <option...>: print the chosen option
  local prompt="$1" def="$2" i=1 o ans; shift 2
  [ "$YES" = 1 ] && { printf '%s' "$def"; return 0; }
  printf '%s\n' "$prompt" > /dev/tty
  for o in "$@"; do printf '  %d) %s%s\n' "$i" "$o" "$([ "$o" = "$def" ] && echo ' (default)')" > /dev/tty; i=$((i + 1)); done
  while :; do
    printf 'number or name [%s] ' "$def" > /dev/tty
    read -r ans < /dev/tty || ans=""
    ans="${ans:-$def}"
    case "$ans" in *[!0-9]*) ;; *) [ "$ans" -ge 1 ] && [ "$ans" -le "$#" ] && { eval "printf '%s' \"\${$ans}\""; return 0; } ;; esac
    for o in "$@"; do [ "$o" = "$ans" ] && { printf '%s' "$o"; return 0; }; done
    echo "not an option: $ans" > /dev/tty
  done
}

CFG="$(cfg_file)"
CONF_DIR="$(rex_conf_dir)"
REX_INIT="$CONF_DIR/init.lua"
OLD="$(block_read "$CFG" "$CFG_BEGIN" "$CFG_END")"
old_str() { printf '%s\n' "$OLD" | sed -n "s/^cfg\\.$1 = \"\\(.*\\)\"\$/\\1/p" | head -1 | sed 's/\\"/"/g; s/\\\\/\\/g'; }
old_leader() { printf '%s\n' "$OLD" | sed -n "s/^cfg\\.keys = .*leaders = {[^}]*$1 = \"\\([^\"]*\\)\".*/\\1/p" | head -1; }
has() { case " $1 " in *" $2 "*) return 0 ;; *) return 1 ;; esac; }
yn() { if "$@" >/dev/null 2>&1; then echo y; else echo n; fi; }

echo "==> rexcraft installer ($REPO_DIR)"
[ "$(uname -s)" = Darwin ] || { echo "Error: rexcraft supports macOS only." >&2; exit 1; }
need git "Install it: xcode-select --install"
need jq "Install it: brew install jq"
REX_BIN="$(find_rex)" || { echo "Install Rex Terminal from https://www.superlogical.com/rex" >&2; exit 1; }
need zsh "Install zsh to use the shell helpers" || true

OLD_COMPS="$(printf '%s\n' "$OLD" | sed -n 's/^-- components: *//p' | head -1 | tr ',' ' ')"
SUBAGENTS_WARN="warn: the subagents component is now part of claude; watch panes are a setting (rexcraft settings)"
if has "$OLD_COMPS" subagents; then
  OLD_COMPS="$(printf '%s' " $OLD_COMPS " | sed 's/ subagents / /; s/^ //; s/ $//')"
  echo "$SUBAGENTS_WARN" >&2
fi
if [ -n "$OPT_COMPONENTS" ]; then
  COMPS="lua $(printf '%s' "$OPT_COMPONENTS" | tr ',' ' ')"
  if has "$COMPS" subagents; then
    COMPS="$(printf '%s' " $COMPS " | sed 's/ subagents / /; s/^ //; s/ $//')"
    echo "$SUBAGENTS_WARN" >&2
  fi
else
  echo "Components (lua is required):"
  COMPS="lua"
  ITEMS=() PRE=""
  for c in shell $AGENT_COMPS guardian service; do
    if [ -n "$OLD_COMPS" ]; then d="$(yn has "$OLD_COMPS" "$c")"; else
      case "$c" in
        shell) d="$(yn command -v zsh)" ;;
        guardian) d=y ;;
        service) d=n ;;
        *) d="$(yn bash "$SCRIPT_DIR/integrations.sh" detect "$c")" ;;
      esac
    fi
    case "$c" in
      shell) q="zsh helpers (rstatus, rwrap, rhelp)" ;;
      guardian) q="guardian daemon (labels panes, tracks ports)" ;;
      service) q="guardian login service (launchd)" ;;
      *) q="$c: rexcraft skill and rules" ;;
    esac
    ITEMS+=("$c|$q")
    [ "$d" = y ] && PRE="$PRE${PRE:+,}$c"
  done
  if [ "$YES" = 0 ]; then
    PICKED="$(checklist "Components" "$PRE" "${ITEMS[@]}")" || exit 1
    COMPS="lua $PICKED"
  else
    for item in "${ITEMS[@]}"; do
      c="${item%%|*}"
      case ",$PRE," in *",$c,"*) d=y ;; *) d=n ;; esac
      ask_yn "  ${item#*|}" "$d" && COMPS="$COMPS $c"
    done
  fi
fi
for c in $COMPS; do has "$ALL_COMPONENTS" "$c" || { echo "Error: unknown component '$c'" >&2; exit 2; }; done
COMPS="$(for c in $ALL_COMPONENTS; do if has "$COMPS" "$c"; then printf "%s " "$c"; fi; done)"
COMPS="${COMPS% }"
if has "$COMPS" service && ! has "$COMPS" guardian; then COMPS="${COMPS/service/guardian service}"; fi
COMP_LINE="${COMPS// /,}"

d="${OPT_PROJECTS:-$(old_str projects_dir)}"
if [ -z "$d" ]; then if [ -d "$HOME/Projects" ]; then d="$HOME/Projects"; else d="$HOME"; fi; fi
PROJECTS="$(ask "Projects directory" "$d")"
case "$PROJECTS" in \~) PROJECTS="$HOME" ;; \~/*) PROJECTS="$HOME/${PROJECTS:2}" ;; esac

avail=""
for a in $AGENTS; do
  case "$a" in shell) avail="$avail shell" ;; *_plan) has "$avail" "${a%_plan}" && avail="$avail $a" ;; *) command -v "$a" >/dev/null 2>&1 && avail="$avail $a" ;; esac
done
d="${OPT_AGENT:-$(old_str default_agent)}"
{ [ -n "$d" ] && has "$avail" "$d"; } || { has "$avail" agy && d=agy || d="$(printf '%s' "$avail" | awk '{print $1}')"; }
if [ -n "$OPT_AGENT" ]; then
  has "$AGENTS" "$OPT_AGENT" || { echo "Error: unknown agent '$OPT_AGENT' (one of: $AGENTS)" >&2; exit 2; }
  AGENT="$OPT_AGENT"
else
  # shellcheck disable=SC2086
  AGENT="$(choose "Default agent:" "$d" $avail)"
fi

while :; do
  d="${OPT_AGENT_LEADER:-$(old_leader agent)}"
  AGENT_LEADER="$(ask "Agent leader key" "${d:-ctrl+space}")"
  d="${OPT_LAYOUT_LEADER:-$(old_leader layout)}"
  LAYOUT_LEADER="$(ask "Layout leader key" "${d:-alt+cmd+l}")"
  [ "$AGENT_LEADER" != "$LAYOUT_LEADER" ] && break
  echo "Error: the agent and layout leaders must differ (both are $AGENT_LEADER)" >&2
  [ "$YES" = 1 ] && exit 2
done

if [ "$AGENT_LEADER" = "ctrl+space" ] && is_macos; then
  HITS="$(defaults export com.apple.symbolichotkeys - 2>/dev/null | plutil -convert json -o - - 2>/dev/null |
    jq -r '[.AppleSymbolicHotKeys // {} | ("60","61") as $k | .[$k]? | select((.enabled == 1 or .enabled == true) and .value.parameters == [32,49,262144])] | length' 2>/dev/null || echo 0)"
  [ "${HITS:-0}" -gt 0 ] && echo "warn: a macOS input-source shortcut uses Ctrl+Space; turn it off in System Settings -> Keyboard -> Keyboard Shortcuts -> Input Sources" >&2
fi

SUBAGENTS_CFG="$(printf '%s\n' "$OLD" | grep '^cfg\.subagents = ' | head -1 || true)"
[ -z "$SUBAGENTS_CFG" ] || SUBAGENTS_CFG="
$SUBAGENTS_CFG"
GUARDIAN=false
has "$COMPS" guardian && GUARDIAN=true
echo ""
echo "Summary"
echo "  components:    $COMP_LINE"
echo "  projects dir:  $PROJECTS"
echo "  default agent: $AGENT"
echo "  leaders:       agent=$AGENT_LEADER layout=$LAYOUT_LEADER"
echo "  config file:   $CFG"
echo "  checkout:      $REPO_DIR"
ask_yn "Apply?" y || { echo "Aborted; nothing changed."; exit 1; }

echo "==> Applying"
chmod +x "$REPO_DIR"/scripts/*.sh "$REPO_DIR"/bin/rexcraft* "$REPO_DIR/agy-plugin/scripts/rex-bridge.sh" "$REPO_DIR/install.sh" 2>/dev/null || true

safe_link "$REPO_DIR/lua/rexcraft" "$CONF_DIR/rexcraft"
mkdir -p "$CONF_DIR"
block_write "$REX_INIT" "$INIT_BEGIN" "$INIT_END" '-- Managed by rexcraft/scripts/install.sh; run uninstall.sh to remove.
require("rexcraft").setup()'

if [ ! -f "$CFG" ]; then
  cfg_template "$CFG"
elif ! grep -qxF -- "$CFG_BEGIN" "$CFG"; then
  grep -qxF 'local cfg = {}' "$CFG" || { echo "Error: $CFG has no 'local cfg = {}' line; add the installer markers by hand" >&2; exit 1; }
  _rewrite "$CFG" -v b="$CFG_BEGIN" -v e="$CFG_END" '{ print } $0=="local cfg = {}" && !d { print b; print e; d=1 }'
fi
block_write "$CFG" "$CFG_BEGIN" "$CFG_END" "-- components: $COMP_LINE
cfg.repo_dir = $(lua_str "$REPO_DIR")
cfg.projects_dir = $(lua_str "$PROJECTS")
cfg.default_agent = $(lua_str "$AGENT")
cfg.keys = { leaders = { agent = $(lua_str "$AGENT_LEADER"), layout = $(lua_str "$LAYOUT_LEADER") } }
cfg.guardian = { enabled = $GUARDIAN }$SUBAGENTS_CFG"
echo "wrote: $CFG"

for c in $AGENT_COMPS; do
  if has "$COMPS" "$c"; then bash "$SCRIPT_DIR/integrations.sh" install "$c"
  elif has "$OLD_COMPS" "$c"; then bash "$SCRIPT_DIR/integrations.sh" remove "$c"; fi
done
if has "$COMPS" shell; then
  block_write "$HOME/.zshrc" "$ZSH_BEGIN" "$ZSH_END" "export REXCRAFT_DIR=$(printf '%q' "$REPO_DIR")
[ -f \"\$REXCRAFT_DIR/shell/rexcraft.zsh\" ] && source \"\$REXCRAFT_DIR/shell/rexcraft.zsh\""
elif has "$OLD_COMPS" shell; then
  block_remove "$HOME/.zshrc" "$ZSH_BEGIN" "$ZSH_END"
fi

echo "==> Checking Rex config"
if CHECK="$("$REX_BIN" config check "$REX_INIT" 2>&1)"; then
  echo "rex config check: ok"
else
  printf '%s\n' "$CHECK" >&2
  echo "Fix the error above, then run: rex config reload" >&2
fi

if [ "$RELOAD" = 1 ]; then
  "$REX_BIN" config reload || echo "warn: rex config reload failed" >&2
  if has "$COMPS" service; then
    "$SCRIPT_DIR/guardian-ctl.sh" install-service || echo "warn: guardian install-service failed" >&2
  elif has "$COMPS" guardian; then
    if has "$OLD_COMPS" service; then "$SCRIPT_DIR/guardian-ctl.sh" uninstall-service || true; fi
    "$SCRIPT_DIR/guardian-ctl.sh" restart || echo "warn: guardian restart failed" >&2
  else
    if has "$OLD_COMPS" service; then "$SCRIPT_DIR/guardian-ctl.sh" uninstall-service || true; fi
    if has "$OLD_COMPS" guardian; then "$SCRIPT_DIR/guardian-ctl.sh" stop || true; fi
  fi
  if has "$COMPS" claude; then
    echo "Claude Code: run 'rex skill status' and, if anything is stale, 'rex skill setup'."
  fi
fi

echo ""
echo "rexcraft installed. Run scripts/doctor.sh to verify."
