local M = {}

function M.reset_terminals()
  -- Reap test shells before wiping their buffers. A pending PTY read from
  -- the previous case can otherwise stall the next vim.wait() on 0.13.
  for _, term in ipairs(require("toggleterm.terminal").get_all(true)) do
    if term.job_id and vim.fn.jobwait({ term.job_id }, 0)[1] == -1 then
      vim.fn.jobstop(term.job_id)
      assert(vim.fn.jobwait({ term.job_id }, 5000)[1] ~= -1, "test terminal failed to stop")
    end
    term:shutdown()
  end
end

return M
