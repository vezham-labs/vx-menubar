# Pulse verification and limits

The target is the compact Mole menu on a MacBook Air. Panel keeps its own macOS Liquid Glass controls, uses the installed Mole CLI and runs independently of Mole Desktop. The menu does not forward these readings over Link.

## Menu parity goal

Check the compact and expanded Pulse views against Mole Desktop on the same Air. Keep the system Liquid Glass controls and group secondary readings under details. Verify the following 15 areas before declaring parity.

- [ ] Network by app with time ranges
- [ ] Throughput and latency tests, including latency under load
- [ ] Process explanations and guarded Stop and Force Quit
- [ ] Health score and source
- [ ] Maintenance counters with clear provenance
- [ ] Battery background charge level, temperature and time to 95%
- [ ] App, wired and compressed memory
- [ ] GPU frequency and core count
- [ ] Used storage and percentage
- [ ] Awake timers, AI activity and lid behavior
- [ ] Batch ejection, images, exclusions and busy apps
- [ ] Menu layout and metrics
- [ ] Clean Screen exit options
- [ ] Efficiency and performance core groups
- [ ] Status cues, process highlighting and memory shading

## Comparison checklist

| Area         | Panel behavior                                                                                                         | Verification                                                                                                                               |
| ------------ | ---------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------ |
| Health       | The score and explanation come from the installed CLI. The desktop formula is unavailable.                             | Compared both menus on the Air. Exact numbers can differ.                                                                                  |
| CPU          | Per-core graph, workload, average die temperature, active efficiency and performance core frequencies                  | Live M1 readings and counter tests                                                                                                         |
| GPU          | Usage, workload, trend and watts                                                                                       | Live utilization and energy deltas, reset tests                                                                                            |
| Thermal      | macOS state and peak of the current sensor over the last five minutes of open-menu samples                             | Checked current and peak readings, expiry and sensor changes                                                                               |
| Memory       | Pressure, usage, trend and swap used and total                                                                         | Live readings and JSON tests                                                                                                               |
| Storage      | Free space, read and write rates, low space alert                                                                      | Live rates, simulated threshold crossing                                                                                                   |
| Network      | Active connection, upload and download trends and optional Low Lag                                                     | Verified the warning and cancellation on the Air. The watchdog used a simulated interface for pause, timeout and restoration.              |
| Battery      | Level, health, cycles, Low Power Mode, remaining time, battery power graph, volts, signed current and system watts     | Observed discharge and charging. The public power API reported a 24 W adapter.                                                             |
| Processes    | Search by name or PID, sortable columns, power share, details, pins, copy, reveal, Activity Monitor and confirmed quit | Expanded list on the Air, simulated changes and stale PID tests. No real app was quit through the list.                                    |
| Awake        | Task or display assertion, optional timer and menu bar cup                                                             | Fake assertions, cancellation, expiry setup and failure paths                                                                              |
| Clean Screen | Timed covers, Escape, optional media key filtering and suspended input routes                                          | Verified full-screen coverage of the Air and Dell, active media filter, Escape and the one-minute timeout. Both exits released the filter. |
| Alerts       | Opt-in camera, microphone, Bluetooth accessory and startup disk alerts. Per-app mute for identified recording apps     | Checked idle camera and microphone and a live low disk condition. No Bluetooth readings or notification grant were available.              |
| Maintenance  | Reported Panel cleanup sizes, verified CLI uninstall and optimization items, editable starting figures                 | Synthetic history, duplicate suppression, partial sizes and edited baselines. No cleanup or personal history read during verification.     |
| Menu bar     | Up to four different live readings plus optional network rates and a load-responsive SF Symbol                         | Formatter, sampler and cadence tests                                                                                                       |
| Controls     | Separate left and right click targets and global shortcuts. Option-click opens Panel controls.                         | Preference and shortcut tests                                                                                                              |

## What the readings mean

- The CLI and the desktop app sample at different instants. Usage, rates and the proprietary desktop health score need not agree. Workload names are Pulse's own usage bands. A dash represents a missing measurement. Frequencies and GPU watts require a second sample.
- The primary menu shows three processes on compact displays and five when space permits. It keeps 30 chart samples in memory. The five-minute peak is session-local and resets when the sensor changes. Temperature falls back to another named sensor only when the CPU is unavailable. The M1 Air has no fan.
- Power share is each process group's fraction of measured energy change during a sample. A missing reading means the system did not expose a usable delta. Wattage is available at the GPU, battery and system levels where reported.
- The menu bar sampler runs separately for selected metrics. Recording alerts poll every two seconds and can miss very short events. A shared camera may have no identifiable owner. Some accessories do not publish a Bluetooth HID battery percentage.
- Cleanup totals include completed Panel operations and any starting amount entered by the user. Recent CLI sessions can be partial, ambiguous or missing. Pulse skips unverifiable runs and remembers a bounded set of run identifiers and timestamps to avoid duplicates. It does not store deletion paths. Older unseen operations can be missed.

## Operating boundaries

[Low Lag](https://mole.fit/blog/mac-wifi-stutter-awdl) can disrupt other peer-to-peer services and does not guarantee lower latency. Panel checks that Wi-Fi and AWDL are on and Link is neither pairing nor connected. Only an explicit request opens a macOS administrator prompt. A temporary process attempts to restore AWDL on stop, Link pairing or connection, timeout, sleep or exit. The recovery control stays available if the Mole stream is unavailable. If the watchdog itself is forcibly killed or hardware disappears, restoration is best effort. Check the **Restore** action when verification fails.

The sensor calls in `pulse-sensors-native.swift` use undocumented IOHID and IOReport entry points. They read available counters and do not write hardware settings. These interfaces can change with macOS. [App Review guideline 2.5.1](https://developer.apple.com/app-store/review/guidelines/#software-requirements) requires public APIs. Review this implementation before planning a Mac App Store release.

Run `pnpm nx run-many -t lint typecheck test -p panel`, then `pnpm nx run panel:build`. Verify the signed build by comparing the compact menus sequentially on the same display. Expand Pulse and Top Processes separately, check the footer at the maximum menu height, and close the menu to stop the watcher.
