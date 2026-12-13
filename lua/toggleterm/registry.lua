-- Registry entries outlive their windows. IDs are unique across the editor,
-- while a view, its focus and its origin belong to one navigation scope.
local api = vim.api
local config = require("toggleterm.config")
local M = {}
local global_state = {}
---@type table<number, Terminal>
local terminals = {}
-- IDs can be reused after a wipe. A registration survives restart but ends
-- on removal. Store numbers in tab variables so history never pins a job.
local serial, registered = 0, {}
-- Keep negative lookups outside the object. Callers can inspect the last
-- window handle after hiding a terminal, including during background writes.
local missing_window = {}
-- Cache only ordering. Visibility, tab ownership, names and process state
-- can change without a registration. Never hand the cached list to a caller.
local ordered

function M.scope_tabpage()
  if config.scope ~= "tab" then return nil end
  local owner = vim.t.toggleterm_owner
  if owner and api.nvim_tabpage_is_valid(owner) then return owner end
  return api.nvim_get_current_tabpage()
end

-- Neovim releases the tab variables when the tab closes.
local function state()
  local tab = M.scope_tabpage()
  return tab and vim.t[tab] or global_state
end

function M.set_last_focus(id)
  local scope = state()
  scope.toggleterm_last_focus = id
  scope.toggleterm_last_registration = registered[id]
end

function M.get_last_focus()
  local scope = state()
  local id = scope.toggleterm_last_focus
  if registered[id] and registered[id] == scope.toggleterm_last_registration then return id end
end
function M.set_origin_window() state().toggleterm_origin = api.nvim_get_current_win() end
function M.get_origin_window() return state().toggleterm_origin end

function M.update_origin_window(term_window)
  if term_window ~= api.nvim_get_current_win() then M.set_origin_window() end
end

---@class TerminalView
---@field terminals number[]
---@field focus_term_id? number
---@field serial? number

function M.registration_serial() return serial end

function M.save_terminal_view(ids, focus, snapshot)
  state().toggleterm_view = { terminals = ids, focus_term_id = focus, serial = snapshot or serial }
end

---@return TerminalView
function M.get_terminal_view() return state().toggleterm_view or { terminals = {} } end

-- A reused editor split can have a perfectly valid handle and a different buffer.
function M.owns_window(term)
  if not term.window then return false end
  if api.nvim_win_is_valid(term.window) then
    return api.nvim_win_get_buf(term.window) == term.bufnr
  end
  -- Closing the tracked split while a duplicate is current doesn't fire
  -- BufEnter for the survivor. Recover once per lost handle. Cache a miss
  -- too, so subsequent output from a hidden shell never scans windows.
  if missing_window[term.id] == term.window then return false end
  if term.bufnr and api.nvim_buf_is_valid(term.bufnr) and terminals[term.id] == term then
    local survivor = vim.fn.win_findbuf(term.bufnr)[1]
    if survivor then
      term.window = survivor
      return true
    end
    missing_window[term.id] = term.window
  end
  return false
end

---IDs may have holes after a wipe. Reserve a number only at process startup.
---@return integer
function M.next_id()
  local id = 1
  while terminals[id] do
    id = id + 1
  end
  return id
end

function M.add(term)
  if terminals[term.id] and terminals[term.id] ~= term then term.id = M.next_id() end
  if terminals[term.id] ~= term then
    serial = serial + 1
    registered[term.id] = serial
    ordered = nil
    terminals[term.id] = term
  end
end

function M.remove(term)
  if terminals[term.id] == term then
    registered[term.id] = nil
    missing_window[term.id] = nil
    ordered = nil
    terminals[term.id] = nil
  end
end

---@param id? integer
---@param include_hidden? boolean
---@return Terminal?
function M.get(id, include_hidden)
  local term = terminals[id]
  if term and (include_hidden or not term.hidden) then return term end
  return nil
end

-- Recheck each member as it opens. An earlier on_open hook can replace a
-- later member of the saved group, including the intended focus target.
---@param view TerminalView
---@param id? number
---@return Terminal?
function M.view_member(view, id)
  if id and registered[id] and registered[id] <= (view.serial or 0) then return M.get(id) end
end

-- Adopt jobs from a closed tab on the first scoped lookup. This also handles
-- a lookup in a TabEnter callback before a scheduled TabClosed handler could run.
local function in_scope(term, tab)
  if not tab then return true end
  if not term.tabpage or not api.nvim_tabpage_is_valid(term.tabpage) then
    term.tabpage = M.owns_window(term) and api.nvim_win_get_tabpage(term.window)
      or M.scope_tabpage()
  end
  return term.tabpage == tab
end

function M.get_last_focused()
  local term = M.get(M.get_last_focus())
  if term and in_scope(term, M.scope_tabpage()) then return term end
end

function M.get_focused_id()
  local term = terminals[vim.b.toggle_number]
  if term and term:is_focused() then return term.id end
end

---@param predicate fun(term:Terminal):boolean
---@return Terminal?
function M.find(predicate)
  vim.validate("predicate", predicate, "function")
  for _, term in pairs(terminals) do
    if predicate(term) then return term end
  end
end

---@param include_hidden? boolean
---@param tab? number owning tabpage handle, or nil for all tabs
---@return Terminal[]
function M.get_all(include_hidden, tab)
  if not ordered then
    ordered = vim.tbl_values(terminals)
    table.sort(ordered, function(a, b) return a.id < b.id end)
  end
  local result = {}
  for _, term in ipairs(ordered) do
    if (include_hidden or not term.hidden) and (not tab or in_scope(term, tab)) then
      result[#result + 1] = term
    end
  end
  return result
end

-- Unnumbered sends need only the lowest eligible ID. Retained output is
-- navigable, but a completed job cannot accept input.
---@param position? integer
---@param running_only? boolean
---@return integer?
function M.get_toggled_id(position, running_only)
  local tab = M.scope_tabpage()
  if position and position ~= 1 then
    local term = M.get_all(false, tab)[position]
    return term and term.id
  end
  local first
  for id, term in pairs(terminals) do
    if
      not term.hidden
      and in_scope(term, tab)
      and (not running_only or term.exit_code == nil)
      and (not first or id < first)
    then
      first = id
    end
  end
  return first
end

return M
