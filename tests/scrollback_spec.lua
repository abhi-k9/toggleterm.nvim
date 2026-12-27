-- Drive keyboard input from outside the attached editor. A Plenary command
-- inside it would prevent startinsert and Terminal-Normal mode from settling.
describe("Terminal output in an attached UI", function()
  local child
  local function rpc(name, ...) return vim.rpcrequest(child, "nvim_" .. name, ...) end
  local function lua(code, ...) return rpc("exec_lua", code, { ... }) end
  local function wait(condition)
    assert.is_true(vim.wait(5000, function() return lua("return " .. condition) end, 5), condition)
  end
  local function keys(input, condition)
    rpc("input", input)
    wait(condition)
  end
  local function output(command, marker)
    lua("vim.fn.chansend(t.job_id, ...)", command .. "\n")
    wait(("screen():find(%q, 1, true) ~= nil"):format(marker))
  end

  before_each(function()
    child = vim.fn.jobstart(
      { vim.v.progpath, "--headless", "--embed", "-u", "NONE", "-i", "NONE" },
      { rpc = true }
    )
    rpc("ui_attach", 100, 36, { rgb = true })
    lua(
      [[
      vim.opt.rtp:prepend(...)
      require("toggleterm").setup()
      api, fn = vim.api, vim.fn
      editor = api.nvim_get_current_win()
      -- Input echo must never satisfy an output wait.
      t = require("toggleterm.terminal").Terminal:new({
        cmd = {"sh", "-c", "stty -echo; seq 180; PS1='' exec sh -s"},
      })
      t:open()
      job, buf, win = t.job_id, t.bufnr, t.window
      function screen() return table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n") end
      function last() return api.nvim_buf_line_count(buf) end
      function view(w)
        local info = fn.getwininfo(w or win)[1]
        return {api.nvim_win_get_cursor(w or win), info.topline, info.botline}
      end
      function row(w) return view(w)[1][1] end
    ]],
      vim.fn.getcwd()
    )
    wait("fn.mode(1) == 't' and last() == 181 and row() == last()")
  end)

  after_each(function()
    vim.rpcnotify(child, "nvim_command", "qa!")
    assert.equals(0, vim.fn.jobwait({ child }, 5000)[1])
  end)

  it("leaves a reader in place across focus changes and follows again at G", function()
    keys([[<C-\><C-N>20Gzt]], "fn.mode(1) == 'nt' and row() == 20")
    local before = lua("return view()")
    output("echo active", "active")
    assert.same(before, lua("return view()"))
    keys("30Gzt<C-w>p", "api.nvim_get_current_win() == editor and row() == 30")
    before = lua("return view()")
    output("echo away >&2", "away")
    assert.same(before, lua("return view()"))
    assert.is_true(lua("return api.nvim_get_current_win() == editor and t.job_id == job"))
    keys("<C-w>pG", "row() == last()")
    output("echo live", "live")
    assert.equals(184, lua("return row()"))
    keys("kzb", "row() == last()-1 and view()[3] < last()")
    before = lua("return view()")
    output("echo nearby", "nearby")
    assert.same(before, lua("return view()"))
    lua("t:write('echo submitted')")
    wait("screen():find('submitted') ~= nil and row() == last()")
    keys("i", "fn.mode(1) == 't'")
    output("echo typing", "typing")
    assert.equals(187, lua("return row()"))
  end)

  it("keeps a hidden reader through group restoration and a hidden output burst", function()
    keys([[<C-\><C-N>25Gzt]], "row() == 25")
    rpc("command", "ToggleTerm")
    wait("not t:is_open() and api.nvim_get_current_win() == editor")
    output("seq 500; echo invisible", "invisible")
    rpc("command", "ToggleTerm")
    wait("t:is_focused() and fn.mode(1) == 'nt'")
    assert.is_true(lua("return row(t.window) == 25 and t.job_id == job"))
  end)

  it("lets separate views browse and follow a busy PTY independently", function()
    keys([[<C-\><C-N>35Gzt]], "row() == 35")
    rpc("command", "vsplit")
    lua("copy = api.nvim_get_current_win()")
    keys("G", "row(copy) == last()")
    local before = lua("return view()")
    output([[printf '%0300d\n' 0; printf 'old\rnew\033[K\n']], "new")
    output("seq 3000; seq 3000 >&2; echo burst", "burst")
    assert.same(before, lua("return view()"))
    assert.is_true(lua("return row(copy) == last() and last() > 6000"))
    keys("45Gzt", "row(copy) == 45")
    local second = lua("return view(copy)")
    output([[printf '\033[?1049hALT']], "ALT")
    output([[printf '\033[?1049lrestored\n']], "restored")
    assert.same(before, lua("return view()"))
    assert.same(second, lua("return view(copy)"))
    -- Some terminal backends limit history by memory pages. Verify that
    -- rows were discarded without depending on the allocation granularity.
    lua("previous = last(); vim.bo[buf].scrollback = 100")
    output("seq 300; echo truncated", "truncated")
    assert.is_true(lua("return last() < previous and row() < last() and row(copy) < last()"))
    keys("G", "row(copy) == last()")
    output("echo resumed", "resumed")
    assert.is_true(lua("return row(copy) == last() and row() < last()"))
  end)
end)
