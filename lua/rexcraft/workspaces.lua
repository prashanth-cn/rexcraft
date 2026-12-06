-- rexcraft/workspaces.lua — project launcher, project workspace, tab to session, git helpers, zen, guardian start

local util = require("rexcraft.util")
local agents = require("rexcraft.agents")
local history = require("rexcraft.history")

local M = {}

local LIST_SCRIPT = 'for d in "$1"/*/; do [ -d "$d" ] || continue; '
  .. "printf '%s\\t%s\\n' \"$(basename -- \"$d\")\" \"$(git -C \"$d\" symbolic-ref --short -q HEAD 2>/dev/null)\"; done"

local function list_projects()
  local root = util.cfg.projects_dir
  local r = util.exec({ "sh", "-c", LIST_SCRIPT, "sh", root }, { timeout = 5 })
  local items = {}
  if r and r.ok then
    for line in r.stdout:gmatch("[^\r\n]+") do
      local name, branch = line:match("^([^\t]*)\t(.*)$")
      if name then
        items[#items + 1] = {
          id = root .. "/" .. name,
          title = name,
          subtitle = util.pretty_path(root .. "/" .. name),
          icon = branch ~= "" and "branch" or "folder",
          detail = branch,
        }
      end
    end
  end
  return items
end

local function pick_project()
  local root = util.cfg.projects_dir
  local items = list_projects()
  if #items == 0 then error("rexcraft: no projects found in " .. root, 0) end
  return util.ask("pick", {
    title = "Open Project (" .. util.pretty_path(root) .. ")",
    placeholder = "Filter projects…",
    items = items,
  })
end

local function select_session(ctx, session_id)
  if ctx.client_id then rex.client.queue("session.select", { session_id = session_id }) end
end

local function create_session(ctx, label, windows)
  local created, err = rex.call("session.create", { label = label, initial_windows = windows })
  if err ~= nil then error("rexcraft: session.create failed: " .. tostring(err), 0) end
  select_session(ctx, created.session_id)
  return created
end

local function workspace_tabs()
  local ws = util.cfg.workspace
  local tabs = {}
  if ws.git then tabs[#tabs + 1] = "Git" end
  if ws.dev_cmd then tabs[#tabs + 1] = "Dev" end
  tabs[#tabs + 1] = "Agent"
  return tabs
end

local function open_workspace(ctx, dir)
  local ws = util.cfg.workspace
  local name = util.basename(dir)
  local label = util.slug(name)

  local listed = rex.call("session.list")
  if type(listed) == "table" then
    for _, s in ipairs(listed.sessions or {}) do
      if s.label == label then
        select_session(ctx, s.session_id)
        return { reused = true, session_id = s.session_id }
      end
    end
  end

  local a = agents.resolve_agent(ws.agent)
  local windows = {}
  if ws.git then
    windows[#windows + 1] = {
      window_label = "Git",
      layout = util.block{ label = "lazygit · " .. name, cwd = dir, command = { "lazygit" } },
    }
  end
  if ws.dev_cmd then
    windows[#windows + 1] = {
      window_label = "Dev",
      layout = util.block{ label = "dev · " .. name, cwd = dir, initial_input = ws.dev_cmd .. "\r" },
    }
  end
  windows[#windows + 1] = {
    window_label = "Agent",
    layout = util.hsplit(0.62,
      util.block{ label = a.label .. " · " .. name, cwd = dir, command = agents.build_cmd(a, nil) },
      util.block{ label = "shell · " .. name, cwd = dir }
    ),
  }
  return create_session(ctx, label, windows)
end

local function local_git_root(ctx)
  if ctx.server then error("rexcraft: git actions need a local pane", 0) end
  local root = util.git_root(util.cwd(ctx))
  if not root then error("rexcraft: current pane is not inside a git repository", 0) end
  return root
end

local function view_or_attach(sid)
  local view, err = rex.session.view{ session_id = sid }
  if err ~= nil and agents.is_conflict(err) then
    rex.call("session.attach", { session_id = sid })
    view = rex.session.view{ session_id = sid }
  end
  return type(view) == "table" and view or nil
end

local function snapshot_live(ctx)
  local sessions, windows, blocks, win_labels = {}, {}, {}, {}
  local listed = rex.call("session.list")
  local function add_session(sid)
    if not sid or sessions[sid] then return end
    sessions[sid] = true
    local view = view_or_attach(sid)
    if not view then return end
    for _, w in ipairs(view.windows or {}) do
      windows[w.window_id] = sid
      win_labels[w.window_id] = w.label
      for _, layer in ipairs(w.layers or {}) do
        for _, blk in ipairs(layer.blocks or {}) do
          if blk.block_id then blocks[blk.block_id] = w.window_id end
        end
      end
    end
  end
  if type(listed) == "table" then
    for _, s in ipairs(listed.sessions or {}) do add_session(s.session_id) end
  end
  if ctx and ctx.session_id then add_session(ctx.session_id) end
  return { sessions = sessions, windows = windows, blocks = blocks, win_labels = win_labels }
end

local function collect_live_window_info(ctx)
  local out, seen = {}, {}
  local listed = rex.call("session.list")
  local function add_session(sid)
    if not sid or seen[sid] then return end
    seen[sid] = true
    local view = view_or_attach(sid)
    if not view then return end
    for _, w in ipairs(view.windows or {}) do
      local panes = {}
      for _, layer in ipairs(w.layers or {}) do
        for _, blk in ipairs(layer.blocks or {}) do
          if blk.block_id and blk.creator_name == util.TERMINAL then
            local res = rex.block.call(util.TERMINAL, "program_resume_records", { session_id = sid, block_id = blk.block_id })
            local chosen = history.pick_resume(res)
            local cwd = chosen and chosen.cwd
            if not cwd then
              local pwd = rex.block.call(util.TERMINAL, "pwd", { session_id = sid, block_id = blk.block_id })
              cwd = type(pwd) == "table" and util.file_url_to_path(pwd.pwd) or nil
            end
            panes[#panes + 1] = {
              block_id = blk.block_id,
              label = blk.label,
              cwd = cwd,
              command = chosen and chosen.command or nil,
            }
          end
        end
      end
      out[#out + 1] = { session_id = sid, window_id = w.window_id, label = w.label, panes = panes }
    end
  end
  if type(listed) == "table" then
    for _, s in ipairs(listed.sessions or {}) do add_session(s.session_id) end
  end
  if ctx and ctx.session_id then add_session(ctx.session_id) end
  return out
end

local function diff_live(before, after)
  local new_wins, new_blocks = {}, {}
  local primary_sid, primary_wid, primary_bid, primary_label
  for sid in pairs(after.sessions) do
    if not before.sessions[sid] then primary_sid = primary_sid or sid end
  end
  for wid, sid in pairs(after.windows) do
    if not before.windows[wid] then
      new_wins[wid] = true
      if not primary_wid then
        primary_sid = primary_sid or sid
        primary_wid = wid
        primary_label = after.win_labels[wid]
      end
    end
  end
  for bid, wid in pairs(after.blocks) do
    if not before.blocks[bid] then
      new_blocks[bid] = true
      if not primary_bid then
        primary_bid = bid
        if not primary_wid then
          primary_wid = wid
          primary_sid = primary_sid or after.windows[wid]
          primary_label = after.win_labels[wid]
        end
      end
    end
  end
  if not primary_sid and not primary_wid and not primary_bid then return nil end
  return {
    session_id = primary_sid,
    window_id = primary_wid,
    block_id = primary_bid,
    label = primary_label,
    window_ids = new_wins,
    block_ids = new_blocks,
  }
end

local function entry_key(e)
  return tostring(e.kind or "") .. "|" .. tostring(e.window_id or e.block_id or "") .. "|" .. tostring(e.closed_at or 0)
end

local function focus_existing(ctx, sid, wid)
  if sid and wid then
    rex.call("session.focus_window", { session_id = sid, window_id = wid })
  end
  if ctx and ctx.client_id and sid then
    rex.client.queue("session.select", { session_id = sid, window_id = wid })
  end
end

local function find_app_client(ctx)
  local res = rex.call("client.list")
  if type(res) ~= "table" then return nil end
  local fallback
  for _, c in ipairs(res.clients or {}) do
    if type(c.info) == "table" and c.info.kind == "app" and c.connection_state == "connected" then
      if ctx and ctx.client_id and c.client_id == ctx.client_id then return c.client_id end
      if ctx and ctx.session_id then
        for _, sid in ipairs(c.session_ids or {}) do
          if sid == ctx.session_id then return c.client_id end
        end
      end
      fallback = fallback or c.client_id
    end
  end
  return fallback
end

local function try_live_undo(ctx, before)
  local app_id = find_app_client(ctx)
  if not app_id then return nil end
  before = before or snapshot_live(ctx)
  local _, err = rex.call("client.perform", {
    client_id = app_id,
    action = "session.undo_close",
    timeout_ms = 3000,
  })
  if err ~= nil then return nil end
  local after = snapshot_live(ctx)
  return diff_live(before, after)
end

function M.setup()
  local cfg = util.cfg

  util.action{
    name = "project_open",
    title = "Rexcraft: Open Project…",
    description = "Pick a project folder and open it as a workspace, a session, or a tab.",
    category = "Rexcraft",
    keywords = "project open repo workspace folder session",
    args = { path = "string?", mode = "string?", agent = "string?" },
    run = function(ctx, args)
      local dir = args.path
      if not dir or dir == "" then
        dir = pick_project()
        if dir == nil then return end
      end

      local mode = args.mode
      if not mode or mode == "" then
        if util.interactive(ctx) then
          mode = util.ask("pick", {
            title = "How to open " .. util.basename(dir) .. "?",
            items = {
              { id = "workspace", title = "New Session — Project Workspace", subtitle = "Tabs: " .. table.concat(workspace_tabs(), " · "), icon = "star" },
              { id = "session", title = "New Session — One Agent Pane", subtitle = "A clean session with the agent", icon = "terminal" },
              { id = "tab", title = "New Tab Here — Agent", subtitle = "Add an agent tab in the current session", icon = "plus" },
              { id = "tab_shell", title = "New Tab Here — Shell", subtitle = "Plain shell tab in the current session", icon = "folder" },
            },
          })
          if mode == nil then return end
        else
          mode = "workspace"
        end
      end

      local name = util.basename(dir)
      if mode == "workspace" then
        return open_workspace(ctx, dir)
      elseif mode == "tab_shell" then
        local res, err = rex.session.new_window{
          window_label = name,
          focus = true,
          layout = util.block{ label = name, cwd = dir },
        }
        if err ~= nil then error("rexcraft: new_window failed: " .. tostring(err), 0) end
        return res
      elseif mode == "tab" or mode == "session" then
        local agent_key = args.agent
        if agent_key == nil and not util.interactive(ctx) then agent_key = "self" end
        local a = agents.resolve_agent(agent_key, ctx)
        local label = a.label .. " · " .. name
        local layout = util.block{ label = label, cwd = dir, command = agents.build_cmd(a, nil, ctx.server ~= nil) }
        if mode == "session" then
          return create_session(ctx, util.slug(name), { { window_label = a.label, layout = layout } })
        end
        local res, err = rex.session.new_window{ window_label = label, focus = true, layout = layout }
        if err ~= nil then error("rexcraft: new_window failed: " .. tostring(err), 0) end
        return res
      end
      error("rexcraft: unknown project mode '" .. tostring(mode) .. "'", 0)
    end,
  }

  util.action{
    name = "project_workspace",
    title = "Rexcraft: Project Workspace",
    description = "Open (or jump to) a session for the current repo: git, dev server and agent tabs.",
    category = "Rexcraft",
    keywords = "project workspace session repo dev server agent git",
    args = { path = "string?" },
    run = function(ctx, args)
      local dir = args.path
      if not dir or dir == "" then dir = util.git_root(util.cwd(ctx)) end
      if not dir then
        dir = pick_project()
        if dir == nil then return end
      end
      return open_workspace(ctx, dir)
    end,
  }

  util.action{
    name = "promote_tab_to_session",
    title = "Rexcraft: Promote Tab to New Session…",
    description = "Move the active tab (with all running agents and terminals intact) into a new named session.",
    category = "Rexcraft",
    keywords = "promote move transfer tab window session split out",
    args = { label = "string?" },
    run = function(ctx, args)
      local view, verr = rex.session.view{}
      if verr ~= nil or not view or not view.active_window_id then
        error("rexcraft: no active window to promote", 0)
      end
      local active_win = view.active_window_id
      local session_id = ctx.session_id or view.session_id

      local s_label = args.label
      if (not s_label or s_label == "") and util.interactive(ctx) then
        local typed = util.ask("input", {
          title = "New session name for this tab",
          value = util.slug(util.basename(util.cwd(ctx) or "promoted-tab")),
          confirm = "Promote Tab",
        })
        if typed == nil then return end
        s_label = util.trim(typed)
      end
      if not s_label or s_label == "" then s_label = "promoted-tab" end

      local created, cerr = rex.call("session.create", { label = util.slug(s_label) })
      if cerr ~= nil then error("rexcraft: session.create failed: " .. tostring(cerr), 0) end

      local _, terr = rex.call("session.transfer_window", {
        session_id = session_id,
        window_id = active_win,
        to_session_id = created.session_id,
        focus = true,
      })
      if terr ~= nil then
        rex.call("session.destroy", { session_id = created.session_id })
        error("rexcraft: transfer_window failed: " .. tostring(terr), 0)
      end

      if ctx.client_id then
        rex.client.queue("session.select", { session_id = created.session_id, window_id = active_win })
      end
      return { session_id = created.session_id, window_id = active_win }
    end,
  }

  util.action{
    name = "run_in_split",
    title = "Rexcraft: Run Command in Split…",
    description = "Prompt for a shell command and run it in a bottom split, kept open after exit.",
    category = "Rexcraft",
    keywords = "run command split test check build output",
    args = { cmd = "string?", label = "string?", ratio = "number?" },
    run = function(ctx, args)
      local cmd = args.cmd
      if not cmd or cmd == "" then
        local typed = util.ask("input", {
          title = "Run command in bottom split",
          placeholder = "e.g. npm test",
          confirm = "Run",
        })
        if typed == nil or util.trim(typed) == "" then return end
        cmd = util.trim(typed)
      end

      local split_args = {
        direction = "vertical",
        side = "after",
        ratio = args.ratio or cfg.ratios.run_in_split,
        focus = false,
        layout = util.block{
          label = args.label or "Tests",
          cwd = util.cwd(ctx) or cfg.projects_dir,
          command = { "sh", "-c", cmd },
          keep_open = true,
        },
      }
      if ctx.block_id then split_args.anchor_id = ctx.block_id end
      local res, err = rex.session.new_split(split_args)
      if err ~= nil then error("rexcraft: run_in_split failed: " .. tostring(err), 0) end
      return res
    end,
  }

  util.action{
    name = "git_stage_pick",
    title = "Rexcraft: Git Stage Files…",
    description = "Multi-select modified and untracked files in the palette and stage them.",
    category = "Rexcraft",
    keywords = "git stage add files multi select status",
    run = function(ctx)
      local root = local_git_root(ctx)
      local r = util.exec({ "git", "status", "--porcelain=v1", "-z", "--untracked-files=all" }, { cwd = root, timeout = 5 })
      if not (r and r.ok) then error("rexcraft: git status failed", 0) end

      local fields = {}
      for f in r.stdout:gmatch("[^%z]+") do fields[#fields + 1] = f end
      local items = {}
      local i = 1
      while i <= #fields do
        local rec = fields[i]
        local xy, file = rec:sub(1, 2), rec:sub(4)
        local x = xy:sub(1, 1)
        if x == "R" or x == "C" then i = i + 1 end
        if xy:sub(2, 2) ~= " " or xy == "??" then
          items[#items + 1] = {
            id = file,
            title = util.basename(file),
            subtitle = file,
            icon = "document",
            detail = xy == "??" and "??" or util.trim(xy),
          }
        end
        i = i + 1
      end

      if #items == 0 then return { staged = 0, message = "Working tree clean" } end

      local chosen = util.ask("pick", {
        title = "Git Stage (" .. util.basename(root) .. ")",
        placeholder = "Space/click to tick, Cmd+Return to stage",
        multiple = true,
        confirm = "Stage Selected",
        items = items,
      })
      if chosen == nil or #chosen == 0 then return end

      local argv = { "git", "add", "--" }
      for _, f in ipairs(chosen) do argv[#argv + 1] = f end
      local add_res = util.exec(argv, { cwd = root, timeout = 10 })
      if not (add_res and add_res.ok) then
        error("rexcraft: git add failed: " .. (add_res and add_res.stderr or ""), 0)
      end
      return { staged = #chosen, files = chosen }
    end,
  }

  util.action{
    name = "git_new_branch",
    title = "Rexcraft: Git New Branch…",
    description = "Ask for a branch name and create it with git switch -c in this repo.",
    category = "Rexcraft",
    keywords = "git branch switch checkout create",
    run = function(ctx)
      if ctx.server then error("rexcraft: git actions need a local pane", 0) end
      local typed = util.ask("input", {
        title = "Create & switch to Git branch",
        placeholder = "feat/… or fix/…",
        value = "feat/",
        confirm = "Create Branch",
      })
      local name = typed and util.trim(typed) or ""
      if name == "" then return end
      local root = local_git_root(ctx)
      local chk = util.exec({ "git", "check-ref-format", "--branch", name }, { cwd = root, timeout = 3 })
      if not (chk and chk.ok) then error("rexcraft: invalid branch name", 0) end
      local sw = util.exec({ "git", "switch", "-c", name }, { cwd = root, timeout = 10 })
      if not (sw and sw.ok) then
        error("rexcraft: git switch failed: " .. util.trim(sw and sw.stderr or ""), 0)
      end
      return { branch = name }
    end,
  }

  util.action{
    name = "focus_zen",
    title = "Rexcraft: Toggle Zen Focus Mode",
    description = "Maximize the focused pane and toggle the sidebar for distraction-free focus.",
    category = "Rexcraft",
    keywords = "zen focus zoom sidebar fullscreen distraction free",
    run = function(ctx)
      util.queue(ctx, "pane.zoom")
      util.queue(ctx, "client.sidebar.toggle")
    end,
  }

  util.action{
    name = "reopen_window",
    title = "Rexcraft: Reopen Closed Tab",
    description = "Undo the last close while live (~1 min), or restore a closed tab from guardian history.",
    category = "Rexcraft",
    keywords = "reopen undo restore closed tab window pane history recover",
    args = { index = "number?", label = "string?", list = "boolean?", force = "boolean?" },
    run = function(ctx, args)
      if ctx.server then error("rexcraft: reopen_window needs a local session", 0) end
      args = args or {}
      if args.list == true then
        local st = history.read_state()
        local out = {}
        for i, e in ipairs(st.entries) do
          out[i] = {
            index = i,
            kind = e.kind,
            label = e.label,
            closed_at = e.closed_at,
            session_id = e.session_id,
            panes = e.panes,
          }
        end
        return { entries = out, last_reopen = st.last_reopen }
      end

      local explicit = args.index ~= nil or (args.label ~= nil and args.label ~= "")
      local force = args.force == true

      local function restore_entry(picked_key)
        return history.with_lock(history.lock_path(), function()
          local st = history.read_state()
          local live = snapshot_live(ctx)
          local now = os.time()

          if not explicit and not force and picked_key == nil then
            local cooldown = util.interactive(ctx) and history.COOLDOWN_USER or history.COOLDOWN_AGENT
            local recent = history.recent_reopen(st.last_reopen, live.windows, live.sessions, now, cooldown)
            if recent then
              focus_existing(ctx, recent.session_id, recent.window_id)
              return {
                reopened = "already_open",
                reason = "recent_reopen",
                session_id = recent.session_id,
                window_id = recent.window_id,
                label = recent.label,
              }
            end

            local undone = try_live_undo(ctx, live)
            if undone then
              local pruned = history.prune_live(st.entries, undone.window_ids, undone.block_ids)
              st.entries = pruned
              st.last_reopen = {
                at = os.time(),
                session_id = undone.session_id,
                window_id = undone.window_id,
                label = undone.label,
                source = "undo",
              }
              history.write_state(nil, st)
              return {
                reopened = "undo",
                session_id = undone.session_id,
                window_id = undone.window_id,
                block_id = undone.block_id,
                label = undone.label,
              }
            end
          end

          local entries = st.entries
          if #entries == 0 then
            error("rexcraft: no recently closed tab to reopen (start guardian to record closed tabs)", 0)
          end

          local idx
          if picked_key ~= nil then
            for i, e in ipairs(entries) do
              if entry_key(e) == picked_key then idx = i; break end
            end
            if not idx then
              error("rexcraft: selected closed tab is no longer in history", 0)
            end
          elseif args.index ~= nil then
            idx = math.floor(args.index)
            if not (idx >= 1 and idx <= #entries and idx == args.index) then
              error("rexcraft: closed tab index " .. tostring(args.index) .. " out of range (1.." .. #entries .. ")", 0)
            end
          elseif args.label ~= nil and args.label ~= "" then
            idx = history.find_index(entries, args.label)
            if not idx then
              error("rexcraft: no closed tab matching '" .. tostring(args.label) .. "'", 0)
            end
          elseif util.interactive(ctx) and #entries > 1 then
            return { need_pick = entries }
          else
            idx = 1
          end

          local entry = entries[idx]
          local target_sid = ctx.session_id
          if not target_sid and entry.session_id and live.sessions[entry.session_id] then
            target_sid = entry.session_id
          end

          if not force then
            local dup = history.find_live_duplicate(entry, collect_live_window_info(ctx), target_sid)
            if dup then
              focus_existing(ctx, dup.session_id, dup.window_id)
              st.entries = history.remove_at(entries, idx)
              st.last_reopen = {
                at = now,
                session_id = dup.session_id,
                window_id = dup.window_id,
                label = dup.label or entry.label,
                source = "already_open",
              }
              history.write_state(nil, st)
              return {
                reopened = "already_open",
                reason = dup.reason,
                session_id = dup.session_id,
                window_id = dup.window_id,
                block_id = dup.block_id,
                label = dup.label or entry.label,
              }
            end
          end

          local names = history.collect_commands(entry.layout)
          local resolved = (#names > 0) and util.resolve_cmds(names) or nil
          local rex_layout = history.to_rex_layout(entry.layout, resolved)
          if not rex_layout then
            error("rexcraft: closed tab snapshot has no restorable panes", 0)
          end

          local win_args = { window_label = entry.label, focus = true, layout = rex_layout }
          if target_sid then win_args.session_id = target_sid end
          local res, err = rex.session.new_window(win_args)
          if err ~= nil then error("rexcraft: reopen_window failed: " .. tostring(err), 0) end

          st.entries = history.remove_at(entries, idx)
          st.last_reopen = {
            at = os.time(),
            session_id = target_sid or res.session_id,
            window_id = res.window_id,
            label = entry.label,
            source = "history",
          }
          history.write_state(nil, st)
          return {
            reopened = "history",
            session_id = target_sid or res.session_id,
            window_id = res.window_id,
            block_ids = res.block_ids,
            label = entry.label,
          }
        end)
      end

      local result = restore_entry(nil)
      if type(result) == "table" and result.need_pick then
        local entries, items, now = result.need_pick, {}, os.time()
        for i, e in ipairs(entries) do
          items[i] = {
            id = entry_key(e),
            title = e.label or "tab",
            subtitle = history.format_subtitle(e),
            icon = "clock",
            detail = history.format_age(e.closed_at, now),
          }
        end
        local picked = util.ask("pick", {
          title = "Reopen Closed Tab (" .. #entries .. ")",
          placeholder = "Filter closed tabs…",
          items = items,
        })
        if picked == nil then return end
        return restore_entry(picked)
      end
      return result
    end,
  }

  util.action{
    name = "guardian_start",
    title = "Rexcraft: Start Guardian Event Daemon",
    description = "Start the background Lua event daemon (auto-labeling, port discovery, failure auto-zoom).",
    category = "Rexcraft",
    keywords = "guardian daemon events auto label ports watchdog",
    run = function()
      if not cfg.repo_dir then error("rexcraft: repo_dir not set; run install.sh", 0) end
      local _, err = rex.exec.start({ cfg.repo_dir .. "/scripts/guardian-ctl.sh", "start" }, { env = util.EXEC_ENV, detach = true })
      if err ~= nil then
        error("rexcraft: couldn't start guardian daemon: " .. tostring(err), 0)
      end
      return { started = true }
    end,
  }
end

return M
