# Vezham Panel

Panel (`app.vezham.panel`) controls displays and audio from the macOS menu bar. Link pairs Macs over a local network for optional keyboard and pointer sharing, remote display and sound controls, and approved transfers.

## Direct-download beta

Use the [notarized candidate from `d4dbda18`](V1.md#direct-download-beta). Several test builds identify as 0.1.0 (2). Check the archive name and checksum when selecting a download. The [browser download and first-launch confirmation](V1.md#browser-download-and-first-launch) passed on the Air with `6afb2c94`. The [physical checks](V1.md#physical-checks-on-the-notarized-beta) and [fresh account test](V1.md#fresh-macos-account) used the previous ZIP from `52e00cef`.

The website links to the [public GitHub prerelease](https://github.com/vezham-labs/vx-menubar/releases/tag/panel/0.1.0-beta.1), its ZIP and its checksum. Update [the shared release metadata](../../apps-docs/panel-docs/src/config/beta.json) and [the Get started links](../../apps-docs/panel-docs/content/docs/index.mdx) together when changing the download.

To stage a local download page from the repository root, put the notarized ZIP and its sibling `.sha256` in `dist/panel/releases`. Use the standard `shasum -a 256` format with the ZIP's basename. Run on a Mac with Xcode and the workspace dependencies installed.

```sh
bash apps/panel/Scripts/prepare-beta.sh Panel-0.1.0-d4dbda18-arm64.zip
```

Open `dist/panel/beta/Panel-0.1.0-d4dbda18-arm64/index.html`. The script verifies the archive checksum, signing team, notarization, architecture and minimum OS. It builds the download page, installation guide and privacy policy from [Beta](Beta), reads icons and version data from the signed app, and checks local links. It also compiles the [Panel Docs](../../apps-docs/panel-docs/README.md) chapters into an offline user guide. The site and both guides use the same [MacBook Air screenshots](../../apps-docs/panel-docs/public/screenshots). Capture the composited menu and its backdrop together with isolated preferences so Liquid Glass keeps its reflections. Keep pairing keys, device names and other personal data out of replacement captures. It never uploads or replaces an existing site with different contents. Keep the whole generated folder together. The HTML templates contain tokens until this step runs.

### GitHub beta draft

Keep Panel tags under `panel/` so releases of other menu bar apps can use their own versions. For this beta, target the full commit for `d4dbda18` and use `panel/0.1.0-beta.1` with the title **Panel for Mac 0.1.0**. This follows [Ark’s draft review](https://github.com/vezham/vx-ark/blob/timeline/apps-docs/docs/content/docs/ark/mac-releases.mdx#publishing-to-github) for a ZIP-only beta. Attach the verified ZIP and a `SHA256SUMS.txt` copy of its checksum file. Keep the offline site, signing archives and validation logs local.

Set both **Draft** and **Pre-release**. Download the draft assets to an empty directory, run `shasum -a 256 -c SHA256SUMS.txt` there and compare the digest with the [verification record](V1.md#direct-download-beta). Check the target commit and both flags before handoff. Publishing the release and deploying the website are separate steps.

See the [interface review and beta limits](V1.md#direct-download-interface-review). Direct support and beta feedback to [developers@vezham.com](mailto:developers@vezham.com?subject=Panel%20support). Keep reports free of credentials and personal files.

### Check Accessibility on a clean Mac

Use **Actions → Panel beta first launch → Run workflow** on `timeline`. Supply the draft’s numeric release ID and the locally verified ZIP digest. The manual job uses a disposable Apple silicon runner and read-only repository access. The default image is `macos-26`. Choose `xcode-27` to check the newer macOS image. It checks the signed beta with a temporary Media Keys startup preference, requires evidence that macOS did not grant Accessibility and verifies that Panel stays open without an active input tap. It does not click a consent dialog, grant access, publish files or reset permissions on a development Mac.

### Isolated first launch

To exercise a first launch with isolated preferences and simulated display events, run only this suite from the repository root. It reads detected hardware and discards its test preferences. It does not change the login, unplug a display or put the Mac to sleep.

```sh
cd apps/panel
PANEL_TEST_LIFECYCLE=1 swift test --scratch-path ../../dist/panel/swift --filter BetaLifecycleTests
```

## Apple registration

| Field                      | Value                                                                             |
| -------------------------- | --------------------------------------------------------------------------------- |
| App Store name             | Vezham Panel                                                                      |
| Mac short name             | Panel                                                                             |
| Mac bundle category        | Utilities                                                                         |
| Developer team             | Vezham Technologies Private Limited (`P9W66784XL`)                                |
| Explicit bundle ID         | `app.vezham.panel`                                                                |
| App Store Connect Apple ID | [6851804112](https://appstoreconnect.apple.com/apps/6851804112/distribution/info) |
| SKU                        | `app.vezham.panel`                                                                |
| Platform                   | macOS only, minimum macOS 26                                                      |
| Primary language           | English (U.S.) (`en-US`)                                                          |

The Mac uses `core.shortName` from [vx.app.yaml](vx.app.yaml) for both `CFBundleName` and `CFBundleDisplayName`. The full name stays in `core.name` and App Store Connect.

The App Store Connect record was created with Full Access and a 1.0 draft in **Prepare for Submission**. `core.version` sets the version of the local build. [vx.deploy.yaml](vx.deploy.yaml) records the store identifiers and the macOS release settings. Development builds use Apple Development signing. [Direct distribution](HEADLESS.md#direct-distribution) uses Developer ID and notarization without submitting a Mac App Store build.

## Local build

Use macOS 26 or later with Xcode 26 or later (Swift 6.2+), Node and the pnpm version pinned in [package.json](../../package.json). Run all commands from the `vx-menubar` repository root. Paths in this guide are relative to that root.

```sh
pnpm vx
pnpm nx run panel:serve
```

Click the three vertical sliders in the menu bar, or choose **View → Show Panel** from Panel Settings. Panel has no Dock window. The build produces `dist/Panel.app` for the current architecture.

### Development signing

On the build Mac, use Xcode → Settings → Apple Accounts → Vezham → Manage Certificates to create an Apple Development certificate for the team in [vx.deploy.yaml](vx.deploy.yaml). Keep the private key on that Mac. If the Keychain contains several valid development identities, run `security find-identity -v -p codesigning` and set `PANEL_SIGNING_IDENTITY` to the 40-character SHA-1 of the intended identity in your shell.

```sh
pnpm nx run panel:check-signing
pnpm nx run panel:build
```

The check signs two temporary versions with different code hashes and verifies each against the other’s designated requirement. It leaves your installed app alone. A build checks the team, signature and previous app identity before replacing the bundle. Missing or ambiguous credentials stop the build.

Quit Panel before updating. Keep the same app path on each Mac and copy the entire signed bundle to the other Mac without re-signing it. When intentionally changing signing identity, first move the previous build out of `dist`. macOS may request one approval on each Mac for Accessibility, Local Network or the existing Link Keychain item. Keep the pairing and use **Link → Retry** if necessary.

## Displays

Panel uses native, untinted Clear Liquid Glass for its tiles and footer. macOS handles appearance, accessibility settings and interaction feedback. A single native ultra-thin material softens the desktop between controls and tapers around the footer. The menu adds no shadow or tint. With Reduce Transparency or Increase Contrast enabled, Panel switches to Regular Liquid Glass without an extra material. Click **Link** for pairing and **Back to Panel** to return. Open **Panel Settings** at the bottom for preferences, mirroring, device refresh, system settings and Quit.

Hover over Sound or Display to reveal the slider handle and options chevron. Click the heading or round button for options. On monitors with several sliders, hover over the individual track. The handle stays visible during a drag, including when you move outside the track. Keyboard or accessibility focus also reveals it. Click or drag to adjust. You can also press Tab to focus a slider and use the arrow keys to adjust it. Hold Option and Shift with an arrow key for finer steps. Hover over the track to see the percentage. Click the audio icon on the left to mute or unmute when supported.

Each screen has its own **Display** control and independent brightness slider. Click the round display icon to see the monitor name, resolution and mode, or switch between hardware brightness and software dimming.

- **Apple** uses DisplayServices on compatible displays.
- **DDC/CI** combines hardware brightness and software dimming on supported external monitors. From 100% down to 50%, the slider lowers the backlight to its minimum. Below 50%, Panel holds the backlight there and dims the image with gamma. Moving the slider up restores the original colors before increasing hardware brightness. Media keys and Link use the same range.
- In the display menu, choose **Dimming threshold** to set the handoff for that monitor from 10% to 90% in 5% steps. Changing the percentage moves the slider to reflect the same output. **Hardware only** disables the extra range. **Remove dimming** returns to the threshold. **Use software only** leaves the backlight at its current setting. The built-in Apple display keeps its native brightness range.
- **Monitor controls** use DDC/CI on supported Apple silicon and Intel connections. Turn on DDC/CI in the monitor's on-screen menu. Contrast, speaker volume and mute appear when supported. Panel automatically detects the MCDP29xx bridge used by the built-in HDMI port on some Macs, including the base M2 Mac mini. Other ports keep their usual DDC address. Connections through some HDMI ports or docks do not pass DDC commands. Try a direct USB-C to DisplayPort cable.
- **Software (Gamma)** scales the original RGB curves on each supported display. This leaves the backlight unchanged and avoids a full-screen window. Panel checks the result and restores its adjustment at full brightness, on **Remove dimming**, when switching to hardware, before sleep and on normal quit. Other apps’ color adjustments take precedence.
- **Software (Overlay)** is the fallback for virtual or mirrored displays and for unavailable or conflicting gamma controls. The click-through shade can darken screenshots and shared screens. Choose **Remove dimming** to clear it. Hardware brightness stays preferred when available.
- **Sound** controls the current Mac audio output when macOS exposes volume or mute. On a monitor with its own volume control, Panel remembers the audible level when you mute. For readable monitor controls, Panel verifies each volume and mute change. If the monitor cannot confirm a new level, Panel stops before sending the unmute command. If the monitor lacks a mute command, Panel can use zero volume where supported.

## Pulse

In Panel, select **This Mac** if a linked Mac is selected, then click **Pulse**. Its tile shows RAM use or a recent health score. In **Preferences → Pulse**, choose what left and right clicks open, up to four live readings in columns or a stack, Awake duration and alert preferences. Option-click always opens Panel controls. Assign global shortcuts for Pulse, Awake and Clean Screen under **Keyboard**.

Pulse samples this Mac directly, even without Mole CLI or Mole Desktop. The first two readings establish a baseline for CPU activity and disk rates. While Pulse is open, the dashboard refreshes every 1.2 seconds after warm-up. Pulse checks CPU activity every 300 ms and can update the CPU tile and health score together between dashboard refreshes. Click its heading to see CPU usage to two decimal places, score deductions, clock speeds, memory, swap, disk rates and power readings. The tile rounds CPU usage to a whole percent. Pulse calculates the score before that rounding. After closing Pulse, the main tile can show the last score for up to one minute. Hardware support varies. The native sensor reader uses undocumented, read-only macOS interfaces for some readings. See [Pulse verification and limits](PULSE.md) before distributing a build.

- **Panel artwork** uses the layered P from `Mac/Resources/AppIcon.icon`. AppKit renders the matching `MenuBarTemplate.svg` in the system foreground color.
- **Menu bar icon** offers Panel, Waveform, Hare, Bird, Runner and Fan. Pause, play or flip a character. Reduce Motion keeps it still. Add **System power** or **Fan speed (RPM)** as readings where supported.
- Select the diagonal arrows beside the score or **View → Open Pulse Dashboard** to open a resizable window. It keeps updating while you use another app. The menu and window share one sampler. Minimizing or closing the window pauses the sampler if the menu is closed.
- The heading shows a leading reason for deductions. **Free space** reports immediately free bytes. When macOS reports additional reclaimable storage, **Available** includes that estimate. Hover for the immediately free amount used in scoring. A red storage bar warns that free space is low. The card shows the busier disk rate and the window shows both reads and writes.
- Click the **Pulse** heading for the Mac model, core counts, clocks, memory, power and drive details. Neural Engine and DRAM power appear when the chip exposes those meters. Hover over the compact cards for a quick breakdown. Alerts and sustained activity checks leave the score unchanged.
- The **Battery** card shows health, cycles, adapter rating and the system charge limit when available. Expand it for the macOS service condition, temperature, adapter input, system demand, battery flow, voltage, current and a **Battery Settings** shortcut. Pulse shows the macOS Battery Health value when available and labels any estimate. The fill follows the displayed charge. Active charging is green. When not charging, 20% or less is red, then Low Power Mode is yellow and other levels are green. When macOS reports an active charging limit, Pulse estimates time to that limit while charging.
- Click **Network** to see app rates over the live interval, 15 seconds, one minute or five minutes. **Speed Test → Start Test** uses Apple’s networkQuality and can consume significant data for up to 20 seconds. Closing the view cancels the test.
- **Top Processes** expands into a searchable list. Click a column to sort, a row for details or the ellipsis for actions such as pin, copy, reveal or quit. Eligible tasks also offer Stop or Force Quit after confirmation. Save your work first. Switch between **Grouped** and **By PID** to inspect members. Select a server group to see its memory breakdown. Pulse counts verified login sessions with their server and keeps separate installations apart. Select **Top drain** to inspect the largest recent share of measured process energy. While Pulse is open, it flags tasks using at least one CPU core for five minutes or at least 35% of measured process energy for 30 seconds. Locked rows open read-only details. Expand **Open files** to see the paths macOS permits. While Pulse is open, it checks for new or closed login sessions about every 300 ms. The full dashboard normally refreshes every 1.2 seconds. Locked system rows use a native macOS reader that samples memory, CPU and the macOS power score about once a second while Pulse is open. **Power** shows an activity index. **Share** shows the percentage of measured process energy. Protected processes can have a Power score with no Share. A dash means a reading is pending or unavailable. A ≥ before a memory total means some members are still awaiting a reading.
- **Awake** keeps tasks or the display awake. Use a timer or estimate activity in supported AI clients. For closed-display mode, connect power, an external display, keyboard and mouse. macOS manages lid sleep. Awake pauses on low battery or overheating and resumes after recovery. Closed-display sessions also pause on power or display loss. Choose tasks only to let the external display sleep. If your Mac overheats with the lid closed, open it and let it cool before resuming.
- **Beta safety** · The system-wide sleep override and Low Lag are unavailable for new sessions. If Panel detects an unfinished session, use the recovery control in Pulse to restore normal sleep or peer-to-peer Wi-Fi. See [sleep recovery](PULSE.md#closed-lid-sleep-recovery).
- **Screen** covers the displays and pauses input relay for timed or manual cleaning. Press and hold **Hold to Exit** for 1.25 seconds, or press Escape to finish. Existing Accessibility access lets Panel filter brightness, volume, Fn, function keys and Dictation events that macOS delivers.
- Use **Preferences → Pulse → Check Now** to sample current conditions and check notification permission once. It doesn’t send a notification or turn on monitoring. Enable alerts individually for camera or microphone activity, low Bluetooth battery, low storage, sustained CPU use and Awake changes. The CPU alert fires once per episode after at least 30 seconds at 85% or higher. Camera and microphone starts detected together for the same app share one notification. Panel reads activity metadata without recording video or audio.
- Use the eject menu for one drive or **Eject All**. **Show Only Disk Images** stays on until you turn it off and limits bulk eject to disk images. **Ignored Disks** protects the entire disk containing the chosen volume. The sparkles button opens **Clean**. Click a maintenance counter for dated local history. Use the totals editor to change the estimated storage price per GB or enter zero to hide the estimate. Open **Clean → Recent Mole sessions** to update verified removal and optimization counts from up to 20 CLI sessions.

## Clean

Click **Clean** beside **Pulse** on **This Mac**. Its tile shows free space on the startup disk or the current cleanup status. Both controls remain available when the Settings button is hidden.

Clean first looks for `/opt/homebrew/bin/mole`, `/usr/local/bin/mole` and `~/.local/bin/mole`, then checks its own copy. When no copy is available, click **Install Mole CLI**. The button downloads the [Mole 1.77.0 source release](https://github.com/tw93/Mole/releases/tag/V1.77.0), verifies the pinned SHA-256 checksum, and installs the launcher, Clean and history scripts, libraries and license in `~/Library/Application Support/app.vezham.panel/Mole`. Installation is per user. It needs no Homebrew, shell changes, administrator privileges or Mole Desktop. Installation never starts a scan or deletion.

To remove Panel’s copy, quit Panel and remove only that Mole folder. Manage an external installation through its original installer. After removal, Clean offers setup again unless another copy is available. Panel never reinstalls automatically. **Check Again** detects an external install. A changed or missing executable invalidates the previous preview. Local totals and Pulse keep working.

1. Choose **Scan This Mac** to run `mole clean --dry-run`. Close the menu at any time and return to Clean to check progress. **Stop** cancels the running operation.
2. Review the estimate and Mole report. Panel shows up to 500 recent lines. When Mole writes a fresh preview list up to 4 MB, **Files** shows its first 2,000 entries. **Clear** discards the results in Panel. Mole manages its own preview file and logs.
3. To proceed, choose **Review Cleanup…**, type **CLEAN** and click **Delete Permanently**. An incomplete scan or a changed CLI requires another preview.

**Mole rescans when deleting.** The files and total can change. Cleanup can empty Trash and use existing administrator authorization to remove system caches. Stopping cannot restore files already deleted. Panel does not ask for an administrator password, schedule cleanup or forward it over Link. macOS may ask for privacy permissions.

## Preferences

Choose **Panel Settings → Preferences…**. Settings apply to this Mac. Each display has its own calibration, dimming threshold and visibility settings.

### General

- **Read current levels** is the default. **Restore saved levels** reapplies the brightness, dimming and contrast last set in Panel. Restoring monitor audio requires a separate opt-in. **Wait until Panel opens** defers display checks until you first open the menu.
- **Open Panel at login** uses macOS Login Items. If approval is required, follow **Review in Login Items…**. Keep the app at a stable location.
- Brightness and contrast keys follow the pointer by default. Volume and mute follow the active audio output. Panel leaves standard writable outputs such as headphones under macOS control and matches a monitor by its audio output name. An ambiguous name never selects a monitor.
- Other targets include the focused window, all displays, built-in only and external displays. Switch off **Smooth brightness changes** for immediate adjustments. macOS Reduce Motion also disables smoothing.

### Displays

Select a display to rename it, set its audio output name, hide individual controls, or exclude it from local keyboard adjustments or level indicators. The audio name should match the device in System Settings → Sound. Monitors with a unique serial retain settings across ports. When serials are missing or duplicated, keep each monitor connected to the same port.

Software dimming normally keeps 15% of the original image signal at zero. **Allow full black at zero** can make the display completely dark. Set up a working brightness shortcut before using this option. Raise the brightness to recover. Panel skips restoring full black at startup. **Always use an overlay for software dimming** can help with incompatible gamma controls, but the shade may appear in screenshots or shared screens.

**Calibrate DDC/CI Controls…** lets you disable individual commands, adjust limits and response curves, reverse direction, and set 1–5 read attempts with a 10–200 ms reply delay. Start with the standard codes. If your monitor documents alternate codes, you can assign up to four per control. Panel reads the first and writes each selected code. **Restore Defaults** resets the draft. **Apply** saves it and probes the display again.

Before enabling **Write only**, verify that the monitor accepts the command but cannot report its level. Provide the maximum and current raw value, or the current mute state. The displayed values are estimates. Panel skips startup restoration for those controls. A failed brightness read on its own selects software dimming.

### Keyboard

**Media Keys** starts off and remembers your choice. Choose **Accessibility settings** if prompted by Panel. In **Privacy & Security**, the pane may be called **Accessibility** or **Device Control and Data Access**. If Panel is missing, use **+** to add the copy you run. Enable Panel, retry Media Keys and disable competing handlers. Choose media keys, global shortcuts, both or neither separately for brightness and audio. Hold Control with a brightness key to adjust contrast. Option and Shift together reverse the selected step size.

Custom shortcuts and optional F14/F15 brightness keys work independently of the **Media Keys** switch. Use **Record** to assign a shortcut, Escape to cancel or Delete to clear it. Dedicated built-in and external brightness shortcuts override the general target.

### Network speed

Panel shows download on the top line and upload on the bottom line, followed by any selected readings and the selected menu bar icon. A connected Mac has no tooltip until you share input, input is paused or a transfer needs review. While you share input, hover to see which Mac controls the pointer. VoiceOver still announces the connection and both speed directions. The menu bar uses monochrome text by default.

The default Panel icon shows a pulsing amber dot while pairing and a green dot when a Mac is connected. A plain P means disconnected. Pause bars mean Link or its input handler is paused. Open Link to see which. During input sharing, the controlling Mac shows a solid mint right arrow. The receiving Mac shows a left arrow on mint-tinted Clear Liquid Glass. This temporary indicator takes priority over other menu icons. Your previous choice returns when input sharing ends.

If macOS times out the local input handler, Panel ends the active handoff, releases held input and tries once to resume the handler. Cross the edge again to take control. A second timeout within 30 seconds, an explicit stop or a failed restart leaves input paused. Open **Link → Retry input** when ready. The saved connection stays in place. If an input interruption also disabled Media Keys, turn them back on separately.

Secure Input pauses shared typing, modifiers and media keys. The pointer can still cross, click, drag, scroll and return. An amber lock marks this Mac. A blue lock marks the other Mac. When both Macs protect input, one lock shows amber on the left and blue on the right. Hover over Panel for one line per affected Mac, including the app name when available. Open **Link → Keyboard & Trackpad** for the pause details and sharing controls. The name is a clue. macOS may attribute a background request to the foreground app or provide no usable name. If macOS reports two different foreground apps during the same pause, Link stops displaying and sharing the name until Secure Input ends. Link displays **App unavailable** when it can’t identify an app reliably. Keyboard protection works independently of app identification.

**Share Secure Input app name** is off by default. Turn it on separately on each sending Mac for a specific saved peer. For example, to see the mini’s app on the Air, select the Air in Link on the mini and enable the switch there. Only the display name is shared during Secure Input on an agreed keyboard and pointer route. No process ID, app path, window title or typed text is included. Names stay in memory and clear on resume or disconnect. Turning the switch off withdraws the name immediately. Disabling both input directions or forgetting a Mac removes its sharing preference.

While you control another Mac, macOS keeps local secure typing on this Mac. If only the other Mac is protecting input, Panel suppresses typing during control so it cannot land in a local app. Leave the protected field to resume keyboard sharing. A locked screen still ends the session.

Under **Preferences → Menu → Network speed** or **Preferences → Pulse → Network speed**, choose separate **Download** and **Upload** colors. The Network graph in Pulse uses these colors even when menu bar speeds are hidden. Its numbers stay neutral. Both lines are solid. Where they run together, Pulse dashes only the overlapping part of upload so both colors remain visible.

Turn on **Use colors in the menu bar** to apply the same colors to the two rates. **Reset Colors** restores green for download and red for upload and leaves the menu bar switches unchanged.

The numbers show bytes per second on this Mac’s primary network interface, including local transfers. Panel samples macOS counters about once a second without sending test traffic. A dash means Panel is waiting for a measurement, for example after a connection change or wake. These rates measure current activity and can be zero on a fast connection.

### Menu

Show the menu bar icon always, only with external displays, only when sliders are available, or hide it. The icon stays visible during Link sessions. Set the settings button to text, an icon, or hidden. Right-click the menu bar icon or open Panel again from Finder to return to Preferences.

Filter the display list, hide system sound, or enable slider percentages, quarter marks, snapping and scrolling. For keyboard feedback, choose Panel, Off or **macOS (Experimental)**. Panel is the default. The experimental indicator uses the private OSDUIHelper service and can vary across macOS releases. **Show backlight and dimming on separate scales** gives the hardware and software ranges their own keyboard steps and indicators. The keys stop at the crossover before entering the other range. Holding a brightness or volume key repeats its adjustment. Holding Mute toggles it once.

## Mirroring

Use **Panel Settings → Mirror Displays** or Command with Brightness Down when brightness media keys are enabled. This mirrors eligible physical displays from the main screen for the current session. **Stop Mirroring** attempts to restore the previous positions and modes if Panel started mirroring and the same displays remain connected. Hardware controls stay separate. Pointer and focused-window targeting apply to the mirror group. Software overlays affect the whole group, with the strongest requested dimming applied once.

## Link your Macs

Use the same signed build of Panel on both Macs. Keep them awake, unlocked and on a network that lets them discover and reach each other. Link works across Apple Accounts and does not require Bluetooth, screen sharing or Universal Control.

1. On the Mac whose display and sound you want to adjust, choose **Panel → Link → Receive here → Create pairing key**. Share the key only with the Mac you trust.
2. On your other Mac, choose **Link → Link a Mac**. Select the receiver under **Nearby** or enter its address. Enter the 24-character key within two minutes and choose **Pair Mac**. Allow Local Network access on each Mac. Closing the receiver’s invitation cancels an unused key.
3. Choose **Back to Panel**. Select **This Mac** for local controls or the other Mac for its display and sound controls. The monitor’s volume and mute controls are separate from the Mac’s active audio output.

If no Mac appears or you previously declined access, check **System Settings → Privacy & Security → Local Network → Panel** on both Macs. Return to **Link** and choose **Search Again**. For a saved Mac, choose **Retry**. Entering an address manually still requires Local Network access.

### Try direct Wi-Fi

For two nearby Macs, enable **Panel → Link → Saved Macs → Try direct Wi-Fi** for the pair on both Macs. Start on the Mac that created the pairing key. Changing the setting reconnects just that pair. Finish transfers and return the pointer first.

Look for **Using direct Wi-Fi** to confirm the current connection. The switch records a preference. Link can still show **Using the local network** if direct discovery or connection fails. Turn the setting off on both Macs to return to the default. The pairing, input permissions and Wi-Fi settings stay the same.

Direct discovery can add a few seconds to reconnection and affect other Wi-Fi traffic. See the [Air and mini test results](LINK.md#direct-wi-fi) for measured delays.

### Share a keyboard and trackpad

Input sharing starts off. **Connected** means Panel’s network connection is up. You can enable input during pairing or change it later in **Link → Saved Macs**.

1. On the Mac with the keyboard and trackpad, select the other Mac and enable **Control the other Mac**.
2. On the Mac you want to control, select the first Mac and enable **Allow control of this Mac**. This gives that Mac permission to type and click here. Approve Accessibility for Panel on each Mac and Input Monitoring if macOS asks. If Panel reports an interruption, check permissions and choose **Retry input**.
3. On the controlling Mac, choose **Back to Panel → Switch Edge**. If several Macs are saved, choose a Mac in the device picker or open its submenu from **This Mac**. Disconnect any Universal Control session that uses the same edge. Link leaves Apple’s settings alone.
4. Move the pointer through the chosen outer edge. Panel shows **Controlling** on the sending Mac and **Receiving input** on the destination during handoff. Return through the opposite edge of the destination’s main display. Escape works in the remote app.

To share the other way, repeat with the roles reversed. Each Mac has its own outgoing edge. Display and sound permissions still follow the original pairing. To share the right edge between two Macs, choose **Upper right** for one and **Lower right** for the other. Each half maps to the other Mac’s full left edge for the return trip.

While controlling another Mac, the brightness keys adjust its main display. Hold Control with a brightness key to change contrast where supported. Volume and mute follow the receiving Mac’s active audio output. The receiver’s step settings apply to brightness, contrast and volume. Hold Option and Shift together on the sending keyboard to switch between regular and fine steps. The **Media Keys** switch in the main menu controls local handling on this Mac.

Link forwards trackpad gestures without translating them into keyboard shortcuts. Try scrolling in both directions, pinching, rotating and swiping in apps that support those gestures. Switching Spaces, Mission Control and App Exposé are experimental. For interactive App Exposé, enable the [App Exposé gesture](https://support.apple.com/guide/mac-help/mchlp1226/mac) on the receiving Mac. If the Dock ignores the swipe, Panel attempts to open App Exposé on release. Panel leaves the Mac’s gesture settings unchanged. macOS can reserve gestures locally, and gesture handling may differ across macOS versions.

Bring Preview to the front on the receiving Mac. If another app’s window covers part of the PDF, scrolling over that window goes to that app. Place the pointer over the PDF and swipe left with two fingers to go forward or right to go back. In **Continuous Scroll**, the document moves vertically with the swipe when Preview exposes a writable scroll bar. Reverse before lifting to cancel. In **Two Pages**, a fitted spread switches as you swipe when Preview exposes its page controls. Hold to stay on the new spread or move back near your starting point to undo the turn. Preview shows one whole spread at a time. When Preview exposes the selected page, the counter follows it by two pages per spread. For example, page 26 advances to 28 and page 27 advances to 29. The other number can appear briefly while Preview draws the spread. **Single Page** and layouts without those controls turn on release. When the whole page or spread fits, swipe up or down over it to turn pages as well. When there’s room to scroll vertically, up and down move through the document. If the PDF is wider than the window, horizontal swipes pan the document even at its edges. Use **View → Zoom to Fit** to turn pages again.

On the receiving Mac, **Panel Settings → Link → Smooth Two Pages turns in Preview** is an optional experiment. It starts off. It needs Screen Recording access for Panel on that Mac. With it on, a linked pointer resting over a fitted spread or starting a swipe can briefly capture the front Preview window. Panel holds the previous image over the window while Preview draws the new spread and counter. Images stay in memory on that Mac. Link never sends them or opens the PDF. The hold can make the turn feel slower. If a frame is unavailable in time, the original page action runs and the other number may briefly appear.

For smoother first swipes, also turn on **Keep a frame ready before swiping**. This is a separate opt-in on the receiving Mac. When Link can receive input from a connected sender and a fitted Two Pages window is in front, Panel can start capturing that window before you move the pointer. macOS may show its recording indicator while you read. Pausing Link, locking the Mac or leaving the fitted view clears the prepared frame. The first swipe can still arrive before capture starts. Secure Input pauses this background preparation. Pointer movement and scrolling can still work while a page or its counter briefly flashes.

### Pause and reconnect

Use **Pause** for one Mac or **Pause All** for every connection. While controlling another Mac, press **Control–Option–Command–Delete** to return immediately and pause all connections on the controller. **Resume All** restores the previously enabled Macs. **Forget Mac** removes the local key and input permissions.

A disconnect, sleep or lock ends a handoff. Enabled peers reconnect when both Macs are available again. **Retry** starts a new connection attempt. **Open Panel at login** starts Panel after sign-in. Keyboard and pointer handoff resumes after login. For earlier access, use the optional Screen Sharing setup below.

See [Mac-to-Mac release checks](LINK.md) for verification steps.

### Link → Headless Access

Pair the Macs first. Keep both copies of Panel active during setup. After setup, the controlling Mac can reach the other Mac while it is still waiting for login.

1. On the remote Apple silicon Mac running macOS 26 or later, enable **Remote Login** and **Screen Sharing** in **System Settings → General → Sharing** for the account you intend to use. Keep FileVault on. Use a local network available during startup.
2. On that Mac, open **Panel Settings → Link** and find the controlling Mac. Under **Headless Access → Set Up**, expand **Set up this Mac for remote access** and choose **Send Setup Details**.
3. On the controlling Mac, open **Link → Headless Access → Set Up** for the remote Mac. Compare the account, hostname and full fingerprint on both screens. Only confirm if they match. The offer expires after five minutes or on disconnect.
4. Enter the remote account password in Panel on the controlling Mac. Choose **Standard** for the physical desktop. Save with **Connect after restart** enabled to watch for FileVault, or leave it off and use **Unlock & Connect** manually. Saving verifies SSH identity and Screen Sharing availability. The password itself is first used at unlock.
5. After a restart, approve a verified FileVault prompt with Touch ID or the controlling Mac’s login password. Panel waits up to two minutes for the desktop service and checks the responding Mac again.
6. If Apple’s Screen Sharing asks you to authenticate, use the remote account. Choose **Remember password** to save the connection in Apple’s Keychain. A hostname, a scoped IPv6 address and a changed network interface may each require a separate first sign-in.
7. Sign in manually at the remote lock screen. Panel never types into this screen.

**Sharing type** is per Mac. **Standard** is the default. **High Performance** requests one virtual display where supported. **Ask Every Time** leaves the choice to Apple. macOS can ignore the undocumented Screen Sharing URL options.

If Link is offline and the Mac has reached its login screen, choose **Link → Headless Access → Open Screen Sharing**. Panel checks live IPv4 and IPv6 routes and verifies the saved Mac before opening Apple’s Screen Sharing app. This action leaves your saved password untouched. If only Screen Sharing responds, **Open Screen Sharing App…** opens the app without a destination. Confirm the Mac’s identity yourself before connecting. If FileVault is still locked, use **Unlock & Connect** first. Both paths need a working network.

**Retry** obtains a fresh challenge after an expired prompt. **Sign In Once** lets you explicitly enter the remote account password for one verified SSH sign-in when the automatic path is unavailable. It leaves the saved password alone. If the fingerprint changes, verify the Mac independently before removing and setting up its login again.

Pausing Link or locking the controlling Mac cancels monitoring. **Edit → Remove Login** deletes Panel’s local credential. Forgetting the Mac does the same. Update it when the remote password changes. Apple’s own Screen Sharing credentials are managed separately. A powered-off Mac still needs a way to power on. See [Headless Access security and release checks](HEADLESS.md).

### Send a file, image or text

1. Use the device picker on Panel’s main screen to choose the other Mac. Choose **Clipboard** or **Send File…**, or drag one item onto the share card. With input sharing ready, you can also drag an item to the switching edge and release over **Drop to review**.
2. Check the destination, name and size, then choose **Send**. Panel sends an offer including a digest of the content. The other Mac must accept before Panel sends the contents.
3. On the receiving Mac, open Panel when the tray icon appears. Choose **Accept** or **Decline**. After verification, drag a file to Finder or choose **Save…**. Drag text or an image into a compatible app or choose **Copy** and paste it yourself.

If a dropped item stalls at **Loading item…**, choose **Cancel** to free the transfer slot. Panel cancels the drop after two minutes and ignores any late reply from the source app. You can leave a file picker or save sheet open longer.

When Secure Input is on locally, Panel disables file selection, clipboard access, drops, sending, accepting and saving. Finish secure entry on this Mac to use those actions again. You can still cancel a pending offer or decline it. If Secure Input interrupts a transfer with bytes outstanding, send the item again after secure entry ends. A delayed drop can deliver only while its original item is still available and sharing is allowed.

Transfers work in either direction. Each pair can transfer one item at a time. Limits are 32 MiB for a regular file, 12 MiB and 16 megapixels for a still image, and 1 MiB for UTF-8 text. Use **Send File…** to preserve an image’s original file. Panel reads the clipboard only on request and rejects known private and transient clipboard types. It never opens received files automatically. Unused items expire after two minutes of inactivity. Disconnecting a Mac or locking the session clears pending transfers.

### Network and pairing

Invitations use TCP port 49284. Trusted connections use Bonjour (`_vx-panel._tcp`) and dynamically assigned ports so an IP change doesn’t require another pairing. If a Mac stays on **Waiting**, check Local Network access on both Macs and ensure the network allows Bonjour and direct peer connections. An IP address only substitutes for discovery during the initial invitation.

The one-time key authenticates the initial TLS connection. The Macs use Curve25519 and HKDF to derive a separate secret for each relationship. Panel stores that secret in the local login Keychain. Panel saves input permissions and edge choices locally for each pairing. A saved link grants continuing access while enabled, so pair only Macs you trust.

## Development

Nx runs each Swift package from its project directory. Open [Package.swift](./Package.swift) in Xcode to edit Panel. Use Nx to build the menu bar bundle with its icon and privacy descriptions.

- [Mac/Sources](./Mac/Sources) holds the macOS entry point, SwiftUI views and app logic. [Mac/Resources](./Mac/Resources) holds bundled resources. Panel only targets macOS.
- [DisplayKit](../../packages/panel/display-kit/Package.swift) owns display matching, DDC/CI, native brightness and Core Audio.
- [LinkKit](../../packages/panel/link-kit/Package.swift) owns discovery, pairing, trust storage, edge mapping, input messages, transfers and TLS connections.
- Each package owns its tests. Keep local dependencies in [Package.swift](./Package.swift) and `implicitDependencies` in [project.json](./project.json) in sync so Nx can include dependent apps in affected runs.

Panel follows the Apple workspace’s `generate` → `build-mac` sequence. SwiftPM compiles the app directly, so this workflow needs no XcodeGen project. [Scripts/panel.sh](./Scripts/panel.sh) generates the icon and Info.plist under `dist/panel/Mac` using [vx.app.yaml](./vx.app.yaml) for identity and [vx.deploy.yaml](./vx.deploy.yaml) for macOS settings. Keep the deployment target aligned with the minimum in the Swift manifests. SwiftPM builds under `dist/<project>/swift`.

`panel:build` runs `panel:build-mac`. `panel:serve` also opens the bundle. The Panel test, lint and format targets include both libraries.

```sh
pnpm nx run panel:build-mac
pnpm nx run panel:format
pnpm nx run-many -t lint typecheck test build -p panel --parallel=1
```

Panel runs its Swift tests serially. AppKit layout tests can occupy the main thread long enough to delay pinch delivery and Pulse callbacks past their test deadlines. LinkKit and DisplayKit keep their default test scheduling. Build concurrency stays at four jobs.

Run native verification on macOS. The inherited Linux workspace jobs skip native tasks. Run `PANEL_PREVIEWS="$PWD/dist" pnpm nx run panel:test` to render the main and Link views in light and dark mode. The optional preview test uses ScreenCaptureKit to capture only its own windows over a colored test pattern. Check that the labels fit, handles stay hidden at rest, and the menu stays anchored when switching views. ScreenCaptureKit can render the desktop material as a solid color when limited to the test process. Check the running app for subtle background softness between controls and around the footer. The PNGs can contain device names and stay under the ignored `dist` directory.

To check for flicker on an external display, open **This Mac** on the Mac driving the monitor. Record brightness and contrast, then drag each slider back and forth above the dimming threshold. Watch the display name and the blue display icon through release and the next hardware update. Both should stay enabled. Ignore the hover chevron and slider thumb. Restore the starting levels and verify them from the paired Mac when available. The remote slider alone does not exercise the local display icon.

On 26 December 2026 the installed app on the Air identified the Dell SE2726D at 2560 × 1440 with DDC/CI and software dimming. The Dell card exposed brightness, contrast, volume and mute. A one-point slider test reported 78% → 77% → 78%, with all eight intermediate reads at 77%. Contrast remained at 52% and the monitor volume at 0%. These are app-level readings. The test did not measure panel luminance, cross the dimming threshold or independently query the monitor firmware.

On 27 December 2026 a fresh DisplayKit probe queried the same Dell independently of the running app’s values. The monitor reported 56/100 hardware brightness. With the default 50% software range, that maps to the 78% slider position shown by Panel. Contrast matched at 52%. The monitor reported volume 100/100 and mute code 1. Panel showed mute enabled and effective volume 0%. The stored volume and audible output are separate. This comparison used only reads and left the monitor muted.

Later that day, Panel started at the 50% crossover on the same Dell. At 49%, the monitor reported brightness 0/100 and the red, green and blue gamma tables each peaked at 0.983. Back at 50%, hardware stayed at zero and all three peaks returned to 1.0. At 51%, the hardware reported 2/100 with all peaks at 1.0. Two earlier reads at 51% were inconclusive. The test restored 50% and confirmed the initial gamma, hardware brightness, contrast, volume and mute readings. These are discrete slider and device samples. They do not establish continuous visual smoothness.

On 28 December 2026 two fresh DisplayKit connections independently read brightness 100/100, contrast 78/100, volume 100/100 and mute 1/2 from the Dell SE2726D. Neither connection used assumed levels or changed the monitor. The built-in display also returned an Apple brightness reading.

Compared with MonitorControl at `7cfe645`, Panel supports per-display sliders and an all-displays target for keys. It omits the shared brightness slider and automatic mirroring of ambient-light changes from an Apple display. Those are separate from the hardware and software dimming range on one monitor.

Before distributing a build, check DDC reads and writes on the actual monitor and cable, hot-plug, wake, mute, and restoration of software dimming. Run the [Link release checks](LINK.md) on two physical Macs. Review private API usage, permissions, signing and notarization before any public distribution.

## Credits

The DDC implementations and optional macOS indicator draw on [MonitorControl](https://github.com/MonitorControl/MonitorControl) at `7cfe645`. Its [MIT notice](./Mac/Resources/MonitorControl-License.txt) ships inside Panel. The HDMI bridge detection follows the hardware routing documented in [m1ddc #60](https://github.com/waydabber/m1ddc/pull/60). See the repository [license](../../LICENSE).
