# Terminal lifecycle audit

The host pin matched the default branch at `8f8229c52bc2b7c4c3b68e2209f2081cc77b0713`.
The [baseline CI run](https://github.com/abhi-k9/toggleterm.nvim/actions/runs/49074616496)
added only the driver and a manual workflow step. The
[verification run](https://github.com/abhi-k9/toggleterm.nvim/actions/runs/49075669655)
tested the fixes at `27e560dec0bb85336e9c85ea291924dd1383a51f` on the same
five platforms and Neovim versions. The two runs used the same lifecycle
matrix. Verification also checks that the interactive shell has the job PID.

## Reproduce the checks

Run the [standard checks](../CONTRIBUTING.md#run-the-checks) from a clean checkout.
To exercise the longer test, use a fresh editor with a disposable XDG environment.

```sh
nvim --headless -u NONE -i NONE -l tests/lifecycle_audit.lua
```

The driver starts a separate editor with an attached 120 × 42 UI. Each round
covers horizontal and vertical splits, floats and tabs. Within each layout
the child waits for input until the desired window state is established.
The harness checks the terminal's final line, the output hook, the exit
code and the configured policy. A persistent shell acknowledges a second
command after rapid toggles. A file alone can become visible before a PTY
read has finished. The final acknowledgement must also appear on screen.

Each run completed 192 cycles, 48 per layout.

- 144 controlled exits covered visible and hidden windows, statuses 0 and 7,
  and all three exit policies. The test reopened hidden logs before reading
  them. 72 logs survived and 72 terminals closed automatically.
- 48 persistent shells went through 240 hide/reopen pairs, 24 external
  buffer wipes and 24 explicit shutdowns. The checks covered channel,
  PID, buffer, focus, current directory, environment, mappings and policy.
- Four objects constructed before any spawn received distinct live IDs
  and channels. The hidden helper stayed out of the ordinary list.
- Replaying the captured stdout, stderr and exit callbacks after replacement
  left the new process intact, both for a new object and a reused object.
  A 50-chunk burst scheduled one visible scroll and zero hidden scrolls.
- A separate shutdown phase left four live shells in the editor, two
  visible and two hidden. The parent verified that all four direct PIDs
  disappeared after `qa!`.

## Resource measurements

On **every** platform, before and after each 192-cycle run there were zero
active jobs, terminal buffers, registry entries, Vim timers and open Lua
libuv timers. One editor buffer, one window and one tab remained. Seven
plugin autocmds remained after five repeated setup calls. At the concurrent
checkpoint there were four active jobs, four terminal buffers, five total
buffers, four registry entries, three windows, one tab and eleven plugin
autocmds. Total autocmds increased by four and then returned to baseline.

The table gives total autocmds before and after, followed by Lua heap in
KiB after full Lua collection. The final two columns reflect a second sample
after the editor could process input and run Vimscript collection for up to
three seconds. Reachability uses a weak table of the 192 terminal objects.

| Runtime | Neovim | Autocmds | Before | After cleanup | After input | Reachable after input |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Pin, Linux | 0.12.0 | 16 | 550.4 | 1449.9 | 948.0 | 0 |
| Pin, Linux | 0.13.0 | 17 | 600.4 | 1518.5 | 1031.2 | 4 |
| Pin, Linux | nightly add9e7ef4c | 16 | 607.1 | 1529.8 | 1041.9 | 1 |
| Pin, macOS | 0.13.0 | 17 | 608.8 | 1579.7 | 1096.1 | 3 |
| [Pin, Windows](https://github.com/abhi-k9/toggleterm.nvim/actions/runs/49074616496/job/150955632446) | 0.13.0 | 17 | 596.0 | 1544.5 | 1060.8 | 4 |
| Updated, Linux | 0.12.0 | 16 | 547.1 | 1404.1 | 895.4 | 0 |
| Updated, Linux | 0.13.0 | 17 | 604.9 | 1521.9 | 1049.8 | 2 |
| Updated, Linux | nightly add9e7ef4c | 16 | 612.6 | 1580.9 | 1110.3 | 2 |
| Updated, macOS | 0.13.0 | 17 | 611.2 | 1605.0 | 1126.2 | 1 |
| [Updated, Windows](https://github.com/abhi-k9/toggleterm.nvim/actions/runs/49075669655/job/150959017055) | 0.13.0 | 17 | 614.7 | 1673.0 | 1197.4 | 3 |

The initial long RPC call retained all 192 objects through job callbacks.
A plain Neovim `jobstart` control also held callbacks until the editor
returned to input processing. Four consecutive batches in a single editor
reloaded the driver each time and left 11 weakly tracked objects on the pin
and 13 on an intermediate build (`dfe01df`) after 768 cycles. In a separate local diagnostic, flushing
LuaJIT traces in the disposable editor reduced the first batch from 1065.2
to 627.2 KiB and one reachable object to zero. The second batch ended at
629.8 KiB with zero objects after flushing. With JIT disabled both batches
had zero surviving objects before the flush. The plugin does not force
collection or change JIT settings. These measurements include interpreter
caches. They do not bound native memory or prove a long-term plateau.

## Reproductions and fixes

1. Open IDs 11 and 15. Hide the group, shut down 15 and spawn a background
   shell with ID 15. On the pin, the saved view reopened and focused the
   unrelated shell in both scopes. The registry now identifies each registration
   with a sequence number. A restart keeps its registration. Restoring a view
   checks the sequence again for every member and the final focus target.
2. Duplicate a terminal with `:split` and close the tracked window while
   the duplicate has focus. The pin reported `is_open() == false` and a
   subsequent open produced two views. Recovery now finds the surviving
   window once on a lost handle. A cached miss preserves the last handle
   while a hidden job receives output.
3. Open a split in tab A. From a new tab B create another split under global
   scope. Both windows land in A but the second terminal recorded B as owner.
   The updated code follows the actual split placement. Per-tab scope still
   places new splits in B.
4. Count calls to `find_open_windows` over 50 group hide/restore pairs.
   The count fell from 150 to 100. A global search now uses a single
   `nvim_list_wins` call. The first restored split can reuse an empty search
   until hooks run. Numbered pairs still made 100 layout searches, plus
   50 native lookups for lost handles. Repeating 50 resize events at the
   same grid produced zero float reconfigurations on both trees. These counts cover
   Lua API calls. The tests did not measure internal renderer frames.

The six new Plenary cases include session restoration of a marked shell.
Linux 0.12, 0.13 and nightly passed **103/103** specs after the changes
and **97/97** before. All five CI jobs passed smoke and native lifecycle
tests. StyLua and
LuaLS passed. Additional Linux probes exercised `:bdelete!`, `:bunload!`
and `:bwipeout!` while visible and hidden, with inheritance enabled and
disabled. An unmanaged PTY survived all 12 cases per version and tree. A
float resized from 100 × 32 to 55 × 16, then 28 × 9 and back to 100 × 32
at grid sizes 120 × 42, 57 × 19, 30 × 12 and 120 × 42.

## Process cleanup and coverage limits

- On Linux 0.12 and 0.13, immediately forcing an external wipe after a write
  stalled the pin beyond a four-second watchdog. Using only Neovim's
  `jobstart`, `chansend` and `nvim_buf_delete` also stalled. In the
  [channel cleanup code](https://github.com/neovim/neovim/blob/v0.13.0/src/nvim/channel.c#L935-L954),
  pending requests requeue cleanup until libuv makes progress. The managed
  wipe now processes only fast events, with up to 250 ms to drain input on
  Unix. External writes that bypass Toggleterm's input methods are outside
  this workaround.
- On each Linux version, 60 additional wipes after `term:write()` completed
  without a hang. The check alternated visible and hidden shells and ran
  ten iterations per payload and timing. Payloads of 36 bytes, 64 KiB and
  1 MiB preceded either immediate or scheduled API deletion. CI also covers
  `:bdelete!`, `:bunload!` and `:bwipeout!` with a live helper.
- On the pin, Linux 0.13 CI found 46 of 48 interactive shells exited but
  awaiting reaping and two already gone. For plain executables under known
  POSIX shells, `exec` now replaces the command wrapper without dropping
  the session marker. All three updated Linux jobs observed **48/48**
  matching PIDs and zero orphaned interactive shells. Shell arguments,
  custom command strings and other interpreters retain their own launch
  semantics. Processes deliberately detached by user commands are outside
  the ownership checks.
- The long native Windows run used cmd.exe. The lifecycle checks also
  exercised Windows PowerShell and PowerShell 7. Local Linux checks passed
  with sh, bash, zsh, fish 4.9.3 and Nushell 0.117.0. The Unix paste stress
  cases, `/proc` descendant measurements and timings have no Windows
  equivalents in this report.

## Paired timings

Linux x86-64, Neovim 0.13.0, `/bin/sh`, 120 × 42. For each driver,
24 pairs used fresh editors with the same temporary project. Run order
alternated by pair. Times are microseconds per operation. Each cell lists
**median / p95 / minimum–maximum** of the per-editor measurements.
P95 uses nearest rank. The last column summarizes the 24 individual
differences (updated minus pin). It can differ from subtracting two medians.

From the temporary project, set `driver_root` to the absolute local checkout
and `tree` to the absolute path of either version. Run the same driver on
each tree. Repeat in alternating order for the distribution.

```sh
nvim --headless -u NONE -i NONE -l "$driver_root/tests/layout_benchmark.lua" "$tree"
nvim --headless -u NONE -i NONE -l "$driver_root/tests/benchmark.lua" "$tree"
```

### One PTY across increasing tab counts

The [layout driver](layout_benchmark.lua) keeps one real shell in the first
tab. Each sample warms up with 12 pairs and averages 150 hide/reopen pairs.
Group and numbered operations use `toggle()`. Direct operations call
`close()` and `open()`.

| Tabs | Operation | Pin | Updated | Paired change |
| ---: | --- | ---: | ---: | ---: |
| 1 | group | 83.10 / 97.47 / 74.85–104.23 | 78.56 / 101.91 / 71.26–116.20 | −4.94 / 11.98 / −24.28–21.57 |
| 1 | numbered | 71.61 / 85.94 / 61.91–93.84 | 68.84 / 89.57 / 60.37–99.75 | −1.72 / 21.78 / −28.90–34.39 |
| 1 | direct | 68.40 / 109.25 / 59.84–473.75 | 64.90 / 162.70 / 56.56–267.20 | −4.73 / 93.09 / −410.98–198.20 |
| 8 | group | 93.63 / 119.23 / 85.46–128.89 | 82.00 / 92.32 / 73.57–106.05 | −11.78 / −4.58 / −41.34–−3.78 |
| 8 | numbered | 87.70 / 110.69 / 77.86–173.57 | 80.17 / 98.96 / 72.88–111.57 | −4.84 / 8.27 / −97.36–24.16 |
| 8 | direct | 79.94 / 96.10 / 71.42–96.28 | 77.08 / 93.60 / 68.27–101.53 | −2.04 / 12.15 / −23.48–18.42 |
| 24 | group | 137.72 / 156.28 / 123.46–160.87 | 106.52 / 131.78 / 98.11–166.58 | −25.46 / −1.62 / −51.04–10.30 |
| 24 | numbered | 120.22 / 149.71 / 105.29–182.38 | 106.79 / 140.95 / 96.46–338.30 | −14.46 / 27.32 / −69.69–225.70 |
| 24 | direct | 100.20 / 134.99 / 88.82–146.72 | 94.85 / 108.26 / 83.96–110.09 | −2.87 / 8.10 / −48.09–14.69 |

At 24 tabs, median group latency fell 22.7% and p95 fell 15.7%.
At one tab the median also fell, while group p95 rose from 97.47 to
101.91 µs. The direct path had more variable tail latency at one tab.

### One tab across increasing job counts

The [existing benchmark](benchmark.lua) varies the number of live shells
instead. It times initial setup once per editor, 100 reopen/hide pairs per
job count, 100 unchanged resizes and per-job shutdown without waiting for
process exit in the timing interval. It verifies cleanup afterwards.
The selector includes formatting the rows and excludes provider drawing.

| Jobs | Operation | Pin | Updated | Paired change |
| ---: | --- | ---: | ---: | ---: |
| 1 | cold | 2206.57 / 3001.06 / 1922.24–3854.46 | 2326.44 / 2762.99 / 1972.91–4570.33 | 152.34 / 509.87 / −1791.61–2055.63 |
| 1 | cycle | 78.71 / 95.31 / 72.50–531.72 | 79.50 / 120.06 / 69.47–138.65 | −0.74 / 43.27 / −450.34–64.03 |
| 1 | lookup | 0.0036 / 0.0071 / 0.0029–0.0109 | 0.0037 / 0.0056 / 0.0031–0.0059 | −0.0000 / 0.0022 / −0.0075–0.0025 |
| 1 | list | 0.2465 / 0.3970 / 0.2210–0.4440 | 0.2400 / 0.3150 / 0.2180–0.3270 | −0.0025 / 0.0590 / −0.1990–0.0660 |
| 1 | picker | 7.90 / 9.51 / 7.17–9.67 | 7.92 / 10.62 / 7.03–10.82 | 0.05 / 2.44 / −2.26–2.84 |
| 1 | resize | 3.69 / 6.35 / 3.02–7.25 | 3.51 / 4.50 / 3.12–5.52 | −0.08 / 0.94 / −3.97–2.50 |
| 1 | shutdown | 164.75 / 234.09 / 122.15–295.41 | 191.57 / 250.27 / 153.60–261.76 | 38.27 / 74.69 / −84.28–86.87 |
| 8 | cycle | 62.88 / 77.73 / 57.60–81.60 | 64.56 / 78.78 / 55.75–109.50 | 2.71 / 13.90 / −18.39–48.00 |
| 8 | lookup | 0.0238 / 0.1037 / 0.0221–0.1195 | 0.0250 / 0.0472 / 0.0218–0.0692 | −0.0008 / 0.0250 / −0.0957–0.0462 |
| 8 | list | 0.3800 / 0.5270 / 0.3170–0.9300 | 0.3915 / 0.5820 / 0.3180–2.5870 | 0.0120 / 0.1550 / −0.5810–2.1870 |
| 8 | picker | 7.35 / 9.98 / 6.43–34.34 | 7.48 / 9.04 / 6.80–9.87 | 0.35 / 1.56 / −24.47–1.73 |
| 8 | resize | 4.39 / 6.20 / 3.88–33.41 | 4.41 / 6.77 / 3.95–10.07 | −0.08 / 2.76 / −29.39–5.71 |
| 8 | shutdown | 116.80 / 158.11 / 87.06–851.06 | 116.70 / 175.11 / 84.77–497.30 | −2.82 / 64.87 / −694.21–364.88 |
| 24 | cycle | 68.66 / 82.38 / 61.73–88.85 | 68.55 / 83.10 / 61.31–89.55 | −0.59 / 16.31 / −21.07–25.24 |
| 24 | lookup | 0.0258 / 0.0425 / 0.0215–0.0471 | 0.0261 / 0.0334 / 0.0218–0.0484 | 0.0005 / 0.0084 / −0.0184–0.0267 |
| 24 | list | 0.5125 / 0.7170 / 0.4730–0.8000 | 0.5385 / 0.8550 / 0.4730–1.7340 | 0.0280 / 0.3590 / −0.1920–1.2560 |
| 24 | picker | 8.06 / 10.29 / 7.08–12.54 | 8.25 / 9.45 / 7.33–9.97 | 0.21 / 1.33 / −4.19–2.04 |
| 24 | resize | 3.89 / 5.56 / 3.55–5.98 | 3.88 / 5.15 / 3.52–6.29 | −0.04 / 1.51 / −2.46–1.79 |
| 24 | shutdown | 109.83 / 128.65 / 91.42–204.76 | 101.94 / 123.88 / 78.72–154.89 | −6.72 / 25.92 / −114.97–48.78 |

The largest benefit appeared when restoration could skip a scan of many
tabs. Median cold setup rose by 120 µs. Median shutdown rose by 27 µs for
one job and fell by 8 µs per job at 24. These measurements include process
scheduling noise. No timing threshold is imposed in CI.
