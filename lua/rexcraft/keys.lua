-- rexcraft/keys.lua — binds the resolved key table (config.resolve_bindings) and leader extras

local util = require("rexcraft.util")
local config = require("rexcraft.config")

local M = {}

function M.setup()
  local cfg = util.cfg
  for _, b in ipairs(config.resolve_bindings(cfg)) do
    if b.key then rex.bind(b.key, b.action, b.args) end
  end
  for _, e in ipairs(config.leader_extras(cfg)) do rex.bind(e.key, e.action, e.args) end
end

return M
