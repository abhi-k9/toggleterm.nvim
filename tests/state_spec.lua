-- A command running inside Plenary cannot wait for its own startinsert to
-- take effect. Drive a child editor so it can actually change modes.
describe("Terminal mode persistence", function()
  local child
  local function rpc(method, ...) return vim.rpcrequest(child, "nvim_" .. method, ...) end

  local function wait_for(mode)
    assert.is_true(
      vim.wait(3000, function() return rpc("get_mode").mode == mode end, 10),
      "expected mode " .. mode .. ", got " .. rpc("get_mode").mode
    )
  end

  before_each(function()
    child = vim.fn.jobstart(
      { vim.v.progpath, "--embed", "--headless", "-i", "NONE", "-u", "NONE" },
      { rpc = true }
    )
    rpc(
      "exec_lua",
      [[
      vim.opt.runtimepath:prepend(...)
      require("toggleterm").setup({persist_mode=true,start_in_insert=true})
      vim.cmd("1ToggleTerm")
    ]],
      { vim.fn.getcwd() }
    )
    wait_for("t")
  end)

  after_each(function()
    vim.fn.jobstop(child)
    vim.fn.jobwait({ child }, 3000)
  end)

  it("keeps input active when switching directly between floats", function()
    rpc("ui_attach", 100, 30, { rgb = true })
    rpc("command", "1ToggleTerm")
    wait_for("n")
    rpc("command", "2ToggleTerm direction=float")
    wait_for("t")
    rpc("command", "3ToggleTerm direction=float")
    wait_for("t")
    assert.is_true(rpc("exec_lua", "return require('toggleterm.terminal').get(3):is_focused()", {}))
    rpc("command", "3ToggleTerm")
    wait_for("n")
  end)

  it("saves terminal input mode when hiding the window", function()
    rpc("command", "1ToggleTerm")
    wait_for("n")
    assert.equals(
      "i",
      rpc("exec_lua", "return require('toggleterm.terminal').get(1).__state.mode", {})
    )
    rpc("command", "1ToggleTerm")
    wait_for("t")
  end)

  it("restores terminal-normal mode even with start_in_insert enabled", function()
    rpc("input", [[<C-\><C-N>]])
    wait_for("nt")
    rpc("command", "1ToggleTerm")
    wait_for("n")
    rpc("command", "1ToggleTerm")
    wait_for("nt")
  end)
end)
