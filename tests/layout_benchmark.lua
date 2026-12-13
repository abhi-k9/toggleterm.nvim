-- Run in a disposable project with an absolute plugin checkout as argv[1].
-- Report tab count, then microseconds per hide/reopen via an unnumbered
-- toggle, numbered toggle and the Lua close/open methods. Keep a single
-- real PTY alive so tab enumeration is the only dimension being scaled.
local api = vim.api
vim.opt.rtp:prepend(arg[1] or vim.fn.getcwd())
vim.o.lines = 42
vim.o.columns = 120
vim.o.shell = "/bin/sh"
local tt = require("toggleterm")
tt.setup({ shell = vim.o.shell, start_in_insert = false, persist_mode = false, auto_scroll = false })
local terms = require("toggleterm.terminal")
local t = terms.Terminal:new({ direction = "horizontal", id = 37 })
t:open()
local job = t.job_id
local function group()
  tt.toggle()
  tt.toggle()
end
local function numbered()
  tt.toggle(37)
  tt.toggle(37)
end
local function direct()
  t:close()
  t:open()
end
local function time(func)
  -- Warm each path before collecting the per-editor mean.
  for i = 1, 12 do
    func()
  end
  collectgarbage("collect")
  local start = vim.uv.hrtime()
  local iterations = 150
  for i = 1, iterations do
    func()
  end
  local time = (vim.uv.hrtime() - start) / (iterations * 1000)
  assert(t:is_focused() and t.job_id == job)
  return time
end
local root = api.nvim_get_current_tabpage()
local n = 1
for _, tabs in ipairs({ 1, 8, 24 }) do
  while n < tabs do
    vim.cmd("tabnew")
    n = n + 1
  end
  api.nvim_set_current_tabpage(root)
  print(tabs, string.format("%.4f %.4f %.4f", time(group), time(numbered), time(direct)))
end
t:shutdown()
assert(vim.fn.jobwait({ job }, 3000)[1] ~= -1 and #terms.get_all(true) == 0)
