-- Use real PTYs and windows. Stub only the specific boundary under test.
local api, fn = vim.api, vim.fn
local toggle = require("toggleterm")
local terms = require("toggleterm.terminal")
local Terminal = terms.Terminal
local reset_terminals = require("tests.helpers").reset_terminals

describe("Terminal reliability", function()
  local temp, cwd
  before_each(function()
    temp, cwd = fn.tempname(), fn.getcwd()
    fn.mkdir(temp, "p")
    toggle.setup({ start_in_insert = false })
  end)

  after_each(function()
    reset_terminals()
    vim.cmd("silent! tabonly!")
    vim.cmd("silent! only!")
    vim.cmd("enew!")
    vim.cmd.cd(fn.fnameescape(cwd))
    fn.delete(temp, "rf")
  end)

  it("applies multiple GUI and cterm attributes and clamps shading", function()
    local colors = require("toggleterm.colors")
    colors.set_hl("ToggleTermTest", { gui = "bold, italic", cterm = "underline,bold" })
    local hl = api.nvim_get_hl(0, { name = "ToggleTermTest" })
    assert.is_true(hl.bold and hl.italic and hl.cterm.underline and hl.cterm.bold)
    assert.equals("#000000", colors.shade_color("#abcdef", -250))
    assert.equals("#ffffff", colors.shade_color("#aabbcc", 150))
    assert.equals("NONE", colors.shade_color("NONE", 50))
  end)

  it("quotes a shell executable path with metacharacters but no spaces", function()
    local path = temp .. "/shell;literal"
    assert(vim.uv.fs_symlink("/bin/sh", path))
    toggle.setup({ shell = path })
    local term = Terminal:new({ close_on_exit = false })
    term:spawn()
    term:write("exit 7")
    assert.is_true(vim.wait(3000, function() return term.exit_code ~= nil end))
    assert.equals(7, term.exit_code)
  end)

  it("resolves relative argv executables from the child directory without mutating argv", function()
    local path = temp .. "/run script"
    fn.writefile({ "#!/bin/sh", "exit 23" }, path)
    fn.setfperm(path, "rwx------")
    local argv = { "./run script" }
    local term = Terminal:new({ dir = temp, cmd = argv, close_on_exit = false })
    term:spawn()
    assert.is_true(vim.wait(3000, function() return term.exit_code ~= nil end))
    assert.equals(23, term.exit_code)
    assert.equals("./run script", argv[1])
  end)

  it("leaves a draft created by TabNewEntered intact", function()
    local draft
    api.nvim_create_autocmd("TabNewEntered", {
      once = true,
      callback = function()
        draft = api.nvim_get_current_buf()
        api.nvim_buf_set_lines(draft, 0, -1, false, { "draft" })
      end,
    })
    local t = Terminal:new({ direction = "tab" })
    assert.has_error(function() t:open() end)
    assert.is_nil(terms.get(t.id))
    assert.is_true(vim.bo[draft].modified)
    assert.are_not.equal("wipe", vim.bo[draft].bufhidden)
    assert.same({ "draft" }, api.nvim_buf_get_lines(draft, 0, -1, false))
    api.nvim_buf_delete(draft, { force = true })
  end)

  it("does not apply window options to a buffer installed by FileType", function()
    local draft = api.nvim_create_buf(true, false)
    local win
    api.nvim_create_autocmd("FileType", {
      once = true,
      pattern = "toggleterm",
      callback = function()
        win = api.nvim_get_current_win()
        api.nvim_win_set_buf(win, draft)
        vim.wo[win].number = true
      end,
    })
    local term = Terminal:new()
    assert.has_error(function() term:open() end)
    assert.equals(draft, api.nvim_win_get_buf(win))
    assert.is_true(vim.wo[win].number)
    assert.is_nil(terms.get(term.id))
    api.nvim_buf_delete(draft, { force = true })
  end)

  it("leaves a repurposed float untouched when a size provider changes its buffer", function()
    local editor = api.nvim_get_current_win()
    local t = Terminal:new({ direction = "float" }):toggle()
    local win, buf = t.window, t.bufnr
    local draft = api.nvim_create_buf(true, false)
    local width = api.nvim_win_get_width(win)
    t.float_opts.width = function()
      api.nvim_win_set_buf(win, draft)
      return 5
    end
    -- A resize event can run while a different window is current.
    api.nvim_win_call(editor, function() require("toggleterm.ui").update_float(t) end)
    assert.equals(draft, api.nvim_win_get_buf(win))
    assert.equals(width, api.nvim_win_get_width(win))
    assert.is_true(api.nvim_buf_is_valid(buf))
    api.nvim_win_close(win, true)
    api.nvim_buf_delete(draft, { force = true })
  end)

  it("still cleans up an exited job when its close hook fails", function()
    local utils = require("toggleterm.utils")
    local notify, warning = utils.notify
    utils.notify = function(message) warning = message end
    local ok, err = pcall(function()
      local t = Terminal:new({ on_close = function() error("broken close hook") end }):toggle()
      t:write("exit")
      assert.is_true(vim.wait(3000, function() return not api.nvim_buf_is_valid(t.bufnr) end))
      assert.is_nil(terms.get(t.id))
      assert.is_truthy(warning:find("broken close hook", 1, true))
    end)
    utils.notify = notify
    assert(ok, err)
  end)

  it("rejects missing directories before starting or writing to any job", function()
    local before = api.nvim_list_wins()
    local bad = temp .. "/gone"
    assert.has_error(function() toggle.exec("echo wrong", { dir = bad, open = false }) end)
    assert.has_error(function() vim.cmd("1ToggleTerm dir=" .. bad) end)
    assert.same(before, api.nvim_list_wins())
    assert.same({}, terms.get_all(true))
    local t = Terminal:new()
    t:spawn()
    assert.has_error(function() toggle.exec("echo wrong", { dir = bad, id = t.id }) end)
    assert.is_false(t:is_open())
    assert.has_error(function() t:change_dir(bad) end)
    assert.equals(cwd, t.dir)
  end)

  it("rolls back an interrupted startup and allows an immediate retry", function()
    local editor = api.nvim_get_current_win()
    local buffers = api.nvim_list_bufs()
    local term = Terminal:new({ cmd = function() error("startup failed") end })
    assert.has_error(function() term:open() end)
    assert.same({ editor }, api.nvim_list_wins())
    assert.same(buffers, api.nvim_list_bufs())
    assert.is_nil(terms.get(1))
    assert.has_error(function() term:spawn() end)
    assert.same(buffers, api.nvim_list_bufs())
    term.cmd = nil
    term:open()
    assert.equals(1, term.id)
    assert.is_true(term:is_open())
    assert.equals(term, terms.get(1))
  end)

  it("keeps failed jobs readable, skips them on implicit sends and restarts explicitly", function()
    local term = Terminal:new({ close_on_exit = "on_success" }):toggle()
    local old = term.job_id
    term:write("exit 7")
    assert.is_true(vim.wait(3000, function() return term.exit_code == 7 end))
    assert.has_error(function() toggle.exec("echo no", 1) end)
    toggle.exec("echo yes", { open = false })
    assert.is_truthy(terms.get(2))
    assert.is_true(term:is_open())
    vim.cmd("1TermRestart")
    assert.is_true(term:is_open())
    assert.is_nil(term.exit_code)
    assert.are_not.equal(old, term.job_id)
    assert.are.equal(term, terms.get(1))
    assert.has_error(function() term:restart() end)
  end)

  it("preserves retained jobs across smart toggles and restarts hidden output in place", function()
    local term = Terminal:new({ close_on_exit = false, cmd = "exit 0" }):toggle()
    assert.is_true(vim.wait(3000, function() return term.exit_code == 0 end))
    vim.cmd("ToggleTerm")
    assert.is_false(term:is_open())
    vim.cmd("ToggleTerm")
    assert.is_true(term:is_open())
    term:close()
    local job = term.job_id
    toggle.restart()
    assert.is_false(term:is_open())
    assert.are_not.equal(job, term.job_id)
  end)

  it("ignores a delayed exit from an earlier job on the same object", function()
    local exits = {}
    local term = Terminal:new({ on_exit = function(_, job) exits[#exits + 1] = job end }):toggle()
    local old = term.job_id
    term:shutdown()
    term:open()
    local current = term.job_id
    assert.are_not.equal(current, old)
    fn.jobwait({ old }, 3000)
    local path = temp .. "/ready"
    term:write("echo ok > " .. fn.shellescape(path))
    assert.is_true(vim.wait(3000, function() return fn.filereadable(path) == 1 end))
    assert.is_nil(term.exit_code)
    assert.same({}, exits)
    assert.is_true(term:is_open())
  end)

  it("rechecks ownership after an exit hook starts a replacement job", function()
    local term = Terminal:new({
      on_exit = function(self)
        self.on_exit = nil
        self:restart()
      end,
    }):toggle()
    local old = term.job_id
    term:write("exit 0")
    assert.is_true(vim.wait(3000, function() return term.job_id ~= old end))
    assert.is_true(term:is_open())
    assert.is_nil(term.exit_code)
    assert.equals(term, terms.get(1))
  end)

  it("restores the exact calling window after creating a third split", function()
    local editor = api.nvim_get_current_win()
    toggle.toggle(1)
    toggle.toggle(2)
    api.nvim_set_current_win(editor)
    toggle.exec("echo ok", { id = 3, size = 8, direction = "horizontal", go_back = true })
    assert.equals(editor, api.nvim_get_current_win())
    toggle.exec("echo ok", { id = 3, go_back = false })
    assert.is_true(terms.get(3):is_focused())
  end)

  it("hides duplicated views once and restores just one split", function()
    local count = 0
    local t = Terminal:new({ on_close = function() count = count + 1 end }):toggle()
    vim.cmd("split")
    toggle.toggle()
    assert.equals(1, count)
    assert.equals(1, #api.nvim_list_wins())
    toggle.toggle()
    assert.is_true(t:is_open())
    assert.equals(2, #api.nvim_list_wins())
  end)

  for _, abort in ipairs({ false, true }) do
    it(
      "preserves a repurposed split when its size callback " .. (abort and "fails" or "returns"),
      function()
        local editor, draft = api.nvim_get_current_win(), api.nvim_create_buf(true, false)
        local changed
        toggle.setup({
          persist_size = false,
          size = function()
            changed = api.nvim_get_current_win()
            api.nvim_win_set_buf(changed, draft)
            api.nvim_buf_set_lines(draft, 0, -1, false, { "during open" })
            if abort then error("size aborted") end
            return 8
          end,
        })
        local term = Terminal:new({ direction = "horizontal" })
        term:spawn()
        local job, buf = term.job_id, term.bufnr
        assert.has_error(function() term:open() end)
        assert.equals(editor, api.nvim_get_current_win())
        assert.equals(draft, api.nvim_win_get_buf(changed))
        assert.is_true(vim.bo[draft].modified)
        assert.same({ "during open" }, api.nvim_buf_get_lines(draft, 0, -1, false))
        assert.same({}, fn.win_findbuf(buf))
        assert.equals(job, term.job_id)
        assert.equals(-1, fn.jobwait({ job }, 0)[1])
        api.nvim_buf_delete(draft, { force = true })
      end
    )
  end

  it("does not replace unsaved edits in a file called new", function()
    vim.cmd.cd(temp)
    vim.cmd("edit new")
    local buf = api.nvim_get_current_buf()
    api.nvim_buf_set_lines(buf, 0, -1, false, { "unsaved" })
    vim.cmd("hide enew")
    toggle.toggle(1, nil, nil, "tab")
    assert.equals("unsaved", api.nvim_buf_get_lines(buf, 0, -1, false)[1])
    api.nvim_buf_delete(buf, { force = true })
  end)

  it("adopts a live job after its owner tab closes", function()
    toggle.setup({ scope = "tab" })
    vim.cmd("tabnew")
    local t = Terminal:new():toggle()
    local job = t.job_id
    vim.cmd("tabclose")
    toggle.focus()
    assert.is_true(t:is_focused())
    assert.equals(api.nvim_get_current_tabpage(), t.tabpage)
    assert.equals(job, t.job_id)
  end)

  it("updates a float's title immediately and calls on_close once", function()
    local closes = 0
    local t = Terminal:new({
      direction = "float",
      display_name = "old",
      on_close = function() closes = closes + 1 end,
    }):toggle()
    vim.cmd("1ToggleTermSetName renamed")
    assert.equals("renamed", api.nvim_win_get_config(t.window).title[1][1])
    t:close()
    assert.equals(1, closes)
  end)

  it("applies the winbar to background jobs and refreshes live mappings", function()
    toggle.setup({ open_mapping = { "<F4>", "<F5>" }, winbar = { enabled = true } })
    toggle.exec("echo ok", { open = false })
    toggle.focus(1)
    local term = terms.get(1)
    local job = term.job_id
    assert.is_truthy(vim.wo.winbar:find("toggleterm", 1, true))
    assert.are_not.equal("", fn.maparg("<F4>", "t"))
    vim.keymap.set("n", "<F5>", "custom")
    toggle.setup({ open_mapping = "<F6>", insert_mappings = false, shade_terminals = false })
    assert.equals("", fn.maparg("<F4>", "n"))
    assert.equals("", fn.maparg("<F4>", "t"))
    assert.equals("", fn.maparg("<F4>", "i"))
    assert.equals("custom", fn.maparg("<F5>", "n"))
    assert.are_not.equal("", fn.maparg("<F6>", "t"))
    assert.equals("", vim.wo.winbar)
    assert.is_nil(require("toggleterm.config").highlights.StatusLine.guibg)
    assert.equals(job, term.job_id)
    vim.keymap.del("n", "<F5>")
    toggle.setup()
  end)

  it("checks invalid configuration and Ex arguments before side effects", function()
    toggle.setup({ open_mapping = "<F6>" })
    local mapping = fn.maparg("<F6>", "n")
    assert.are_not.equal("", mapping)
    for _, opts in ipairs({
      { winbar = { name_formatter = true } },
      { open_mapping = { "<F7>", "" } },
      { shell = " " },
      { on_create = "hook" },
      { highlights = { Normal = { gui = true } } },
      { env = "PATH" },
      { shade_filetypes = "none" },
      { shade_terminals = 1 },
      { float_opts = { winblend = 101 } },
      { scope = "window" },
      { direction = "down" },
      { size = 0 },
      { float_opts = { height = -2 } },
      { close_on_exit = "false" },
    }) do
      assert.has_error(function() toggle.setup(opts) end)
      assert.equals(mapping, fn.maparg("<F6>", "n"))
      assert.equals("<F6>", require("toggleterm.config").open_mapping)
    end
    for _, arg in ipairs({ "cmd=ls", "go_back=0", "open=1" }) do
      assert.has_error(function() vim.cmd("TermNew " .. arg) end)
      assert.has_error(function() vim.cmd("ToggleTerm " .. arg) end)
    end
    for _, arg in ipairs({ "open=false", "go_back=2", "size=abc", "direction=bad" }) do
      assert.has_error(function() vim.cmd("TermExec cmd=ls " .. arg) end)
    end
    assert.same({}, terms.get_all(true))
  end)

  it("sends explicit ranges once, even after an unrelated selection", function()
    toggle.setup({ scope = "tab" })
    local output = temp .. "/out"
    api.nvim_buf_set_lines(
      0,
      0,
      -1,
      false,
      { "echo one >> " .. output, "echo two >> " .. output, "echo three >> " .. output }
    )
    vim.cmd("normal! ggV\027")
    vim.cmd("2,3ToggleTermSendVisualLines")
    assert.is_true(
      vim.wait(
        3000,
        function() return fn.filereadable(output) == 1 and #fn.readfile(output) >= 2 end
      )
    )
    assert.same({ "two", "three" }, fn.readfile(output))
  end)

  it("sends multibyte, blockwise and large selections with one write per batch", function()
    local t = Terminal:new({ newline_chr = "\r\n" })
    t:spawn()
    local writes = {}
    local send = fn.chansend
    fn.chansend = function(_, data) writes[#writes + 1] = data end
    local ok, err = pcall(function()
      api.nvim_buf_set_lines(0, 0, -1, false, { "café", "data" })
      vim.cmd("normal! gg0v3l")
      toggle.send_lines_to_terminal("visual_selection", true)
      vim.cmd("normal! gg0\022jl")
      toggle.send_lines_to_terminal("visual_selection", false)
      local lines = {}
      for i = 1, 10000 do
        lines[i] = "  echo test  "
      end
      api.nvim_buf_set_lines(0, 0, -1, false, lines)
      vim.cmd("1,10000ToggleTermSendVisualLines")
    end)
    fn.chansend = send
    assert(ok, err)
    assert.same({ "café\r\n", "ca\r\nda\r\n", ("echo test\r\n"):rep(10000) }, writes)
  end)
end)
