-- Directory arguments are filesystem paths first. In particular neither
-- expandcmd() nor fs.normalize() is safe before checking a literal name.
local fn, uv = vim.fn, vim.uv
local utils = require("toggleterm.utils")
local windows = fn.has("win32") == 1
local M = {}

local function is_dir(path)
  local stat = uv.fs_stat(path)
  return stat and stat.type == "directory"
end

-- Win32 simplifies parents even during stat(). Check each prefix that
-- would disappear, then follow any junction before stepping to its parent.
-- Keep the drive or UNC share root intact when already at the root.
local function windows_parents(path)
  while true do
    local index = (path .. "/"):find("/../", 1, true)
    if not index then return path end
    local prefix = path:sub(1, index)
    if not is_dir(prefix) then return end
    local real = uv.fs_realpath(prefix)
    if not real then return end
    path = vim.fs.normalize(real .. "/..", { expand_env = false }) .. path:sub(index + 3)
  end
end

local function absolute(path)
  if windows then
    path = path:gsub("\\", "/")
    if path:match("^%a:/") or path:sub(1, 2) == "//" then return path end
    local cwd = utils.cwd():gsub("\\", "/")
    local drive = cwd:match("^%a:") or ""
    if path:sub(1, 1) == "/" then return drive .. path end
    if path:match("^%a:") then
      -- Another drive has its own working directory on Windows.
      if path:sub(1, 2):lower() ~= drive:lower() then return vim.fs.abspath(path) end
      path = path:sub(3)
    end
    return cwd:gsub("/$", "") .. "/" .. path
  end
  if path:sub(1, 1) == "/" then return path end
  return utils.cwd():gsub("/$", "") .. "/" .. path
end

local function checked(path)
  if path == "" or path:find("[%z\r\n]") then return end
  path = absolute(path)
  if windows and path:find("/..", 1, true) then path = windows_parents(path) end
  if not path or not is_dir(path) then return end
  -- On Unix the kernel validates the entire spelling, including file/..
  -- and missing/.. components. Only parent traversal needs a physical path. Ordinary
  -- symlink names remain useful for display and project selection.
  if not windows and (path .. "/"):find("/../", 1, true) then return uv.fs_realpath(path) end
  return vim.fs.normalize(path, { expand_env = false })
end

local function expand(path)
  -- Expand once, without globbing, folding parents, or interpreting any
  -- backslashes in the environment value. Undefined names must not vanish.
  local undefined = false
  path = path:gsub("%$({?)([%w_]+)(}?)", function(open, name, close)
    if open == "{" and close ~= "}" then return end
    local value = uv.os_getenv(name)
    if value and value ~= "" then return value .. (open == "" and close or "") end
    undefined = true
  end)
  if path == "~" or path:match(windows and "^~[/\\]" or "^~/") then
    path = fn.expand("~") .. path:sub(2)
  end
  return path, undefined
end

---Resolve in the caller's window before creating a buffer or changing focus.
---Stored job paths and Git output are already literal, even if later deleted.
---@param dir? string
---@param literal? boolean
---@return string
function M.resolve(dir, literal)
  if not literal and dir == "git_dir" then
    dir = utils.git_dir()
    literal = true
  end
  if dir == nil then
    dir, literal = utils.cwd(), true
  end
  vim.validate("dir", dir, "string")
  local path = checked(dir)
  if not path and not literal then
    local expanded, undefined = expand(dir)
    if expanded ~= dir then path = checked(expanded) end
    -- Only fall back to Ex syntax after both literal and environment
    -- paths fail. An unset variable in expandcmd() would disappear.
    if not path and not undefined and (dir:find("[%%#]") or dir:find("<[%w_]+>")) then
      -- Preserve backslashes alongside filename modifiers. A single
      -- backslash before an Ex placeholder still quotes that placeholder.
      local escaped = dir:gsub("(\\+)(.?)", function(slashes, next_char)
        if not windows and next_char:match("[%%#<]") then return slashes .. next_char end
        return slashes .. slashes .. next_char
      end)
      local ex = fn.expandcmd(escaped)
      if ex ~= expanded and ex ~= dir then path = checked(ex) end
    end
  end
  if not path then error("ToggleTerm: invalid working directory " .. vim.inspect(dir), 0) end
  return path
end

return M
