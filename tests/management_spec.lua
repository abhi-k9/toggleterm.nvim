local api, fn = vim.api, vim.fn
local tt = require("toggleterm")
local terms = require("toggleterm.terminal")
local Terminal = terms.Terminal
local reset = require("tests.helpers").reset_terminals
describe("Terminal management", function()
  local select, input, tmp, origin
  before_each(function()
    tt.setup({ start_in_insert = false })
    select, input = vim.ui.select, vim.ui.input
    origin = api.nvim_get_current_win()
    tmp = fn.tempname()
    fn.mkdir(tmp .. "/app/src", "p")
    fn.mkdir(tmp .. "/apple", "p")
  end)
  after_each(function()
    vim.ui.select, vim.ui.input = select, input
    reset()
    fn.delete(tmp, "rf")
  end)
  it("filters by project boundary and preserves cwd even with autochdir", function()
    tt.setup({ autochdir = true, start_in_insert = false })
    local a = Terminal:new({ dir = tmp .. "/app/src", display_name = "watch" })
    a:spawn()
    Terminal:new({ dir = tmp .. "/apple" }):spawn()
    Terminal:new({ dir = tmp .. "/app", hidden = true, display_name = "helper", cmd = "cat" })
      :spawn()
    local job = a.job_id
    local rows
    vim.ui.select = function(items, opts, choose)
      rows = vim.tbl_map(opts.format_item, items)
      choose(items[#items])
    end
    vim.cmd("TermSelect " .. tmp .. "/app")
    assert.equals(1, #rows)
    for _, word in ipairs({ "#1", "watch", "shell", "running", "app/src" }) do
      assert.matches(word, rows[1])
    end
    assert.is_true(a:is_focused())
    a:close()
    vim.cmd("TermSelect! " .. tmp .. "/app")
    assert.equals(2, #rows)
    assert.matches("helper", rows[1])
    assert.equals(job, a.job_id)
    local out = tmp .. "/pwd"
    a:write("pwd > " .. fn.shellescape(out))
    assert.is_true(
      vim.wait(
        2000,
        function() return fn.filereadable(out) == 1 and fn.readfile(out)[1] == tmp .. "/app/src" end
      )
    )
  end)

  it("ignores delayed selection and rename callbacks after ID reuse", function()
    local t = Terminal:new():toggle()
    local pick, apply
    vim.ui.select = function(items, _, choose)
      pick = function() choose(items[1], 1) end
    end
    vim.ui.input = function(_, done) apply = done end
    vim.cmd("TermSelect")
    vim.cmd("1ToggleTermSetName")
    t:shutdown()
    local next_term = Terminal:new():toggle()
    pick()
    apply("stale")
    assert.equals(1, #terms.get_all(true))
    assert.is_nil(t.display_name)
    assert.is_nil(next_term.display_name)
    assert.is_true(next_term:is_focused())
  end)

  it("keeps the log on cancellation and restricts restart to exited processes", function()
    local t = Terminal:new({ cmd = "exit 8", close_on_exit = false }):toggle()
    assert.is_true(vim.wait(3000, function() return t.exit_code == 8 end))
    local buf = t.bufnr
    local answers = { t, "Restart...", "Cancel" }
    vim.ui.select = function(items, opts, choose)
      if opts.format_item then assert.matches("exit 8", opts.format_item(items[1])) end
      local action = table.remove(answers, 1)
      assert.is_true(vim.tbl_contains(items, action))
      choose(action)
    end
    vim.cmd("TermManage")
    assert.same({}, answers)
    assert.is_true(t:is_open())
    assert.equals(buf, t.bufnr)
    vim.cmd("1TermHide")
    assert.equals(origin, api.nvim_get_current_win())
    vim.cmd("TermFocus")
    assert.equals(buf, api.nvim_get_current_buf())
  end)

  it("loads count, bang, quotes and ranges through the command-only entry point", function()
    local call
    local methods = setmetatable({}, {
      __index = function(_, name)
        return function(...) call = { name, ... } end
      end,
    })
    require("toggleterm.commands").register(function() return methods end)
    assert.equals(1, api.nvim_buf_line_count(0))
    vim.cmd("42TermFocus")
    assert.same({ "focus", 42 }, call)
    vim.cmd([[31TermExec cmd="echo a b" open=0]])
    assert.same({ "exec_command", [[cmd="echo a b" open=0]], 31 }, call)
    vim.cmd("TermSelect!")
    assert.is_true(call[2].include_hidden)
    vim.cmd("1,1ToggleTermSendVisualLines")
    assert.equals(2, call[4].range)
    tt.setup()
  end)

  it("rejects misspelled, duplicate or partially quoted options before launching", function()
    for _, args in ipairs({
      "cmd=echo dirx=missing",
      'cmd="echo"bad',
      "cmd=echo open=0 open=1",
      "cmd=echo unexpected",
    }) do
      assert.has_error(function() tt.exec_command(args) end)
    end
    assert.equals(0, #terms.get_all(true))
  end)

  it("clamps floating geometry and reflows after the grid changes", function()
    local lines, columns = vim.o.lines, vim.o.columns
    local ok, err = pcall(function()
      vim.o.lines, vim.o.columns = 10, 30
      local t = Terminal:new({
        direction = "float",
        float_opts = { width = 90, height = 50, row = -3, col = 120 },
      }):toggle()
      local layout = api.nvim_win_get_config(t.window)
      assert.equals(0, layout.col)
      assert.equals(0, layout.row)
      assert.is_true(layout.width <= 28 and layout.height <= 8)
      vim.o.columns = 52
      api.nvim_exec_autocmds("VimResized", {})
      assert.equals(50, api.nvim_win_get_width(t.window))
    end)
    vim.o.lines, vim.o.columns = lines, columns
    assert(ok, err)
  end)

  it("returns independent ID snapshots and refreshes all row metadata", function()
    local term = Terminal:new({ id = 7 }):toggle()
    local format = require("toggleterm.manager").format
    assert.matches("shown", format(term))
    term:close()
    tt.rename(7, "build")
    assert.matches("build", format(term))
    assert.matches("hidden", format(term))
    local snapshot = terms.get_all()
    snapshot[1] = nil
    assert.equals(term, terms.get_all()[1])
    local earlier = Terminal:new({ id = 2 }):toggle()
    assert.equals(earlier, terms.get_all()[1])
    earlier:shutdown()
    assert.equals(term, terms.get_all()[1])
  end)

  it("does not repeat FileType hooks on reopen", function()
    local count = 0
    local hook = api.nvim_create_autocmd(
      "FileType",
      { pattern = "toggleterm", callback = function() count = count + 1 end }
    )
    local t = Terminal:new():toggle()
    local initial = count
    for _ = 1, 20 do
      t:close()
      t:open()
    end
    api.nvim_del_autocmd(hook)
    assert.equals(initial, count)
  end)
end)
