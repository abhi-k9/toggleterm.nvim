-- The job owns one buffer for its entire lifetime. A Terminal object can be
-- reused, so every callback checks the captured buffer and channel together.
local api, fn = vim.api, vim.fn
local config = require("toggleterm.config")
local constants = require("toggleterm.constants")
local registry = require("toggleterm.registry")
local utils = require("toggleterm.utils")
local M = {}
local windows = fn.has("win32") == 1
local function cmd_exe(shell)
  return windows and shell:lower():find("cmd.exe", 1, true) or windows and shell:lower() == "cmd"
end
local function powershell(shell)
  return shell:lower():find("pwsh") or shell:lower():find("powershell")
end

local function shell_command()
  local shell = config.shell
  if type(shell) == "function" then shell = shell() end
  return shell
end

function M.newline()
  local shell = shell_command()
  if windows then return powershell(shell) and "\r" or "\r\n" end
  if shell:find("nu", 1, true) then return "\r" end
  return "\n"
end

---Resolve paths before switching windows. Only the git_dir sentinel permits
---a fallback to the editor directory. Never expand a wildcard to a different path.
---@param dir? string
---@return string
function M.resolve_dir(dir)
  if dir == "git_dir" then dir = utils.git_dir() end
  if dir == nil then return fn.getcwd() end
  vim.validate("dir", dir, "string")
  local path = vim.fs.normalize(dir)
  if fn.isdirectory(dir) == 1 then
    path = dir
  elseif dir:match("^[%%#]") then
    path = fn.expand(dir)
  end
  if dir == "" or fn.isdirectory(path) ~= 1 then
    error("ToggleTerm: invalid working directory " .. vim.inspect(dir), 0)
  end
  return vim.fs.normalize(fn.fnamemodify(path, ":p"), { expand_env = false })
end

function M.change_dir(dir)
  local shell = shell_command()
  local cmd = "cd " .. fn.shellescape(dir)
  if powershell(shell) then
    cmd = "Set-Location -LiteralPath '" .. dir:gsub("'", "''") .. "'"
  elseif cmd_exe(shell) then
    cmd = 'cd /d "' .. dir .. '"'
  end
  return { cmd, windows and "cls" or "clear" }
end

---@param term Terminal
function M.start(term)
  local buf = term.bufnr
  local function owns(job) return term.bufnr == buf and term.job_id == job end

  local function on_exit(job, code, event)
    if not owns(job) then return end
    term.exit_code = code
    if term.on_exit then term:on_exit(job, code, event) end
    -- Hooks can immediately restart the same object.
    if not owns(job) then return end
    if term.close_on_exit == true or (term.close_on_exit == "on_success" and code == 0) then
      term:close()
      if owns(job) and api.nvim_buf_is_valid(buf) then
        api.nvim_buf_delete(buf, { force = true })
      end
    end
  end

  -- Coalesce viewport work across both streams. Deliver every output chunk
  -- to the user callback even when a scroll is already queued.
  local pending = false
  local function output(handler)
    if not term.auto_scroll and not handler then return end
    return function(job, data, event)
      if not owns(job) then return end
      if term.auto_scroll and not pending and term:is_open() then
        pending = true
        vim.schedule(function()
          pending = false
          if owns(job) then term:scroll_bottom() end
        end)
      end
      if handler then handler(term, job, data, event) end
    end
  end

  -- Neovim embeds this command in term:// names. The shell comment lets
  -- TermOpen identify the object registered just before jobstart().
  registry.add(term)
  local cmd = term.cmd or shell_command()
  if type(cmd) == "function" then cmd = cmd() end
  local sep = cmd_exe(vim.o.shell) and "::" or "#"
  term.name = cmd .. (sep == "::" and "&" or ";") .. sep .. constants.FILETYPE .. sep .. term.id
  term.exit_code = nil
  term.job_id = nil
  local function launch()
    local id = fn.jobstart(term.name, {
      term = true,
      cwd = term.dir,
      env = term.env,
      clear_env = term.clear_env,
      on_stdout = output(term.on_stdout),
      on_stderr = output(term.on_stderr),
      on_exit = on_exit,
    })
    if id <= 0 then error("ToggleTerm: unable to start " .. cmd, 0) end
    term.job_id = id
  end
  api.nvim_buf_call(buf, launch)
end

function M.assert_running(term)
  if term.exit_code ~= nil then
    error(
      ("ToggleTerm: job %d exited. Use :%dTermRestart to run it again."):format(term.id, term.id),
      0
    )
  end
  if not term.job_id then
    error("ToggleTerm: open or spawn the terminal before sending input", 0)
  end
end

---Join once, including the final line ending, without consuming one Lua
---stack slot per selected line.
---@param term Terminal
---@param cmd string|string[]
function M.write(term, cmd)
  M.assert_running(term)
  if type(cmd) == "table" then
    if #cmd == 0 then return end
    cmd = table.concat(cmd, term.newline_chr)
  end
  fn.chansend(term.job_id, cmd .. term.newline_chr)
end

return M
