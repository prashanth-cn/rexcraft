-- rexcraft/floats.lua — floating overlays (lazygit, scratch shell, docs)

local util = require("rexcraft.util")

local M = {}

local function open_float(ctx, opts)
  local is_remote = ctx and ctx.server ~= nil
  local dir = opts.cwd or util.cwd(ctx) or (not is_remote and (util.cfg.projects_dir or util.HOME) or nil)
  local bounds = opts.bounds or util.cfg.floats.agent
  local res, err = rex.session.new_layer{
    bounds = bounds,
    focus = true,
    layout = util.block{
      label = opts.label,
      cwd = dir,
      command = opts.command,
      initial_input = opts.initial_input,
      keep_open = opts.keep_open,
    },
  }
  if err ~= nil then
    error("rexcraft: couldn't open floating layer (" .. tostring(err) .. ")", 0)
  end
  return res
end

M.open_float = open_float

function M.setup()
  local cfg = util.cfg

  util.action{
    name = "float_lazygit",
    title = "Rexcraft: Floating Lazygit",
    description = "Open lazygit in a centered floating overlay in the current repo (stash: layout leader, m).",
    category = "Rexcraft",
    keywords = "git lazygit diff commit status float overlay popup",
    run = function(ctx)
      local is_remote = ctx and ctx.server ~= nil
      local dir = util.cwd(ctx)
      local root = (not is_remote and util.git_root(dir)) or dir or (not is_remote and cfg.projects_dir or nil)
      local lg = (not is_remote and util.resolve_cmds({ "lazygit" }).lazygit) or "lazygit"
      local suffix = root and util.basename(root) or ""
      return open_float(ctx, {
        label = suffix ~= "" and ("lazygit · " .. suffix) or "lazygit",
        cwd = root,
        command = { lg },
        bounds = cfg.floats.lazygit,
      })
    end,
  }

  util.action{
    name = "float_shell",
    title = "Rexcraft: Floating Scratch Shell",
    description = "Open a centered floating terminal in the current directory.",
    category = "Rexcraft",
    keywords = "scratch shell float popup overlay terminal",
    run = function(ctx)
      local is_remote = ctx and ctx.server ~= nil
      local dir = util.cwd(ctx) or (not is_remote and cfg.projects_dir or nil)
      local suffix = dir and util.basename(dir) or ""
      return open_float(ctx, {
        label = suffix ~= "" and ("scratch · " .. suffix) or "scratch",
        cwd = dir,
        bounds = cfg.floats.shell,
      })
    end,
  }

  util.action{
    name = "rexcraft_docs",
    title = "Rexcraft: Docs",
    description = "Read the Rexcraft README in a floating viewer.",
    category = "Rexcraft",
    keywords = "docs readme help guide manual",
    run = function(ctx)
      if not cfg.repo_dir then error("rexcraft: repo_dir not set; run install.sh", 0) end
      local command = {}
      for i, v in ipairs(util.viewer()) do command[i] = v end
      command[#command + 1] = cfg.repo_dir .. "/README.md"
      return open_float(ctx, { label = "rexcraft docs", cwd = cfg.repo_dir, command = command, bounds = cfg.floats.reader })
    end,
  }

  util.action{
    name = "rexcraft_settings",
    title = "Rexcraft: Settings…",
    description = "Turn rexcraft features on or off.",
    category = "Rexcraft",
    keywords = "settings toggles preferences options config",
    run = function(ctx)
      if not cfg.repo_dir then error("rexcraft: repo_dir not set; run install.sh", 0) end
      return open_float(ctx, {
        label = "rexcraft settings",
        cwd = cfg.repo_dir,
        command = { cfg.repo_dir .. "/bin/rexcraft", "settings" },
        bounds = cfg.floats.settings,
      })
    end,
  }
end

return M
