-- Runs directly on the oldest supported Neovim and stable, before installing
-- test dependencies. cquit turns a failed Lua assertion into a failing CI step.
local ok, err = pcall(function()
  vim.opt.runtimepath:prepend(vim.fn.getcwd())
  require("toggleterm").setup({ start_in_insert = false })
  vim.cmd("1ToggleTerm")
  local term = assert(require("toggleterm.terminal").get(1))
  assert(term:is_open() and vim.bo.buftype == "terminal" and term.job_id > 0)
  local job = term.job_id
  vim.cmd("1ToggleTerm")
  assert(not term:is_open())
  vim.cmd("1ToggleTerm")
  assert(term:is_open() and term.job_id == job)
  require("toggleterm").setup({ scope = "tab" })
  vim.cmd("tabnew")
  local tab = vim.api.nvim_get_current_tabpage()
  vim.cmd("TermFocus")
  local second = assert(require("toggleterm.terminal").get(2))
  assert(second:is_focused() and term:is_open())
  assert(vim.api.nvim_win_get_tabpage(second.window) == tab)
end)
if not ok then
  print(err)
  vim.cmd("cquit 1")
end
vim.cmd("qa!")
