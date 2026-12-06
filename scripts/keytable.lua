-- scripts/keytable.lua — print the key table; `rex do scripts/keytable.lua [defaults=1] [check=1]`
local src = debug.getinfo(1, "S").source:gsub("^@", "")
local root = src:match("^(.*)/scripts/[^/]+$") or "."
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local config = require("rexcraft.config")
local util = require("rexcraft.util")
local args = rex.args or {}
local check = tostring(args.check) == "1"
local cfg = (check or tostring(args.defaults) == "1") and config.merge(config.defaults, {}) or config.load()

local lines = { "| Key | Command | What it does |", "| --- | --- | --- |" }
local errors = {}
for _, b in ipairs(config.resolve_bindings(cfg)) do
  local key = util.pretty_key(b.key)
  lines[#lines + 1] = ("| %s | %s | %s |"):format(key and ("`" .. key .. "`") or "palette", b.title, b.subtitle or "")
  if util.utf8_trunc(b.title, 32) ~= b.title then errors[#errors + 1] = "title over 32 chars: " .. b.id end
  if b.subtitle and util.utf8_trunc(b.subtitle, 60) ~= b.subtitle then errors[#errors + 1] = "subtitle over 60 chars: " .. b.id end
end
local table_text = table.concat(lines, "\n")

if not check then
  print(table_text)
  return
end

local f = io.open(root .. "/docs/keys.md", "r")
if not f then
  errors[#errors + 1] = "docs/keys.md not found"
else
  local doc = f:read("*a")
  f:close()
  local a, b = doc:find("<!-- keys:begin -->\n", 1, true)
  local c = doc:find("\n<!-- keys:end -->", 1, true)
  if not (a and c) then
    errors[#errors + 1] = "docs/keys.md is missing keys:begin / keys:end markers"
  elseif doc:sub(b + 1, c - 1) ~= table_text then
    errors[#errors + 1] = "docs/keys.md key table is out of date: run `rex do scripts/keytable.lua defaults=1`"
  end
end
if #errors > 0 then
  print(table.concat(errors, "\n"))
  rex.stop(1)
  error("keytable check failed", 0)
end
print("keytable: ok")
