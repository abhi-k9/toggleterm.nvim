-- Run from an isolated checkout. An optional argument selects another plugin
-- tree, so the same driver can measure both sides of a change.
local api, fn = vim.api, vim.fn
vim.opt.runtimepath:prepend(arg[1] or fn.getcwd())
vim.o.shell = "/bin/sh"
vim.o.lines, vim.o.columns = 42, 120
local clock = vim.uv.hrtime
local function measure(reps, work)
  local start = clock()
  for i = 1, reps do
    work(i)
  end
  return (clock() - start) / (1000 * reps)
end
local plugin, terms
local cold = measure(1, function()
  plugin = require("toggleterm")
  plugin.setup({ start_in_insert = false, persist_mode = false, auto_scroll = false })
  terms = require("toggleterm.terminal")
end)
local ui = require("toggleterm.ui")
-- Include row formatting, exclude time spent drawing the provider and waiting
-- for human input. Cancellation must leave every job running.
vim.ui.select = function(items, opts, done)
  for _, item in ipairs(items) do
    assert(opts.format_item(item))
  end
  done(nil, nil)
end
local function heap()
  collectgarbage("collect")
  return collectgarbage("count")
end
local buffers = #api.nvim_list_bufs()
local windows = #api.nvim_list_wins()
local autocmds = #api.nvim_get_autocmds({ group = "ToggleTermBuffer" })
for _, count in ipairs({ 1, 8, 24 }) do
  local all, ids = {}, {}
  for id = 1, count do
    local term = terms.Terminal:new({ id = id, display_name = "job " .. id })
    term:spawn()
    ids[id] = term.job_id
    all[id] = term
  end
  local first = all[1]
  first:open()
  first:close()
  local baseline = heap()
  local cycle = measure(100, function()
    first:open()
    first:close()
  end)
  vim.wait(10)
  local delta = heap() - baseline
  local lookup = measure(10000, function(i) assert(terms.get(i % count + 1)) end)
  local list = measure(1000, function() assert(#terms.get_all() == count) end)
  local picker = measure(100, function() vim.cmd("TermSelect") end)
  first:open(nil, "float")
  local resize = measure(100, function() api.nvim_exec_autocmds("VimResized", {}) end)
  assert(ui.term_has_open_win(first))
  local cleanup = measure(count, function(i) all[i]:shutdown() end)
  -- PTY exit is asynchronous. Include no polling time in the CPU measurements.
  assert(vim.wait(5000, function() return not vim.tbl_contains(fn.jobwait(ids, 0), -1) end, 10))
  assert(#terms.get_all(true) == 0 and #api.nvim_list_bufs() == buffers)
  assert(
    #api.nvim_list_wins() == windows
      and #api.nvim_get_autocmds({ group = "ToggleTermBuffer" }) == autocmds
  )
  print(
    string.format(
      "%d %.2f %.2f %.4f %.3f %.2f %.2f %.2f %.1f",
      count,
      cold,
      cycle,
      lookup,
      list,
      picker,
      resize,
      cleanup,
      delta
    )
  )
end
