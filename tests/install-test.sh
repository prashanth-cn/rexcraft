#!/usr/bin/env bash
# install-test.sh — installer, re-run, preserved user settings, uninstall and moved checkout, all in a fake HOME
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
FAILED=0
bad() { echo "install-test: FAIL $*"; FAILED=1; }
eq() { [ "$1" = "$2" ] || bad "$3 (got '$1', want '$2')"; }
sha() { shasum -a 256 "$1" | awk '{print $1}'; }

# snapshot of the working tree (committed or not) as a git repo to clone from
SRC="$T/src"
mkdir -p "$SRC"
(cd "$ROOT" && git ls-files -co --exclude-standard | grep -v '^tasks/' | while IFS= read -r f; do [ -e "$f" ] && echo "$f"; done | tar -cf - -T -) | tar -xf - -C "$SRC"
git -C "$SRC" init -q
git -C "$SRC" add -A
git -C "$SRC" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m snap

H="$T/home"
D="$H/.local/share/rexcraft"
mkdir -p "$H/.config/rex"
printf '%s\n' '-- leaf plugin' 'local leaf = true' > "$H/.config/rex/init.lua"
printf '%s\n' 'export A=1' 'alias b=true' > "$H/.zshrc"
INIT0="$(sha "$H/.config/rex/init.lua")"
ZSH0="$(sha "$H/.zshrc")"
CFG="$H/.config/rexcraft/config.lua"
RT="$T/rt.json"
rt() { jq -n --argjson c "$1" --arg a "${2:-codex}" '{agents: (([("claude","agy","codex","opencode","pi","omp","copilot","droid") | {key: ., value: {panes: true, watch: "off"}}] | from_entries) | .[$a].panes = $c)}' > "$RT"; }
rt true
HAVE_CLAUDE=0
command -v claude >/dev/null 2>&1 && HAVE_CLAUDE=1
[ "$HAVE_CLAUDE" = 1 ] || echo "install-test: SKIP claude plugin (claude not on PATH)"
plugins() { run timeout 60 claude plugin list </dev/null 2>&1; }

run() { env -u CLAUDE_CONFIG_DIR -u CLAUDE_CODE_PLUGIN_DIRS -u CODEX_HOME -u PI_CODING_AGENT_DIR REXCRAFT_RUNTIME="$RT" HOME="$H" XDG_CONFIG_HOME= XDG_DATA_HOME= XDG_CACHE_HOME= REXCRAFT_CONFIG= REXCRAFT_DIR= REXCRAFT_SRC= "$@"; }
count() { grep -cxF -- "$1" "$2"; }

# 1. piped stdin, lua only
(cd "$SRC" && cat install.sh | run bash -s -- --from "$SRC" --yes --no-reload --components=lua) > "$T/p1.log" 2>&1 || { bad "piped install"; cat "$T/p1.log"; }
[ -d "$D/.git" ] || bad "clone missing at $D"
eq "$(readlink "$H/.config/rex/rexcraft")" "$D/lua/rexcraft" "lua link"
[ ! -e "$H/.gemini/config/plugins/rexcraft" ] || bad "agy linked with components=lua"
[ ! -e "$H/.claude/skills/rexcraft" ] || bad "claude linked with components=lua"
eq "$(sha "$H/.zshrc")" "$ZSH0" ".zshrc touched with components=lua"

# 2. full non-interactive install
FULL=lua,shell,claude,agy,codex,opencode,pi,omp,copilot,droid,guardian,service
AGENTS_ALL="claude agy codex opencode pi omp copilot droid"
adir() { # <agent> <home>: the agent config dir
  case "$1" in claude) echo "$2/.claude" ;; opencode) echo "$2/.config/opencode" ;; pi) echo "$2/.pi/agent" ;; omp) echo "$2/.omp/agent" ;; droid) echo "$2/.factory" ;; *) echo "$2/.$1" ;; esac
}
skill_link() { # <agent>: the skill link path in the fake HOME
  case "$1" in agy) echo "$H/.gemini/config/skills/rexcraft" ;; *) echo "$(adir "$1" "$H")/skills/rexcraft" ;; esac
}
SEED='{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"/bin/sh -c '"'"'rex __internal session-start --agent codex 2>/dev/null || true'"'"'","timeout":5}]}]}}'
mkdir -p "$H/.codex"
printf '%s\n' "$SEED" > "$H/.codex/hooks.json"
HJ="$H/.codex/hooks.json"
mkdir -p "$H/.factory"
printf '%s\n' '{"logoAnimation":"off"}' > "$H/.factory/settings.json"
FS="$H/.factory/settings.json"
CH="$H/.copilot/hooks/rexcraft.json"
run bash "$D/scripts/install.sh" --yes --no-reload --components="$FULL" --projects-dir "$H/proj" --agent claude --agent-leader alt+cmd+a </dev/null > "$T/p2.log" 2>&1 || { bad "full install"; cat "$T/p2.log"; }
eq "$(readlink "$H/.config/rex/rexcraft")" "$D/lua/rexcraft" "lua link"
eq "$(readlink "$H/.gemini/config/plugins/rexcraft")" "$D/agy-plugin" "agy link"
for a in $AGENTS_ALL; do
  eq "$(readlink "$(skill_link "$a")")" "$D/skill/rexcraft" "$a skill link"
done
eq "$(readlink "$H/.claude/rules/rexcraft.md")" "$D/claude/rules/rexcraft.md" "claude rule link"
eq "$(readlink "$H/.omp/agent/rules/rexcraft.md")" "$D/rules/rexcraft.md" "omp rule link"
eq "$(readlink "$H/.pi/agent/extensions/rexcraft.ts")" "$D/integrations/pi/rexcraft.ts" "pi extension link"
eq "$(readlink "$H/.omp/agent/extensions/rexcraft.ts")" "$D/integrations/pi/rexcraft.ts" "omp extension link"
[ ! -e "$H/.codex/extensions/rexcraft.ts" ] || bad "codex extension linked"
[ ! -e "$H/.codex/rules/rexcraft.md" ] || bad "codex rule linked"
hcount() { jq '[.hooks.SessionStart[]?.hooks[]? | select(.command | contains("rexcraft-hook"))] | length' "$HJ"; }
eq "$(hcount)" 1 "codex hook entries after install"
eq "$(jq -c '.hooks.SessionStart[0]' "$HJ")" "$(printf '%s' "$SEED" | jq -c '.hooks.SessionStart[0]')" "Rex codex hook entry changed"
eq "$(jq -r '.hooks.SessionStart[1].hooks[0].command' "$HJ")" "'$D/bin/rexcraft-hook' codex session-start" "codex hook command"
grep -q 'run /hooks inside Codex once' "$T/p2.log" || bad "no hook approval message"
[ -e "$HJ.rexcraft.bak" ] || bad "hooks.json backup missing"
eq "$(jq -r '.hooks.sessionStart[0].bash' "$CH")" "'$D/bin/rexcraft-hook' copilot session-start" "copilot hook command"
eq "$(jq -c '[.version, .hooks.sessionStart[0].type, .hooks.sessionStart[0].timeoutSec, (.hooks | keys)]' "$CH")" '[1,"command",5,["sessionStart"]]' "copilot hook shape"
eq "$(jq -r '.logoAnimation' "$FS")" off "droid settings key lost on install"
eq "$(jq '[.hooks.SessionStart[]?.hooks[]? | select(.command | contains("rexcraft-hook"))] | length' "$FS")" 1 "droid hook entries after install"
eq "$(jq -r '.hooks.SessionStart[0].hooks[0].command' "$FS")" "'$D/bin/rexcraft-hook' droid session-start" "droid hook command"
[ -e "$FS.rexcraft.bak" ] && eq "$(jq -c . "$FS.rexcraft.bak")" '{"logoAnimation":"off"}' "droid settings backup"
eq "$(count '-- >>> rexcraft >>>' "$H/.config/rex/init.lua")" 1 "init.lua blocks"
eq "$(count '# >>> rexcraft >>>' "$H/.zshrc")" 1 ".zshrc blocks"
grep -qxF "cfg.repo_dir = \"$D\"" "$CFG" || bad "cfg.repo_dir"
grep -qxF "cfg.projects_dir = \"$H/proj\"" "$CFG" || bad "cfg.projects_dir"
grep -qxF 'cfg.default_agent = "claude"' "$CFG" || bad "cfg.default_agent"
grep -qxF -- "-- components: $FULL" "$CFG" || bad "components line"
grep -qF 'agent = "alt+cmd+a"' "$CFG" || bad "agent leader"
grep -qxF "export REXCRAFT_DIR=$D" "$H/.zshrc" || bad ".zshrc REXCRAFT_DIR"
grep -q 'cfg.subagents' "$CFG" && bad "cfg.subagents written"
if [ "$HAVE_CLAUDE" = 1 ]; then
  plugins | grep -q 'rexcraft-panes@rexcraft' || { bad "claude plugin not installed"; plugins; }
  [ -x "$D/bin/rexcraft-pane" ] || bad "bin/rexcraft-pane not executable"
fi
REX="$(. "$ROOT/scripts/lib.sh"; find_rex 2>/dev/null)"
if [ -n "$REX" ]; then
  run env REXCRAFT_CONFIG="$CFG" "$REX" config check "$H/.config/rex/init.lua" > "$T/cc.log" 2>&1 || { bad "rex config check"; cat "$T/cc.log"; }
  grep -E '^(warning|error) ' "$T/cc.log" && bad "rex config check warnings"
fi

# 2b. integrations sync follows agents.<a>.panes; list matches HARNESS_ORDER; status reports it
rt false
run bash "$D/scripts/integrations.sh" sync codex > "$T/s1.log" 2>&1 || { bad "sync codex off"; cat "$T/s1.log"; }
[ ! -e "$H/.codex/skills/rexcraft" ] && [ ! -L "$H/.codex/skills/rexcraft" ] || bad "codex skill link kept with panes off"
[ -L "$H/.claude/skills/rexcraft" ] && [ -L "$H/.pi/agent/skills/rexcraft" ] || bad "sync codex touched other agents"
run bash "$D/scripts/integrations.sh" status codex > "$T/st0.log" 2>&1; grep -qx 'off codex skill' "$T/st0.log" || { bad "status codex not off"; cat "$T/st0.log"; }
run bash "$D/scripts/integrations.sh" status claude > "$T/st.log" 2>&1; grep -qx 'ok claude skill' "$T/st.log" || { bad "status claude not ok"; cat "$T/st.log"; }
run bash "$D/scripts/integrations.sh" status pi omp > "$T/st5.log" 2>&1
grep -qx 'ok pi extension' "$T/st5.log" && grep -qx 'ok omp extension' "$T/st5.log" || { bad "status extension not ok"; cat "$T/st5.log"; }
for a in pi omp; do
  rt false "$a"
  run bash "$D/scripts/integrations.sh" sync "$a" > "$T/s4.log" 2>&1 || { bad "sync $a off"; cat "$T/s4.log"; }
  [ ! -e "$(skill_link "$a")" ] && [ ! -L "$(skill_link "$a")" ] || bad "$a skill link kept with panes off"
  eq "$(readlink "$(adir "$a" "$H")/extensions/rexcraft.ts")" "$D/integrations/pi/rexcraft.ts" "$a extension link dropped with panes off"
  run bash "$D/scripts/integrations.sh" status "$a" > "$T/st6.log" 2>&1
  grep -qx "ok $a extension" "$T/st6.log" || { bad "$a extension not ok with panes off"; cat "$T/st6.log"; }
  if [ "$a" = omp ]; then
    [ ! -e "$H/.omp/agent/rules/rexcraft.md" ] && [ ! -L "$H/.omp/agent/rules/rexcraft.md" ] || bad "omp rules link kept with panes off"
    grep -qx 'off omp rules' "$T/st6.log" || bad "omp rules not off with panes off"
  fi
  rt true "$a"
  run bash "$D/scripts/integrations.sh" sync "$a" > "$T/s4.log" 2>&1 || { bad "sync $a on"; cat "$T/s4.log"; }
done
eq "$(readlink "$H/.omp/agent/rules/rexcraft.md")" "$D/rules/rexcraft.md" "omp rules link after sync on"
rt true
run bash "$D/scripts/integrations.sh" sync codex > "$T/s2.log" 2>&1 || { bad "sync codex on"; cat "$T/s2.log"; }
eq "$(readlink "$H/.codex/skills/rexcraft")" "$D/skill/rexcraft" "codex skill link after sync on"
run bash "$D/scripts/integrations.sh" status codex > "$T/st1.log" 2>&1
grep -qx 'ok codex hook' "$T/st1.log" || { bad "status codex hook not ok"; cat "$T/st1.log"; }
grep -qx 'missing codex hook-approval' "$T/st1.log" || bad "status shows approval without config.toml"
printf '[hooks.state."%s:session_start:1:0"]\ntrusted_hash = "sha256:00"\n' "$HJ" > "$H/.codex/config.toml"
run bash "$D/scripts/integrations.sh" status codex 2>&1 | grep -qx 'found codex hook-approval' || bad "status codex approval not found"
rm -f "$H/.codex/config.toml"
FS1="$(sha "$FS")"; CH1="$(sha "$CH")"; FSI="$(stat -f %i "$FS")"
for a in copilot droid; do
  rt false "$a"
  run bash "$D/scripts/integrations.sh" sync "$a" > "$T/s3.log" 2>&1 || { bad "sync $a off"; cat "$T/s3.log"; }
  [ ! -e "$(skill_link "$a")" ] && [ ! -L "$(skill_link "$a")" ] || bad "$a skill link kept with panes off"
  eq "$(sha "$FS")" "$FS1" "sync $a panes off rewrote the droid settings"
  eq "$(sha "$CH")" "$CH1" "sync $a panes off rewrote the copilot hook"
  run bash "$D/scripts/integrations.sh" status "$a" > "$T/st3.log" 2>&1
  grep -qx "ok $a hook" "$T/st3.log" || { bad "$a hook not ok with panes off"; cat "$T/st3.log"; }
  grep -qx "off $a skill" "$T/st3.log" || bad "$a skill not off with panes off"
  rt true "$a"
  run bash "$D/scripts/integrations.sh" sync "$a" > "$T/s3.log" 2>&1 || { bad "sync $a on"; cat "$T/s3.log"; }
  eq "$(readlink "$(skill_link "$a")")" "$D/skill/rexcraft" "$a skill link after sync on"
done
rt true
eq "$(sha "$FS")" "$FS1" "droid settings changed by sync"
LIST="$(run bash "$D/scripts/integrations.sh" list | sort | tr '\n' ' ')"
ORDER="$(grep -o '"[a-z]*"' <<< "$(grep 'M.HARNESS_ORDER' "$ROOT/lua/rexcraft/config.lua")" | tr -d '"' | sort | tr '\n' ' ')"
eq "$LIST" "$ORDER" "integrations list vs HARNESS_ORDER"

# 3. re-run is idempotent and keeps earlier answers as defaults
H1="$(sha "$H/.config/rex/init.lua")"; H2="$(sha "$H/.zshrc")"; H3="$(sha "$CFG")"
run bash "$D/scripts/install.sh" --yes --no-reload </dev/null > "$T/p3.log" 2>&1 || { bad "re-run"; cat "$T/p3.log"; }
eq "$(sha "$H/.config/rex/init.lua")" "$H1" "init.lua changed on re-run"
eq "$(sha "$H/.zshrc")" "$H2" ".zshrc changed on re-run"
eq "$(sha "$CFG")" "$H3" "config changed on re-run"
eq "$(hcount)" 1 "codex hook entries after re-install"
eq "$(sha "$FS")" "$FS1" "droid settings rewritten on re-run"
eq "$(stat -f %i "$FS")" "$FSI" "droid settings file replaced on re-run"
eq "$(sha "$CH")" "$CH1" "copilot hook rewritten on re-run"

# 4. the user's own settings below the block survive
awk '/^return cfg$/ { print "cfg.viewer = {\"less\"}" } { print }' "$CFG" > "$T/cfg.new" && cp "$T/cfg.new" "$CFG"
sed 's/^cfg\.guardian = .*/&\
cfg.subagents = { watch = "tab" }/' "$CFG" > "$T/cfg.sub" && cp "$T/cfg.sub" "$CFG"
run bash "$D/scripts/install.sh" --yes --no-reload --agent codex </dev/null > "$T/p4.log" 2>&1 || { bad "re-run with user settings"; cat "$T/p4.log"; }
grep -qxF 'cfg.viewer = {"less"}' "$CFG" || bad "user setting lost"
eq "$(count 'cfg.subagents = { watch = "tab" }' "$CFG")" 1 "installer-block cfg.subagents line lost on re-run"
[ -z "$REX" ] || run env REXCRAFT_CONFIG="$CFG" "$REX" config check "$H/.config/rex/init.lua" > "$T/cc2.log" 2>&1 || { bad "rex config check with user settings"; cat "$T/cc2.log"; }
grep -qxF 'cfg.default_agent = "codex"' "$CFG" || bad "agent flag not applied"
grep -qxF "cfg.projects_dir = \"$H/proj\"" "$CFG" || bad "projects_dir default lost"
eq "$(count 'return cfg' "$CFG")" 1 "return cfg"

# 5. moved checkout heals the .zshrc block, config and links
printf '[hooks.state."%s:session_start:1:0"]\ntrusted_hash = "sha256:00"\n' "$HJ" > "$H/.codex/config.toml"
mv "$D" "$T/moved"
run bash "$T/moved/scripts/install.sh" --yes --no-reload </dev/null > "$T/p5.log" 2>&1 || { bad "moved install"; cat "$T/p5.log"; }
grep -qxF "export REXCRAFT_DIR=$T/moved" "$H/.zshrc" || bad ".zshrc not healed"
eq "$(count '# >>> rexcraft >>>' "$H/.zshrc")" 1 ".zshrc blocks after move"
grep -qxF "cfg.repo_dir = \"$T/moved\"" "$CFG" || bad "repo_dir not healed"
eq "$(readlink "$H/.config/rex/rexcraft")" "$T/moved/lua/rexcraft" "lua link after move"
eq "$(readlink "$H/.gemini/config/plugins/rexcraft")" "$T/moved/agy-plugin" "agy link after move"
grep -q 'run /hooks inside Codex once' "$T/p5.log" || bad "no hook approval message after the move"
eq "$(hcount)" 1 "codex hook entries after move"
eq "$(jq -r '.hooks.SessionStart[1].hooks[0].command' "$HJ")" "'$T/moved/bin/rexcraft-hook' codex session-start" "codex hook command after move"
eq "$(jq -r '.hooks.sessionStart[0].bash' "$CH")" "'$T/moved/bin/rexcraft-hook' copilot session-start" "copilot hook command after move"
eq "$(jq -r '.hooks.SessionStart[0].hooks[0].command' "$FS")" "'$T/moved/bin/rexcraft-hook' droid session-start" "droid hook command after move"
eq "$(jq '[.hooks.SessionStart[]?.hooks[]?] | length' "$FS")" 1 "droid hook entries after move"
[ "$HAVE_CLAUDE" = 0 ] || plugins | grep -qF '/moved/claude-mod' || { bad "claude plugin path not healed"; plugins; }
for a in $AGENTS_ALL; do
  eq "$(readlink "$(skill_link "$a")")" "$T/moved/skill/rexcraft" "$a skill link after move"
done
for a in pi omp; do
  eq "$(readlink "$(adir "$a" "$H")/extensions/rexcraft.ts")" "$T/moved/integrations/pi/rexcraft.ts" "$a extension link after move"
done

# 6. uninstall restores files byte for byte and removes every link
run bash "$T/moved/scripts/uninstall.sh" --yes --no-reload </dev/null > "$T/p6.log" 2>&1 || { bad "uninstall"; cat "$T/p6.log"; }
eq "$(sha "$H/.config/rex/init.lua")" "$INIT0" "init.lua not restored"
eq "$(sha "$H/.zshrc")" "$ZSH0" ".zshrc not restored"
LINKS=("$H/.config/rex/rexcraft" "$H/.gemini/config/plugins/rexcraft" "$H/.claude/rules/rexcraft.md" "$H/.omp/agent/rules/rexcraft.md" "$H/.pi/agent/extensions/rexcraft.ts" "$H/.omp/agent/extensions/rexcraft.ts")
for a in $AGENTS_ALL; do LINKS+=("$(skill_link "$a")"); done
eq "$(jq -S . "$HJ")" "$(printf '%s' "$SEED" | jq -S .)" "hooks.json not restored by uninstall"
eq "$(jq -cS . "$FS")" '{"logoAnimation":"off"}' "droid settings not restored by uninstall"
[ ! -e "$CH" ] || bad "copilot hook left after uninstall"
for l in "${LINKS[@]}"; do
  [ ! -e "$l" ] && [ ! -L "$l" ] || bad "link left: $l"
done
[ -f "$CFG" ] || bad "config deleted with --yes"
[ "$HAVE_CLAUDE" = 0 ] || ! plugins | grep -q 'rexcraft-panes' || bad "claude plugin left after uninstall"

# 6b. no hooks.json to start with: the install creates it, the uninstall removes it
H7="$T/home7"; mkdir -p "$H7"
run env HOME="$H7" bash "$T/moved/scripts/install.sh" --yes --no-reload --components=lua,codex </dev/null > "$T/p6b.log" 2>&1 || { bad "codex-only install"; cat "$T/p6b.log"; }
eq "$(jq '[.hooks.SessionStart[]?.hooks[]?] | length' "$H7/.codex/hooks.json")" 1 "new hooks.json has the rexcraft hook"
run env HOME="$H7" bash "$T/moved/scripts/uninstall.sh" --yes --no-reload </dev/null > "$T/p6c.log" 2>&1 || { bad "codex-only uninstall"; cat "$T/p6c.log"; }
[ ! -e "$H7/.codex/hooks.json" ] || bad "hooks.json left after uninstall"

# 6c. a hooks.json without a rexcraft entry is never rewritten, and an install/uninstall cycle restores it byte for byte
H8="$T/home8"; mkdir -p "$H8/.codex"
OTHER='{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"other","timeout":5}]}]}}'
printf '%s' "$OTHER" > "$H8/.codex/hooks.json"
cp "$H8/.codex/hooks.json" "$T/h8.orig"
run env HOME="$H8" bash "$T/moved/scripts/integrations.sh" remove codex > "$T/p6d.log" 2>&1
cmp -s "$T/h8.orig" "$H8/.codex/hooks.json" || bad "remove rewrote a hooks.json without a rexcraft entry"
[ ! -e "$H8/.codex/hooks.json.rexcraft.bak" ] || bad "remove made a backup without a rexcraft entry"
printf '%s\n' "$OTHER" | jq . > "$H8/.codex/hooks.json"
cp "$H8/.codex/hooks.json" "$T/h8.orig"
run env HOME="$H8" bash "$T/moved/scripts/integrations.sh" install codex > "$T/p6e.log" 2>&1
run env HOME="$H8" bash "$T/moved/scripts/integrations.sh" remove codex > "$T/p6f.log" 2>&1
cmp -s "$T/h8.orig" "$H8/.codex/hooks.json" || bad "install/uninstall cycle changed hooks.json"

# 6d. copilot and droid: nothing of the user's is overwritten or removed; a fresh settings.json goes away with the hook
H9="$T/home9"; mkdir -p "$H9/.copilot/hooks" "$H9/.factory"
printf '%s\n' '{"version":1,"hooks":{}}' > "$H9/.copilot/hooks/rexcraft.json"
cp "$H9/.copilot/hooks/rexcraft.json" "$T/h9.orig"
run env HOME="$H9" bash "$T/moved/scripts/integrations.sh" install copilot > "$T/p6g.log" 2>&1 && bad "copilot install overwrote a foreign rexcraft.json"
cmp -s "$T/h9.orig" "$H9/.copilot/hooks/rexcraft.json" || bad "copilot install changed a foreign rexcraft.json"
run env HOME="$H9" bash "$T/moved/scripts/integrations.sh" remove copilot > "$T/p6h.log" 2>&1
cmp -s "$T/h9.orig" "$H9/.copilot/hooks/rexcraft.json" || bad "copilot remove deleted a foreign rexcraft.json"
run env HOME="$H9" bash "$T/moved/scripts/integrations.sh" install droid > "$T/p6i.log" 2>&1
eq "$(jq '[.hooks.SessionStart[]?.hooks[]?] | length' "$H9/.factory/settings.json")" 1 "new settings.json has the rexcraft hook"
run env HOME="$H9" bash "$T/moved/scripts/integrations.sh" remove droid > "$T/p6j.log" 2>&1
[ ! -e "$H9/.factory/settings.json" ] || bad "settings.json left after remove"

# 7. XDG_CONFIG_HOME is honoured by install and uninstall
X="$T/xdg"; H3="$T/home3"; mkdir -p "$X/rex" "$H3"
printf '%s\n' '-- leaf plugin' > "$X/rex/init.lua"
XI0="$(sha "$X/rex/init.lua")"
run env HOME="$H3" XDG_CONFIG_HOME="$X" bash "$T/moved/scripts/install.sh" --yes --no-reload --components=lua </dev/null > "$T/p7.log" 2>&1 || { bad "xdg install"; cat "$T/p7.log"; }
eq "$(readlink "$X/rex/rexcraft")" "$T/moved/lua/rexcraft" "xdg lua link"
[ ! -e "$H3/.config/rex" ] || bad "xdg install wrote under HOME/.config/rex"
run env HOME="$H3" XDG_CONFIG_HOME="$X" bash "$T/moved/scripts/uninstall.sh" --yes --no-reload </dev/null > "$T/p7u.log" 2>&1 || { bad "xdg uninstall"; cat "$T/p7u.log"; }
[ ! -L "$X/rex/rexcraft" ] || bad "xdg link left after uninstall"
eq "$(sha "$X/rex/init.lua")" "$XI0" "xdg init.lua not restored"

# 8. leaders must differ, subagents component is accepted with a warning, macOS only
run bash "$T/moved/scripts/install.sh" --yes --no-reload --components=lua --agent-leader alt+cmd+a --layout-leader alt+cmd+a </dev/null > "$T/p8.log" 2>&1
eq "$?" 2 "equal leaders exit code"
grep -q 'must differ' "$T/p8.log" || bad "equal leaders message"
H4="$T/home4"; mkdir -p "$H4"
run env HOME="$H4" bash "$T/moved/scripts/install.sh" --yes --no-reload --components=lua,subagents </dev/null > "$T/p8b.log" 2>&1
eq "$?" 0 "subagents component exit code"
grep -q 'warn: the subagents component is now part of claude; watch panes are a setting (rexcraft settings)' "$T/p8b.log" || bad "subagents component gives no warning"
grep -qxF -- '-- components: lua' "$H4/.config/rexcraft/config.lua" || bad "subagents kept in the components line"
mkdir -p "$T/uname"
printf '#!/bin/sh\necho Linux\n' > "$T/uname/uname"; chmod +x "$T/uname/uname"
for i in "$T/moved/install.sh" "$T/moved/scripts/install.sh"; do
  run env PATH="$T/uname:$PATH" bash "$i" --yes --no-reload </dev/null > "$T/p8c.log" 2>&1
  eq "$?" 1 "non-macOS exit code ($i)"
  grep -q 'macOS only' "$T/p8c.log" || bad "non-macOS message ($i)"
done

# 9. guardian restart under launchd restarts through launchctl and succeeds
mkdir -p "$T/lc"
printf '#!/bin/sh\n[ "$1" = print ] && exit 0\necho "$*" >> "%s"\n' "$T/lc.log" > "$T/lc/launchctl"; chmod +x "$T/lc/launchctl"
run env PATH="$T/lc:$PATH" bash "$T/moved/scripts/guardian-ctl.sh" restart </dev/null > "$T/p9.log" 2>&1 || { bad "guardian restart under launchd"; cat "$T/p9.log"; }
grep -q "^kickstart -k gui/$(id -u)/com.rexcraft.guardian$" "$T/lc.log" 2>/dev/null || bad "guardian restart did not kickstart"

# 10. --yes without --components skips the checklist: the per-item defaults apply (zsh, guardian, detected agents; no service)
H5="$T/home5"; mkdir -p "$H5"
run env HOME="$H5" bash "$T/moved/scripts/install.sh" --yes --no-reload </dev/null > "$T/p10.log" 2>&1 || { bad "default components install"; cat "$T/p10.log"; }
L10="$(sed -n 's/^-- components: //p' "$H5/.config/rexcraft/config.lua")"
case ",$L10," in *,lua,shell,guardian,*|*,lua,shell,*,guardian,*) ;; *) bad "default components line ($L10)" ;; esac
case ",$L10," in *,service,*) bad "service in default components ($L10)" ;; esac
run env HOME="$H5" bash "$T/moved/scripts/install.sh" --yes --no-reload </dev/null > "$T/p10b.log" 2>&1 || { bad "default components re-run"; cat "$T/p10b.log"; }
eq "$(sed -n 's/^-- components: //p' "$H5/.config/rexcraft/config.lua")" "$L10" "components change on re-run"

# 11. without --yes and without a terminal the installer stops before any question and writes nothing
H6="$T/home6"; mkdir -p "$H6"
run env HOME="$H6" perl -e 'use POSIX; POSIX::setsid(); exec @ARGV' bash "$T/moved/scripts/install.sh" --no-reload </dev/null > "$T/p11.log" 2>&1
eq "$?" 1 "no terminal exit code"
grep -q 'no terminal to ask questions on' "$T/p11.log" || bad "no terminal message"
[ ! -e "$H6/.config/rexcraft" ] || bad "no-terminal run wrote a config"

# 12. Esc in the components checklist aborts with exit 1 and leaves config.lua alone
if command -v script >/dev/null 2>&1; then
  C12="$(sha "$H5/.config/rexcraft/config.lua")"
  { printf '\033'; sleep 3; } | run env HOME="$H5" script -q "$T/p12.out" bash "$T/moved/scripts/install.sh" --no-reload >/dev/null 2>&1 &
  p12=$!
  ( sleep 40; kill "$p12" 2>/dev/null ) >/dev/null 2>&1 &
  w12=$!
  wait "$p12"; rc12=$?
  kill "$w12" 2>/dev/null; wait "$w12" 2>/dev/null
  eq "$rc12" 1 "checklist abort exit code"
  grep -aq 'Aborted; nothing changed.' "$T/p12.out" || bad "checklist abort message"
  eq "$(sha "$H5/.config/rexcraft/config.lua")" "$C12" "checklist abort changed config.lua"
else
  echo "install-test: SKIP checklist abort (script not on PATH)"
fi

[ "$FAILED" = 0 ] && echo "install-test: PASS" || exit 1
