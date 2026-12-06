-- rexcraft/agents.lua — agent dispatch, swarm layouts, Mission Control and remote launch

local util = require("rexcraft.util")
local config = require("rexcraft.config")
local floats = require("rexcraft.floats")
local rules = require("rexcraft.guardian_rules")

local M = {}

local PLACEMENTS = {
  split_right = true, split_below = true, float = true, new_tab = true,
  new_session = true, worktree_tab = true,
}

local function sorted_keys(t)
  local keys = {}
  for k in pairs(t or {}) do keys[#keys + 1] = k end
  table.sort(keys)
  return keys
end

-- Agent fields: title, label, cmd, prompt_flag, panes, watch, proc (process name when it differs from cmd[1])
local APP_ALIASES = {
  ["claude-code"] = "claude",
}

-- cfg.agents key whose process name is name; a base key beats its _plan variant
local function agent_for_proc(cfg, name)
  if name == nil or name == "" then return nil end
  local fallback
  for _, k in ipairs(cfg.agent_order or {}) do
    local a = cfg.agents[k]
    if k ~= "shell" and a and (a.proc or util.basename(a.cmd and a.cmd[1])) == name then
      if not k:match("_plan$") then return k end
      fallback = fallback or k
    end
  end
  return fallback
end

-- cfg.agents key of the harness running in ctx's block, or nil
function M.caller_agent(ctx, cfg)
  if type(ctx) ~= "table" or not ctx.session_id or not ctx.block_id then return nil end
  local call = { session_id = ctx.session_id, block_id = ctx.block_id }
  local function try(...)
    for _, name in ipairs({ ... }) do
      local k = agent_for_proc(cfg, name)
      if k then return k end
    end
  end
  local res = rex.block.call(util.TERMINAL, "program_resume_records", call)
  if type(res) == "table" and type(res.records) == "table" then
    for _, rec in ipairs(res.records) do
      local k = try(rec.program)
      if k then return k end
    end
  end
  res = rex.block.call(util.TERMINAL, "program_status", call)
  if type(res) == "table" and type(res.records) == "table" then
    for _, rec in ipairs(res.records) do
      local app = rec.effective_app or rec.app
      local k = try(APP_ALIASES[app] or app)
      if k then return k end
    end
  end
  res = rex.block.call(util.TERMINAL, "process", call)
  local fg = type(res) == "table" and type(res.foreground) == "table" and res.foreground or nil
  if fg then return try(util.proc_name(fg), util.basename(fg.invoked_path or "")) end
  return nil
end

-- Config agent for a key; "default" maps to cfg.default_agent, "self" to the caller's harness (ctx needed)
function M.resolve_agent(key, ctx)
  local cfg = util.cfg
  local k = key
  if k == "self" then k = M.caller_agent(ctx, cfg) end
  if k == nil or k == "default" or k == "self" then k = cfg.default_agent end
  local a = cfg.agents[k]
  if not a then error("rexcraft: unknown agent '" .. tostring(k) .. "'", 0) end
  return a, k
end

-- First word of every configured agent command (shell has none)
local function cmd_names(cfg, extra)
  local names = { extra }
  for _, key in ipairs(cfg.agent_order or {}) do
    local a = cfg.agents[key]
    if a and a.cmd and a.cmd[1] then names[#names + 1] = a.cmd[1] end
  end
  return names
end

-- cmd[1] stays bare when Rex's PATH has it; otherwise it becomes the absolute path the interactive shell finds (not for remote hosts)
function M.build_cmd(a, prompt, remote)
  if not a.cmd then return nil end
  local cmd = {}
  for i, v in ipairs(a.cmd) do cmd[i] = v end
  if not remote then cmd[1] = util.resolve_cmds(cmd_names(util.cfg, cmd[1]))[cmd[1]] or cmd[1] end
  if prompt and prompt ~= "" then
    if a.prompt_flag then cmd[#cmd + 1] = a.prompt_flag end
    cmd[#cmd + 1] = prompt
  end
  return cmd
end

-- chain(dir, {n1..nk}) = n1 or split(dir, 1/k, n1, chain(rest))
local function chain(split, nodes, first)
  first = first or 1
  local left = #nodes - first + 1
  if left <= 1 then return nodes[first] end
  return split(1 / left, nodes[first], chain(split, nodes, first + 1))
end

function M.swarm_layout(swarm, agent, dir, ctx)
  local cfg = util.cfg
  local sw = cfg.swarms[swarm]
  if not sw then error("rexcraft: unknown swarm '" .. tostring(swarm) .. "'", 0) end
  local n = sw.workers
  if type(n) ~= "number" or n < 1 or n ~= math.floor(n) then
    error("rexcraft: swarm '" .. swarm .. "' needs workers >= 1, got " .. tostring(n), 0)
  end
  local ratio = sw.lead_ratio or 0.54
  if sw.layout == "master_stack" and not (type(ratio) == "number" and ratio > 0 and ratio < 1) then
    error("rexcraft: swarm '" .. swarm .. "' lead_ratio must be between 0 and 1, got " .. tostring(ratio), 0)
  end
  local a = M.resolve_agent(agent, ctx)
  local cmd = M.build_cmd(a, nil, ctx ~= nil and ctx.server ~= nil)
  local function worker(label)
    return util.block{ label = a.label .. "-" .. label, cwd = dir, command = cmd }
  end
  local workers = {}
  for i = 1, n do workers[i] = worker(tostring(i)) end

  if sw.layout == "grid" then
    local cols = math.ceil(math.sqrt(#workers))
    local rows = {}
    for i = 1, #workers, cols do
      local row = {}
      for j = i, math.min(i + cols - 1, #workers) do row[#row + 1] = workers[j] end
      rows[#rows + 1] = chain(util.hsplit, row)
    end
    return chain(util.vsplit, rows)
  elseif sw.layout == "master_stack" then
    return util.hsplit(ratio, worker("lead"), chain(util.vsplit, workers))
  end
  error("rexcraft: unknown swarm layout '" .. tostring(sw.layout) .. "'", 0)
end

-- Optionally create a sibling git worktree so parallel agents never collide
local function create_worktree(repo_root, wt_name)
  local slug = util.slug(wt_name)
  local parent = repo_root:match("^(.*)/[^/]+$")
  if not parent or parent == "" then parent = util.cfg.projects_dir end
  local wt_path = parent .. "/" .. util.basename(repo_root) .. "-wt-" .. slug
  local branch = "wt/" .. slug

  local exists = util.exec({ "git", "show-ref", "--verify", "--quiet", "refs/heads/" .. branch }, { cwd = repo_root, timeout = 5 })
  if exists and exists.ok then
    local r2, err2 = util.exec({ "git", "worktree", "add", wt_path, branch }, { cwd = repo_root, timeout = 15 })
    if not (r2 and r2.ok) then
      error("rexcraft: git worktree failed: " .. util.trim(r2 and r2.stderr or tostring(err2)), 0)
    end
    return wt_path, branch
  end
  local r, err = util.exec({ "git", "worktree", "add", "-b", branch, wt_path }, { cwd = repo_root, timeout = 15 })
  if r == nil then
    error("rexcraft: git worktree failed: " .. tostring(err), 0)
  end
  if not r.ok then
    error("rexcraft: git worktree failed: " .. util.trim(r.stderr), 0)
  end
  return wt_path, branch
end

local STATE_PRIORITY = { blocked = 1, error = 2, working = 3, done = 4, idle = 5, none = 6 }
local STATE_ICON = { blocked = "star", error = "star", working = "terminal", done = "plus", idle = "clock", none = "terminal" }

local function summarize_block_status(session_id, block_id)
  local status_res = rex.block.call(util.TERMINAL, "program_status", { session_id = session_id, block_id = block_id })
  local best_state, best_rank, best_app, best_kind = "none", STATE_PRIORITY.none, nil, nil
  if type(status_res) == "table" and type(status_res.records) == "table" then
    for _, rec in ipairs(status_res.records) do
      local st = rec.state or "none"
      local rank = STATE_PRIORITY[st] or STATE_PRIORITY.none
      if rank < best_rank then
        best_rank, best_state = rank, st
        best_app = rec.effective_app or rec.app
        best_kind = rec.kind
      end
    end
  end

  local proc = rex.block.call(util.TERMINAL, "process", { session_id = session_id, block_id = block_id })
  local fg = type(proc) == "table" and type(proc.foreground) == "table" and proc.foreground or nil
  local fg_name = fg and util.proc_name(fg) or ""
  return {
    state = best_state,
    rank = best_rank,
    app = best_app or (fg_name ~= "" and fg_name or "shell"),
    kind = best_kind,
    cwd = fg and fg.cwd,
  }
end

function M.is_conflict(err)
  local e = tostring(err):lower()
  return e:find("%f[%w]409%f[%W]") ~= nil or e:find("%f[%w]conflict%f[%W]") ~= nil
end

-- Remote placements and worktrees can't mix; host and placement are alternatives
function M.check_target(args)
  local host = args.host ~= nil and args.host ~= ""
  local wt = args.worktree ~= nil and args.worktree ~= ""
  if args.placement ~= nil and type(args.placement) ~= "string" then
    error("rexcraft: placement must be a string", 0)
  end
  if host and args.placement ~= nil then error("rexcraft: give host or placement, not both", 0) end
  if wt and (host or (args.placement or ""):match("^remote:")) then
    error("rexcraft: worktrees are local; pass host or worktree, not both", 0)
  end
end

-- Items whose command is installed; cmds maps item id -> cmd[1] (absent for the plain shell, always kept)
function M.filter_items(items, cmds, present)
  local out = {}
  for _, it in ipairs(items) do
    local c = cmds[it.id]
    if c == nil or present[c] then out[#out + 1] = it end
  end
  return out
end

-- Pick-list items for the configured agents that are installed; order entries without an agent are skipped
function M.agent_items(cfg)
  local items, cmds, names = {}, {}, {}
  for _, key in ipairs(cfg.agent_order) do
    local a = cfg.agents[key]
    if a then
      items[#items + 1] = { id = key, title = a.title, subtitle = a.cmd and table.concat(a.cmd, " ") or "Plain shell", icon = "terminal" }
      if a.cmd and a.cmd[1] then cmds[key] = a.cmd[1]; names[#names + 1] = a.cmd[1] end
    end
  end
  return M.filter_items(items, cmds, util.resolve_cmds(names))
end

-- All terminal panes in all sessions, most urgent first; also how many sessions could not be read, and the first error
local function collect()
  local list_res, err = rex.call("session.list")
  if err ~= nil or type(list_res) ~= "table" then
    error("rexcraft: couldn't list sessions: " .. tostring(err), 0)
  end

  local attached = false
  local function view_of(sid)
    local view, verr = rex.session.view{ session_id = sid }
    if verr ~= nil and not attached and M.is_conflict(verr) then
      attached = true
      local _, aerr = rex.call("session.attach_all", { event_scope = "session" })
      if aerr ~= nil then return nil, "attach_all failed: " .. tostring(aerr) end
      view, verr = rex.session.view{ session_id = sid }
    end
    return view, verr
  end

  local entries, unreadable, first_err = {}, 0, nil
  for _, sess in ipairs(list_res.sessions or {}) do
    local view, verr = view_of(sess.session_id)
    if verr ~= nil or type(view) ~= "table" then
      unreadable = unreadable + 1
      first_err = first_err or tostring(verr or "no view")
    else
      for _, blk in ipairs(util.collect_view_blocks(view)) do
        if blk.creator_name == util.TERMINAL then
          local st = summarize_block_status(sess.session_id, blk.block_id)
          entries[#entries + 1] = {
            rank = st.rank,
            session = sess.session_id,
            session_label = sess.label or "session",
            window = blk.window_id,
            window_label = blk.window_label,
            block = blk.block_id,
            label = blk.label,
            app = st.app,
            state = st.state,
            kind = st.kind,
            cwd = st.cwd,
          }
        end
      end
    end
  end

  table.sort(entries, function(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    return a.label < b.label
  end)
  return entries, unreadable, first_err
end

local function open_remote(ctx, host, a, label, cwd, cmd)
  local remote = rex.server(host)
  local created, err = remote.call("session.create", {
    label = label,
    initial_windows = {
      { window_label = a.label, layout = util.block{ label = a.label, cwd = cwd, command = cmd } },
    },
  })
  if err ~= nil then error("rexcraft: remote session on " .. host .. " failed: " .. tostring(err), 0) end
  if ctx.client_id then
    rex.client.queue("session.select", { session_id = created.session_id })
  end
  return { host = host, session_id = created.session_id }
end

function M.setup()
  local cfg = util.cfg

  util.action{
    name = "agent_dispatch",
    title = "Rexcraft: Dispatch Agent…",
    description = "Launch a configured agent in a split, floating overlay, swarm tab, new session, git worktree or remote host.",
    category = "Rexcraft",
    keywords = "agent subagent dispatch spawn agy claude codex opencode split float swarm session remote worktree",
    args = {
      agent     = "string?",
      placement = "string?",
      prompt    = "string?",
      label     = "string?",
      cwd       = "string?",
      worktree  = "string?",
      host      = "string?",
      auto_close = "string?",
    },
    run = function(ctx, args)
      local interactive = util.interactive(ctx)
      local local_ctx = ctx.server == nil
      M.check_target(args)
      local has_host = args.host ~= nil and args.host ~= ""
      local has_worktree = args.worktree ~= nil and args.worktree ~= ""
      local dir = args.cwd
      if dir == nil and local_ctx then dir = util.cwd(ctx) or cfg.projects_dir end

      local agent_key = args.agent
      if agent_key == nil then
        if not interactive then
          agent_key = "self"
        else
          agent_key = util.ask("pick", {
            title = "Dispatch Agent",
            placeholder = "Choose an agent",
            items = M.agent_items(cfg),
          })
          if agent_key == nil then return end
        end
      end
      local a, resolved_key = M.resolve_agent(agent_key, ctx)

      local placement = args.placement
      if has_host then placement = "remote:" .. args.host end
      if placement == nil then
        if not interactive then
          placement = "split_right"
        else
          local repo_root = local_ctx and util.git_root(dir) or nil
          local items = {
            { id = "split_right", title = "Split right", subtitle = "Beside the focused pane", icon = "terminal" },
            { id = "split_below", title = "Split below", subtitle = "Under the focused pane", icon = "terminal" },
            { id = "float", title = "Floating overlay", subtitle = "Centered over the tab", icon = "star" },
            { id = "new_tab", title = "New tab", subtitle = "A tab in this session", icon = "plus" },
          }
          for _, key in ipairs(sorted_keys(cfg.swarms)) do
            local sw = cfg.swarms[key]
            items[#items + 1] = { id = "swarm:" .. key, title = "Swarm: " .. config.swarm_title(sw, key), subtitle = sw.workers .. " workers in a new tab", icon = "code" }
          end
          items[#items + 1] = { id = "new_session", title = "New session", subtitle = "A fresh session, selected in the app", icon = "folder" }
          if repo_root then
            items[#items + 1] = { id = "worktree_tab", title = "New git worktree tab", subtitle = "New branch under " .. util.pretty_path(repo_root), icon = "branch" }
          end
          for _, host in ipairs(util.remote_hosts()) do
            items[#items + 1] = { id = "remote:" .. host, title = "Remote host: " .. host, subtitle = "A new session on " .. host, icon = "server" }
          end
          placement = util.ask("pick", {
            title = "Where should " .. a.title .. " go?",
            placeholder = "Split, float, tab, swarm, session, worktree, remote",
            items = items,
          })
          if placement == nil then return end
        end
      end
      if not (PLACEMENTS[placement] or placement:match("^swarm:") or placement:match("^remote:")) then
        error("rexcraft: unknown placement '" .. placement .. "'", 0)
      end

      local wt_branch, wt_repo, wt_name = nil, nil, nil
      if placement == "worktree_tab" or has_worktree then
        if not local_ctx then error("rexcraft: worktrees need a local pane", 0) end
        wt_repo = util.git_root(dir)
        if not wt_repo then
          error("rexcraft: current directory is not inside a git repository", 0)
        end
        wt_name = args.worktree
        if not has_worktree then
          local typed = util.ask("input", {
            title = "Worktree and branch name",
            placeholder = "e.g. fix-auth",
            confirm = "Create worktree",
          })
          if typed == nil or util.trim(typed) == "" then return end
          wt_name = util.trim(typed)
        end
        if placement == "worktree_tab" then placement = "new_tab" end
      end

      local prompt = args.prompt
      if prompt == nil and interactive and a.cmd and not placement:match("^swarm:") then
        local typed = util.ask("input", {
          title = a.title .. " — initial prompt (optional)",
          placeholder = "Leave empty for a blank session",
          confirm = "Launch",
        })
        if typed == nil then return end
        prompt = util.trim(typed)
      end

      local s_name = nil
      if placement == "new_session" then
        s_name = args.label
        if (not s_name or s_name == "") and interactive then
          local typed = util.ask("input", {
            title = "New session name",
            value = util.slug(util.basename(dir or wt_name or a.label) .. "-" .. a.label),
            confirm = "Create session",
          })
          if typed == nil then return end
          s_name = util.trim(typed)
        end
      end

      if wt_repo and wt_name then
        dir, wt_branch = create_worktree(wt_repo, wt_name)
      end

      local suffix = wt_branch or (dir and util.basename(dir)) or nil
      local label = args.label or (suffix and suffix ~= "" and (a.label .. " · " .. suffix) or a.label)
      local is_remote = (not local_ctx) or placement:match("^remote:") ~= nil
      local cmd = M.build_cmd(a, prompt, is_remote)
      local auto_close_delay = nil
      if a.cmd and not is_remote then
        local has_prompt = (prompt ~= nil and prompt ~= "") and not placement:match("^swarm:")
        auto_close_delay = rules.resolve_auto_close(args.auto_close, (cfg.dispatch or {}).auto_close, has_prompt)
      end

      local function arm_result(res)
        if auto_close_delay == nil or type(res) ~= "table" then return res end
        local pdir = rules.auto_close_path():match("^(.*)/[^/]+$")
        if pdir and pdir ~= "" then util.exec({ "mkdir", "-p", "-m", "700", pdir }, { timeout = 2 }) end
        local ids = {}
        if type(res.block_ids) == "table" then
          for _, id in ipairs(res.block_ids) do ids[#ids + 1] = id end
        elseif type(res.block_id) == "string" then
          ids[#ids + 1] = res.block_id
        elseif type(res.initial_windows) == "table" then
          for _, w in ipairs(res.initial_windows) do
            for _, id in ipairs(w.block_ids or {}) do ids[#ids + 1] = id end
          end
        end
        for _, id in ipairs(ids) do rules.arm_auto_close(nil, id, auto_close_delay) end
        return res
      end

      if placement == "split_right" or placement == "split_below" then
        local split_args = {
          direction = (placement == "split_right") and "horizontal" or "vertical",
          side = "after",
          ratio = cfg.ratios[placement],
          focus = true,
          layout = util.block{ label = label, cwd = dir, command = cmd },
        }
        if ctx.block_id then split_args.anchor_id = ctx.block_id end
        local res, err = rex.session.new_split(split_args)
        if err ~= nil then error("rexcraft: split failed: " .. tostring(err), 0) end
        return arm_result(res)

      elseif placement == "float" then
        return arm_result(floats.open_float(ctx, { label = label, cwd = dir, command = cmd, bounds = cfg.floats.agent }))

      elseif placement == "new_tab" then
        local res, err = rex.session.new_window{
          window_label = label,
          focus = true,
          layout = util.block{ label = label, cwd = dir, command = cmd },
        }
        if err ~= nil then error("rexcraft: new_window failed: " .. tostring(err), 0) end
        return arm_result(res)

      elseif placement:match("^swarm:") then
        local res, err = rex.session.new_window{
          window_label = "Swarm · " .. a.label,
          focus = true,
          layout = M.swarm_layout(placement:sub(7), resolved_key, dir, ctx),
        }
        if err ~= nil then error("rexcraft: swarm tab failed: " .. tostring(err), 0) end
        return arm_result(res)

      elseif placement == "new_session" then
        if not s_name or s_name == "" then
          s_name = util.slug(util.basename(dir or a.label) .. "-" .. a.label)
        end
        local created, err = rex.call("session.create", {
          label = s_name,
          initial_windows = {
            { window_label = a.label, layout = util.block{ label = label, cwd = dir, command = cmd } },
          },
        })
        if err ~= nil then error("rexcraft: session.create failed: " .. tostring(err), 0) end
        if ctx.client_id then
          rex.client.queue("session.select", { session_id = created.session_id })
        end
        return arm_result(created)
      end

      local host = placement:sub(8)
      return open_remote(ctx, host, a, args.label or util.slug(a.label .. "-" .. host), args.cwd, cmd)
    end,
  }

  util.action{
    name = "swarm_grid",
    title = "Rexcraft: Open Swarm Tab",
    description = "Open a configured swarm (grid, lead and workers) of one agent in a new tab.",
    category = "Rexcraft",
    keywords = "swarm grid parallel workers agents tab",
    args = {
      swarm = "string?", -- a key of cfg.swarms
      agent = "string?", -- a key of cfg.agents, "default" or "self"
      cwd   = "string?",
      label = "string?",
    },
    run = function(ctx, args)
      local dir = args.cwd
      if dir == nil and ctx.server == nil then dir = util.cwd(ctx) or cfg.projects_dir end
      local agent_key = args.agent
      if agent_key == nil and not util.interactive(ctx) then agent_key = "self" end
      local a, key = M.resolve_agent(agent_key, ctx)
      local res, err = rex.session.new_window{
        window_label = args.label or ("Swarm · " .. a.label),
        focus = true,
        layout = M.swarm_layout(args.swarm or "grid", key, dir, ctx),
      }
      if err ~= nil then error("rexcraft: swarm_grid failed: " .. tostring(err), 0) end
      return res
    end,
  }

  util.action{
    name = "float_agent_diff",
    title = "Rexcraft: Floating Agent and Diff",
    description = "A floating overlay with the workspace agent on the left and lazygit on the right.",
    category = "Rexcraft",
    keywords = "float pair agent diff review overlay split",
    run = function(ctx)
      local is_remote = ctx and ctx.server ~= nil
      local dir = util.cwd(ctx) or (not is_remote and cfg.projects_dir or nil)
      local root = (not is_remote and util.git_root(dir)) or dir
      local a = M.resolve_agent(cfg.workspace.agent, ctx)
      local lg = (not is_remote and util.resolve_cmds({ "lazygit" }).lazygit) or "lazygit"
      local res, err = rex.session.new_layer{
        bounds = cfg.floats.pair,
        focus = true,
        layout = util.hsplit(0.55,
          util.block{ label = a.label .. " · review", cwd = root, command = M.build_cmd(a, nil, is_remote) },
          util.block{ label = "lazygit", cwd = root, command = { lg } }
        ),
      }
      if err ~= nil then error("rexcraft: couldn't open floating pair (" .. tostring(err) .. ")", 0) end
      return res
    end,
  }

  util.action{
    name = "mission_control",
    title = "Rexcraft: Agent Mission Control…",
    description = "Every terminal pane in every session, most urgent first (blocked, error, working, done, idle); jump to one.",
    category = "Rexcraft",
    keywords = "mission control agents status blocked working error switcher inbox jump",
    run = function(ctx)
      local entries, unreadable, first_err = collect()

      if not util.interactive(ctx) then
        local out = {}
        for _, e in ipairs(entries) do
          out[#out + 1] = { session = e.session, window = e.window, block = e.block, label = e.label, app = e.app, state = e.state, kind = e.kind }
        end
        return { entries = out, unreadable = unreadable, unreadable_error = first_err }
      end

      local items = {}
      for _, e in ipairs(entries) do
        local detail = e.state ~= "none" and e.state:upper() or "SHELL"
        if e.kind then detail = detail .. " (" .. e.kind .. ")" end
        local subtitle = e.session_label .. " › " .. e.window_label
        if e.cwd and e.cwd ~= "" then subtitle = subtitle .. " · " .. util.pretty_path(e.cwd) end
        items[#items + 1] = {
          id = e.session .. "|" .. e.window .. "|" .. e.block,
          title = e.label .. " (" .. e.app .. ")",
          subtitle = subtitle,
          icon = STATE_ICON[e.state] or "terminal",
          detail = detail,
        }
      end
      if unreadable > 0 then
        items[#items + 1] = { id = "none", title = unreadable .. " sessions unreadable", subtitle = first_err, icon = "clock" }
      end
      if #items == 0 then return { entries = {}, unreadable = 0 } end

      local picked = util.ask("pick", {
        title = "Mission Control (" .. #entries .. " panes)",
        placeholder = "Filter by status, agent, session or path",
        items = items,
      })
      if picked == nil then return end

      local sid, wid, bid = picked:match("^([^|]+)|([^|]+)|([^|]+)$")
      if not (sid and bid) then return { unreadable = unreadable } end
      local _, ferr = rex.session.focus_block{ session_id = sid, block_id = bid }
      if ferr ~= nil and not M.is_conflict(ferr) then
        error("rexcraft: focus failed: " .. tostring(ferr), 0)
      end
      util.queue(ctx, "session.select", { session_id = sid, window_id = wid })
      return { session_id = sid, window_id = wid, block_id = bid }
    end,
  }

  util.action{
    name = "agent_remote",
    title = "Rexcraft: Dispatch to Remote Host…",
    description = "Pick a configured remote Rex host and open an agent session there.",
    category = "Rexcraft",
    keywords = "remote host tailscale ssh offload agent",
    args = { host = "string?", agent = "string?" },
    run = function(ctx, args)
      local hosts = util.remote_hosts()
      if #hosts == 0 then
        error("rexcraft: no remote hosts configured (add one with `rex hosts add`)", 0)
      end
      local host = args.host
      if not host then
        if #hosts == 1 then
          host = hosts[1]
        else
          local items = {}
          for _, h in ipairs(hosts) do
            items[#items + 1] = { id = h, title = h, icon = "server" }
          end
          host = util.ask("pick", { title = "Choose remote host", items = items })
          if host == nil then return end
        end
      end
      local agent_key = args.agent
      if agent_key == nil and not util.interactive(ctx) then agent_key = "self" end
      local a = M.resolve_agent(agent_key, ctx)
      return open_remote(ctx, host, a, util.slug(a.label .. "-" .. host), nil, M.build_cmd(a, nil, true))
    end,
  }
end

return M
