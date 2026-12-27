-- Layout and appearance. The registry tracks IDs and focus across window changes.
local M = {}
local constants = require("toggleterm.constants")
local utils = require("toggleterm.utils")
local colors = require("toggleterm.colors")
local config = require("toggleterm.config")
local terms = require("toggleterm.registry")

local fn = vim.fn
local fmt = string.format
local api = vim.api

-- Split dimensions are shared by direction. View history is scoped separately.
local persistent = {}
M.scope_tabpage = terms.scope_tabpage
M.set_last_focus = terms.set_last_focus
M.get_last_focus = terms.get_last_focus
M.set_origin_window = terms.set_origin_window
M.get_origin_window = terms.get_origin_window
M.update_origin_window = terms.update_origin_window
M.save_terminal_view = terms.save_terminal_view
M.get_terminal_view = terms.get_terminal_view
M.term_has_open_win = terms.owns_window

--- @class TerminalWindow
--- @field term_id number ID for the terminal in the window
--- @field window number window handle
--- @field buffer number buffer shown when the view was captured

--- Save the size of a split window before it is hidden
--- @param direction string
--- @param window number
function M.save_window_size(direction, window)
  if direction == "horizontal" then
    persistent.horizontal = api.nvim_win_get_height(window)
  elseif direction == "vertical" then
    persistent.vertical = api.nvim_win_get_width(window)
  end
end

---Explicit size wins over the saved dimension and the configured default.
--- @param size number?
--- @param direction string?
function M.get_size(size, direction)
  local valid_size = size ~= nil and size > 0
  if not config.persist_size then return valid_size and size or config.size end
  return valid_size and size or persistent[direction] or config.size
end

local function hl(name) return "%#" .. name .. "#" end

local hl_end = "%*"

--- Create terminal window bar
---@param id number
---@return string
function M.winbar(id)
  local parts = { " " }
  for _, t in ipairs(terms.get_all(false, M.scope_tabpage())) do
    local h = id == t.id and "WinBarActive" or "WinBarInactive"
    -- A display name is text, even if it contains a statusline formatting code.
    local label = config.winbar.name_formatter(t):gsub("%%", "%%%%")
    parts[#parts + 1] =
      fmt("%%%d@v:lua.___toggleterm_winbar_click@%s%s%s%%T ", t.id, hl(h), label, hl_end)
  end
  return table.concat(parts)
end

---@param term Terminal
function M.set_winbar(term)
  if term:is_float() or not term:is_open() then return end
  local current = api.nvim_get_option_value("winbar", { win = term.window, scope = "local" })
  if not config.winbar.enabled and current == "" then return end
  local value = fmt('%%{%%v:lua.require("toggleterm.ui").winbar(%d)%%}', term.id)
  if config.winbar.enabled and current ~= value then
    utils.wo_setlocal(term.window, "winbar", value)
  elseif not config.winbar.enabled and current == value then
    utils.wo_setlocal(term.window, "winbar", "")
  end
end

---apply highlights to a terminal
---if no term is passed in we use default values instead
---@param term Terminal?
function M.hl_term(term)
  local hls = (term and term.highlights and not vim.tbl_isempty(term.highlights))
      and term.highlights
    or config.highlights

  if not hls or vim.tbl_isempty(hls) then return end

  local window = term and term.window or api.nvim_get_current_win()
  local id = term and term.id or "Default"
  if not window or not api.nvim_win_is_valid(window) then return end
  local is_float = M.is_float(window)
  -- A new colorscheme or setup replaces config.highlights. Reopening a split
  -- in the same scheme only needs the cached window-local mapping.
  local cached = term and term._highlights
  if
    cached
    and cached.scheme == config.highlights
    and cached.source == hls
    and cached.float == is_float
    and cached.id == id
  then
    utils.wo_setlocal(window, "winhighlight", cached.value)
    return
  end

  local hl_names = vim.tbl_filter(
    function(name) return not is_float or name == "FloatBorder" or name == "NormalFloat" end,
    vim.tbl_keys(hls)
  )

  local highlights = vim.tbl_map(function(hl_group_name)
    local name = constants.highlight_group_name_prefix .. id .. hl_group_name
    local hi_target = fmt("%s:%s", hl_group_name, name)
    local attrs = hls[hl_group_name]
    colors.set_hl(name, attrs)
    return hi_target
  end, hl_names)

  local value = table.concat(highlights, ",")
  if term then
    term._highlights =
      { id = id, source = hls, scheme = config.highlights, float = is_float, value = value }
  end
  utils.wo_setlocal(window, "winhighlight", value)
end

-- The caller has checked the new window is still available for attachment.
local function attach(term)
  api.nvim_win_set_buf(term.window, term.bufnr)
  term:__set_options()
end

function M.create_buf() return api.nvim_create_buf(false, false) end

function M.delete_buf(term)
  if term.bufnr and api.nvim_buf_is_valid(term.bufnr) then
    api.nvim_buf_delete(term.bufnr, { force = true })
  end
end

-- Even an empty PTY has a screenful of rows. Seed the first view once.
-- Neovim then follows the last row on redraw, including in Terminal-Normal
-- mode, and stops following any view the user moves into scrollback.
function M.start_following(term, buf)
  if term.auto_scroll and terms.shows_buffer(term.window, buf) then
    api.nvim_win_set_cursor(term.window, { api.nvim_buf_line_count(buf), 0 })
  end
end

function M.scroll_to_bottom()
  local info = vim.api.nvim_get_mode()
  if info and (info.mode == "n" or info.mode == "nt") then vim.cmd("normal! G") end
end

function M.goto_previous() vim.cmd("wincmd p") end

function M.stopinsert() vim.cmd("stopinsert!") end

---@param buf integer
---@return boolean
local function default_compare(buf)
  -- Most windows are editor buffers. Avoid looking up a missing buffer
  -- variable for each of them on every global toggle.
  if api.nvim_get_option_value("buftype", { buf = buf }) ~= "terminal" then return false end
  local term = terms.get(vim.b[buf].toggle_number)
  return term ~= nil and term.bufnr == buf
end

---Collect matching windows for a layout operation. Tab scope searches the
---current physical tab, even when its history belongs to a launching tab.
--- @param comparator function?
--- @param include_owned? boolean include dedicated terminal tabs for ToggleAll
--- @return boolean, TerminalWindow[]
function M.find_open_windows(comparator, include_owned)
  comparator = comparator or default_compare
  local term_wins = {}
  local tab = include_owned and M.scope_tabpage()
  local windows = config.scope == "tab" and not include_owned and api.nvim_tabpage_list_wins(0)
    or api.nvim_list_wins()
  for _, win in ipairs(windows) do
    local buf = api.nvim_win_get_buf(win)
    if comparator(buf) and (not tab or M.scope_tabpage(api.nvim_win_get_tabpage(win)) == tab) then
      table.insert(term_wins, { window = win, buffer = buf, term_id = vim.b[buf].toggle_number })
    end
  end
  return #term_wins > 0, term_wins
end

local split_commands = {
  horizontal = {
    existing = "rightbelow vsplit",
    existing_stacked = "rightbelow split",
    new = "botright split",
    resize = "resize",
  },
  vertical = {
    existing = "rightbelow split",
    new = "botright vsplit",
    resize = "vertical resize",
  },
}

---Guess whether or not the window is a horizontal or vertical split
---this only works if either of the two are full size
---@return string?
function M.guess_direction()
  -- current window is full height vertical split
  -- NOTE: add one for tabline and one for status
  local ui_lines = (vim.o.tabline ~= "" and 1 or 0) + (vim.o.laststatus ~= 0 and 1 or 0)
  if api.nvim_win_get_height(0) + vim.o.cmdheight + ui_lines == vim.o.lines then
    return "vertical"
  end
  -- current window is full width horizontal split
  if api.nvim_win_get_width(0) == vim.o.columns then return "horizontal" end
  return nil
end

--- @private
--- @param size number|function
--- @param term Terminal?
--- @return number?
function M._resolve_size(size, term)
  if not size then
    return
  elseif type(size) == "number" then
    return size
  elseif term and type(size) == "function" then
    local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
    local resolved = size(term)
    -- A size provider can switch windows or install another buffer.
    if api.nvim_get_current_win() ~= win or not terms.shows_buffer(win, buf) then
      error("ToggleTerm: the window changed while resolving the size", 0)
    end
    return resolved
  end
  utils.notify(fmt('The input %s is not of type "number" or "function".', size), "error")
end

local curved = { "╭", "─", "╮", "│", "╯", "─", "╰", "│" }

--- @private
--- @param term Terminal
--- @param opening boolean
function M._get_float_config(term, opening)
  local opts = term.float_opts or {}
  local border = opts.border == "curved" and curved or opts.border or "single"

  -- Dimensions describe the inner grid. Reserve the border and command
  -- line before centering, even when explicit sizes exceed the new grid.
  local frame = border == "none" and 0 or 2
  local columns, lines = vim.o.columns, vim.o.lines
  local max_width = math.max(1, columns - frame)
  local max_height = math.max(1, lines - vim.o.cmdheight - frame)
  local width = math.min(
    max_width,
    config.validate_size("width", M._resolve_size(opts.width, term) or math.max(80, columns - 20))
  )
  local height = math.min(
    max_height,
    config.validate_size("height", M._resolve_size(opts.height, term) or math.max(20, lines - 10))
  )
  local row = M._resolve_size(opts.row, term) or math.floor((max_height - height) / 2)
  local col = M._resolve_size(opts.col, term) or math.floor((max_width - width) / 2)
  if not opts.relative or opts.relative == "editor" then
    row = math.max(0, math.min(row, max_height - height))
    col = math.max(0, math.min(col, max_width - width))
  end

  return {
    row = row,
    col = col,
    relative = opts.relative or "editor",
    style = opening and "minimal" or nil,
    width = width,
    height = height,
    border = border,
    zindex = opts.zindex,
    title = term.display_name,
    title_pos = term.display_name and opts.title_pos or nil,
  }
end

--- @param size? number
--- @param term Terminal
--- @param previous? Terminal last opened terminal when restoring a group
--- @param empty_layout? boolean the caller has just established that no terminals are visible
function M.open_split(size, term, previous, empty_layout)
  -- Within a group, the last split is already known. For a single open
  -- discover the current layout so manually rearranged splits are respected.
  local split_win
  if previous and previous:is_split() and previous:is_open() then
    split_win = previous.window
  elseif not empty_layout then
    local _, windows = M.find_open_windows()
    if #windows > 0 then split_win = windows[#windows].window end
  end
  local commands = split_commands[term.direction]
  local inherited = api.nvim_win_get_buf(split_win or 0)

  if split_win then
    -- Split the last terminal in the discovered layout so the new terminal
    -- sits alongside its peers even when invoked from an editor window.
    if config.persist_size then M.save_window_size(term.direction, split_win) end
    api.nvim_set_current_win(split_win)
    local window_width = vim.o.columns
    local horizontal_breakpoint = config.responsiveness.horizontal_breakpoint
    if term.direction == "horizontal" and window_width < horizontal_breakpoint then
      vim.cmd(commands.existing_stacked)
    else
      vim.cmd(commands.existing)
    end
  else
    vim.cmd(commands.new)
  end

  local win = api.nvim_get_current_win()
  if not terms.shows_buffer(win, inherited) then
    error("ToggleTerm: the new split was repurposed before attachment", 0)
  end
  term.window = win
  -- Global placement follows an existing terminal even across tabs. Keep
  -- that placement if the user later switches to tab-scoped navigation.
  if config.scope ~= "tab" then term.tabpage = api.nvim_get_current_tabpage() end
  -- Until attachment we own only the extra view of the inherited buffer.
  -- A failed callback may have put an unsaved draft in this split instead.
  local ok, err = pcall(M.resize_split, term, size)
  if not ok then
    if terms.shows_buffer(win, inherited) then api.nvim_win_close(win, true) end
    error(err, 0)
  end
  if term.window ~= win or not terms.shows_buffer(win, inherited) then
    error("ToggleTerm: the new split was repurposed before attachment", 0)
  end
  attach(term)
end

--- @param term Terminal
function M.open_tab(term)
  -- Capture the owner before tabnew makes the new tab current.
  local owner = M.scope_tabpage()
  local tabs = api.nvim_list_tabpages()
  vim.cmd("tabnew")
  -- Autocommands may redirect us to a different tab or start a draft.
  if
    vim.tbl_contains(tabs, api.nvim_get_current_tabpage())
    or vim.bo.modified
    or vim.bo.buftype ~= ""
    or api.nvim_buf_get_name(0) ~= ""
  then
    error("ToggleTerm: the new tab was repurposed before attachment", 0)
  end
  term.window = api.nvim_get_current_win()
  if owner then vim.t.toggleterm_owner = owner end
  -- Wipe the temporary buffer when the terminal takes over its window.
  vim.bo.bufhidden = "wipe"
  attach(term)
end

---@param term Terminal
local function close_tab(term)
  if not term.window or not api.nvim_win_is_valid(term.window) then return end
  api.nvim_win_close(term.window, true)
end

---Close terminal window
---@param term Terminal
local function close_split(term)
  local focused = term:is_focused()
  local origin = term._origin or M.get_origin_window()
  -- A recovered split has no explicit origin. Its fallback may come
  -- from a different tab in global scope.
  if
    not term._origin
    and origin
    and api.nvim_win_is_valid(origin)
    and api.nvim_win_get_tabpage(origin) ~= api.nvim_win_get_tabpage(term.window)
  then
    origin = nil
  end
  if config.persist_size then M.save_window_size(term.direction, term.window) end
  api.nvim_win_close(term.window, true)
  if focused and origin and api.nvim_win_is_valid(origin) then api.nvim_set_current_win(origin) end
end

---Open a floating window
---@param term Terminal
function M.open_float(term)
  local opts = term.float_opts or {}
  local win = api.nvim_open_win(term.bufnr, true, M._get_float_config(term, true))
  if not terms.shows_buffer(win, term.bufnr) then
    error("ToggleTerm: the new float was repurposed before attachment", 0)
  end
  term._grid = { vim.o.columns, vim.o.lines, vim.o.cmdheight }
  term.window = win
  -- Horizontal scrolling in the editor must not shift the terminal viewport.
  utils.wo_setlocal(win, "sidescrolloff", 0)

  if opts.winblend then utils.wo_setlocal(win, "winblend", opts.winblend) end
  term:__set_options()
end

---Updates the floating terminal size
---@param term Terminal
function M.update_float(term, resize)
  if not term:is_open() then return end
  local grid = term._grid
  -- Resize events often arrive in bursts for the same dimensions. Explicit
  -- renames and setup refreshes always reapply the window configuration.
  if
    resize
    and grid
    and grid[1] == vim.o.columns
    and grid[2] == vim.o.lines
    and grid[3] == vim.o.cmdheight
  then
    return
  end
  local win, buf = term.window, term.bufnr
  if not win then return end
  local opts = M._get_float_config(term, false)
  if term.window ~= win or term.bufnr ~= buf or not terms.shows_buffer(win, buf) then return end
  api.nvim_win_set_config(win, opts)
  utils.wo_setlocal(win, "winblend", term.float_opts.winblend)
  term._grid = { vim.o.columns, vim.o.lines, vim.o.cmdheight }
end

---Close given terminal's ui
---@param term Terminal
function M.close(term)
  if not M.term_has_open_win(term) then return end
  -- A project tab can be closed while its terminal tab survives. Leave
  -- an editor buffer in the final window instead of closing Neovim.
  if not term:is_float() and fn.winnr("$") == 1 and #api.nvim_list_tabpages() == 1 then
    api.nvim_win_call(term.window, function() vim.cmd("hide enew") end)
  elseif term:is_split() then
    close_split(term)
  elseif term:is_tab() then
    close_tab(term)
  elseif term.window and api.nvim_win_is_valid(term.window) then
    api.nvim_win_close(term.window, true)
  end
end

---Resize a split window
---@param term Terminal
---@param size number?
function M.resize_split(term, size)
  size = M._resolve_size(M.get_size(size, term.direction), term)
  size = config.validate_size("size", size)
  if config.persist_size then persistent[term.direction] = size end
  local current = term.direction == "vertical" and api.nvim_win_get_width(0)
    or api.nvim_win_get_height(0)
  if size == current then return end
  vim.cmd(split_commands[term.direction].resize .. " " .. size)
end

---Determine if a window is a float
---@param window number
function M.is_float(window) return fn.win_gettype(window) == "popup" end

---@param windows TerminalWindow[]
---@return number[] closed terminal IDs in display order
function M.close_windows(windows)
  local terminals, seen = {}, {}
  -- A manual :split can show one buffer twice. Hide both windows, but
  -- record just one ID and run the close hook once for the terminal.
  for _, item in ipairs(windows) do
    local term = terms.get(item.term_id)
    if term and item.buffer == term.bufnr and terms.shows_buffer(item.window, item.buffer) then
      terms.adopt_window(term, item.window)
      if not seen[term.id] then
        seen[term.id] = true
        terminals[#terminals + 1] = term.id
        term:close()
      else
        M.close(term)
      end
    end
  end
  return terminals
end

---Close and save terminals that are currently in view.
---@param windows TerminalWindow[]
function M.close_and_save_terminal_view(windows)
  local snapshot = terms.registration_serial()
  local focused = terms.get_focused_id() or M.get_last_focus()
  local terminals = M.close_windows(windows)
  M.save_terminal_view(terminals, focused, snapshot)
end

---Open terminals that were saved in the last terminal view.
---@return boolean
function M.open_terminal_view(size, direction, empty_layout)
  local opened, previous = false, nil
  local tab = M.scope_tabpage()
  local terminal_view = M.get_terminal_view()
  if not vim.tbl_isempty(terminal_view.terminals) then
    for _, term_id in ipairs(terminal_view.terminals) do
      local term = terms.view_member(terminal_view, term_id)
      if term and (not tab or term.tabpage == tab) then
        -- The initial scan is valid only until the first open. Hooks can
        -- rearrange windows before we reach the next group member.
        -- A global miss also rules out a surviving duplicate in another tab.
        if empty_layout and not tab then term.window = nil end
        if not term:is_open() then term:open(size, direction, previous, nil, empty_layout) end
        empty_layout = false
        previous = term
        opened = true
      end
    end
    local focus_term = terms.view_member(terminal_view, terminal_view.focus_term_id)
    if focus_term and (not tab or focus_term.tabpage == tab) then focus_term:focus() end
    M.save_terminal_view({}, nil)
  end
  return opened
end

return M
