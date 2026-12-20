-- Translate colorscheme values and user highlight options into Neovim highlight groups.

local api = vim.api
local M = {}

---Convert a hex color to an rgb color
---@param color string
---@return number
---@return number
---@return number
local function to_rgb(color)
  return tonumber(color:sub(2, 3), 16), tonumber(color:sub(4, 5), 16), tonumber(color:sub(6), 16)
end

---Scale and clamp each RGB channel, including for factors below -100%.
---@param color string
---@param percent number
---@return string
function M.shade_color(color, percent)
  local r, g, b = to_rgb(color)
  if not r or not g or not b then return "NONE" end
  local function scale(channel)
    return math.max(0, math.min(255, math.floor(channel * (100 + percent) / 100)))
  end
  return string.format("#%02x%02x%02x", scale(r), scale(g), scale(b))
end

---Classify the background so config.lua can choose the direction of shading.
function M.color_is_bright(hex)
  if not hex then return false end
  local r, g, b = to_rgb(hex)
  if not r or not g or not b then return false end
  -- Counting the perceptive luminance - human eye favors green color
  local luminance = (0.299 * r + 0.587 * g + 0.114 * b) / 255
  return luminance > 0.5
end

--- Get hex color
---@param name string highlight group name
---@param attr string attr name 'bg', 'fg'
---@return string
function M.get_hex(name, attr)
  local hl = api.nvim_get_hl(0, { name = name, link = false, create = false })
  local key = ({ foreground = "fg", background = "bg" })[attr] or attr
  local color = hl[key]
  return color and string.format("#%06x", color) or "NONE"
end

-- nvim_set_hl takes individual style flags. GUI flags live on the highlight
-- itself, while cterm styles occupy a nested table.
local function convert_attributes(result, key, value)
  local target = result
  if key == "cterm" then
    result.cterm = {}
    target = result.cterm
  end
  for flag in value:gmatch("[^,%s]+") do
    target[flag] = true
  end
end

local function convert_options(opts)
  local keys = {
    gui = true,
    guifg = "foreground",
    guibg = "background",
    guisp = "sp",
    cterm = "cterm",
    ctermfg = "ctermfg",
    ctermbg = "ctermbg",
    link = "link",
  }
  local result = {}
  for key, value in pairs(opts) do
    if keys[key] then
      if key == "gui" or key == "cterm" then
        if value ~= "NONE" then convert_attributes(result, key, value) end
      else
        result[keys[key]] = value
      end
    end
  end
  return result
end

function M.set_hl(name, opts) api.nvim_set_hl(0, name, convert_options(opts)) end

return M
