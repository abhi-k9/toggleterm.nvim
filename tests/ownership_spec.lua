local api, fn = vim.api, vim.fn
local plugin = require("toggleterm")
local terms = require("toggleterm.terminal")
local Terminal = terms.Terminal
local reset = require("tests.helpers").reset_terminals

describe("Job ownership", function()
  before_each(function() plugin.setup({ start_in_insert = false }) end)
  after_each(reset)

  for _, hook in ipairs({ "on_create", "on_open" }) do
    it("never sends pending input to a replacement from " .. hook, function()
      plugin.setup({
        start_in_insert = false,
        [hook] = function(self)
          self[hook] = nil
          self:shutdown()
          self:spawn()
        end,
      })
      assert.has_error(
        function() plugin.exec("exit 5", { id = 1, open = hook == "on_open" }) end,
        "ToggleTerm: terminal changed before input could be sent"
      )
      assert.equals(-1, fn.jobwait({ terms.get(1).job_id }, 0)[1])
    end)
  end

  it("rejects a mismatched buffer channel before writing", function()
    local a, b = Terminal:new(), Terminal:new({ id = 2 })
    a:spawn()
    b:spawn()
    local id = a.job_id
    a.job_id = b.job_id
    local ok = pcall(a.write, a, "exit 4")
    a.job_id = id
    assert.is_false(ok)
    assert.equals(-1, fn.jobwait({ b.job_id }, 0)[1])
  end)

  it("does not resurrect a log removed by its restart resolver", function()
    local t = Terminal:new({ cmd = { "/bin/false" }, close_on_exit = false })
    t:spawn()
    assert.is_true(vim.wait(3000, function() return t.exit_code == 1 end))
    t.cmd = function()
      t:shutdown()
      return { "/bin/sh" }
    end
    assert.has_error(function() t:restart() end)
    assert.is_nil(terms.get(t.id))
  end)

  it("hides every duplicate view once and skips jobs removed by an earlier open", function()
    local closed = 0
    local a = Terminal:new({ on_close = function() closed = closed + 1 end }):toggle()
    vim.cmd.split()
    local b = Terminal:new()
    b:spawn()
    plugin.toggle_all()
    assert.same({}, fn.win_findbuf(a.bufnr))
    assert.equals(1, closed)
    a.on_open = function() b:shutdown() end
    plugin.toggle_all()
    assert.is_true(a:is_open())
    assert.is_nil(terms.get(b.id))
    _G.___toggleterm_winbar_click(b.id)
    assert.is_nil(terms.get(b.id))
  end)

  it("limits ToggleAll to the owning tab and its dedicated terminal tabs", function()
    plugin.setup({ scope = "tab", start_in_insert = false })
    local home = api.nvim_get_current_tabpage()
    local t = Terminal:new():toggle()
    vim.cmd("tab split")
    local other = api.nvim_get_current_win()
    api.nvim_set_current_tabpage(home)
    plugin.toggle_all()
    assert.same({ other }, fn.win_findbuf(t.bufnr))
    local dedicated = Terminal:new({ direction = "tab" }):toggle()
    api.nvim_set_current_tabpage(home)
    plugin.toggle_all()
    assert.is_false(dedicated:is_open())
    assert.same({ other }, fn.win_findbuf(t.bufnr))
  end)

  it("adopts all orphaned jobs on the first tab-scoped lookup", function()
    plugin.setup({ scope = "tab", start_in_insert = false })
    local home = api.nvim_get_current_tabpage()
    vim.cmd.tabnew()
    local a, b = Terminal:new({ id = 1 }), Terminal:new({ id = 2 })
    a:spawn()
    b:spawn()
    vim.cmd.tabclose()
    assert.equals(1, terms.get_toggled_id())
    assert.equals(home, a.tabpage)
    assert.equals(home, b.tabpage)
  end)

  it("counts only running jobs at every position", function()
    local done = Terminal:new({ cmd = { "/bin/false" }, close_on_exit = false })
    done:spawn()
    assert.is_true(vim.wait(3000, function() return done.exit_code == 1 end))
    Terminal:new({ id = 7 }):spawn()
    Terminal:new({ id = 4 }):spawn()
    assert.equals(4, terms.get_toggled_id(2))
    assert.equals(7, terms.get_toggled_id(2, true))
    assert.is_nil(terms.get_toggled_id(3, true))
  end)

  it("recognizes a background view after a cached miss without moving focus", function()
    local editor = api.nvim_get_current_win()
    local t = Terminal:new({ hidden = true }):toggle()
    t:close()
    assert.is_false(t:is_open())
    local view = api.nvim_open_win(t.bufnr, false, { split = "below" })
    assert.is_true(t:is_open())
    assert.is_false(t:is_focused())
    assert.equals(editor, api.nvim_get_current_win())
    vim.cmd(t.id .. "TermFocus")
    assert.equals(view, api.nvim_get_current_win())
    assert.same({ view }, fn.win_findbuf(t.bufnr))
  end)

  it("does not redirect an in-flight hide when a close hook repurposes its target", function()
    local draft = api.nvim_create_buf(true, false)
    local t = Terminal:new({
      on_close = function(self)
        api.nvim_win_set_buf(self.window, draft)
        api.nvim_buf_set_lines(draft, 0, -1, false, { "hook edit" })
      end,
    }):toggle()
    local tracked, job = t.window, t.job_id
    vim.cmd.split()
    local other = api.nvim_get_current_win()
    t:close()
    t.on_close = nil
    assert.same({ other }, fn.win_findbuf(t.bufnr))
    assert.equals(other, api.nvim_get_current_win())
    assert.is_true(t:is_focused())
    assert.equals(draft, api.nvim_win_get_buf(tracked))
    assert.is_true(vim.bo[draft].modified)
    assert.equals(-1, fn.jobwait({ job }, 0)[1])
    api.nvim_win_close(tracked, true)
    api.nvim_buf_delete(draft, { force = true })
  end)

  it("recovers retained output without replacing the job or the editor", function()
    local t = Terminal:new({ id = 3, cmd = "echo retained && exit 7", close_on_exit = false })
      :toggle()
    assert.is_true(vim.wait(3000, function() return t.exit_code == 7 end))
    local original, buf, job = t.window, t.bufnr, t.job_id
    vim.cmd.split()
    local other = api.nvim_get_current_win()
    local draft = api.nvim_create_buf(true, false)
    api.nvim_win_set_buf(original, draft)
    api.nvim_buf_set_lines(draft, 0, -1, false, { "saved elsewhere" })
    api.nvim_set_current_win(original)
    t:focus()
    assert.equals(other, api.nvim_get_current_win())
    vim.cmd("3TermHide")
    assert.same({}, fn.win_findbuf(buf))
    vim.cmd("3TermFocus")
    assert.same({ job, buf, 7 }, { t.job_id, t.bufnr, t.exit_code })
    assert.equals("retained", api.nvim_buf_get_lines(buf, 0, 1, false)[1])
    assert.equals(draft, api.nvim_win_get_buf(original))
    assert.is_true(vim.bo[draft].modified)
    api.nvim_win_close(original, true)
    api.nvim_buf_delete(draft, { force = true })
  end)

  it("delivers both streams without scheduling scrolls or forwarding stale chunks", function()
    local callbacks, received = nil, {}
    local function record(_, job, data, event) received[#received + 1] = { job, data[1], event } end
    local t = Terminal:new({ cmd = { "cat" }, on_stdout = record, on_stderr = record })
    local start = fn.jobstart
    fn.jobstart = function(cmd, opts)
      callbacks = opts
      return start(cmd, opts)
    end
    local ok, err = pcall(t.open, t)
    fn.jobstart = start
    assert(ok, err)
    local old, schedule, queued = t.job_id, vim.schedule, 0
    vim.schedule = function() queued = queued + 1 end
    local function emit()
      callbacks.on_stdout(old, { "a" }, "stdout")
      callbacks.on_stderr(old, { "b" }, "stderr")
      callbacks.on_stdout(old, { "c" }, "stdout")
    end
    ok, err = pcall(emit)
    vim.schedule = schedule
    assert(ok, err)
    assert.equals(0, queued)
    local expected = { { old, "a", "stdout" }, { old, "b", "stderr" }, { old, "c", "stdout" } }
    assert.same(expected, received)
    t:shutdown()
    emit()
    t:open()
    assert.are_not.equal(old, t.job_id)
    emit()
    assert.same(expected, received)
  end)

  it("starts following on first display only, honoring a per-job opt out", function()
    for _, enabled in ipairs({ true, false }) do
      local t = Terminal:new({ cmd = "seq 180; read line", auto_scroll = enabled })
      t:spawn()
      local function last() return api.nvim_buf_line_count(t.bufnr) end
      assert.is_true(vim.wait(3000, function() return last() >= 181 end))
      t:open()
      assert.equals(enabled and last() or 1, api.nvim_win_get_cursor(t.window)[1])
      api.nvim_win_set_cursor(t.window, { 25, 0 })
      t:close()
      t:open()
      assert.equals(25, api.nvim_win_get_cursor(t.window)[1])
      t:shutdown()
    end
  end)

  it("bounds hidden output searches and forgets a miss when the same window is reused", function()
    local chunks = 0
    local t =
      Terminal
        :new({ hidden = true, auto_scroll = true, on_stdout = function() chunks = chunks + 1 end })
        :toggle()
    local tracked, job = t.window, t.job_id
    local draft = api.nvim_create_buf(true, false)
    api.nvim_win_set_buf(tracked, draft)
    local find, scans = fn.win_findbuf, 0
    fn.win_findbuf = function(buf)
      if buf == t.bufnr then scans = scans + 1 end
      return find(buf)
    end
    local ok, err = pcall(function()
      assert.is_false(t:is_open())
      for _ = 1, 12 do
        local previous = chunks
        fn.chansend(job, "echo streaming\n")
        assert.is_true(vim.wait(2000, function() return chunks > previous end, 5))
        assert.is_false(t:is_open())
      end
      assert.is_true(scans <= 1)
      for _ = 1, 12 do
        api.nvim_win_set_buf(tracked, t.bufnr)
        assert.is_true(t:is_open())
        vim.cmd.split()
        local survivor = api.nvim_get_current_win()
        api.nvim_win_set_buf(tracked, draft)
        assert.is_true(t:is_focused())
        assert.equals(survivor, t.window)
        vim.cmd(t.id .. "TermHide")
        assert.is_false(t:is_open())
        api.nvim_set_current_win(tracked)
      end
    end)
    fn.win_findbuf = find
    assert(ok, err)
    assert.equals(-1, fn.jobwait({ job }, 0)[1])
    api.nvim_win_close(tracked, true)
    api.nvim_buf_delete(draft, { force = true })
  end)

  it("leaves retained output and the window intact on a failed restart", function()
    local t = Terminal:new({ cmd = "echo saved && exit 7", close_on_exit = false }):toggle()
    assert.is_true(vim.wait(3000, function() return t.exit_code == 7 end))
    local log, win, job = t.bufnr, t.window, t.job_id
    t.cmd = function() error("resolver failed") end
    assert.has_error(function() t:restart() end)
    t.cmd = { "toggleterm-no-such-program" }
    assert.has_error(function() t:restart() end)
    -- A PTY fork can succeed even with an invalid interpreter. Inject the
    -- synchronous failure return at the boundary to cover rollback deterministically.
    local launch = fn.jobstart
    t.cmd = { "/bin/echo", "replacement" }
    fn.jobstart = function() return -1 end
    local ok = pcall(t.restart, t)
    fn.jobstart = launch
    assert.is_false(ok)
    assert.same({ log, win, job, 7 }, { t.bufnr, t.window, t.job_id, t.exit_code })
    assert.equals(t, terms.get(t.id))
    assert.is_true(t:is_focused())
    assert.is_true(
      vim.wait(
        2000,
        function()
          return table.concat(api.nvim_buf_get_lines(log, 0, -1, false)):find("saved") ~= nil
        end
      )
    )
    t.cmd = { "/bin/sh", "-c", "exit 4" }
    t:restart()
    assert.is_true(vim.wait(3000, function() return t.exit_code == 4 end))
    assert.equals(win, t.window)
    assert.is_false(api.nvim_buf_is_valid(log))
  end)

  it("validates the configured shell once at launch and rolls back missing executables", function()
    local before = api.nvim_list_bufs()
    local calls = 0
    plugin.setup({
      shell = function()
        calls = calls + 1
        return "no-such-toggleterm-executable -i"
      end,
    })
    local shell = Terminal:new()
    assert.has_error(function() shell:open() end)
    assert.equals(1, calls)
    assert.same(before, api.nvim_list_bufs())
    assert.same({}, terms.get_all(true))
  end)

  it("restores the shell name and ID from an exec-marked session", function()
    vim.cmd("new")
    local job = fn.jobstart("exec /bin/sh;#toggleterm#37", { term = true })
    local buf = api.nvim_get_current_buf()
    api.nvim_exec_autocmds("SessionLoadPost", {})
    local term = terms.get(37)
    assert.is_truthy(term)
    assert.same({ job, buf, "/bin/sh" }, { term.job_id, term.bufnr, term.name })
    assert.is_true(term:is_focused())
  end)

  it("never adopts a terminal just because its command contains our marker", function()
    local old = Terminal:new():toggle()
    old:close()
    vim.cmd("new")
    local outside = fn.jobstart("cat;#toggleterm#1", { term = true })
    local buf = api.nvim_get_current_buf()
    local id = terms.identify()
    old:shutdown()
    local alive = fn.jobwait({ outside }, 0)[1] == -1
    fn.jobstop(outside)
    fn.jobwait({ outside }, 3000)
    if api.nvim_buf_is_valid(buf) then api.nvim_buf_delete(buf, { force = true }) end
    assert.is_nil(id)
    assert.is_true(alive)
  end)

  it("uses literal argv, preserves final output and handles rapid replacement", function()
    local t = Terminal:new({ cmd = { "/bin/echo", "$HOME * two words" }, close_on_exit = false })
      :toggle()
    for i = 1, 5 do
      assert.is_true(
        vim.wait(
          3000,
          function()
            return t.exit_code == 0
              and table
                  .concat(api.nvim_buf_get_lines(t.bufnr, 0, -1, false))
                  :find("$HOME * two words", 1, true)
                ~= nil
          end
        )
      )
      if i < 5 then t:restart() end
    end
  end)
end)
