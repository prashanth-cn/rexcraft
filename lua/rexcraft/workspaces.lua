-- rexcraft/workspaces.lua — project launcher, project workspace, tab to session, git helpers, zen, guardian start

local util = require("rexcraft.util")
local agents = require("rexcraft.agents")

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
        local a = agents.resolve_agent(args.agent)
        local label = a.label .. " · " .. name
        local layout = util.block{ label = label, cwd = dir, command = agents.build_cmd(a, nil) }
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
