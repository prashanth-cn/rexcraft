-- rexcraft/guardian_rules.lua — pure decisions for the guardian daemon (unit tested)
local util = require("rexcraft.util")

local M = {}

M.EPHEMERAL = 49152

-- Keep real dev-server ports: below the ephemeral range and not held by an agent process
-- ports: { {port, pid} }; procs: pid -> process table; agent_cmds: set of agent command names
function M.filter_ports(ports, procs, agent_cmds)
  local out, seen = {}, {}
  for _, p in ipairs(ports or {}) do
    local n = p.port
    if type(n) == "number" and n < M.EPHEMERAL and not seen[n] then
      local owner = p.pid and procs and procs[p.pid]
      if not (owner and agent_cmds[util.proc_name(owner)]) then
        seen[n] = true
        out[#out + 1] = n
      end
    end
  end
  table.sort(out)
  return out
end

-- Rename a tab only when it holds one block and its label is a default or one we set
-- info: { label, blocks }
function M.can_rename_window(info, managed_label)
  if type(info) ~= "table" or info.blocks ~= 1 then return false end
  local l = info.label or ""
  return l == "" or l:match("^Window %x+$") ~= nil or (managed_label ~= nil and l == managed_label)
end

-- True when the label starts with one of the words, ignoring case
function M.zoom_match(label, words)
  local l = tostring(label or ""):lower()
  for _, w in ipairs(words or {}) do
    if w ~= "" and l:sub(1, #w) == tostring(w):lower() then return true end
  end
  return false
end

return M
