-- tests/unit.lua — pure-Lua unit tests; run with `rex do tests/unit.lua`
local src = debug.getinfo(1, "S").source:gsub("^@", "")
local root = src:match("^(.*)/tests/[^/]+$") or "."
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local config = require("rexcraft.config")
local util = require("rexcraft.util")
local n = 0

local function eq(a, b, msg)
  n = n + 1
  if a ~= b then
    print("FAIL " .. msg .. ": got " .. tostring(a) .. ", want " .. tostring(b))
    rex.stop(1)
    error("unit test failed", 0)
  end
end

-- merge
local m = config.merge({ a = { x = 1, y = 2 }, list = { 1, 2, 3 }, gone = 1 }, { a = { y = 9 }, list = { 7 }, gone = false })
eq(m.a.x, 1, "merge keeps untouched key")
eq(m.a.y, 9, "merge deep override")
eq(#m.list, 1, "merge replaces arrays whole")
eq(m.list[1], 7, "merge array content")
eq(m.gone, nil, "merge false deletes")
local base = { a = { x = 1 } }
config.merge(base, { a = { x = 2 } })
eq(base.a.x, 1, "merge does not mutate base")

eq(config.merge({ a = true }, { a = false }).a, false, "merge false over boolean stays false")
eq(config.merge({ a = { x = 1 } }, { a = false }).a, nil, "merge false over table deletes")
eq(config.merge({ a = "s" }, { a = false }).a, nil, "merge false over string deletes")

-- load with fixture
local fixture = root .. "/tests/fixtures/config.lua"
local function with_config(path, fn)
  local orig = config.path
  config.path = function() return path end
  local ok, res = pcall(fn)
  config.path = orig
  return ok, res
end
local ok, cfg = with_config(fixture, function() return config.load() end)
eq(ok, true, "load fixture ok")
eq(cfg.projects_dir, "/tmp", "fixture projects_dir")
eq(cfg.agents.opencode, nil, "fixture removes opencode")
eq(cfg.agents.aider.label, "aider", "fixture adds aider")
eq(cfg.swarms.grid.workers, 6, "fixture grid workers")
eq(cfg.swarms.grid.layout, "grid", "fixture keeps grid layout")
eq(cfg.swarms.stack.workers, 3, "fixture keeps the other swarm")
eq(cfg.default_agent, "agy", "defaults survive")
eq(cfg.guardian.ports, false, "fixture settings applied")
eq(cfg.settings, nil, "settings key not kept in cfg")

-- settings, runtime, schema
local function load_with(settings, opts)
  local path = os.tmpname()
  local f = io.open(path, "w")
  f:write("return { settings = {")
  for k, v in pairs(settings) do f:write(string.format("[%q] = %s,", k, type(v) == "string" and string.format("%q", v) or tostring(v))) end
  f:write("} }")
  f:close()
  local ok_, res = with_config(path, function() return config.load(opts) end)
  os.remove(path)
  return ok_, res
end
local _, s1 = load_with({ ["agents.codex.panes"] = false })
eq(config.runtime(s1).agents.codex.panes, false, "setting turns codex panes off")
eq(config.runtime(s1).agents.claude.panes, true, "other panes stay on")
local _, s2 = load_with({ ["agents.codex.watch"] = "split" })
eq(config.watch_for(s2, "codex"), "split", "agent watch setting")
local _, s3 = load_with({ ["agents.codex.watch"] = "default", ["subagents.watch"] = "tab" })
eq(config.watch_for(s3, "codex"), "tab", "default watch follows subagents.watch")
eq(config.watch_for(s3, "pi"), "off", "pi has no watch panes")
eq(config.runtime(s3).agents.pi.watch, "off", "runtime pi watch off")
eq(config.watch_for(s3, "omp"), "tab", "omp watch follows subagents.watch")
local _, s4 = load_with({ ["agents.omp.watch"] = "float", ["subagents.watch"] = "tab" })
eq(config.watch_for(s4, "omp"), "float", "omp watch setting")
local okb, errb = load_with({ ["guardian.ports"] = "yes" })
eq(okb, false, "bad setting value raises")
eq(tostring(errb), "rexcraft: setting guardian.ports: yes is not allowed", "bad setting message")
local oku = load_with({ ["nope.x"] = true })
eq(oku, true, "unknown setting ignored")
local oks = with_config("/nonexistent/x.lua", function() return config.load({ subagents = { agents = { claude = true } } }) end)
eq(oks, false, "subagents.agents raises")
local _, d = with_config("/nonexistent/x.lua", function() return config.load() end)
eq(d.resume.omp, true, "resume default")
eq(d.shell.aliases, true, "shell default")
eq(d.agents.pi.panes, true, "pi default agent")
eq(d.agents.copilot.prompt_flag, "-i", "copilot prompt flag")
eq(d.dispatch.auto_close, "off", "dispatch auto_close defaults off")
eq(#config.settings_schema(d), 28, "schema row count")
local _, s5 = load_with({ ["dispatch.auto_close"] = 30 })
eq(s5.dispatch.auto_close, 30, "setting turns dispatch auto_close on")
eq(config.runtime(s5).dispatch.auto_close, 30, "runtime dispatch auto_close")
local okp, errp = pcall(config.set_path, { a = 1 }, "a.b", true)
eq(okp, false, "set_path through a non-table raises")
eq(tostring(errp), "rexcraft: setting a.b: a is not a table", "set_path message")

local ok2, err = with_config("/nonexistent/x.lua", function() return config.load({ nope = 1 }) end)
eq(ok2, false, "unknown key raises")
eq(tostring(err), "rexcraft: unknown config key 'nope'", "unknown key message")
local ok3, cfg3 = with_config("/nonexistent/x.lua", function() return config.load({ projects_dir = "~/x" }) end)
eq(cfg3.projects_dir, (os.getenv("HOME") or "") .. "/x", "tilde expansion")
eq(config.read("/nonexistent/x.lua") ~= nil, true, "missing file gives table")

-- util
local home = util.HOME
eq(util.pretty_path(home), "~", "pretty_path home")
eq(util.pretty_path(home .. "/a"), "~/a", "pretty_path child")
eq(util.pretty_path(home .. "x/a"), home .. "x/a", "pretty_path sibling prefix")
eq(util.basename("/"), "/", "basename root")
eq(util.basename("/a/b/"), "b", "basename trailing slash")
eq(util.utf8_trunc("hello", 10), "hello", "utf8_trunc short")
eq(util.utf8_trunc("hello world", 6), "hello…", "utf8_trunc ascii")
eq(util.utf8_trunc("héllo wörld", 6), "héllo…", "utf8_trunc multibyte")
eq(util.proc_name({ argv0 = "claude", name = "2.1.337" }), "claude", "proc_name argv0")
eq(util.proc_name({ script = "/x/y/server.mjs", argv0 = "node" }), "server", "proc_name script")
eq(util.proc_name({ argv0 = "-zsh" }), "zsh", "proc_name login dash")
local blocks = util.collect_view_blocks({ windows = { { window_id = 1, layers = { { blocks = { { block_id = 1, label = "" } } } } } } })
eq(blocks[1].label, "shell", "empty label is missing")

-- resolve_bindings
local function resolved(over)
  local cfg = config.merge(config.defaults, over or {})
  return config.resolve_bindings(cfg)
end
local function find(list, id, key)
  for _, b in ipairs(list) do
    if b.id == id and (key == nil or b.key == key) then return b end
  end
end
local base_list = resolved()
eq(find(base_list, "focus_zen", "alt+cmd+z") ~= nil, true, "default zen key")
eq(find(base_list, "agent_split", "ctrl+space>s") ~= nil, true, "leader expanded")
eq(find(base_list, "rexcraft_docs").key, false, "help-only key is false")
eq(find(base_list, "resize").key, "alt+cmd+r", "resize key from keys.resize")
eq(find(resolved({ keys = { override = { help = "alt+cmd+h" } } }), "help", "alt+cmd+h") ~= nil, true, "override string")
eq(find(resolved({ keys = { override = { project_open = false } } }), "project_open"), nil, "override false drops")
eq(find(resolved({ keys = { override = { project_open = { key = "ctrl+o" } } } }), "project_open", "ctrl+o") ~= nil, true, "override table merges")
eq(find(resolved({ keys = { leaders = { layout = false } } }), "pane_balance"), nil, "leader false drops its bindings")
eq(find(resolved({ keys = { resize = false } }), "resize"), nil, "resize false drops resize")
eq(find(resolved({ agents = { claude = false } }), "claude_split"), nil, "unknown agent dropped")
eq(find(resolved({ agents = { claude = false } }), "agent_split") ~= nil, true, "default agent kept")
local okd, errd = pcall(resolved, { keys = { add = { { id = "dup", key = "alt+cmd+g", action = "x" } } } })
eq(okd, false, "duplicate key raises")
eq(tostring(errd), "rexcraft: key alt+cmd+g bound twice (float_lazygit, dup)", "duplicate key message")
for _, b in ipairs(base_list) do
  eq(util.utf8_trunc(b.title, 32), b.title, "title fits: " .. b.id)
  eq(b.subtitle == nil or util.utf8_trunc(b.subtitle, 60) == b.subtitle, true, "subtitle fits: " .. b.id)
end
eq(util.pretty_key("ctrl+space>shift+c"), "⌃space ⇧c", "pretty_key")

-- agents
util.cfg = config.load()
local agents = require("rexcraft.agents")
util.lookups = { path = function(names) local h = {} for _, nm in ipairs(names) do h[nm] = true end return h end, shell = function() return {} end }
local a_agy = util.cfg.agents.agy
local c = agents.build_cmd(a_agy, "fix it")
eq(table.concat(c, " "), "agy -i fix it", "build_cmd prompt_flag")
eq(table.concat(agents.build_cmd(util.cfg.agents.claude, "hi"), " "), "claude hi", "build_cmd bare prompt")
eq(#agents.build_cmd(a_agy, ""), 1, "build_cmd empty prompt")
eq(#a_agy.cmd, 1, "build_cmd does not mutate cmd")
eq(agents.build_cmd(util.cfg.agents.shell, "x"), nil, "build_cmd shell is nil")
eq(select(2, agents.resolve_agent("default")), "agy", "default agent key")
local oka, erra = pcall(agents.resolve_agent, "nope")
eq(oka, false, "unknown agent raises")
eq(tostring(erra), "rexcraft: unknown agent 'nope'", "unknown agent message")
local function leaves(node, out)
  out = out or {}
  if node.block then out[#out + 1] = node.block.label
  else leaves(node.split.before, out); leaves(node.split.after, out) end
  return out
end
local function shape(node)
  if node.block then return "b" end
  local sp = node.split
  return sp.direction:sub(1, 1) .. sp.ratio .. "(" .. shape(sp.before) .. "," .. shape(sp.after) .. ")"
end
eq(shape(agents.swarm_layout("grid", "shell", "/x")), "v0.5(h0.5(b,b),h0.5(b,b))", "grid 4 is 2x2")
eq(shape(agents.swarm_layout("stack", "shell", "/x")), "h0.54(b,v" .. (1 / 3) .. "(b,v0.5(b,b)))", "stack 3 shape")
eq(table.concat(leaves(agents.swarm_layout("stack", "claude", "/x")), ","), "claude-lead,claude-1,claude-2,claude-3", "stack labels")
eq(table.concat(leaves(agents.swarm_layout("grid", "default", "/x")), ","), "agy-1,agy-2,agy-3,agy-4", "grid labels, default agent")
util.cfg.swarms.six = { workers = 6, layout = "grid" }
eq(#leaves(agents.swarm_layout("six", "shell", "/x")), 6, "grid 6 has 6 leaves")
util.cfg.swarms.three = { workers = 3, layout = "grid" }
eq(#leaves(agents.swarm_layout("three", "shell", "/x")), 3, "grid 3 has 3 leaves")
eq(agents.swarm_layout("grid", "agy", "/x").split.before.split.before.block.options.command[1], "agy", "swarm worker command")
eq(pcall(agents.swarm_layout, "nope", "agy", "/x"), false, "unknown swarm raises")
util.cfg.swarms.bad = { workers = 2, layout = "ring" }
eq(pcall(agents.swarm_layout, "bad", "agy", "/x"), false, "unknown swarm layout raises")

util.cfg.swarms.one = { workers = 1, layout = "grid" }
eq(agents.swarm_layout("one", "shell", "/x").block ~= nil, true, "grid 1 is a bare block")
util.cfg.swarms.one_stack = { workers = 1, layout = "master_stack" }
eq(#leaves(agents.swarm_layout("one_stack", "shell", "/x")), 2, "stack 1 is lead plus one")
for _, w in ipairs({ 0, -2, 1.5 }) do
  util.cfg.swarms.badn = { workers = w, layout = "grid" }
  eq(pcall(agents.swarm_layout, "badn", "agy", "/x"), false, "workers " .. w .. " raises")
end
util.cfg.swarms.badn = { layout = "grid" }
eq(pcall(agents.swarm_layout, "badn", "agy", "/x"), false, "nil workers raises")
util.cfg.swarms.two = { workers = 2, layout = "grid" }
eq(#leaves(agents.swarm_layout("two", "shell", "/x")), 2, "grid 2 has 2 leaves")
for _, r in ipairs({ 0, 1, 1.5, -1 }) do
  util.cfg.swarms.badr = { workers = 2, layout = "master_stack", lead_ratio = r }
  eq(pcall(agents.swarm_layout, "badr", "agy", "/x"), false, "lead_ratio " .. r .. " raises")
end

-- is_conflict, check_target
eq(agents.is_conflict("HTTP 409"), true, "409 is conflict")
eq(agents.is_conflict("session Conflict"), true, "conflict word")
eq(agents.is_conflict("error 14091"), false, "409 inside a number")
eq(agents.is_conflict("conflicting"), false, "conflict inside a word")
eq(pcall(agents.check_target, { host = "h", worktree = "w" }), false, "host and worktree")
eq(pcall(agents.check_target, { host = "h", placement = "float" }), false, "host and placement")
eq(pcall(agents.check_target, { placement = "remote:h", worktree = "w" }), false, "remote placement and worktree")
eq(pcall(agents.check_target, { placement = 5 }), false, "placement must be a string")
eq(pcall(agents.check_target, { placement = "float", worktree = "w" }), true, "worktree with float is fine")
eq(pcall(agents.check_target, { host = "", worktree = "w" }), true, "empty host ignored")

-- agent_items, normalize_agents
local items = agents.agent_items({ agent_order = { "a", "gone", "b" }, agents = { a = { title = "A" }, b = { title = "B", cmd = { "b", "-x" } } } })
eq(#items, 2, "agent_items skips removed agents")
eq(items[2].subtitle, "b -x", "agent_items subtitle")
-- resolver: bare when Rex's PATH has it, absolute from the interactive shell otherwise, hidden when neither
local rcalls = {}
local rl = {
  path = function(names) rcalls[#rcalls + 1] = "path:" .. table.concat(names, ","); return { a = true } end,
  shell = function(names) rcalls[#rcalls + 1] = "shell:" .. table.concat(names, ","); return { b = "/home/x/bin/b" } end,
}
local rcache = {}
local rr = util.resolve_names({ "a", "b", "c", "a" }, rcache, rl)
eq(rr.a, "a", "resolver keeps a name Rex's PATH has")
eq(rr.b, "/home/x/bin/b", "resolver uses the interactive path")
eq(rr.c, nil, "resolver leaves out a missing name")
eq(table.concat(rcalls, ";"), "path:a,b,c;shell:b,c", "resolver asks the shell once for all missing names")
util.resolve_names({ "a", "b", "c" }, rcache, rl)
eq(#rcalls, 2, "resolver caches hits and misses")
eq(util.parse_shell_paths("zsh: can't set tty pgrp\nREXCRAFT_PATH:pi=/home/x/bin/pi\nREXCRAFT_PATH:bad=rel\nnoise REXCRAFT_PATH:no=/x\n").pi, "/home/x/bin/pi", "shell paths: prefixed line parsed")
eq(next(util.parse_shell_paths("zsh: can't set tty pgrp\nREXCRAFT_PATH:bad=rel\nnoise REXCRAFT_PATH:no=/x\n")), nil, "shell paths: noise and relative paths ignored")
local ritems = { { id = "a" }, { id = "b" }, { id = "sh" }, { id = "c" } }
local kept = agents.filter_items(ritems, { a = "a", b = "b", c = "c" }, { a = "a", b = "/x/b" })
eq(#kept, 3, "filter_items hides a missing agent")
eq(kept[3].id, "sh", "filter_items always keeps the plain shell")
util.lookups = rl
util.cmd_cache = {}
local pcfg = { agent_order = { "a", "b", "c" }, agents = { a = { title = "A", cmd = { "a" } }, b = { title = "B", cmd = { "b" } }, c = { title = "C", cmd = { "c" } } } }
eq(#agents.agent_items(pcfg), 2, "agent_items hides agents that are not installed")
local saved_cfg = util.cfg
util.cfg = pcfg
eq(agents.build_cmd(pcfg.agents.b, "hi")[1], "/home/x/bin/b", "build_cmd uses the resolved path")
eq(agents.build_cmd(pcfg.agents.a, nil)[1], "a", "build_cmd keeps a bare name")
eq(agents.build_cmd(pcfg.agents.b, nil, true)[1], "b", "build_cmd leaves remote commands bare")
eq(agents.build_cmd(pcfg.agents.c, nil)[1], "c", "build_cmd keeps a name found nowhere")
pcfg.agents.b.cmd = { "/opt/b/b" }
local orig_call = rex.block.call
rex.block.call = function(_, method) if method == "process" then return { foreground = { name = "b", argv0 = "b" } } end end
eq(agents.caller_agent({ session_id = "s", block_id = "b" }, { agent_order = { "b" }, agents = pcfg.agents }), "b", "caller_agent maps an absolute cmd to its key")
rex.block.call = orig_call
util.cfg = saved_cfg
util.lookups = { path = function(names) local h = {} for _, nm in ipairs(names) do h[nm] = true end return h end, shell = function() return {} end }
util.cmd_cache = {}
local norm = { agent_order = { "z" }, agents = { z = { title = "Z" }, m = {}, c = { title = "C" } } }
config.normalize_agents(norm)
eq(table.concat(norm.agent_order, ","), "z,c,m", "unlisted agents appended sorted")
eq(norm.agents.m.title, "m", "missing title is the key")
local okn, errn = with_config("/nonexistent/x.lua", function() return config.load({ default_agent = "nope" }) end)
eq(okn, false, "default_agent must exist")
eq(tostring(errn), "rexcraft: default_agent 'nope' is not in agents", "default_agent message")
local okt, cfgt = with_config("/nonexistent/x.lua", function() return config.load({ agents = { extra = { cmd = { "e" } } } }) end)
eq(cfgt.agents.extra.title, "extra", "load fills title")
eq(cfgt.agent_order[#cfgt.agent_order], "extra", "load appends unlisted agent")

-- bindings: own ids for leader copies, extras, default agent
local zen_off = resolved({ keys = { override = { layout_zen = false } } })
eq(find(zen_off, "layout_zen"), nil, "layout_zen dropped")
eq(find(zen_off, "focus_zen", "alt+cmd+z") ~= nil, true, "direct zen survives layout_zen=false")
local help_ov = resolved({ keys = { override = { help = "alt+cmd+h" } } })
eq(find(help_ov, "agent_help", "ctrl+space>h") ~= nil, true, "agent_help unchanged by help override")
eq(find(help_ov, "layout_help", "alt+cmd+l>h") ~= nil, true, "layout_help unchanged by help override")
eq(find(resolved({ keys = { override = { activity = false } } }), "agent_activity", "ctrl+space>a") ~= nil, true, "agent_activity independent")
local ids = {}
for _, b in ipairs(base_list) do
  eq(ids[b.id], nil, "binding id unique: " .. b.id)
  ids[b.id] = true
end
eq(find(resolved({ default_agent = "codex", agents = { codex = { cmd = { "codex" } }, agy = false } }), "agent_split") ~= nil, true, "default resolves to default_agent")
eq(find(resolved({ default_agent = "gone" }), "agent_split"), nil, "default with removed default_agent is dropped")
local function extras(over) return config.leader_extras(config.merge(config.defaults, over or {})) end
eq(#extras(), 4, "two leaders add four keys")
eq(#extras({ keys = { leaders = { layout = false } } }), 2, "leader false skips its extras")
eq(#extras({ keys = { leaders = { agent = false, layout = false } } }), 0, "no leaders no extras")
eq(pcall(extras, { keys = { leaders = { layout = "ctrl+space" } } }), false, "equal leaders raise")
local okx, errx = pcall(resolved, { keys = { add = { { id = "clash", key = "ctrl+space>shift+/", action = "x" } } } })
eq(okx, false, "leader extra joins duplicate check")
eq(tostring(errx), "rexcraft: key ctrl+space>shift+/ bound twice (clash, agent_leader_hints)", "leader extra clash message")

-- swarm titles follow the configured worker count
eq(config.defaults.subagents.watch, "off", "subagents watch defaults off")
eq(table.concat(config.defaults.agents.codex.cmd, " "), "codex --no-daemon", "codex runs hooks in its own process")
eq(config.swarm_title(config.defaults.swarms.grid, "grid"), "Grid of 4", "default grid title")
eq(config.swarm_title(config.defaults.swarms.stack, "stack"), "Lead + 3 workers", "default stack title")
eq(config.swarm_title({ workers = 1, layout = "master_stack" }, "s"), "Lead + 1 worker", "stack title singular")
eq(config.swarm_title({ workers = 2, layout = "ring" }, "r"), "r", "unknown layout title is the key")
eq(config.swarm_title({ title = "Mine", workers = 9, layout = "grid" }, "g"), "Mine", "explicit title wins")
local sw6 = resolved({ swarms = { grid = { workers = 6 } } })
eq(find(sw6, "swarm_grid").title, "Swarm: Grid of 6", "key table shows configured workers")
eq(find(sw6, "swarm_stack").title, "Swarm: Lead + 3 workers", "other swarm keeps its default")
eq(find(base_list, "swarm_grid").title, "Swarm: Grid of 4", "default key table title")
eq(find(resolved({ swarms = { grid = { title = "Mine" } } }), "swarm_grid").title, "Swarm: Mine", "explicit title in key table")

-- resize mode keys
local function mode_keys(over)
  local out = {}
  for _, b in ipairs(config.resize_mode_binds(config.merge(config.defaults, over or {}))) do out[b.key] = b end
  return out
end
local rm = mode_keys()
eq(rm.h.action, "left", "resize h is left")
eq(rm.h.args.amount, 5, "resize h is the fine step")
eq(rm["shift+h"].args.amount, 15, "resize shift+h is the coarse step")
eq(rm["shift+left"].args.direction, "left", "resize shift+left")
eq(rm["="].action, "balance", "resize = balances")
eq(rm.enter.action, "exit", "resize enter exits")
local rm2 = mode_keys({ keys = { resize_mode = { left = { "a" }, exit = { "q", "escape" } } } })
eq(rm2.a.action, "left", "resize left overridden")
eq(rm2.h, nil, "resize old left key gone")
eq(rm2.j.action, "down", "resize other actions keep defaults")
eq(rm2.escape.action, "exit", "resize exit list")
eq(rm2.enter, nil, "resize old exit key gone")
eq(mode_keys({ keys = { resize_mode = { balance = false } } })["="], nil, "resize action false drops it")
local okr, errr = pcall(mode_keys, { keys = { resize_mode = { exit = { "h" } } } })
eq(okr, false, "resize duplicate key raises")
eq(tostring(errr), "rexcraft: resize mode key h bound twice (left, exit)", "resize duplicate message")
eq(pcall(mode_keys, { keys = { resize_mode = { balance = { "shift+h" } } } }), false, "resize clashes with a coarse key")

-- leader hint key
local function hint_keys(over)
  local out = {}
  for _, e in ipairs(extras(over)) do if e.id:match("_hints$") then out[#out + 1] = e.key end end
  return table.concat(out, ",")
end
eq(hint_keys(), "ctrl+space>shift+/,alt+cmd+l>shift+/", "default hint key")
eq(hint_keys({ keys = { hint = "?" } }), "ctrl+space>?,alt+cmd+l>?", "hint key override")
eq(hint_keys({ keys = { hint = false } }), "", "hint false drops the hint keys")
eq(#extras({ keys = { hint = false } }), 2, "hint false keeps the send keys")

-- the docs/settings.md Configure example runs after the installer block and keeps its leaders
local rf = io.open(root .. "/docs/settings.md", "r")
local readme = rf and rf:read("*a") or ""
if rf then rf:close() end
local example = readme:match("## Configure.-```lua\n(.-)```")
eq(example ~= nil, true, "docs/settings.md has a Configure example")
local chunk = (loadstring or load)('local cfg = { keys = { leaders = { agent = "ctrl+space", layout = "alt+cmd+l" } }, guardian = { enabled = true } }\n' .. tostring(example) .. "\nreturn cfg")
eq(chunk ~= nil, true, "settings.md example parses")
local ex = chunk()
eq(ex.keys.leaders.layout, "alt+cmd+l", "settings.md example keeps the installer leaders")
local exl = config.resolve_bindings(config.merge(config.defaults, ex))
eq(find(exl, "tests", "ctrl+space>y") ~= nil, true, "settings.md example adds its key")
eq(find(exl, "swarm_grid").title, "Swarm: Grid of 6", "settings.md swarms example keeps the stack swarm and retitles grid")
eq(find(exl, "swarm_stack") ~= nil, true, "settings.md swarms example keeps stack")

-- caller harness
local function with_calls(replies, fn)
  local orig = rex.block.call
  rex.block.call = function(_, method) return replies[method] end
  local ok, res = pcall(fn)
  rex.block.call = orig
  if not ok then error(res, 0) end
  return res
end
local cctx = { session_id = "session:t", block_id = "block:t" }
local function caller(replies, ctx) return with_calls(replies, function() return agents.caller_agent(ctx or cctx, util.cfg) end) end
eq(caller({ program_resume_records = { records = { { program = "pi" } } } }), "pi", "caller from resume record")
eq(caller({ program_resume_records = { records = {} }, program_status = { records = { { app = "x", effective_app = "claude-code" } } } }), "claude", "caller from program_status alias")
eq(caller({ process = { foreground = { name = "2.1.337", argv0 = "claude", invoked_path = "/opt/x/.local/bin/claude" } } }), "claude", "caller from claude process")
eq(caller({ process = { foreground = { name = "node", script = "/opt/x/node_modules/.bin/pi" } } }), "pi", "caller from node script")
eq(caller({ process = { foreground = { name = "omp", argv0 = "omp" } } }), "omp", "caller from bun binary")
eq(caller({ process = { foreground = { name = "vim" } } }), nil, "caller unknown process")
util.cfg.agents.shell.cmd = { "zsh" }
eq(caller({ process = { foreground = { name = "zsh" } } }), nil, "caller shell is never an agent")
util.cfg.agents.shell.cmd = nil
eq(caller({ program_resume_records = { records = { { program = "claude" } } } }, { block_id = "block:t" }), nil, "caller needs session_id")
eq(caller({ program_resume_records = { records = { { program = "claude" } } } }, { session_id = "session:t" }), nil, "caller needs block_id")
eq(caller({ program_resume_records = { records = { { program = "claude" } } } }), "claude", "caller prefers base key over _plan")
eq(with_calls({ process = { foreground = { name = "vim" } } }, function() return select(2, agents.resolve_agent("self", cctx)) end), "agy", "self falls back to default")
eq(with_calls({ program_resume_records = { records = { { program = "codex" } } } }, function() return select(2, agents.resolve_agent("self", cctx)) end), "codex", "self resolves to the caller")
util.cfg.agent_order = { "claude_plan", "claude" }
eq(caller({ program_resume_records = { records = { { program = "claude" } } } }), "claude", "caller skips _plan listed first")
util.cfg.agent_order = { "claude_plan" }
eq(caller({ program_resume_records = { records = { { program = "claude" } } } }), "claude_plan", "caller falls back to a _plan key")
util.cfg.agent_order = config.defaults.agent_order
local orig_action, orig_window = rex.action, rex.session.new_window
local made
rex.action = function() end
rex.session.new_window = function(a) made = a; return {} end
agents.setup()
rex.action = orig_action
local function swarm_labels(ctx, args)
  made = nil
  with_calls({ program_resume_records = { records = { { program = "pi" } } } }, function() util.actions.swarm_grid(ctx, args) end)
  return table.concat(leaves(made.layout), ",")
end
eq(swarm_labels({ origin = "api", server = "s", session_id = "session:t", block_id = "block:t" }, { cwd = "/x" }), "pi-1,pi-2,pi-3,pi-4", "swarm without agent uses the caller")
eq(swarm_labels({ origin = "api", server = "s", session_id = "session:t", block_id = "block:t" }, { cwd = "/x", agent = "default" }), "agy-1,agy-2,agy-3,agy-4", "swarm agent=default keeps the default")
rex.session.new_window = orig_window

-- guardian rules
local rules = require("rexcraft.guardian_rules")
local gprocs = { [10] = { argv0 = "claude", name = "2.1.337" }, [11] = { name = "node", script = "vite.js" } }
local gports = rules.filter_ports({
  { port = 49152, pid = 11 }, { port = 9749, pid = 10 }, { port = 5173, pid = 11 }, { port = 5173, pid = 11 }, { port = 3000 },
}, gprocs, { claude = true, agy = true })
eq(table.concat(gports, ","), "3000,5173", "ports: ephemeral and agent-owned dropped, dup merged")
eq(#rules.filter_ports({ { port = 49151 } }, {}, {}), 1, "ports: 49151 kept")
eq(#rules.filter_ports(nil, nil, {}), 0, "ports: nil list")
eq(rules.can_rename_window({ label = "Window 3bea9a63", blocks = 1 }), true, "rename default single")
eq(rules.can_rename_window({ label = "", blocks = 1 }), true, "rename empty single")
eq(rules.can_rename_window({ label = "Window 3bea9a63", blocks = 2 }), false, "no rename with two blocks")
eq(rules.can_rename_window({ label = "mine", blocks = 1 }), false, "no rename of user label")
eq(rules.can_rename_window({ label = "app", blocks = 1 }, "app"), true, "rename own label")
eq(rules.can_rename_window(nil), false, "no rename without info")
eq(rules.zoom_match("Tests: unit", { "tests", "check" }), true, "zoom match ignores case")
eq(rules.zoom_match("my tests", { "tests" }), false, "zoom match is a prefix")
eq(rules.zoom_match("", { "tests" }), false, "zoom match empty label")

-- dispatch auto-close rules
eq(rules.resolve_auto_close(nil, "off", true), nil, "auto_close off by default")
eq(rules.resolve_auto_close(nil, 30, true), 30, "auto_close uses config delay when prompted")
eq(rules.resolve_auto_close(nil, 30, false), nil, "auto_close skips blank interactive split")
eq(rules.resolve_auto_close("off", 30, true), nil, "auto_close explicit off overrides config")
eq(rules.resolve_auto_close("on", "off", false), 30, "auto_close explicit on defaults to 30s")
eq(rules.resolve_auto_close("on", 10, false), 10, "auto_close explicit on inherits config delay")
eq(rules.resolve_auto_close("0", "off", false), 0, "auto_close explicit 0s allowed")
eq(pcall(rules.resolve_auto_close, "later", "off", true), false, "auto_close invalid value raises")
eq(pcall(rules.resolve_auto_close, "inf", "off", true), false, "auto_close inf raises")
eq(rules.auto_close_action("working", false), "working", "auto_close working marks seen")
eq(rules.auto_close_action("done", false), "noop", "auto_close ignores done before working")
eq(rules.auto_close_action("done", true), "schedule", "auto_close schedules on done after working")
eq(rules.auto_close_action("blocked", true), "cancel", "auto_close cancels on blocked")
eq(rules.auto_close_action("error", true), "cancel", "auto_close cancels on error")
local acpath = os.tmpname()
eq(rules.arm_auto_close(acpath, "block:a", 15, 1000, rex.json.decode, rex.json.encode), true, "arm_auto_close writes")
eq(rules.read_auto_close(acpath, rex.json.decode)["block:a"].delay, 15, "read_auto_close roundtrip")
local acp, acc = rules.prune_auto_close(rules.read_auto_close(acpath, rex.json.decode), { ["block:other"] = true })
eq(acc, true, "prune_auto_close drops dead block")
eq(next(acp), nil, "prune_auto_close empty after drop")
eq(rules.disarm_auto_close(acpath, "block:a", rex.json.decode, rex.json.encode), true, "disarm_auto_close removes entry")
eq(rules.read_auto_close(acpath, rex.json.decode)["block:a"], nil, "disarm_auto_close persisted")
os.remove(acpath)

-- closed-window history
local history = require("rexcraft.history")
eq(find(base_list, "reopen_window", "alt+cmd+l>r") ~= nil, true, "reopen_window default key")
eq(history.is_ephemeral_label("rexcraft settings"), true, "ephemeral settings label")
eq(history.is_ephemeral_label("agy subagent abc123"), true, "ephemeral subagent label")
eq(history.is_ephemeral_label("Subagents"), true, "ephemeral Subagents tab")
eq(history.is_ephemeral_label("Explore: list", "rexcraft-tail"), true, "ephemeral rexcraft-tail proc")
eq(history.is_ephemeral_label("agy · demo"), false, "real agent label kept")
eq(history.is_session_cmd({ "agy", "--conversation", "111" }), true, "agy --conversation is session cmd")
eq(history.is_session_cmd({ "claude", "--resume", "abc" }), true, "claude --resume is session cmd")
eq(history.is_session_cmd({ "codex", "resume", "abc" }), true, "codex resume is session cmd")
eq(history.is_session_cmd({ "npm", "run", "dev" }), false, "npm run dev is not session cmd")
eq(history.is_session_cmd({ "lazygit" }), false, "lazygit is not session cmd")

local picked_res = history.pick_resume({
  records = {
    { chosen = true, trusted = false, command = { "evil" } },
    { chosen = false, trusted = true, command = { "older" } },
    { chosen = true, trusted = true, command = { "agy", "--conversation", "111" }, cwd = "/work/demo", program = "agy", env = { SECRET = "nope" } },
  },
})
eq(picked_res.command[1], "agy", "pick_resume chooses trusted+chosen command")
eq(picked_res.command[3], "111", "pick_resume preserves args")
eq(picked_res.cwd, "/work/demo", "pick_resume keeps cwd")
eq(picked_res.env, nil, "pick_resume never copies env")
eq(history.pick_resume({ records = { { chosen = true, trusted = false, command = { "x" } } } }), nil, "pick_resume rejects untrusted")

local demo_win = {
  window_id = "window:1",
  label = "demo",
  layers = {
    {
      kind = "tiled",
      layout = {
        split = {
          direction = "horizontal",
          ratio = 0.6,
          before = { block_id = "block:1" },
          after = { block_id = "block:2" },
        },
      },
      blocks = {
        { block_id = "block:1", label = "agy · demo", creator_name = util.TERMINAL },
        { block_id = "block:2", label = "demo@main", creator_name = util.TERMINAL },
      },
    },
  },
}
local bstates = {
  ["block:1"] = { dir = "/work/demo", resume = picked_res },
  ["block:2"] = { dir = "/work/demo" },
}
local snap = history.snapshot_window("session:1", demo_win, bstates, 1000)
eq(snap.kind, "window", "snapshot kind")
eq(snap.label, "demo", "snapshot label")
eq(#snap.panes, 2, "snapshot pane count")
eq(snap.layout.split.direction, "horizontal", "snapshot split direction")
eq(snap.layout.split.ratio, 0.6, "snapshot split ratio")
eq(snap.layout.split.before.block.command[1], "agy", "snapshot preserves resume command")
eq(snap.layout.split.after.block.command, nil, "snapshot shell pane has no command")

-- ephemeral-only window is skipped
local eph_win = {
  window_id = "window:e",
  label = "rexcraft settings",
  layers = { { kind = "tiled", layout = { block_id = "block:e" }, blocks = { { block_id = "block:e", label = "rexcraft settings", creator_name = util.TERMINAL } } } },
}
eq(history.snapshot_window("session:1", eph_win, { ["block:e"] = { dir = "/tmp" } }, 1000), nil, "ephemeral window not snapshotted")

-- push dedup and max cap, prune_live, find_index, remove_at
local list = history.push({}, snap, 2)
local snap2 = history.snapshot_pane("session:1", "block:9", { dir = "/work/api", proc = "nvim", window_id = "window:2" }, "nvim · api", 1060)
list = history.push(list, snap2, 2)
eq(#list, 2, "push keeps two")
eq(list[1].label, "nvim · api", "push prepends newest")
list = history.push(list, snap, 2)
eq(#list, 2, "push deduplicates same window_id")
eq(list[1].window_id, "window:1", "deduped entry moves to front")
local snap3 = history.snapshot_pane("session:1", "block:10", { dir = "/work/web" }, "web", 1120)
list = history.push(list, snap3, 2)
eq(#list, 2, "push enforces cap")
eq(history.find_index(list, "DEMO"), 2, "find_index matches case-insensitively")
eq(history.find_index(list, "missing"), nil, "find_index returns nil on miss")
local pruned, changed, restored = history.prune_live(list, { ["window:1"] = true }, {})
eq(changed, true, "prune_live flags removal")
eq(#pruned, 1, "prune_live drops restored window")
eq(restored.window_id, "window:1", "prune_live returns restored entry")
eq(#history.remove_at(list, 1), 1, "remove_at drops chosen entry")

-- double-open guards: recent_reopen & find_live_duplicate
local lr = { at = 2000, session_id = "session:1", window_id = "window:live", label = "demo" }
eq(history.recent_reopen(lr, { ["window:live"] = "session:1" }, 2005, 10) ~= nil, true, "recent_reopen hits within cooldown while live")
eq(history.recent_reopen(lr, {}, 2005, 10), nil, "recent_reopen clears if window closed again")
eq(history.recent_reopen(lr, { ["window:live"] = "session:1" }, 2015, 10), nil, "recent_reopen expires after cooldown")

eq(history.cmd_key({ "/opt/bin/agy", "--conversation", "111" }, "/x"), history.cmd_key({ "agy", "--conversation", "111" }, "/y"), "cmd_key normalizes exe path for session commands")
eq(history.cmd_key({ "lazygit" }, "/a") ~= history.cmd_key({ "lazygit" }, "/b"), true, "cmd_key scopes bare commands by cwd")

local live_same_cmd = {
  { session_id = "session:2", window_id = "window:99", label = "other", panes = { { block_id = "block:99", cwd = "/work/demo", command = { "/usr/local/bin/agy", "--conversation", "111" } } } },
}
local d_cmd = history.find_live_duplicate(snap, live_same_cmd, "session:1")
eq(d_cmd ~= nil and d_cmd.reason, "same_command", "find_live_duplicate catches already-running conversation")
eq(d_cmd.window_id, "window:99", "find_live_duplicate returns live window_id")

local shell_snap = history.snapshot_window("session:1", {
  window_id = "window:s1",
  label = "api",
  layers = { { kind = "tiled", layout = { block_id = "block:s1" }, blocks = { { block_id = "block:s1", label = "api", creator_name = util.TERMINAL } } } },
}, { ["block:s1"] = { dir = "/work/api" } }, 1000)
local live_same_tab = {
  { session_id = "session:1", window_id = "window:s2", label = "api", panes = { { block_id = "block:s2", cwd = "/work/api" } } },
}
local d_tab = history.find_live_duplicate(shell_snap, live_same_tab, "session:1")
eq(d_tab ~= nil and d_tab.reason, "same_tab", "find_live_duplicate catches identical open tab")
eq(history.find_live_duplicate(shell_snap, live_same_tab, "session:other"), nil, "same_tab is scoped to target session")

-- command resolution & layout rebuild
eq(table.concat(history.collect_commands(snap.layout), ","), "agy", "collect_commands finds bare executables")
local rex_lay = history.to_rex_layout(snap.layout, { agy = "/opt/bin/agy" })
eq(rex_lay.split.direction, "horizontal", "rebuilt layout direction")
eq(rex_lay.split.before.block.options.command[1], "/opt/bin/agy", "rebuilt layout resolves command path")
eq(rex_lay.split.after.block.options.cwd, "/work/demo", "rebuilt layout keeps shell cwd")
eq(history.format_age(1000, 1045), "45s ago", "format_age seconds")
eq(history.format_age(1000, 1180), "3m ago", "format_age minutes")
eq(history.format_age(1000, 8200), "2h ago", "format_age hours")
eq(history.format_subtitle(snap):find("2 panes", 1, true) ~= nil, true, "format_subtitle counts panes")

-- state read/write roundtrip (entries + last_reopen)
local hpath = os.tmpname()
eq(history.write_state(hpath, { entries = list, last_reopen = lr }, rex.json.encode), true, "history write_state ok")
local loaded_st = history.read_state(hpath, rex.json.decode)
eq(#loaded_st.entries, 2, "history read_state roundtrip count")
eq(loaded_st.entries[2].window_id, "window:1", "history read_state roundtrip entry")
eq(loaded_st.last_reopen.window_id, "window:live", "history read_state preserves last_reopen")
os.remove(hpath)

-- session-only recent_reopen and non-session multi-pane duplicate check
local lr_sess = { at = 2000, session_id = "session:1", label = "demo" }
eq(history.recent_reopen(lr_sess, {}, { ["session:1"] = true }, 2005, 10) ~= nil, true, "recent_reopen hits when session is live")
eq(history.recent_reopen(lr_sess, {}, {}, 2005, 10) == nil, true, "recent_reopen clears when session is gone")
local multi_snap = {
  label = "dev",
  panes = {
    { cwd = "/work/app", command = { "lazygit" } },
    { cwd = "/work/app", command = { "claude", "--resume", "s99" } },
  },
}
local live_lone_lg = {
  { session_id = "session:1", window_id = "window:lg", label = "git", panes = { { block_id = "block:lg", cwd = "/work/app", command = { "lazygit" } } } },
}
eq(history.find_live_duplicate(multi_snap, live_lone_lg, "session:1"), nil, "lone live lazygit does not block multi-pane restore")

-- config.load opts.settings, removed swarms, and resize palette-only override
local cfg_with_settings = config.load({ settings = { ["dispatch.auto_close"] = 10 } })
eq(cfg_with_settings.dispatch.auto_close, 10, "config.load applies opts.settings")
local dropped_swarm_list = config.resolve_bindings(config.merge(config.defaults, {
  swarms = { grid = false },
  keys = { override = { resize = { key = false } } },
}))
eq(find(dropped_swarm_list, "swarm_grid"), nil, "swarms.<k> = false drops binding")
local resize_item = find(dropped_swarm_list, "resize")
eq(resize_item ~= nil and resize_item.key == false, true, "keys.override.resize = { key = false } keeps palette item without key")

-- util.resolve_names does not cache transient shell lookup failure
local calls, tmp_cache = 0, {}
local fake_lookups = {
  path = function() return {} end,
  shell = function()
    calls = calls + 1
    if calls == 1 then return nil end
    return { transient_test_tool_xyz = "/bin/transient_test_tool_xyz" }
  end,
}
local r1 = util.resolve_names({ "transient_test_tool_xyz" }, tmp_cache, fake_lookups)
eq(r1.transient_test_tool_xyz, nil, "resolve_names returns nil on shell failure")
eq(tmp_cache.transient_test_tool_xyz, nil, "resolve_names does not cache false on shell failure")
local r2 = util.resolve_names({ "transient_test_tool_xyz" }, tmp_cache, fake_lookups)
eq(r2.transient_test_tool_xyz, "/bin/transient_test_tool_xyz", "resolve_names retries after transient shell failure")

print("unit: " .. n .. " passed")
