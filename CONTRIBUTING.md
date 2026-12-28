# Developing toggleterm.nvim

## Run the checkout

Use Git and Neovim 0.12 or newer. Run the following from a shell to load this copy of the plugin in a clean editor session.

```sh
git clone https://github.com/abhi-k9/toggleterm.nvim.git
cd toggleterm.nvim
nvim -u NONE -i NONE --cmd 'set runtimepath^=.' -c 'lua require("toggleterm").setup()'
```

Run `:1ToggleTerm` and type `echo hello` at the shell prompt. Press `Ctrl-\` then `Ctrl-N` to enter Terminal-Normal mode. Run `:1ToggleTerm` again to hide the window, then `:1TermFocus` to see the same shell and output. Restart this checkout session after editing Lua files so Neovim loads your changes.

## From a command to a job

`setup()` registers commands, mappings and autocommands. A count on
`:ToggleTerm` selects an ID. Without a count, it saves or restores a group
of windows. `Terminal:new()` prepares an object. `open()` and `spawn()` share
a startup path, and only `open()` requests a window. Run
`:2TermExec cmd="echo hello" open=0` to exercise a background start.

`job.start()` registers the ID before `jobstart()` fires `TermOpen`. Live
lookups check both the current buffer and its local ID. Session restoration
can identify marked shell commands by name. Direct argv jobs have no marker.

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

Compare just the handles before and after reopening a window. The full
object can contain private commands and environment variables.

```vim
:lua local t = require("toggleterm.terminal").get(1); if t then print(t.id, t.job_id, t.bufnr, t.window) end
```

### Output and input ownership

A terminal screen has rows even before the first prompt. Start a fresh view
on the last row so Neovim can follow it in Terminal-Normal mode (`nt`).
In Terminal mode (`t`), Neovim tracks the program's cursor. In either case
Neovim applies scrollback and screen changes together at refresh. It knows
the previous last row for every window, including duplicate views. A Lua
output callback can run before that refresh. Counting newlines there would
misread wrapping, cursor motion, alternate screens and discarded history.

The default therefore delivers each requested stdout or stderr chunk with
no scheduled window work. Only `auto_scroll = "always"` queues a forced
scroll. Both streams share one pending callback per job. Recheck the
captured window, buffer, channel and registration when it runs. Explicit
sends still call `scroll_bottom()` separately. See
[attached UI tests](tests/scrollback_spec.lua) and the
[callback replay](tests/lifecycle_audit.lua).

For opt-in paste, `nvim_put` in the owned buffer consults the emulator's
current mode. The shell name cannot tell us which foreground program is
reading input. Neovim uses platform line breaks inside the paste. Submit
with the job's configured newline after the paste, tracking pending input
from the first byte for immediate wipes. The [raw PTY tests](tests/paste_spec.lua)
use Python 3 on Linux to check the bytes with paste mode on and off.
Never change the user's paste filter to preserve indentation.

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
picker or prompt yields control. See [management tests](tests/management_spec.lua). Directory filters operate on tracked paths,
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

Use the repository root for each command. The smoke and lifecycle drivers
use real PTYs on Linux, macOS and Windows. The lifecycle driver reports
which optional shells it found. Windows exercises cmd.exe, Windows
PowerShell and PowerShell 7 with a UI attached.

```sh
nvim --headless -u NONE -i NONE -c 'luafile tests/smoke.lua'
nvim --headless -u NONE -i NONE -l tests/lifecycle.lua
```

With Fish or Nushell on PATH, the lifecycle driver also checks those shells.
A file write can finish before the shell is ready for a multiline paste.
The test sets a temporary prompt in each child shell and waits for the
rendered prompt before pasting. Keep the prompt text split in the command
so an input echo cannot satisfy the check.

After restoring a split, wait for the shell's new acknowledgement to appear
in the terminal buffer before sending `exit`. A file or output callback can
arrive before Neovim applies the queued resize. On Windows that resize can
reach a closed ConPTY. On Linux, prefix the lifecycle command with
`strace -f -e trace=ioctl` and check that no `TIOCSWINSZ` call returns `EBADF`.

Keep the immediate write and shutdown adjacent in the lifecycle tests.
Neovim 0.13 can stall during a pending PTY write. Limit explicit stop and
poll to the same event-loop turn as the write. External buffer wipes skip
`shutdown()`. Only run fast events in `BufWipeout` because `jobwait()` can
recursively dispatch channel cleanup.

### Closing a newly started PTY

On Linux, `forkpty()` can return to Neovim while its child still has the
editor's SIGHUP handler. Closing the master then can send a hangup through
the child's inherited libuv pipe to the editor. If this happens inside
`jobwait()`, editor teardown waits for a reference held by that same wait.

`job.start()` checks the buffer's own PTY child in Linux procfs. It waits
only while that child is still pre-exec and catches SIGHUP. Neovim resets
the handler before changing directory or executing the command. No prompt
or output is required. A stuck startup fails after 250 ms. Rollback checks
the original buffer and channel and defers its wipe until the handler is
gone. The PID is read only for observation. Without readable procfs, native
startup behavior applies.

Keep spawn and shutdown adjacent in [the regression](tests/pty_start_spec.lua).
To exercise the race on Linux with Neovim 0.12.7 and glibc, delay the
child's second `setsid` return, just before signal reset. This diagnostic
uses `strace` outside the test and leaves the runner's deadline unchanged.

```sh
strace -f -e trace=setsid -e inject=setsid:delay_exit=35ms:when=2 \
  nvim --headless -i NONE -u tests/minimal_init.lua \
  -c "PlenaryBustedFile tests/pty_start_spec.lua {minimal_init = 'tests/minimal_init.lua', sequential = true}"
```

### Running the suite

On Linux, run the Plenary suite with Neovim 0.12 and 0.13. CI also tests
nightly. [Test initialization](tests/minimal_init.lua) fetches a pinned
[Plenary fork](https://github.com/abhi-k9/plenary.nvim) revision into the
ignored `.tests/` directory on first use. Its runner collects a timed-out
editor and drains its output before moving on. This dependency is only for tests.

```sh
nvim --headless -i NONE -u tests/minimal_init.lua \
  -c "PlenaryBustedDirectory tests/ {minimal_init = 'tests/minimal_init.lua', sequential = true}"
```

For a single spec, use the file command with the same initialization.

```sh
nvim --headless -i NONE -u tests/minimal_init.lua \
  -c "PlenaryBustedFile tests/terminal_spec.lua {minimal_init = 'tests/minimal_init.lua', sequential = true}"
```

The [timeout regression](tests/harness_spec.lua) runs a deliberately blocked
spec in a separate harness. The inner run must fail and collect the editor
before the outer test can pass.
Wait for observable output, an exit or a buffer wipe in asynchronous tests.
Use the embedded editor in [state_spec.lua](tests/state_spec.lua) for input
mode changes. For a direct float switch, wait for terminal input in the
first float, open a second numbered float, and verify its mode is `t`
before sending keys. The test attaches a UI to the embedded editor.
Manual CI runs also perform the
[192-cycle lifecycle audit](BENCHMARKS.md#lifecycle-audit) on each platform.

## Static analysis and generated help

Match the versions in the [workflow](.github/workflows/ci.yml) for StyLua,
LuaLS and panvimdoc. `.luarc.json` declares LuaJIT and Neovim's `vim` global.

```sh
stylua --check --config-path=stylua.toml lua/ tests/
lua-language-server --check=lua --checklevel=Warning \
  --configpath="$PWD/.luarc.json" --logpath="$PWD/.tests/luals"
```

Generate `doc/toggleterm.txt` with Pandoc 3.11 and the same panvimdoc revision
as the [CI workflow](.github/workflows/ci.yml). Run the clone and checkout
once. Run the generator after every README change and commit both files.

```sh
git clone https://github.com/kdheepak/panvimdoc.git .tests/panvimdoc
git -C .tests/panvimdoc checkout 15695a1da392c3d863e764830ff5feacdcf592de
LUA_PATH=".tests/panvimdoc/?.lua;;" bash .tests/panvimdoc/panvimdoc.sh \
  --project-name toggleterm --input-file README.md \
  --vim-version 'Neovim >= 0.12.0' --treesitter true \
  --demojify true --toc true --no-date true
```

To try the generated help, run `:helptags doc` and `:help :TermRestart`
in the checkout session. Leave the local `doc/tags` index out of commits.

## Release automation

Use Conventional Commit subjects such as `fix: restore editor focus`. After
checks pass on `main`, the read-only preview shows the proposed version
and changelog in the Actions summary. The manifest starts at upstream
2.13.1. Keep it in sync with release-please.

Publishing tags and opening automated pull requests use separate permissions.
For automatic PR creation, set the Actions variable `RELEASE_PR_ENABLED=true`
only if the repository already permits the Actions token to create PRs.
Alternatively, configure `WORKFLOW_ACCESS_TOKEN` for a release identity scoped
to this repository with write access to contents, issues and pull requests.
Either option enables automated PR updates. Only the release job requests
write permissions. Review the release PR carefully before merging, since the
next successful push to `main` publishes the merged release.
