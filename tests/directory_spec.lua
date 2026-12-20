-- Check the child process, not just the path stored on the Terminal object.
local api, fn, uv = vim.api, vim.fn, vim.uv
local tt = require("toggleterm")
local terms = require("toggleterm.terminal")
local reset = require("tests.helpers").reset_terminals
local root, bad, alias, cwd, old_env

local function marker(path, label)
  fn.mkdir(path, "p")
  fn.writefile({ label }, path .. "/marker.txt")
end

local function read_result(name, expected)
  local path = root .. "/" .. name
  assert.is_true(
    vim.wait(3000, function() return fn.filereadable(path) == 1 and #fn.readfile(path) > 0 end, 10),
    "no shell output for " .. name
  )
  assert.same({ expected }, fn.readfile(path))
end

local function exec(id, dir, name)
  vim.cmd(('%dTermExec cmd="cat marker.txt > %s/%s" dir="%s" open=0'):format(id, root, name, dir))
end

local function state()
  return { api.nvim_get_current_win(), api.nvim_list_bufs(), api.nvim_list_wins(), fn.winlayout() }
end

describe("Terminal directory resolution", function()
  before_each(function()
    root, cwd, old_env = fn.tempname(), fn.getcwd(), vim.env.TT_PATH
    bad, alias = root .. "/missing/../src", root .. "/alias/../src"
    marker(root .. "/src", "sibling")
    marker(root .. "/other/src", "target")
    fn.mkdir(root .. "/other/build", "p")
    assert(uv.fs_symlink("other/build", root .. "/alias"))
    tt.setup({ shell = "/bin/sh", start_in_insert = false })
  end)

  after_each(function()
    reset()
    vim.cmd("silent! tabonly!")
    vim.cmd("silent! only!")
    vim.cmd("enew!")
    vim.cmd.cd(fn.fnameescape(cwd))
    vim.env.TT_PATH = old_env
    fn.delete(root, "rf")
  end)

  it(
    "rejects missing and non-directory parents before creating a job or changing the view",
    function()
      local before = state()
      assert.has_error(function() exec(7, bad, "wrong") end)
      assert.has_error(function() vim.cmd("ToggleTerm dir=" .. bad) end)
      assert.has_error(function() vim.cmd("7ToggleTerm direction=float dir=" .. bad) end)
      assert.has_error(function() vim.cmd("TermNew dir=" .. root .. "/src/marker.txt/../..") end)
      assert.has_error(function() terms.Terminal:new({ hidden = true, dir = bad }):spawn() end)
      vim.env.TT_PATH = root .. "/missing"
      assert.has_error(function() exec(8, "$TT_PATH/../src", "wrong") end)
      assert.same(before, state())
      assert.same({}, terms.get_all(true))
      assert.equals(0, fn.filereadable(root .. "/wrong"))
    end
  )

  it(
    "follows symlinks before parent traversal and preserves a running job on invalid reuse",
    function()
      exec(3, alias, "first")
      read_result("first", "target")
      local t = terms.get(3)
      local before, job, buf = state(), t.job_id, t.bufnr
      assert.has_error(function() exec(3, bad, "wrong") end)
      assert.has_error(function() t:change_dir(bad) end)
      assert.has_error(function() vim.cmd("3ToggleTerm dir=" .. bad) end)
      assert.same(before, state())
      assert.equals(job, t.job_id)
      assert.equals(buf, t.bufnr)
      -- This write also fences all earlier input to the same PTY.
      exec(3, root .. "/src", "again")
      read_result("again", "target")
      assert.equals(0, fn.filereadable(root .. "/wrong"))
      t:change_dir(root .. "/src")
      t:write("cat marker.txt > " .. root .. "/changed")
      read_result("changed", "sibling")
      t:change_dir(alias)
      t:write("cat marker.txt > " .. root .. "/back")
      read_result("back", "target")
    end
  )

  it(
    "prefers literal quoted names including variables, Ex characters and POSIX backslashes",
    function()
      vim.env.TT_PATH = "src"
      marker(root .. "/$TT_PATH", "literal")
      local special = root .. "/λ [1] % # a\\b"
      marker(special, "special")
      marker(root .. "/λ [1] % # ab", "wrong")
      exec(1, root .. "/$TT_PATH", "literal")
      read_result("literal", "literal")
      exec(2, special, "special")
      read_result("special", "special")
      vim.env.TT_PATH = root
      exec(3, "$TT_PATH/λ [1] % # a\\b", "combined")
      read_result("combined", "special")
      assert.has_error(function() exec(4, root .. "/s\\rc", "wrong") end)
    end
  )

  it(
    "expands requested environment, home and Ex paths without simplifying parents first",
    function()
      vim.env.TT_PATH = root .. "/alias"
      exec(1, "$TT_PATH/../src", "env")
      read_result("env", "target")
      vim.env.TT_PATH = root .. "/other/src"
      exec(2, "${TT_PATH}", "braced")
      read_result("braced", "target")
      vim.cmd.edit(fn.fnameescape(root .. "/src/marker.txt"))
      exec(3, "%:p:h", "current")
      read_result("current", "sibling")
      marker(root .. "/src/a\\b", "backslash")
      marker(root .. "/src/ab", "wrong")
      exec(5, "%:p:h/a\\b", "escaped")
      read_result("escaped", "backslash")
      vim.cmd.edit(fn.fnameescape(root .. "/other/src/marker.txt"))
      exec(4, "#:p:h", "alternate")
      read_result("alternate", "sibling")
      assert.equals(
        uv.fs_realpath(fn.expand("~")),
        uv.fs_realpath(require("toggleterm.directory").resolve("~"))
      )
    end
  )

  it("resolves relative to the calling scope before opening a float or split", function()
    vim.cmd.cd(fn.fnameescape(root .. "/src"))
    vim.cmd.tabnew()
    vim.cmd.tcd(fn.fnameescape(root .. "/other/src"))
    vim.cmd("TermNew direction=float dir=.")
    local t = terms.get(1)
    t:write("cat marker.txt > " .. root .. "/tab")
    read_result("tab", "target")
    t:close()
    vim.cmd.lcd(fn.fnameescape(root .. "/other"))
    vim.cmd("2ToggleTerm direction=horizontal dir=src")
    terms.get(2):write("cat marker.txt > " .. root .. "/window")
    read_result("window", "target")
    local before = state()
    assert.has_error(function() vim.cmd("ToggleTerm dir=" .. bad) end)
    assert.same(before, state())
    terms.get(2):close()
    vim.cmd.tabprevious()
    exec(3, ".", "global")
    read_result("global", "sibling")
  end)

  it("uses the calling window's directory even when Neovim leaves the process cwd alone", function()
    vim.cmd.cd(fn.fnameescape(root .. "/src"))
    local editor = api.nvim_get_current_win()
    vim.cmd.split()
    local other = api.nvim_get_current_win()
    vim.cmd.lcd(fn.fnameescape(root .. "/other/src"))
    api.nvim_set_current_win(editor)
    api.nvim_win_call(other, function()
      exec(1, ".", "local")
      vim.cmd('2TermExec cmd="cat marker.txt > ' .. root .. '/default" open=0')
      exec(3, "git_dir", "fallback")
    end)
    read_result("local", "target")
    read_result("default", "target")
    read_result("fallback", "target")
    assert.equals(editor, api.nvim_get_current_win())
    assert.equals(root .. "/src", fn.getcwd())
  end)

  it("refuses input to a removed directory and allows a deliberate recovery", function()
    local literal = root .. "/$TT_PATH"
    vim.env.TT_PATH = "src"
    marker(literal, "literal")
    local t = terms.Terminal:new({ dir = literal, hidden = true })
    t:spawn()
    local before, job = state(), t.job_id
    fn.delete(literal, "rf")
    assert.has_error(function() vim.cmd('1TermExec cmd="touch ' .. root .. '/wrong"') end)
    assert.has_error(function() t:change_dir(literal) end)
    assert.same(before, state())
    t:change_dir(alias)
    t:write("cat marker.txt > " .. root .. "/recovered")
    read_result("recovered", "target")
    assert.equals(job, t.job_id)
    assert.equals(0, fn.filereadable(root .. "/wrong"))
    t:shutdown()
    fn.delete(root .. "/other/src", "rf")
    assert.has_error(function() t:spawn() end)
  end)

  it("uses a linked worktree for git_dir and project-local selection", function()
    local repo, tree = root .. "/repo", root .. "/linked worktree"
    local function git(...)
      local output = fn.system({ "git", "-C", repo, ... })
      assert.equals(0, vim.v.shell_error, output)
    end
    fn.mkdir(repo)
    git("init", "-q")
    git(
      "-c",
      "user.name=Fixture",
      "-c",
      "user.email=test@example.org",
      "commit",
      "--allow-empty",
      "-m",
      "fixture"
    )
    git("worktree", "add", "--detach", tree)
    marker(repo, "main")
    marker(tree, "linked")
    fn.mkdir(tree .. "/nested")
    vim.cmd.edit(fn.fnameescape(tree .. "/nested/file"))
    exec(1, "git_dir", "git")
    read_result("git", "linked")
    exec(2, repo, "main")
    read_result("main", "main")
    local original, selected = vim.ui.select, {}
    vim.ui.select = function(items) selected = items end
    local ok, err = pcall(vim.cmd, "TermSelect git_dir")
    vim.ui.select = original
    assert.is_true(ok, tostring(err))
    assert.same({ terms.get(1) }, selected)
  end)

  it("keeps a retained log and its literal directory if the directory disappears", function()
    local literal = root .. "/$TT_PATH"
    vim.env.TT_PATH = "src"
    marker(literal, "literal")
    local t = terms.Terminal:new({ dir = literal, cmd = "cat marker.txt", close_on_exit = false })
    t:open()
    assert.is_true(vim.wait(3000, function() return t.exit_code ~= nil end))
    local before, buf, id = state(), t.bufnr, t.job_id
    assert.equals("literal", api.nvim_buf_get_lines(buf, 0, 1, false)[1])
    fn.delete(literal, "rf")
    assert.has_error(function() vim.cmd("1TermRestart") end)
    assert.same(before, state())
    assert.equals(buf, t.bufnr)
    assert.equals(id, t.job_id)
    assert.equals("literal", api.nvim_buf_get_lines(buf, 0, 1, false)[1])
    marker(literal, "recreated")
    vim.cmd("1TermRestart")
    assert.is_true(vim.wait(3000, function() return t.exit_code ~= nil end))
    assert.equals("recreated", api.nvim_buf_get_lines(t.bufnr, 0, 1, false)[1])
  end)
end)
