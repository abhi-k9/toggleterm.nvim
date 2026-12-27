-- A raw PTY records exactly what an interactive program receives. Have the
-- same process switch paste mode between requests, without a shell change.
local api, fn = vim.api, vim.fn
local toggle = require("toggleterm")
local Terminal = require("toggleterm.terminal").Terminal
local receiver = [[
import os, tty
tty.setraw(0)
for mode in [b'h', b'l']:
    os.write(1, b'\x1b[?2004' + mode + b'ready-' + mode + b'\r\n')
    data = b''
    while not data.endswith(b'\r'):
        data += os.read(0, 4096)
    os.write(1, data.hex().encode() + b'\r\n')
]]

local function received(t, bytes)
  local hex = bytes:gsub(".", function(c) return ("%02x"):format(c:byte()) end)
  assert.is_true(
    vim.wait(3000, function()
      local text = table.concat(api.nvim_buf_get_lines(t.bufnr, 0, -1, false))
      return text:find(hex, 1, true) ~= nil
    end),
    vim.inspect(api.nvim_buf_get_lines(t.bufnr, 0, -1, false))
  )
end

describe("Opt-in terminal paste", function()
  before_each(function() toggle.setup({ start_in_insert = false }) end)
  after_each(function()
    require("tests.helpers").reset_terminals()
    vim.cmd("enew!")
  end)

  local function start()
    local t = Terminal:new({
      id = 3,
      cmd = { "python3", "-c", receiver },
      close_on_exit = false,
      newline_chr = "\r",
    })
    t:spawn()
    return t
  end

  local function ready(t, mode)
    assert.is_true(
      vim.wait(
        3000,
        function()
          return table.concat(api.nvim_buf_get_lines(t.bufnr, 0, -1, false)):find("ready%-" .. mode)
            ~= nil
        end
      )
    )
  end

  it("uses the live PTY mode, keeping trailing blanks inside and submission outside", function()
    local t = start()
    local opts = { id = t.id, open = false, bracketed_paste = true }
    ready(t, "h")
    toggle.exec("if x:\r\n    y()\n\nz\n", opts)
    received(t, "\027[200~if x:\n    y()\n\nz\n\027[201~\r")
    ready(t, "l")
    local filter = vim.o.termpastefilter
    vim.opt.termpastefilter:append("HT")
    assert.has_error(function() toggle.exec({ "a", "", "\tb" }, opts) end)
    vim.opt.termpastefilter:remove("HT")
    toggle.exec({ "a", "", "\tb" }, opts)
    vim.o.termpastefilter = filter
    received(t, "a\n\n\tb\r")
    assert.is_false(t:is_open())
  end)

  it("pastes one Visual block, respecting UTF-8, trimming and the calling window", function()
    local origin, t = api.nvim_get_current_win(), start()
    ready(t, "h")
    api.nvim_buf_set_lines(0, 0, -1, false, { " éxx", " bz!" })
    vim.cmd("normal! gg0\022jl")
    toggle.send_lines_to_terminal("visual_selection", false, { args = "3" }, true)
    received(t, "\027[200~ é\n b\027[201~\r")
    assert.equals(origin, api.nvim_get_current_win())
    ready(t, "l")
    vim.cmd("normal! ggVj")
    toggle.send_lines_to_terminal("visual_lines", true, { args = 3 }, true)
    received(t, "éxx\nbz!\r")
    assert.equals(origin, api.nvim_get_current_win())
  end)

  it("rejects implicit destinations, invalid options and embedded control sequences", function()
    assert.has_error(function() toggle.exec("echo x", { id = 3, bracketed_paste = true }) end)
    assert.is_nil(require("toggleterm.terminal").get(3))
    local t = start()
    ready(t, "h")
    assert.has_error(function() toggle.exec("x", { bracketed_paste = true }) end)
    assert.has_error(function() toggle.exec("x", { id = 3, bracketed_paste = 1 }) end)
    for _, text in ipairs({ "\027[201~", "\000", "\003", "\r" }) do
      assert.has_error(
        function() toggle.exec({ "unsafe", text }, { id = 3, bracketed_paste = true }) end
      )
    end
    assert.is_false(t:is_open())
    toggle.exec({ "ok", "" }, { id = 3, open = false, bracketed_paste = true })
    received(t, "\027[200~ok\n\027[201~\r")
  end)
end)
