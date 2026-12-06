-- rexcraft/init.lua — Entrypoint for the Rexcraft Lua module suite

local M = {}

function M.setup(opts)
  local util = require("rexcraft.util")
  util.cfg = require("rexcraft.config").load(opts)
  require("rexcraft.resume").setup()
  require("rexcraft.floats").setup()
  require("rexcraft.agents").setup()
  require("rexcraft.workspaces").setup()
  require("rexcraft.modes").setup()
  require("rexcraft.keys").setup()
  require("rexcraft.help").setup()
end

return M
