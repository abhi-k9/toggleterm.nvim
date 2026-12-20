# Terminal checks and benchmarks

Run the [standard checks](CONTRIBUTING.md#run-the-checks) first. Start
each driver from the checkout root in a fresh Neovim process. These tests
open real PTYs. Use a disposable working directory for any shell startup
scripts that write files.

## Lifecycle audit

```sh
nvim --headless -u NONE -i NONE -l tests/lifecycle_audit.lua
```

The audit attaches a 120 × 42 UI to a child editor. It runs 48 cycles in
each of four layouts (horizontal, vertical, float and tab).

- 144 short jobs exercise visible and hidden output, statuses 0 and 7, and
  all three exit policies. The driver checks final output and callbacks.
  It expects 72 retained logs and 72 automatic closures.
- 48 interactive shells exercise 240 hide/reopen pairs, 24 external wipes
  and 24 explicit shutdowns. Checks include the job, buffer, PID, directory,
  environment, focus and mappings. On Linux, the shell PID must match the
  tracked process.
- A separate shutdown check leaves four terminals running. The parent
  verifies that their PIDs disappear after the editor exits.

The final `AUDIT` line contains JSON. Compare `before` and `after` for jobs,
buffers, windows, tabs, plugin autocommands, registry entries and timers.
Inspect `idle` after the RPC call has returned and garbage collection has
run. Job callbacks can stay reachable until the editor handles input.
LuaJIT traces can retain references after that. Treat heap and reachability
measurements as diagnostics. The driver tracks owned PTYs and excludes
processes deliberately detached by user commands.

## Job and tab scaling

Use Linux and Neovim 0.13 for comparable samples. Run both commands with
the same Neovim binary, shell environment and machine load.

```sh
nvim --headless -u NONE -i NONE -l tests/benchmark.lua
nvim --headless -u NONE -i NONE -l tests/layout_benchmark.lua
```

- `benchmark.lua` uses 1, 8 and 24 jobs. Columns report job count, cold
  load, split cycle, ID lookup, list, picker, resize, shutdown and Lua heap
  delta. Timings are microseconds per operation and heap deltas are KiB.
  Picker timing includes row formatting and excludes user interaction.
  Shutdown timing excludes the final wait for child termination.
- `layout_benchmark.lua` holds one PTY open across 1, 8 and 24 tabs.
  Columns report tab count, then microseconds per unnumbered toggle pair,
  numbered toggle pair and direct close/open pair. It checks that the
  original job stays focused and that shutdown releases its ID.

## Surviving window recovery

```sh
nvim --headless -u NONE -i NONE -l tests/window_benchmark.lua
```

The driver measures a visible shell, then replaces the window's buffer
while the job keeps running. Each JSON sample records the time for 100
output round trips and 10,000 visibility checks in milliseconds. `initial`
counts window searches at first lookup. `repeated` should stay zero after
a cached miss. The [ownership tests](tests/ownership_spec.lua) exercise
recovery when a duplicate view survives or a buffer becomes visible again.

To compare revisions, append an absolute path to another checkout to any
of the three timing commands. Use the same driver for both trees, alternate
the order and compare medians across several fresh processes.
