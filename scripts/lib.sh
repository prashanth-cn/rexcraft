#!/usr/bin/env bash
# lib.sh — shared helpers for rexcraft scripts; source it, nothing runs on load.
# Callers set REPO_DIR before safe_link and unlink_ours.

find_rex() {
  if [ -n "${REX_BIN_DIR:-}" ] && [ -x "${REX_BIN_DIR}/rex" ]; then
    printf '%s' "${REX_BIN_DIR}/rex"
    return 0
  fi
  if command -v rex >/dev/null 2>&1; then
    command -v rex
    return 0
  fi
  local mac_rex="$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
  if [ -x "$mac_rex" ]; then
    printf '%s' "$mac_rex"
    return 0
  fi
  echo "Error: rex binary not found" >&2
  return 1
}

# find_agent_pid <agent>: walk the ancestors of this shell to the process named <agent>
find_agent_pid() {
  local want="$1" pid="$$" i=0 comm
  while [ "$i" -lt 12 ] && [ "$pid" -gt 1 ]; do
    comm=$(ps -o comm= -p "$pid" 2>/dev/null | awk -F/ '{print $NF}')
    if [ "$comm" = "$want" ]; then
      printf '%s' "$pid"
      return 0
    fi
    pid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')
    [ -n "$pid" ] || break
    i=$((i + 1))
  done
  return 1
}

is_macos() { [ "$(uname -s)" = "Darwin" ]; }

# need <tool> <hint>
need() {
  command -v "$1" >/dev/null 2>&1 && return 0
  echo "Error: $1 not found. $2" >&2
  return 1
}

# sha256 [file...]: print only the hash(es)
sha256() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$@"; else shasum -a 256 "$@"; fi | awk '{print $1}'
}

# lua_str <text>: a quoted Lua string literal
lua_str() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\n'/\\n}"
  printf '"%s"' "$s"
}

rex_conf_dir() { printf '%s' "${XDG_CONFIG_HOME:-$HOME/.config}/rex"; }

cfg_file() { printf '%s' "${REXCRAFT_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/rexcraft/config.lua}"; }

# cfg_template <file>: write a new config file with the installer block and a return
cfg_template() {
  mkdir -p "$(dirname "$1")"
  printf 'local cfg = {}\n%s\n%s\n-- Your settings go below; see docs/settings.md "Configure".\nreturn cfg\n' \
    "-- >>> rexcraft installer >>>" "-- <<< rexcraft installer <<<" > "$1"
}

# Markers match whole lines only.
_block_has() { # file begin end
  [ -f "$1" ] && awk -v b="$2" '$0==b {f=1} END {exit !f}' "$1"
}

# _block_paired <file> <begin> <end>: true when every begin marker has a matching end marker after it
_block_paired() {
  [ -f "$1" ] || return 0
  awk -v b="$2" -v e="$3" '
    $0==b { if (in_b) exit 1; in_b=1; next }
    $0==e { if (in_b) in_b=0; next }
    END { exit (in_b ? 1 : 0) }' "$1"
}

# block_read <file> <begin> <end>: the lines between the markers
block_read() {
  [ -f "$1" ] || return 0
  awk -v b="$2" -v e="$3" 'p && $0==e {exit} p {print} !p && $0==b {p=1}' "$1"
}

# _rewrite <file> <awk args...>: run awk over file into a temp file in the same dir, then mv
# over it; the first rewrite keeps <file>.rexcraft.bak.
_rewrite() {
  local file="$1" tmp real; shift
  real="$(readlink -f "$file" 2>/dev/null || printf '%s' "$file")"
  mkdir -p "$(dirname "$real")" || return 1
  tmp="$(mktemp "$real.XXXXXX")" || return 1
  if [ -e "$real" ]; then
    [ -e "$real.rexcraft.bak" ] || cp -p "$real" "$real.rexcraft.bak"
    cp -p "$real" "$tmp"
    chmod u+w "$tmp" 2>/dev/null || true
    awk "$@" "$real" > "$tmp" || { rm -f "$tmp"; return 1; }
  else
    awk "$@" /dev/null > "$tmp" || { rm -f "$tmp"; return 1; }
  fi
  mv -f "$tmp" "$real"
}

# block_write <file> <begin> <end> <content>: write begin, content, end; replace in place or append
block_write() {
  local file="$1" b="$2" e="$3" content="$4"
  if [ -f "$file" ] && ! _block_paired "$file" "$b" "$e"; then
    echo "Error: $file has '$b' without a matching '$e' after it; fix it by hand" >&2
    return 1
  fi
  if _block_has "$file" "$b" "$e"; then
    BLOCK_BODY="$content" _rewrite "$file" -v b="$b" -v e="$e" '
      skip { if ($0==e) skip=0; next }
      $0==b { print; print ENVIRON["BLOCK_BODY"]; print e; skip=1; next }
      { print }'
  else
    BLOCK_BODY="$content" _rewrite "$file" -v b="$b" -v e="$e" '
      { print }
      END { print ""; print b; print ENVIRON["BLOCK_BODY"]; print e }'
  fi
}

# block_write_before <file> <begin> <end> <content> <anchor>: like block_write, but a new block goes
# (after a blank line) before the last line equal to <anchor>
block_write_before() {
  local file="$1" b="$2" e="$3" content="$4" anchor="$5" n
  if _block_has "$file" "$b" "$e"; then block_write "$file" "$b" "$e" "$content"; return; fi
  n="$(awk -v a="$anchor" '$0==a {n=NR} END {print n+0}' "$file" 2>/dev/null)"
  if [ "${n:-0}" -lt 1 ]; then
    echo "Error: $file has no '$anchor' line" >&2
    return 1
  fi
  BLOCK_BODY="$content" _rewrite "$file" -v b="$b" -v e="$e" -v n="$n" '
    NR==n { print ""; print b; print ENVIRON["BLOCK_BODY"]; print e }
    { print }'
}

# block_remove <file> <begin> <end>: drop the block and one empty line right before it
block_remove() {
  _block_has "$1" "$2" "$3" || return 0
  if ! _block_paired "$1" "$2" "$3"; then
    echo "Error: $1 has '$2' without a matching '$3' after it; fix it by hand" >&2
    return 1
  fi
  _rewrite "$1" -v b="$2" -v e="$3" '
    skip { if ($0==e) skip=0; next }
    $0==b { skip=1; held=0; next }
    { if (held) { print ""; held=0 }
      if ($0=="") { held=1; next }
      print }
    END { if (held) print "" }'
}

# jq helper for the hook functions below: drop our entries (commands naming rexcraft-hook) from a list of hook entries
_HOOK_STRIP='def strip: [.[] | if ((.hooks // []) | any((.command // "") | contains("rexcraft-hook"))) then (.hooks |= map(select((.command // "") | contains("rexcraft-hook") | not))) | select((.hooks | length) > 0) else . end];'

# _json_rewrite <file> <jq args...>: run jq over the file (or {}) into a temp file in the same dir, then mv;
# the first rewrite keeps <file>.rexcraft.bak. Prints nothing; fails without touching the file when jq fails.
_json_rewrite() {
  local file="$1" tmp real; shift
  real="$(readlink -f "$file" 2>/dev/null || printf '%s' "$file")"
  mkdir -p "$(dirname "$real")" || return 1
  tmp="$(mktemp "$real.XXXXXX")" || return 1
  if [ -e "$real" ]; then
    cp -p "$real" "$tmp"
    chmod u+w "$tmp" 2>/dev/null || true
    jq "$@" "$real" > "$tmp.new" || { rm -f "$tmp" "$tmp.new"; return 1; }
    [ -e "$real.rexcraft.bak" ] || cp -p "$real" "$real.rexcraft.bak"
  else
    printf '{}\n' | jq "$@" > "$tmp.new" || { rm -f "$tmp" "$tmp.new"; return 1; }
  fi
  cat "$tmp.new" > "$tmp" || { rm -f "$tmp" "$tmp.new"; return 1; }
  rm -f "$tmp.new"
  mv -f "$tmp" "$real"
}

# json_hook_add <file> <event> <command>: add one command hook entry for <event>, replacing any earlier rexcraft-hook entry;
# an identical entry already there is left in place so its position (and any approval keyed by it) stays
json_hook_add() {
  [ -e "$1" ] && jq -e --arg e "$2" --arg c "$3" "$_HOOK_STRIP"'
    [.hooks[]?[]?.hooks[]? | select((.command // "") | contains("rexcraft-hook"))] == [{type: "command", command: $c, timeout: 5}]
    and ([.hooks[$e][]?.hooks[]? | select((.command // "") | contains("rexcraft-hook"))] | length) == 1' "$1" >/dev/null 2>&1 && return 0
  _json_rewrite "$1" --arg e "$2" --arg c "$3" "$_HOOK_STRIP"'
    .hooks //= {} |
    (.hooks[$e] // []) as $cur |
    if ([$cur[].hooks[]? | select((.command // "") | contains("rexcraft-hook"))] | map(.command) == [$c]) then .
    else .hooks[$e] = ($cur | strip) + [{hooks: [{type: "command", command: $c, timeout: 5}]}] end'
}

# json_hook_remove <file>: drop every rexcraft-hook entry; delete the file when nothing else is left
json_hook_remove() {
  local real
  [ -e "$1" ] || return 0
  [ "$(json_hook_count "$1")" != 0 ] || return 0
  _json_rewrite "$1" "$_HOOK_STRIP"'
    if (.hooks | type) == "object" then
      .hooks |= with_entries(.value as $v | ($v | strip) as $s | if ($s | length) == 0 and ($v | length) > 0 then empty else .value = $s end)
      | if .hooks == {} then del(.hooks) else . end
    else . end' || return 1
  real="$(readlink -f "$1" 2>/dev/null || printf '%s' "$1")"
  [ ! -L "$1" ] && [ "$(jq -c . "$real" 2>/dev/null)" = '{}' ] && rm -f "$real"
  return 0
}

# json_hook_count <file> [<command>]: number of rexcraft-hook commands (only those equal to <command> when given)
json_hook_count() {
  [ -e "$1" ] || { echo 0; return 0; }
  jq --arg c "${2:-}" '[.hooks[]?[]?.hooks[]? | select((.command // "") | contains("rexcraft-hook")) | select($c == "" or .command == $c)] | length' "$1" 2>/dev/null || echo 0
}

# safe_link <src> <dst>
safe_link() {
  local src="$1" dst="$2" cur
  if [ -L "$dst" ]; then
    cur="$(readlink "$dst")"
    if [ "$cur" = "$src" ]; then echo "ok: $dst"; return 0; fi
    if [ -e "$dst" ]; then
      case "$cur" in
        "$REPO_DIR"/*) ;;
        *) echo "warn: $dst points to $cur, not rexcraft; skipped" >&2; return 0 ;;
      esac
    fi
  elif [ -e "$dst" ]; then
    echo "Error: $dst exists and is not a symlink; move it away first" >&2
    return 1
  fi
  mkdir -p "$(dirname "$dst")"
  ln -sfn "$src" "$dst"
  echo "linked: $dst -> $src"
}

# unlink_ours <dst>: remove dst only when it is a symlink into $REPO_DIR
unlink_ours() {
  local dst="$1" cur
  [ -L "$dst" ] || return 0
  cur="$(readlink "$dst")"
  case "$cur" in
    "$REPO_DIR"/*) rm -f "$dst"; echo "removed: $dst" ;;
    *) echo "warn: $dst points to $cur, not rexcraft; left in place" >&2 ;;
  esac
}

# checklist <title> <preselected-csv> <key|label>...: inline list on /dev/tty; print the chosen keys, space-separated, on stdout
# Keys: up/down or k/j move, space toggles, a toggles all, enter confirms, q or Esc aborts (status 1).
# Status 2 when there is no /dev/tty.
checklist() {
  local title="$1" pre="$2" n=0 cur=0 i k r item mark esc_t=1 saved all out="" first=1
  local keys=() labels=() sel=()
  shift 2
  { : < /dev/tty; } 2>/dev/null || return 2
  for item in "$@"; do
    keys[n]="${item%%|*}"; labels[n]="${item#*|}"
    case ",$pre," in *",${keys[n]},"*) sel[n]=1 ;; *) sel[n]=0 ;; esac
    n=$((n + 1))
  done
  [ "$n" -gt 0 ] || return 0
  read -rsn1 -t 0.05 <<<x 2>/dev/null && esc_t=0.05
  saved="$(stty -g < /dev/tty 2>/dev/null)"
  _cl_restore() { printf '\033[?25h' > /dev/tty 2>/dev/null; [ -z "$saved" ] || stty "$saved" < /dev/tty 2>/dev/null; }
  trap '_cl_restore; trap - INT TERM EXIT' INT TERM EXIT
  stty -echo < /dev/tty 2>/dev/null
  printf '\033[?25l' > /dev/tty
  while :; do
    if [ "$first" = 1 ]; then first=0; else printf '\033[%dA' $((n + 2)) > /dev/tty; fi
    {
      printf '\r\033[K%s\n\r\033[K  up/down move, space toggle, a all, enter confirm, q cancel\n' "$title"
      for ((i = 0; i < n; i++)); do
        mark=" "; [ "${sel[i]}" = 1 ] && mark="x"
        printf '\r\033[K%s [%s] %s\n' "$([ "$i" = "$cur" ] && echo '>' || echo ' ')" "$mark" "${labels[i]}"
      done
    } > /dev/tty
    IFS= read -rsn1 k < /dev/tty || k=q
    if [ "$k" = $'\033' ]; then
      r=""
      read -rsn2 -t "$esc_t" r < /dev/tty
      case "$r" in "[A") k=k ;; "[B") k=j ;; *) k=q ;; esac
    fi
    case "$k" in
      k) cur=$(((cur + n - 1) % n)) ;;
      j) cur=$(((cur + 1) % n)) ;;
      " ") sel[cur]=$((1 - sel[cur])) ;;
      a)
        all=1
        for ((i = 0; i < n; i++)); do [ "${sel[i]}" = 1 ] || all=0; done
        for ((i = 0; i < n; i++)); do sel[i]=$((1 - all)); done ;;
      "") break ;;
      q) _cl_restore; trap - INT TERM EXIT
         echo "Aborted; nothing changed." >&2; return 1 ;;
    esac
  done
  _cl_restore
  trap - INT TERM EXIT
  for ((i = 0; i < n; i++)); do [ "${sel[i]}" = 1 ] && out="$out${out:+ }${keys[i]}"; done
  printf '%s' "$out"
}

# shell_path <l|i> <name>: absolute path the user's login (l) or interactive (i) shell finds for name; empty when none
shell_path() {
  local sh="${SHELL:-/bin/zsh}" base out
  [ -x "$sh" ] || return 0
  base="$(basename -- "$sh")"
  if [ "$base" = fish ]; then
    out="$(env -i HOME="$HOME" PATH=/usr/bin:/bin perl -e 'alarm 5; exec @ARGV' "$sh" "-${1}c" 'type -P -- $argv[1]' -- "$2" 2>/dev/null </dev/null | grep '^/' | tail -n 1 || true)"
  else
    out="$(env -i HOME="$HOME" PATH=/usr/bin:/bin perl -e 'alarm 5; exec @ARGV' "$sh" "-${1}c" 'command -v -- "$1"' sh "$2" 2>/dev/null </dev/null | grep '^/' | tail -n 1 || true)"
  fi
  case "$out" in /*) printf '%s' "$out" ;; esac
}
