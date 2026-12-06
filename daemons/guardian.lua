-- daemons/guardian.lua — all-session daemon: pane labels, dev-server ports, failure zoom, status JSON
-- Run with: rex do <repo>/daemons/guardian.lua --all   (scripts/guardian-ctl.sh start)

local src = debug.getinfo(1, "S").source:gsub("^@", "")
local root = src:match("^(.*)/daemons/[^/]+$") or "."
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local util = require("rexcraft.util")
local rules = require("rexcraft.guardian_rules")
local history = require("rexcraft.history")
local cfg = require("rexcraft.config").load()
local G = cfg.guardian

if G.enabled == false then
  rex.log("info", "rexcraft guardian disabled in config")
  rex.stop(0)
  return
end

local XDG = os.getenv("XDG_CACHE_HOME")
local CACHE_DIR = ((XDG and XDG ~= "") and XDG or (util.HOME .. "/.cache")) .. "/rexcraft"
local STATUS_PATH = CACHE_DIR .. "/guardian-status.json"
local CLOSED_PATH = history.path()
local AUTO_CLOSE_PATH = rules.auto_close_path()
rex.exec({ "mkdir", "-p", "-m", "700", CACHE_DIR }, { env = util.EXEC_ENV, timeout = 2 })

local NOTABLE = {}
for _, a in pairs(cfg.agents) do
  local proc = a.proc or (type(a.cmd) == "table" and util.basename(a.cmd[1]))
  if proc and proc ~= "" then NOTABLE[proc] = proc end
end
for _, n in ipairs({ "nvim", "vim", "lazygit", "htop", "btop", "node", "vite", "python3", "psql", "ssh", "cargo", "go" }) do
  NOTABLE[n] = n
end
NOTABLE.python3 = "python"

local AGENT_CMDS = {}
for _, a in pairs(cfg.agents) do
  local proc = a.proc or (type(a.cmd) == "table" and util.basename(a.cmd[1]))
  if proc and proc ~= "" then AGENT_CMDS[proc] = true end
end

local SHELL_NAMES = { zsh = true, bash = true, fish = true, sh = true, dash = true, login = true }

-- block_id -> { session_id, window_id, dir, branch, proc, ports, managed_label, last_label, resume, seen_working, status }
local blocks = {}
local managed_windows = {} -- window_id -> label we set
local win_info = {}        -- window_id -> { label, blocks }
local win_views = {}       -- window_id -> { session_id, win }
local session_wins = {}    -- session_id -> { [window_id] = true }
local session_blocks = {}  -- session_id -> { [block_id] = true }
local live_blocks = {}     -- block_id -> window_id
local closed_by_win = {}   -- block_id -> ts (blocks already saved as part of a closed window)
local pending_panes = {}   -- block_id -> { st, timer } (brief stash in case window_closed follows block_closed)
local active_window = {}   -- session_id -> active window_id
local view_timers = {}     -- session_id -> debounce timer
local auto_close_timers = {} -- block_id -> close countdown timer
local branch_cache = {}    -- dir -> { branch, ts }
local branch_count = 0

local function basename(path)
  local b = util.basename(path)
  if b == "" then return nil end
  if path:gsub("/+$", "") == util.HOME then return "~" end
  return b
end

local function is_conflict(err)
  local e = tostring(err):lower()
  return e:find("%f[%w]409%f[%W]") ~= nil or e:find("%f[%w]conflict%f[%W]") ~= nil
end

local function git_branch(dir)
  if not dir or dir == "" or dir == util.HOME then return nil end
  local now = os.time()
  local cached = branch_cache[dir]
  if cached and (now - cached.ts) < 15 then return cached.branch end
  if branch_count > 200 then branch_cache, branch_count = {}, 0 end
  local br = util.git_branch(dir)
  if br == "HEAD" then br = nil end
  if branch_cache[dir] == nil then branch_count = branch_count + 1 end
  branch_cache[dir] = { branch = br, ts = now }
  return br
end

local function ensure_block(session_id, block_id)
  local b = blocks[block_id]
  if not b then
    b = { session_id = session_id, ports = {}, status = {} }
    blocks[block_id] = b
  else
    b.session_id = session_id or b.session_id
  end
  return b
end

local function compute_label(b)
  local dir_name = b.dir and basename(b.dir)
  local port_suffix = (#b.ports > 0) and (" :" .. tostring(b.ports[1])) or ""
  local p = b.proc and NOTABLE[b.proc]
  if p then
    if dir_name and dir_name ~= "~" then return p .. " · " .. dir_name .. port_suffix end
    return p .. port_suffix
  end
  if dir_name then
    if b.branch and port_suffix == "" then return util.utf8_trunc(dir_name .. "@" .. b.branch, 34) end
    return dir_name .. port_suffix
  end
  return nil
end

local function rename_window(b)
  local win_id = b.window_id
  if not (win_id and b.dir) then return end
  local want = basename(b.dir)
  local info = win_info[win_id]
  if not want or want == "~" or not info or info.label == want then return end
  if not rules.can_rename_window(info, managed_windows[win_id]) then return end
  local _, err = rex.session.set_window_label{ session_id = b.session_id, window_id = win_id, label = want }
  if err == nil then
    managed_windows[win_id] = want
    info.label = want
  end
end

local function update_labels(session_id, block_id)
  local b = blocks[block_id]
  if not b or G.labels == false then return end
  local target = compute_label(b)
  if not target or target == "" then return end

  local desc = rex.session.describe_block{ session_id = session_id, block_id = block_id }
  if type(desc) ~= "table" or type(desc.block) ~= "table" then return end
  b.window_id = desc.block.window_id or b.window_id
  local current = desc.block.label or ""
  if (current == "" or current == "shell" or current == b.managed_label) and current ~= target then
    local _, err = rex.session.set_block_label{ session_id = session_id, block_id = block_id, label = target }
    if err == nil then b.managed_label = target end
  end
  rename_window(b)
end

-- Read a session's windows: tab labels, block counts, active window. Attach on 409.
local attached = false
local function view_of(session_id)
  local view, err = rex.session.view{ session_id = session_id }
  if err ~= nil and is_conflict(err) then
    if not attached then
      local _, aerr = rex.call("session.attach_all", { event_scope = "session" })
      if aerr == nil then
        attached = true
      else
        rex.log("warn", "attach_all failed: " .. tostring(aerr))
        rex.call("session.attach", { session_id = session_id })
      end
    else
      rex.call("session.attach", { session_id = session_id })
    end
    view, err = rex.session.view{ session_id = session_id }
  end
  return view, err
end

local function fetch_resume(sid, bid)
  local b = ensure_block(sid, bid)
  local res = rex.block.call(util.TERMINAL, "program_resume_records", { session_id = sid, block_id = bid })
  b.resume = history.pick_resume(res)
end

local function sweep_closed_by_win(now)
  for bid, ts in pairs(closed_by_win) do
    if (now - ts) >= 180 then closed_by_win[bid] = nil end
  end
end

local function record_closed(entry)
  if not entry then return end
  history.with_lock(history.lock_path(CLOSED_PATH), function()
    local st = history.read_state(CLOSED_PATH)
    st.entries = history.push(st.entries, entry)
    history.write_state(CLOSED_PATH, st)
  end, { fail_soft = true, max_tries = 30 })
end

local function prune_live_history(mark_reopen)
  history.with_lock(history.lock_path(CLOSED_PATH), function()
    local st = history.read_state(CLOSED_PATH)
    if #st.entries == 0 then return end
    local next_entries, changed, restored = history.prune_live(st.entries, win_views, live_blocks)
    if changed then
      st.entries = next_entries
      if mark_reopen and restored then
        local wv = restored.window_id and win_views[restored.window_id]
        st.last_reopen = {
          at = os.time(),
          session_id = (wv and wv.session_id) or restored.session_id,
          window_id = restored.window_id,
          label = restored.label,
          source = "undo",
        }
      end
      history.write_state(CLOSED_PATH, st)
    end
  end, { fail_soft = true, max_tries = 30 })
end

local function capture_window_close(wid)
  local wv = win_views[wid]
  if not wv then
    managed_windows[wid] = nil
    win_info[wid] = nil
    return
  end
  local now = os.time()
  sweep_closed_by_win(now)
  local merged = {}
  for _, layer in ipairs(wv.win.layers or {}) do
    for _, blk in ipairs(layer.blocks or {}) do
      local bid = blk.block_id
      if bid then
        local p = pending_panes[bid]
        if p then
          if p.timer then p.timer:cancel() end
          merged[bid] = p.st
          pending_panes[bid] = nil
        elseif blocks[bid] then
          merged[bid] = blocks[bid]
        end
        live_blocks[bid] = nil
      end
    end
  end
  local snap = history.snapshot_window(wv.session_id, wv.win, merged, now)
  if snap then
    for _, layer in ipairs(wv.win.layers or {}) do
      for _, blk in ipairs(layer.blocks or {}) do
        if blk.block_id then closed_by_win[blk.block_id] = now end
      end
    end
    record_closed(snap)
  end
  win_views[wid] = nil
  managed_windows[wid] = nil
  win_info[wid] = nil
end

local function refresh_view(session_id, from_hydrate)
  local view = view_of(session_id)
  if type(view) ~= "table" then return nil end
  active_window[session_id] = view.active_window_id
  local seen_wins, seen_blocks = {}, {}
  for _, win in ipairs(view.windows or {}) do
    seen_wins[win.window_id] = true
    win_views[win.window_id] = { session_id = session_id, win = win }
    local n = 0
    for _, layer in ipairs(win.layers or {}) do n = n + #(layer.blocks or {}) end
    win_info[win.window_id] = { label = win.label or "", blocks = n }
    for _, layer in ipairs(win.layers or {}) do
      for _, blk in ipairs(layer.blocks or {}) do
        local bid = blk.block_id
        if bid then
          seen_blocks[bid] = true
          live_blocks[bid] = win.window_id
          local b = blocks[bid]
          if not b and blk.creator_name == util.TERMINAL then
            b = ensure_block(session_id, bid)
            local pwd = rex.block.call(util.TERMINAL, "pwd", { session_id = session_id, block_id = bid })
            if type(pwd) == "table" then
              b.dir = util.file_url_to_path(pwd.pwd)
              b.branch = git_branch(b.dir)
            end
            fetch_resume(session_id, bid)
          end
          if b then
            b.window_id = win.window_id
            if type(blk.label) == "string" and blk.label ~= "" then b.last_label = blk.label end
            if G.labels ~= false then rename_window(b) end
          end
        end
      end
    end
  end
  for prev_bid in pairs(session_blocks[session_id] or {}) do
    if not seen_blocks[prev_bid] and blocks[prev_bid] and blocks[prev_bid].session_id == session_id then
      live_blocks[prev_bid] = nil
    end
  end
  session_blocks[session_id] = seen_blocks
  for prev_wid in pairs(session_wins[session_id] or {}) do
    if not seen_wins[prev_wid] and win_views[prev_wid] and win_views[prev_wid].session_id == session_id then
      capture_window_close(prev_wid)
    end
  end
  session_wins[session_id] = seen_wins
  prune_live_history(not from_hydrate)
  return view
end

local function schedule_view(session_id)
  if view_timers[session_id] then view_timers[session_id]:cancel() end
  view_timers[session_id] = rex.after(0.5, function()
    view_timers[session_id] = nil
    refresh_view(session_id)
  end)
end

-- Debounced status JSON flush
local pending_flush = nil
local function flush_status()
  pending_flush = nil
  local snapshot = { updated_at = os.date("!%Y-%m-%dT%H:%M:%SZ"), blocks = {} }
  for bid, b in pairs(blocks) do
    if next(b.status) ~= nil or #b.ports > 0 or (b.proc and NOTABLE[b.proc]) then
      local status = {}
      for id, rec in pairs(b.status) do
        status[id] = { state = rec.state, kind = rec.kind, app = rec.effective_app or rec.app }
      end
      snapshot.blocks[bid] = {
        session_id = b.session_id,
        label = b.managed_label,
        dir = b.dir,
        branch = b.branch,
        proc = b.proc,
        ports = (#b.ports > 0) and b.ports or nil,
        status = status,
      }
    end
  end
  local encoded = rex.json.encode(snapshot, { indent = true })
  if encoded then
    local tmp = STATUS_PATH .. ".tmp"
    local f = io.open(tmp, "w")
    if f then
      f:write(encoded .. "\n")
      f:close()
      os.rename(tmp, STATUS_PATH)
    end
  end
end

local function schedule_flush()
  if pending_flush then pending_flush:cancel() end
  pending_flush = rex.after(0.4, flush_status)
end

local function set_ports(b, ports, processes)
  if G.ports == false then b.ports = {} return end
  local procs = {}
  for _, p in ipairs(processes or {}) do procs[p.pid] = p end
  b.ports = rules.filter_ports(ports, procs, AGENT_CMDS)
end

local function set_process(b, fg)
  local name = type(fg) == "table" and util.proc_name(fg) or ""
  b.proc = (name ~= "" and not SHELL_NAMES[name]) and name or nil
  if type(fg) == "table" and type(fg.cwd) == "string" and fg.cwd ~= "" then
    b.dir = fg.cwd
    b.branch = git_branch(fg.cwd)
  end
end

local function status_key(id)
  return (type(id) == "string") and id or ""
end

local function cancel_auto_close(bid)
  if bid and auto_close_timers[bid] then
    auto_close_timers[bid]:cancel()
    auto_close_timers[bid] = nil
  end
end

local function handle_auto_close(sid, bid, b, ev_id, rec)
  if status_key(ev_id) ~= "" then return end
  local state = type(rec) == "table" and tostring(rec.state or ""):lower() or ""
  if state == "working" then b.seen_working = true end
  local armed = rules.read_auto_close(AUTO_CLOSE_PATH)[bid]
  if not armed then return end
  local action = rules.auto_close_action(state, b.seen_working)
  if action == "working" or action == "cancel" then
    cancel_auto_close(bid)
  elseif action == "schedule" then
    cancel_auto_close(bid)
    local delay = math.max(0, tonumber(armed.delay) or 0)
    auto_close_timers[bid] = rex.after(delay, function()
      auto_close_timers[bid] = nil
      local cur = blocks[bid]
      if not cur then return end
      local root = cur.status and cur.status[""]
      if not (type(root) == "table" and tostring(root.state or ""):lower() == "done") then return end
      if not rules.read_auto_close(AUTO_CLOSE_PATH)[bid] then return end
      local _, cerr = rex.call("block.close", { session_id = cur.session_id or sid, block_id = bid, undoable = true })
      if cerr ~= nil and not tostring(cerr):lower():find("not_found", 1, true) then
        rex.log("warn", "auto_close block.close failed: " .. tostring(cerr))
        return
      end
      rules.disarm_auto_close(AUTO_CLOSE_PATH, bid)
    end)
  end
end

-- Event handlers ------------------------------------------------------------

rex.on("terminal.pwd_changed", function(ctx, ev)
  local path = util.file_url_to_path(ev.pwd)
  if not path then return end
  local b = ensure_block(ctx.session_id, ctx.block_id)
  b.dir = path
  b.branch = git_branch(path)
  update_labels(ctx.session_id, ctx.block_id)
  schedule_flush()
end)

rex.on("terminal.process_changed", function(ctx, ev)
  local b = ensure_block(ctx.session_id, ctx.block_id)
  set_process(b, ev.foreground)
  update_labels(ctx.session_id, ctx.block_id)
  schedule_flush()
end)

rex.on("terminal.ports_changed", function(ctx, ev)
  local b = ensure_block(ctx.session_id, ctx.block_id)
  set_ports(b, ev.ports, ev.processes)
  update_labels(ctx.session_id, ctx.block_id)
  schedule_flush()
end)

rex.on("terminal.program_status_changed", function(ctx, ev)
  local b = ensure_block(ctx.session_id, ctx.block_id)
  b.status[status_key(ev.id)] = ev.record or {}
  handle_auto_close(ctx.session_id, ctx.block_id, b, ev.id, ev.record)
  schedule_flush()
end)

rex.on("terminal.program_status_removed", function(ctx, ev)
  local b = blocks[ctx.block_id]
  if not b then return end
  for _, id in ipairs(ev.ids or {}) do
    local k = status_key(id)
    b.status[k] = nil
    if k == "" then cancel_auto_close(ctx.block_id) end
  end
  schedule_flush()
end)

rex.on("terminal.child_exited", function(ctx, ev)
  if G.zoom_on_fail == false or type(ev.exit_code) ~= "number" or ev.exit_code == 0 then return end
  local desc = rex.session.describe_block{ session_id = ctx.session_id, block_id = ctx.block_id }
  if type(desc) ~= "table" or type(desc.block) ~= "table" then return end
  if not rules.zoom_match(desc.block.label, G.zoom_labels) then return end
  local view = view_of(ctx.session_id)
  if type(view) ~= "table" or desc.block.window_id ~= view.active_window_id then return end
  rex.session.zoom_block{ session_id = ctx.session_id, block_id = ctx.block_id, zoom = true }
end)

rex.on("terminal.program_resume_changed", function(ctx, ev)
  local b = ensure_block(ctx.session_id, ctx.block_id)
  if type(ev) == "table" and type(ev.records) == "table" then
    b.resume = history.pick_resume(ev)
  else
    fetch_resume(ctx.session_id, ctx.block_id)
  end
end)

rex.on("session_view_changed", function(ctx)
  if ctx.session_id then schedule_view(ctx.session_id) end
end)

rex.on("block_closed", function(ctx, ev)
  local bid = (type(ev) == "table" and ev.block_id) or ctx.block_id
  if not bid then return end
  local b = blocks[bid]
  local now = os.time()
  local from_win = closed_by_win[bid]
  closed_by_win[bid] = nil
  if b and not (from_win and (now - from_win) < 180) then
    -- briefly stash in case window_closed or debounced refresh_view captures the whole window
    if pending_panes[bid] and pending_panes[bid].timer then pending_panes[bid].timer:cancel() end
    local sid = b.session_id or ctx.session_id
    local lbl = b.last_label or b.managed_label
    local st_copy = b
    pending_panes[bid] = {
      st = st_copy,
      timer = rex.after(1.0, function()
        pending_panes[bid] = nil
        local fw = closed_by_win[bid]
        if fw and (os.time() - fw) < 180 then return end
        local snap = history.snapshot_pane(sid, bid, st_copy, lbl, now)
        if snap then record_closed(snap) end
      end),
    }
  end
  live_blocks[bid] = nil
  cancel_auto_close(bid)
  rules.disarm_auto_close(AUTO_CLOSE_PATH, bid)
  if b then
    blocks[bid] = nil
    schedule_flush()
  end
end)

rex.on("window_closed", function(ctx, ev)
  local wid = (type(ev) == "table" and ev.window_id) or ctx.window_id
  if wid then capture_window_close(wid) end
end)

rex.on("session_destroyed", function(ctx, ev)
  local sid = (type(ev) == "table" and ev.session_id) or ctx.session_id
  if not sid then return end
  for wid in pairs(session_wins[sid] or {}) do
    capture_window_close(wid)
  end
  session_wins[sid] = nil
  session_blocks[sid] = nil
  for bid, b in pairs(blocks) do
    if b.session_id == sid then
      live_blocks[bid] = nil
      cancel_auto_close(bid)
      rules.disarm_auto_close(AUTO_CLOSE_PATH, bid)
      blocks[bid] = nil
    end
  end
  active_window[sid] = nil
  if view_timers[sid] then view_timers[sid]:cancel(); view_timers[sid] = nil end
  schedule_flush()
end)

-- Startup pass over panes that already exist ----------------------------------

local function hydrate()
  local list, err = rex.call("session.list")
  if err ~= nil or type(list) ~= "table" then
    rex.log("warn", "hydrate: session.list failed: " .. tostring(err))
    return 0
  end
  local count = 0
  for _, sess in ipairs(list.sessions or {}) do
    local sid = sess.session_id
    local view = refresh_view(sid, true)
    for _, blk in ipairs(type(view) == "table" and util.collect_view_blocks(view) or {}) do
      if blk.creator_name == util.TERMINAL then
        local bid = blk.block_id
        local b = ensure_block(sid, bid)
        b.window_id = blk.window_id
        local proc = rex.block.call(util.TERMINAL, "process", { session_id = sid, block_id = bid })
        if type(proc) == "table" then set_process(b, proc.foreground) end
        if b.dir == nil then
          local pwd = rex.block.call(util.TERMINAL, "pwd", { session_id = sid, block_id = bid })
          b.dir = type(pwd) == "table" and util.file_url_to_path(pwd.pwd) or nil
          b.branch = git_branch(b.dir)
        end
        local ports = rex.block.call(util.TERMINAL, "ports", { session_id = sid, block_id = bid })
        if type(ports) == "table" then set_ports(b, ports.ports, ports.processes) end
        local st = rex.block.call(util.TERMINAL, "program_status", { session_id = sid, block_id = bid })
        if type(st) == "table" then
          for _, rec in ipairs(st.records or {}) do
            local k = status_key(rec.id)
            b.status[k] = rec
            if k == "" and tostring(rec.state or ""):lower() == "working" then b.seen_working = true end
          end
        end
        fetch_resume(sid, bid)
        update_labels(sid, bid)
        count = count + 1
      end
    end
  end
  local ac_map = rules.read_auto_close(AUTO_CLOSE_PATH)
  local pruned_ac, ac_changed = rules.prune_auto_close(ac_map, live_blocks)
  if ac_changed then rules.write_auto_close(AUTO_CLOSE_PATH, pruned_ac) end
  return count
end

local ok, n = pcall(hydrate)
rex.log("info", ok and ("hydrated " .. n .. " blocks") or ("hydrate failed: " .. tostring(n)))
schedule_flush()
rex.log("info", "rexcraft guardian started")
