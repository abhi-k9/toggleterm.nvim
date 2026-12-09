local lazy = {}

---Forward field reads and writes to a table-valued module. terminal.lua and
---ui.lua use these proxies to refer to each other during initialization.
---The first field access loads the target. Later calls to require use Lua's cache.
---@param require_path string
---@return table
lazy.require = function(require_path)
  return setmetatable({}, {
    __index = function(_, key) return require(require_path)[key] end,

    __newindex = function(_, key, value) require(require_path)[key] = value end,
  })
end

return lazy
