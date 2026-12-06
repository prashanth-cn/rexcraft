-- rexcraft/help.lua — Command launcher built from the resolved key table

local util = require("rexcraft.util")
local config = require("rexcraft.config")

local M = {}

function M.setup()
  util.action{
    name = "rexcraft_help",
    title = "Rexcraft: Help & Command Launcher…",
    description = "Browse every Rexcraft command with its keyboard shortcut; Enter runs the one you pick.",
    category = "Rexcraft",
    keywords = "help cheatsheet commands shortcuts list launcher menu guide",
    run = function(ctx)
      local items, by_id, seen = {}, {}, {}
      for _, b in ipairs(config.resolve_bindings(util.cfg)) do
        if not seen[b.title] then
          seen[b.title] = true
          local id = tostring(#items + 1)
          by_id[id] = b
          items[#items + 1] = { id = id, title = b.title, subtitle = b.subtitle, detail = util.pretty_key(b.key) or "palette" }
        end
      end

      local picked = util.ask("pick", { title = "Rexcraft", placeholder = "Search commands", items = items })
      if picked == nil then return end
      local b = by_id[picked]
      local run = util.actions[b.action]
      if run then return run(ctx, b.args or {}) end
      return util.queue(ctx, b.action, b.args)
    end,
  }
end

return M
