-- scripts/cfg.lua — print config as JSON; `rex do scripts/cfg.lua get=subagents|get=runtime|schema=1 [config=<path>]`
local src = debug.getinfo(1, "S").source:gsub("^@", "")
local root = src:match("^(.*)/scripts/[^/]+$") or "."
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local config = require("rexcraft.config")
local args = rex.args or {}
if args.config and args.config ~= "" then
  local path = args.config
  config.path = function() return path end
end

local cfg = config.load()
if args.schema then
  local rows = config.settings_schema(cfg)
  for _, r in ipairs(rows) do
    local v = config.get_path(cfg, r.key)
    if v == nil then
      if r.default == "default" then v = "default" elseif type(r.default) == "boolean" then v = false end
    end
    r.value = v
  end
  print(rex.json.encode({ rows = rows, settings = config.read(config.path()).settings or {} }))
elseif args.get == "runtime" then
  print(rex.json.encode(config.runtime(cfg)))
else
  local v = cfg
  for part in tostring(args.get or ""):gmatch("[^.]+") do
    if type(v) ~= "table" then v = nil break end
    v = v[part]
  end
  print(rex.json.encode(v))
end
