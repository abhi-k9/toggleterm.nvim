-- Defaults and effective configuration shared by commands, terminals and windows.

local colors = require("toggleterm.colors")
local constants = require("toggleterm.constants")

local M = {}

local fmt = string.format

--- @alias ToggleTermHighlights table<string, table<string, string>>

---@alias TerminalDirection "horizontal"|"vertical"|"float"|"tab"
---@alias ScrollPolicy boolean|"always"
---@alias ExitPolicy boolean|"on_success"
---@alias OutputCallback fun(term:Terminal, job:number, data:string[], event:string)
---@alias TerminalCallback fun(term:Terminal)
---@class TerminalCallbacks
---@field on_open? TerminalCallback
---@field on_create? TerminalCallback
---@field on_close? TerminalCallback
---@field on_exit? fun(term:Terminal, job:number, status:integer, event:string)
---@field on_stdout? OutputCallback
---@field on_stderr? OutputCallback

---@class WinbarOpts
---@field name_formatter fun(term: Terminal):string
---@field enabled boolean

--- @class Responsiveness
--- @field horizontal_breakpoint number

--- @class ToggleTermConfig: TerminalCallbacks
--- @field size number|fun(term: Terminal):number
--- @field shade_filetypes string[]
--- @field hide_numbers boolean
--- @field open_mapping? string|string[]
--- @field shade_terminals boolean
--- @field insert_mappings boolean
--- @field terminal_mappings boolean
--- @field start_in_insert boolean
--- @field persist_size boolean
--- @field persist_mode boolean
--- @field scope "global"|"tab"
--- @field close_on_exit ExitPolicy
--- @field env? table<string, string> variables inherited by new terminals
--- @field clear_env boolean
--- @field direction TerminalDirection
--- @field shading_factor number
--- @field shading_ratio number
--- @field shell string|fun():string
--- @field auto_scroll ScrollPolicy
--- @field float_opts table<string, any> floating window geometry, border, blend and title_pos
--- @field highlights ToggleTermHighlights
--- @field winbar WinbarOpts
--- @field autochdir boolean
--- @field responsiveness Responsiveness

---@type ToggleTermConfig
local defaults = {
  highlights = {},
  size = 12,
  shade_filetypes = {},
  hide_numbers = true,
  shade_terminals = true,
  insert_mappings = true,
  terminal_mappings = true,
  start_in_insert = true,
  persist_size = true,
  persist_mode = true,
  scope = "global",
  close_on_exit = true,
  clear_env = false,
  direction = "horizontal",
  shading_factor = constants.shading_amount,
  shading_ratio = constants.shading_ratio,
  shell = vim.o.shell,
  autochdir = false,
  auto_scroll = true,
  winbar = {
    enabled = false,
    name_formatter = function(term) return fmt("%d:%s", term.id, term:_display_name()) end,
  },
  float_opts = {
    winblend = 0,
    title_pos = "left",
  },
  responsiveness = {
    horizontal_breakpoint = 0,
  },
}

-- Never merge a new setup into derived colors or the last user's preferences.
local config = vim.deepcopy(defaults)
local raw_highlights = {}
M.directions = { "float", "horizontal", "tab", "vertical" }

function M.validate_size(key, value)
  if type(value) ~= "number" or value <= 0 or value % 1 ~= 0 then
    error("ToggleTerm: " .. key .. " must be a positive integer", 0)
  end
  return value
end

-- Shared by setup(), Terminal:new() and command entry points. Validate before
-- creating windows, registering jobs or changing bindings.
function M.validate(opts)
  if opts.direction ~= nil and not vim.tbl_contains(M.directions, opts.direction) then
    error("ToggleTerm: invalid direction " .. vim.inspect(opts.direction), 0)
  end
  if opts.scope ~= nil and opts.scope ~= "tab" and opts.scope ~= "global" then
    error("ToggleTerm: scope must be global or tab", 0)
  end
  local scroll = opts.auto_scroll
  if scroll ~= nil and type(scroll) ~= "boolean" and scroll ~= "always" then
    error("ToggleTerm: auto_scroll must be true, false or 'always'", 0)
  end
  local policy = opts.close_on_exit
  if policy ~= nil and type(policy) ~= "boolean" and policy ~= "on_success" then
    error("ToggleTerm: close_on_exit must be true, false or 'on_success'", 0)
  end
  if opts.size ~= nil and type(opts.size) ~= "function" then M.validate_size("size", opts.size) end
  vim.validate("float_opts", opts.float_opts, "table", true)
  if opts.float_opts then
    local blend = opts.float_opts.winblend
    if blend ~= nil and (type(blend) ~= "number" or blend % 1 ~= 0 or blend < 0 or blend > 100) then
      error("ToggleTerm: winblend must be an integer between 0 and 100", 0)
    end
    for _, key in ipairs({ "height", "width" }) do
      local value = opts.float_opts[key]
      if value ~= nil and type(value) ~= "function" then M.validate_size(key, value) end
    end
  end
end

-- Check the complete setup before touching live mappings or windows.
local function validate_setup(conf)
  for key, default in pairs(defaults) do
    if key ~= "close_on_exit" and key ~= "auto_scroll" and type(default) == "boolean" then
      vim.validate(key, conf[key], "boolean")
    end
  end
  vim.validate("shell", conf.shell, { "string", "function" })
  if type(conf.shell) == "string" and not conf.shell:find("%S") then
    error("ToggleTerm: shell must be nonempty", 0)
  end
  vim.validate("highlights", conf.highlights, "table")
  for group, attrs in pairs(conf.highlights) do
    vim.validate("highlight group", group, "string")
    vim.validate(group, attrs, "table")
    vim.validate("gui", attrs.gui, "string", true)
    vim.validate("cterm", attrs.cterm, "string", true)
  end
  vim.validate("env", conf.env, "table", true)
  for _, key in ipairs({ "on_create", "on_open", "on_close", "on_exit", "on_stdout", "on_stderr" }) do
    if conf[key] then vim.validate(key, conf[key], "function") end
  end
  vim.validate("shading_factor", conf.shading_factor, "number")
  vim.validate("shading_ratio", conf.shading_ratio, "number")
  vim.validate("winbar", conf.winbar, "table")
  vim.validate("winbar.enabled", conf.winbar.enabled, "boolean")
  vim.validate("winbar.name_formatter", conf.winbar.name_formatter, "function")
  vim.validate("responsiveness", conf.responsiveness, "table")
  vim.validate("horizontal_breakpoint", conf.responsiveness.horizontal_breakpoint, "number")
  vim.validate("shade_filetypes", conf.shade_filetypes, vim.islist, "list of filetypes")
  for _, ft in ipairs(conf.shade_filetypes) do
    vim.validate("filetype", ft, "string")
  end
  local keys = conf.open_mapping
  if keys then
    if type(keys) == "string" then keys = { keys } end
    vim.validate("open_mapping", keys, vim.islist, "key or list of keys")
    for _, key in ipairs(keys) do
      if type(key) ~= "string" or key == "" then
        error("ToggleTerm: open_mapping must contain nonempty key sequences", 0)
      end
    end
  end
end

---Float groups inherit Normal unless the user supplies attributes for them.
---Apply shading last so the terminal background stays consistent across groups.
---@param conf ToggleTermConfig
---@return ToggleTermHighlights
local function get_highlights(conf, user)
  local defaults = {
    NormalFloat = user.NormalFloat or { link = "Normal" },
    FloatBorder = user.FloatBorder or { link = "Normal" },
    StatusLine = { gui = "NONE" },
    StatusLineNC = { cterm = "italic", gui = "NONE" },
  }
  local overrides = {}

  local terminal_bg
  if conf.shade_terminals then
    local normal_bg = colors.get_hex("Normal", "bg")
    local degree = colors.color_is_bright(normal_bg) and conf.shading_ratio or 1
    terminal_bg = colors.shade_color(normal_bg, conf.shading_factor * degree)
    overrides = {
      Normal = { guibg = terminal_bg },
      SignColumn = { guibg = terminal_bg },
      EndOfBuffer = { guibg = terminal_bg },
      StatusLine = { guibg = terminal_bg },
      StatusLineNC = { guibg = terminal_bg },
      WinBar = { guibg = terminal_bg },
      WinBarNC = { guibg = terminal_bg },
    }
  end

  if conf.winbar.enabled then
    colors.set_hl("WinBarActive", {
      guifg = colors.get_hex("Directory", "fg"),
      guibg = terminal_bg,
      gui = "underline",
    })
    colors.set_hl(
      "WinBarInactive",
      { guifg = colors.get_hex("Comment", "fg"), guibg = terminal_bg }
    )
  end

  return vim.tbl_deep_extend("force", defaults, user, overrides)
end

--- get the full user config or just a specified value
---@param key string?
---@return any
function M.get(key)
  if key then return config[key] end
  return config
end

function M.reset_highlights() config.highlights = get_highlights(config, raw_highlights) end

---@param user_conf? table
---@return ToggleTermConfig
function M.set(user_conf)
  if user_conf == nil then user_conf = {} end
  vim.validate("options", user_conf, "table")
  M.validate(user_conf)
  local next_config = vim.tbl_deep_extend("force", vim.deepcopy(defaults), vim.deepcopy(user_conf))
  if user_conf.shell == nil then next_config.shell = vim.o.shell end
  validate_setup(next_config)
  local user = next_config.highlights
  next_config.highlights = get_highlights(next_config, user)
  raw_highlights, config = user, next_config
  return config
end

-- Field access such as config.direction reads the latest merged table, even
-- if the caller imported this module before setup().
---@return ToggleTermConfig
return setmetatable(M, {
  __index = function(_, k) return config[k] end,
})
