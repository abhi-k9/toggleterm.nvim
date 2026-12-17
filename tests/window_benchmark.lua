-- Linux, Neovim 0.13+. Pass another checkout to run this same driver
-- against a baseline. Start a new editor for each sample.
local api, fn = vim.api, vim.fn
vim.opt.runtimepath:prepend(arg[1] or fn.getcwd())
vim.o.lines, vim.o.columns = 48, 150
require("toggleterm").setup({ start_in_insert = false, auto_scroll = true })
local Terminal = require("toggleterm.terminal").Terminal
for _ = 1, 7 do
  vim.cmd("vsplit")
end

-- The shell adds the prefix, so PTY input echo cannot satisfy the wait.
local received = ""
local t = Terminal:new({
  cmd = { "/bin/sh", "-c", [[while read -r n; do echo "ack-$n!"; done]] },
  direction = "horizontal",
  on_stdout = function(_, _, data) received = received .. table.concat(data) end,
}):toggle()
local function roundtrip(i)
  received = ""
  fn.chansend(t.job_id, i .. "\n")
  local marker = "ack-" .. i .. "!"
  assert(vim.wait(3000, function() return received:find(marker, 1, true) ~= nil end, 1))
end

local scans = 0
local function count(tbl, name)
  local original = tbl[name]
  tbl[name] = function(...)
    scans = scans + 1
    return original(...)
  end
  return function() tbl[name] = original end
end
local function sample(visible)
  local restore = {
    count(fn, "win_findbuf"),
    count(api, "nvim_list_wins"),
    count(api, "nvim_tabpage_list_wins"),
  }
  scans = 0
  assert(t:is_open() == visible)
  local initial = scans
  for i = 1, 8 do
    roundtrip(i)
  end
  local start = vim.uv.hrtime()
  for i = 9, 108 do
    roundtrip(i)
  end
  local elapsed = vim.uv.hrtime() - start
  local check = vim.uv.hrtime()
  for _ = 1, 10000 do
    assert(t:is_open() == visible)
  end
  local lookup = vim.uv.hrtime() - check
  for _, reset in ipairs(restore) do
    reset()
  end
  return {
    initial = initial,
    repeated = scans - initial,
    output_ms = elapsed / 1e6,
    lookup_ms = lookup / 1e6,
  }
end

local result = { active = sample(true) }
-- Keep the old window valid, but leave the shell running out of view.
api.nvim_win_set_buf(t.window, api.nvim_create_buf(true, false))
result.hidden = sample(false)
local id = t.job_id
assert(fn.jobwait({ id }, 0)[1] == -1)
t:shutdown()
assert(fn.jobwait({ id }, 3000)[1] ~= -1)
print(vim.json.encode(result))
