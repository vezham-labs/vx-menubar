# Pulse verification and limits

Pulse uses native macOS readings and Panel’s own score. Mole Desktop is a visual reference. Pulse never launches Mole or reads its stored data. These readings stay on this Mac.

> **Direct-download beta** · Low Lag and the system-wide sleep override are restricted to recovery. The start procedures below document earlier development tests. Keep new sessions disabled until privileged recovery has been verified on hardware.

## Priority · Mole dashboard parity on the Air

The compact menu and the standalone Pulse dashboard use the same native readings, Liquid Glass and health formula. To compare the two dashboards, open **View → Open Pulse Dashboard** and Mole’s Status window on the same Mac. Allow a few refreshes for the power and disk rates to appear.

| Check                             | Observed on the M1 Air                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               |
| --------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Standalone dashboard              | The window stayed open when switching to Settings. With both Pulse views open there was one process reader. Minimizing the dashboard with the menu closed stopped it. Reopening restored one reader. Closing the dashboard stopped it again.                                                                                                                                                                                                                                                                         |
| Health explanation                | One paired menu sample showed 30 in both apps. A later dashboard sample showed 40 in both. Pulse highlighted low free space while Mole highlighted CPU load. The reason follows Pulse’s deductions and sustained activity checks.                                                                                                                                                                                                                                                                                    |
| Memory precision                  | Both menus showed 6.36 GB used and 2.24 GB swap in one reading. Percentages can round differently.                                                                                                                                                                                                                                                                                                                                                                                                                   |
| Startup storage                   | One paired reading showed 3.6 GB available in both apps. Pulse also reported 3.4 GB immediately free. The score still uses immediately free space.                                                                                                                                                                                                                                                                                                                                                                   |
| Storage activity and warning      | The free-space bar turned red. The menu showed the busier direction. The dashboard showed both read and write rates. Disk rates change with the sample interval.                                                                                                                                                                                                                                                                                                                                                     |
| Process meters                    | The dashboard showed CPU bars, the sortable macOS power index and energy share. The index can exceed 100. A group with missing members shows a lower bound.                                                                                                                                                                                                                                                                                                                                                          |
| Protected processes               | Sorting by Power and opening WindowServer showed a live score and read-only actions. The two apps use independent measurement windows and their power scores differed.                                                                                                                                                                                                                                                                                                                                               |
| Awake with an external display    | Tests simulated power loss, display removal, heat and recovery. The physical lid stayed open.                                                                                                                                                                                                                                                                                                                                                                                                                        |
| Awake without an external display | Opened the 15-minute warning and cancelled. The live system reported `SleepDisabled 0` before and after. Tests simulated authorization, timeout, loss of power, lease loss, stalled helpers, failed writes and recovery after relaunch. In a separate shell check with an in-memory sleep flag, disposable processes exercised real parent exit and cancellation pipe closure. Both restored the simulated setting. Cancellation before start produced no write. No privileged sleep setting was changed on the Air. |

The final signed build passed Nx lint, typecheck and build, plus 425 Panel, 23 Display Kit and 35 Link Kit tests. The paired Pulse menu and Mole Status readings showed 50 for health, 44% battery, 10.8 W charging, 2.4 GB available and 531 MB for the main Rex Server group. The time to the charge limit differed by seven minutes. Disk and process rates vary between readings.

The warning and Cancel action were verified again on that build. Hardware behavior with a physically closed lid and a live privileged sleep change remains unverified.

### Process ranking on the Air · 24 December 2026

Mole’s quiet lists included rows with zero CPU and power. In a 179-group list, 72 of the 79 rows below the first 100 by memory fell within a range of 556 consecutive process IDs. Pulse now breaks measured zero ties by descending displayed PID. This approximates the observed ordering. Mole’s exact selection rule is unconfirmed.

Both Swift rankers received the same grouped native samples. Each sample was compared with the nearest Mole Status count within 650 ms after excluding the first six seconds of the run. The table shows absolute differences in group counts.

| Run                | Pairs | Original median | Updated median | Original mean | Updated mean |
| ------------------ | ----: | --------------: | -------------: | ------------: | -----------: |
| During compilation |    58 |             6.5 |              3 |          9.97 |         3.78 |
| After compilation  |    61 |              22 |             11 |         20.61 |        10.36 |

The updated rule changed 27 totals in the first run and 42 in the second. All 69 moved closer to Mole. These samples overlap in time and do not establish the exact ranking formula. Shorter windows changed more rows between samples and did not consistently reduce the gap in separate replays.

Separately, the original and updated apps were each checked twice against Mole. Median gaps were 3 and 4 before, then 4 and 4 after. The final 44 one-second pairs matched three times and differed by up to 20 groups. During that run Mole changed from 168 to 146 while Pulse changed from 148 to 149. The two dashboards sample independently, and equal counts can still include different processes.

To repeat the live check, open both dashboards, clear search and pins, turn on the Grouped filter in Pulse and sort both lists by memory. Allow the native sampler to warm up, then record both headers together each second. Keep both windows visible. The comparison tools, screen captures and raw readings stay outside the repository.

### Dock group on the Air · 24 December 2026

Mole’s Dock inspector listed the main process, one internal Dock Extra and four external arm64 Dock Extra processes. The earlier Pulse build counted only the first two in Dock. The other four accounted for 36.21 MB of physical footprint. The native sampler now recognizes both arm64 and x86-64 external tile service paths. Each helper must match the system Dock by user, start order and both kernel ownership IDs. Each PID stays available under **Inspect** and **By PID**.

| Air comparison                             |  Pulse | Mole Status |
| ------------------------------------------ | -----: | ----------: |
| Dock before the fix, ten paired readings   | 102 MB |      138 MB |
| Dock after the fix, twenty paired readings | 138 MB |      138 MB |
| Dock members after the fix                 |      6 |           6 |

Both inspectors listed the same six PIDs. The full dashboard counts still differed by a median of four groups across the twenty pairs. Activity rankings and refresh times affect those counts independently of Dock membership. Pulse keeps Mole itself in the list when it qualifies. Tests covered both external helper names, while the hardware check used Apple silicon.

### Grouped process counts on the Air · 24 December 2026

The earlier default included every measurable user group, while protected services usually had to be among the first 32 memory rows. The revised overview ranks both sources after grouping. It is an independent approximation of the visible Mole Desktop list. The two apps can choose different helpers and update at different times.

Each run used ten pairs of consecutive accessibility reads about two seconds apart, with both dashboards open on the same Air. The gap is the median of the ten absolute differences. Workloads varied across runs.

| Run                            | Pulse range | Mole range | Median gap |
| ------------------------------ | ----------: | ---------: | ---------: |
| Earlier build                  |     260–261 |    144–161 |        107 |
| Final build during Swift tests |     145–159 |    145–156 |          3 |
| Final build after compilation  |     149–155 |    144–166 |          6 |

During a busy intermediate run the median gap reached 22 and protected totals were intermittently unavailable. With the adjusted reader, WindowServer was visible and the main Rex Server memory total was complete in all 20 final checks. Before the Dock fix, a separate pair of window captures showed 152 and 156 groups. Nine of the ten leading PIDs overlapped. Pulse listed Mole among the top ten and counted 102 MB for Dock, where Mole showed 160 MB. The screenshots and per-process data remain outside the repo.

### Air comparison on 24 December 2026

We opened Pulse and Mole Status together on the M1 MacBook Air and sampled their accessibility values in sequence. We also captured each app’s menu separately. Panel used its native sampler, Liquid Glass and existing health formula. All screenshots stayed outside the repository.

| Reading                              | Pulse                             | Mole Status                       |
| ------------------------------------ | --------------------------------- | --------------------------------- |
| Health after the build               | 60, fair                          | 60, fair                          |
| CPU                                  | 15%, load 4.7                     | 15%, load 4.7                     |
| Memory and swap                      | 5.76 GB and 1.9 GB                | 5.76 GB and 1.9 GB                |
| Battery                              | 54%, 15.5 W, 2 h 32 min remaining | 54%, 15.5 W, 2 h 32 min remaining |
| Available storage                    | 4.0 GB                            | 4 GB                              |
| Rex Server, PID 13022                | 532 MB, 149 processes             | 532 MB                            |
| Rex Server, PID 32913                | 46 MB, 4 processes                | 46 MB                             |
| Process rows                         | 222                               | 148                               |
| CPU temperature and five-minute peak | 73°C and 90°C                     | 74°C and 83°C                     |

The first five groups by memory appeared in the same order. Nine of the top ten PIDs were common to both lists. Pulse included Mole in its top ten. The full lists and sampling windows differ. During the build, Pulse scored 40 while Mole scored 50. Neither app’s instantaneous score predicts an exact match on every refresh. Maintenance counters are local to Panel.

In the dashboard, ⌘F focused the search field. Searching by the displayed name returned both Rex Server totals. Searching for 13022 selected the individual process list and returned one row. A nonexistent name returned zero rows and clearing the search restored the list. For grouped services the PID column shows the lowest current service PID, excluding helpers. Sorting uses that displayed PID. Pins and selection still use the oldest service’s identity and start time. Individual actions still verify the target.

The battery tooltip distinguishes the adapter rating, adapter input, controller flow and pack power calculated from voltage and current. Discharge was visible on the Air. Tests covered charging, zero flow and missing readings. The thermal card identifies the rolling five-minute peak. The timed closed-lid warning opened and Cancel closed it. The system sleep flag stayed at zero. The override was never activated.

On the unlocked Air, the two previously failing tests for slider keyboard editing and paired file transfer passed alone and in the full run. The signed build passed lint, typecheck and all 449 Panel, 23 Display Kit and 35 Link Kit tests.

## Air dashboard follow-up

Pulse and Mole Desktop were checked on the same M1 Air with the menus opened in turn and both process views sampled together. The health formula, CPU windows and native Liquid Glass controls stay in place. The two apps can have different update times. Clean and its local history remain independent of Mole Desktop.

| Area                       | Behavior and evidence on this Air                                                                                                                                                                                                                                                                                                                                 |
| -------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Battery level              | The fill uses the displayed percentage. On the Air, 13% with the adapter attached and charging paused was red. At 14% while charging the fill was green. Tests include 15%, the 20% boundary and Low Power Mode.                                                                                                                                                  |
| Battery condition          | macOS reported service recommended, 69% maximum capacity and 1,620 cycles. No service diagnosis is inferred from the percentage.                                                                                                                                                                                                                                  |
| Power flow                 | The charging sample showed a 24 W adapter supplying 21.8 W, 10.9 W to the system and 10.9 W to the battery. Pack voltage times current was 11.9 W. Those two measurements have independent sampling windows. An unplugged sample measured 13.18 W from the battery.                                                                                               |
| Chip and storage           | The Air reported four efficiency, four performance and seven GPU cores. The Neural Engine reported 0 W idle. DRAM power varied by sample. The model identifier, active frequencies, power, SMART and small transfers were visible. The fanless Air has no Super cores.                                                                                            |
| Alerts                     | Check Now returned a live CPU reading without requesting permission or sending a notification. A separate opt-in alert checks CPU ticks every two seconds. Deterministic tests cover 30 seconds of sustained 85% load, recovery, invalid readings and gaps. The dashboard advisory uses existing full frames.                                                     |
| Processes                  | The WindowServer inspector was read-only. Rex Server included 74 login helpers and 149 processes. Pulse and Mole showed 531 MB after sampling. After the final build, Terminal measured 51.6 MB in the native sampler and 52 MB in Mole. All 500 sampled PIDs were unique.                                                                                        |
| Sustained process activity | A task using at least 100% CPU for five minutes or at least 35% of measured process energy for 30 seconds gets additional feedback. Histories are local to the active sampling session and track groups separately from PIDs. Tests cover gaps, stale reports and identity changes. Energy share is a percentage of the energy measured across sampled processes. |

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
| Storage         | Immediate and reclaimable space, utilization, low-space warning and disk I/O                                    | Live rates, decimal units and invalid disk tests                                                                             |
| Awake           | Task and display assertions, countdown, AI activity and closed-display setup checks                             | Simulated expiry, AC, display and thermal changes. Physical lid closure remains unverified                                   |
| Eject           | Individual disks, all, disk images, ignored disks and busy app diagnostics                                      | Live disposable disk image, grouped volumes and simulated failure tests                                                      |
| Menu bar        | Up to four readings in columns or a stack, including disk used and battery time                                 | Native layout checks, custom speed colors, persistence and formatter tests                                                   |
| Clean Screen    | Timed or manual, hold to exit, Escape, optional media key filtering                                             | Previous live Air and Dell timed coverage. An isolated window ignored a short click and exited once after a 1.25-second hold |
| CPU             | Blue efficiency cores and green performance cores, active average clocks and temperature                        | Live M1 readings and residency tests                                                                                         |
| Visual feedback | Plain status text, lowercase captions, memory fill, high CPU emphasis and dashes on overlapping upload segments | Live cards and synthetic overlap tests                                                                                       |

Alerts remain opt-in for camera, microphone, Bluetooth accessories, disk space, sustained CPU use and Awake status. Low Lag operates independently of the Network details. Option-click always opens Panel controls. The Air has no fan.

## Follow-up comparison on the M1 Air

The sixteen follow-up items below use macOS services, SwiftUI and AppKit. These checks leave the score formula and its sampling windows unchanged. Panel keeps its own Liquid Glass controls.

| Feature                         | How to check in Pulse                                    | Evidence and limits                                                                                                                                                                                                                                                                                                                  |
| ------------------------------- | -------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Battery temperature             | Expand Battery                                           | Live pack sensor and unit conversion tests. Missing telemetry stays unavailable.                                                                                                                                                                                                                                                     |
| Process inspection              | Select a row, then a PID for a group                     | The local inspector reads parent chain, children, thread count, working directory, disk totals and open handles. It fetches paths on expansion. The copied summary omits paths and command arguments. A matching launch agent is evidence of configuration. The exact launch trigger can remain unknown.                             |
| Process grouping                | Toggle Grouped and By PID, or search                     | Group by verified ancestry, an unambiguous app path or identical owner and executable. For Apple's WebKit services, require a system executable, matching service ID, same user and a single eligible workspace client with the expected name. Use the filter beside Grouped to switch between the overview and all measured groups. |
| Awake recovery                  | Enable Awake status changes under Pulse alerts           | Simulated low power, disconnects, overheating, cancellation, timer preservation and resumption. The monitor checks every ten seconds.                                                                                                                                                                                                |
| Additional health checks        | Click the Pulse heading                                  | Live startup SMART reading, plus simulated failure, uptime and sustained disk load. Warnings carry no points.                                                                                                                                                                                                                        |
| Compact battery                 | Leave Battery collapsed                                  | Live comparison of maximum capacity, cycle count, limit and adapter rating. The fill still shows charge.                                                                                                                                                                                                                             |
| Charge protection               | Battery → Battery Settings                               | macOS owns optimized charging and charge limits. Panel links to the system controls and reads the limit where available.                                                                                                                                                                                                             |
| Power diagnostics               | Click Top drain                                          | Opens the process with the largest positive share of recent measured energy. This is a relative share of available counters. A missing counter stays unknown.                                                                                                                                                                        |
| Maintenance history             | Click any footer counter                                 | Each category keeps its latest 20 local sessions. Date, duplicate handling and storage estimates have isolated tests. Editing totals creates no fictional sessions.                                                                                                                                                                  |
| Low Lag                         | Confirm a network change ends a session                  | Live CoreWLAN subscription on the Air. Simulated link and SSID changes exercised the restore path without reading a network name or changing Wi-Fi.                                                                                                                                                                                  |
| Clean Screen                    | Check function keys, Dictation and Escape                | Tests cover F1–F20, Fn, standard F5 and double-Fn paths, modified shortcuts and Escape. macOS can reserve keys before an event tap receives them.                                                                                                                                                                                    |
| Combined recording notification | Enable both recording alerts                             | One polling cycle coalesces same-app camera and microphone starts, or two unattributed starts. Different apps stay separate. Checked with injected readings.                                                                                                                                                                         |
| Disk images                     | Choose Show Only Disk Images in the eject menu           | Preference persists. Volume tests exclude mixed physical devices and ignored disks from bulk eject.                                                                                                                                                                                                                                  |
| Menu readings                   | Add System power and Fan speed (RPM)                     | Verified watts on the Air. Fan decoding tests cover actual tachometer data formats. The fanless Air shows a dash.                                                                                                                                                                                                                    |
| Menu animation                  | Pick a character and try Pause or Flip direction         | Five SF Symbols with native motion. Reduce Motion pauses effects. The Awake cup and file alerts have priority.                                                                                                                                                                                                                       |
| Workload captions               | Compare the CPU and GPU cards with the expanded readings | The Air showed a CPU label transition around a one-minute load of 8 on eight cores. GPU showed idle at 14%, normal at 20–58%, busy at 62%. Exact thresholds are Panel estimates.                                                                                                                                                     |

### How to interpret the new readings

- **Grouped** combines the 100 largest groups by physical memory with up to 100 groups ranked by recent activity. Positive peak CPU over six seconds comes first, with peak power breaking ties. If slots remain, groups with complete zero CPU and power readings qualify in descending order of displayed PID. Missing rates and partial group readings cannot qualify as zero. A group in both lists counts once. Pinned groups stay visible and inspecting a group keeps it available while its rank changes.
- Use the filter beside **Grouped** to show every measured group. Search includes the full sample even with the filter on. **By PID** and numeric searches show individual tasks. Filtering leaves the measured energy denominator and Pulse health score unchanged.
- Some AutoFill, Open and Save, Quick Look, appearance and Dock helpers start under launchd. For the supported system executable paths, Pulse requires matching resource and jetsam coalition IDs, a unique eligible client of the same user and a compatible start time. Dock Extra and DockHelper can only join the system Dock by their exact system paths. The ranking criteria stay the same. Grouping affects display totals and leaves individual tasks available by PID.
- Pulse measures ordinary tasks directly. Between full dashboard refreshes, the existing 300 ms CPU checks compare the signed-in user’s real-UID process IDs. A new verified login or the loss of a tracked login triggers a process update without advancing sensor history or resetting the CPU and power measurement window. A first shell can reveal a login that had no visible child yet. A new session gets one follow-up reading to catch the first allocation even if the shell keeps the same PID. Commands inside an established session use the regular 1.2-second refresh. Full refreshes also cover missing or inconclusive change hints. While the menu is open, one native macOS `/usr/bin/top` reader requests PID, user ID, memory, CPU and power every second for up to 4,096 tasks. Each valid protected service is eligible, including small CPU and power users. PID 1 is eligible only for the read-only root launchd snapshot. The reader stops when the last active Pulse view closes or minimizes.
- Pulse publishes complete reports only. The first interval has no CPU delta. Protected readings expire after four seconds. The reader runs at normal priority and restarts after ten seconds without a complete report. Under load, the process count can dip while protected readings are unavailable. A new login can join its group before the first safe memory reading. A dash means the reading is unavailable and ≥ marks a subtotal of measured members. Pulse never estimates the missing bytes from another session.
- Pulse checks the system executable, real and effective user, parent and creation times before joining a shell through a protected login process. It checks each protected PID again on refresh. Locked rows allow inspection and copying. They can show a macOS power score. Termination controls and energy shares are unavailable for these rows.
- Servers that run outside the Dock can own their own process group. Pulse groups instances by exact executable path and user, then includes their verified descendants. Different install paths stay separate. The group shows the bundle icon and up to four process types by memory. The Inspect picker and **By PID** retain the individual rows.
- CPU captions use the one-minute load divided by the core count. The boundaries are 0.5, 1 and 2. GPU captions use utilization with boundaries at 20%, 60% and 80%. These labels describe idle, normal, busy and heavy demand. The CPU number and score still use native tick deltas.
- Pulse asks macOS for the startup drive’s SMART status at most once per 15 minutes after success. Only an explicit failing status triggers a drive warning. The I/O advisory requires at least 100 MB/s combined read and write traffic for five continuous seconds. A sampling gap of more than three seconds restarts that measurement. The uptime reminder begins after 14 days.
- The storage value estimate multiplies cumulative decimal GB cleaned by an editable illustrative rate of US$0.60/GB. Set it to zero to hide the estimate. Repeat runs can free the same storage. This figure does not measure current free space or money saved.
- A battery at or below 10% off power pauses Awake until the Mac has power. Serious or critical thermal pressure pauses it until cooling. Closed-display mode also requires power and the external display. Stopping a paused session cancels automatic resumption.

## Sources and boundaries

- Opening Pulse starts a local sampler. The first CPU and disk rate measurements need two samples. After warm-up it samples the full dashboard every 1.2 seconds. It reads CPU counters before other sensors and schedules each refresh from the previous deadline to limit drift. The score is blank if CPU activity, memory pressure or startup storage cannot be measured. Missing optional hardware contributes no deductions. Closing both Pulse views stops dashboard sampling. The short health label remains available for up to a minute. Reopening keeps measured temperatures from the last five minutes without filling in gaps.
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
- [Apple’s closed-display mode](https://support.apple.com/en-ge/guide/macbook-air/apd8cdd74f57/mac) needs external accessories. Desk mode checks power, display and thermal state and releases its assertion if conditions change. Desk mode leaves system sleep settings alone. The separate 15-minute override requires explicit approval on every start.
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

That earlier build kept the reader at utility priority and requested a report every second. Process action checks now run when menus need their contents. Camera discovery is reused and the primary network route is still queried at each full refresh. A stable interface's display name is rechecked after 60 seconds or a route change. The grouped Rex Server row showed 531 MB in both apps. These short observations depend on the current workload and scheduling.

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

The live controls opened all three history views, grouped and individual process lists, a Top drain inspection with refresh, battery details and the verified SMART status. No cleanup, network switch, forced thermal condition, permission change or battery policy change was needed.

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

## Power, temperature and Dock on the M1 Air

On 24 December 2026 we opened the signed build of Panel and Mole Desktop on the same Air. The first run covered build load. The second followed the build. We read the two dashboards in sequence, and each app refreshed independently.

| Check                         | Result                                                                                                                                                                                                                                                                                                                            |
| ----------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Power at the 95% charge limit | Pulse showed a supply graph and 12.5 W from the adapter while charging was paused. Mole displayed 13 W in the paired capture. Both showed the 24 W rating separately. Automated tests cover switching sources and missing measurements.                                                                                           |
| Live temperature              | Across both runs, the mean absolute gap was 0.31°C. Of 74 pairs, 52 matched exactly and 73 were within 1°C. The largest gap was 2°C.                                                                                                                                                                                              |
| Five-minute peak              | Both showed 73°C in the first run. Pulse recorded 74°C in the second while Mole held at 73°C. The two apps can sample different short peaks.                                                                                                                                                                                      |
| Dock                          | Before the change Pulse showed 138 MB and Mole 159 MB. An independent check identified a DockHelper using 18.98 MiB with both matching coalition IDs. It exited during the build. Afterward both dashboards showed 137 MB for the same Dock PID in all 21 pairs. Regression tests cover a present helper and rejected identities. |

The display uses local sensor data. The comparison did not change scoring, ranking or the process eligibility limits. Mole is used only as a manual reference for Pulse.

## What the readings mean

- CPU and GPU load and transfer rates vary between samples. Workload names are Pulse's own usage bands. A dash represents a missing measurement. Frequencies and GPU watts require a second sample.
- The primary menu shows three processes on compact displays and five when space permits. It keeps 30 chart samples in memory.
- The dashboard battery graph shows measured adapter input on AC or draw from the battery when unplugged. If adapter input is missing, a labeled system load can appear instead. The adapter rating stays in details. A missing reading or a change of source starts a fresh graph. The colored fill still represents charge.
- On the M1 Air, the highest valid numbered PMU or PMU2 die reading tracked Mole most closely. This is a sensor proxy. The exact sensor positions and Mole’s formula are unverified. If unavailable, Pulse falls back to CPU sensor average, then other named readings. Changing sensors starts a new five-minute peak. Health scoring continues to use the CPU average.
- The temperature band changes to warm above 85°C and hot above 95°C. macOS thermal pressure is separate. Fair pressure remains visible in the caption, and serious or critical pressure takes precedence over the band. Details show pressure, the die reading and the CPU average separately.
- Power share is each process group's fraction of measured energy change during a sample. A missing reading means the system did not expose a usable delta. Wattage is available at the GPU, battery and system levels where reported.
- The menu bar sampler runs separately for selected metrics. Recording alerts poll every two seconds and can miss very short events. A shared camera may have no identifiable owner. Some accessories do not publish a Bluetooth HID battery percentage.
- Panel’s local cleanup totals include completed Panel operations and any starting amount entered by the user. Recent CLI sessions can be partial, ambiguous or missing. Panel skips unverifiable runs and remembers a bounded set of run identifiers and timestamps to avoid duplicates. It does not store deletion paths. Older unseen operations can be missed.

## Closed-lid sleep recovery

Normal Awake sessions use idle-sleep assertions. [Apple describes the difference between idle and forced sleep](https://developer.apple.com/library/archive/qa/qa1340/_index.html). The separate, timed option changes the system-wide sleep policy, a behavior [also documented by Mole](https://mole.fit/blog/mac-wont-sleep). The confirmation dialog explains the effect on manual Sleep. There is no automatic start or resume. Start is available only in Settings. The menu and standalone dashboard also offer Cancel, Stop and Restore sleep when applicable, even before the first sensor reading.

Panel checks power, lid, battery, temperature and the original sleep setting. The authorized command checks AC and the sleep flag again. It refuses to enable the override if sleep is already disabled or the flag is missing, duplicated or malformed. During approval and the active session, Panel renews a separate process once a second after safety checks pass. Ten seconds without a renewal ends the lease even if Panel hangs. The sleep helper checks the lease before starting and attempts to restore normal sleep on exit, disconnection or timeout. Explicit recovery works independently of this timer. The app also stops for thermal pressure, uncertain sensor readings or battery at 20% or lower. The timer starts with the request, so time spent authorizing can shorten a session. If the helper stalls after Stop, Panel checks the sleep flag after ten seconds. It offers recovery when the flag remains set or cannot be read. An explicit recovery request has a 90-second timeout.

If both processes stop abruptly, the setting can persist. Keep the Mac open, powered and ventilated until you confirm restoration. Open Pulse and choose **Restore sleep…** if offered. Check other keep-awake apps first. In Terminal, `pmset -g` should show `SleepDisabled 0`. If it still shows 1 and no other app needs it, run `sudo pmset -a disablesleep 0` and verify again. Never share the administrator password.

### Recovery checks on 26 December 2026

With a saved Mac connected, the installed Pulse menu refused to start Low Lag. Pulse displayed “Finish pairing and disconnect Panel Link before starting Low Lag.” The Wi-Fi interface for peer-to-peer services stayed up. We verified that normal sleep was enabled. Neither check required administrator approval.

The Low Lag script tests replace interface reads and writes, clock ticks and lease checks with a shell fixture. A failing status command that printed a plausible UP flag previously allowed a pause. The helper now checks the exit status before trusting the flag. Tests cover cancellation, failed reads, expiration, loss of the lease, a partially successful pause, idempotent restoration and three ineffective restore attempts. These tests and the closed-lid simulations leave live administrator and hardware recovery unverified.

On 27 December 2026 we also ran both cleanup traps in unprivileged test shells. Each shell sent itself a termination signal after changing its simulated setting and again during cleanup. The Low Lag and closed-lid helpers each performed one restore, verified the original state and returned `restored`. The fixtures replaced all interface and power changes. On the Air we separately confirmed that AWDL was up, `SleepDisabled` was 0 and neither recovery flag was pending. Recovery after a real privileged change remains unverified.

Panel records a pending restore before requesting a pause. If the helper stops responding or Panel relaunches, it checks whether AWDL is up. When that check fails or reports a down interface, Restore stays available. This state means recovery is unconfirmed. It can also follow a crash during the approval prompt. Panel never starts a restore on launch. Cancel the prompt if another app needs AWDL to stay off.

Tests cover launch failures, missing replies, a restore timeout and a successful helper reply with a down or unreadable interface. A verified active interface clears the pending state. The tests use isolated preferences and simulated helpers.

Low Lag verifies the interface immediately after a pause, one second later and then every ten seconds. A successful command can leave AWDL up, or macOS can bring it back before Panel polls. In either case the helper exits through the restore check. If the first confirmation is missing, malformed or comes from a failed command, the helper attempts recovery immediately.

The closed-lid tests cover launch failure during the initial request and during a recovery attempt. An existing recovery request survives a failed launch and relaunch. A helper reply of `restored` cannot clear it while the sleep flag is on or unreadable. These checks use isolated fixtures and make no changes to sleep or Wi-Fi.

### Approval time and recovery on 27 December 2026

Low Lag and the closed-lid override both start a separate process that waits for regular signals from Panel. It exits if Panel stops responding for ten seconds. It also expires after 15 minutes for a new session or 90 seconds for a restore request. Time spent waiting for administrator approval counts toward these limits. A late approval cannot restart the expired process. When monitoring stops, Panel checks the setting before clearing recovery.

The tests ran the unprivileged process through a real timeout, then used simulated elapsed time to cover both approval limits. They also checked loss of monitoring during a request, an active session and a restore. The tests left AWDL and system sleep unchanged. Recovery after a privileged change still needs hardware verification.

For a user-requested recovery, both helpers now confirm that Panel and its timer are still running immediately before each restore attempt. In four simulated cases the request expired during the first status check or after an ineffective first write. Neither helper issued a write after it detected expiry. Automatic cleanup still attempts restoration after a session loses its timer or Panel exits. These tests made no changes to Wi-Fi or sleep settings.

### Read-only recovery on 28 December 2026

Run `PANEL_TEST_RECOVERY=1 pnpm nx run panel:test --skip-nx-cache --output-style=static` on a Mac with peer-to-peer Wi-Fi up and normal sleep enabled. The test uses an isolated preferences suite and fails if either controller requests administrator access.

On the Air, the real AWDL interface and IOKit sleep flag cleared both simulated pending markers on launch. When the first reads were deliberately unavailable, both controllers kept their warnings. Retrying with live status cleared only the appropriate marker each time. The Low Lag retry used the linked state. The test never paused Wi-Fi, closed the lid or disabled sleep. A live recovery from changed system settings remains unverified.

The same opt-in also checks the helpers against the host’s read-only `ifconfig awdl0`, `pmset -g` and `pmset -g batt` output. The fixtures intercept every write. On 29 December the Air was on AC power with AWDL up and normal sleep enabled. Both helpers recognized that no restore was needed. The closed-lid helper passed its power check and the fixture intercepted its request to disable sleep. AWDL and the sleep flag were unchanged afterward.

### Recovery after process exit on 28 December 2026

On the Air, we ran each generated helper script without administrator access. A disposable Swift process owned Panel’s real heartbeat process and pipe. We replaced only the network and sleep commands with the existing in-memory test functions. The scripts used the real process IDs, one-second polling interval and exit traps.

For both Low Lag and the closed-lid override, closing the pipe ended the heartbeat while its owner stayed alive. In two separate runs the owner exited. All four runs performed exactly one simulated restore and returned `restored`. We checked the start signal and a successful heartbeat before each interruption. None of these runs changed AWDL or system sleep. They establish process-loss handling only. Privileged restoration on hardware remains unverified.

## Operating boundaries

[Low Lag](https://mole.fit/blog/mac-wifi-stutter-awdl) can disrupt other peer-to-peer services and does not guarantee lower latency. Panel checks that Wi-Fi and AWDL are on and Link is neither pairing nor connected. Only an explicit request opens a macOS administrator prompt. A temporary process attempts to restore AWDL on stop, Wi-Fi change, Link pairing or connection, timeout, sleep or exit. Both the dashboard and menu offer recovery while the native sampler warms up. If a helper stops responding, Panel checks AWDL ten seconds after Stop or 90 seconds after a Restore request. If AWDL is down or its state is unknown, Restore becomes available again. Each retry requires confirmation. If the watchdog itself is forcibly killed or hardware disappears, restoration is best effort. Check the **Restore** action when verification fails.

The sensor calls in `pulse-sensors-native.swift` and `pulse-sensors-smc.swift` use undocumented IOHID, IOReport and AppleSMC interfaces. They read available counters and do not write hardware settings. These interfaces can change with macOS. [App Review guideline 2.5.1](https://developer.apple.com/app-store/review/guidelines/#software-requirements) requires public APIs. Review this implementation before planning a Mac App Store release.

Run `pnpm nx run-many -t lint typecheck test -p panel`, then `pnpm nx run panel:build`. Verify the signed build by comparing the compact menus sequentially on the same display. Expand Pulse and Top Processes separately, check the footer at the maximum menu height, then close the menu and the dashboard to stop full sampling.
