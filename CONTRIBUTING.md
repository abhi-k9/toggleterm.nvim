# Developing toggleterm.nvim

## Run the checkout

Use Git and Neovim 0.12 or newer. Run the following from a shell to load this copy of the plugin in a clean editor session.

```sh
git clone https://github.com/abhi-k9/toggleterm.nvim.git
cd toggleterm.nvim
nvim -u NONE -i NONE --cmd 'set runtimepath^=.' -c 'lua require("toggleterm").setup()'
```

Run `:1ToggleTerm` and type `echo hello` at the shell prompt. Press `Ctrl-\` then `Ctrl-N` to enter Terminal-Normal mode. Run `:1ToggleTerm` again to hide the window, then `:1TermFocus` to see the same shell and output. Restart this checkout session after editing Lua files so Neovim loads your changes.

## Follow one toggle through the code

1. Start in [lua/toggleterm.lua](lua/toggleterm.lua). `setup()` registers commands, mappings and editor events. `:1ToggleTerm` calls `toggle_command()`, which parses the arguments and passes the count to `toggle()`. A positive count selects an ID. An unnumbered toggle saves or restores a group of windows.
2. Follow `get_or_create_term()` into [terminal.lua](lua/toggleterm/terminal.lua). A `Terminal` holds the plugin ID, buffer number, window handle and job channel. Construction alone does not start a shell. On first open, `open()` calls the layout code, then `spawn()` registers the object before `jobstart()` with `term = true` fires the `TermOpen` event.
3. Read `open_split()` and `term_has_open_win()` in [ui.lua](lua/toggleterm/ui.lua). Closing a split hides the running terminal. A later open attaches its buffer to a window again. A window can stay valid after the user puts another buffer in it, so callbacks check that it still displays the expected buffer.
4. Compare `:1TermExec cmd="echo hello" open=0` in `exec()`. A new background terminal goes straight to `spawn()` and `write()`. Code that needs a real window belongs in the open path or the `on_open` hook.

To inspect a terminal in that session, run `:lua print(vim.inspect(require("toggleterm.terminal").get(1)))`. Compare `job_id`, `bufnr` and `window` before and after hiding and reopening it. IDs are shared across tabs. With `scope = "tab"`, the owning tab determines which terminals appear in navigation and which view an unnumbered toggle restores.

## Where to make a change

| Change | Start here | Check it with |
| --- | --- | --- |
| Ex arguments and completion | [commandline.lua](lua/toggleterm/commandline.lua) parses values and provides completion callbacks. [toggleterm.lua](lua/toggleterm.lua) validates and dispatches them. | [Parser tests](tests/commandline_spec.lua) and [completion tests](tests/command-complete_spec.lua) |
| Shell startup, output, exit and focus | [terminal.lua](lua/toggleterm/terminal.lua) owns the job and its callbacks. [ui.lua](lua/toggleterm/ui.lua) handles placement and view history. | [Terminal tests](tests/terminal_spec.lua) and [workflow tests](tests/workflows_spec.lua) |
| Configuration and appearance | [config.lua](lua/toggleterm/config.lua) merges options and builds highlight groups. [colors.lua](lua/toggleterm/colors.lua) translates them for Neovim. [constants.lua](lua/toggleterm/constants.lua) supplies shared names and shading defaults. | Layout and highlight cases in [terminal_spec.lua](tests/terminal_spec.lua) |
| Sending selections, Git directories, window-local options | [utils.lua](lua/toggleterm/utils.lua) adapts Neovim APIs. Trace its callers for the command or terminal behavior you are changing. | [Workflow tests](tests/workflows_spec.lua) or the clean editor session above |

[Lazy module proxies](lua/toggleterm/lazy.lua) let the terminal and UI modules call each other after initialization. When following one in an editor, look for the module path passed to `lazy.require()`.

## Run the checks

Run these commands from the repository root. The smoke test exercises opening, hiding, reopening and tab-local focus. It runs on Neovim 0.12 and 0.13 in CI.

```sh
nvim --headless -u NONE -i NONE -c 'luafile tests/smoke.lua'
```

For the full suite, use Neovim 0.12 or 0.13 on Linux to match CI. On first run, the [test initialization file](tests/minimal_init.lua) uses Git to download Plenary into the ignored `.tests/` directory. Each spec runs in a child Neovim with the same initialization file.

```sh
nvim --headless -u tests/minimal_init.lua \
  -c "PlenaryBustedDirectory tests/ {minimal_init = 'tests/minimal_init.lua', sequential = true}"
```

To run just the workflow cases on Linux, replace `tests/` after `PlenaryBustedDirectory` with `tests/workflows_spec.lua`. For asynchronous job tests, wait for an observable result such as output, an exit callback or a buffer being wiped. Plenary reports cases marked `pending` separately from passing assertions.

Check runtime formatting with the same StyLua version as CI (2.3.1).

```sh
stylua --check --config-path=stylua.toml lua/
```

For user-facing behavior changes, update the [README](README.md). The [CI workflow](.github/workflows/ci.yml) generates Neovim help from it on `main`.
