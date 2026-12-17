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
2. Follow `get_or_create_term()` into [terminal.lua](lua/toggleterm/terminal.lua). Construction only prepares a Lua object. `open()` and `spawn()` share a startup path. Only `open()` creates a window with [ui.lua](lua/toggleterm/ui.lua).
3. Read `start()` in [job.lua](lua/toggleterm/job.lua). It registers the ID before `jobstart()` fires `TermOpen`. For live jobs `identify()` verifies the current buffer and its local ID against the registry. Only session restoration uses `identify(name)` to parse a marked shell command. Direct argv jobs have no marker. A startup error releases resources created for that attempt.
4. Compare `:1TermExec cmd="echo hello" open=0`. A background job has a buffer and channel. Code that needs a window belongs in the open path or the `on_open` hook.

## Terminal lifecycle

```text
Terminal:new()                 Lua object, suggested ID
    |
    +-- spawn() ------------> running, hidden <---- close() ----+
    |                              |                            |
    |                              +------- open() -----------> |
    +-- open() ----------------------------------------> running, visible

Either running state
    +-- process exits, policy keeps output --> retained buffer
    |                                           |   |
    |                              restart() <--+   +-- wipe --> ID free
    |                                  |
    |                                  +--> fresh job with same visibility
    +-- process exits, policy closes ---------> buffer wiped, ID free
    +-- shutdown() ---------------------------> buffer wiped, ID free
```

The plugin ID, channel `job_id`, `bufnr` and `window` have different lifetimes.
An ID can be reused, and a window can start displaying an unrelated buffer.
Check `term:is_open()` before touching a window. Job callbacks capture the
original channel and buffer. Check both before changing exit state and again
after a user hook that may replace the process. `BufWipeout` removes only
the registration for the matching object.

Window handles can outlive their association with a terminal. After a
manual `:split`, replacing the original window's buffer may leave the
duplicate current without another `BufEnter`. The registry checks the
tracked buffer first, searches once on loss and caches an unsuccessful
search until the terminal is displayed again. `BufWinEnter` also covers
views opened without entering them.

Use `term:is_open()` to discover a surviving view. It may update
`term.window`. After a user callback, compare the captured window and
buffer with `registry.shows_buffer(win, buf)` before closing or replacing
anything. A close request must stay with its original target.
See [ownership tests](tests/ownership_spec.lua) and the
[window benchmark](BENCHMARKS.md#surviving-window-recovery).

To inspect a terminal in that session, run `:lua print(vim.inspect(require("toggleterm.terminal").get(1)))`. Compare `job_id`, `bufnr` and `window` before and after hiding and reopening it. IDs are shared across tabs. With `scope = "tab"`, the owning tab determines which terminals appear in navigation and which view an unnumbered toggle restores.

## Where to make a change

| Change | Start here | Check it with |
| --- | --- | --- |
| Ex arguments and completion | [commandline.lua](lua/toggleterm/commandline.lua) parses values and provides completion callbacks. [toggleterm.lua](lua/toggleterm.lua) validates and dispatches them. | [Parser tests](tests/commandline_spec.lua) and [completion tests](tests/command-complete_spec.lua) |
| Working directories | [directory.lua](lua/toggleterm/directory.lua) checks paths for startup, reuse, restart, directory changes and the project picker. | [Directory tests](tests/directory_spec.lua) and [native PTYs](tests/lifecycle.lua) |
| Shell startup, output, exit and restart | [terminal.lua](lua/toggleterm/terminal.lua) coordinates the object and its window. [job.lua](lua/toggleterm/job.lua) owns shell commands, callbacks and channel writes. | [Reliability tests](tests/reliability_spec.lua) and [workflow tests](tests/workflows_spec.lua) |
| IDs, tab ownership and focus | [registry.lua](lua/toggleterm/registry.lua) tracks jobs and scoped history. [ui.lua](lua/toggleterm/ui.lua) handles placement and restores views. | [Terminal tests](tests/terminal_spec.lua) and [mode tests](tests/state_spec.lua) |
| Configuration and appearance | [config.lua](lua/toggleterm/config.lua) merges options and builds highlight groups. [colors.lua](lua/toggleterm/colors.lua) translates them for Neovim. [constants.lua](lua/toggleterm/constants.lua) supplies shared names and shading defaults. | Layout and highlight cases in [terminal_spec.lua](tests/terminal_spec.lua) |
| Sending selections, Git directories, window-local options | [utils.lua](lua/toggleterm/utils.lua) adapts Neovim APIs. Trace its callers for the command or terminal behavior you are changing. | [Workflow tests](tests/workflows_spec.lua) or the clean editor session above |

To avoid a loading cycle, UI code uses the registry for lookups and calls
methods on the terminal objects it receives. The registry has no dependency
on the UI. Public lookup functions are also available from `toggleterm.terminal`.

### Command and picker boundaries

[commands.lua](lua/toggleterm/commands.lua) must remain loadable with just
`dofile` before any plugin modules are on the runtime path. Test new Ex
commands both cold and after setup. [manager.lua](lua/toggleterm/manager.lua)
uses `vim.ui.select` and `vim.ui.input`. Recheck job identity whenever a
picker or prompt yields control. Directory filters operate on tracked paths,
so never send a probe to an interactive shell.

Keep `dir` unexpanded in the parser. Check the literal path in the invoking
window before changing the layout. Normalizing first can erase a missing
component or turn a symlink's parent into the wrong directory. On Windows,
even a filesystem check can collapse `..`, so validate the affected prefixes.
Use distinct marker files to verify where a child actually ran. When testing
a rejected send, wait for a subsequent successful write from the same job
before checking that the rejected command left no output.

Restart stages the new buffer before discarding the old log. A synchronous
failure must roll back the channel, buffer, status and name. During editor
shutdown check the buffer's channel before stopping any job. The shared
250 ms wait lets Neovim reap its own children without waiting per terminal.

## Run the checks

Run these commands from the repository root. The smoke test exercises opening, hiding, reopening and tab-local focus. CI runs it on Linux, macOS and Windows.

```sh
nvim --headless -u NONE -i NONE -c 'luafile tests/smoke.lua'
nvim --headless -u NONE -i NONE -l tests/lifecycle.lua
```

The lifecycle driver includes a deliberate exception to the usual wait for
child readiness. It writes to an invisible job and immediately shuts it down
before the event loop can drain the input. Keep the write and shutdown
adjacent to exercise Neovim 0.13's pending-write behavior. A second case
uses a real background shell, waits for its output and verifies that a
separate PTY survives shutdown. On Windows this must leave the embedded
editor running too. Keep the stop-and-poll workaround limited to writes
in the current event-loop turn.

An external buffer wipe skips `shutdown()`. The channel may already be gone
when `BufWipeout` runs. The wipe handler lets libuv complete pending writes
using only fast events. Calling `jobwait()` here can recursively dispatch
Neovim's terminal cleanup queue. Exercise both adjacent and scheduled wipes
with a second live PTY before changing this code.

For the [192-cycle audit and paired layout measurements](tests/LIFECYCLE_AUDIT.md),
run the following command from the checkout. Manual CI runs include the same
audit on Linux, macOS and Windows.

```sh
nvim --headless -u NONE -i NONE -l tests/lifecycle_audit.lua
```

The lifecycle driver launches real PTYs, tests rapid hide/reopen and
restart cycles, verifies the final output and checks ownership at shutdown.
The Windows runner attaches a UI to exercise ConPTY with cmd.exe, Windows
PowerShell and PowerShell 7. On Unix it reports unavailable optional shells.
See [BENCHMARKS.md](BENCHMARKS.md) for the comparison driver.

For the full suite, use Neovim 0.12, 0.13 or nightly on Linux to match CI. On first run, the [test initialization file](tests/minimal_init.lua) uses Git to fetch a pinned Plenary commit into the ignored `.tests/` directory. Each spec runs in a child Neovim with the same initialization file.

```sh
nvim --headless -u tests/minimal_init.lua \
  -c "PlenaryBustedDirectory tests/ {minimal_init = 'tests/minimal_init.lua', sequential = true}"
```

To run just the workflow cases on Linux, replace `tests/` after `PlenaryBustedDirectory` with `tests/workflows_spec.lua`. For asynchronous job tests, wait for an observable result such as output, an exit callback or a buffer being wiped. For input-mode tests use the embedded editor in `tests/state_spec.lua`. It can process `startinsert` while the parent waits for the actual mode.

Check runtime formatting with the same StyLua version as CI (2.3.1).

```sh
stylua --check --config-path=stylua.toml lua/ tests/
```

For user-facing behavior changes, update the [README](README.md).

## Static analysis and generated help

CI uses LuaLS 3.19.2. Run it from the repository root after changing the runtime.
The settings in `.luarc.json` declare LuaJIT and Neovim's `vim` global.

```sh
lua-language-server --check=lua --checklevel=Warning \
  --configpath="$PWD/.luarc.json" --logpath="$PWD/.tests/luals"
```

Generate `doc/toggleterm.txt` with Pandoc 3.11 and the same panvimdoc revision
as the [CI workflow](.github/workflows/ci.yml). Run the clone and checkout
once. Run the generator after every README change and commit both files.

```sh
git clone https://github.com/kdheepak/panvimdoc.git .tests/panvimdoc
git -C .tests/panvimdoc checkout 3ff7d8a4c9f0e09719ae3f2d2831f9f3e964680c
LUA_PATH=".tests/panvimdoc/?.lua;;" bash .tests/panvimdoc/panvimdoc.sh \
  --project-name toggleterm --input-file README.md \
  --vim-version 'Neovim >= 0.12.0' --treesitter true \
  --demojify true --toc true --no-date true
```

To try the generated help, run `:helptags doc` and `:help :TermRestart`
in the checkout session. Leave the local `doc/tags` index out of commits.

## Release automation

Use Conventional Commit subjects such as `fix: restore editor focus`. Once the
checks on a push to `main` pass, a read-only job previews release-please's
proposed version and changelog in the Actions run summary. The configuration
starts at the upstream 2.13.1 release commit. The manifest records that
version because this fork has no corresponding GitHub release.

GitHub can allow publishing tags while blocking automated PR creation.
The default workflow respects that policy. To create or update a release
PR under your own account, review the preview, authenticate the GitHub CLI
and use a current Node.js installation to run the following from the checkout.

```sh
npx --yes release-please@17.12.0 release-pr \
  --repo-url=abhi-k9/toggleterm.nvim --target-branch=main \
  --token="$(gh auth token)"
```

For automatic PR creation, set the Actions variable `RELEASE_PR_ENABLED=true`
only if the repository already permits the Actions token to create PRs.
Alternatively, configure `WORKFLOW_ACCESS_TOKEN` for a release identity scoped
to this repository with write access to contents, issues and pull requests.
Either option enables automated PR updates. Only the release job requests
write permissions. Review the release PR carefully before merging, since the
next successful push to `main` publishes the merged release.
