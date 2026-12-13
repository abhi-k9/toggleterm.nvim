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
end)
