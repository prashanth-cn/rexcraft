-- rexcraft/modes.lua — Exclusive resize mode (leader sequences are bound from the key table in keys.lua)

local util = require("rexcraft.util")
local config = require("rexcraft.config")

local M = {}

function M.setup()
  local keys = util.cfg.keys
  if not keys.resize then return end

  rex.mode("resize", { exclusive = true })
  for _, b in ipairs(config.resize_mode_binds(util.cfg)) do
    local id = "resize/" .. b.key
    if b.action == "balance" then rex.bind(id, "pane.balance")
    elseif b.action == "exit" then rex.bind(id, "client.mode.exit")
    else rex.bind(id, "pane.resize", b.args) end
  end
end

return M
