local terminal = require("toggleterm.terminal")

describe("PTY startup", function()
  after_each(require("tests.helpers").reset_terminals)

  it("can shut down a fresh PTY before its first output", function()
    for _ = 1, 8 do
      local term = terminal.Terminal:new({ hidden = true })
      term:spawn()
      local id, buf = term.job_id, term.bufnr
      -- No prompt, write or event-loop turn between spawn and teardown.
      term:shutdown()
      local status = vim.fn.jobwait({ id }, 5000)[1]
      assert.is_true(status == -3 or status >= 0, "job was neither collected nor exited")
      assert.is_false(vim.api.nvim_buf_is_valid(buf))
      assert.is_nil(terminal.get(term.id, true))
    end
  end)

  if vim.fn.has("linux") == 1 then
    it("reports a stuck fork and rolls back only its buffer once safe", function()
      local term = terminal.Terminal:new({ hidden = true })
      local open, failed = io.open, nil
      -- Hold only this child's procfs observation in the pre-exec state.
      -- Include parentheses in comm and leave the real job and waits intact.
      local stat = ("1 (a ) b) R %d 0 0 0 0 64%s 1\n"):format(vim.fn.getpid(), (" 0"):rep(24))
      io.open = function(path, mode)
        if
          term.bufnr
          and path == "/proc/" .. tostring(vim.b[term.bufnr].terminal_job_pid) .. "/stat"
        then
          failed = term.bufnr
          return { read = function() return stat end, close = function() end }
        end
        return open(path, mode)
      end
      local ok, err = pcall(term.spawn, term)
      io.open = open
      assert.is_false(ok)
      assert.matches("SIGHUP", tostring(err))
      assert.is_nil(terminal.get(term.id, true))
      assert.is_true(vim.api.nvim_buf_is_valid(failed))

      term:spawn()
      assert.is_true(vim.wait(3000, function() return not vim.api.nvim_buf_is_valid(failed) end))
      assert.equals(term, terminal.get(term.id, true))
      assert.equals(-1, vim.fn.jobwait({ term.job_id }, 0)[1])
    end)
  end
end)
