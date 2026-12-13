# Terminal benchmarks

Measured on Linux x86-64 with Neovim 0.13.0, a 120 × 42 grid and real
`/bin/sh` PTYs. Each value is the median of nine fresh headless editors
per revision, alternating the baseline (`4ad8317`) and this change
(`8cffd25`) in the same working directory. The same driver ran against
both trees. Treat the results as local observations, especially the
shortest operations and PTY cleanup. They are not CI thresholds.

## Results

Each cell shows **baseline → updated**, in microseconds per operation.
Cold `require("toggleterm")` plus `setup` took **2,332 → 2,467 µs**.
This includes command registration and excludes editor startup. The manager
and argument parser load on demand.

| Operation | 1 job | 8 jobs | 24 jobs |
| --- | ---: | ---: | ---: |
| Reopen and hide a split | 103.32 → 84.18 | 105.52 → 66.89 | 91.47 → 68.02 |
| Look up one ID | 0.004 → 0.005 | 0.030 → 0.024 | 0.030 → 0.031 |
| List jobs by ID | 0.258 → 0.275 | 1.613 → 0.378 | 4.621 → 0.557 |
| Open selector and format every row | 4.85 → 8.28 | 10.24 → 8.01 | 9.35 → 7.92 |
| Repeated resize event, unchanged grid | 13.40 → 3.82 | 12.86 → 4.75 | 17.26 → 4.02 |
| Shut down one job | 189.50 → 180.25 | 146.80 → 142.73 | 129.04 → 122.30 |

The extra status, directory and process identity checks add cost for one
selector row. Reusing sorted IDs and formatted labels reduces repeated work
for longer lists. Resize events with unchanged dimensions now skip window
reconfiguration. Actual grid changes still recompute dimensions.

After 100 cycles, the median change in Lua heap after full collection was
40.0 → 40.3 KiB at one job, 9.3 → 3.6 KiB at eight and −0.3 → 0.9 KiB at
24. These consecutive phases share an editor, including LuaJIT warmup.
The driver verifies that every tracked job exits and the registry, windows,
buffers and per-buffer autocmd counts return to baseline after each phase.
Heap deltas include runtime caches and do not measure native process memory.

## Reproduce

Run in a disposable checkout with Neovim 0.13.0 on PATH. The driver prints
columns in this order — job count, cold load, split cycle, ID lookup, list,
selector, resize, shutdown and Lua heap delta in KiB. Each process uses 100
cycles, 10,000 ID reads, 1,000 lists, 100 selector invocations, 100 resize
events and one teardown per job. The selector cancels after formatting,
excluding human input and provider rendering. Shutdown timings exclude the
subsequent wait for child termination.

```sh
root=$(pwd)
tmp=$(mktemp -d)
git worktree add --detach "$tmp/baseline" 4ad8317
mkdir "$tmp/project"
(
  cd "$tmp/project" || exit 1
  export XDG_CONFIG_HOME="$tmp/config" XDG_DATA_HOME="$tmp/data"
  export XDG_STATE_HOME="$tmp/state" XDG_CACHE_HOME="$tmp/cache"
  for round in 1 2 3 4 5 6 7 8 9; do
    for tree in "$tmp/baseline" "$root"; do
      nvim --headless -u NONE -i NONE -l "$root/tests/benchmark.lua" "$tree" || exit 1
    done
  done
)
git worktree remove "$tmp/baseline"
rm -rf -- "$tmp"
```
