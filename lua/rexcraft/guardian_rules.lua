-- rexcraft/guardian_rules.lua — pure decisions for the guardian daemon (unit tested)
local util = require("rexcraft.util")
local history = require("rexcraft.history")

local M = {}

local ac_seq = 0

local function unique_tmp(path)
  ac_seq = ac_seq + 1
  local tag = tostring({}):gsub("[^%w]", "")
  return string.format("%s.tmp.%d.%d.%s", path, os.time(), ac_seq, tag)
end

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

function M.auto_close_path()
  local env = os.getenv("REXCRAFT_AUTO_CLOSE")
  if env and env ~= "" then return env end
  local xdg = os.getenv("XDG_CACHE_HOME")
  local base = (xdg and xdg ~= "") and xdg or (util.HOME .. "/.cache")
  return base .. "/rexcraft/auto-close.json"
end

-- Effective auto-close delay in seconds (or nil when off).
-- Config default only applies to prompted dispatches; an explicit override applies with or without a prompt.
function M.resolve_auto_close(override, default_val, has_prompt)
  if override ~= nil and override ~= "" then
    if override == false then return nil end
    if override == true then
      return (type(default_val) == "number" and default_val >= 0) and default_val or 30
    end
    local s = tostring(override):lower()
    if s == "off" or s == "false" then return nil end
    if s == "on" or s == "true" then
      return (type(default_val) == "number" and default_val >= 0) and default_val or 30
    end
    local n = tonumber(override)
    if n and n >= 0 and n < math.huge and n == math.floor(n) then return n end
    error("rexcraft: invalid auto_close '" .. tostring(override) .. "'", 0)
  end
  if not has_prompt then return nil end
  if type(default_val) == "number" and default_val >= 0 then return default_val end
  return nil
end

-- Root program_status transition decision for an armed dispatched pane
function M.auto_close_action(state, seen_working)
  local s = tostring(state or ""):lower()
  if s == "working" then return "working" end
  if s == "blocked" or s == "error" then return "cancel" end
  if s == "done" and seen_working == true then return "schedule" end
  return "noop"
end

function M.read_auto_close(path, decode)
  path = path or M.auto_close_path()
  decode = decode or (rex and rex.json and rex.json.decode)
  if not decode then return {} end
  local f = io.open(path, "r")
  if not f then return {} end
  local raw = f:read("*a")
  f:close()
  if not raw or raw == "" then return {} end
  local ok, data = pcall(decode, raw)
  if ok and type(data) == "table" and type(data.blocks) == "table" then
    return data.blocks
  end
  return {}
end

function M.write_auto_close(path, map, encode)
  path = path or M.auto_close_path()
  encode = encode or (rex and rex.json and rex.json.encode)
  if not encode then return false end
  local encoded = encode({ blocks = map or {} }, { indent = true })
  if not encoded then return false end
  local tmp = unique_tmp(path)
  local f = io.open(tmp, "w")
  if not f then return false end
  local ok_w = f:write(encoded .. "\n")
  local ok_c = f:close()
  if not ok_w or ok_c == false then
    os.remove(tmp)
    return false
  end
  if not os.rename(tmp, path) then
    os.remove(tmp)
    return false
  end
  return true
end

local function with_ac_lock(path, fn)
  if rex and rex.exec then
    return history.with_lock(history.lock_path(path), fn, { fail_soft = true, max_tries = 30 })
  end
  return fn()
end

function M.arm_auto_close(path, block_id, delay, now, decode, encode)
  if not block_id or type(delay) ~= "number" or delay < 0 then return false end
  path = path or M.auto_close_path()
  local res = with_ac_lock(path, function()
    local map = M.read_auto_close(path, decode)
    map[block_id] = { delay = delay, armed_at = now or os.time() }
    return M.write_auto_close(path, map, encode)
  end)
  return res == true
end

function M.disarm_auto_close(path, block_id, decode, encode)
  if not block_id then return false end
  path = path or M.auto_close_path()
  local res = with_ac_lock(path, function()
    local map = M.read_auto_close(path, decode)
    if map[block_id] == nil then return false end
    map[block_id] = nil
    return M.write_auto_close(path, map, encode)
  end)
  return res == true
end

function M.prune_auto_close(map, live_blocks)
  local out, changed = {}, false
  live_blocks = live_blocks or {}
  for bid, rec in pairs(map or {}) do
    if live_blocks[bid] then out[bid] = rec else changed = true end
  end
  return out, changed
end

return M
