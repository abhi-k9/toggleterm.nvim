-- Standalone PTY tests for Windows, macOS and Linux. The same executable
-- plays the child so no shell quoting or extra test dependency is required.
local api, fn, uv = vim.api, vim.fn, vim.uv
if fn.has("win32") == 1 and not vim.g.lifecycle_attached and arg[1] ~= "child" then
  -- Exercise ConPTY in an attached editor as it is used by a real client.
  local editor = fn.jobstart(
    { vim.v.progpath, "--embed", "--headless", "-u", "NONE", "-i", "NONE" },
    { rpc = true }
  )
  vim.rpcrequest(editor, "nvim_ui_attach", 112, 36, { rgb = true })
  local ok, result = pcall(
    vim.rpcrequest,
    editor,
    "nvim_exec_lua",
    [[
    vim.g.lifecycle_attached=true
    return dofile("tests/lifecycle.lua")
  ]],
    {}
  )
  -- If the embedded editor exited early, preserve the failing RPC and
  -- status instead of hiding them behind a second "invalid channel" error.
  pcall(vim.rpcnotify, editor, "nvim_command", "qa!")
  local status = fn.jobwait({ editor }, 5000)[1]
  assert(ok and status == 0, vim.inspect({ result = result, editor_exit = status }))
  print("Windows lifecycle passed", vim.inspect(result))
  return
end
if arg and arg[1] == "child" then
  local marker = arg[2]
  fn.writefile({ tostring(fn.getpid()), uv.cwd() }, marker)
  if arg[3] == "scroll" then
    for i = 1, 180 do
      print("worker row " .. i)
    end
  end
  print("worker ready")
  if not vim.wait(30000, function() return fn.filereadable(marker .. ".stop") == 1 end, 10) then
    os.exit(9)
  end
  print("last worker line")
  os.exit(7)
end
local repo = fn.getcwd()
vim.opt.runtimepath:prepend(repo)
local tt = require("toggleterm")
local terms = require("toggleterm.terminal")
local Terminal = terms.Terminal
local tmp = fn.tempname() .. " project"
fn.mkdir(tmp, "p")
local function wait_for(predicate, reason) assert(vim.wait(10000, predicate, 10), reason) end
-- PowerShell can create a file before releasing its exclusive handle.
-- Test the read itself and retry inside the existing bounded wait.
local function read_marker(path)
  local ok, lines = pcall(fn.readfile, path)
  return ok and lines or {}
end
local function worker(path)
  return {
    vim.v.progpath,
    "--headless",
    "-u",
    "NONE",
    "-i",
    "NONE",
    "-l",
    repo .. "/tests/lifecycle.lua",
    "child",
    path,
  }
end
local function visible_text(term)
  return table.concat(api.nvim_buf_get_lines(term.bufnr, 0, -1, false), "\n")
end
-- Forward checkpoints to the parent editor on Windows. The last line
-- distinguishes a ConPTY crash or timeout from a Lua assertion failure.
local function checkpoint(stage)
  if vim.g.lifecycle_attached then vim.rpcnotify(1, "nvim_exec_lua", "print(...)", { stage }) end
end
local tested = {}
-- Exercise Win32's eager parent folding on an actual drive. Junctions
-- allow the same test on runners without symlink creation privileges.
local function directories()
  local windows = fn.has("win32") == 1
  local function native(path)
    if windows then return (path:gsub("/", "\\")) end
    return path
  end
  local target, sibling = tmp .. "/other/src", tmp .. "/src"
  fn.mkdir(tmp .. "/other/build", "p")
  fn.mkdir(target, "p")
  fn.mkdir(sibling, "p")
  fn.writefile({ "target" }, target .. "/marker.txt")
  fn.writefile({ "sibling" }, sibling .. "/marker.txt")
  assert(uv.fs_symlink(native(tmp .. "/other/build"), native(tmp .. "/alias"), {
    dir = true,
    junction = windows,
  }))
  local function run(path)
    local read = windows and "type" or "cat"
    vim.cmd(
      ('91TermExec cmd="%s marker.txt > actual.txt" dir="%s" open=0'):format(read, native(path))
    )
  end
  local ok, err = pcall(run, tmp .. "/missing/../src")
  assert(not ok and tostring(err):find("invalid working directory") and not terms.get(91))
  run(tmp .. "/alias/../src")
  local term = assert(terms.get(91))
  wait_for(
    function() return read_marker(target .. "/actual.txt")[1] == "target" end,
    "wrong parent"
  )
  assert(fn.filereadable(sibling .. "/actual.txt") == 0)
  local literal = tmp .. "/λ [1] % #"
  fn.mkdir(literal)
  fn.writefile({ "literal" }, literal .. "/marker.txt")
  term:change_dir(native(literal))
  term:write((windows and "type" or "cat") .. " marker.txt > moved.txt")
  wait_for(function() return read_marker(literal .. "/moved.txt")[1] == "literal" end, "wrong cd")
  term:shutdown()

  vim.cmd.split()
  vim.cmd.lcd(fn.fnameescape(sibling))
  local editor = api.nvim_get_current_win()
  vim.cmd.split()
  local other = api.nvim_get_current_win()
  vim.cmd.lcd(fn.fnameescape(target))
  api.nvim_set_current_win(editor)
  assert(fn.delete(target .. "/actual.txt") == 0)
  api.nvim_win_call(other, function()
    -- Drive-relative paths on the current drive follow the invoking
    -- window as well, even while the process cwd is the editor window's.
    local drive = windows and assert(target:match("^%a:")) or ""
    run(drive .. ".")
  end)
  wait_for(
    function() return read_marker(target .. "/actual.txt")[1] == "target" end,
    "wrong window"
  )
  assert(fn.filereadable(sibling .. "/actual.txt") == 0)
  assert(terms.get(91)):shutdown()
  api.nvim_win_close(other, true)
  api.nvim_win_close(editor, true)
end

-- Run against the actual shell on each OS, after its marker proves it
-- is ready. Keep an unsaved file in the original window throughout.
local function surviving_view(term)
  local tracked, job, buf = term.window, term.job_id, term.bufnr
  vim.cmd.split()
  local survivor = api.nvim_get_current_win()
  local draft = api.nvim_create_buf(true, false)
  api.nvim_win_set_buf(tracked, draft)
  api.nvim_buf_set_lines(draft, 0, -1, false, { "unsaved draft" })
  local total = #api.nvim_list_wins()
  assert(term:is_open() and term:is_focused())
  vim.cmd(term.id .. "TermFocus")
  assert(api.nvim_get_current_win() == survivor and #api.nvim_list_wins() == total)
  assert(vim.deep_equal(fn.win_findbuf(buf), { survivor }))
  vim.cmd(term.id .. "TermHide")
  assert(#fn.win_findbuf(buf) == 0)
  vim.cmd(term.id .. "TermFocus")
  assert(term:is_focused() and term.job_id == job and term.bufnr == buf)
  assert(fn.jobwait({ job }, 0)[1] == -1)
  assert(api.nvim_win_get_buf(tracked) == draft and vim.bo[draft].modified)
  assert(api.nvim_buf_get_lines(draft, 0, 1, false)[1] == "unsaved draft")
  api.nvim_win_close(tracked, true)
  api.nvim_buf_delete(draft, { force = true })
end

-- A split change queues a PTY resize. If the shell exits before the next
-- terminal refresh, Neovim 0.13 can apply it to an already closed ConPTY.
-- Wait for a new rendered frame. Only the shell can expand the marker, so
-- input echo, a file write or an earlier prompt cannot satisfy this check.
local function confirm_restored_view(term, bin, marker)
  local variable = "$TT_VIEW_ACK"
  if bin == "cmd.exe" then
    variable = "%TT_VIEW_ACK%"
  elseif bin == "powershell.exe" or bin == "pwsh" then
    variable = "$env:TT_VIEW_ACK"
  elseif bin == "nu" then
    variable = "$env.TT_VIEW_ACK"
  end
  -- A command can publish its file before the shell restores interactive
  -- input and enables bracketed paste. Wait for a prompt after the resize.
  -- Split the literal so that input echo cannot satisfy the wait.
  local prompt
  if bin == "fish" then
    prompt = "function fish_prompt; echo -n 'paste-'ready; end"
  elseif bin == "nu" then
    prompt = "$env.PROMPT_COMMAND = {|| 'paste-' + 'ready' }"
  elseif vim.tbl_contains({ "bash", "zsh", "sh" }, vim.fs.basename(bin)) then
    prompt = "PS1='paste-'ready"
  end
  if prompt then
    term:write(prompt)
    wait_for(function() return visible_text(term):find("paste-ready", 1, true) ~= nil end, "prompt")
  end
  tt.exec({ "echo restored", "echo " .. variable }, { id = term.id, bracketed_paste = true })
  wait_for(
    function() return visible_text(term):gsub("\n", ""):find(marker, 1, true) ~= nil end,
    "no output in the restored view from " .. bin
  )
end

local function test()
  local editor = api.nvim_get_current_win()
  local buffers = #api.nvim_list_bufs()
  local shells = fn.has("win32") == 1
      and { "cmd.exe", "powershell.exe -NoLogo -NoProfile", "pwsh -NoLogo -NoProfile" }
    or { "/bin/sh", "/bin/bash", "/bin/zsh", "fish", "nu" }
  for _, shell in ipairs(shells) do
    local bin = shell:match("^%S+")
    if fn.executable(bin) == 1 then
      checkpoint("opening " .. bin)
      tt.setup({ shell = shell, start_in_insert = false })
      local marker = "restored-" .. fn.getpid() .. "-" .. (#tested + 1)
      local term = Terminal:new({
        close_on_exit = false,
        dir = tmp,
        env = { TT_VIEW_ACK = marker },
      }):toggle()
      local token = "terminal" .. term.job_id
      -- Wait for actual subprocess output, not the echoed input line.
      local output = tmp .. "/" .. token
      local cmd = bin:find("powershell") or bin:find("pwsh")
      -- Wait for the ConPTY shell to initialize its input mode before
      -- sending. Use a relative file so the shell must honor the PTY cwd.
      if fn.has("win32") == 1 then
        if
          not vim.wait(
            12000,
            function() return visible_text(term):find(">", 1, true) ~= nil end,
            20
          )
        then
          error(
            "no prompt from "
              .. shell
              .. " status="
              .. tostring(term.exit_code)
              .. " "
              .. visible_text(term)
              .. vim.inspect({
                buf = term.bufnr,
                cwd = term.dir,
                job = fn.jobwait({ term.job_id }, 0),
                shell = vim.o.shell,
                opts = api.nvim_get_chan_info(term.job_id),
                msgs = vim.fn.execute("messages"),
              })
          )
        end
      end
      local write = cmd and ("Set-Content " .. token .. " " .. token .. " -Encoding ascii")
        or bin == "nu" and ('"' .. token .. '" | save ' .. token)
        or ("echo " .. token .. " > " .. token)
      term:write(write)
      if
        not vim.wait(
          10000,
          function() return vim.trim(read_marker(output)[1] or "") == token end,
          10
        )
      then
        error(
          "no output from "
            .. shell
            .. " "
            .. visible_text(term)
            .. " "
            .. vim.inspect(fn.readdir(tmp))
        )
      end
      if
        fn.has("unix") == 1
        and vim.tbl_contains({ "/bin/sh", "/bin/bash", "/bin/zsh" }, bin)
        and vim.tbl_contains({ "sh", "bash", "zsh", "dash" }, vim.fs.basename(vim.o.shell))
      then
        term:write("echo $$ > " .. token .. ".pid")
        local pid = fn.jobpid(term.job_id)
        wait_for(
          function() return tonumber(read_marker(output .. ".pid")[1]) == pid end,
          "PTY did not own the interactive " .. shell .. " process"
        )
        assert(term.name == shell and terms.identify(api.nvim_buf_get_name(term.bufnr)) == term.id)
      end
      checkpoint("restoring " .. bin)
      surviving_view(term)
      confirm_restored_view(term, bin, marker)
      checkpoint("exiting " .. bin)
      term:write("exit")
      wait_for(function() return term.exit_code ~= nil end, "no exit from " .. shell)
      assert(terms.get(term.id) == term and term:is_open(), shell)
      term:shutdown()
      tested[#tested + 1] = shell
      print("shell passed", shell)
    else
      assert(fn.has("win32") == 0, "missing Windows shell: " .. shell)
      print("shell unavailable", shell)
    end
  end
  -- The UI-attached host opens a numbered background shell, then rapidly
  -- shows and hides it while a separate runner owns another PTY. Exercise
  -- explicit shutdown while both processes are still alive on ConPTY too.
  tt.setup({
    start_in_insert = true,
    direction = "float",
    shell = fn.has("win32") == 1 and "cmd.exe" or "/bin/sh",
  })
  checkpoint("checking directory traversal")
  directories()
  checkpoint("starting background shell")
  local old_cwd = fn.getcwd()
  vim.cmd.lcd(fn.fnameescape(tmp))
  vim.cmd(
    [[37TermExec cmd="echo cold-start > cold.txt" open=0 name="background shell" direction=horizontal]]
  )
  local shell = assert(terms.get(37))
  local channel = shell.job_id
  assert(not shell:is_open())
  wait_for(
    function() return vim.trim(read_marker("cold.txt")[1] or "") == "cold-start" end,
    "the background command did not run"
  )
  local other = api.nvim_create_buf(false, true)
  local outside = api.nvim_buf_call(
    other,
    function() return fn.jobstart(worker(tmp .. "/outside"), { term = true }) end
  )
  assert(outside > 0 and not vim.b[other].toggle_number)
  for _ = 1, 25 do
    vim.cmd("37TermFocus")
    assert(shell:is_focused() and not vim.bo[shell.bufnr].buflisted)
    vim.cmd("37TermHide")
    assert(shell.job_id == channel and api.nvim_get_current_win() == editor)
  end
  assert(fn.jobwait({ channel }, 0)[1] == -1)
  checkpoint("closing interactive shell")
  shell:shutdown()
  assert(fn.jobwait({ channel }, 5000)[1] ~= -1)
  assert(not terms.get(37) and not api.nvim_buf_is_valid(shell.bufnr))
  assert(fn.jobwait({ outside }, 0)[1] == -1)
  checkpoint("closing independent PTY")
  fn.jobstop(outside)
  assert(fn.jobwait({ outside }, 5000)[1] ~= -1)
  if api.nvim_buf_is_valid(other) then api.nvim_buf_delete(other, { force = true }) end
  vim.cmd.lcd(fn.fnameescape(old_cwd))
  tt.setup({ start_in_insert = false })
  local sentinel = Terminal:new({ hidden = true, cmd = worker(tmp .. "/helper") })
  sentinel:spawn()
  wait_for(function() return fn.filereadable(tmp .. "/helper") == 1 end, "helper failed")
  -- Do not wait for a prompt or yield after writing. A PTY wipe with
  -- pending input can stall Neovim 0.13 even when the buffer was never shown.
  checkpoint("closing PTYs with pending input")
  for cycle = 1, 4 do
    local pending = Terminal:new({ cmd = worker(tmp .. "/pending" .. cycle) })
    pending:spawn()
    local channel, buf = pending.job_id, pending.bufnr
    pending:write("echo pending")
    pending:shutdown()
    assert(fn.jobwait({ channel }, 5000)[1] ~= -1, "pending write stalled shutdown")
    assert(not api.nvim_buf_is_valid(buf) and not terms.get(pending.id, true))
    assert(fn.jobwait({ sentinel.job_id }, 0)[1] == -1, "helper stopped with another PTY")
  end
  -- An external delete bypasses Terminal:shutdown(). Let the worker start
  -- before writing, then wipe immediately or in the next scheduled callback.
  -- Check both visibility states and the PID independently of the job table.
  checkpoint("external wipes with pending input")
  for i, action in ipairs({ "api", "bdelete", "bunload", "bwipeout" }) do
    local ready = tmp .. "/external" .. i
    local t = Terminal:new({ cmd = worker(ready), close_on_exit = false })
    if i % 2 == 0 then
      t:open()
    else
      t:spawn()
    end
    local buf, channel = t.bufnr, t.job_id
    wait_for(function() return fn.filereadable(ready) == 1 end, "external worker startup")
    local pid = fn.jobpid(channel)
    local function wipe()
      if action == "api" then
        api.nvim_buf_delete(buf, { force = true })
      else
        vim.cmd(action .. "! " .. buf)
      end
    end
    local paste = action == "bunload" and fn.has("win32") == 0
    t:write(paste and string.rep("x", 65536) or "pending")
    if action == "bwipeout" then
      vim.schedule(wipe)
    else
      wipe()
    end
    wait_for(function() return not uv.kill(pid, 0) end, action .. " left a child running")
    assert(fn.jobwait({ channel }, 0)[1] ~= -1)
    assert(not api.nvim_buf_is_valid(buf) and not terms.get(t.id, true))
    assert(fn.jobwait({ sentinel.job_id }, 0)[1] == -1, "unrelated helper stopped")
  end
  checkpoint("restarting helper jobs")
  local marker = tmp .. "/child"
  local stream = {}
  local command = worker(marker)
  table.insert(command, "scroll")
  local term = Terminal:new({
    cmd = command,
    dir = tmp,
    close_on_exit = "on_success",
    on_stdout = function(_, _, chunk) vim.list_extend(stream, chunk) end,
  })
  local channels = {}
  for cycle = 1, 4 do
    if cycle == 1 then
      term:open()
    else
      term:restart()
    end
    local job, buf = term.job_id, term.bufnr
    assert(not channels[job])
    channels[job] = true
    local lines
    wait_for(function()
      lines = read_marker(marker)
      return #lines >= 2
    end, "worker startup")
    assert(fn.jobpid(job) == tonumber(lines[1]))
    assert(uv.fs_realpath(tmp) == uv.fs_realpath(lines[2]))
    for _ = 1, 15 do
      term:close()
      assert(api.nvim_get_current_win() == editor)
      term:open()
      assert(term.job_id == job and term.bufnr == buf and term:is_focused())
    end
    wait_for(function() return visible_text(term):find("worker ready") ~= nil end, "worker screen")
    assert(api.nvim_buf_line_count(buf) > 30)
    api.nvim_win_set_cursor(term.window, { 20, 0 })
    fn.writefile({ "stop" }, marker .. ".stop")
    wait_for(
      function()
        return term.exit_code == 7 and visible_text(term):find("last worker line", 1, true) ~= nil
      end,
      "missing retained output"
    )
    assert(api.nvim_win_get_cursor(term.window)[1] == 20, "exit output moved the reader")
    assert(table.concat(stream):find("last worker line", 1, true))
    assert(fn.jobwait({ job }, 0)[1] ~= -1)
    assert(fn.jobwait({ sentinel.job_id }, 0)[1] == -1)
    fn.delete(marker)
    fn.delete(marker .. ".stop")
    stream = {}
  end
  term:shutdown()
  local helper = sentinel.job_id
  sentinel:shutdown()
  wait_for(function() return fn.jobwait({ helper }, 0)[1] ~= -1 end, "helper survived shutdown")
  assert(#terms.get_all(true) == 0 and #api.nvim_list_bufs() == buffers)
  -- Ask a disposable editor to quit with a live child. Observe only the PID
  -- reported by our fixture. Never signal a process by a guessed PID.
  local nested = fn.jobstart(
    { vim.v.progpath, "--embed", "--headless", "-u", "NONE", "-i", "NONE" },
    { rpc = true }
  )
  local pid = vim.rpcrequest(
    nested,
    "nvim_exec_lua",
    [[
    local root,argv=...
    vim.opt.runtimepath:prepend(root)
    require("toggleterm").setup()
    local t=require("toggleterm.terminal").Terminal:new({cmd=argv})
    t:spawn()
    return vim.fn.jobpid(t.job_id)
  ]],
    { repo, worker(marker) }
  )
  wait_for(function() return fn.filereadable(marker) == 1 end, "nested child startup")
  vim.rpcnotify(nested, "nvim_command", "qa!")
  assert(fn.jobwait({ nested }, 10000)[1] == 0, "nested editor exit")
  wait_for(function() return not uv.kill(pid, 0) end, "child survived editor exit")
end
local ok, err = xpcall(test, debug.traceback)
for _, term in ipairs(terms.get_all(true)) do
  term:shutdown()
end
fn.delete(tmp, "rf")
assert(ok, err)
print("terminal lifecycle passed")
return tested
