-- Shared adapters for editor APIs, selection marks, keymaps and Git paths.

local M = {}

local fn, api = vim.fn, vim.api
local levels = vim.log.levels

---@alias error_types 'error' | 'info' | 'warn'
---Inform a user about something
---@param msg string
---@param level? error_types
function M.notify(msg, level)
  level = levels[(level or "info"):upper()]
  vim.schedule(function() vim.notify(msg, level, { title = "Toggleterm" }) end)
end

-- nvim_win_call() can change the current window without chdir(). Ask
-- explicitly for that window and tab so :lcd and :tcd still apply.
function M.cwd() return fn.getcwd(0, 0) end

---@private
---Ask Git for the current file's worktree root. Special buffers use the editor's
---working directory. A missing Git binary or a directory outside Git yields nil.
---@return string|nil
function M.git_dir()
  if fn.executable("git") ~= 1 then return end
  local file = api.nvim_buf_get_name(0)
  local path = vim.bo.buftype == "" and file ~= "" and vim.fs.dirname(file) or M.cwd()
  local output = fn.systemlist({ "git", "-C", path, "rev-parse", "--show-toplevel" })
  if vim.v.shell_error == 0 then return output[1] end
end

-- Every mapping we install has a stable description and RHS. A user's
-- replacement survives a later setup() that disables or moves the binding.
function M.map_toggle(mode, keys, rhs, buf)
  local desc = "ToggleTerm: toggle terminal"
  local maps = buf and api.nvim_buf_get_keymap(buf, mode) or api.nvim_get_keymap(mode)
  for _, map in ipairs(maps) do
    if map.desc == desc and map.rhs == rhs then vim.keymap.del(mode, map.lhs, { buffer = buf }) end
  end
  for _, key in ipairs(type(keys) == "table" and keys or { keys }) do
    if key then vim.keymap.set(mode, key, rhs, { buffer = buf, desc = desc, silent = true }) end
  end
end

local motion_types = { char = "v", line = "V", block = "\022" }

---Read a visual selection, operator motion or explicit Ex range. Neovim
---interprets the byte positions, display cells and exclusive end correctly.
---@param kind string
---@param args table user command arguments including optional line1/line2
---@return string[]
function M.get_selection(kind, args)
  if kind == "single_line" then return { api.nvim_get_current_line() } end
  local visual = kind == "visual_lines" or kind == "visual_selection"
  if not visual and not motion_types[kind] then error("Unknown selection type " .. kind) end
  -- A Lua mapping may still be in visual mode. Commit its marks first.
  if visual and fn.mode():match("^[vV\022]") then vim.cmd("normal! \027") end
  local first = fn.getpos(visual and "'<" or "'[")
  local last = fn.getpos(visual and "'>" or "']")
  if visual and (args.range or 0) > 0 then
    -- Ex passes only line numbers. Use columns only for matching visual marks.
    if kind == "visual_lines" or first[2] ~= args.line1 or last[2] ~= args.line2 then
      return api.nvim_buf_get_lines(0, args.line1 - 1, args.line2, false)
    end
  end
  if first[2] == 0 or last[2] == 0 then return {} end
  local mode = motion_types[kind] or (kind == "visual_lines" and "V" or fn.visualmode())
  if mode == "" then mode = "v" end
  return fn.getregion(
    first,
    last,
    { type = mode, exclusive = visual and vim.o.selection == "exclusive" }
  )
end

--- Sets a local window option, like `:setlocal`
---@param win number
---@param option string
---@param value any
function M.wo_setlocal(win, option, value)
  api.nvim_set_option_value(option, value, { scope = "local", win = win })
end

return M
