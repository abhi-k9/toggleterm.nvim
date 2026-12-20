-- Ex argument parsing and tab completion for the commands registered in toggleterm.lua.

local fn = vim.fn
local config = require("toggleterm.config")

local M = {}
local shared, exec_options

---@class ParsedArgs: ExecOptions
---@field cmd? string

-- Completion shares the grammar with execution. Never expand user text
-- when the only question is which keys have already been used.
local function parse(args, options, keys_only)
  local result = {}
  local pos = 1
  args = args or ""
  while pos <= #args do
    local first, last, key = args:find("([%w_]+)=", pos)
    if not first and not args:find("%S", pos) then break end
    if not first or args:sub(pos, first - 1):find("%S") then
      error("ToggleTerm: expected key=value. Quote values that contain spaces.", 0)
    end
    if not options[key] then error("ToggleTerm: unknown option " .. key, 0) end
    if result[key] ~= nil then error("ToggleTerm: duplicate option " .. key, 0) end
    pos = last + 1
    local quote = args:sub(pos, pos)
    local value
    if quote == "'" or quote == '"' then
      local parts = {}
      pos = pos + 1
      local start = pos
      while true do
        local stop = args:find(quote, pos, true)
        if not stop then error("Unclosed quote for " .. key) end
        local segment = args:sub(start, stop - 1)
        local slashes = segment:match("(\\*)$")
        -- An odd run normally escapes the quote. A Windows directory
        -- such as "C:\" can end with a separator before either delimiter.
        local trailing = key == "dir"
          and fn.has("win32") == 1
          and (stop == #args or args:sub(stop + 1, stop + 1):match("%s"))
        if #slashes % 2 == 0 or trailing then
          table.insert(parts, segment)
          pos = stop + 1
          break
        end
        table.insert(parts, segment:sub(1, -2) .. quote)
        start = stop + 1
        pos = start
      end
      if pos <= #args and not args:sub(pos, pos):match("%s") then
        error("ToggleTerm: expected a space after " .. key, 0)
      end
      -- Only the directory resolver knows whether '$NAME', '%' or a
      -- backslash belongs to an existing filename.
      value = table.concat(parts)
      if not keys_only and key ~= "dir" then value = fn.expandcmd(value) end
    else
      local stop = args:find("%s", pos) or #args + 1
      value = args:sub(pos, stop - 1)
      pos = stop
    end
    if keys_only then
      value = true
    elseif key == "size" then
      value = config.validate_size(key, tonumber(value))
    elseif key == "go_back" or key == "open" then
      if value ~= "0" and value ~= "1" then error(key .. " must be 0 or 1", 0) end
      value = value == "1"
    end
    result[key] = value
  end
  return result
end

---@param args string
---@param toggle? boolean accept only options shared by ToggleTerm and TermNew
---@return ParsedArgs
function M.parse(args, toggle) return parse(args, toggle and shared or exec_options, false) end

-- Directory names and command prefixes are literal text, including "[" and ".".
local function matching(items, prefix)
  return vim.tbl_filter(function(item) return vim.startswith(item, prefix) end, items)
end

local windows = fn.has("win32") == 1
local separator = windows and "[/\\]" or "/"

function M.get_path_parts(path)
  if path == "" then return "", nil end
  if fn.isdirectory(path) == 1 then
    if path == "/" or path:match("^%a:[/\\]$") then return path, nil end
    return (path:gsub(separator .. "$", "")), nil
  end
  local base, tail = path:match("^(.*" .. separator .. ")(.*)$")
  if not base then return "", path end
  if base ~= "/" and not base:match("^%a:[/\\]$") then base = base:sub(1, -2) end
  return base, tail
end

local function directories(path)
  local base, prefix = M.get_path_parts(path)
  local root = base ~= "" and base or "."
  local suggestions = {}
  if base == "" and vim.startswith("git_dir", path) then suggestions[1] = "git_dir" end
  if fn.isdirectory(root) ~= 1 then return suggestions end
  local joiner = windows and path:find("\\", 1, true) and "\\" or "/"
  local start = base == "" and "" or base .. (base:match(separator .. "$") and "" or joiner)
  local ok, entries = pcall(fn.readdir, root)
  if not ok then return suggestions end
  for _, name in ipairs(entries) do
    if vim.startswith(name, prefix or "") and fn.isdirectory(start .. name) == 1 then
      local path = start .. name
      if path:find("%s") or path:match("^[\"']") then path = '"' .. path:gsub('"', '\\"') .. '"' end
      suggestions[#suggestions + 1] = path
    end
  end
  return suggestions
end

-- Neovim handles PATH separators and platform-specific executable suffixes.
-- Cache the inventory briefly, then filter it in memory as each key is typed.
local cache = {}
local function executables(prefix)
  local path, extensions, cwd = vim.env.PATH, vim.env.PATHEXT, fn.getcwd()
  local now = vim.uv.hrtime()
  if
    cache.path ~= path
    or cache.extensions ~= extensions
    or cache.cwd ~= cwd
    or now >= cache.expires
  then
    local seen, items = {}, {}
    for _, name in ipairs(fn.getcompletion("", "shellcmd")) do
      if not seen[name] and fn.executable(name) == 1 then
        seen[name] = true
        items[#items + 1] = name
      end
    end
    cache = { path = path, extensions = extensions, cwd = cwd, expires = now + 5e9, items = items }
  end
  return matching(cache.items, prefix)
end

local function flags(prefix) return matching({ "0", "1" }, prefix) end
local function no_values() return {} end
shared = {
  dir = directories,
  direction = function(prefix) return matching(config.directions, prefix) end,
  size = no_values,
  name = no_values,
}

---Offer unused keys or values for the current key, leaving other arguments intact.
local function complete(options)
  return function(lead, command, cursor)
    local key, prefix = lead:match("^([%w_]+)=(.*)$")
    if key and options[key] then
      return vim.tbl_map(function(item) return key .. "=" .. item end, options[key](prefix))
    end
    local last = cursor and cursor > 0 and cursor or #command
    local args = command:sub(1, last - #lead):gsub("^%s*%S+%s*", "")
    local ok, used = pcall(parse, args, options, true)
    local result = {}
    for name in pairs(options) do
      if vim.startswith(name, lead) and (not ok or not used[name]) then
        result[#result + 1] = name .. "="
      end
    end
    table.sort(result)
    return result
  end
end

exec_options = vim.tbl_extend("force", shared, { cmd = executables, open = flags, go_back = flags })
M.term_exec_complete = complete(exec_options)
M.toggle_term_complete = complete(shared)
return M
