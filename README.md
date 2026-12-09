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

This fork requires Neovim 0.7 or newer.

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
  `autochdir = true` starts terminals in the editor's working directory and
  updates a running shell's directory when you reopen it.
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
  transparency and `zindex` controls stacking. On Neovim 0.9 and newer,
  `title_pos` places a named terminal's title at `"left"`, `"center"` or `"right"`.
- **Winbar.** On Neovim 0.8 and newer, use `winbar = { enabled = true }`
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

This is the command the mappings call under the hood. You can use it directly
and prefix it with a count to target a specific terminal. This function also takes
arguments `size`, `dir`, `direction` and `name`. e.g.

```vim
:ToggleTerm size=40 dir=~/Desktop direction=horizontal name=desktop
```

If `dir` is specified on creation toggle term will open at the specified directory.
If the terminal has already been opened at a particular directory it will remain in that directory.

Use `dir=git_dir` to start at the Git worktree root for the current file. Outside a worktree the terminal starts in the editor’s working directory.

If `size` is specified, and the command opens a split (horizontal/vertical) terminal,
the height/width of all terminals in the same direction will be changed to `size`.

If `direction` is specified, and the command opens a terminal,
the terminal will be changed to the specified direction.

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

### `TermExec`

<!-- panvimdoc-include-comment
```vimdoc
*:TermExec*
```
-->

Run a shell command in a numbered terminal. Quote values that contain spaces.

```vim
:2TermExec cmd="git status" dir=git_dir
```

The count selects the terminal. Without a count, `:TermExec` uses the
lowest listed ID in the current scope, or starts a terminal if the list is empty.
Quoted values support Neovim command-line expansion. For example,
`cmd="echo %:p"` includes the current file's full path. Escape a literal
`%` with a backslash. See `:help expandcmd()`.

The `size`, `direction` and `name` arguments are like the `size`, `direction` and `name` arguments of `ToggleTerm`.

By default, focus is returned to the original window after executing the command
(except for floating terminals). Use argument `go_back=0` to disable this behaviour.

Use `open=0` to send a command in the background. A new terminal starts without a window and remains available in `:TermSelect`. An existing terminal keeps its visibility and focus, and neither window hook runs.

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

This command uses `vim.ui.select` to allow a user to select a terminal to open
or to focus it if it's already open. This can be useful if you have a lot of
terminals and want to open a specific one. Use `:TermSelect!` to include custom
terminals marked `hidden = true`.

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
With no argument, global scope uses ID 1. Tab scope uses its lowest listed ID.
In an empty tab scope, supply an ID for the first send or open a terminal first.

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

Use `:2ToggleTermSetName build` to rename terminal 2 in the picker and winbar.
Omit the count to pick a terminal, or omit the name to enter one at a prompt.

### Set terminal shading

This plugin automatically shades terminal filetypes to be darker than other window
you can disable this by setting `shade_terminals = false` in the setup object

```lua
require'toggleterm'.setup {
  shade_terminals = false
}
```

alternatively you can set, _which_ filetypes should be shaded by setting

```lua
-- fzf is just an example
require'toggleterm'.setup {
  shade_filetypes = { "none", "fzf" }
}

```

setting `"none"` will allow normal terminal buffers to be highlighted.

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

Use `wincmd` in Terminal mode mappings so `persist_mode` can remember the mode
when you switch windows. Install the mappings on ToggleTerm buffers with a
`FileType` autocommand.

```lua
vim.api.nvim_create_autocmd("FileType", {
  pattern = "toggleterm",
  callback = function(event)
    local opts = { buffer = event.buf }
    vim.keymap.set("t", "<Esc>", [[<C-\><C-n>]], opts)
    for _, key in ipairs({ "h", "j", "k", "l" }) do
      vim.keymap.set("t", "<C-" .. key .. ">", "<Cmd>wincmd " .. key .. "<CR>", opts)
    end
  end,
})
```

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
    vim.keymap.set("n", "q", function() term:close() end, { buffer = term.bufnr })
  end,
})

vim.keymap.set("n", "<leader>g", function() lazygit:toggle() end, { silent = true })
```

Call `term:close()` to hide the window and keep the job alive. Call
`term:shutdown()` to wipe its buffer and release its ID.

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

### FAQ

#### How do I get this plugin to work with Powershell?

Please check out the [Wiki section on this topic](https://github.com/akinsho/toggleterm.nvim/wiki/Tips-and-Tricks#using-toggleterm-with-powershell).

## Why?

Neovim's terminal is a very cool, but not super ergonomic tool to use. I find that I often want to
set a process going and leave it to continue to run in the background. I don't need to see it all the time.
I just need to be able to refer back to it at intervals. I also sometimes want to create a new terminal and run a few commands.

Sometimes I want these side by side, and I _really_ want these terminals to be easy to access.
I also want my terminal to look different from non-terminal buffers, so I use `winhighlight` to darken them based on the `Normal`
background colour.

This is the exact use case this was designed for. If that's your use case this might work for you.

## Roadmap

All I really want this plugin to be is what I described above. A wrapper around the terminal functionality.

It basically (almost) does all that I need it to.

I won't be turning this into a REPL plugin or doing a bunch of complex stuff.
If you find any issues, _please_ consider a _pull request_ not an issue.
I'm also going to be pretty conservative about what I add.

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
