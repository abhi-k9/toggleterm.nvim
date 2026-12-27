local M = {}

-- The parent test runner and each spec process load this file. Resolve the
-- checkout relative to the file so both find the same runtime and dependencies.
function M.root(root)
  local f = debug.getinfo(1, "S").source:sub(2)
  return vim.fn.fnamemodify(f, ":p:h:h") .. "/" .. (root or "")
end

-- Fetch exactly the tested revision. A failed clone should fail the suite
-- immediately instead of producing a confusing "PlenaryBustedDirectory" error.
local function load_plenary()
  -- Use the host's runner. It waits for the spec process and its pipes
  -- after a timeout, even when the editor is blocked in a native call.
  local revision = "aa13cae9df7a941209e80d4f3cea4508967d61a3"
  local path = M.root(".tests/site/pack/deps/start/plenary.nvim")
  vim.fn.mkdir(path, "p")
  local function git(...)
    local output = vim.fn.system({ "git", "-C", path, ... })
    assert(vim.v.shell_error == 0, output)
    return vim.trim(output)
  end
  if not vim.uv.fs_stat(path .. "/.git") then git("init", "-q") end
  if vim.fn.systemlist({ "git", "-C", path, "rev-parse", "HEAD" })[1] ~= revision then
    git("fetch", "--depth=1", "https://github.com/abhi-k9/plenary.nvim.git", revision)
    git("checkout", "--detach", revision)
  end
end

function M.setup()
  vim.cmd([[set runtimepath=$VIMRUNTIME]])
  vim.opt.runtimepath:append(M.root())
  vim.opt.packpath = { M.root(".tests/site"), vim.env.VIMRUNTIME }
  load_plenary()
  vim.env.XDG_CONFIG_HOME = M.root(".tests/config")
  vim.env.XDG_DATA_HOME = M.root(".tests/data")
  vim.env.XDG_STATE_HOME = M.root(".tests/state")
  vim.env.XDG_CACHE_HOME = M.root(".tests/cache")
end

vim.o.swapfile = false

M.setup()
