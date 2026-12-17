# Terminal benchmarks

Measured on Linux x86-64 with Neovim 0.13.0, a 120 × 42 grid and real
`/bin/sh` PTYs. Each value is the median of nine fresh headless editors
per revision, alternating the baseline (`4ad8317`) and this change
(`4ff6d61`) in the same working directory. The same driver ran against
both trees. Treat the results as local observations, especially the
shortest operations and PTY cleanup. They are not CI thresholds.

## Initial results

The [final comparison](#final-verification-after-narrowing-the-pending-write-check) follows this series.

Each cell shows **baseline → updated**, in microseconds per operation.
Cold `require("toggleterm")` plus `setup` took **2,405 → 2,569 µs**.
This includes command registration and excludes editor startup. The manager
and argument parser load on demand.

| Operation | 1 job | 8 jobs | 24 jobs |
| --- | ---: | ---: | ---: |
| Reopen and hide a split | 112.45 → 100.72 | 93.89 → 66.14 | 89.34 → 66.49 |
| Look up one ID | 0.0046 → 0.0047 | 0.0359 → 0.0243 | 0.0300 → 0.0252 |
| List jobs by ID | 0.266 → 0.253 | 1.408 → 0.389 | 4.602 → 0.568 |
| Open selector and format every row | 4.56 → 10.88 | 9.42 → 8.05 | 8.75 → 8.64 |
| Repeated resize event, unchanged grid | 11.52 → 3.77 | 14.83 → 4.58 | 17.99 → 4.23 |
| Shut down one job | 192.95 → 210.90 | 167.07 → 151.64 | 134.89 → 122.86 |

The richer selector costs more at one job. The results at 24 jobs are
close enough to treat selection as unchanged. Reusing sorted IDs reduces
the cost of repeated lists. Resize events with unchanged dimensions skip
window reconfiguration. Actual grid changes still recompute dimensions.

Shutdown includes a check for pending input. These shells receive no writes.
The separate lifecycle test covers immediate shutdown after a channel write.
Single-job cleanup was slower in this sample and varied across runs.
For comparison, the [earlier series](https://github.com/abhi-k9/toggleterm.nvim/blob/45974681bb8122c18e3a82470649b4ff04cbe99b/BENCHMARKS.md)
measured 189.50 → 180.25 µs for single-job cleanup.

After 100 cycles, the median change in Lua heap after full collection was
41.1 → 35.9 KiB at one job, 7.9 → 3.1 KiB at eight and 0.1 → 0.5 KiB at
24. These consecutive phases share an editor, including LuaJIT warmup.
The driver verifies that every tracked job exits and the registry, windows,
buffers and per-buffer autocmd counts return to baseline after each phase.
Heap deltas include runtime caches and do not measure native process memory.

## Final verification after narrowing the pending-write check

A fresh series of nine baseline and nine updated editors on the same Linux
machine compared `4ad8317` with `c9d8366` using the driver below. The final
runtime only polls programmatic writes in the current event-loop turn.
These are independent samples. Windows performance was not measured.

| Operation (µs) | 1 job | 8 jobs | 24 jobs |
| --- | ---: | ---: | ---: |
| Reopen and hide a split | 121.51 → 91.22 | 102.18 → 74.38 | 102.35 → 66.39 |
| Look up one ID | 0.0071 → 0.0066 | 0.0293 → 0.0296 | 0.0328 → 0.0275 |
| List jobs by ID | 0.261 → 0.317 | 1.353 → 0.397 | 4.603 → 0.605 |
| Open selector and format every row | 5.39 → 12.31 | 8.45 → 9.45 | 10.32 → 9.31 |
| Repeated resize event, unchanged grid | 13.06 → 3.93 | 12.44 → 4.68 | 17.23 → 4.24 |
| Shut down one job | 246.66 → 230.62 | 161.28 → 139.56 | 156.84 → 140.02 |

Cold setup measured 2,608 → 2,692 µs in this series. The clearest repeatable
improvements are repeated toggling, larger registry lists and unchanged-grid
resize handling. The single-row picker remains slower. Individual lookups,
single-job cleanup and larger picker results varied between samples. Lua
heap changes after collection were 40.7 → 40.1, 10.6 → 4.2 and 0.8 → 0.1 KiB
at one, eight and 24 jobs. See the lifecycle test for immediate shutdown
after input and for simultaneous managed and unmanaged terminals.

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

## Surviving window recovery

Compared `c3c4a5e` and `698ff04` in 41 paired samples with alternating
order on Linux x86-64 and Neovim 0.13.0. Each sample used a fresh editor
with eight editing windows and a live shell split. The hidden case changed
that split to an editing buffer while the same shell continued running.
Each cell gives **median / p95 / min–max**, in milliseconds per batch.

| Batch | Before | After |
| --- | --- | --- |
| Active, 100 shell round trips | 4.494 / 6.196 / 3.707–7.458 | 4.366 / 6.401 / 3.710–8.601 |
| Hidden, 100 shell round trips | 2.906 / 3.723 / 2.238–4.189 | 2.870 / 3.841 / 2.288–11.131 |
| Active, 10,000 visibility checks | 0.735 / 0.890 / 0.647–0.975 | 0.781 / 1.102 / 0.579–2.128 |
| Hidden, 10,000 visibility checks | 0.737 / 1.169 / 0.642–1.533 | 0.861 / 1.104 / 0.636–1.246 |

The initial lookup after the buffer change added one `win_findbuf` search.
The baseline skipped that search and could overlook a surviving duplicate.
Both versions did zero additional window searches during output or repeated
checks. Median lookup costs rose by about 5 ns when visible and 12 ns when
hidden. Shell times include PTY scheduling and show variable tails.

Run the same driver against each checkout from the updated tree. Alternate
the command order between pairs. Each invocation emits one JSON record.

```sh
nvim --headless -u NONE -i NONE -l tests/window_benchmark.lua /path/to/baseline
nvim --headless -u NONE -i NONE -l tests/window_benchmark.lua
```
