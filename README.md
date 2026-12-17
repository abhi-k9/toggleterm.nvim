<!-- panvimdoc-ignore-start -->

<h1 align="center">
  toggleterm.nvim
</h1>

<!-- panvimdoc-ignore-end -->

<!-- panvimdoc-ignore-start -->

<p align="center">A <i>neovim</i> plugin to persist and toggle multiple terminals during an editing session</p>

<!-- panvimdoc-ignore-end -->

<!-- panvimdoc-ignore-start -->

![toggleterm in action](https://user-images.githubusercontent.com/22454918/224485816-8b0cb1b8-b0e6-4da6-9d71-a7299d39f1a0.gif)

<!-- panvimdoc-ignore-end -->

<!-- panvimdoc-ignore-start -->

New contributors can run a local checkout, trace a terminal from command to shell, and run the tests with the [developer guide](CONTRIBUTING.md).

<!-- panvimdoc-ignore-end -->

## Requirements

This fork requires Neovim 0.12 or newer. Linux CI tests 0.12, 0.13 and nightly.
Windows and macOS run a terminal smoke test on 0.13. Git is optional for users.
Install it to enable project-root lookup with `dir=git_dir`.

## Installation

Install `abhi-k9/toggleterm.nvim` from
the `main` branch and call `setup` to register the commands. Choose one of the
following examples for your plugin manager.

With lazy.nvim, add this entry to your plugin list. The `opts` table is passed to
`require("toggleterm").setup()`.

```lua
{ "abhi-k9/toggleterm.nvim", branch = "main", opts = {} }
```

With packer.nvim, add this inside your startup function.

```lua
use {
  "abhi-k9/toggleterm.nvim",
  branch = "main",
  config = function() require("toggleterm").setup() end,
}
```

With vim-plug, put the declaration between your existing `plug#begin()` and
`plug#end()` calls.

```vim
Plug 'abhi-k9/toggleterm.nvim', { 'branch': 'main' }
```

After `plug#end()`, enable the plugin once it is installed.

```vim
lua require("toggleterm").setup()
```

### Moving from akinsho/toggleterm.nvim

1. Check `:version`, then change the plugin source to `abhi-k9/toggleterm.nvim`.
   Track `main` and remove any upstream tag pin. Keep just one copy on the runtime path.
2. Keep your `require("toggleterm")` calls and mappings. Combine separate setup
   calls into one table because each call starts from the defaults.
3. Update your plugin manager's lockfile and restart Neovim. Check
   `:lua print(vim.inspect(vim.api.nvim_get_runtime_file("lua/toggleterm.lua", true)))`
   if a fork command is missing.

Existing positional Lua calls still work. This fork adds tab scope, background
execution, navigation, retained output and explicit restarts. Invalid directories
now raise an error, so check any paths generated in your configuration.

## Quick start

1. In Normal mode, run `:1ToggleTerm name=shell`. A horizontal split opens.
   Type `echo hello` at the shell prompt.
2. Press `Ctrl-\` followed by `Ctrl-N` to enter Terminal-Normal mode, then run
   `:1ToggleTerm` to hide the split. The shell keeps running.
3. Run `:1TermFocus` to return to that shell and its output. Running the same
   command again keeps the terminal open.
4. From Normal mode, run `:2TermExec cmd="echo second terminal" open=0`.
   This starts a second shell in the background. Run `:2TermFocus` to see its output.

For command help inside Neovim, use `:help :ToggleTerm` or `:help :TermExec`.

### Count-aware lazy loading

With lazy.nvim, use the following spec if you want the plugin to load on
the first command. It registers each command with its real count, range,
bang and completion rules. For example, `:42TermFocus` works on a one-line
buffer. No terminal starts during registration.

```lua
{
  "abhi-k9/toggleterm.nvim",
  branch = "main",
  lazy = true,
  opts = {},
  init = function(plugin)
    dofile(plugin.dir .. "/lua/toggleterm/commands.lua").register(function()
      require("lazy").load({ plugins = { plugin.name } })
      return require("toggleterm")
    end)
  end,
}
```

Use a single registration mechanism. Omit lazy.nvim's generic `cmd` list
when using this entry point. Other loaders can call the same `register(load)`
function with a callback that initializes Toggleterm and returns its Lua API.

## Setup

The commands work with `setup()` and no options. To add a toggle key, pass
the following options to your existing setup call (or use them as lazy.nvim's
`opts` table).

```lua
require("toggleterm").setup({
  open_mapping = [[<C-\>]],
  direction = "horizontal",
  size = 15,
})
```

Press the mapping to hide the visible terminal windows or restore the saved view.
In Normal mode, prefix the mapping with a terminal ID. For example,
`2<C-\>` toggles just terminal 2. Insert and Terminal mode mappings take no
count. To keep the key available in either mode, set `insert_mappings` or
`terminal_mappings` to `false` respectively. To bind more than one key, pass a
list such as `open_mapping = { [[<C-\>]], [[<C-¥>]] }`.

Calling `setup()` again replaces the previous preferences. It refreshes mappings,
highlights, float geometry and winbars on existing terminals. Live jobs keep
their process settings and per-terminal callbacks. Omit `open_mapping` to remove
the plugin's toggle mappings. A mapping you replaced yourself is left in place
when you move or disable the plugin binding.

### Configuration reference

- **Layout.** `direction` defaults to `"horizontal"` and also accepts
  `"vertical"`, `"float"` and `"tab"`. Split `size` defaults to 12 rows or
  columns. It can also be a function of the terminal, such as
  `size = function(term) return term.direction == "vertical" and 40 or 12 end`.
  `persist_size = true` remembers the last size for each split direction.
  `responsiveness.horizontal_breakpoint` sets the editor width below which
  horizontal terminals stack vertically. Its default of 0 disables the breakpoint.
- **Focus and input.** `scope` defaults to `"global"`. Set it to `"tab"` for
  separate terminal lists and toggle history in each tab. `start_in_insert`,
  `persist_mode`, `insert_mappings` and `terminal_mappings` default to `true`.
  With `persist_mode`, a terminal remembers its input mode when you return.
- **Shell and environment.** `shell` defaults to `vim.o.shell` and also accepts
  a function returning the shell command. Use `env` to supply environment
  variables. Set `clear_env = true` to start with only those variables.
  New terminals use the editor's working directory unless you specify `dir`.
  `autochdir = true` updates a running shell's directory when you reopen it.
- **Process exit.** `close_on_exit = true` closes the window and deletes the
  buffer when the shell or custom process exits. Use `false` to keep its output
  in the buffer, or `"on_success"` to keep failed jobs available in `:TermSelect`
  until you wipe their buffers. A command sent to an interactive shell can
  finish while the shell continues to run.
- **Appearance.** `hide_numbers` and `auto_scroll` default to `true`.
  `shade_terminals`, `shade_filetypes`, `shading_factor` (default -30) and
  `shading_ratio` (default -3) control background shading. To supply your own
  background, set `shade_terminals = false` and use `highlights`, for example
  `highlights = { Normal = { guibg = "#202020" } }`.
- **Floating windows.** Set `float_opts.border` to a Neovim border style or
  `"curved"`. The default is `"single"`. Set `width`, `height`, `row` and
  `col` to numbers or functions of the terminal. `winblend` controls
  transparency and `zindex` controls stacking. Use
  `title_pos` to place a named terminal's title at `"left"`, `"center"` or `"right"`.
- **Winbar.** Use `winbar = { enabled = true }`
  to show terminal names above splits. Supply `winbar.name_formatter` as a
  function taking a terminal and returning the text to display.
- **Callbacks.** `on_create(term)` runs after spawning the job. `on_open(term)`
  and `on_close(term)` run when opening and closing the window.
  `on_stdout(term, job, data, event)` and `on_stderr(term, job, data, event)`
  receive lists of output lines. `on_exit(term, job, exit_code, event)`
  receives the process exit status.

## Usage

### `ToggleTerm`

<!-- panvimdoc-include-comment
```vimdoc
*:ToggleTerm*
```
-->

A number selects a terminal by ID. Without a number, `:ToggleTerm` hides the
visible group or restores the previous view and its focus. With no saved view
it opens the first listed terminal or starts a shell.

```vim
:2ToggleTerm size=40 dir=~/Desktop direction=vertical name=desktop
```

`dir` sets the directory for a new job. A missing or empty explicit directory
stops the command before any job starts or receives input. A running job keeps
its current directory. To change it deliberately, use `term:change_dir(path)`.
Use `dir=git_dir` to start at the current file's Git worktree root. If Git
is missing or the file is outside a worktree, this uses the editor's working directory.

Relative paths start in the invoking window's effective directory, including
`:lcd` and `:tcd`. Every intermediate directory must exist. For example,
`missing/../src` fails if `missing` is absent. If `alias` points to
`other/build`, `alias/../src` reaches `other/src`.

An existing literal directory wins, even when quoted or named `$PROJECT`.
Otherwise you can use `~`, `$PROJECT`, `${PROJECT}` or a filename modifier
such as `%:p:h` for the current file's directory. Quote paths with spaces.

```vim
:TermNew dir="%:p:h" direction=horizontal
:4TermExec cmd="git status" dir="$PROJECT/my worktree" open=0
```

`size` is a positive integer giving the height of a horizontal split or the
width of a vertical split. `direction` can be `horizontal`, `vertical`,
`float` or `tab`. Both options apply when opening the window.

Use `name` when creating a terminal to give it a display name in `:TermSelect`.
To rename an existing terminal, run `:ToggleTermSetName`.

`size` and `direction` are ignored if the command closes a terminal.

#### Caveats

- Having multiple terminals with different directions open at the same time is unsupported.

### `ToggleTermToggleAll`

<!-- panvimdoc-include-comment
```vimdoc
*:ToggleTermToggleAll*
```
-->

If any listed terminal in the current scope is open, this closes its terminal
windows. Otherwise it opens every listed terminal in that scope. Use plain
`:ToggleTerm` to restore just the previously visible group.
Wiping a terminal removes it from that history. A background job that later
receives its ID does not inherit the old group's membership or last focus.
Restarting a retained terminal keeps its place in the group.

### `TermExec`

<!-- panvimdoc-include-comment
```vimdoc
*:TermExec*
```
-->

Run a shell command in a numbered terminal. Quote values that contain spaces. Unknown, duplicate or partially quoted options fail before execution.

```vim
:2TermExec cmd="git status" dir=git_dir
```

The count selects the terminal. Without a count, `:TermExec` uses the
lowest running, listed ID in scope. It starts a shell if none is running.
A numbered send to a completed job gives a restart hint and preserves the output.
Quoted commands support Neovim command-line expansion. For example,
`cmd="echo %:p"` includes the current file's full path. Escape a literal
`%` with a backslash. See `:help expandcmd()`.

Use the same `dir`, `size`, `direction` and `name` options as `:ToggleTerm`.
If the job's last known directory disappears, `:TermExec` stops before
sending input. Restore the directory, call `term:change_dir(path)` at a
shell prompt or start another shell with `:TermNew`. Restarting a retained
job checks the stored literal path again and keeps the log on failure.

Tab completion suggests unused options, literal directory prefixes, `git_dir`,
directions, `0` or `1` flags and executables. The executable list refreshes
after five seconds or a change to `PATH`, `PATHEXT` or the working directory.

By default, focus is returned to the original window after executing the command
(except for floating terminals). Use argument `go_back=0` to disable this behaviour.

Use `open=0` to send a command in the background. A new terminal starts without a window and remains available in `:TermSelect`. An existing terminal keeps its visibility and focus, and neither window hook runs.

### TermRestart

<!-- panvimdoc-include-comment
```vimdoc
*:TermRestart*
```
-->

Use `:2TermRestart` to replace terminal 2's retained output with a fresh run
of its original process. The ID and visibility stay the same. A shell starts
a fresh session. Commands previously typed into it are never replayed.
Save any output you need before restarting. A synchronous launch failure
keeps the original log, window and exit status. A new process that successfully
starts and then exits has its own output and exit policy. A live job cannot be restarted
this way. With no count the command uses the focused terminal or the last
visited listed terminal in scope.

```lua
local Terminal = require("toggleterm.terminal").Terminal
local build = Terminal:new({ cmd = "make", close_on_exit = "on_success" })
build:open() -- A failure leaves the build log visible.
-- After fixing the build, call build:restart() or use :TermRestart.
```

### TermNew

<!-- panvimdoc-include-comment
```vimdoc
*:TermNew*
```
-->

This command allows you to open a new terminal at the next available count.
It's helpful in combination with `TermSelect` (see below) to work with
terminals without needing to remember numbers. The `size`, `dir`, `direction`
and `name` arguments work the same as in `ToggleTerm`.

### TermSelect

<!-- panvimdoc-include-comment
```vimdoc
*:TermSelect*
```
-->

`:TermSelect` focuses a listed terminal. Rows show the ID, name, shell or
command, running or exit status, window visibility and last known directory.
`:TermSelect!` includes hidden helpers. A hidden window can still have a
running shell. A helper is a terminal registered with `hidden = true`.

```text
#2  build  [shell, running, shown]  /work/app
#5  tests  [command, exit 7, hidden]  /work/app/lib
```

Use `:TermSelect .` for the current directory or `:TermSelect git_dir` for
the current worktree. A directory argument includes descendants and groups
matching jobs by directory, then ID. For example, `:TermSelect /work/app`
includes `/work/app/lib` and excludes `/work/apple`. A project selection
preserves the existing shell directory even with `autochdir` enabled.
Toggleterm knows the directory at launch and changes it sent via
`term:change_dir()`. A manual `cd` inside a running program is invisible to
the picker. The default list remains ordered by ID within your configured scope.

### TermManage and TermHide

<!-- panvimdoc-include-comment
```vimdoc
*:TermManage*
*:TermHide*
```
-->

`:TermManage` opens the same picker followed by an action menu. Focus or
rename a terminal, hide a visible window, or restart an exited job after
confirming replacement of its output. It accepts the same directory and `!`
as `:TermSelect`. Both use `vim.ui.select`, so the stock keyboard interface
works without a separate picker. Cancel any prompt to leave the job alone.
An action waiting on an old job is ignored after a restart or ID reuse.

`:2TermHide` closes terminal 2's window and keeps the job or output.
`:TermHide` targets the focused terminal or last listed focus. In terminal
input mode, press `Ctrl-\` then `Ctrl-N` before entering a command.
`:2ToggleTermSetName build` renames a terminal directly.

### TermFocus, TermNext and TermPrev

<!-- panvimdoc-include-comment
```vimdoc
*:TermFocus*
*:TermNext*
*:TermPrev*
```
-->

Use `:3TermFocus` to open or focus terminal 3. Without a count, `:TermFocus` returns to the last visited non-hidden terminal, falls back to the first, or creates one.
`:TermNext` and `:TermPrev` cycle through terminal IDs in order and wrap at either end. Add `!` to include terminals marked `hidden = true`. The Lua equivalents are `require("toggleterm").focus(id)`, `.next(include_hidden)`, and `.prev(include_hidden)`.

Set `scope = "tab"` to give each tab its own terminal list, split placement, last focus and toggle history. A terminal opened with `direction = "tab"` shares the scope of the tab that launched it. IDs stay unique across Neovim. Numbered commands can still address a terminal from another tab.

Closing an owning tab keeps its jobs alive. A job with a visible window belongs
to that window's surviving tab. Otherwise the first tab to look up its scoped
terminals adopts the job. For example, close a project tab, then run
`:TermSelect` in the tab where you want to continue working.

In global scope, opening a new split can place it alongside a terminal in
another tab. Switching to tab scope uses the tab that received the split.
If you duplicate a terminal with `:split` and close the original window or
use it to edit a file, `:TermFocus` and `:TermSelect` reuse the surviving
view. If several copies remain, recovery prefers the current one.
`:TermHide` hides the tracked terminal view and leaves the editing window
and its unsaved changes alone. The same rules apply to retained output.

For example, run `:3ToggleTerm direction=horizontal`, then `:split`.
Switch the original split to a file and run `:3TermFocus`. The shell keeps
its process and output. If the surviving split is in another tab, its
toggle history follows that tab. An unnumbered `:ToggleTerm` hides all
listed copies in scope and restores one view per terminal.

### Sending lines to the terminal

<!-- panvimdoc-include-comment
```vimdoc
*:ToggleTermSendCurrentLine*
*:ToggleTermSendVisualLines*
*:ToggleTermSendVisualSelection*
```
-->

- `:ToggleTermSendCurrentLine` sends the line under the cursor.
- `:ToggleTermSendVisualLines` sends the full lines touched by a Visual selection.
- `:ToggleTermSendVisualSelection` sends the text between the selection endpoints.

Pass the terminal ID after the command (for example, `:ToggleTermSendCurrentLine 2`).
With no argument, global scope normally uses ID 1. Tab scope uses its lowest
running listed ID. Both skip hidden and completed jobs and start a shell
if needed, including on the first send in an empty tab.

Use `:2,5ToggleTermSendVisualLines 3` to send lines 2 through 5 to terminal 3,
regardless of any earlier Visual selection. Visual selections support UTF-8,
blockwise mode and `'selection'`. An explicit range has only line numbers.
`ToggleTermSendVisualSelection` uses columns when its range matches the Visual
marks and otherwise sends whole lines. Each batch uses one channel write.

To send a selection with its indentation intact, add this Visual mode mapping.

```lua
vim.keymap.set("x", "<leader>s", function()
  local id = vim.v.count > 0 and vim.v.count or nil
  require("toggleterm").send_lines_to_terminal("visual_lines", false, { args = id })
end)
```

To send a motion, set Neovim's operator function. Press `<leader>s` followed by
a motion such as `iw` for a word. Use `<leader>ss` for the current line.

```lua
function _G.toggleterm_send_motion(motion_type)
  require("toggleterm").send_lines_to_terminal(motion_type, false, {})
end

vim.keymap.set("n", "<leader>s", function()
  vim.go.operatorfunc = "v:lua.toggleterm_send_motion"
  return "g@"
end, { expr = true })
vim.keymap.set("n", "<leader>ss", "<Cmd>ToggleTermSendCurrentLine<CR>")
```

The Ex commands trim whitespace at both ends of each line. The Visual and motion callbacks
pass `false` as the second argument to preserve it. This is useful for Python
blocks sent to an IPython shell started with `ipython --no-autoindent`.

<!-- panvimdoc-ignore-start -->

Example:

<!-- panvimdoc-ignore-end -->

<!-- panvimdoc-ignore-start -->

<video src="https://user-images.githubusercontent.com/18753533/159889865-724becab-877b-45a2-898e-820afd6a4ee1.mov" controls="controls" muted="muted" height="640px"></video>

<!-- panvimdoc-ignore-end -->

### ToggleTermSetName

<!-- panvimdoc-include-comment
```vimdoc
*:ToggleTermSetName*
```
-->

Use `:2ToggleTermSetName build` to rename terminal 2 in the picker, winbar and open float title.
Omit the count to pick a terminal, or omit the name to enter one at a prompt.

### Set terminal shading

ToggleTerm shades its windows by default. Set `shade_terminals = false`
to use your own colors. To apply shading to other Neovim terminal buffers,
set `shade_filetypes = { "none", "fzf" }`. The value `"none"` matches
a terminal with an empty filetype.

### Set persistent size

By default, this plugin will persist the size of horizontal and vertical terminals.
Split terminals in the same direction always have the same size.
You can disable this behaviour by setting `persist_size = false` in the setup object.
Disabling this behaviour forces the opening terminal size to the `size` defined in the setup object.

```lua
require'toggleterm'.setup{
  persist_size = false
}
```

### Terminal window mappings

<!-- panvimdoc-include-comment
```vimdoc
*toggleterm-notices*
```
-->

To preserve the native `Ctrl-\` prefix, set `terminal_mappings = false` when
you use that key to toggle from Normal mode. Mapping a single Escape can
intercept input meant for a TUI. Limit such a mapping to the shells that need it.

Use `wincmd` in Terminal mode mappings so `persist_mode` can remember the mode
when you switch windows. Install the mappings on ToggleTerm buffers with a
`FileType` autocommand.

```lua
vim.api.nvim_create_autocmd("FileType", {
  pattern = "toggleterm",
  callback = function(event)
    local opts = { buf = event.buf }
    vim.keymap.set("t", "<Esc>", [[<C-\><C-n>]], opts)
    for _, key in ipairs({ "h", "j", "k", "l" }) do
      vim.keymap.set("t", "<C-" .. key .. ">", "<Cmd>wincmd " .. key .. "<CR>", opts)
    end
  end,
})
```

## Lua API

The options form makes calls with several optional arguments easier to read.

```lua
local tt = require("toggleterm")
tt.exec("git status", {
  id = 2,
  direction = "horizontal",
  size = 15,
  dir = "git_dir",
  name = "git",
  go_back = true,
})
tt.exec({ "echo one", "echo two" }, { id = 2, open = false })
```

All options are optional. `exec` takes a string or a list of lines. `open`
and `go_back` default to `true`. The positional signature remains
`exec(cmd, id, size, dir, direction, name, go_back, open)`.
Lua paths are resolved at the call site. Commands passed through Lua are
sent literally without Ex filename substitution.

- `setup(options)` registers commands, mappings and autocommands.
- `toggle(id, size, dir, direction, name)` toggles one terminal. Omit `id`
  or use zero to toggle the saved group. `toggle_all()` acts on every listed
  terminal in scope. `new(size, dir, direction, name)` uses the first free ID.
- `focus(id)` opens or focuses a terminal. `next(include_hidden)` and
  `prev(include_hidden)` cycle through terminals. `restart(id)` returns the restarted terminal.
- `select({ project = "/work/app", include_hidden = true, manage = true })`
  lists matching jobs and offers actions. Omit any options you do not need.
  `hide(id)` hides the window. `rename(id, name)` prompts for omitted values.
- `send_lines_to_terminal(kind, trim_spaces, args)` reads `single_line`,
  `visual_lines`, `visual_selection` or an operator type (`line`, `char`, `block`).
  Use `{ args = "2" }` for ID 2. The default trims each line.
- `exec_command(args, count)`, `toggle_command(args, count)` and
  `new_command(args)` accept Ex-style argument strings.

### Finding terminals

```lua
local terms = require("toggleterm.terminal")
local shell = terms.get(2, true) -- Include hidden jobs.
if shell and shell.exit_code == nil then shell:write("pwd") end
local active = terms.get_all(false, vim.api.nvim_get_current_tabpage())
```

`get(id, include_hidden)` returns a terminal or `nil`.
`get_all(include_hidden, tabpage)` lists terminals by ID across all tabs unless
you supply an owner tabpage handle. `find(predicate)` returns the first match
in unspecified order, including hidden jobs. `get_focused_id()`,
`get_last_focused()` and `get_toggled_id(position)` report current focus,
the last listed terminal and an ID at a one-based position in scope.
`next_id()` finds the first free ID. `identify(buffer_name)` extracts the ID
and object for a marked terminal name, defaulting to the current buffer.

### Custom Terminals

![lazy git](https://user-images.githubusercontent.com/22454918/116447435-e69f1480-a84f-11eb-86dd-19fa29646aa1.png)
_using [lazygit](https://github.com/jesseduffield/lazygit)_

Toggleterm also exposes the `Terminal` class so that this can be used to create custom terminals
for showing terminal UIs like `lazygit`, `htop` etc.

Pass options to `Terminal:new()` to override the configured defaults for one
terminal. Use `cmd` for the process to launch (it defaults to the configured
shell), `dir` for its working directory, and `display_name` for its picker
label. Per-terminal overrides include `direction`, `float_opts`, `highlights`,
`env`, `clear_env`, `auto_scroll`, `close_on_exit` and the lifecycle callbacks.

Use a list such as `cmd = { "git", "status", "--short" }` to run a
program directly with literal arguments. A string such as `cmd = "git status | less"`
uses the editor shell, including its quoting and redirection. A command
function can return either form. The shell resolver runs once per new shell.
An invalid executable in an argument list or a missing configured shell
fails before a window opens. A command invoked inside a shell can instead
exit with an error. Use `close_on_exit = "on_success"` to inspect it.

#### Custom terminal usage

```lua
local Terminal = require('toggleterm.terminal').Terminal
local lazygit = Terminal:new({ cmd = "lazygit", hidden = true })

vim.keymap.set("n", "<leader>g", function() lazygit:toggle() end, { silent = true })
```

This will create a new terminal, but the specified command is not being run immediately.
The command will run once the terminal is opened. Alternatively `term:spawn()` can be used
to start the command in a background buffer without opening a terminal window yet. Setting
`hidden = true` omits the terminal from the default picker and navigation.
Use the returned object, a numbered `:TermFocus`, or `:TermSelect!` to reach it.

To assign a custom terminal an ID, use `count` and spawn it before addressing
it by number. The following starts lazygit in the background. Open it with
`:5TermFocus` (assuming ID 5 is free).

```lua
local Terminal = require("toggleterm.terminal").Terminal
local lazygit = Terminal:new({ cmd = "lazygit", count = 5 })
lazygit:spawn()
```

You can also set a custom layout for a terminal.

```lua
local Terminal = require("toggleterm.terminal").Terminal
local lazygit = Terminal:new({
  cmd = "lazygit",
  dir = "git_dir",
  direction = "float",
  float_opts = {
    border = "double",
  },
  on_open = function(term)
    vim.keymap.set("n", "q", function() term:close() end, { buf = term.bufnr })
  end,
})

vim.keymap.set("n", "<leader>g", function() lazygit:toggle() end, { silent = true })
```

Call `term:close()` to hide the window and keep the job alive. Call
`term:shutdown()` to wipe its buffer and release its ID.
Use `term:write()` for programmatic input so Toggleterm can track pending
writes if a command or another plugin immediately wipes the buffer.

### Terminal methods and callbacks

- `term:open(size, direction)` focuses an existing window or opens one.
  `:toggle(size, direction)` switches visibility. `:focus()` only focuses
  an open window. `:spawn()` starts the job without a window.
- `:write(text)` sends a string or list with a final newline and keeps focus.
  `:send(text, go_back)` can change focus. `:change_dir(path, go_back)`
  and `:clear()` send shell commands. `:scroll_bottom()` moves to the latest output.
  `:change_dir()` checks the destination before sending. It cannot confirm
  that an interactive shell accepted the change or observe a manual `cd`.
- `:is_open()` checks both the window and its buffer. `:is_focused()`,
  `:is_float()`, `:is_split()` and `:is_tab()` describe the current view.
  `:resize(size)` changes the split dimension. Supply a new direction when reopening.
- `:close()` hides the window. `:shutdown()` closes it, wipes the buffer and
  releases the ID. `:restart()` replaces a completed job and returns the object.
  `exit_code` is `nil` while running. Use `job_id` to distinguish successive runs.

`on_create(term)` runs after each successful start, including a background
spawn. `on_open(term)` sees the final window on every open. Use `term.window`
and `term.bufnr` instead of assuming the current window belongs to this job.
`on_close(term)` runs before a plugin close, including an automatic close on
exit. A manual window close outside the plugin may bypass this hook.

Output handlers receive `(term, job_id, data, event)`. Chunks can contain
partial lines, and a terminal PTY can combine stdout and stderr.
`on_exit(term, job_id, code, event)` sees `term.exit_code` before automatic
cleanup. A replacement job started in this hook survives the previous exit.
Use `vim.schedule` for deferred editor work and check the ID and window
again when it runs.

### Statusline

To tell each terminal apart you can use the terminal buffer variable `b:toggle_number`
in your statusline

```vim
let &statusline .= '%{exists("b:toggle_number") ? "term ".b:toggle_number : ""}'
```

### Custom commands

This command runs `git status` in terminal 1 by default. Use `:2TermGitStatus`
to send it to terminal 2. The third argument requests a split size of 12.

```vim
command! -count=1 TermGitStatus lua require("toggleterm").exec("git status", <count>, 12)
```

### Open multiple terminals side-by-side

Use a horizontal or vertical split for each terminal. In the first terminal,
press `Ctrl-\` followed by `Ctrl-N` to leave terminal input mode.

![First terminal split](https://user-images.githubusercontent.com/31947091/133395516-22fef1e6-633d-4964-9175-f76fabf66794.png)

Run `:2ToggleTerm` to open a second split beside the first. With the example
`open_mapping`, pressing `2<C-\>` does the same thing.

![Two terminal splits](https://user-images.githubusercontent.com/31947091/133396789-fdf68b30-3a8c-440b-822f-6549f282c4fc.png)

## Troubleshooting

- **Wrong directory or invalid path.** Check `:pwd` and quote paths with
  spaces, for example `:TermNew dir="/tmp/my project"`. Run `git rev-parse
  --show-toplevel` from the file's directory to check the worktree.
  Use a fresh ID to start a separate shell for another project.
- **A toggle key does nothing.** Check `:verbose nmap <C-\>` and, in the
  terminal, `:verbose tmap <C-\>`. Verify the mapping is still present in
  the last call to `setup`. Leave terminal input with `Ctrl-\` then `Ctrl-N`.
- **The shell exits immediately.** Check `:set shell? shellcmdflag?` and try
  `:terminal` in a clean Neovim session. Try `close_on_exit = false` to read
  the output. Check `env` and `clear_env` if a command is missing.
  See the [PowerShell configuration example](https://github.com/akinsho/toggleterm.nvim/wiki/Tips-and-Tricks#using-toggleterm-with-powershell)
  for shell flags and quoting.
- **The log is visible but input fails.** Inspect `term.exit_code`. A finished
  process has no input channel. Run `:TermRestart` to start it again or wipe
  its output with `:bwipeout`.

## Roadmap

See the [benchmark results](BENCHMARKS.md) for reproducible timing and cleanup checks.

The fork focuses on persistent terminal sessions, reliable shell integration
and predictable layouts. Areas for future work include mixed split directions,
additional Windows shell configurations and restoring more terminal layouts across editor restarts. Include your Neovim version, shell, minimal setup and reproduction
steps when reporting issues.

<!-- panvimdoc-ignore-start -->

## Screenshots

### Multiple orientations

- **Float**

![floating window](https://user-images.githubusercontent.com/22454918/115306123-42d2ac00-a15f-11eb-84fc-c4246ee82a09.png)


- **Vertical**

![vertical-terms](https://user-images.githubusercontent.com/22454918/224485828-cd509271-8288-46e2-afb4-4e520fa049cb.png)


- **Tab**

![tab orientation](https://user-images.githubusercontent.com/22454918/133490969-6a59e623-79db-4ca7-a73b-ef4b24a73b91.gif)


### Send commands to different terminals

![exec](https://user-images.githubusercontent.com/22454918/112119367-36d1e980-8bb5-11eb-9787-5936391127a3.gif)


### Winbar

<img width="1728" alt="image" src="https://user-images.githubusercontent.com/22454918/179199998-75ec16cb-8271-490e-925f-6c82c50ffc5d.png">

<!-- panvimdoc-ignore-end -->
