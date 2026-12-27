-- Run from the repository root with nvim --headless -u NONE -i NONE -l tests/lifecycle_audit.lua
-- Each measurement uses a new UI-attached editor. No packages or user config.
local api, fn, uv = vim.api, vim.fn, vim.uv
if not vim.g.toggleterm_audit_child then
  local editor = fn.jobstart(
    { vim.v.progpath, "--headless", "--embed", "-u", "NONE", "-i", "NONE" },
    { rpc = true }
  )
  assert(editor > 0)
  vim.rpcrequest(editor, "nvim_ui_attach", 120, 42, { rgb = true })
  local ok, report = pcall(
    vim.rpcrequest,
    editor,
    "nvim_exec_lua",
    [[
    vim.g.toggleterm_audit_child=true
    return dofile("tests/lifecycle_audit.lua")
  ]],
    {}
  )
  local pids
  if ok then
    -- A long RPC call can keep Lua references alive until it returns.
    -- Sample again from a fresh request after Neovim resumes its main loop.
    -- vim.fn.jobstart can retain callback closures in Vimscript until an
    -- input safe point. Lua collection alone cannot release those references.
    vim.wait(3000, function()
      vim.rpcrequest(editor, "nvim_command", "call garbagecollect()")
      vim.rpcrequest(editor, "nvim_input", "<Esc>l")
      report.idle = vim.rpcrequest(editor, "nvim_exec_lua", "return _G.audit_sample()", {})
      return report.idle.reachable == 0
    end, 25)
    pids = vim.rpcrequest(editor, "nvim_exec_lua", "return _G.audit_quit_jobs()", {})
  end
  pcall(vim.rpcnotify, editor, "nvim_command", "qa!")
  local status = fn.jobwait({ editor }, 10000)[1]
  assert(ok and status == 0, vim.inspect({ result = report, status = status }))
  for _, pid in ipairs(pids) do
    assert(vim.wait(5000, function() return not uv.kill(pid, 0) end, 10), "live PTY after qa!")
  end
  report.shutdown_jobs = #pids
  print("AUDIT " .. vim.json.encode(report))
  return
end

local windows = fn.has("win32") == 1
local root = fn.getcwd()
vim.opt.rtp:prepend(root)
vim.o.shell = windows and "cmd.exe" or "/bin/sh"
local tt = require("toggleterm")
local terms = require("toggleterm.terminal")
local Terminal = terms.Terminal
local tmp = fn.tempname() .. " project [x]"
assert(fn.mkdir(tmp, "p") == 1)
local weak = setmetatable({}, { __mode = "v" })
local report = {
  descendants = { gone = 0, zombie = 0, same = 0 },
  nvim = tostring(vim.version()),
  os = uv.os_uname().sysname,
  cycles = 0,
  short = 0,
  persistent = 0,
  by_layout = {},
  checkpoints = {},
  retained = 0,
  automatic = 0,
  external = 0,
  rapid = 0,
}
local layouts = { "horizontal", "vertical", "float", "tab" }
local editor = api.nvim_get_current_win()
local original = api.nvim_get_current_buf()
local token = "audit" .. fn.getpid()
local context = "setup"
local function wait_for(reason, predicate)
  assert(vim.wait(8000, predicate, 5), context .. " - " .. reason)
end
local function check(ok, reason)
  if not ok then error(context .. " - " .. reason, 2) end
end
local function checkpoint(text) vim.rpcnotify(1, "nvim_exec_lua", "print(...)", { text }) end
local function path(name) return tmp .. "/" .. name end
local function read(name)
  -- Windows can expose the directory entry before the writer unlocks it.
  local ok, lines = pcall(fn.readfile, path(name))
  if ok and lines[1] then return vim.trim(lines[1]) end
end
local function canon(dir)
  local full = vim.fs.normalize(uv.fs_realpath(dir) or dir, { expand_env = false })
  return windows and full:lower() or full
end
local function live(id) return fn.jobwait({ id }, 0)[1] == -1 end
local function settle()
  local ready = false
  vim.schedule(function()
    vim.schedule(function() ready = true end)
  end)
  wait_for("event queue did not drain", function() return ready end)
  collectgarbage("collect")
  collectgarbage("collect")
end

-- Count jobs from Neovim's channel table independently of the registry.
-- Vimscript timers and Lua-owned libuv timers have separate APIs.
local function sample()
  settle()
  local memory = collectgarbage("count")
  local jobs, term_bufs, uv_timers, plugin = 0, 0, 0, 0
  for _, ch in ipairs(api.nvim_list_chans()) do
    if ch.stream == "job" and live(ch.id) then jobs = jobs + 1 end
  end
  for _, buf in ipairs(api.nvim_list_bufs()) do
    if vim.bo[buf].buftype == "terminal" then term_bufs = term_bufs + 1 end
  end
  uv.walk(function(handle)
    if handle:get_type() == "timer" and not handle:is_closing() then uv_timers = uv_timers + 1 end
  end)
  local all = api.nvim_get_autocmds({})
  for _, a in ipairs(all) do
    if a.group_name == "ToggleTermCommands" or a.group_name == "ToggleTermBuffer" then
      plugin = plugin + 1
    end
  end
  return {
    reachable = vim.tbl_count(weak),
    jobs = jobs,
    buffers = #api.nvim_list_bufs(),
    term_buffers = term_bufs,
    windows = #api.nvim_list_wins(),
    tabs = #api.nvim_list_tabpages(),
    vim_timers = #fn.timer_info(),
    uv_timers = uv_timers,
    autocmds = #all,
    plugin_autocmds = plugin,
    lua_kib = math.floor(memory * 10 + 0.5) / 10,
    registry = #terms.get_all(true),
  }
end

_G.audit_sample = sample

-- Only Linux exposes the inner shell state here. Signal zero alone also
-- succeeds for a zombie. Never send a terminating signal to a saved PID.
local function observe(pid, shell)
  if report.os ~= "Linux" then return end
  local result
  if shell == pid then
    result = "same"
  else
    wait_for("live interactive descendant", function()
      local ok, lines = pcall(fn.readfile, "/proc/" .. shell .. "/stat")
      if not ok or not lines[1] then
        if not uv.kill(shell, 0) then result = "gone" end
      elseif lines[1]:match("^%d+ %b() Z") then
        result = "zombie"
      end
      return result ~= nil
    end)
  end
  report.descendants[result] = report.descendants[result] + 1
end

-- A marker written by the child, not terminal echo, signals readiness.
-- Block the short-lived process on stdin until the requested visibility is set.
local function command(code)
  if windows then return { "cmd.exe", "/d", "/q", "/c", "audit.cmd", tostring(code) } end
  return {
    "/bin/sh",
    "-c",
    [[pwd > cwd
echo "$TT_AUDIT" > ready
read -r gate || exit 91
echo "done-$1"
exit "$1"]],
    "audit",
    tostring(code),
  }
end
local function ready()
  wait_for("missing environment marker", function() return read("ready") == token end)
  wait_for("incorrect shell cwd", function()
    local dir = read("cwd")
    return dir and canon(dir) == canon(tmp)
  end)
end
local function text(t) return table.concat(api.nvim_buf_get_lines(t.bufnr, 0, -1, false), "\n") end
local function visible(t, expected)
  check(t:is_open() == expected, "unexpected open state")
  check((#fn.win_findbuf(t.bufnr) > 0) == expected, "window and buffer disagree")
  check(api.nvim_get_current_win() == (expected and t.window or editor), "focus changed")
end
local function verify(t, buf, job, pid)
  check(terms.get(t.id, true) == t and t.bufnr == buf and t.job_id == job, "lost terminal identity")
  check(vim.bo[buf].channel == job and fn.jobpid(job) == pid, "channel replaced")
  check(vim.b[buf].toggle_number == t.id, "buffer ID changed")
  check(vim.bo[buf].buflisted == false, "listed terminal")
end
local function measure_cycle(layout, hidden, code, policy, action)
  local persistent = action ~= "finish"
  context = table.concat(
    { layout, hidden and "hidden" or "visible", code, tostring(policy), action, report.cycles + 1 },
    " "
  )
  fn.delete(path("cwd"))
  fn.delete(path("ready"))
  local output, exits = {}, 0
  local opts = {
    id = 37,
    dir = tmp,
    env = { TT_AUDIT = token },
    direction = layout,
    close_on_exit = policy,
    on_stdout = function(_, _, data) vim.list_extend(output, data) end,
    on_exit = function() exits = exits + 1 end,
  }
  if not persistent then opts.cmd = command(code) end
  local t = Terminal:new(opts)
  weak[report.cycles + 1] = t
  t:open()
  local buf, job = t.bufnr, t.job_id
  local pid = fn.jobpid(job)
  visible(t, true)
  local shell
  if persistent then
    if windows then
      wait_for("cmd.exe not ready", function() return text(t):find(">", 1, true) ~= nil end)
      t:write("cd > cwd & echo %TT_AUDIT% > ready")
    else
      t:write('pwd > cwd; echo "$TT_AUDIT" > ready')
    end
  end
  ready()
  verify(t, buf, job, pid)
  check(t.close_on_exit == policy, "exit policy changed")
  if persistent then
    -- Reuse the same job without yielding between commands. A local mapping
    -- belongs to the terminal buffer and must survive every window change.
    vim.keymap.set("t", "<F8>", "audit-map", { buf = buf })
    for _ = 1, 5 do
      vim.cmd("37ToggleTerm")
      visible(t, false)
      vim.cmd("37ToggleTerm")
      visible(t, true)
      verify(t, buf, job, pid)
      report.rapid = report.rapid + 1
    end
    check(fn.maparg("<F8>", "t") == "audit-map", "buffer-local mapping lost")
    if t:is_split() then
      local vertical = layout == "vertical"
      local size = vertical and 34 or 10
      t:resize(size)
      check(
        (vertical and api.nvim_win_get_width(t.window) or api.nvim_win_get_height(t.window)) == size,
        "split resize failed"
      )
    elseif t:is_float() then
      api.nvim_exec_autocmds("VimResized", {})
      api.nvim_exec_autocmds("VimResized", {})
    else
      vim.cmd("tabclose")
      visible(t, false)
      t:open()
      verify(t, buf, job, pid)
    end
    -- The shell variable and directory must still be the child's originals.
    fn.delete(path("cwd"))
    fn.delete(path("ready"))
    t:write(
      windows and "cd > cwd & echo %TT_AUDIT% > ready & echo check%TT_AUDIT%"
        or 'pwd > cwd; echo $$ > shell; echo "$TT_AUDIT" > ready; echo check"$TT_AUDIT"'
    )
    ready()
  end
  if persistent then
    -- Observe actual PTY output before an external wipe. Files can appear
    -- before Neovim processes the bytes queued on the terminal channel.
    wait_for(
      "missing PTY acknowledgement",
      function() return text(t):gsub("\n", ""):find("check" .. token, 1, true) ~= nil end
    )
    if report.os == "Linux" then shell = assert(tonumber(read("shell"))) end
  end
  if hidden then t:close() end
  visible(t, not hidden)
  if action == "wipe" then
    api.nvim_buf_delete(buf, { force = true })
    report.external = report.external + 1
  elseif action == "shutdown" then
    t:shutdown()
  else
    t:write("continue")
    wait_for("missing process exit", function() return t.exit_code ~= nil end)
    check(t.exit_code == code and exits == 1, "wrong or duplicated exit callback")
    local final = "done-" .. code
    wait_for(
      "missing final output callback",
      function() return table.concat(output, "\n"):find(final, 1, true) ~= nil end
    )
    if policy == true or (policy == "on_success" and code == 0) then
      report.automatic = report.automatic + 1
    else
      check(terms.get(37, true) == t and api.nvim_buf_is_loaded(buf), "retained buffer lost")
      visible(t, not hidden)
      if hidden then t:open() end
      check(t.job_id == job and t.bufnr == buf, "reopening restarted an exited job")
      wait_for(
        "final line missing in retained buffer",
        function() return text(t):find(final, 1, true) ~= nil end
      )
      report.retained = report.retained + 1
      t:shutdown()
    end
  end
  wait_for("orphaned PTY", function() return not uv.kill(pid, 0) and not live(job) end)
  if shell then observe(pid, shell) end
  check(not api.nvim_buf_is_valid(buf) and not terms.get(37, true), "buffer or registry leak")
  check(
    api.nvim_get_current_win() == editor and api.nvim_get_current_buf() == original,
    "editor displaced"
  )
  check(#api.nvim_list_wins() == 1 and #api.nvim_list_tabpages() == 1, "window leak")
  report.cycles = report.cycles + 1
  report.by_layout[layout] = (report.by_layout[layout] or 0) + 1
  local field = persistent and "persistent" or "short"
  report[field] = report[field] + 1
end

-- Run the captured callbacks of an actual superseded channel in a chosen
-- order. An OS scheduling race cannot guarantee all three arrive late.
local function replay_callbacks(reuse, scroll)
  context = reuse and "reopen old object" or "replace object"
  local callbacks, delivered, exits = nil, 0, 0
  local function capture(_, _, data)
    if data[1] == "synthetic" then delivered = delivered + 1 end
  end
  local function create()
    return Terminal:new({
      cmd = command(0),
      auto_scroll = scroll,
      id = 37,
      env = { TT_AUDIT = token },
      dir = tmp,
      on_stdout = capture,
      on_stderr = capture,
      on_exit = function() exits = exits + 1 end,
    })
  end
  fn.delete(path("ready"))
  local old = create()
  local launch = fn.jobstart
  fn.jobstart = function(command, opts)
    callbacks = opts
    return launch(command, opts)
  end
  local ok, err = pcall(old.open, old)
  fn.jobstart = launch
  assert(ok, err)
  ready()
  settle()
  local channel, pid = old.job_id, fn.jobpid(old.job_id)
  local scrolls = 0
  old.scroll_bottom = function() scrolls = scrolls + 1 end
  local function burst()
    for _ = 1, 25 do
      callbacks.on_stdout(channel, { "synthetic" }, "stdout")
      callbacks.on_stderr(channel, { "synthetic" }, "stderr")
    end
  end
  -- A single turn delivers all chunks. Native following has no queued
  -- scroll. The legacy policy queues exactly one for the entire burst.
  local expected = scroll == "always" and 1 or 0
  burst()
  settle()
  check(delivered == 50 and scrolls == expected, "visible callback batching")
  old:close()
  burst()
  settle()
  check(delivered == 100 and scrolls == expected, "hidden callback batching")
  old:open()
  settle()
  scrolls = 0
  burst()
  old:shutdown()
  local new = reuse and old or create()
  new:open()
  local b, j = new.bufnr, new.job_id
  local new_pid = fn.jobpid(j)
  new:spawn()
  new:open()
  check(channel ~= j, "channel reused")
  -- Ignore the old scheduled scroll and any queued output or exit.
  burst()
  callbacks.on_exit(channel, 7, "exit")
  wait_for("old job still alive", function() return not uv.kill(pid, 0) end)
  settle()
  verify(new, b, j, new_pid)
  visible(new, true)
  check(
    new.exit_code == nil and exits == 0 and delivered == 150 and scrolls == 0,
    "stale callback delivered"
  )
  check(live(j), "wrong job stopped")
  new:shutdown()
  wait_for("replacement still alive", function() return not uv.kill(new_pid, 0) end)
end

-- Leave these PTYs alive for VimLeavePre. The outer editor observes the
-- PIDs after qa!, independently of the plugin and of the dying editor.
function _G.audit_quit_jobs()
  local pids = {}
  for i, layout in ipairs(layouts) do
    local t = Terminal:new({
      direction = layout,
      hidden = i == 4,
      cmd = windows and { "cmd.exe", "/d", "/q", "/k" } or { "/bin/sh", "-i" },
      env = { TT_AUDIT = token },
    })
    t:open()
    if windows then wait_for("missing prompt", function() return text(t):find(">", 1, true) end) end
    t:write(windows and "echo check%TT_AUDIT%" or 'echo check"$TT_AUDIT"')
    wait_for(
      "quit probe did not start",
      function() return text(t):find("check" .. token, 1, true) end
    )
    if i >= 3 then t:close() end
    table.insert(pids, fn.jobpid(t.job_id))
  end
  assert(sample().jobs == 4)
  return pids
end

local function run()
  if windows then
    fn.writefile({
      "@echo off",
      "cd > cwd",
      "echo %TT_AUDIT% > ready",
      "set /p gate=",
      "echo done-%1",
      "exit /b %1",
    }, path("audit.cmd"))
  end
  vim.keymap.set("n", "<F8>", "editor-map")
  local opts = { start_in_insert = false, auto_scroll = true, shell = vim.o.shell }
  tt.setup(opts)
  report.before = sample()
  for _ = 1, 5 do
    tt.setup(opts)
  end
  -- Construct before spawning to force ID collisions. Keep all four jobs
  -- alive concurrently, including an unlisted helper.
  local batch, channels, ids = {}, {}, {}
  for i, layout in ipairs(layouts) do
    batch[i] = Terminal:new({ direction = layout, hidden = i == 4, dir = tmp })
  end
  for _, t in ipairs(batch) do
    t:spawn()
    check(not ids[t.id] and not channels[t.job_id], "duplicate live ID or channel")
    ids[t.id], channels[t.job_id] = true, true
  end
  batch[1]:open()
  batch[2]:open()
  report.concurrent = sample()
  check(
    report.concurrent.jobs == 4 and report.concurrent.registry == 4 and #terms.get_all() == 3,
    "missing concurrent jobs"
  )
  for _, t in ipairs(batch) do
    local job, pid = t.job_id, fn.jobpid(t.job_id)
    t:shutdown()
    wait_for("batch did not stop", function() return not uv.kill(pid, 0) and not live(job) end)
  end
  for round = 1, 3 do
    for _, layout in ipairs(layouts) do
      checkpoint("round " .. round .. " " .. layout)
      for _, hidden in ipairs({ false, true }) do
        for _, code in ipairs({ 0, 7 }) do
          for _, policy in ipairs({ true, false, "on_success" }) do
            measure_cycle(layout, hidden, code, policy, "finish")
          end
        end
        for _, action in ipairs({ "wipe", "shutdown" }) do
          measure_cycle(layout, hidden, 0, false, action)
        end
      end
    end
    table.insert(report.checkpoints, sample())
  end
  for _, scroll in ipairs({ true, "always" }) do
    replay_callbacks(false, scroll)
    replay_callbacks(true, scroll)
  end
  report.after = sample()
  context = "cleanup"
  if report.os == "Linux" then
    check(
      report.descendants.same == report.persistent,
      "interactive shell had a different PID: " .. vim.inspect(report.descendants)
    )
  end
  check(fn.maparg("<F8>", "n") == "editor-map", "editor mapping lost")
  for _, key in ipairs({
    "jobs",
    "buffers",
    "term_buffers",
    "windows",
    "tabs",
    "registry",
    "plugin_autocmds",
    "vim_timers",
    "uv_timers",
  }) do
    check(report.before[key] == report.after[key], key .. " changed: " .. vim.inspect(report))
  end
  return report
end
local ok, result = xpcall(run, debug.traceback)
for _, term in ipairs(terms.get_all(true)) do
  pcall(term.shutdown, term)
end
fn.delete(tmp, "rf")
assert(ok, context .. ": " .. tostring(result))
return result
