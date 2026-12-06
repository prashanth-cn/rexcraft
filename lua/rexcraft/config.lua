-- rexcraft/config.lua — defaults, config file loading and merging (pure: no rex.* calls)

local M = {}

-- seq is "agent" or "layout" (prefixed with that leader); key=false means palette and help only
local function bind(id, seq, key, action, args, title, subtitle)
  return { id = id, seq = seq or nil, key = key, action = action, args = args, title = title, subtitle = subtitle }
end

local BINDINGS = {
  bind("help", nil, "alt+cmd+/", "rexcraft_help", nil, "Help and command launcher", "Search every Rexcraft command"),
  bind("project_open", nil, "shift+cmd+o", "project_open", nil, "Open project…", "Pick a folder under your projects dir"),
  bind("project_workspace", nil, "alt+cmd+o", "project_workspace", nil, "Project workspace", "Agent, dev server and git for the current repo"),
  bind("float_lazygit", nil, "alt+cmd+g", "float_lazygit", nil, "Floating lazygit", "Lazygit overlay in the current repo"),
  bind("float_shell", nil, "alt+cmd+s", "float_shell", nil, "Floating shell", "Scratch shell overlay in this directory"),
  bind("git_new_branch", nil, "alt+cmd+b", "git_new_branch", nil, "New git branch…", "Ask for a name, then run git switch -c"),
  bind("focus_zen", nil, "alt+cmd+z", "focus_zen", nil, "Zen focus mode", "Zoom the pane and toggle the sidebar"),
  bind("activity", nil, "alt+cmd+.", "client.sidebar.activity.by_priority", nil, "Activity inbox", "Sidebar sorted Blocked, Error, Done, Working"),

  bind("agent_dispatch", "agent", "d", "agent_dispatch", nil, "Dispatch agent…", "Pick agent and placement, then a prompt"),
  bind("agent_split", "agent", "s", "agent_dispatch", { agent = "default", placement = "split_right", prompt = "" }, "Agent in split", "Default agent in a split on the right"),
  bind("agent_float", "agent", "f", "agent_dispatch", { agent = "default", placement = "float" }, "Floating agent", "Default agent in a centered overlay"),
  bind("agent_diff", "agent", "p", "float_agent_diff", nil, "Agent and diff", "Floating agent beside lazygit"),
  bind("swarm_grid", "agent", "t", "swarm_grid", { swarm = "grid" }, nil, "Parallel workers in a grid, in a new tab"),
  bind("swarm_stack", "agent", "3", "swarm_grid", { swarm = "stack" }, nil, "One lead and stacked workers in a new tab"),
  bind("agent_session", "agent", "n", "agent_dispatch", { agent = "default", placement = "new_session" }, "Agent in new session", "Default agent in a fresh session"),
  bind("agent_worktree", "agent", "w", "agent_dispatch", { agent = "default", placement = "worktree_tab" }, "Agent in worktree", "Default agent in a new git worktree tab"),
  bind("claude_split", "agent", "c", "agent_dispatch", { agent = "claude", placement = "split_right", prompt = "" }, "Claude in split", "Claude Code in a split on the right"),
  bind("claude_float", "agent", "shift+c", "agent_dispatch", { agent = "claude", placement = "float" }, "Floating Claude", "Claude Code in a centered overlay"),
  bind("codex_split", "agent", "o", "agent_dispatch", { agent = "codex", placement = "split_right", prompt = "" }, "Codex in split", "Codex in a split on the right"),
  bind("codex_float", "agent", "shift+o", "agent_dispatch", { agent = "codex", placement = "float" }, "Floating Codex", "Codex in a centered overlay"),
  bind("agy_split", "agent", "g", "agent_dispatch", { agent = "agy", placement = "split_right", prompt = "" }, "agy in split", "Antigravity in a split on the right"),
  bind("agy_float", "agent", "shift+g", "agent_dispatch", { agent = "agy", placement = "float" }, "Floating agy", "Antigravity in a centered overlay"),
  bind("mission_control", "agent", "m", "mission_control", nil, "Mission Control", "Jump to any agent pane in any session"),
  bind("agent_activity", "agent", "a", "client.sidebar.activity.by_priority", nil, "Activity inbox", "Sidebar sorted Blocked, Error, Done, Working"),
  bind("agent_remote", "agent", "r", "agent_remote", nil, "Remote host…", "Dispatch an agent to a remote host"),
  bind("run_in_split", "agent", "x", "run_in_split", nil, "Run command in split…", "Kept-open split; zooms when it fails"),
  bind("agent_help", "agent", "h", "rexcraft_help", nil, "Help and command launcher", "Search every Rexcraft command"),

  bind("pane_float", "layout", "f", "pane.float", nil, "Float pane", "Turn the focused pane into a floating pane"),
  bind("pane_minimize", "layout", "m", "pane.minimize_floating", nil, "Minimize floating pane", "Stash the focused floating pane"),
  bind("pane_minimize_all", "layout", "shift+m", "pane.minimize_all_floating", nil, "Minimize all floating panes", "Stash every floating pane in this tab"),
  bind("layout_zen", "layout", "z", "focus_zen", nil, "Zen focus mode", "Zoom the pane and toggle the sidebar"),
  bind("pane_balance", "layout", "b", "pane.balance", nil, "Balance panes", "Make the split sizes equal"),
  bind("layout_lazygit", "layout", "g", "float_lazygit", nil, "Floating lazygit", "Lazygit overlay in the current repo"),
  bind("layout_shell", "layout", "s", "float_shell", nil, "Floating shell", "Scratch shell overlay in this directory"),
  bind("promote_tab", "layout", "p", "promote_tab_to_session", nil, "Promote tab to session…", "Move this tab and its processes to a new session"),
  bind("reopen_window", "layout", "r", "reopen_window", nil, "Reopen closed tab", "Undo the last close, or restore from history"),
  bind("tab_unread", "layout", "u", "client.tab.unread", nil, "Mark tab unread", "Flag the current tab as unread"),
  bind("tab_mute", "layout", "q", "client.tab.mute", nil, "Mute tab", "Silence notifications from the current tab"),
  bind("tab_next_session", "layout", "n", "client.tab.move_to_next_session", nil, "Move tab to next session", "Send this tab to the next session"),
  bind("tab_prev_session", "layout", "shift+n", "client.tab.move_to_previous_session", nil, "Move tab to previous session", "Send this tab to the previous session"),
  bind("pane_to_tab", "layout", "c", "pane.move_to_new_tab", nil, "Move pane to new tab", "Break the focused pane out into its own tab"),
  bind("layout_help", "layout", "h", "rexcraft_help", nil, "Help and command launcher", "Search every Rexcraft command"),
  bind("settings", "layout", ",", "rexcraft_settings", nil, "Settings…", "Turn rexcraft features on or off"),

  bind("resize", nil, false, "client.mode.enter", { name = "resize" }, "Resize mode", "hjkl or arrows resize, = balances, Enter exits"),
  bind("git_stage_pick", nil, false, "git_stage_pick", nil, "Git stage files…", "Multi-select unstaged files"),
  bind("guardian_start", nil, false, "guardian_start", nil, "Start guardian daemon", "Label panes, find ports, zoom failed tests"),
  bind("rexcraft_docs", nil, false, "rexcraft_docs", nil, "Rexcraft docs", "Read the README in a floating viewer"),
}

M.defaults = {
  default_agent = "agy",
  agent_order = { "agy", "agy_plan", "claude", "claude_plan", "codex", "opencode", "pi", "omp", "copilot", "droid", "shell" },
  agents = {
    agy = { title = "Antigravity", label = "agy", cmd = { "agy" }, prompt_flag = "-i", panes = true },
    agy_plan = { title = "Antigravity (plan)", label = "agy-plan", cmd = { "agy", "--mode", "plan" }, prompt_flag = "-i" },
    claude = { title = "Claude Code", label = "claude", cmd = { "claude" }, panes = true },
    claude_plan = { title = "Claude Code (plan)", label = "claude-plan", cmd = { "claude", "--permission-mode", "plan" } },
    codex = { title = "Codex", label = "codex", cmd = { "codex", "--no-daemon" }, panes = true },
    opencode = { title = "OpenCode", label = "opencode", cmd = { "opencode" }, prompt_flag = "--prompt", panes = true },
    pi = { title = "Pi", label = "pi", cmd = { "pi" }, panes = true },
    omp = { title = "oh-my-pi", label = "omp", cmd = { "omp" }, panes = true },
    copilot = { title = "GitHub Copilot", label = "copilot", cmd = { "copilot" }, prompt_flag = "-i", panes = true },
    droid = { title = "Droid", label = "droid", cmd = { "droid" }, panes = true },
    shell = { title = "Shell", label = "shell" },
  },
  swarms = {
    grid = { workers = 4, layout = "grid" },
    stack = { workers = 3, layout = "master_stack", lead_ratio = 0.54 },
  },
  ratios = { split_right = 0.58, split_below = 0.62, run_in_split = 0.65 },
  floats = {
    agent = { 0.09, 0.07, 0.82, 0.84 },
    lazygit = { 0.06, 0.06, 0.88, 0.88 },
    shell = { 0.12, 0.12, 0.76, 0.74 },
    pair = { 0.05, 0.06, 0.90, 0.88 },
    reader = { 0.12, 0.06, 0.76, 0.88 },
    settings = { 0.18, 0.08, 0.64, 0.84 },
    watch = { 0.56, 0.50, 0.42, 0.46 },
  },
  workspace = { git = true },
  guardian = { enabled = true, labels = true, ports = true, zoom_on_fail = true, zoom_labels = { "tests", "check", "build" } },
  keys = {
    leaders = { agent = "ctrl+space", layout = "alt+cmd+l" },
    resize = "alt+cmd+r",
    resize_steps = { 5, 15 },
    resize_mode = {
      left = { "h", "left" }, down = { "j", "down" }, up = { "k", "up" }, right = { "l", "right" },
      balance = { "=" }, exit = { "enter" },
    },
    hint = "shift+/",
    override = {},
    add = {},
  },
  subagents = { watch = "off", close_after = 30 },
  dispatch = { auto_close = "off" },
  resume = { agy = true, omp = true, droid = true, nvim = true, lazygit = true, htop = true, npm_dev = true },
  shell = { browser = true, aliases = true },
  bindings = BINDINGS,
}

-- Keys that default to nil but are valid in a config file
local EXTRA_KEYS = { repo_dir = true, projects_dir = true, viewer = true, settings = true }

function M.path()
  local env = os.getenv("REXCRAFT_CONFIG")
  if env and env ~= "" then return env end
  local base = os.getenv("XDG_CONFIG_HOME")
  if not base or base == "" then base = (os.getenv("HOME") or "") .. "/.config" end
  return base .. "/rexcraft/config.lua"
end

function M.read(path)
  local f = io.open(path, "r")
  if not f then return {} end
  f:close()
  local chunk, err = loadfile(path)
  if not chunk then error("rexcraft: config " .. path .. ": " .. tostring(err), 0) end
  local ok, res = pcall(chunk)
  if not ok then error("rexcraft: config " .. path .. ": " .. tostring(res), 0) end
  if type(res) ~= "table" then
    error("rexcraft: config " .. path .. ": must return a table", 0)
  end
  return res
end

local function copy(v)
  if type(v) ~= "table" then return v end
  local out = {}
  for k, x in pairs(v) do out[k] = copy(x) end
  return out
end

-- Deep merge of string-keyed tables; arrays replace whole; false overrides a boolean, else deletes the key (kept under keys.override)
function M.merge(base, over, keep_false)
  local out = copy(base or {})
  for k, v in pairs(over or {}) do
    if v == false then
      if keep_false or type(out[k]) == "boolean" then out[k] = false else out[k] = nil end
    elseif type(v) == "table" and #v == 0 and type(out[k]) == "table" and #out[k] == 0 then
      out[k] = M.merge(out[k], v, keep_false or k == "override")
    else
      out[k] = copy(v)
    end
  end
  return out
end

local function expand(p, home)
  if type(p) ~= "string" then return p end
  if p == "~" then return home end
  if p:sub(1, 2) == "~/" then return home .. p:sub(2) end
  return p
end

-- Agents without a title use their key; agents missing from agent_order follow it, sorted
function M.normalize_agents(cfg)
  local listed, extra = {}, {}
  for _, k in ipairs(cfg.agent_order or {}) do listed[k] = true end
  for k, a in pairs(cfg.agents) do
    a.title = a.title or k
    if not listed[k] then extra[#extra + 1] = k end
  end
  table.sort(extra)
  cfg.agent_order = cfg.agent_order or {}
  for _, k in ipairs(extra) do cfg.agent_order[#cfg.agent_order + 1] = k end
end

local function check_keys(cfg)
  for k in pairs(cfg) do
    if M.defaults[k] == nil and not EXTRA_KEYS[k] then
      error("rexcraft: unknown config key '" .. tostring(k) .. "'", 0)
    end
  end
  if (cfg.subagents or {}).agents ~= nil then
    error("rexcraft: subagents.agents was replaced by agents.<name>.watch", 0)
  end
end

M.HARNESS_ORDER = { "claude", "agy", "codex", "opencode", "pi", "omp", "copilot", "droid" }
M.HARNESSES = {
  claude = { watch = true }, agy = { watch = true }, codex = { watch = true }, opencode = { watch = false },
  pi = { watch = false }, omp = { watch = true }, copilot = { watch = false }, droid = { watch = false },
}
M.WATCH = { "off", "split", "tab", "float" }
M.AUTO_CLOSE = { "off", 0, 10, 30, 60, 300 }

function M.get_path(t, key)
  for part in tostring(key):gmatch("[^.]+") do
    if type(t) ~= "table" then return nil end
    t = t[part]
  end
  return t
end

function M.set_path(t, key, v)
  local parts = {}
  for part in tostring(key):gmatch("[^.]+") do parts[#parts + 1] = part end
  for i = 1, #parts - 1 do
    local nxt = t[parts[i]]
    if nxt == nil then
      nxt = {}
      t[parts[i]] = nxt
    elseif type(nxt) ~= "table" then
      error("rexcraft: setting " .. key .. ": " .. parts[i] .. " is not a table", 0)
    end
    t = nxt
  end
  t[parts[#parts]] = v
end

local BOOL = { true, false }

-- Ordered toggle rows: { key, group, title, values, default }
function M.settings_schema(cfg)
  local rows = {}
  local function row(key, group, title, values, default)
    rows[#rows + 1] = { key = key, group = group, title = title, values = values, default = default }
  end
  local present = {}
  for _, h in ipairs(M.HARNESS_ORDER) do
    if cfg.agents[h] then present[#present + 1] = h end
  end
  for _, h in ipairs(present) do
    row("agents." .. h .. ".panes", "Agents", cfg.agents[h].title .. ": opens Rex panes", BOOL, true)
  end
  local watch = { "default", "off", "split", "tab", "float" }
  for _, h in ipairs(present) do
    if M.HARNESSES[h].watch then
      row("agents." .. h .. ".watch", "Subagent panes", cfg.agents[h].title .. ": subagent panes", watch, "default")
    end
  end
  row("subagents.watch", "Subagent panes", "Subagent panes by default", M.WATCH, "off")
  row("subagents.close_after", "Subagent panes", "Seconds a finished subagent pane stays", { 0, 10, 30, 60, 300 }, 30)
  row("guardian.labels", "Guardian", "Label tabs and agent panes", BOOL, true)
  row("guardian.ports", "Guardian", "Detect ports", BOOL, true)
  row("guardian.zoom_on_fail", "Guardian", "Zoom a failed tests, check or build pane", BOOL, true)
  row("workspace.git", "Workspace", "Git tab in project workspaces", BOOL, true)
  for _, name in ipairs({ "agy", "omp", "droid", "nvim", "lazygit", "htop", "npm_dev" }) do
    row("resume." .. name, "Resume rules", "Resume " .. name, BOOL, true)
  end
  row("shell.browser", "Shell", "BROWSER set to rex open", BOOL, true)
  row("shell.aliases", "Shell", "Aliases rdo, rls, ropen, rcap", BOOL, true)
  row("dispatch.auto_close", "Dispatch", "Auto-close finished dispatched panes", M.AUTO_CLOSE, "off")
  return rows
end

function M.apply_settings(cfg, settings)
  local known = {}
  for _, r in ipairs(M.settings_schema(cfg)) do known[r.key] = r end
  local keys = {}
  for k in pairs(settings) do keys[#keys + 1] = k end
  table.sort(keys)
  for _, k in ipairs(keys) do
    local r, v = known[k], settings[k]
    if r then
      local ok = false
      for _, allowed in ipairs(r.values) do
        if allowed == v then ok = true end
      end
      if not ok then error("rexcraft: setting " .. k .. ": " .. tostring(v) .. " is not allowed", 0) end
      if v == "default" and r.default == "default" then v = nil end
      M.set_path(cfg, k, v)
    end
  end
end

function M.watch_for(cfg, h)
  local a = cfg.agents[h]
  if not (M.HARNESSES[h] and M.HARNESSES[h].watch and a) then return "off" end
  if a.watch ~= nil then return a.watch end
  return cfg.subagents.watch
end

function M.runtime(cfg)
  local agents = {}
  for _, h in ipairs(M.HARNESS_ORDER) do
    agents[h] = { panes = (cfg.agents[h] or {}).panes == true, watch = M.watch_for(cfg, h) }
  end
  return {
    agents = agents,
    close_after = cfg.subagents.close_after,
    watch_bounds = cfg.floats.watch,
    labels = cfg.guardian.labels == true,
    dispatch = { auto_close = cfg.dispatch.auto_close },
    shell = { browser = cfg.shell.browser == true, aliases = cfg.shell.aliases == true },
  }
end

function M.load(opts)
  local home = os.getenv("HOME")
  if not home or home == "" then error("rexcraft: HOME is not set", 0) end
  local file = M.read(M.path())
  local settings = file.settings
  if settings ~= nil and type(settings) ~= "table" then
    error("rexcraft: settings must be a table", 0)
  end
  file.settings = nil
  local cfg = M.merge(M.defaults, file)
  check_keys(cfg)
  M.normalize_agents(cfg)
  M.apply_settings(cfg, settings or {})
  local opts_copy = copy(opts or {})
  local opt_settings = opts_copy.settings
  if opt_settings ~= nil and type(opt_settings) ~= "table" then
    error("rexcraft: settings must be a table", 0)
  end
  opts_copy.settings = nil
  cfg = M.merge(cfg, opts_copy)
  check_keys(cfg)
  M.normalize_agents(cfg)
  if opt_settings then M.apply_settings(cfg, opt_settings) end
  if not (cfg.agents or {})[cfg.default_agent] then
    error("rexcraft: default_agent '" .. tostring(cfg.default_agent) .. "' is not in agents", 0)
  end
  cfg.projects_dir = expand(cfg.projects_dir, home)
  cfg.repo_dir = expand(cfg.repo_dir, home)
  if not cfg.projects_dir then
    local probe = io.open(home .. "/Projects/.")
    if probe then
      probe:close()
      cfg.projects_dir = home .. "/Projects"
    else
      cfg.projects_dir = home
    end
  end
  return cfg
end

-- Swarm picker and key-table title: the configured one, else derived from layout and workers
function M.swarm_title(sw, key)
  if not sw then return key end
  if sw.title then return sw.title end
  local n = sw.workers
  if type(n) ~= "number" then return key end
  if sw.layout == "grid" then return "Grid of " .. n end
  if sw.layout == "master_stack" then return "Lead + " .. n .. (n == 1 and " worker" or " workers") end
  return key
end

-- Resize mode keys as { key, action, args } (shift+key is the coarse step); raises on a repeated key
local MOVES = { left = true, down = true, up = true, right = true }
function M.resize_mode_binds(cfg)
  local keys = cfg.keys or {}
  local fine, coarse = (keys.resize_steps or {})[1], (keys.resize_steps or {})[2]
  local out, owner = {}, {}
  local function add(key, action, args)
    if owner[key] then error("rexcraft: resize mode key " .. key .. " bound twice (" .. owner[key] .. ", " .. action .. ")", 0) end
    owner[key] = action
    out[#out + 1] = { key = key, action = action, args = args }
  end
  local mode = keys.resize_mode or {}
  for _, name in ipairs({ "left", "down", "up", "right", "balance", "exit" }) do
    for _, key in ipairs(mode[name] or {}) do
      if MOVES[name] then
        add(key, name, { direction = name, amount = fine })
        if key:sub(1, 6) ~= "shift+" then add("shift+" .. key, name, { direction = name, amount = coarse }) end
      else
        add(key, name)
      end
    end
  end
  return out
end

-- Keys every leader adds itself: send the leader key literally, and show the hints
function M.leader_extras(cfg)
  local leaders = (cfg.keys or {}).leaders or {}
  if leaders.agent and leaders.agent == leaders.layout then
    error("rexcraft: keys.leaders agent and layout are both " .. leaders.agent, 0)
  end
  local out = {}
  for _, name in ipairs({ "agent", "layout" }) do
    local leader = leaders[name]
    if leader then
      out[#out + 1] = { id = name .. "_leader_send", key = leader .. ">" .. leader, action = "pane.send_key", args = { key = leader } }
      if (cfg.keys or {}).hint then
        out[#out + 1] = { id = name .. "_leader_hints", key = leader .. ">" .. cfg.keys.hint, action = "client.key_hints.show" }
      end
    end
  end
  return out
end

-- Final binding list: overrides applied, leaders expanded, unusable entries dropped
function M.resolve_bindings(cfg)
  local keys = cfg.keys or {}
  local list = {}
  for _, b in ipairs(cfg.bindings or {}) do list[#list + 1] = b end
  for _, b in ipairs(keys.add or {}) do list[#list + 1] = b end
  local out, owner = {}, {}
  for _, src in ipairs(list) do
    local b = copy(src)
    local ov = (keys.override or {})[b.id]
    if type(ov) == "string" then
      b.key = ov
    elseif type(ov) == "table" then
      for k, v in pairs(ov) do b[k] = v end
    end
    local keep = ov ~= false and not (b.id == "resize" and not keys.resize)
    local explicit_no_key = type(ov) == "table" and ov.key == false
    if keep and b.id == "resize" and b.key == false and not explicit_no_key then b.key = keys.resize end
    if keep and b.seq then
      local leader = (keys.leaders or {})[b.seq]
      if not leader then
        keep = false
      elseif b.key then
        b.key = leader .. ">" .. b.key
      end
    end
    local agent = b.args and b.args.agent
    if agent == "default" then agent = cfg.default_agent end
    if keep and agent and not (cfg.agents or {})[agent] then keep = false end
    local swarm = b.args and b.args.swarm
    if keep and swarm and not (cfg.swarms or {})[swarm] then keep = false end
    if keep then
      local title = b.title
      if not title and b.args and b.args.swarm then
        title = "Swarm: " .. M.swarm_title((cfg.swarms or {})[b.args.swarm], b.args.swarm)
      end
      title = title or b.id
      if b.key then
        if owner[b.key] then
          error("rexcraft: key " .. b.key .. " bound twice (" .. owner[b.key] .. ", " .. b.id .. ")", 0)
        end
        owner[b.key] = b.id
      end
      out[#out + 1] = { id = b.id, key = b.key or false, action = b.action, args = b.args, title = title, subtitle = b.subtitle }
    end
  end
  for _, e in ipairs(M.leader_extras(cfg)) do
    if owner[e.key] then
      error("rexcraft: key " .. e.key .. " bound twice (" .. owner[e.key] .. ", " .. e.id .. ")", 0)
    end
    owner[e.key] = e.id
  end
  return out
end

return M
