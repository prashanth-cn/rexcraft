-- rexcraft/history.lua — pure closed-window/pane snapshot, ring buffer and layout restore
local util = require("rexcraft.util")

local M = {}

M.MAX_ENTRIES = 20
M.COOLDOWN_AGENT = 10
M.COOLDOWN_USER = 2

function M.path()
  local env = os.getenv("REXCRAFT_CLOSED")
  if env and env ~= "" then return env end
  local xdg = os.getenv("XDG_CACHE_HOME")
  local base = (xdg and xdg ~= "") and xdg or (util.HOME .. "/.cache")
  return base .. "/rexcraft/closed.json"
end

function M.lock_path(closed_path)
  local p = closed_path or M.path()
  return (p:gsub("%.json$", "")) .. ".lock"
end

local function copy_array(t)
  if type(t) ~= "table" or #t == 0 then return nil end
  local out = {}
  for i = 1, #t do out[i] = t[i] end
  return out
end

function M.is_ephemeral_label(label)
  local l = tostring(label or ""):lower()
  if l == "rexcraft settings" or l == "rexcraft docs" then return true end
  if l:match("^agy subagent ") or l:match("^codex subagent ") or l:match("^omp subagent ") then return true end
  return false
end

-- Extract the chosen trusted OSC 7577 resume command (never persists env)
function M.pick_resume(res)
  if type(res) ~= "table" or type(res.records) ~= "table" then return nil end
  for _, rec in ipairs(res.records) do
    if type(rec) == "table" and rec.chosen == true and rec.trusted == true
      and type(rec.command) == "table" and #rec.command > 0 then
      return {
        command = copy_array(rec.command),
        cwd = (type(rec.cwd) == "string" and rec.cwd ~= "") and rec.cwd or nil,
        program = (type(rec.program) == "string" and rec.program ~= "") and rec.program or nil,
      }
    end
  end
  return nil
end

local function make_block_entry(meta, st)
  meta = type(meta) == "table" and meta or {}
  st = type(st) == "table" and st or {}
  if meta.creator_name ~= nil and meta.creator_name ~= util.TERMINAL then return nil end
  local label = (type(meta.label) == "string" and meta.label ~= "") and meta.label or st.managed_label
  if M.is_ephemeral_label(label) then return nil end
  local resume = type(st.resume) == "table" and st.resume or nil
  local cwd = (resume and resume.cwd) or st.dir
  local cmd = resume and copy_array(resume.command) or nil
  local program = (resume and resume.program) or st.proc
  if not cwd and not cmd then return nil end
  return {
    label = (type(label) == "string" and label ~= "") and label or nil,
    cwd = (type(cwd) == "string" and cwd ~= "") and cwd or nil,
    command = cmd,
    program = (type(program) == "string" and program ~= "") and program or nil,
  }
end

local function snap_node(node, meta_by_id, block_states, panes)
  if type(node) ~= "table" then return nil end
  if type(node.split) == "table" then
    local sp = node.split
    local before = snap_node(sp.before, meta_by_id, block_states, panes)
    local after = snap_node(sp.after, meta_by_id, block_states, panes)
    if before and after then
      return {
        split = {
          direction = sp.direction == "vertical" and "vertical" or "horizontal",
          ratio = (type(sp.ratio) == "number" and sp.ratio > 0 and sp.ratio < 1) and sp.ratio or 0.5,
          before = before,
          after = after,
        },
      }
    end
    return before or after
  end
  if type(node.block_id) == "string" then
    local b = make_block_entry(meta_by_id[node.block_id], block_states[node.block_id])
    if not b then return nil end
    panes[#panes + 1] = { label = b.label, cwd = b.cwd, program = b.program }
    return { block = { label = b.label, cwd = b.cwd, command = b.command } }
  end
  return nil
end

local function tiled_layer_of(win)
  if type(win) ~= "table" or type(win.layers) ~= "table" then return nil end
  for _, layer in ipairs(win.layers) do
    if layer.kind == "tiled" then return layer end
  end
  return win.layers[1]
end

function M.snapshot_window(session_id, win, block_states, now)
  local layer = tiled_layer_of(win)
  if not layer then return nil end
  block_states = block_states or {}
  local meta_by_id = {}
  for _, blk in ipairs(layer.blocks or {}) do
    if blk.block_id then meta_by_id[blk.block_id] = blk end
  end
  local panes = {}
  local layout = snap_node(layer.layout, meta_by_id, block_states, panes)
  if not layout then
    -- fallback when layout tree is absent: take the first terminal block
    for _, blk in ipairs(layer.blocks or {}) do
      local b = make_block_entry(blk, block_states[blk.block_id])
      if b then
        panes[#panes + 1] = { label = b.label, cwd = b.cwd, program = b.program }
        layout = { block = { label = b.label, cwd = b.cwd, command = b.command } }
        break
      end
    end
  end
  if not layout or #panes == 0 then return nil end
  local label = (type(win.label) == "string" and win.label ~= "") and win.label
    or panes[1].label
    or (panes[1].cwd and util.basename(panes[1].cwd))
    or "tab"
  return {
    kind = "window",
    closed_at = now or os.time(),
    session_id = session_id,
    window_id = win.window_id,
    label = label,
    layout = layout,
    panes = panes,
  }
end

function M.snapshot_pane(session_id, block_id, st, label, now)
  local b = make_block_entry({ label = label }, st)
  if not b then return nil end
  local title = b.label or (b.cwd and util.basename(b.cwd)) or b.program or "pane"
  return {
    kind = "pane",
    closed_at = now or os.time(),
    session_id = session_id,
    window_id = type(st) == "table" and st.window_id or nil,
    block_id = block_id,
    label = title,
    layout = { block = { label = b.label, cwd = b.cwd, command = b.command } },
    panes = { { label = b.label, cwd = b.cwd, program = b.program } },
  }
end

function M.push(entries, entry, max_entries)
  if type(entry) ~= "table" then return entries or {} end
  local limit = max_entries or M.MAX_ENTRIES
  local out = { entry }
  for _, e in ipairs(entries or {}) do
    local dup = (entry.kind == "window" and e.kind == "window" and entry.window_id and e.window_id == entry.window_id)
      or (entry.kind == "pane" and e.kind == "pane" and entry.block_id and e.block_id == entry.block_id)
    if not dup and #out < limit then
      out[#out + 1] = e
    end
  end
  return out
end

function M.prune_live(entries, live_windows, live_blocks)
  local out, changed, restored = {}, false, nil
  live_windows = live_windows or {}
  live_blocks = live_blocks or {}
  for _, e in ipairs(entries or {}) do
    local alive = (e.kind == "window" and e.window_id and live_windows[e.window_id])
      or (e.kind == "pane" and e.block_id and live_blocks[e.block_id])
    if alive then
      changed = true
      if not restored then restored = e end
    else
      out[#out + 1] = e
    end
  end
  return out, changed, restored
end

function M.recent_reopen(last_reopen, live_windows, now, cooldown_secs)
  if type(last_reopen) ~= "table" or type(last_reopen.at) ~= "number" then return nil end
  local dt = (now or os.time()) - last_reopen.at
  if dt < 0 or dt > (cooldown_secs or M.COOLDOWN_AGENT) then return nil end
  if last_reopen.window_id and live_windows and not live_windows[last_reopen.window_id] then
    return nil
  end
  return last_reopen
end

function M.cmd_key(cmd, cwd)
  if type(cmd) ~= "table" or #cmd == 0 then return nil end
  local parts = { util.basename(tostring(cmd[1])) }
  for i = 2, #cmd do parts[i] = tostring(cmd[i]) end
  local key = table.concat(parts, "\0")
  if #cmd == 1 then
    if not cwd or cwd == "" then return nil end
    return key .. "\0@" .. cwd
  end
  return key
end

local function collect_layout_blocks(node, out)
  out = out or {}
  if type(node) ~= "table" then return out end
  if type(node.split) == "table" then
    collect_layout_blocks(node.split.before, out)
    collect_layout_blocks(node.split.after, out)
  elseif type(node.block) == "table" then
    out[#out + 1] = node.block
  end
  return out
end

local function sorted_cwds(list)
  local out = {}
  for _, item in ipairs(list or {}) do
    out[#out + 1] = tostring(item.cwd or "")
  end
  table.sort(out)
  return table.concat(out, "\0")
end

-- Check whether an entry (same window/block ID, same running resume command, or same tab label + cwds) is already live
function M.find_live_duplicate(entry, live_windows_info, target_sid)
  if type(entry) ~= "table" or type(live_windows_info) ~= "table" then return nil end
  local entry_blocks = collect_layout_blocks(entry.layout)
  local want_cmds = {}
  for _, b in ipairs(entry_blocks) do
    local k = M.cmd_key(b.command, b.cwd)
    if k then want_cmds[k] = true end
  end

  for _, w in ipairs(live_windows_info) do
    if entry.kind == "window" and entry.window_id and w.window_id == entry.window_id then
      return { session_id = w.session_id, window_id = w.window_id, label = w.label, reason = "same_window" }
    end
    for _, p in ipairs(w.panes or {}) do
      if entry.kind == "pane" and entry.block_id and p.block_id == entry.block_id then
        return { session_id = w.session_id, window_id = w.window_id, block_id = p.block_id, label = w.label, reason = "same_block" }
      end
      local pk = M.cmd_key(p.command, p.cwd)
      if pk and want_cmds[pk] then
        return { session_id = w.session_id, window_id = w.window_id, block_id = p.block_id, label = w.label, reason = "same_command" }
      end
    end
  end

  if entry.kind == "window" and type(entry.label) == "string" and entry.label ~= "" and #entry_blocks > 0 then
    local want_cwds = sorted_cwds(entry_blocks)
    if want_cwds ~= "" then
      for _, w in ipairs(live_windows_info) do
        if (not target_sid or w.session_id == target_sid)
          and w.label == entry.label
          and #(w.panes or {}) == #entry_blocks
          and sorted_cwds(w.panes) == want_cwds then
          return { session_id = w.session_id, window_id = w.window_id, label = w.label, reason = "same_tab" }
        end
      end
    end
  end
  return nil
end

function M.remove_at(entries, idx)
  local out = {}
  for i, e in ipairs(entries or {}) do
    if i ~= idx then out[#out + 1] = e end
  end
  return out
end

function M.find_index(entries, query)
  local q = tostring(query or ""):lower()
  if q == "" then return nil end
  for i, e in ipairs(entries or {}) do
    if tostring(e.label or ""):lower():find(q, 1, true) then return i end
    for _, p in ipairs(e.panes or {}) do
      if tostring(p.label or ""):lower():find(q, 1, true)
        or tostring(p.cwd or ""):lower():find(q, 1, true)
        or tostring(p.program or ""):lower():find(q, 1, true) then
        return i
      end
    end
  end
  return nil
end

function M.collect_commands(node, out)
  out = out or {}
  if type(node) ~= "table" then return out end
  if type(node.split) == "table" then
    M.collect_commands(node.split.before, out)
    M.collect_commands(node.split.after, out)
  elseif type(node.block) == "table" and type(node.block.command) == "table" then
    local exe = node.block.command[1]
    if type(exe) == "string" and exe ~= "" and not exe:find("/", 1, true) then
      out[#out + 1] = exe
    end
  end
  return out
end

function M.to_rex_layout(node, resolved)
  if type(node) ~= "table" then return nil end
  if type(node.split) == "table" then
    local sp = node.split
    local before = M.to_rex_layout(sp.before, resolved)
    local after = M.to_rex_layout(sp.after, resolved)
    if before and after then
      if sp.direction == "vertical" then
        return util.vsplit(sp.ratio, before, after)
      end
      return util.hsplit(sp.ratio, before, after)
    end
    return before or after
  end
  if type(node.block) == "table" then
    local b = node.block
    local cmd = copy_array(b.command)
    if cmd and resolved and not cmd[1]:find("/", 1, true) and resolved[cmd[1]] then
      cmd[1] = resolved[cmd[1]]
    end
    return util.block{ label = b.label, cwd = b.cwd, command = cmd }
  end
  return nil
end

function M.format_age(closed_at, now)
  local diff = math.max(0, (now or os.time()) - (tonumber(closed_at) or 0))
  if diff < 60 then return tostring(math.floor(diff)) .. "s ago" end
  if diff < 3600 then return tostring(math.floor(diff / 60)) .. "m ago" end
  if diff < 86400 then return tostring(math.floor(diff / 3600)) .. "h ago" end
  return tostring(math.floor(diff / 86400)) .. "d ago"
end

function M.format_subtitle(entry)
  local panes = type(entry) == "table" and entry.panes or {}
  local parts = {}
  if #panes > 1 then parts[#parts + 1] = tostring(#panes) .. " panes" end
  local names, seen = {}, {}
  for _, p in ipairs(panes) do
    local nm = p.label or p.program
    if nm and nm ~= "" and not seen[nm] then
      seen[nm] = true
      names[#names + 1] = nm
    end
  end
  if #names > 0 then parts[#parts + 1] = table.concat(names, ", ") end
  local cwd = panes[1] and panes[1].cwd
  if cwd and cwd ~= "" then parts[#parts + 1] = util.pretty_path(cwd) end
  return table.concat(parts, " · ")
end

function M.read_state(path, decode)
  path = path or M.path()
  decode = decode or (rex and rex.json and rex.json.decode)
  if not decode then return { entries = {} } end
  local f = io.open(path, "r")
  if not f then return { entries = {} } end
  local raw = f:read("*a")
  f:close()
  if not raw or raw == "" then return { entries = {} } end
  local ok, data = pcall(decode, raw)
  if ok and type(data) == "table" then
    return {
      entries = type(data.entries) == "table" and data.entries or {},
      last_reopen = type(data.last_reopen) == "table" and data.last_reopen or nil,
    }
  end
  return { entries = {} }
end

function M.write_state(path, state, encode)
  path = path or M.path()
  encode = encode or (rex and rex.json and rex.json.encode)
  if not encode then return false end
  state = type(state) == "table" and state or {}
  local payload = { entries = state.entries or {} }
  if type(state.last_reopen) == "table" then payload.last_reopen = state.last_reopen end
  local encoded = encode(payload, { indent = true })
  if not encoded then return false end
  local tmp = path .. ".tmp"
  local f = io.open(tmp, "w")
  if not f then return false end
  f:write(encoded .. "\n")
  f:close()
  return os.rename(tmp, path) == true
end

function M.read(path, decode)
  return M.read_state(path, decode).entries
end

function M.write(path, entries, encode, last_reopen)
  return M.write_state(path, { entries = entries or {}, last_reopen = last_reopen }, encode)
end

return M
