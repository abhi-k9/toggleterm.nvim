-- Provider-independent selection. Every deferred action targets the exact
-- process shown in the menu, even if a callback reuses its terminal ID.
local registry = require("toggleterm.registry")
local directory = require("toggleterm.directory")
local utils = require("toggleterm.utils")
local ui = require("toggleterm.ui")
local M = {}

---@class TerminalPickerOptions
---@field include_hidden? boolean show helpers
---@field project? string filter by the last known job directory and group by path
---@field manage? boolean show an action menu instead of immediately focusing

local function guard(term, action)
  local channel, buf = term.job_id, term.bufnr
  return function(...)
    if registry.get(term.id, true) ~= term or term.job_id ~= channel or term.bufnr ~= buf then
      return utils.notify("Terminal changed. Reopen :TermSelect to choose a current job.", "warn")
    end
    return action(...)
  end
end

local windows = vim.fn.has("win32") == 1
local function path_key(path)
  if windows then return path:gsub("\\", "/"):lower() end
  return path
end

-- Use a path component boundary so /work/app never includes /work/apple.
-- The tracked path is the last directory known to the plugin. Never query
-- a running shell, which might currently be running an interactive program.
local function entries(opts)
  local items = registry.get_all(opts.include_hidden, registry.scope_tabpage())
  if not opts.project then return items end
  local root = path_key(directory.resolve(opts.project))
  local prefix = root:gsub("/$", "") .. "/"
  local selected = {}
  for _, term in ipairs(items) do
    local path = path_key(term.dir)
    if path == root or vim.startswith(path, prefix) then selected[#selected + 1] = term end
  end
  table.sort(selected, function(a, b)
    if a.dir == b.dir then return a.id < b.id end
    return a.dir < b.dir
  end)
  return selected
end

---Keep rows searchable even with a provider that displays plain text only.
function M.format(term)
  -- Large pickers may request the same label for every keystroke. Hold
  -- one row per live object and recheck each field that contributes to it.
  local shown = term:is_open()
  local name = term:_display_name()
  local memo = term._row
  if
    memo
    and memo.shown == shown
    and memo.name == name
    and memo.id == term.id
    and memo.dir == term.dir
    and memo.hidden == term.hidden
    and memo.cmd == term.cmd
    and memo.exit == term.exit_code
  then
    return memo.text
  end
  local status = term.exit_code ~= nil and ("exit " .. term.exit_code) or "running"
  local kind = term.hidden and "helper" or (term.cmd and "command" or "shell")
  local visibility = shown and "shown" or "hidden"
  local row = ("#%d  %s  [%s, %s, %s]  %s")
    :format(term.id, name, kind, status, visibility, term.dir)
    :gsub("[\r\n\t]", " ")
  term._row = {
    text = row,
    shown = shown,
    name = name,
    id = term.id,
    dir = term.dir,
    hidden = term.hidden,
    cmd = term.cmd,
    exit = term.exit_code,
  }
  return row
end

local function choose(opts, prompt, action)
  local items = entries(opts)
  if #items == 0 then
    local where = opts.project and (" under " .. opts.project) or " in this scope"
    return utils.notify("No terminals" .. where .. ". Use :TermNew to start a shell.", "info")
  end
  -- One snapshot per menu. Store channel identities instead of allocating
  -- callback closures for every row, including rows that are never selected.
  local channels = {}
  for _, item in ipairs(items) do
    channels[item] = item.job_id
  end
  vim.ui.select(items, { prompt = prompt, format_item = M.format }, function(item, index)
    item = item or items[index]
    if not item then return end
    if registry.get(item.id, true) ~= item or channels[item] ~= item.job_id then
      return utils.notify("Terminal changed. Reopen :TermSelect to choose a current job.", "warn")
    end
    action(item)
  end)
end

local function rename(term, name)
  local apply = guard(term, function(value)
    if not value or vim.trim(value) == "" then return end
    term.display_name = value
    if term:is_float() and term:is_open() then ui.update_float(term) end
  end)
  if name and name ~= "" then return apply(name) end
  vim.ui.input(
    { prompt = "Name for terminal #" .. term.id .. ": ", default = term.display_name },
    apply
  )
end

function M.rename(id, name)
  if not id or id == 0 then
    return choose(
      { include_hidden = true },
      "Rename terminal",
      function(term) rename(term, name) end
    )
  end
  local term = registry.get(id, true)
  if not term then
    return utils.notify("No terminal #" .. id .. ". Use :TermSelect! to list jobs.", "warn")
  end
  rename(term, name)
end

local function manage(term, focus)
  local options = { "Focus", "Rename" }
  if term:is_open() then options[#options + 1] = "Hide window" end
  if term.exit_code ~= nil then options[#options + 1] = "Restart..." end
  vim.ui.select(
    options,
    { prompt = M.format(term) },
    guard(term, function(choice)
      if choice == "Focus" then
        focus()
      elseif choice == "Rename" then
        rename(term)
      elseif choice == "Hide window" then
        term:close()
      elseif choice == "Restart..." then
        vim.ui.select(
          { "Cancel", "Restart" },
          { prompt = "Replace retained output for #" .. term.id .. "?" },
          guard(term, function(answer)
            if answer == "Restart" then term:restart() end
          end)
        )
      end
    end)
  )
end

---@param opts? TerminalPickerOptions
function M.select(opts)
  opts = opts or {}
  choose(
    opts,
    opts.manage and "Manage terminal" or "Focus terminal  (:TermManage for actions)",
    function(term)
      local function focus() term:open(nil, nil, nil, opts.project ~= nil) end
      if opts.manage then
        manage(term, focus)
      else
        focus()
      end
    end
  )
end

return M
