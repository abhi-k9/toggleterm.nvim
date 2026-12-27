-- Public Lua entry points and Ex commands. This module chooses which terminal to
-- act on. job.lua manages the process and ui.lua manages the windows.

if vim.fn.has("nvim-0.12") == 0 then error("toggleterm.nvim requires Neovim 0.12 or newer") end

local api = vim.api
local fn = vim.fn

local utils = require("toggleterm.utils")
local constants = require("toggleterm.constants")
local config = require("toggleterm.config")
local registry = require("toggleterm.registry")
local ui = require("toggleterm.ui")
local directory = require("toggleterm.directory")
local job = require("toggleterm.job")
local terms = require("toggleterm.terminal")

local AUGROUP = "ToggleTermCommands"
local M = {}

--- only shade explicitly specified filetypes
local function apply_colors()
  local ft = vim.bo.filetype
  ft = (not ft or ft == "") and "none" or ft
  local allow_list = config.shade_filetypes or {}
  local is_enabled_ft = vim.tbl_contains(allow_list, ft)
  if vim.bo.buftype == "terminal" and is_enabled_ft then
    local _, term = terms.identify()
    ui.hl_term(term)
  end
end

local function setup_global_mappings()
  -- No count restores the saved view. A count targets a specific ID.
  utils.map_toggle("n", config.open_mapping, '<Cmd>execute v:count . "ToggleTerm"<CR>')
  utils.map_toggle("i", config.insert_mappings and config.open_mapping, "<Esc><Cmd>ToggleTerm<CR>")
end

-- An unnumbered toggle remembers the visible group and its focused terminal.
-- Without a saved view, it opens the first listed terminal or starts a shell.
---@param size number?
---@param dir string?
---@param direction string?
---@param name string?
local function smart_toggle(size, dir, direction, name)
  local has_open, windows = ui.find_open_windows()
  -- A group toggle can bypass get_or_create_term entirely.
  if dir and (has_open or #ui.get_terminal_view().terminals > 0) then directory.resolve(dir) end
  if not has_open then
    if not ui.open_terminal_view(size, direction, true) then
      local term_id = terms.get_toggled_id()
      local term = terms.get_or_create_term(term_id, dir, direction, name)
      term:open(size, direction)
    end
  else
    ui.close_and_save_terminal_view(windows)
  end
end

--- @param num number
--- @param size number?
--- @param dir string?
--- @param direction string?
--- @param name string?
local function toggle_nth_term(num, size, dir, direction, name)
  local term = terms.get_or_create_term(num, dir, direction, name)
  ui.update_origin_window(term.window)
  term:toggle(size, direction)
  -- Save the terminal in view if it was last closed terminal.
  local tab = ui.scope_tabpage()
  if
    not term.hidden
    and not term:is_open()
    and terms.get(term.id) == term
    and (not tab or term.tabpage == tab)
    and not ui.find_open_windows()
  then
    ui.save_terminal_view({ term.id }, term.id)
  end
end

---Try to show the next listed buffer when a terminal split is the last window.
---@param term Terminal
---@return boolean
local function close_last_window(term)
  local only_one_window = fn.winnr("$") == 1
  if only_one_window and vim.bo[term.bufnr].filetype == constants.FILETYPE then
    if term:is_split() then
      local has_next = pcall(vim.cmd, "keepalt bnext")
      return has_next
    end
  end
  return false
end

local function handle_term_enter(event)
  local _, term = terms.identify()
  if term and term.bufnr == event.buf then
    -- A non-entering nvim_open_win() only fires BufWinEnter. Record its
    -- view without treating it as a focus change or switching modes.
    registry.enter_window(term)
    if event.event == "BufWinEnter" then return end
    if not term.hidden then ui.set_last_focus(term.id) end
    -- Other plugins can reset the filetype while the buffer is hidden.
    if vim.bo[term.bufnr].filetype ~= constants.FILETYPE then term:__set_ft_options() end

    local closed = close_last_window(term)
    if closed then return end
    if config.persist_mode then
      term:__restore_mode()
    elseif config.start_in_insert then
      term:set_mode(terms.mode.INSERT)
    end
  end
end

local function handle_term_leave()
  local _, term = terms.identify()
  if not term then return end
  if config.persist_mode then term:persist_mode() end
  if term:is_float() then term:close() end
end

---@class ExecOptions
---@field id? integer terminal ID, defaults to the lowest running ID in scope
---@field size? integer split width or height
---@field dir? string directory for a new job
---@field direction? TerminalDirection
---@field name? string
---@field go_back? boolean return to the calling window after sending
---@field open? boolean false sends without changing the layout
---@field bracketed_paste? boolean paste through Neovim in an existing numbered terminal

local function validate_options(opts)
  config.validate(opts)
  if opts.id ~= nil and opts.id ~= 0 then config.validate_size("id", opts.id) end
  vim.validate("size", opts.size, "number", true)
  vim.validate("dir", opts.dir, "string", true)
  vim.validate("name", opts.name, "string", true)
  vim.validate("go_back", opts.go_back, "boolean", true)
  vim.validate("open", opts.open, "boolean", true)
  vim.validate("bracketed_paste", opts.bracketed_paste, "boolean", true)
end

function M.exec_command(args, count)
  local opts = require("toggleterm.commandline").parse(args)
  if not opts.cmd or opts.cmd == "" then error("TermExec requires cmd='command'", 0) end
  opts.id = count
  M.exec(opts.cmd, opts)
end

---Send one command or a batch of lines. The legacy positional signature
---continues to accept id, size, dir, direction, name, go_back and open.
---@param cmd string|string[]
---@param num? integer|ExecOptions
function M.exec(cmd, num, size, dir, direction, name, go_back, open)
  vim.validate("cmd", cmd, { "string", "table" })
  if type(cmd) == "table" then
    if not vim.islist(cmd) then error("ToggleTerm: expected a list of lines", 0) end
    for _, line in ipairs(cmd) do
      vim.validate("line", line, "string")
    end
    if #cmd == 0 then return end
  end
  local opts = type(num) == "table" and num
    or {
      id = num,
      size = size,
      dir = dir,
      direction = direction,
      name = name,
      go_back = go_back,
      open = open,
    }
  validate_options(opts)
  local paste
  if opts.bracketed_paste then
    local target = terms.get(opts.id, true)
    if not target then error("ToggleTerm: paste requires a running terminal ID", 0) end
    job.assert_running(target)
    paste = job.paste_lines(cmd)
  end
  local id = opts.id and opts.id > 0 and opts.id or terms.get_toggled_id(nil, true)
  local term, created = terms.get_or_create_term(id, opts.dir, opts.direction, opts.name)
  if term.exit_code ~= nil then job.assert_running(term) end
  -- Reuse keeps the shell's directory. Check its last known location
  -- before opening a window or sending input, even with a new valid dir.
  if not created and term.dir ~= opts.dir then directory.resolve(term.dir, true) end
  local origin = api.nvim_get_current_win()
  terms.prepare_input(term, opts)
  if paste then
    job.paste(term, paste)
    -- Submit once outside the paste using the job's normal line ending
    -- and the same focus policy as a plain send.
    cmd = ""
  end
  if opts.open == false then return term:write(cmd) end
  -- Leaving a float closes it. For splits, wincmd p might select a sibling
  -- terminal visited internally while constructing the layout.
  term:send(cmd, opts.go_back ~= false and not term:is_float(), origin)
end

---@param selection_type "single_line"|"visual_lines"|"visual_selection"|"line"|"char"|"block"
---@param trim_spaces? boolean
---@param cmd_data? table
---@param bracketed_paste? boolean
function M.send_lines_to_terminal(selection_type, trim_spaces, cmd_data, bracketed_paste)
  cmd_data = cmd_data or {}
  vim.validate("trim_spaces", trim_spaces, "boolean", true)
  local id = tonumber(cmd_data.args)
  if not id and cmd_data.args and cmd_data.args ~= "" then error("Expected a terminal ID", 0) end
  -- Preserve the traditional global destination unless it belongs to a
  -- hidden terminal or retained output. Tab scope chooses its own live job.
  if not bracketed_paste and not id and config.scope == "global" and not terms.get(1, true) then
    id = 1
  end
  local origin = api.nvim_get_current_win()
  local lines = utils.get_selection(selection_type, cmd_data)
  if #lines == 0 then return end
  if trim_spaces ~= false then
    for i, line in ipairs(lines) do
      lines[i] = vim.trim(line)
    end
  end
  M.exec(lines, { id = id, bracketed_paste = bracketed_paste })
  if api.nvim_win_is_valid(origin) then api.nvim_set_current_win(origin) end
end

function M.new_command(args) M.toggle_command(args, terms.next_id()) end

function M.toggle_command(args, count)
  local opts = require("toggleterm.commandline").parse(args, true)
  M.toggle(count, opts.size, opts.dir, opts.direction, opts.name)
end

-- The winbar format in ui.winbar refers to this callback by its global Lua name.
function _G.___toggleterm_winbar_click(id)
  local term = terms.get(id)
  if term then term:toggle() end
end

--- Creates new terminal at the first available id
--- @param size number?
--- @param dir string?
--- @param direction string?
--- @param name string?
function M.new(size, dir, direction, name) M.toggle(terms.next_id(), size, dir, direction, name) end

---A positive count toggles one terminal by ID, creating it if necessary.
---With no count (or zero from a mapping), toggle the saved group of windows.
--- @param count number?
--- @param size number?
--- @param dir string?
--- @param direction string?
--- @param name string?
function M.toggle(count, size, dir, direction, name)
  validate_options({ id = count, size = size, dir = dir, direction = direction, name = name })
  if count and count >= 1 then
    toggle_nth_term(count, size, dir, direction, name)
  else
    smart_toggle(size, dir, direction, name)
  end
end

---Close all listed terminals in scope if any is visible, otherwise open them all.
function M.toggle_all()
  local terminals = terms.get_all(false, ui.scope_tabpage())
  local listed = {}
  for _, term in ipairs(terminals) do
    listed[term.bufnr] = term
  end
  local _, windows = ui.find_open_windows(function(buf) return listed[buf] end, true)
  if #windows > 0 then
    ui.close_windows(windows)
    return
  end
  local previous
  for _, term in ipairs(terminals) do
    -- An earlier open hook may have removed or replaced a later job.
    if listed[term.bufnr] == term and terms.get(term.id) == term then
      term:open(nil, nil, previous)
      previous = term
    end
  end
end

local function setup_autocommands()
  api.nvim_create_augroup(AUGROUP, { clear = true })
  -- Direct argv launches have no shell comment in the buffer name. Check
  -- registry ownership in each handler, including for debugger terminals.
  local toggleterm_pattern = "term://*"

  api.nvim_create_autocmd({ "BufEnter", "BufWinEnter" }, {
    pattern = toggleterm_pattern,
    group = AUGROUP,
    nested = true, -- this is necessary in case the buffer is the last
    callback = handle_term_enter,
  })

  api.nvim_create_autocmd("WinLeave", {
    pattern = toggleterm_pattern,
    group = AUGROUP,
    callback = handle_term_leave,
  })

  api.nvim_create_autocmd("VimLeavePre", { group = AUGROUP, callback = job.stop_owned })

  -- Session loading can recreate marked terminal buffers without a Lua
  -- object. Normal TermOpen events from unrelated tools are never adopted.
  api.nvim_create_autocmd("SessionLoadPost", {
    group = AUGROUP,
    callback = function()
      for _, win in ipairs(api.nvim_list_wins()) do
        local buf = api.nvim_win_get_buf(win)
        if vim.bo[buf].buftype == "terminal" then
          local name = api.nvim_buf_get_name(buf)
          local id, known = terms.identify(name)
          if id and not known and vim.b[buf].terminal_job_id then
            api.nvim_win_call(win, function()
              terms.Terminal
                :new({
                  id = id,
                  bufnr = buf,
                  window = win,
                  job_id = vim.b[buf].terminal_job_id,
                  tabpage = ui.scope_tabpage() or api.nvim_get_current_tabpage(),
                  direction = ui.guess_direction(),
                  dir = utils.cwd(),
                  -- The POSIX launcher uses exec to keep the shell at
                  -- the tracked PID. Keep the original label on restore.
                  name = name:match("//%d+:exec ([%w_./][%w_./+%-]*);#toggleterm#%d+$")
                    or name:match("//%d+:(.-)[;&][#:]+toggleterm"),
                })
                :__resurrect()
            end)
          end
        end
      end
    end,
  })

  -- One subscription covers floats opened after a direction change, too.
  api.nvim_create_autocmd("VimResized", {
    group = AUGROUP,
    callback = function()
      for _, term in ipairs(terms.get_all(true)) do
        if term:is_float() then ui.update_float(term, true) end
      end
    end,
  })
  api.nvim_create_autocmd("ColorScheme", {
    group = AUGROUP,
    callback = function()
      config.reset_highlights()
      for _, term in ipairs(terms.get_all(true)) do
        if term:is_open() then api.nvim_win_call(term.window, function() ui.hl_term(term) end) end
      end
    end,
  })

  api.nvim_create_autocmd("TermOpen", {
    group = AUGROUP,
    pattern = "term://*",
    callback = apply_colors,
  })
end

---------------------------------------------------------------------------------
-- Commands
---------------------------------------------------------------------------------

---Pick a listed terminal with an optional project filter and actions.
---@param opts? TerminalPickerOptions
function M.select(opts) require("toggleterm.manager").select(opts) end

function M.rename(id, name) require("toggleterm.manager").rename(id, name) end

---Open or focus a numbered terminal. Without an ID, prefer the last visited
---listed terminal in scope, then the first listed terminal, then a new one.
---@param id number?
function M.focus(id)
  local term = id and id > 0 and terms.get(id, true) or nil
  if not id or id == 0 then
    term = terms.get_last_focused()
    if not term or term.hidden then term = terms.get(terms.get_toggled_id()) end
    id = nil
  end
  term = term or terms.get_or_create_term(id)
  term:open()
end

local function target(id)
  if id and id > 0 then return terms.get(id, true) end
  return terms.get(terms.get_focused_id(), true) or terms.get_last_focused()
end

---Hide a terminal without opening another job or wiping output.
function M.hide(id)
  local term = target(id)
  if term then term:close() end
end

---Restart a retained terminal by ID or use the last listed terminal in scope.
function M.restart(id)
  local term = target(id)
  if not term then
    error("ToggleTerm: no terminal to restart. Use :TermSelect! to inspect jobs.", 0)
  end
  return term:restart()
end

local function cycle(step, include_hidden)
  local items = terms.get_all(include_hidden, ui.scope_tabpage())
  if #items == 0 then return end
  local current = terms.get_focused_id() or ui.get_last_focus()
  for i, term in ipairs(items) do
    if term.id == current then return items[(i - 1 + step) % #items + 1]:open() end
  end
  items[step == 1 and 1 or #items]:open()
end

---Focus the next terminal by ID, wrapping at the end of the scoped list.
---@param include_hidden boolean? include custom terminals marked hidden
function M.next(include_hidden) cycle(1, include_hidden) end

---Focus the previous terminal by ID, wrapping at the start of the scoped list.
---@param include_hidden boolean? include custom terminals marked hidden
function M.prev(include_hidden) cycle(-1, include_hidden) end

---Enable the plugin in this Neovim instance. Commands read the merged config at use time.
function M.setup(user_prefs)
  config.set(user_prefs)
  setup_global_mappings()
  setup_autocommands()
  require("toggleterm.commands").register(function() return M end)
  for _, term in ipairs(terms.get_all(true)) do
    term:refresh()
  end
end

return M
