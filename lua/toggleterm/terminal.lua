-- Terminal objects tie a plugin ID to a Neovim job, its buffer and its current
-- window. The buffer and job can survive many window open/close cycles.

local M = {}

local ui = require("toggleterm.ui")
local config = require("toggleterm.config")
local utils = require("toggleterm.utils")
local constants = require("toggleterm.constants")
local registry = require("toggleterm.registry")
local directory = require("toggleterm.directory")
local job = require("toggleterm.job")

local api = vim.api
local fn = vim.fn

local mode = {
  INSERT = "i",
  NORMAL = "n",
  UNSUPPORTED = "?",
}

local AUGROUP = api.nvim_create_augroup("ToggleTermBuffer", { clear = true })

local is_windows = fn.has("win32") == 1

---@alias Mode "n" | "i" | "?"

--- @class TerminalState
--- @field mode Mode

--- @class TermCreateArgs: TerminalCallbacks
--- @field env? table<string, string> variables passed to the terminal process
--- @field clear_env? boolean start with a clean job environment
--- @field newline_chr? string line ending appended when writing to the job
--- @field cmd? string|string[]|fun():string|string[] a custom command to run
--- @field direction? TerminalDirection the layout style for the terminal
--- @field id number?
--- @field highlights table<string, table<string, string>>?
--- @field dir string? the directory for the terminal
--- @field count number? the count that triggers that specific terminal
--- @field display_name string?
--- @field hidden boolean? omit this terminal from the default picker and navigation
--- @field close_on_exit? ExitPolicy true closes on any exit, "on_success" only on status zero
--- @field auto_scroll ScrollPolicy? follow from the last row or force every output batch
--- @field float_opts table<string, any>?

--- @class Terminal: TermCreateArgs
--- @field newline_chr string
--- @field direction TerminalDirection
--- @field id number
--- @field tabpage? number owning tabpage handle assigned when opened or spawned
--- @field bufnr? number Neovim buffer holding the terminal output
--- @field window? number last window handle (use is_open() to check ownership)
--- @field exit_code integer? exit status once the job finishes
--- @field job_id? number channel returned by jobstart()
--- @field name? string resolved command for display
--- @field _shell string dialect used by the running process
--- @field _resolved_dir? string last literal directory, retained across shutdown
--- @field _newline? string explicit newline override
--- @field __state TerminalState
--- @field _float_overrides table
--- @field _stopping? boolean suppress callbacks during deliberate teardown
--- @field _closing? boolean
--- @field _origin? number invoking editor window
--- @field _row? table last rendered picker label
--- @field _grid? integer[] last applied editor dimensions
--- @field _numbers? table original number options for the current terminal window
--- @field _highlights? table cached highlight groups for this terminal
local Terminal = {}

-- Preserve the public lookup API while keeping window code independent of
-- this module. Both layers share the same registry.
M.next_id = registry.next_id
M.get_toggled_id = registry.get_toggled_id
M.get_focused_id = registry.get_focused_id
M.get_last_focused = registry.get_last_focused
M.get = registry.get
M.get_all = registry.get_all
M.find = registry.find

local function setup_buffer_mappings(bufnr)
  utils.map_toggle(
    "t",
    config.terminal_mappings and config.open_mapping,
    "<Cmd>ToggleTerm<CR>",
    bufnr
  )
end

local function attach_buffer(term)
  term:__set_ft_options()
  vim.b[term.bufnr].toggle_number = term.id
  -- Retained output remains addressable until its buffer is actually wiped.
  api.nvim_create_autocmd("BufWipeout", {
    buffer = term.bufnr,
    group = AUGROUP,
    callback = function(event)
      if term.bufnr ~= event.buf or registry.get(term.id, true) ~= term then return end
      registry.remove(term)
      job.on_wipe(term)
    end,
  })
  setup_buffer_mappings(term.bufnr)
end

---Create a new terminal object
---@param term TermCreateArgs?
---@return Terminal
function Terminal:new(term)
  term = term or {}
  ---@cast term Terminal
  -- Counted commands reuse the registered object, including its running job.
  local id = term.count or term.id
  config.validate(term)
  if id ~= nil then config.validate_size("id", id) end
  local existing = M.get(id, true)
  if existing then return existing end
  local conf = config.get()
  self.__index = self
  term._newline = term.newline_chr
  term.direction = term.direction or conf.direction
  term.id = id or M.next_id()
  term._float_overrides = vim.deepcopy(term.float_opts or {})
  term.float_opts = vim.tbl_deep_extend("keep", term.float_opts or {}, conf.float_opts)
  -- Inherit only omitted options so a per-terminal false can override a true default.
  for _, key in ipairs({
    "clear_env",
    "auto_scroll",
    "env",
    "on_create",
    "on_open",
    "on_close",
    "on_stdout",
    "on_stderr",
    "on_exit",
  }) do
    if term[key] == nil then term[key] = conf[key] end
  end
  term.hidden = term.hidden or false
  term.__state = { mode = "?" }
  if term.close_on_exit == nil then term.close_on_exit = conf.close_on_exit end
  -- Registration happens at spawn time. Two unspawned objects can request the same ID.
  return setmetatable(term, self)
end

function Terminal:is_float() return self.direction == "float" end

function Terminal:is_split() return self.direction == "vertical" or self.direction == "horizontal" end

function Terminal:is_tab() return self.direction == "tab" end

function Terminal:resize(size)
  if self:is_split() and self:is_open() then
    api.nvim_win_call(self.window, function() ui.resize_split(self, size) end)
  end
end

function Terminal:is_open() return ui.term_has_open_win(self) end

function Terminal:__restore_mode() self:set_mode(self.__state.mode) end

--- Set the terminal's mode
---@param m Mode
function Terminal:set_mode(m)
  local command
  if m == mode.NORMAL then
    command = "stopinsert"
  elseif m == mode.INSERT or (m == mode.UNSUPPORTED and config.start_in_insert) then
    command = "startinsert"
  end
  if command then
    -- BufEnter can run during a window switch. Recheck focus when Neovim is ready
    -- to apply the mode, since another window may have become current meanwhile.
    local buf, win = self.bufnr, self.window
    vim.schedule(function()
      if
        self.bufnr == buf
        and self.window == win
        and self:is_focused()
        and self.exit_code == nil
      then
        vim.cmd(command)
      end
    end)
  end
end

function Terminal:persist_mode()
  local raw_mode = api.nvim_get_mode().mode
  local m = "?"
  if raw_mode:match("nt") then -- nt is normal mode in the terminal
    m = mode.NORMAL
  elseif raw_mode:match("t") then -- t is insert mode in the terminal
    m = mode.INSERT
  end
  self.__state.mode = m
end

function Terminal:_display_name() return self.display_name or self.name or "terminal" end

---Hide the window and keep the buffer and running job available for reopening.
function Terminal:close()
  -- Closing a float raises WinLeave, which can synchronously call close again.
  if self._closing or not self:is_open() then return end
  local buf, win = self.bufnr, self.window
  self._closing = true
  local ok, err = pcall(function()
    if self.on_close then self:on_close() end
    if self.bufnr ~= buf or self.window ~= win or not registry.shows_buffer(win, buf) then
      return
    end
    local focused = self:is_focused()
    ui.close(self)
    if focused then
      -- WinLeave can close a float during the next terminal's BufEnter.
      -- A queued stopinsert would then cancel input in the new terminal.
      if api.nvim_get_current_buf() == buf then ui.stopinsert() end
      ui.update_origin_window(win)
    end
  end)
  self._closing = nil
  if not ok then error(err, 0) end
end

---Close the window, wipe its buffer and release the ID.
function Terminal:shutdown()
  local buf = self.bufnr
  self:close()
  -- A close hook can replace the job on this same Lua object.
  if self.bufnr ~= buf or registry.get(self.id, true) ~= self then return end
  job.before_wipe(self)
  -- Polling a channel can run other callbacks. A new job keeps its buffer.
  if self.bufnr ~= buf or registry.get(self.id, true) ~= self then return end
  ui.delete_buf(self)
  registry.remove(self)
end

---Stage the new PTY before releasing the old log. A failing command
---resolver, jobstart or buffer attachment leaves the original job selectable.
function Terminal:restart()
  if self.exit_code == nil then
    error("ToggleTerm: only exited jobs can restart. Use :TermNew for another shell.", 0)
  end
  if registry.get(self.id, true) ~= self then
    error("ToggleTerm: this terminal has been removed", 0)
  end
  local original = self.bufnr
  directory.resolve(self.dir, true)
  local command, shell = job.prepare(self)
  if self.bufnr ~= original or registry.get(self.id, true) ~= self then
    error("ToggleTerm: terminal changed while resolving the restart command", 0)
  end
  local visible = self:is_open()
  local old = {
    bufnr = self.bufnr,
    job_id = self.job_id,
    exit_code = self.exit_code,
    name = self.name,
    _shell = self._shell,
    newline_chr = self.newline_chr,
  }
  local buf = ui.create_buf()
  self.bufnr = buf
  local ok, err = pcall(function()
    job.start(self, command, shell)
    attach_buffer(self)
    if visible then
      if
        not api.nvim_win_is_valid(self.window) or api.nvim_win_get_buf(self.window) ~= old.bufnr
      then
        error("ToggleTerm: the output window changed during restart")
      end
      api.nvim_win_set_buf(self.window, buf)
      ui.start_following(self, buf)
    else
      -- The previous window belonged to the old log.
      self.window = nil
    end
  end)
  if not ok then
    local failed_job = self.job_id
    for key, value in pairs(old) do
      self[key] = value
    end
    job.discard_start(buf, failed_job)
    error(err, 0)
  end
  if api.nvim_buf_is_valid(old.bufnr) then api.nvim_buf_delete(old.bufnr, { force = true }) end
  if self.on_create then self:on_create() end
  if visible and self.bufnr == buf and self:is_open() then
    self:__set_win_options()
    ui.set_winbar(self)
    ui.hl_term(self)
    if self.on_open then self:on_open() end
  end
  return self
end

function Terminal:scroll_bottom()
  if self:is_open() then api.nvim_win_call(self.window, ui.scroll_to_bottom) end
end

function Terminal:is_focused() return self:is_open() and self.window == api.nvim_get_current_win() end

function Terminal:focus()
  if ui.term_has_open_win(self) then api.nvim_set_current_win(self.window) end
end

---Write to the job without changing window focus.
---@param cmd string|string[]
function Terminal:write(cmd)
  job.write(self, cmd)
  self:scroll_bottom()
end

---Send a command to a running terminal
---@param cmd string|string[]
---@param go_back boolean? whether or not to return to original window
---@param origin? number exact window that invoked TermExec
function Terminal:send(cmd, go_back, origin)
  self:write(cmd)
  if go_back and self:is_focused() then
    if origin then
      if origin ~= self.window and api.nvim_win_is_valid(origin) then
        api.nvim_set_current_win(origin)
        ui.stopinsert()
      end
    else
      ui.goto_previous()
      ui.stopinsert()
    end
  elseif not go_back and not self:is_focused() then
    self:focus()
  end
end

function Terminal:clear()
  local clear = is_windows and "cls" or "clear"
  self:send(clear)
end

---Update the directory of an already opened terminal
---@param dir string
function Terminal:change_dir(dir, go_back)
  dir = directory.resolve(dir, dir == self._resolved_dir)
  if self.dir == dir then return end
  self:send(job.change_dir(dir, self._shell), go_back)
  self.dir, self._resolved_dir = dir, dir
end

---Update the direction of an already opened terminal
---@param direction string
function Terminal:change_direction(direction)
  config.validate({ direction = direction })
  if self.direction == direction then return end
  local visible = self:is_open()
  if visible then self:close() end
  self.direction = direction
  if visible then self:open() end
end

-- Session restoration may recreate a marked terminal before we see its job.
function Terminal:__resurrect()
  self._shell = vim.o.shell
  self.newline_chr = job.newline(self._shell)
  registry.add(self)
  attach_buffer(self)
  -- The session started this job, so jobstart callbacks are unavailable.
  api.nvim_create_autocmd("TermClose", {
    buffer = self.bufnr,
    group = AUGROUP,
    once = true,
    callback = function(ev)
      if self.bufnr == ev.buf and registry.get(self.id, true) == self then
        self.exit_code = vim.v.event.status
      end
    end,
  })
  if self:is_split() then ui.resize_split(self) end
  self:refresh()
end

---Reapply window and mapping preferences without restarting a live process.
function Terminal:refresh()
  self.float_opts = vim.tbl_deep_extend("keep", self._float_overrides, config.float_opts)
  setup_buffer_mappings(self.bufnr)
  if not self:is_open() then return end
  self:__set_win_options()
  ui.hl_term(self)
  ui.set_winbar(self)
  if self:is_float() then ui.update_float(self) end
end

function Terminal:__set_ft_options()
  local buf = vim.bo[self.bufnr]
  -- Avoid rerunning every FileType hook during repeated hide/show cycles.
  if buf.filetype ~= constants.FILETYPE then buf.filetype = constants.FILETYPE end
  if buf.buflisted then buf.buflisted = false end
end

function Terminal:__set_win_options()
  if self:is_split() then
    local field = self.direction == "vertical" and "winfixwidth" or "winfixheight"
    utils.wo_setlocal(self.window, field, true)
  end

  if config.hide_numbers then
    -- Preserve window-local preferences for a later setup({hide_numbers=false}).
    if not self._numbers or self._numbers.window ~= self.window then
      local opts = { win = self.window }
      self._numbers = {
        window = self.window,
        number = api.nvim_get_option_value("number", opts),
        relativenumber = api.nvim_get_option_value("relativenumber", opts),
      }
    end
    utils.wo_setlocal(self.window, "number", false)
    utils.wo_setlocal(self.window, "relativenumber", false)
  elseif self._numbers and self._numbers.window == self.window then
    utils.wo_setlocal(self.window, "number", self._numbers.number)
    utils.wo_setlocal(self.window, "relativenumber", self._numbers.relativenumber)
    self._numbers = nil
  end
end

function Terminal:__set_options()
  local win, buf = self.window, self.bufnr
  self:__set_ft_options()
  -- FileType and BufEnter hooks may have installed an editor buffer.
  if self.window ~= win or self.bufnr ~= buf or not registry.shows_buffer(win, buf) then
    error("ToggleTerm: terminal window changed during attachment", 0)
  end
  self:__set_win_options()
  vim.b[self.bufnr].toggle_number = self.id
end

-- Only clean up resources allocated for this attempt. In particular, never
-- wipe an existing job when reattaching it to a window fails.
-- A layout requests a window. Without one, spawning an existing job is a no-op.
local function start(term, layout)
  local fresh = not term.bufnr or not api.nvim_buf_is_valid(term.bufnr)
  if not layout and not fresh then return term.job_id end
  -- Group restoration can clear a stale handle before reopening a view.
  -- Keep its saved reading position, just as for an individual reopen.
  local first_view = fresh or (not term.window and not layout.empty_layout)
  term.window = nil
  if layout and layout.direction then term.direction = layout.direction end
  local origin = api.nvim_get_current_win()
  local cwd = config.autochdir and not fresh and utils.cwd() or nil
  local command, shell
  if fresh then
    term.dir = directory.resolve(term.dir, term.dir == term._resolved_dir)
    term._resolved_dir = term.dir
    local original = term.bufnr
    command, shell = job.prepare(term)
    if term.bufnr ~= original then error("ToggleTerm: terminal changed during startup", 0) end
    term.bufnr = ui.create_buf()
  end
  local buf = term.bufnr
  local owner = ui.scope_tabpage() or api.nvim_get_current_tabpage()
  if layout or not term.tabpage or not api.nvim_tabpage_is_valid(term.tabpage) then
    term.tabpage = owner
  end
  local ok, err = pcall(function()
    if layout then
      term._origin = origin
      ui.set_origin_window()
      if term:is_split() then
        -- Fresh launches can run a user command resolver or BufNew hook
        -- that changes the layout after an earlier search.
        ui.open_split(layout.size, term, layout.previous, layout.empty_layout and not fresh)
      elseif term:is_tab() then
        ui.open_tab(term)
      else
        ui.open_float(term)
      end
    end
    if term.bufnr ~= buf then error("ToggleTerm: terminal changed during startup", 0) end
    if fresh then
      job.start(term, command, shell)
      attach_buffer(term)
    elseif
      not layout.keep_dir
      and config.autochdir
      and term.dir ~= cwd
      and term.exit_code == nil
      and not term.cmd
    then
      term:change_dir(cwd)
    end
    if layout and first_view then ui.start_following(term, buf) end
  end)
  if not ok then
    if layout and term.window ~= origin and registry.shows_buffer(term.window, buf) then
      api.nvim_win_close(term.window, true)
    end
    if fresh and term.bufnr == buf then
      registry.remove(term)
      job.discard_start(buf, term.job_id)
      term.bufnr, term.job_id = nil, nil
    end
    if api.nvim_win_is_valid(origin) then api.nvim_set_current_win(origin) end
    error(err, 0)
  end
  -- Return the original channel to callers that intend to write. A hook
  -- can shut down the job and spawn another on the very same Lua object.
  local channel = term.job_id
  if fresh and term.on_create then term:on_create() end
  if not layout or term.bufnr ~= buf or not term:is_open() then return channel end
  ui.hl_term(term)
  ui.set_winbar(term)
  if not term.hidden then ui.set_last_focus(term.id) end
  if fresh and config.start_in_insert and term:is_focused() then term:set_mode(mode.INSERT) end
  if term.on_open then term:on_open() end
  return channel
end

---Start a job without displaying it. Repeated calls leave a live job alone.
function Terminal:spawn() start(self) end

-- TermExec must not focus an already visible window before deciding whether
-- to return to the caller. Keep the channel guard internal to this path.
---@param term Terminal
---@param opts ExecOptions
function M.prepare_input(term, opts)
  local layout
  if opts.open ~= false then
    if term:is_open() then return end
    layout = { size = opts.size, direction = opts.direction }
  end
  local channel = start(term, layout)
  if channel ~= term.job_id then
    error("ToggleTerm: terminal changed before input could be sent", 0)
  end
end

---Open a terminal window or focus its existing window.
---@param size? number
---@param direction? TerminalDirection
---@param previous? Terminal preceding split during group restoration
---@param keep_dir? boolean preserve cwd when selecting across projects
---@param empty_layout? boolean internal hint for the first restored split
function Terminal:open(size, direction, previous, keep_dir, empty_layout)
  if size ~= nil or direction ~= nil then
    config.validate({ size = size, direction = direction })
  end
  if self:is_open() then return self:focus() end
  start(self, {
    size = size,
    direction = direction,
    previous = previous,
    keep_dir = keep_dir,
    empty_layout = empty_layout,
  })
end

---Open if closed and close if opened
---@param size number?
---@param direction string?
function Terminal:toggle(size, direction)
  if self:is_open() then
    self:close()
  else
    self:open(size, direction)
  end
  return self
end

---Read a marked session buffer name and look up the terminal if registered.
--- @param name string?
--- @return number?
--- @return Terminal?
function M.identify(name)
  if not name then
    local buf = api.nvim_get_current_buf()
    local id = vim.b[buf].toggle_number
    local term = M.get(id, true)
    if term and term.bufnr == buf then return id, term end
    return nil, nil
  end
  local id = tonumber(name:match("#toggleterm#(%d+)$") or name:match("::toggleterm::(%d+)$") or "")
  return id, M.get(id, true)
end

---get existing terminal or create an empty term table
---@param num number?
---@param dir string?
---@param direction string?
---@param name string?
---@return Terminal
---@return boolean
function M.get_or_create_term(num, dir, direction, name)
  local term = M.get(num, true)
  if term then
    -- A supplied directory must be valid even when reusing a shell.
    -- Only change_dir may redirect it. Fresh jobs resolve once in start().
    if dir ~= nil then directory.resolve(dir, dir == term._resolved_dir) end
    return term, false
  end
  return Terminal:new({ id = num, dir = dir, direction = direction, display_name = name }), true
end

M.Terminal = Terminal
M.mode = mode

return M
