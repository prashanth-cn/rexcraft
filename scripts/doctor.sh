#!/usr/bin/env bash
# doctor.sh — read-only health check for rexcraft; exits 1 when any check FAILs

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=lib.sh
. "$SCRIPT_DIR/lib.sh"

FAILS=0
ok() { echo "[OK]   $*"; }
warn() { echo "[WARN] $*"; }
fail() { echo "[FAIL] $*"; FAILS=$((FAILS + 1)); }
info() { echo "[INFO] $*"; }

COMPONENTS="$(sed -n 's/^-- components: *//p' "$(cfg_file)" 2>/dev/null | head -1)"
has_comp() { [ -z "$COMPONENTS" ] || case ",$COMPONENTS," in *",$1,"*) return 0 ;; *) return 1 ;; esac; }

echo "=== rexcraft doctor ==="

echo "--- Required tools ---"
REX_BIN="$(find_rex 2>/dev/null || true)"
if [ -n "$REX_BIN" ]; then ok "rex: $REX_BIN"; else fail "rex not found; install Rex Terminal from https://www.superlogical.com/rex"; fi
command -v git >/dev/null 2>&1 && ok "git" || fail "git not found; install it: xcode-select --install"
command -v jq >/dev/null 2>&1 && ok "jq" || fail "jq not found; install it: brew install jq"
if [ -z "$REX_BIN" ] || ! command -v jq >/dev/null 2>&1; then
  echo "doctor: FAIL"
  exit 1
fi

echo "--- Optional tools ---"
command -v lazygit >/dev/null 2>&1 && ok "lazygit" || warn "lazygit not found (recommended): brew install lazygit"
command -v leaf >/dev/null 2>&1 && ok "leaf" || warn "leaf not found (optional viewer; falls back to less)"
for t in claude agy codex opencode pi omp copilot droid; do
  if [ -n "$(shell_path l "$t")" ]; then ok "$t"
  elif IP="$(shell_path i "$t")" && [ -n "$IP" ]; then warn "$t is only on your interactive shell PATH ($(dirname "$IP")); add it to ~/.zprofile so Rex panes and resume can start it"
  elif command -v "$t" >/dev/null 2>&1; then ok "$t"
  else warn "$t not found (optional; only needed to launch that agent)"; fi
done
if has_comp shell; then
  command -v zsh >/dev/null 2>&1 && ok "zsh" || warn "zsh not found; the shell helpers need it"
fi

echo "--- Rex config ---"
if OUT="$("$REX_BIN" config check 2>&1)"; then
  ok "rex config check"
else
  fail "rex config check failed:"
  printf '%s\n' "$OUT" | sed 's/^/       /'
fi

if is_macos; then
  HITS="$(defaults export com.apple.symbolichotkeys - 2>/dev/null | plutil -convert json -o - - 2>/dev/null |
    jq -r '[.AppleSymbolicHotKeys // {} | ("60","61") as $k | .[$k]? | select((.enabled == 1 or .enabled == true) and .value.parameters == [32,49,262144])] | length' 2>/dev/null || echo 0)"
  if [ "${HITS:-0}" -gt 0 ]; then
    warn "a macOS input-source shortcut uses Ctrl+Space, so the Ctrl+Space leader never reaches Rex"
    echo "       System Settings -> Keyboard -> Keyboard Shortcuts -> Input Sources: turn it off or rebind it."
  else
    ok "Ctrl+Space is free for the agent leader"
  fi
fi

for a in $(bash "$SCRIPT_DIR/integrations.sh" list); do
  has_comp "$a" || continue
  [ -n "$COMPONENTS" ] || bash "$SCRIPT_DIR/integrations.sh" detect "$a" || continue
  echo "--- $a ---"
  while read -r state _ item; do
    case "$state" in
      ok) case "$item" in hook*) ok "$a $item" ;; *) ok "$a $item link" ;; esac ;;
      found) info "$a hook-approval record found (hash not verified; approve again with /hooks after the repo moves)" ;;
      off) info "$a $item is off (agents.$a.panes is false)" ;;
      missing)
        case "$item" in
          hook-approval) warn "$a hook is not approved: run /hooks inside Codex once and approve the rexcraft hook" ;;
          hook) warn "$a hook entry missing (run scripts/install.sh)" ;;
          *) warn "$a $item link missing (run scripts/install.sh)" ;;
        esac ;;
      *) warn "$a $item link missing (run scripts/install.sh)" ;;
    esac
  done < <(bash "$SCRIPT_DIR/integrations.sh" status "$a")
  case "$a" in
    agy)
      [ -x "$REPO_DIR/agy-plugin/scripts/rex-bridge.sh" ] || warn "agy-plugin/scripts/rex-bridge.sh is not executable"
      if command -v agy >/dev/null 2>&1; then
        if agy plugin list 2>/dev/null | grep -q 'rexcraft (enabled'; then ok "agy plugin rexcraft is enabled"; else warn "agy plugin rexcraft is not enabled"; fi
      fi ;;
    claude)
      [ -x "$REPO_DIR/bin/rexcraft-pane" ] && [ -x "$REPO_DIR/bin/rexcraft-tail" ] && ok "bin/rexcraft-pane and bin/rexcraft-tail are executable" || warn "bin/rexcraft-pane or bin/rexcraft-tail is not executable"
      if command -v claude >/dev/null 2>&1; then
        if claude plugin list </dev/null 2>/dev/null | grep -q 'rexcraft-panes@rexcraft'; then ok "Claude Code plugin rexcraft-panes is installed"; else warn "Claude Code plugin rexcraft-panes is not installed (run scripts/install.sh)"; fi
      fi
      if STATUS="$("$REX_BIN" skill status --json 2>/dev/null)"; then
        STALE="$(printf '%s' "$STATUS" | jq -r '[.harnesses[]? | select(.id == "claude") | .items[]? | select(.state != "current")] | length' 2>/dev/null || echo 0)"
        SEEN="$(printf '%s' "$STATUS" | jq -r '[.harnesses[]? | select(.id == "claude")] | length' 2>/dev/null || echo 0)"
        if [ "$SEEN" = "0" ]; then
          info "Rex reports no Claude Code harness"
        elif [ "$STALE" = "0" ]; then
          ok "Rex's own Claude Code skill and SessionStart hook are current"
        else
          warn "Rex's Claude Code skill or hook is not current; run 'rex skill setup'"
        fi
      else
        info "rex skill status --json is not available; skipped"
      fi
      HOOKS="$(jq '[.hooks.SessionStart[]?.hooks[]?.command // empty | select(test("rex __internal session-start --agent claude"))] | length' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json" 2>/dev/null || echo 0)"
      if [ "$HOOKS" = "1" ]; then
        ok "settings.json has exactly one Rex SessionStart hook"
      else
        warn "settings.json has $HOOKS Rex SessionStart hooks (expected 1)"
      fi ;;
  esac
done

if has_comp guardian; then
  echo "--- Guardian ---"
  "$REPO_DIR/scripts/guardian-ctl.sh" status || true
fi

if has_comp shell; then
  echo "--- Shell ---"
  if grep -q ">>> rexcraft >>>" "$HOME/.zshrc" 2>/dev/null; then
    ok ".zshrc sources rexcraft.zsh"
  else
    warn ".zshrc does not source rexcraft.zsh yet"
  fi
fi

echo "--- Hosts ---"
"$REX_BIN" hosts --json 2>/dev/null | jq -r '"[INFO] \([.hosts[]?] | length) remote host(s): \([.hosts[]?.host.label] | join(", "))"' 2>/dev/null || info "rex hosts unavailable"

if [ "$FAILS" -gt 0 ]; then echo "doctor: FAIL ($FAILS)"; exit 1; fi
echo "doctor: OK"
