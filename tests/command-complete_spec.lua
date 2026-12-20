describe("command-complete", function()
  local command_complete = require("toggleterm.commandline")
  it("should return the default options", function()
    local results = command_complete.term_exec_complete("", "TermExec ", 9)

    assert.is_equal(
      "cmd=, dir=, direction=, go_back=, name=, open=, size=",
      table.concat(results, ", ")
    )
  end)

  -- Relative-path cases use the checkout itself as their completion fixture.
  describe("helpers", function()
    it("should validate relative paths", function()
      local cwd, no_search_term = command_complete.get_path_parts("")
      assert.is_equal(nil, no_search_term)
      assert.is_equal("", cwd)

      local partial_path, search_term = command_complete.get_path_parts(".github/work")
      assert.is_equal(".github", partial_path)
      assert.is_equal("work", search_term)

      local path_with_slash, _ = command_complete.get_path_parts(".github/")
      assert.is_equal(".github", path_with_slash)

      local path_without_slash, _ = command_complete.get_path_parts(".github")
      assert.is_equal(".github", path_without_slash)
    end)
  end)

  it("offers flags, project roots and literal prefixes", function()
    local function complete(lead)
      return command_complete.term_exec_complete(lead, "TermExec " .. lead, 0)
    end
    assert.same({ "open=0", "open=1" }, complete("open="))
    assert.same({ "go_back=1" }, complete("go_back=1"))
    assert.same({ "direction=vertical" }, complete("direction=v"))
    assert.same({}, complete("direction=["))
    assert.same({}, complete("dir=./["))
    assert.same({ "dir=lua" }, complete("dir=lu"))
    assert.same({ "dir=git_dir" }, complete("dir=git_"))
    assert.is_true(vim.tbl_contains(complete("dir=/"), "dir=/tmp"))
  end)

  it("caches executable names, deduplicates and invalidates after a PATH change", function()
    local path = vim.env.PATH
    local temp = vim.fn.tempname()
    vim.fn.mkdir(temp, "p")
    vim.fn.writefile({ "#!/bin/sh" }, temp .. "/example")
    vim.fn.setfperm(temp .. "/example", "rwx------")
    vim.fn.writefile({ "text" }, temp .. "/excluded")
    local complete = command_complete.term_exec_complete
    local ok, err = pcall(function()
      vim.env.PATH = temp .. ":" .. temp
      assert.same({ "cmd=example" }, complete("cmd=ex", "TermExec cmd=ex", 0))
      vim.fn.delete(temp .. "/example")
      assert.same({ "cmd=example" }, complete("cmd=exa", "TermExec cmd=exa", 0))
      vim.env.PATH = temp
      assert.same({}, complete("cmd=exa", "TermExec cmd=exa", 0))
    end)
    vim.env.PATH = path
    vim.fn.delete(temp, "rf")
    assert(ok, err)
  end)

  it("ignores option-like words in quoted commands during completion", function()
    local input = [[3TermExec cmd="echo dir=foo name=test" open=0 ]]
    assert.same(
      { "dir=", "direction=", "go_back=", "name=", "size=" },
      command_complete.term_exec_complete("", input, #input)
    )
  end)

  it("round trips a directory containing spaces and quotes", function()
    local path = vim.fn.tempname() .. [[ test "folder"]]
    vim.fn.mkdir(path, "p")
    local lead = "dir=" .. path:match("^%S+")
    local options = command_complete.toggle_term_complete(lead, "TermNew " .. lead, 0)
    vim.fn.delete(path, "d")
    assert.equals(1, #options)
    assert.equals(path, command_complete.parse(options[1]).dir)
  end)

  describe("cmd=", function()
    it("should return all the commands in $PATH", function()
      local results = command_complete.term_exec_complete("cmd=", "TermExec cmd=", 16)

      assert.is_not_equal(0, #results)
    end)

    it("should return matching commands in $PATH", function()
      local results = command_complete.term_exec_complete("cmd=m", "TermExec cmd=m", 16)

      assert.is_not_equal(0, #results)
      assert.is_true(vim.tbl_contains(results, "cmd=mv"))
      assert.is_true(vim.tbl_contains(results, "cmd=mkdir"))
    end)
  end)

  describe("dir=", function()
    it("should return all directories in the cwd", function()
      local results = command_complete.term_exec_complete("dir=", "TermExec dir=", 16)

      assert.is_not_equal(0, #results)
    end)

    it("should return matching subdirectories", function()
      local results =
        command_complete.term_exec_complete("dir=.github/wor", "TermExec dir=.github/wor", 27)

      assert.is_equal("dir=.github/workflows", table.concat(results, ", "))
    end)

    it("should handle empty dir values", function()
      local results = command_complete.term_exec_complete("dir", "TermExec dir", 15)

      assert.is_not_equal(0, #results)
    end)
  end)

  describe("directions=", function()
    it("should return all directions", function()
      local results = command_complete.term_exec_complete("direction=", "TermExec direction=", 19)

      assert.equal(
        table.concat({
          "direction=float",
          "direction=horizontal",
          "direction=tab",
          "direction=vertical",
        }, ", "),
        table.concat(results, ", ")
      )
    end)

    it("should return partially typed directions", function()
      local results =
        command_complete.term_exec_complete("direction=ver", "TermExec direction=ver", 22)

      assert.equal("direction=vertical", table.concat(results, ", "))
    end)
  end)
end)
