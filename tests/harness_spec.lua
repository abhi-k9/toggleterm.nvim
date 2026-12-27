-- A timed-out spec must be collected even when it is the last one.
if vim.fn.has("linux") == 0 then return end

describe("Plenary timeout cleanup", function()
  it("waits for a blocked spec editor before the runner exits", function()
    local dir = vim.fn.tempname()
    assert.equals(1, vim.fn.mkdir(dir))
    local marker = dir .. "/started"
    local deadline = 1500
    -- Model a native call that cannot process SIGTERM before the deadline.
    -- Bound its lifetime even if the runner fails to collect it.
    vim.fn.writefile({
      ("vim.fn.writefile({ tostring(vim.fn.getpid()) }, %q)"):format(marker),
      ("vim.uv.sleep(%d)"):format(3 * deadline),
    }, dir .. "/blocked_spec.lua")
    local result = vim
      .system({
        vim.v.progpath,
        "--headless",
        "-i",
        "NONE",
        "-u",
        "tests/minimal_init.lua",
        "-c",
        ("PlenaryBustedDirectory %s {minimal_init = 'tests/minimal_init.lua', sequential = true, timeout = %d}"):format(
          dir,
          deadline
        ),
      }, { text = true })
      :wait(10000)
    local output = result.stdout .. result.stderr
    assert.equals(0, result.signal, output)
    assert.equals(1, result.code, output)
    assert.equals(1, vim.fn.filereadable(marker), output)
    local pid = assert(tonumber(vim.fn.readfile(marker)[1]))
    -- A zombie still has a proc entry. Exit status alone cannot prove reaping.
    local _, _, err = vim.uv.fs_stat("/proc/" .. pid)
    assert.equals("ENOENT", err, output)
    assert.is_truthy(output:find("Timed out running", 1, true), output)
  end)
end)
