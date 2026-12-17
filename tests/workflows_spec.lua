local reset_terminals = require("tests.helpers").reset_terminals

local api, fn = vim.api, vim.fn
local toggleterm = require("toggleterm")
local terms = require("toggleterm.terminal")
local Terminal = terms.Terminal

describe("Terminal workflows", function()
  local cwd, temp
  before_each(function()
    cwd = fn.getcwd()
    temp = fn.tempname()
    fn.mkdir(temp, "p")
    toggleterm.setup({
      scope = "global",
      autochdir = false,
      start_in_insert = false,
      persist_mode = false,
    })
  end)

  after_each(function()
    reset_terminals()
    vim.cmd("silent! tabonly!")
    vim.cmd("silent! only!")
    vim.cmd("enew!")
    vim.cmd("cd " .. fn.fnameescape(cwd))
    fn.delete(temp, "rf")
  end)

  -- Ask the child shell for its directory. Checking term.dir alone would only
  -- verify the Lua bookkeeping and could miss a failed directory change.
  local function assert_job_directory(term, expected)
    local output = temp .. "/pwd"
    term:write("pwd > " .. fn.shellescape(output))
    assert.is_true(
      vim.wait(
        2000,
        function() return fn.filereadable(output) == 1 and #fn.readfile(output) > 0 end
      )
    )
    assert.equals(expected, fn.readfile(output)[1])
  end

  for _, scope in ipairs({ "global", "tab" }) do
    it(
      "reuses the surviving split after an editor takes over the original in " .. scope .. " scope",
      function()
        toggleterm.setup({ scope = scope, start_in_insert = false })
        local editor = api.nvim_get_current_win()
        local term = Terminal:new({ id = 3, direction = "horizontal" }):toggle()
        local tracked, job, buf = term.window, term.job_id, term.bufnr
        term:write("echo result-$((40+2))")
        local function has_output()
          return table.concat(api.nvim_buf_get_lines(buf, 0, -1, false)):find("result-42", 1, true)
            ~= nil
        end
        assert.is_true(vim.wait(3000, has_output))
        vim.cmd.split()
        local survivor = api.nvim_get_current_win()
        local draft = api.nvim_create_buf(true, false)
        api.nvim_win_set_buf(tracked, draft)
        api.nvim_buf_set_lines(draft, 0, -1, false, { "unsaved" })
        local before = api.nvim_list_wins()
        assert.is_true(term:is_open())
        assert.is_true(term:is_focused())
        assert.equals(survivor, term.window)
        vim.cmd("3TermFocus")
        assert.same(before, api.nvim_list_wins())
        assert.same({ survivor }, fn.win_findbuf(buf))
        api.nvim_set_current_win(editor)
        local original = vim.ui.select
        vim.ui.select = function(items, opts, select)
          assert.matches("shown", opts.format_item(items[1]))
          select(items[1], 1)
        end
        local ok, err = pcall(vim.cmd, "TermSelect")
        vim.ui.select = original
        assert(ok, err)
        assert.equals(survivor, api.nvim_get_current_win())
        vim.cmd("3TermHide")
        assert.equals(editor, api.nvim_get_current_win())
        assert.same({}, fn.win_findbuf(buf))
        vim.cmd("3TermFocus")
        vim.cmd("ToggleTerm")
        assert.is_false(term:is_open())
        vim.cmd("ToggleTerm")
        assert.is_true(term:is_focused())
        assert.same({ term.window }, fn.win_findbuf(buf))
        assert.equals(job, term.job_id)
        assert.equals(-1, fn.jobwait({ job }, 0)[1])
        assert.is_true(has_output())
        assert.equals(draft, api.nvim_win_get_buf(tracked))
        assert.is_true(vim.bo[draft].modified)
        assert.same({ "unsaved" }, api.nvim_buf_get_lines(draft, 0, -1, false))
        api.nvim_buf_delete(draft, { force = true })
      end
    )

    it("does not restore a reused ID from a saved " .. scope .. " view", function()
      toggleterm.setup({ scope = scope, start_in_insert = false })
      local survivor = Terminal:new({ id = 11 }):toggle()
      local old = Terminal:new({ id = 15 }):toggle()
      toggleterm.toggle()
      old:shutdown()
      local replacement = Terminal:new({ id = 15 })
      replacement:spawn()
      local job = replacement.job_id
      assert.is_nil(terms.get_last_focused())
      toggleterm.toggle()
      assert.is_true(survivor:is_focused())
      assert.is_false(replacement:is_open())
      assert.equals(job, replacement.job_id)
      assert.equals(-1, fn.jobwait({ job }, 0)[1])
    end)
  end

  it("reuses a surviving view when the tracked split is closed externally", function()
    local editor = api.nvim_get_current_win()
    local term = Terminal:new():toggle()
    local tracked, job = term.window, term.job_id
    vim.cmd("split")
    local remaining = api.nvim_get_current_win()
    api.nvim_win_close(tracked, true)
    api.nvim_set_current_win(editor)
    assert.is_true(term:is_open())
    assert.equals(editor, api.nvim_get_current_win())
    term:open()
    assert.equals(remaining, api.nvim_get_current_win())
    assert.same({ remaining }, fn.win_findbuf(term.bufnr))
    assert.equals(job, term.job_id)
  end)

  it("records the tab that actually receives a split in global scope", function()
    local first = Terminal:new():toggle()
    vim.cmd("tabnew")
    local second = Terminal:new():toggle()
    local owner = api.nvim_win_get_tabpage(second.window)
    assert.equals(api.nvim_win_get_tabpage(first.window), owner)
    assert.equals(owner, second.tabpage)
    toggleterm.setup({ scope = "tab", start_in_insert = false })
    assert.equals(2, #terms.get_all(false, owner))
  end)

  it("prefers the current duplicate during recovery and saves one view for the group", function()
    local calls = 0
    local term = Terminal:new({ id = 3, on_close = function() calls = calls + 1 end }):toggle()
    local tracked, job = term.window, term.job_id
    local draft = api.nvim_create_buf(true, false)
    vim.cmd.split()
    local chosen = api.nvim_get_current_win()
    vim.cmd.split()
    api.nvim_set_current_win(chosen)
    api.nvim_win_set_buf(tracked, draft)
    vim.cmd("3TermFocus")
    assert.equals(chosen, api.nvim_get_current_win())
    assert.equals(2, #fn.win_findbuf(term.bufnr))
    vim.cmd("ToggleTerm")
    assert.equals(1, calls)
    assert.same({}, fn.win_findbuf(term.bufnr))
    assert.same({ 3 }, require("toggleterm.ui").get_terminal_view().terminals)
    vim.cmd("ToggleTerm")
    assert.is_true(term:is_focused())
    assert.same({ term.window }, fn.win_findbuf(term.bufnr))
    assert.equals(job, term.job_id)
    assert.equals(draft, api.nvim_win_get_buf(tracked))
    api.nvim_buf_delete(draft, { force = true })
  end)

  it("uses a single layout search to restore a saved group", function()
    local ui = require("toggleterm.ui")
    local one = Terminal:new():toggle()
    local two = Terminal:new():toggle()
    toggleterm.toggle()
    local find, scans = ui.find_open_windows, 0
    ui.find_open_windows = function(...)
      scans = scans + 1
      return find(...)
    end
    local ok, err = pcall(toggleterm.toggle)
    ui.find_open_windows = find
    assert(ok, err)
    assert.is_true(one:is_open() and two:is_open())
    assert.equals(1, scans)
  end)

  for _, scope in ipairs({ "global", "tab" }) do
    it(
      "keeps a recovered split and its group in the surviving tab in " .. scope .. " scope",
      function()
        toggleterm.setup({ scope = scope, start_in_insert = false })
        local t = Terminal:new({ id = 3, direction = "horizontal" }):toggle()
        local tracked, job = t.window, t.job_id
        local draft = api.nvim_create_buf(true, false)
        vim.cmd.tabnew()
        local tab, editor = api.nvim_get_current_tabpage(), api.nvim_get_current_win()
        vim.cmd.split()
        api.nvim_win_set_buf(0, t.bufnr)
        local other = api.nvim_get_current_win()
        api.nvim_win_set_buf(tracked, draft)
        api.nvim_buf_set_lines(draft, 0, -1, false, { "left in the first tab" })
        api.nvim_set_current_win(editor)
        if scope == "tab" then assert.same({ t }, terms.get_all(false, tab)) end
        vim.cmd("3TermFocus")
        assert.equals(other, api.nvim_get_current_win())
        assert.equals(tab, t.tabpage)
        vim.cmd("ToggleTerm")
        assert.equals(editor, api.nvim_get_current_win())
        assert.is_false(t:is_open())
        vim.cmd("ToggleTerm")
        assert.equals(tab, api.nvim_get_current_tabpage())
        assert.is_true(t:is_focused())
        assert.equals(job, t.job_id)
        assert.equals(1, #terms.get_all(true))
        assert.equals(draft, api.nvim_win_get_buf(tracked))
        assert.is_true(vim.bo[draft].modified)
        api.nvim_buf_delete(draft, { force = true })
      end
    )
  end

  it("keeps a reused editor split and focus when its old job exits", function()
    local term = Terminal:new():toggle()
    local win = term.window
    vim.cmd("enew")
    local editor = api.nvim_get_current_buf()
    term:write("exit 0")
    assert.is_true(vim.wait(2000, function() return not api.nvim_buf_is_valid(term.bufnr) end))
    assert.equals(win, api.nvim_get_current_win())
    assert.equals(editor, api.nvim_win_get_buf(win))
  end)

  it("preserves another window's focus when a visible job exits", function()
    local term = Terminal:new():toggle()
    vim.cmd("aboveleft new")
    local editor = api.nvim_get_current_win()
    term:write("exit 0")
    assert.is_true(vim.wait(2000, function() return not api.nvim_buf_is_valid(term.bufnr) end))
    assert.equals(editor, api.nvim_get_current_win())
  end)

  it("runs in the new shell directory after reopening with autochdir", function()
    local project = temp .. "/project with spaces"
    fn.mkdir(project)
    toggleterm.setup({ autochdir = true })
    local term = Terminal:new():toggle()
    term:close()
    vim.cmd("cd " .. fn.fnameescape(project))
    term:open()
    assert_job_directory(term, project)
  end)

  it("resolves git_dir from a file in a nested directory with spaces", function()
    local root = temp .. "/my repo"
    fn.mkdir(root .. "/src", "p")
    fn.system({ "git", "-C", root, "init", "-q" })
    assert.equals(0, vim.v.shell_error)
    vim.cmd("edit " .. fn.fnameescape(root .. "/src/example.txt"))
    vim.cmd("1ToggleTerm dir=git_dir")
    assert_job_directory(terms.get(1), root)
  end)

  it("executes in a new, hidden or visible job without opening or focusing a window", function()
    local opens, closes = 0, 0
    local editor = api.nvim_get_current_win()
    toggleterm.setup({
      on_open = function() opens = opens + 1 end,
      on_close = function() closes = closes + 1 end,
    })
    local out = temp .. "/output"
    local command = [[1TermExec cmd="echo ran >> ]] .. out .. [[" open=0]]
    vim.cmd(command)
    local term = terms.get(1)
    local job = term.job_id
    vim.cmd(command)
    assert.same(
      { 0, 0, editor, false },
      { opens, closes, api.nvim_get_current_win(), term:is_open() }
    )
    term:open()
    api.nvim_set_current_win(editor)
    vim.cmd(command)
    assert.same(
      { 1, 0, editor, true },
      { opens, closes, api.nvim_get_current_win(), term:is_open() }
    )
    assert.equals(job, term.job_id)
    assert.is_true(
      vim.wait(2000, function() return fn.filereadable(out) == 1 and #fn.readfile(out) == 3 end)
    )
  end)

  it("keeps failed output selectable and releases the id when wiped", function()
    local exit_code
    local term = Terminal:new({
      close_on_exit = "on_success",
      on_exit = function(_, _, code) exit_code = code end,
    }):toggle()
    term:close()
    term:write("echo failed && exit 1")
    assert.is_true(vim.wait(2000, function() return exit_code ~= nil end))
    assert.equals(1, exit_code)
    assert.equals(term, terms.get(term.id))
    vim.cmd(term.id .. "TermFocus")
    assert.is_true(term:is_focused())
    term:shutdown()
    assert.is_nil(terms.get(term.id))
  end)

  it("closes successful jobs when configured globally", function()
    toggleterm.setup({ close_on_exit = "on_success" })
    local term = Terminal:new():toggle()
    term:write("exit 0")
    assert.is_true(vim.wait(2000, function() return not api.nvim_buf_is_valid(term.bufnr) end))
    assert.is_nil(terms.get(term.id))
  end)

  it("restores and cycles only the active tab's terminals", function()
    toggleterm.setup({ scope = "tab" })
    vim.cmd("1ToggleTerm")
    local first = terms.get(1)
    local tab1 = api.nvim_get_current_tabpage()
    vim.cmd("tabnew")
    local tab2 = api.nvim_get_current_tabpage()
    vim.cmd("ToggleTerm")
    local second = terms.get(2)
    assert.equals(tab2, api.nvim_win_get_tabpage(second.window))
    vim.cmd("TermNew")
    local third = terms.get(3)
    vim.cmd("TermNext")
    assert.is_true(second:is_focused())
    vim.cmd("ToggleTerm")
    assert.is_true(first:is_open())
    assert.is_false(second:is_open())
    assert.is_false(third:is_open())
    api.nvim_set_current_tabpage(tab1)
    vim.cmd("ToggleTerm")
    assert.is_false(first:is_open())
    api.nvim_set_current_tabpage(tab2)
    vim.cmd("ToggleTerm")
    assert.is_true(second:is_focused())
    assert.is_true(third:is_open())
    vim.cmd("TermPrev")
    assert.is_true(third:is_focused())
    vim.cmd("ToggleTermToggleAll")
    assert.is_false(second:is_open())
    api.nvim_set_current_tabpage(tab1)
    vim.cmd("TermFocus")
    assert.is_true(first:is_focused())
  end)

  it(
    "focuses idempotently and cycles across sparse ids, optionally including hidden terminals",
    function()
      vim.cmd("4TermFocus")
      local first = terms.get(4)
      local hidden = Terminal:new({ id = 8, hidden = true })
      hidden:spawn()
      vim.cmd("12TermFocus")
      local last = terms.get(12)
      vim.cmd("12TermFocus")
      assert.is_true(last:is_focused())
      vim.cmd("TermNext")
      assert.is_true(first:is_focused())
      vim.cmd("TermPrev")
      assert.is_true(last:is_focused())
      vim.cmd("TermPrev!")
      assert.is_true(hidden:is_focused())
    end
  )
end)
