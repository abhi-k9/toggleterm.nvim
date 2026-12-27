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
local linux = fn.has("linux") == 1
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

-- A string command runs through &shell for the session marker. Quote the
-- complete executable name, even when metacharacters occur without spaces.
local function shell_path(path)
  if path:match("^[%w_./][%w_./+%-]*$") then return path end
  return fn.shellescape(path)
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
    -- A path such as ./build belongs to the job's cwd. Keep bare names
    -- on PATH and leave the caller's argv unchanged for a later restart.
    local program = cmd[1]
    if
      program
      and program:find(windows and "[/\\]" or "/")
      and not program:match(windows and "^[/\\]" or "^/")
      and not (windows and program:match("^%a:"))
    then
      cmd = vim.list_slice(cmd)
      cmd[1] = vim.fs.joinpath(term.dir, program)
    end
    executable(cmd[1], "command")
    if #cmd == 1 and cmd[1] == vim.o.shell then return shell_path(cmd[1]), vim.o.shell end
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
    -- Keep a marked command for the default shell. Neovim automatically
    -- deletes plain &shell buffers on a clean exit, even for retained jobs.
    return shell_path(shell), shell
  end
  local program = shell:match('^"([^"]+)"') or shell:match("^'([^']+)'") or shell:match("^%s*(%S+)")
  executable(program, "shell")
  return shell, shell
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

-- Linux forkpty children briefly share the editor's SIGHUP handler and
-- libuv signal pipe. Closing a PTY then can make jobwait() enter editor
-- teardown while it still holds a reference to the job.
local function inherited_hangup(path)
  local file = io.open(path, "r")
  if not file then return false end -- Already exited, or no procfs.
  local stat = file:read("*a")
  file:close()
  -- Drop PID and comm, which can contain spaces and parentheses. Fields
  -- 9 and 34 are flags and caught signals (SIGHUP is the low bit).
  local rest = stat and stat:match("^%d+ %(.*%) (.+)")
  if not rest then return false end
  local fields = vim.split(rest, " ", { plain = true })
  local flags, caught = tonumber(fields[9 - 2]), tonumber(fields[34 - 2])
  return tonumber(fields[4 - 2]) == vim.uv.os_getpid()
    and flags ~= nil
    and bit.band(flags, 0x40) ~= 0 -- PF_FORKNOEXEC
    and caught ~= nil
    and bit.band(caught, 1) ~= 0
end

local function pty_stat_path(buf, id)
  if not linux or not api.nvim_buf_is_valid(buf) or vim.bo[buf].channel ~= id then return end
  -- A short command can finish before jobstart() returns. Its channel may
  -- already reject jobpid(), but Neovim recorded the PID on this buffer.
  local pid = vim.b[buf].terminal_job_pid
  if type(pid) ~= "number" or pid <= 0 then return end
  return "/proc/" .. pid .. "/stat"
end

local function await_pty_child(buf, id)
  local path = pty_stat_path(buf, id)
  if not path or not inherited_hangup(path) then return end
  -- Only poll fast events. The child resets SIGHUP before chdir and exec,
  -- so a slow command or a shell that catches SIGHUP cannot delay startup.
  local ready = vim.wait(250, function() return not inherited_hangup(path) end, 1, true)
  if not ready then error("ToggleTerm: PTY child still has the editor's SIGHUP handler", 0) end
end

-- Report failed startup immediately, but never roll it back by hanging up
-- a child that still shares our signal pipe. A retry can reuse the ID or
-- Terminal object before this particular buffer is safe to wipe.
function M.discard_start(buf, id)
  local path = pty_stat_path(buf, id)
  local function discard()
    if not api.nvim_buf_is_valid(buf) then return end
    if path and vim.bo[buf].channel ~= id then return end
    if path and inherited_hangup(path) then
      vim.defer_fn(discard, 10)
      return
    end
    api.nvim_buf_delete(buf, { force = true })
  end
  discard()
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
      local ok, err = pcall(term.close, term)
      if not ok then utils.notify("close on exit failed: " .. tostring(err), "error") end
      if owns(job) and api.nvim_buf_is_valid(buf) then
        api.nvim_buf_delete(buf, { force = true })
      end
    end
  end

  -- Neovim batches refreshes and follows the last row in each view.
  -- Only the legacy "always" policy needs extra work. Coalesce both
  -- streams, but deliver each chunk and never redirect queued work.
  local pending = false
  local function output(handler)
    if term.auto_scroll ~= "always" and not handler then return end
    return function(job, data, event)
      if term._stopping or not owns(job) then return end
      if term.auto_scroll == "always" and not pending and term:is_open() then
        local win = term.window
        pending = true
        vim.schedule(function()
          pending = false
          if
            not term._stopping
            and owns(job)
            and term.window == win
            and registry.shows_buffer(win, buf)
          then
            term:scroll_bottom()
          end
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
    await_pty_child(buf, id)
  end
  api.nvim_buf_call(buf, launch)
end

local function owns_channel(term)
  local buf = term.bufnr
  return term.job_id
    and buf
    and api.nvim_buf_is_valid(buf)
    and vim.bo[buf].channel == term.job_id
    and vim.b[buf].toggle_number == term.id
    and registry.get(term.id, true) == term
end

-- Never infer ownership from a PID, terminal name, filetype or window alone.
-- Both explicit shutdown and VimLeavePre can run with other PTYs still live.
local function stop(term)
  if term.exit_code == nil and owns_channel(term) then
    local id = term.job_id
    term._stopping = true
    local ok, stopped = pcall(fn.jobstop, id)
    if ok and stopped == 1 then return id end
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
  if not owns_channel(term) then
    error("ToggleTerm: open or spawn the terminal before sending input", 0)
  end
end

local function track_input(term)
  local id = term.job_id
  local input = input_jobs[term]
  if not input or input.id ~= id or not input.current_turn then
    local write = { id = id, current_turn = true }
    input_jobs[term] = write
    vim.schedule(function() write.current_turn = false end)
  end
end

-- nvim_put treats array items as lines. Normalize file line endings and
-- reject control keys, including an embedded end-of-paste, even if the
-- user's 'termpastefilter' has been relaxed.
function M.paste_lines(cmd)
  local text = type(cmd) == "table" and table.concat(cmd, "\n") or cmd
  text = text:gsub("\r\n", "\n")
  if text:find("[%z\1-\8\11-\31\127]") or text:find("\194[\128-\159]") then
    error("ToggleTerm: control characters in terminal paste", 0)
  end
  -- Neovim 0.12 filters tabs by default. Silent removal can change code.
  if text:find("\t") and vim.tbl_contains(vim.opt.termpastefilter:get(), "HT") then
    error("ToggleTerm: 'termpastefilter' would remove tabs from the paste", 0)
  end
  return vim.split(text, "\n", { plain = true })
end

-- Let Neovim consult this PTY's current bracketed-paste mode. A shell
-- can turn it off when launching a program and re-enable it at the prompt.
function M.paste(term, lines)
  M.assert_running(term)
  local id, buf = term.job_id, term.bufnr
  track_input(term)
  api.nvim_buf_call(buf, function() api.nvim_put(lines, "c", true, false) end)
  if term.job_id ~= id or term.bufnr ~= buf then
    error("ToggleTerm: terminal changed during paste", 0)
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
  track_input(term)
  if fn.chansend(term.job_id, cmd .. term.newline_chr) == 0 then
    error("ToggleTerm: terminal channel is closed", 0)
  end
end

return M
