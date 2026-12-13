-- Standalone entry point for lazy loaders. Keep this file free of runtime
-- imports. Both cold and warm calls get the original Ex argument table, so
-- counts cannot accidentally become line ranges or lose their quoting.
local M = {}

---@param load fun():table initialize the plugin if needed and return its Lua API
function M.register(load)
  local function register(name, options, run)
    vim.api.nvim_create_user_command(name, function(opts) run(load(), opts) end, options)
  end
  local function complete(kind)
    return function(...)
      load()
      return require("toggleterm.commandline")[kind](...)
    end
  end
  local function counted(description, handler)
    return {
      count = true,
      desc = description,
      nargs = handler and "*" or 0,
      complete = handler and complete(handler),
    }
  end

  register(
    "ToggleTerm",
    counted("Toggle a terminal by ID or the saved view", "toggle_term_complete"),
    function(t, o) t.toggle_command(o.args, o.count) end
  )
  register(
    "TermNew",
    counted("Open a new terminal", "toggle_term_complete"),
    function(t, o) t.new_command(o.args) end
  )
  register(
    "TermExec",
    counted("Send a command to a shell", "term_exec_complete"),
    function(t, o) t.exec_command(o.args, o.count) end
  )
  register("TermFocus", counted("Show or focus a terminal"), function(t, o) t.focus(o.count) end)
  register(
    "TermRestart",
    counted("Restart an exited terminal"),
    function(t, o) t.restart(o.count) end
  )
  register(
    "TermHide",
    counted("Hide a window and keep the terminal"),
    function(t, o) t.hide(o.count) end
  )
  register(
    "TermNext",
    { bang = true, desc = "Next terminal by ID" },
    function(t, o) t.next(o.bang) end
  )
  register(
    "TermPrev",
    { bang = true, desc = "Previous terminal by ID" },
    function(t, o) t.prev(o.bang) end
  )
  register(
    "ToggleTermToggleAll",
    { bang = true, desc = "Toggle all listed terminals" },
    function(t) t.toggle_all() end
  )

  local function picker(name, manage, desc)
    register(
      name,
      { bang = true, nargs = "?", complete = "dir", desc = desc },
      function(t, o)
        t.select({
          include_hidden = o.bang,
          project = o.args ~= "" and o.args or nil,
          manage = manage,
        })
      end
    )
  end
  picker("TermSelect", false, "Focus a terminal, optionally under a project path")
  picker("TermManage", true, "Focus, rename, hide or restart a terminal")
  register(
    "ToggleTermSetName",
    { count = true, nargs = "?", desc = "Rename a terminal" },
    function(t, o) t.rename(o.count, o.args) end
  )

  local function send(name, kind, range)
    register(
      name,
      { range = range, nargs = "?", desc = "Send text to a terminal" },
      function(t, o) t.send_lines_to_terminal(kind, true, o) end
    )
  end
  send("ToggleTermSendVisualLines", "visual_lines", true)
  send("ToggleTermSendVisualSelection", "visual_selection", true)
  send("ToggleTermSendCurrentLine", "single_line", false)
end

return M
