# Terminal lifecycle audit

The host pin matched the default branch at `8f8229c52bc2b7c4c3b68e2209f2081cc77b0713`.
The [native CI run](https://github.com/abhi-k9/toggleterm.nvim/actions/runs/49074616496)
used `92bdeecb381cf9acb8cf0cf747702d4926f2b331`. Its only changes were the audit
driver and the manual CI step. The local runtime under test is
`dfe01dfde6505a48bdababef1ade897efdeef139`. No host or dependency changes
were involved.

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
| Local, Linux | 0.12.0 | 16 | 541.9 | 1434.4 | 948.5 | 1 |
| Local, Linux | 0.13.0 | 17 | 600.1 | 1521.1 | 1038.2 | 3 |

The initial long RPC call retained all 192 objects through job callbacks.
A plain Neovim `jobstart` control also held callbacks until the editor
returned to input processing. Four consecutive batches in a single editor
reloaded the driver each time and left 11 weakly tracked objects on the pin
and 13 locally after 768 cycles. In a separate local diagnostic, flushing
LuaJIT traces in the disposable editor reduced the first batch from 1065.2
to 627.2 KiB and one reachable object to zero. The second batch ended at
629.8 KiB with zero objects after flushing. With JIT disabled both batches
had zero surviving objects before the flush. The plugin does not force
collection or change JIT settings. These measurements include interpreter
caches. They do not bound native memory or prove a long-term plateau.

## Reproductions and local fixes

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
   The local change follows the actual split placement. Per-tab scope still
   places new splits in B.
4. Count calls to `find_open_windows` over 50 group hide/restore pairs.
   The count fell from 150 to 100. A global search now uses a single
   `nvim_list_wins` call. The first restored split can reuse an empty search
   until hooks run. Numbered pairs still made 100 layout searches, plus
   50 native lookups for lost handles. Repeating 50 resize events at the
   same grid produced zero float reconfigurations on both trees. These counts cover
   Lua API calls. The tests did not measure internal renderer frames.

The five added Plenary cases failed on the respective pre-fix paths.
Both Linux versions passed smoke, native lifecycle and **102/102** tests
with the fixes. Stock CI passed **97/97** on each Linux version. StyLua and
LuaLS passed. Additional Linux probes exercised `:bdelete!`, `:bunload!`
and `:bwipeout!` while visible and hidden, with inheritance enabled and
disabled. An unmanaged PTY survived all 12 cases per version and tree. A
float resized from 100 × 32 to 55 × 16, then 28 × 9 and back to 100 × 32
at grid sizes 120 × 42, 57 × 19, 30 × 12 and 120 × 42.

## Limits and remaining risks

- On both Linux versions, sending input then immediately forcing an external
  buffer wipe stalled the first iteration beyond an external four-second
  watchdog. The same sequence using only `jobstart`, `chansend` and
  `nvim_buf_delete` also stalled. The plugin's `shutdown()` completed 30/30
  adjacent write/shutdown trials per version. Prefer that method after
  programmatic writes. The unsynchronized external wipe remains a risk.
- A marked Unix shell command can have a wrapper and an interactive child.
  The Linux 0.13 CI observer saw 46 of 48 inner shells already exited but
  awaiting reaping, and two already gone. No running descendant remained at
  the check. Local Linux runs used a child subreaper. One early watchdog
  failed to reap a stalled editor and two shells, leaving three defunct
  entries owned by the container's PID 1. Later runs collected their own
  descendants. Signal zero alone cannot distinguish a zombie.
- The long native Windows run used cmd.exe. The stock lifecycle tests also
  exercised Windows PowerShell and PowerShell 7. Windows and macOS coverage
  applies to the pinned runtime. Descendant inspection via `/proc` and the
  timings below are Linux-only. The local Unix shell checks ran sh, bash
  and zsh. Fish and Nushell were unavailable in the local environment.

## Paired timings

Linux x86-64, Neovim 0.13.0, `/bin/sh`, 120 × 42. For each driver,
24 pairs used fresh editors with the same temporary project. Run order
alternated by pair. Times are microseconds per operation. Each cell lists
**median / p95 / minimum–maximum** of the per-editor measurements.
P95 uses nearest rank. The last column summarizes the 24 individual
differences (local minus pin). It can differ from subtracting two medians.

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

| Tabs | Operation | Pin | Local | Paired change |
| ---: | --- | ---: | ---: | ---: |
| 1 | group | 84.98 / 134.53 / 74.20–215.52 | 80.17 / 98.59 / 71.75–99.25 | −3.69 / 18.11 / −130.02–19.35 |
| 1 | numbered | 73.83 / 94.33 / 63.58–101.10 | 70.14 / 84.63 / 62.15–86.95 | −3.17 / 16.92 / −20.21–22.50 |
| 1 | direct | 68.84 / 88.69 / 60.26–116.30 | 64.93 / 98.98 / 57.05–103.78 | −4.56 / 34.13 / −57.07–35.30 |
| 8 | group | 94.60 / 117.92 / 83.65–122.85 | 80.29 / 113.00 / 71.97–150.86 | −13.15 / 10.76 / −40.88–59.99 |
| 8 | numbered | 89.37 / 111.09 / 77.78–111.59 | 83.91 / 107.98 / 74.14–118.56 | −4.00 / 17.38 / −32.13–30.20 |
| 8 | direct | 78.86 / 91.77 / 70.04–108.18 | 77.12 / 99.11 / 68.21–114.29 | −2.73 / 25.41 / −21.09–30.70 |
| 24 | group | 139.20 / 193.16 / 121.22–199.18 | 107.72 / 162.93 / 96.08–223.62 | −30.12 / 27.16 / −95.48–84.37 |
| 24 | numbered | 118.77 / 155.53 / 105.16–178.62 | 107.45 / 131.69 / 95.89–153.45 | −9.86 / 17.21 / −75.71–31.78 |
| 24 | direct | 100.19 / 135.76 / 89.24–138.85 | 94.93 / 198.25 / 83.66–271.00 | −3.89 / 96.71 / −46.13–172.37 |

Median group latency fell by 23% at 24 tabs. The largest local sample was
slower than the largest baseline sample, and the direct path had a higher
p95 at 24 tabs. A separate 24-pair run with the same workload before
formatting the driver measured 133.34 → 102.10 µs for the median group
operation at 24 tabs.

### One tab across increasing job counts

The [existing benchmark](benchmark.lua) varies the number of live shells
instead. It times initial setup once per editor, 100 reopen/hide pairs per
job count, 100 unchanged resizes and per-job shutdown without waiting for
process exit in the timing interval. It verifies cleanup afterwards.
The selector includes formatting the rows and excludes provider drawing.

| Jobs | Operation | Pin | Local | Paired change |
| ---: | --- | ---: | ---: | ---: |
| 1 | cold | 2410.09 / 3000.36 / 1996.93–4287.51 | 2435.62 / 3019.86 / 2118.95–4114.36 | 89.82 / 803.53 / −2043.60–2014.35 |
| 1 | cycle | 88.75 / 121.56 / 72.39–147.60 | 84.81 / 119.18 / 70.78–130.37 | −2.77 / 37.09 / −68.75–41.09 |
| 1 | lookup | 0.0040 / 0.0072 / 0.0034–0.0108 | 0.0037 / 0.0110 / 0.0025–0.0218 | −0.0004 / 0.0073 / −0.0068–0.0177 |
| 1 | list | 0.2670 / 0.3740 / 0.2290–0.7520 | 0.2445 / 0.3480 / 0.2230–0.3660 | −0.0185 / 0.0790 / −0.4040–0.1250 |
| 1 | picker | 8.27 / 11.48 / 7.31–17.57 | 8.45 / 16.27 / 7.38–17.64 | −0.04 / 1.65 / −3.68–6.16 |
| 1 | resize | 3.85 / 10.32 / 3.06–22.31 | 3.41 / 5.15 / 3.09–34.76 | −0.33 / 0.43 / −19.19–29.33 |
| 1 | shutdown | 183.78 / 277.85 / 140.29–517.58 | 181.00 / 265.84 / 135.74–271.71 | −3.59 / 74.96 / −375.14–93.05 |
| 8 | cycle | 69.77 / 98.74 / 59.44–111.69 | 69.55 / 132.93 / 56.49–204.11 | −2.40 / 71.05 / −28.58–142.57 |
| 8 | lookup | 0.0245 / 0.0500 / 0.0212–0.0512 | 0.0252 / 0.0404 / 0.0216–0.1420 | 0.0007 / 0.0150 / −0.0239–0.1134 |
| 8 | list | 0.3720 / 0.5210 / 0.3240–0.7520 | 0.4130 / 0.8180 / 0.3420–1.8520 | 0.0395 / 0.4560 / −0.3190–1.3310 |
| 8 | picker | 8.06 / 11.53 / 6.92–27.75 | 8.24 / 12.77 / 6.91–71.82 | 0.39 / 3.99 / −20.55–64.40 |
| 8 | resize | 4.54 / 8.03 / 3.89–40.10 | 4.51 / 7.36 / 3.94–9.69 | 0.04 / 3.19 / −35.87–5.25 |
| 8 | shutdown | 132.75 / 224.08 / 103.58–239.02 | 139.63 / 451.17 / 90.07–564.29 | 6.71 / 304.93 / −44.79–452.36 |
| 24 | cycle | 70.07 / 96.59 / 63.04–117.97 | 73.50 / 95.38 / 57.88–119.28 | 4.26 / 29.21 / −51.73–50.15 |
| 24 | lookup | 0.0266 / 0.0348 / 0.0225–0.0365 | 0.0255 / 0.0358 / 0.0215–0.0786 | −0.0012 / 0.0105 / −0.0110–0.0554 |
| 24 | list | 0.5220 / 1.8460 / 0.4720–1.8600 | 0.5330 / 0.8820 / 0.4830–1.7550 | −0.0125 / 0.3940 / −1.2960–1.2390 |
| 24 | picker | 8.48 / 16.84 / 7.27–26.32 | 8.38 / 11.39 / 7.55–13.81 | 0.14 / 2.63 / −18.36–6.12 |
| 24 | resize | 3.88 / 4.91 / 3.55–15.30 | 3.89 / 5.49 / 3.46–6.16 | −0.15 / 1.11 / −11.12–2.36 |
| 24 | shutdown | 121.47 / 141.92 / 82.42–184.13 | 119.30 / 191.47 / 91.86–508.48 | 4.68 / 80.20 / −74.94–370.92 |

The largest benefit appeared when restoration could skip a scan of many
tabs. The one-tab controls show a higher median cycle time with 24 jobs
and a higher shutdown p95 with eight and 24 jobs. These local results
do not establish a general speedup, and no CI timing threshold is imposed.
