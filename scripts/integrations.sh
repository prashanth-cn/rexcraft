#!/usr/bin/env bash
# integrations.sh — per-agent skill, rules and plugin links; used by install.sh, uninstall.sh and `rexcraft settings`
# Usage: integrations.sh list | detect <agent> | install <agent> | remove <agent> | sync [agent...] | status [agent...]

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=lib.sh
. "$SCRIPT_DIR/lib.sh"

AGENT_KEYS="claude agy codex opencode pi omp copilot droid"

# adapter <agent>: set BIN DIR SKILL RULES RULES_SRC EXT KIND, or return 1 (EXT: the pi/omp extension link)
adapter() {
  RULES="" RULES_SRC="" EXT=""
  case "$1" in
    claude)
      BIN=claude DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}" SKILL="$DIR/skills/rexcraft"
      RULES="$DIR/rules/rexcraft.md" RULES_SRC="claude/rules/rexcraft.md" KIND=claude-plugin ;;
    agy) BIN=agy DIR="$HOME/.gemini" SKILL="$DIR/config/skills/rexcraft" KIND=agy-plugin ;;
    codex) BIN=codex DIR="${CODEX_HOME:-$HOME/.codex}" SKILL="$DIR/skills/rexcraft" KIND=codex-hooks ;;
    opencode) BIN=opencode DIR="${XDG_CONFIG_HOME:-$HOME/.config}/opencode" SKILL="$DIR/skills/rexcraft" KIND=none ;;
    pi) BIN=pi DIR="${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}" SKILL="$DIR/skills/rexcraft" EXT="$DIR/extensions/rexcraft.ts" KIND=none ;;
    omp)
      BIN=omp DIR="$HOME/.omp/agent" SKILL="$DIR/skills/rexcraft"
      RULES="$DIR/rules/rexcraft.md" RULES_SRC="rules/rexcraft.md" EXT="$DIR/extensions/rexcraft.ts" KIND=none ;;
    copilot) BIN=copilot DIR="$HOME/.copilot" SKILL="$DIR/skills/rexcraft" KIND=copilot-hooks ;;
    droid) BIN=droid DIR="$HOME/.factory" SKILL="$DIR/skills/rexcraft" KIND=droid-hooks ;;
    *) return 1 ;;
  esac
}

AGY_PLUGIN_LINK="$HOME/.gemini/config/plugins/rexcraft"
EXT_SRC="integrations/pi/rexcraft.ts"

hook_cmd() { printf "'%s/bin/rexcraft-hook' %s session-start" "$REPO_DIR" "$1"; }

# copilot_hook_file: our own file in copilot's hooks folder; ours only when it names rexcraft-hook
copilot_hook_file() { printf '%s/hooks/rexcraft.json' "$DIR"; }
copilot_hook_ours() { [ -e "$(copilot_hook_file)" ] && grep -q 'rexcraft-hook' "$(copilot_hook_file)" 2>/dev/null; }
copilot_hook_write() {
  local f tmp
  f="$(copilot_hook_file)"
  copilot_hook_ours || ! [ -e "$f" ] || { echo "Error: $f exists and is not rexcraft's; move it away first" >&2; return 1; }
  mkdir -p "$(dirname "$f")" || return 1
  tmp="$(mktemp "$f.XXXXXX")" || return 1
  jq -n --arg c "$(hook_cmd copilot)" '{version: 1, hooks: {sessionStart: [{type: "command", bash: $c, timeoutSec: 5}]}}' > "$tmp" &&
    mv -f "$tmp" "$f" || { rm -f "$tmp"; return 1; }
}

# codex_hook_index: position of our entry in hooks.json SessionStart (codex keys its approval by it)
codex_hook_index() {
  jq -r '[.hooks.SessionStart[]? | any(.hooks[]?; (.command // "") | contains("rexcraft-hook"))] | index(true) // empty' "$DIR/hooks.json" 2>/dev/null
}

codex_hook_approved() {
  local i
  i="$(codex_hook_index)"
  [ -n "$i" ] && grep -qF "\"$DIR/hooks.json:session_start:$i:0\"" "$DIR/config.toml" 2>/dev/null
}

default_agents() {
  local line c out=""
  line="$(sed -n 's/^-- components: *//p' "$(cfg_file)" 2>/dev/null | head -1 | tr ',' ' ')"
  for c in $line; do case " $AGENT_KEYS " in *" $c "*) out="$out $c" ;; esac; done
  printf '%s' "${out# }"
}

panes_on() { # <agent>: fail only when panes is false
  [ "$("$REPO_DIR/bin/rexcraft-cfg" "agents.$1.panes")" != "false" ]
}

cmd_install() {
  local had
  adapter "$1" || { echo "Error: unknown agent '$1'" >&2; return 2; }
  case "$KIND" in
    claude-plugin)
      chmod +x "$REPO_DIR"/bin/* 2>/dev/null || true
      if command -v claude >/dev/null 2>&1; then
        claude plugin marketplace remove rexcraft >/dev/null 2>&1 </dev/null || true
        claude plugin marketplace add "$REPO_DIR" </dev/null && claude plugin install rexcraft-panes@rexcraft </dev/null ||
          echo "warn: could not install the rexcraft-panes Claude Code plugin" >&2
      else
        echo "warn: claude not found; skipped the rexcraft-panes plugin" >&2
      fi ;;
    agy-plugin) safe_link "$REPO_DIR/agy-plugin" "$AGY_PLUGIN_LINK" ;;
    codex-hooks)
      case "$REPO_DIR" in *"'"*) echo "Error: $REPO_DIR contains a quote; the codex hook cannot be installed" >&2; return 1 ;; esac
      had="$(json_hook_count "$DIR/hooks.json" "$(hook_cmd codex)")"
      json_hook_add "$DIR/hooks.json" SessionStart "$(hook_cmd codex)" || return 1
      echo "ok: $DIR/hooks.json"
      [ "$had" = 1 ] && codex_hook_approved || echo "codex: run /hooks inside Codex once and approve the rexcraft hook" ;;
    copilot-hooks)
      case "$REPO_DIR" in *"'"*) echo "Error: $REPO_DIR contains a quote; the copilot hook cannot be installed" >&2; return 1 ;; esac
      copilot_hook_write || return 1
      echo "ok: $(copilot_hook_file)" ;;
    droid-hooks)
      case "$REPO_DIR" in *"'"*) echo "Error: $REPO_DIR contains a quote; the droid hook cannot be installed" >&2; return 1 ;; esac
      json_hook_add "$DIR/settings.json" SessionStart "$(hook_cmd droid)" || return 1
      echo "ok: $DIR/settings.json" ;;
  esac
  if [ -n "$EXT" ]; then safe_link "$REPO_DIR/$EXT_SRC" "$EXT" || return 1; fi
  cmd_sync "$1"
}

cmd_remove() {
  adapter "$1" || { echo "Error: unknown agent '$1'" >&2; return 2; }
  unlink_ours "$SKILL"
  [ -z "$RULES" ] || unlink_ours "$RULES"
  [ -z "$EXT" ] || unlink_ours "$EXT"
  case "$KIND" in
    claude-plugin)
      if command -v claude >/dev/null 2>&1; then
        claude plugin uninstall rexcraft-panes@rexcraft </dev/null >/dev/null 2>&1 || true
        claude plugin marketplace remove rexcraft </dev/null >/dev/null 2>&1 || true
      fi ;;
    agy-plugin) unlink_ours "$AGY_PLUGIN_LINK" ;;
    codex-hooks) if [ "$(json_hook_count "$DIR/hooks.json")" != 0 ]; then json_hook_remove "$DIR/hooks.json" && echo "removed: rexcraft hook from $DIR/hooks.json"; fi ;;
    copilot-hooks) if copilot_hook_ours; then rm -f "$(copilot_hook_file)" && echo "removed: $(copilot_hook_file)"; fi ;;
    droid-hooks) if [ "$(json_hook_count "$DIR/settings.json")" != 0 ]; then json_hook_remove "$DIR/settings.json" && echo "removed: rexcraft hook from $DIR/settings.json"; fi ;;
  esac
}

cmd_sync() {
  local a rc=0
  # shellcheck disable=SC2046
  [ $# -gt 0 ] || set -- $(default_agents)
  for a in "$@"; do
    adapter "$a" || { echo "Error: unknown agent '$a'" >&2; return 2; }
    if panes_on "$a"; then
      safe_link "$REPO_DIR/skill/rexcraft" "$SKILL" || rc=1
      [ -z "$RULES" ] || safe_link "$REPO_DIR/$RULES_SRC" "$RULES" || rc=1
    else
      unlink_ours "$SKILL"
      [ -z "$RULES" ] || unlink_ours "$RULES"
    fi
  done
  return "$rc"
}

link_state() { # <agent> <item> <link> <want>: print ok|off|missing
  if [ -L "$3" ] && [ "$(readlink "$3")" = "$4" ] && [ -e "$3" ]; then s=ok
  elif [ ! -e "$3" ] && [ ! -L "$3" ] && [ "$NOPANES" = 1 ]; then s=off
  else s=missing; fi
  echo "$s $1 $2"
}

cmd_status() {
  local a s NOPANES
  [ $# -gt 0 ] || set -- $AGENT_KEYS
  for a in "$@"; do
    adapter "$a" || { echo "Error: unknown agent '$a'" >&2; return 2; }
    NOPANES=0; panes_on "$a" || NOPANES=1
    link_state "$a" skill "$SKILL" "$REPO_DIR/skill/rexcraft"
    [ -z "$RULES" ] || link_state "$a" rules "$RULES" "$REPO_DIR/$RULES_SRC"
    if [ -n "$EXT" ]; then
      NOPANES=0
      link_state "$a" extension "$EXT" "$REPO_DIR/$EXT_SRC"
    fi
    if [ "$KIND" = agy-plugin ]; then
      NOPANES=0
      link_state "$a" plugin "$AGY_PLUGIN_LINK" "$REPO_DIR/agy-plugin"
    fi
    if [ "$KIND" = copilot-hooks ]; then
      if copilot_hook_ours && [ "$(jq -r '.hooks.sessionStart[0].bash // empty' "$(copilot_hook_file)" 2>/dev/null)" = "$(hook_cmd copilot)" ]; then echo "ok $a hook"; else echo "missing $a hook"; fi
    fi
    if [ "$KIND" = droid-hooks ]; then
      if [ "$(json_hook_count "$DIR/settings.json" "$(hook_cmd droid)")" = 1 ]; then echo "ok $a hook"; else echo "missing $a hook"; fi
    fi
    if [ "$KIND" = codex-hooks ]; then
      if [ "$(json_hook_count "$DIR/hooks.json" "$(hook_cmd codex)")" = 1 ]; then
        echo "ok $a hook"
        if codex_hook_approved; then echo "found $a hook-approval"; else echo "missing $a hook-approval"; fi
      else
        echo "missing $a hook"
      fi
    fi
  done
  return 0
}

cmd="${1:-}"; [ $# -eq 0 ] || shift
case "$cmd" in
  list) for a in $AGENT_KEYS; do echo "$a"; done ;;
  detect) adapter "${1:-}" || exit 1; command -v "$BIN" >/dev/null 2>&1 || [ -d "$DIR" ] ;;
  install) [ $# -eq 1 ] || { sed -n '2,3p' "$0" >&2; exit 2; }; cmd_install "$1" ;;
  remove) [ $# -eq 1 ] || { sed -n '2,3p' "$0" >&2; exit 2; }; cmd_remove "$1" ;;
  sync) cmd_sync "$@" ;;
  status) cmd_status "$@" ;;
  *) sed -n '2,3p' "$0" >&2; exit 2 ;;
esac
