local M = {}
-- The filetype also forms part of the marker embedded in terminal buffer names.
M.FILETYPE = "toggleterm"
-- Dark backgrounds use the percentage directly. On bright backgrounds the
-- ratio reverses its sign so the terminal background gets lighter.
M.shading_amount = -30
M.shading_ratio = -3
-- ui.hl_term appends the terminal ID and the original highlight group name.
M.highlight_group_name_prefix = "ToggleTerm"

return M
