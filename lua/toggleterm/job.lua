-- The job owns one buffer for its entire lifetime. A Terminal object can be
-- reused, so every callback checks the captured buffer and channel together.
local api, fn = vim.api, vim.fn
local config = require("toggleterm.config")
local constants = require("toggleterm.constants")
local registry = require("toggleterm.registry")
local utils = require("toggleterm.utils")
local M = {}
-- A scheduled callback can run before libuv has drained a large write.
-- Track which job received input separately from the much narrower window
-- in which it is safe to request an explicit stop on ConPTY.
---@type table<Terminal, {id: number, current_turn: boolean}>
local input_jobs = setmetatable({}, { __mode = "k" })
local windows = fn.has("win32") == 1
local posix_shell =
  { sh = true, bash = true, dash = true, zsh = true, ksh = true, mksh = true, ash = true }
local function cmd_exe(shell)
  return windows and shell:lower():find("cmd.exe", 1, true) or windows and shell:lower() == "cmd"
end
local function powershell(shell)
  return shell:lower():find("pwsh") or shell:lower():find("powershell")
end

-- Resolve the shell once per process. A configuration function can depend
-- on the current project, so re-evaluating it for writes can change dialects.
local function shell_command()
  local shell = config.shell
  if type(shell) == "function" then shell = shell() end
  return shell
end

function M.newline(shell)
  if windows then return powershell(shell) and "\r" or "\r\n" end
  if vim.fs.basename(shell):match("^nu%s") or vim.fs.basename(shell) == "nu" then return "\r" end
  return "\n"
end

local function executable(path, kind)
  if not path or path == "" or fn.executable(path) ~= 1 then
    error(
      ("ToggleTerm: %s %s is not executable. Check PATH and your terminal configuration."):format(
        kind,
        vim.inspect(path)
      ),
      0
    )
  end
end

-- Shell commands remain strings so redirects, quoting and builtins work.
-- An argv list launches an executable directly, without a shell or marker.
function M.prepare(term)
  local cmd = term.cmd
  if type(cmd) == "function" then cmd = cmd() end
  if type(cmd) == "table" then
    if not vim.islist(cmd) then error("ToggleTerm: cmd must be a string or argv list", 0) end
    for _, arg in ipairs(cmd) do
      vim.validate("argument", arg, "string")
    end
    executable(cmd[1], "command")
    if #cmd == 1 and cmd[1] == vim.o.shell then
      return cmd[1]:find("%s") and fn.shellescape(cmd[1]) or cmd[1], vim.o.shell
    end
    return cmd, vim.o.shell
  end
  if cmd ~= nil then
    if type(cmd) ~= "string" or not cmd:find("%S") then
      error("ToggleTerm: expected a nonempty command", 0)
    end
    return cmd, vim.o.shell
  end
  local shell = shell_command()
  vim.validate("shell", shell, "string")
  -- On ConPTY a nested cmd.exe /c invocation can consume the command
  -- marker and return immediately. Launch known interactive shells directly.
  -- Keep complex command strings under the configured outer shell.
  if windows then
    if fn.executable(shell) == 1 then
      if cmd_exe(shell) then return { shell, "/K" }, shell end
      if powershell(shell) then return { shell, "-NoExit" }, shell end
    elseif not shell:find("[\"'&|<>]") then
      local args = vim.split(vim.trim(shell), "%s+")
      if powershell(args[1]) or cmd_exe(args[1]) then
        executable(args[1], "shell")
        return args, shell
      end
    end
  end
  if fn.executable(shell) == 1 then
    -- An executable path can itself contain whitespace or shell metacharacters.
    -- Keep a marked command for the default shell. Neovim automatically
    -- deletes plain &shell buffers on a clean exit, even for retained jobs.
    return shell:find("%s") and fn.shellescape(shell) or shell, shell
  end
  local program = shell:match('^"([^"]+)"') or shell:match("^'([^']+)'") or shell:match("^%s*(%S+)")
  executable(program, "shell")
  return shell, shell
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

function M.change_dir(dir, shell)
  local cmd = "cd " .. fn.shellescape(dir)
  if powershell(shell) then
    cmd = "Set-Location -LiteralPath '" .. dir:gsub("'", "''") .. "'"
  elseif cmd_exe(shell) then
    cmd = 'cd /d "' .. dir .. '"'
  end
  return { cmd, windows and "cls" or "clear" }
end

---@param term Terminal
function M.start(term, command, shell)
  local buf = term.bufnr
  local function owns(job)
    return term.bufnr == buf and term.job_id == job and registry.get(term.id, true) == term
  end

  local function on_exit(job, code, event)
    if term._stopping or not owns(job) then return end
    term.exit_code = code
    if term.on_exit then
      local ok, err = pcall(term.on_exit, term, job, code, event)
      if not ok then utils.notify("on_exit failed: " .. tostring(err), "error") end
    end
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
      if term._stopping or not owns(job) then return end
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

  -- Set metadata before TermOpen fires. A foreign terminal with a similar
  -- command line must never gain ownership of a managed job.
  registry.add(term)
  vim.b[buf].toggle_number = term.id
  term._shell = shell
  term.newline_chr = term._newline or M.newline(shell)
  term.name = type(command) == "table" and command[1] or command
  if type(command) == "string" then
    -- A marked string runs under &shell -c. Replace that wrapper for a
    -- plain interactive executable so Neovim can reap the shell itself.
    -- Keep the marker for sessions and retained output. Leave user commands,
    -- shell flags and non-POSIX command interpreters untouched.
    if
      not windows
      and term.cmd == nil
      and posix_shell[vim.fs.basename(vim.o.shell)]
      and command:match("^[%w_./][%w_./+%-]*$")
    then
      command = "exec " .. command
    end
    local sep = cmd_exe(vim.o.shell) and "::" or "#"
    command = command .. (sep == "::" and "&" or ";") .. sep .. constants.FILETYPE .. sep .. term.id
  end
  term.exit_code = nil
  term.job_id = nil
  local function launch()
    local id = fn.jobstart(command, {
      term = true,
      cwd = term.dir,
      env = term.env,
      clear_env = term.clear_env,
      on_stdout = output(term.on_stdout),
      on_stderr = output(term.on_stderr),
      on_exit = on_exit,
    })
    if id <= 0 then
      error(
        "ToggleTerm: unable to start " .. term.name .. ". Check PATH and the working directory.",
        0
      )
    end
    term.job_id = id
  end
  api.nvim_buf_call(buf, launch)
end

-- Never infer ownership from a PID, terminal name, filetype or window alone.
-- Both explicit shutdown and VimLeavePre can run with other PTYs still live.
local function stop(term)
  local id, buf = term.job_id, term.bufnr
  if
    term.exit_code == nil
    and id
    and buf
    and api.nvim_buf_is_valid(buf)
    and vim.bo[buf].channel == id
    and vim.b[buf].toggle_number == term.id
    and registry.get(term.id, true) == term
  then
    term._stopping = true
    if pcall(fn.jobstop, id) then return id end
    term._stopping = nil
  end
end

-- Neovim 0.13 can spin when a PTY is wiped in the same event-loop turn
-- as chansend(). Stop first and poll the channel before removing its buffer.
-- Only jobs that received programmatic input need this extra round trip.
function M.before_wipe(term)
  -- ConPTY can crash the editor if a running shell receives a redundant
  -- stop request after Neovim already processed its input.
  local input = input_jobs[term]
  if not input or input.id ~= term.job_id or not input.current_turn then return end
  local id = stop(term)
  if not id then return end
  input_jobs[term] = nil
  fn.jobwait({ id }, 0)
  if term.job_id == id then term._stopping = nil end
end

-- :bwipeout and nvim_buf_delete bypass before_wipe. By BufWipeout Neovim
-- has already closed the PTY. Its channel cleanup can requeue itself until
-- libuv completes the write. Only process fast events here. A jobwait()
-- could dispatch the same cleanup queue recursively.
function M.on_wipe(term)
  local input = input_jobs[term]
  if not input or input.id ~= term.job_id then return end
  input_jobs[term] = nil
  if term.exit_code ~= nil then return end
  vim.wait(0, nil, 1, true)
  -- A large Unix paste may need several polls. The channel can already
  -- be gone, so observe the buffer's PID with signal zero only. Never stop
  -- or signal another shell by PID. Keep the wait bounded for slow exits.
  if windows then return end
  local pid = vim.b[term.bufnr].terminal_job_pid
  if type(pid) == "number" and pid > 0 then
    vim.wait(250, function() return not vim.uv.kill(pid, 0) end, 1, true)
  end
end

-- Give the editor one bounded opportunity to reap our PTYs before it exits.
function M.stop_owned()
  local jobs = {}
  for _, term in ipairs(registry.get_all(true)) do
    local id = stop(term)
    if id then jobs[#jobs + 1] = id end
  end
  if #jobs > 0 then fn.jobwait(jobs, 250) end
end

function M.assert_running(term)
  if term.exit_code ~= nil then
    error(
      ("ToggleTerm: job %d exited. Use :%dTermRestart to run it again."):format(term.id, term.id),
      0
    )
  end
  if
    not term.job_id
    or registry.get(term.id, true) ~= term
    or not api.nvim_buf_is_valid(term.bufnr)
  then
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
  local id = term.job_id
  local input = input_jobs[term]
  if not input or input.id ~= id or not input.current_turn then
    local write = { id = id, current_turn = true }
    input_jobs[term] = write
    vim.schedule(function() write.current_turn = false end)
  end
  fn.chansend(term.job_id, cmd .. term.newline_chr)
end

return M
