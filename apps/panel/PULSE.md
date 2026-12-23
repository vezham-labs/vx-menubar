# Pulse verification and limits

Pulse uses native macOS readings and Panel’s own score. Mole Desktop is a visual reference. Pulse never launches Mole or reads its stored data. These readings stay on this Mac.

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

Alerts remain opt-in for camera, microphone, Bluetooth accessories and disk space. Low Lag operates independently of the Network details. Option-click always opens Panel controls. The Air has no fan.

## Sources and boundaries

- Opening Pulse starts a local sampler. The first CPU and disk rate measurements need two samples. After warm-up it samples the full dashboard every 1.2 seconds. It reads CPU counters before other sensors and schedules each refresh from the previous deadline to limit drift. The score is blank if CPU activity, memory pressure or startup storage cannot be measured. Missing optional hardware contributes no deductions. Closing Pulse cancels sampling and retains only the short health label for up to a minute.
- While Pulse is open, it also checks per-core CPU ticks every 300 ms. Only changes to the health assessment trigger an early redraw. These checks leave the disk baseline, process list and chart history untouched.
- With a complete set of counters, Pulse compares five overlapping 1.2-second CPU measurements, ending 300 ms apart. If they span less than 35 percentage points it takes the median of the latest three. The total and bars come from that same measurement. This filters a single noisy crossing and can delay a genuine transition by one probe.
- For wider swings, warm-up or missed probes, the adaptive calculation starts with about 1.8 seconds of ticks. Pulse compares 1.2-second and 2.4-second averages when both intervals are available. If the shorter average is at least 15 percentage points higher and the regular average is at most 50%, Pulse uses the shorter interval to catch a burst. If it is at least 15 points lower, Pulse uses the longer interval to smooth recovery. The CPU value, bars and score use the same interval. This can soften a brief peak or keep a reading elevated for part of a second after the burst ends.
- Pulse starts at 100. It deducts 20 points when at most 10% of the startup disk and less than 30 GB are free, otherwise 10 for at most 20% and less than 50 GB. Elevated and critical memory pressure cost 10 and 20. Measured CPU usage costs 10 points above 50% and below 85%, or 20 at 85% and above. Pulse applies those cutoffs before rounding. A tile showing 85% can represent 84.9% or 85.1%. Click the Pulse heading to see more precision. CPU temperatures above 85°C or 95°C cost 10 or 20. Maximum battery capacity below 80% and a cycle count of at least 1,000 each cost 10.
- On a Mac with an internal battery, Pulse requests maximum capacity from the macOS power report in the background and caches it for an hour. Until a reading is available, it labels the nominal-to-design charge ratio as an estimate. An unsuccessful request retries after five minutes while Pulse is open. Both the label and the score use the same reading.
- Scores of 85, 65 and 45 mark the lower bounds for excellent, good and fair. A lower score means needs attention. These are Panel’s heuristics. The score is a snapshot and can briefly drop during intensive work.
- **Clean → Recent Mole sessions** reads up to 20 sessions on demand. Pulse only displays local totals. App removal and optimization counts update from verified sessions.
- The Network card samples the active interface. Network by App groups processes by app and averages observations collected while that view is open. Its counters cover external interfaces, so the totals may differ. The speed test converts Apple’s responsiveness in round trips per minute to milliseconds under load.
- Charge estimates scale the reported time to full by the share of the remaining charge required to reach the system limit. Charging rates can change. The optional read of the system charging policy is isolated in `pulse-charge-limit.swift`. Failure leaves the time-to-full estimate available.
- Manual cleaning has no countdown. Escape and focus-loss protection remain active. AI mode estimates activity from CPU time in recognized clients and stops after five quiet minutes. It cannot detect every remote wait.
- [Apple’s closed-display mode](https://support.apple.com/en-ge/guide/macbook-air/apd8cdd74f57/mac) needs external accessories. Desk mode checks power, display and thermal state and releases its assertion if conditions change. Panel leaves system sleep settings alone.
- Process actions check executable, role, owner, PID and start time again at confirmation. Bulk eject checks mounted drive identity before unmounting and protects disks with excluded volumes. macOS may hide a process that holds a volume open.

## Air comparison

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

[Low Lag](https://mole.fit/blog/mac-wifi-stutter-awdl) can disrupt other peer-to-peer services and does not guarantee lower latency. Panel checks that Wi-Fi and AWDL are on and Link is neither pairing nor connected. Only an explicit request opens a macOS administrator prompt. A temporary process attempts to restore AWDL on stop, Link pairing or connection, timeout, sleep or exit. The recovery control stays available while the native sampler warms up. If the watchdog itself is forcibly killed or hardware disappears, restoration is best effort. Check the **Restore** action when verification fails.

The sensor calls in `pulse-sensors-native.swift` use undocumented IOHID and IOReport entry points. They read available counters and do not write hardware settings. These interfaces can change with macOS. [App Review guideline 2.5.1](https://developer.apple.com/app-store/review/guidelines/#software-requirements) requires public APIs. Review this implementation before planning a Mac App Store release.

Run `pnpm nx run-many -t lint typecheck test -p panel`, then `pnpm nx run panel:build`. Verify the signed build by comparing the compact menus sequentially on the same display. Expand Pulse and Top Processes separately, check the footer at the maximum menu height, and close the menu to stop sampling.
