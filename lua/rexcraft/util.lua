-- rexcraft/util.lua — Shared helpers for Rex Lua 5.1 config & actions

local M = {}

M.SHELL = "com.superlogical.terminal.shell"
M.TERMINAL = "com.superlogical.terminal"

local HOME = os.getenv("HOME") or ""
M.HOME = HOME

local FALLBACK_DIRS = {
  HOME .. "/.local/bin",
  HOME .. "/bin",
  HOME .. "/.cargo/bin",
  HOME .. "/.bun/bin",
  "/opt/homebrew/bin",
  "/usr/local/bin",
  "/usr/bin",
  "/bin",
}

local function build_path()
  local parts, seen = {}, {}
  local function add(d)
    if d ~= "" and not seen[d] then seen[d] = true; parts[#parts + 1] = d end
  end
  for d in (os.getenv("PATH") or ""):gmatch("[^:]+") do add(d) end
  for _, d in ipairs(FALLBACK_DIRS) do add(d) end
  return table.concat(parts, ":")
end

M.DEFAULT_PATH = build_path()
M.EXEC_ENV = { PATH = M.DEFAULT_PATH }

-- Decode file://hostname/path URLs reported by terminal.pwd
function M.file_url_to_path(url)
  if type(url) ~= "string" then return nil end
  local path = url:match("^file://[^/]*(/.*)$")
  if path == nil then return nil end
  return (path:gsub("%%(%x%x)", function(hex)
    return string.char(tonumber(hex, 16))
  end))
end

-- Shorten $HOME/... to ~/...
function M.pretty_path(path)
  if type(path) ~= "string" then return "" end
  if HOME ~= "" and (path == HOME or path:sub(1, #HOME + 1) == HOME .. "/") then
    return "~" .. path:sub(#HOME + 1)
  end
  return path
end

function M.basename(path)
  if type(path) ~= "string" or path == "" then return "" end
  local clean = path:gsub("/+$", "")
  if clean == "" then return "/" end
  return clean:match("([^/]+)$") or clean
end

function M.trim(s)
  if type(s) ~= "string" then return "" end
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Resolve the focused block's real working directory (foreground process cwd first, then OSC 7 pwd)
function M.cwd(ctx)
  if ctx == nil or ctx.block_id == nil then return nil end
  local info = rex.block.call(M.TERMINAL, "process", { block_id = ctx.block_id })
  if type(info) == "table" and type(info.foreground) == "table"
    and type(info.foreground.cwd) == "string" and info.foreground.cwd ~= "" then
    return info.foreground.cwd
  end
  local pwd = rex.block.call(M.TERMINAL, "pwd", { block_id = ctx.block_id })
  if type(pwd) == "table" then
    return M.file_url_to_path(pwd.pwd)
  end
  return nil
end

-- Run a local command safely with full PATH
function M.exec(argv, opts)
  opts = opts or {}
  if opts.env == nil then
    opts.env = M.EXEC_ENV
  end
  if opts.timeout == nil then
    opts.timeout = 10
  end
  return rex.exec(argv, opts)
end

-- Find git root for a directory (nil if not a git repo)
function M.git_root(dir)
  if not dir or dir == "" then return nil end
  local r = M.exec({ "git", "rev-parse", "--show-toplevel" }, { cwd = dir, timeout = 3 })
  if r and r.ok then
    local out = M.trim(r.stdout)
    if out ~= "" then return out end
  end
  return nil
end

function M.git_branch(dir)
  if not dir or dir == "" then return nil end
  local r = M.exec({ "git", "rev-parse", "--abbrev-ref", "HEAD" }, { cwd = dir, timeout = 3 })
  if r and r.ok then
    local out = M.trim(r.stdout)
    if out ~= "" then return out end
  end
  return nil
end

function M.which(name)
  local r = M.exec({ "sh", "-c", 'command -v "$1"', "sh", name })
  return r ~= nil and r.ok == true
end

-- Names Rex's own PATH finds (set)
local function path_has(names)
  local argv = { "sh", "-c", 'for c; do command -v "$c" >/dev/null 2>&1 && echo "$c"; done', "sh" }
  for _, n in ipairs(names) do argv[#argv + 1] = n end
  local r = M.exec(argv, { env = { PATH = os.getenv("PATH") or "" } })
  local have = {}
  if r and r.stdout then
    for line in r.stdout:gmatch("[^\r\n]+") do have[line] = true end
  end
  return have
end

-- name -> absolute path from lines "REXCRAFT_PATH:<name>=<path>"; shell startup noise is ignored
function M.parse_shell_paths(stdout)
  local found = {}
  for line in tostring(stdout or ""):gmatch("[^\r\n]+") do
    local name, path = line:match("^REXCRAFT_PATH:([^=]+)=(/.+)$")
    if name then found[name] = path end
  end
  return found
end

-- Absolute paths the user's interactive shell finds, asked once for all names
local POSIX_SHELLS = { zsh = true, bash = true, sh = true, ksh = true, dash = true }
local function shell_paths(names)
  local sh = os.getenv("SHELL") or "/bin/zsh"
  local base = M.basename(sh)
  local argv
  if base == "fish" then
    local script = 'for c in $argv; set p (type -P -- $c 2>/dev/null); if string match -q "/*" -- $p; echo "REXCRAFT_PATH:$c=$p"; end; end'
    argv = { sh, "-ic", script, "--" }
  else
    if not POSIX_SHELLS[base] then sh = "/bin/zsh" end
    local script = 'for c in "$@"; do p=$(command -v -- "$c" 2>/dev/null); case "$p" in /*) printf "REXCRAFT_PATH:%s=%s\\n" "$c" "$p" ;; esac; done'
    argv = { sh, "-ic", script, "sh" }
  end
  for _, n in ipairs(names) do argv[#argv + 1] = n end
  local r = M.exec(argv, { timeout = 5 })
  if not (r and r.ok) then return nil end
  return M.parse_shell_paths(r.stdout)
end

M.lookups = { path = path_has, shell = shell_paths }
M.cmd_cache = {}

-- name -> bare name (Rex's PATH has it) or absolute path (only the interactive shell has it); absent names are left out.
-- cache maps name -> string or false and is filled by this call.
function M.resolve_names(names, cache, lookups)
  local todo, seen = {}, {}
  for _, n in ipairs(names) do
    if cache[n] == nil and not seen[n] then seen[n] = true; todo[#todo + 1] = n end
  end
  if #todo > 0 then
    local have, miss = lookups.path(todo) or {}, {}
    for _, n in ipairs(todo) do
      if have[n] then cache[n] = n else miss[#miss + 1] = n end
    end
    if #miss > 0 then
      local paths = lookups.shell(miss)
      if type(paths) == "table" then
        for _, n in ipairs(miss) do cache[n] = paths[n] or false end
      end
    end
  end
  local out = {}
  for _, n in ipairs(names) do out[n] = cache[n] or nil end
  return out
end

function M.resolve_cmds(names)
  return M.resolve_names(names, M.cmd_cache, M.lookups)
end

function M.viewer()
  local v = M.cfg and M.cfg.viewer
  if v then return v end
  local leaf = M.resolve_cmds({ "leaf" }).leaf
  if leaf then return { leaf } end
  return { "less", "-R" }
end

-- Registered action bodies by name, so help can call a run directly (rex.ui fails inside rex.invoke)
M.actions = {}

function M.action(spec)
  M.actions[spec.name] = spec.run
  return rex.action(spec)
end

function M.interactive(ctx)
  return ctx.origin == "key" or ctx.origin == "palette"
end

-- rex.ui prompt: nil when cancelled, an error for any other failure
function M.ask(kind, opts)
  local res, why = rex.ui[kind](opts)
  if res == nil and why ~= nil and why ~= "cancelled" then
    error("rexcraft: " .. tostring(opts.title) .. ": " .. tostring(why), 0)
  end
  return res
end

function M.queue(ctx, name, args)
  if ctx.client_id == nil then error("rexcraft: " .. name .. " needs the Rex app", 0) end
  return rex.client.queue(name, args)
end

local KEY_GLYPHS = { { "ctrl%+", "⌃" }, { "alt%+", "⌥" }, { "shift%+", "⇧" }, { "cmd%+", "⌘" }, { ">", " " } }

function M.pretty_key(k)
  if type(k) ~= "string" then return nil end
  for _, g in ipairs(KEY_GLYPHS) do k = k:gsub(g[1], g[2]) end
  return k
end

-- Truncate to n characters (UTF-8 aware), ending with an ellipsis
function M.utf8_trunc(s, n)
  local chars = {}
  for c in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do chars[#chars + 1] = c end
  if #chars <= n then return s end
  return table.concat(chars, "", 1, n - 1) .. "…"
end

-- Process label per the terminal.process rule: script, else argv0, else name
function M.proc_name(fg)
  if type(fg) ~= "table" then return "" end
  local n = M.basename(fg.script or fg.argv0 or fg.name or "")
  return (n:gsub("^%-", ""):gsub("%.m?js$", ""):gsub("%.py$", ""))
end

-- Layout node builders matching Rex Server API rev 31 schema (with explicit block label support)
function M.block(spec)
  spec = spec or {}
  local options = {}
  if spec.cwd and spec.cwd ~= "" then options.cwd = spec.cwd end
  if spec.command then options.command = spec.command end
  if spec.shell then options.shell = spec.shell end
  if spec.initial_input then options.initial_input = spec.initial_input end
  if spec.keep_open then options.exit = { on_completion = false } end

  local node = {
    flavor = spec.flavor or M.SHELL,
  }
  if spec.label and spec.label ~= "" then
    node.label = spec.label
  end
  if next(options) ~= nil then
    node.options = options
  end
  return { block = node }
end

function M.hsplit(ratio, before, after)
  return {
    split = {
      direction = "horizontal",
      ratio = ratio or 0.5,
      before = before,
      after = after,
    },
  }
end

function M.vsplit(ratio, before, after)
  return {
    split = {
      direction = "vertical",
      ratio = ratio or 0.5,
      before = before,
      after = after,
    },
  }
end

-- List non-local hosts configured on the server
function M.remote_hosts()
  local ok, list = pcall(rex.servers)
  if ok and type(list) == "table" then return list end
  return {}
end

-- Shell-escape a single argument for safe initial_input typing
function M.sh_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

-- Sanitize a string into a lowercase hyphenated Rex label
function M.slug(s)
  local out = tostring(s or ""):lower():gsub("[^a-z0-9]+", "-"):gsub("^%-+", ""):gsub("%-+$", "")
  if out == "" then return "work" end
  return out:sub(1, 40)
end

-- Collect all blocks from a session.view result
function M.collect_view_blocks(view)
  local out = {}
  if type(view) ~= "table" or type(view.windows) ~= "table" then return out end
  for w_idx, win in ipairs(view.windows) do
    for _, layer in ipairs(win.layers or {}) do
      for _, blk in ipairs(layer.blocks or {}) do
        out[#out + 1] = {
          window_id = win.window_id,
          window_label = win.label or ("Tab " .. tostring(w_idx)),
          window_index = w_idx,
          layer_id = layer.layer_id,
          layer_kind = layer.kind or "tiled",
          block_id = blk.block_id,
          label = (blk.label ~= nil and blk.label ~= "") and blk.label or "shell",
          creator_name = blk.creator_name,
          flavor = blk.flavor,
        }
      end
    end
  end
  return out
end

return M
