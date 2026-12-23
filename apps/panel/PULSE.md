# Pulse verification and limits

Pulse uses native macOS readings and Panel’s own score. Mole Desktop is a visual reference. Pulse never launches Mole or reads its stored data. These readings stay on this Mac.

## Priority · Mole dashboard parity on the Air

The target is the compact menu and the standalone Status experience. Keep Pulse native, keep Liquid Glass and preserve health scoring. Use the same sampler for both views. Compare the primary health reason, storage estimate and activity, memory precision, CPU meters, process power and Awake behavior on the Air. Keep real observations separate from simulated conditions.

## Air dashboard follow-up

Pulse and Mole Desktop were checked on the same M1 Air with the menus opened in turn and both process views sampled together. The health formula, CPU windows and native Liquid Glass controls stay in place. The two apps can have different update times. Clean and its local history remain independent of Mole Desktop.

| Area                       | Behavior and evidence on this Air                                                                                                                                                                                                                                                                                                                    |
| -------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Battery level              | The fill uses the displayed percentage. On the Air, 13% with the adapter attached and charging paused was red. At 14% while charging the fill was green. Tests include 15%, the 20% boundary and Low Power Mode.                                                                                                                                     |
| Battery condition          | macOS reported service recommended, 69% maximum capacity and 1,620 cycles. No service diagnosis is inferred from the percentage.                                                                                                                                                                                                                     |
| Power flow                 | The charging sample showed a 24 W adapter supplying 21.8 W, 10.9 W to the system and 10.9 W to the battery. Pack voltage times current was 11.9 W. Those two measurements have independent sampling windows. An unplugged sample measured 13.18 W from the battery.                                                                                  |
| Chip and storage           | The Air reported four efficiency, four performance and seven GPU cores. The Neural Engine reported 0 W idle. DRAM power varied by sample. The model identifier, active frequencies, power, SMART and small transfers were visible. The fanless Air has no Super cores.                                                                               |
| Alerts                     | Check Now returned a live CPU reading without requesting permission or sending a notification. A separate opt-in alert checks CPU ticks every two seconds. Deterministic tests cover 30 seconds of sustained 85% load, recovery, invalid readings and gaps. The dashboard advisory uses existing full frames.                                        |
| Processes                  | The WindowServer inspector was read-only. Rex Server included 74 login helpers and 149 processes. Pulse and Mole showed 531 MB after sampling. After the final build, Terminal measured 51.6 MB in the native sampler and 52 MB in Mole. All 500 sampled PIDs were unique.                                                                           |
| Sustained process activity | A task using at least 100% CPU for five minutes or at least 35% of measured process energy for 30 seconds gets additional feedback. Histories are local to each open menu and track groups separately from PIDs. Tests cover gaps, stale reports and identity changes. Energy share is a percentage of the energy measured across sampled processes. |

The two launchd services observed in the earlier comparison use an exact system path, matching ownership, creation times and two kernel coalition IDs. One unambiguous running app must match. Otherwise the helper stays separate from that app. This display attribution does not grant control over helpers. The read-only request uses Apple's [XNU process interface](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/sys/proc_info_private.h) and [coalition definitions](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/mach/coalition.h). It is outside the public SDK contract, as are the optional chip energy probes.

## Pulse and Mole Desktop

Compare the compact and expanded views on the same Mac. The table covers the 15 areas of the menu comparison. Entries describe the evidence available for each behavior.

| Area            | Pulse                                                                                                           | Verification                                                                                                                 |
| --------------- | --------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------- |
| Network by App  | Live rates and 15-second, 1-minute and 5-minute averages from per-process external interface counters           | Live app traffic on the Air, sample windows, PID reuse and counter reset tests                                               |
| Speed Test      | Explicit Start, Cancel, download, upload, idle latency and loaded response time                                 | One live Air run, result decoding, cancellation and error tests                                                              |
| Processes       | Search, PID, power share, explanations, pins, recommendations, Quit, Stop and Force Quit                        | Checked stale identities and exercised Stop and Force Quit on disposable child processes                                     |
| Health          | Native CPU activity, disk space, memory pressure, battery wear and CPU temperature                              | Idle, high-load, absent hardware, invalid input, zero and score deduction tests                                              |
| Maintenance     | Local Panel totals and editor. Clean can update totals from recent CLI sessions                                 | Isolated history and duplicate detection tests                                                                               |
| Battery         | Background charge fill, time to charge limit, temperature, cycles, health, power and adapter                    | Live cap and measurements, synthetic levels and estimates                                                                    |
| Memory          | App, wired, compressed, pressure, swap and shaded usage trend                                                   | Air readings and page counter tests                                                                                          |
| GPU             | Active frequency, core count, utilization, watts and trend                                                      | Air readings plus clock, energy and reset tests                                                                              |
| Storage         | Used amount, percentage, capacity and remaining space. Details show disk I/O                                    | Live rates, decimal units and invalid disk tests                                                                             |
| Awake           | Task and display assertions, countdown, AI activity and closed-display setup checks                             | Simulated expiry, AC, display and thermal changes. Physical lid closure remains unverified                                   |
| Eject           | Individual disks, all, disk images, ignored disks and busy app diagnostics                                      | Live disposable disk image, grouped volumes and simulated failure tests                                                      |
| Menu bar        | Up to four readings in columns or a stack, including disk used and battery time                                 | Native layout checks, custom speed colors, persistence and formatter tests                                                   |
| Clean Screen    | Timed or manual, hold to exit, Escape, optional media key filtering                                             | Previous live Air and Dell timed coverage. An isolated window ignored a short click and exited once after a 1.25-second hold |
| CPU             | Blue efficiency cores and green performance cores, active average clocks and temperature                        | Live M1 readings and residency tests                                                                                         |
| Visual feedback | Plain status text, lowercase captions, memory fill, high CPU emphasis and dashes on overlapping upload segments | Live cards and synthetic overlap tests                                                                                       |

Alerts remain opt-in for camera, microphone, Bluetooth accessories, disk space, sustained CPU use and Awake status. Low Lag operates independently of the Network details. Option-click always opens Panel controls. The Air has no fan.

## Follow-up comparison on the M1 Air

The sixteen follow-up items below use macOS services, SwiftUI and AppKit. These checks leave the score formula and its sampling windows unchanged. Panel keeps its own Liquid Glass controls.

| Feature                         | How to check in Pulse                                    | Evidence and limits                                                                                                                                                                                                                                                                                                                      |
| ------------------------------- | -------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Battery temperature             | Expand Battery                                           | Live pack sensor and unit conversion tests. Missing telemetry stays unavailable.                                                                                                                                                                                                                                                         |
| Process inspection              | Select a row, then a PID for a group                     | The local inspector reads parent chain, children, thread count, working directory, disk totals and open handles. It fetches paths on expansion. The copied summary omits paths and command arguments. A matching launch agent is evidence of configuration. The exact launch trigger can remain unknown.                                 |
| Process grouping                | Toggle Grouped and By PID, or search                     | Group by verified ancestry, an unambiguous app path or identical owner and executable. For Apple's WebKit services, require a system executable, matching service ID, same user and a single eligible workspace client with the expected name. A live probe kept all 349 measured PIDs in 181 rows. The count changes with app activity. |
| Awake recovery                  | Enable Awake status changes under Pulse alerts           | Simulated low power, disconnects, overheating, cancellation, timer preservation and resumption. The monitor checks every ten seconds.                                                                                                                                                                                                    |
| Additional health checks        | Click the Pulse heading                                  | Live startup SMART reading, plus simulated failure, uptime and sustained disk load. Warnings carry no points.                                                                                                                                                                                                                            |
| Compact battery                 | Leave Battery collapsed                                  | Live comparison of maximum capacity, cycle count, limit and adapter rating. The fill still shows charge.                                                                                                                                                                                                                                 |
| Charge protection               | Battery → Battery Settings                               | macOS owns optimized charging and charge limits. Panel links to the system controls and reads the limit where available.                                                                                                                                                                                                                 |
| Power diagnostics               | Click Top drain                                          | Opens the process with the largest positive share of recent measured energy. This is a relative share of available counters. A missing counter stays unknown.                                                                                                                                                                            |
| Maintenance history             | Click any footer counter                                 | Each category keeps its latest 20 local sessions. Date, duplicate handling and storage estimates have isolated tests. Editing totals creates no fictional sessions.                                                                                                                                                                      |
| Low Lag                         | Confirm a network change ends a session                  | Live CoreWLAN subscription on the Air. Simulated link and SSID changes exercised the restore path without reading a network name or changing Wi-Fi.                                                                                                                                                                                      |
| Clean Screen                    | Check function keys, Dictation and Escape                | Tests cover F1–F20, Fn, standard F5 and double-Fn paths, modified shortcuts and Escape. macOS can reserve keys before an event tap receives them.                                                                                                                                                                                        |
| Combined recording notification | Enable both recording alerts                             | One polling cycle coalesces same-app camera and microphone starts, or two unattributed starts. Different apps stay separate. Checked with injected readings.                                                                                                                                                                             |
| Disk images                     | Choose Show Only Disk Images in the eject menu           | Preference persists. Volume tests exclude mixed physical devices and ignored disks from bulk eject.                                                                                                                                                                                                                                      |
| Menu readings                   | Add System power and Fan speed (RPM)                     | Verified watts on the Air. Fan decoding tests cover actual tachometer data formats. The fanless Air shows a dash.                                                                                                                                                                                                                        |
| Menu animation                  | Pick a character and try Pause or Flip direction         | Five SF Symbols with native motion. Reduce Motion pauses effects. The Awake cup and file alerts have priority.                                                                                                                                                                                                                           |
| Workload captions               | Compare the CPU and GPU cards with the expanded readings | The Air showed a CPU label transition around a one-minute load of 8 on eight cores. GPU showed idle at 14%, normal at 20–58%, busy at 62%. Exact thresholds are Panel estimates.                                                                                                                                                         |

### How to interpret the new readings

- Pulse measures ordinary tasks directly. Between full dashboard refreshes, the existing 300 ms CPU checks compare the signed-in user’s real-UID process IDs. A new verified login or the loss of a tracked login triggers a process update without advancing sensor history or resetting the CPU and power measurement window. A first shell can reveal a login that had no visible child yet. A new session gets one follow-up reading to catch the first allocation even if the shell keeps the same PID. Commands inside an established session use the regular 1.2-second refresh. Full refreshes also cover missing or inconclusive change hints. While the menu is open, one native macOS `/usr/bin/top` reader requests PID, user ID, memory and CPU every second for up to 4,096 tasks. It keeps ordinary protected tasks only within the 32 largest rows. Smaller tasks qualify only for verified `/usr/bin/login` sessions. Closing Pulse stops the reader.
- Pulse publishes complete reports only. The first interval has no CPU delta. Protected readings expire after four seconds and the reader restarts if it stalls. A new login can join its group before the first safe memory reading. A dash means the reading is unavailable and ≥ marks a subtotal of measured members. Pulse never estimates the missing bytes from another session.
- Pulse checks the system executable, real and effective user, parent and creation times before joining a shell through a protected login process. It checks each protected PID again on refresh. Locked rows have no process controls or power estimates.
- Servers that run outside the Dock can own their own process group. Pulse groups instances by exact executable path and user, then includes their verified descendants. Different install paths stay separate. The group shows the bundle icon and up to four process types by memory. The Inspect picker and **By PID** retain the individual rows.
- CPU captions use the one-minute load divided by the core count. The boundaries are 0.5, 1 and 2. GPU captions use utilization with boundaries at 20%, 60% and 80%. These labels describe idle, normal, busy and heavy demand. The CPU number and score still use native tick deltas.
- Pulse asks macOS for the startup drive’s SMART status at most once per 15 minutes after success. Only an explicit failing status triggers a drive warning. The I/O advisory requires at least 100 MB/s combined read and write traffic for five continuous seconds. A sampling gap of more than three seconds restarts that measurement. The uptime reminder begins after 14 days.
- The storage value estimate multiplies cumulative decimal GB cleaned by an editable illustrative rate of US$0.60/GB. Set it to zero to hide the estimate. Repeat runs can free the same storage. This figure does not measure current free space or money saved.
- A battery at or below 10% off power pauses Awake until the Mac has power. Serious or critical thermal pressure pauses it until cooling. Closed-display mode also requires power and the external display. Stopping a paused session cancels automatic resumption.

## Sources and boundaries

- Opening Pulse starts a local sampler. The first CPU and disk rate measurements need two samples. After warm-up it samples the full dashboard every 1.2 seconds. It reads CPU counters before other sensors and schedules each refresh from the previous deadline to limit drift. The score is blank if CPU activity, memory pressure or startup storage cannot be measured. Missing optional hardware contributes no deductions. Closing Pulse cancels sampling and retains only the short health label for up to a minute.
- While Pulse is open, it also checks per-core CPU ticks every 300 ms. Changes to the health assessment and login sessions can trigger an early redraw. These checks leave the disk baseline and chart history untouched.
- With a complete set of counters, Pulse compares five overlapping 1.2-second CPU measurements, ending 300 ms apart. If they span less than 35 percentage points it takes the median of the latest three. The total and bars come from that same measurement. This filters a single noisy crossing and can delay a genuine transition by one probe.
- For wider swings, warm-up or missed probes, the adaptive calculation starts with about 1.8 seconds of ticks. Pulse compares 1.2-second and 2.4-second averages when both intervals are available. If the shorter average is at least 15 percentage points higher and the regular average is at most 50%, Pulse uses the shorter interval to catch a burst. If it is at least 15 points lower, Pulse uses the longer interval to smooth recovery. The CPU value, bars and score use the same interval. This can soften a brief peak or keep a reading elevated for part of a second after the burst ends.
- Pulse starts at 100. It deducts 20 points when at most 10% of the startup disk and less than 30 GB are free, otherwise 10 for at most 20% and less than 50 GB. Elevated and critical memory pressure cost 10 and 20. Measured CPU usage costs 10 points above 50% and below 85%, or 20 at 85% and above. Pulse applies those cutoffs before rounding. A tile showing 85% can represent 84.9% or 85.1%. Click the Pulse heading to see more precision. CPU temperatures above 85°C or 95°C cost 10 or 20. Maximum battery capacity below 80% and a cycle count of at least 1,000 each cost 10.
- On a Mac with an internal battery, Pulse requests maximum capacity from the macOS power report in the background and caches it for an hour. Until a reading is available, it labels the nominal-to-design charge ratio as an estimate. An unsuccessful request retries after five minutes while Pulse is open. Both the label and the score use the same reading.
- Scores of 85, 65 and 45 mark the lower bounds for excellent, good and fair. A lower score means needs attention. These are Panel’s heuristics. The score is a snapshot and can briefly drop during intensive work.
- **Clean → Recent Mole sessions** reads up to 20 sessions on demand. Pulse displays local totals and timestamped history. App removal and optimization counts update from verified sessions.
- The Network card samples the active interface. Network by App groups processes by app and averages observations collected while that view is open. Its counters cover external interfaces, so the totals may differ. The speed test converts Apple’s responsiveness in round trips per minute to milliseconds under load.
- Charge estimates scale the reported time to full by the share of the remaining charge required to reach the system limit. Charging rates can change. The optional read of the system charging policy is isolated in `pulse-charge-limit.swift`. Failure leaves the time-to-full estimate available.
- Manual cleaning has no countdown. Escape and focus-loss protection remain active. AI mode estimates activity from CPU time in recognized clients and stops after five quiet minutes. It cannot detect every remote wait.
- [Apple’s closed-display mode](https://support.apple.com/en-ge/guide/macbook-air/apd8cdd74f57/mac) needs external accessories. Desk mode checks power, display and thermal state and releases its assertion if conditions change. Panel leaves system sleep settings alone.
- Process actions check executable, role, owner, PID and start time again at confirmation. Bulk eject checks mounted drive identity before unmounting and protects disks with excluded volumes. macOS may hide a process that holds a volume open.

## Air comparison

### Login detection and CPU cost on the M1 Air

The timing trials used the signed build immediately before returning the reader to utility priority. Pulse and Mole Desktop Status were open together with expanded process lists. Each of three temporary Terminal logins ran the same eight-second, 104 MiB workload. Time starts after the allocation and ends when the visible Terminal group reaches 100 MB. This excludes an early login row that only shows the shell. A ≥ marks a partial total while macOS measures protected tasks. Observations came from sequential accessibility reads, so they include polling and rendering delays.

| Trial | Pulse first increase | Pulse complete total | Mole first increase | Pulse drop after exit |
| ----- | -------------------: | -------------------: | ------------------: | --------------------: |
| 1     |               0.14 s |               2.47 s |              0.38 s |                0.46 s |
| 2     |               0.07 s |               2.24 s |              5.13 s |                0.34 s |
| 3     |               0.34 s |               1.22 s |              2.86 s |                0.50 s |

The median first increase fell from 1.09 seconds in the previous build to 0.14 seconds. This test measures the first visible memory increase for a Terminal login. It does not time a live Rex launch. The same verified login grouping handles both. No existing Rex sessions were changed.

Each row compares CPU time across three 12-second intervals with both lists open after warm-up. The final build has two intervals from one opening and one from a second opening. Percentages refer to one CPU core. Count Panel's macOS `top` reader separately and include it in the total. Exclude intervals where either window closed or the reader changed. Brief child processes that start and stop between observations can be missed.

| Build                                 | Panel | Reader |  Total | Mole Desktop |
| ------------------------------------- | ----: | -----: | -----: | -----------: |
| Before this pass                      | 6.05% |  5.36% | 11.41% |       28.76% |
| Intermediate, default reader priority | 5.00% |  6.11% | 11.11% |       11.85% |
| Repeat, default reader priority       | 5.00% |  6.05% | 11.05% |       22.88% |
| Final, utility reader priority        | 4.74% |  5.77% | 10.51% |       22.04% |

The final build keeps the reader at utility priority and still requests a report every second. Process action checks now run when menus need their contents. Camera discovery is reused and the primary network route is still queried at each full refresh. A stable interface's display name is rechecked after 60 seconds or a route change. The grouped Rex Server row showed 531 MB in both apps. These short observations depend on the current workload and scheduling.

### Earlier process CPU cost on the Air

With Pulse expanded and Mole Desktop’s Status window visible together, record cumulative CPU time for both apps and their running child processes after warm-up. Divide the change in CPU seconds by elapsed seconds. In each 36-second run below, the PIDs stayed stable across three 12-second intervals. Values are percentages of one CPU core. Panel totals include the native `top` reader. There was no separate persistent child in the Mole sample.

| Signed build                                 | Panel | Reader | Panel total | Mole Desktop |
| -------------------------------------------- | ----: | -----: | ----------: | -----------: |
| Before                                       | 6.19% | 12.91% |      19.10% |       30.43% |
| With event-driven reads and utility priority | 5.22% |  5.69% |      10.91% |       35.23% |

The reader now sleeps until its pipe is ready. The one-second sampling request, process coverage and 1.2-second dashboard cadence are unchanged. Two isolated utility-priority runs delivered reports about every 1.09–1.10 seconds on this Air. Both apps showed 532 MB for the main Rex Server group at the start and end of each paired CPU run. Other workloads and system scheduling can change these figures. CPU time alone does not measure battery use.

With the same temporary workload described below, the new build first showed the increase after 1.09, 0.97 and 1.28 seconds. Pulse’s complete totals took 2.14, 2.20 and 2.40 seconds. Mole first showed the increase after 2.88, 0.83 and 3.54 seconds. The median first increase took longer than in the earlier three runs. Start times were not synchronized to dashboard refreshes.

To check update frequency independently, observe the WindowServer row in both live process lists for 21 seconds. Excluding the incomplete first interval, the median gap between visible changes was 1.20 seconds in Pulse (16 intervals) and 6.24 seconds in Mole (two intervals). This measures visible changes for that row only. Identical values can hide refreshes. Pulse’s reader exited on both menu closes.

### Earlier session timing on the Air

Pulse and Mole Desktop were open on the same M1 Air. To avoid disturbing existing Rex sessions, a temporary Terminal login ran an eight-second process with a 104 MiB allocation. Times start when the process finished touching those pages and end when the changed group appeared in the app’s accessibility tree. Checks sampled the two windows in sequence, so these are approximate observations. The separate timing for Pulse’s complete total excludes any subtotal marked ≥.

| Run | Pulse first increase | Pulse measured total | Mole first increase |
| --- | -------------------: | -------------------: | ------------------: |
| 1   |               0.34 s |               1.58 s |              2.17 s |
| 2   |               0.97 s |               2.16 s |              2.92 s |
| 3   |               0.53 s |               2.78 s |              0.39 s |

Pulse dropped the test workload from its visible top rows within 0.20–0.74 seconds of exit. Both apps continued to show 531 MB for the main Rex Server group. Terminal totals differed. Mole grouped two additional launchd services, MTLCompilerService and SetStoreUpdateService, with Terminal. Pulse kept those services separate.

The earlier build had one reader while Pulse was open and zero after each close. Its initial 187-second observation used 26.61 CPU seconds, about 14% of one core. The paired measurements above supersede that estimate. The menu bar sampler runs independently.

### Follow-up menu check

With the signed feature build on the M1 Air, 50 paired observations over ten seconds showed 60 in both apps. Multiple observations can cover one refresh. This short run does not test every workload or resolve differences at CPU transitions. The two menu captures were taken in sequence. Both showed 76% memory use, 88% charge, 69% maximum capacity, 1,620 cycles and 9.9 W discharge. On adapter power the earlier menu check showed a 95% active charge limit and a 24 W adapter.

The two menus ranked ChatGPT, Dia, WindowServer, Vezham Ark and Rex Server in the same order on the Air. Both showed 531 MB for 149 processes in the main server group. The native breakdown was one server (51 MB), 74 shells (290 MB) and 74 protected login tasks (190 MB). The separate four-process server group used 45 MB in both menus. The Rex desktop app used 106 MB in both. These are snapshots. Other readings can differ between updates.

The sampler returned 429 distinct PIDs across 429 individual rows. All 74 protected login tasks remained read-only. Regression tests cover duplicate counting, recycled PIDs, mismatched owners, unrelated executables and nested helpers.

The live controls opened all three history views, grouped and individual process lists, a Top drain inspection with refresh, battery details and the verified SMART status. No cleanup, network switch, forced thermal condition, permission change or battery policy change was needed. The last full Nx pass ran 394 Panel tests, 23 Display Kit tests and 35 Link Kit tests.

### Earlier health checks

On the M1 Air, Pulse, Mole Desktop and the macOS power report all showed 69% maximum capacity and 1,619 cycles. The raw nominal-to-design ratio rounded to 70%.

Open Pulse and Mole’s Status window on the same Mac. Alternate idle time, sustained CPU load and short bursts. Record the visible score, CPU percentage and memory pressure from both windows together. Each set below contains two 40-second runs and one test with five bursts lasting 1.05–2.35 seconds. The observer polled roughly every 200 ms. Several observations can cover one refresh.

| Build and workload           | Exact scores | Mean absolute gap | Largest gap |
| ---------------------------- | -----------: | ----------------: | ----------: |
| Adaptive, two 40-second runs |      353/399 |              1.15 |          10 |
| Filtered, two 40-second runs |      346/393 |              1.20 |          10 |
| Adaptive, five short bursts  |       83/119 |              3.03 |          10 |
| Filtered, five short bursts  |       96/118 |              1.86 |          10 |

The apps agreed on memory pressure within each run. It was normal in the earlier adaptive tests and high during the filtered runs. These observations compare the two dashboards within each run. They cannot isolate the effect of one code change.

Across the three filtered runs, 203 of 204 readings more than 1.2 seconds from the nearest visible Mole score change matched. All readings, including transitions, count in the table. Pulse and Mole sample independently. During a transition the apps can measure different CPU activity, and whole percentages can conceal a threshold crossing. Pulse does not read Mole data or coordinate refreshes with Mole.

The isolated first-use check ran the Clean view and its production installer with a temporary destination. One click exposed **Scan This Mac**. Moving the installation folder away brought back **Install Mole CLI**. A separate test removed the launcher after a dry-run report and verified that reinstalling still required a new preview. No files were cleaned.

A live speed test measured 40.7 Mbps down and 87.7 Mbps up, with 101.7 ms idle and 638.1 ms under load. These are observations for that run. The physical lid was left open.

## What the readings mean

- CPU and GPU load and transfer rates vary between samples. Workload names are Pulse's own usage bands. A dash represents a missing measurement. Frequencies and GPU watts require a second sample.
- The primary menu shows three processes on compact displays and five when space permits. It keeps 30 chart samples in memory. The five-minute peak is session-local and resets when the sensor changes. Temperature falls back to another named sensor only when the CPU is unavailable. The M1 Air has no fan.
- Power share is each process group's fraction of measured energy change during a sample. A missing reading means the system did not expose a usable delta. Wattage is available at the GPU, battery and system levels where reported.
- The menu bar sampler runs separately for selected metrics. Recording alerts poll every two seconds and can miss very short events. A shared camera may have no identifiable owner. Some accessories do not publish a Bluetooth HID battery percentage.
- Panel’s local cleanup totals include completed Panel operations and any starting amount entered by the user. Recent CLI sessions can be partial, ambiguous or missing. Panel skips unverifiable runs and remembers a bounded set of run identifiers and timestamps to avoid duplicates. It does not store deletion paths. Older unseen operations can be missed.

## Operating boundaries

[Low Lag](https://mole.fit/blog/mac-wifi-stutter-awdl) can disrupt other peer-to-peer services and does not guarantee lower latency. Panel checks that Wi-Fi and AWDL are on and Link is neither pairing nor connected. Only an explicit request opens a macOS administrator prompt. A temporary process attempts to restore AWDL on stop, Wi-Fi change, Link pairing or connection, timeout, sleep or exit. The recovery control stays available while the native sampler warms up. If the watchdog itself is forcibly killed or hardware disappears, restoration is best effort. Check the **Restore** action when verification fails.

The sensor calls in `pulse-sensors-native.swift` and `pulse-sensors-smc.swift` use undocumented IOHID, IOReport and AppleSMC interfaces. They read available counters and do not write hardware settings. These interfaces can change with macOS. [App Review guideline 2.5.1](https://developer.apple.com/app-store/review/guidelines/#software-requirements) requires public APIs. Review this implementation before planning a Mac App Store release.

Run `pnpm nx run-many -t lint typecheck test -p panel`, then `pnpm nx run panel:build`. Verify the signed build by comparing the compact menus sequentially on the same display. Expand Pulse and Top Processes separately, check the footer at the maximum menu height, and close the menu to stop sampling.
