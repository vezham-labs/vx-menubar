# Vezham Panel

Panel (`app.vezham.panel`) controls displays and audio from the macOS menu bar. Link checks Apple’s Universal Control and pairs Macs for display, audio and file sharing.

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

Panel uses native, untinted Clear Liquid Glass for its tiles and footer. macOS handles appearance, accessibility settings and interaction feedback. A single native ultra-thin material sits behind the controls and narrows around the footer. Panel scales the material independently for a subtler blur, leaving the glass and its highlights at their native size. With Reduce Transparency or Increase Contrast enabled, Panel switches to Regular Liquid Glass and removes the extra background. The shadow stays at 6%. Clicks pass through the outer margin. Click **Link** for pairing and **Back to Panel** to return. Open **Panel Settings** at the bottom for preferences, mirroring, device refresh, system settings and Quit.

Hover over Sound or Display to reveal the slider handle and options chevron. Click the heading or round button for options. On monitors with several sliders, hover over the individual track. The handle stays visible during a drag, including when you move outside the track. Keyboard or accessibility focus also reveals it. Click or drag to adjust. You can also press Tab to focus a slider and use the arrow keys to adjust it. Hold Option and Shift with an arrow key for finer steps. Hover over the track to see the percentage. Click the audio icon on the left to mute or unmute when supported.

Each screen has its own **Display** control and independent brightness slider. Click the round display icon to see the monitor name, resolution and mode, or switch between hardware brightness and software dimming.

- **Apple** uses DisplayServices on compatible displays.
- **DDC/CI** combines hardware brightness and software dimming on supported external monitors. From 100% down to 50%, the slider lowers the backlight to its minimum. Below 50%, Panel holds the backlight there and dims the image with gamma. Moving the slider up restores the original colors before increasing hardware brightness. Media keys and Link use the same range.
- In the display menu, choose **Dimming threshold** to set the handoff for that monitor from 10% to 90% in 5% steps. Changing the percentage moves the slider to reflect the same output. **Hardware only** disables the extra range. **Remove dimming** returns to the threshold. **Use software only** leaves the backlight at its current setting. The built-in Apple display keeps its native brightness range.
- **Monitor controls** use DDC/CI on supported Apple silicon and Intel connections. Turn on DDC/CI in the monitor's on-screen menu. Contrast, speaker volume and mute appear when supported. Panel automatically detects the MCDP29xx bridge used by the built-in HDMI port on some Macs, including the base M2 Mac mini. Other ports keep their usual DDC address. Connections through some HDMI ports or docks do not pass DDC commands. Try a direct USB-C to DisplayPort cable.
- **Software (Gamma)** scales the original RGB curves on each supported display. This leaves the backlight unchanged and avoids a full-screen window. Panel checks the result and restores its adjustment at full brightness, on **Remove dimming**, when switching to hardware, before sleep and on normal quit. Other apps’ color adjustments take precedence.
- **Software (Overlay)** is the fallback for virtual or mirrored displays and for unavailable or conflicting gamma controls. The click-through shade can darken screenshots and shared screens. Choose **Remove dimming** to clear it. Hardware brightness stays preferred when available.
- **Sound** controls the current Mac audio output when macOS exposes volume or mute. On a monitor with its own volume control, Panel remembers the audible level when you mute. If the monitor lacks a mute command, Panel can use zero volume where supported.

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

**Media Keys** starts off and remembers your choice. Allow Panel in System Settings → Privacy & Security → Accessibility and disable competing handlers. Choose media keys, global shortcuts, both or neither separately for brightness and audio. Hold Control with a brightness key to adjust contrast. Option and Shift together reverse the selected step size.

Custom shortcuts and optional F14/F15 brightness keys work independently of the **Media Keys** switch. Use **Record** to assign a shortcut, Escape to cancel or Delete to clear it. Dedicated built-in and external brightness shortcuts override the general target.

### Menu

Show the menu bar icon always, only with external displays, only when sliders are available, or hide it. The icon stays visible during Link sessions. Set the settings button to text, an icon, or hidden. Right-click the menu bar icon or open Panel again from Finder to return to Preferences.

Filter the display list, hide system sound, or enable slider percentages, quarter marks, snapping and scrolling. For keyboard feedback, choose Panel, Off or **macOS (Experimental)**. Panel is the default. The experimental indicator uses the private OSDUIHelper service and can vary across macOS releases. **Show backlight and dimming on separate scales** changes how the combined range appears in keyboard feedback.

## Mirroring

Use **Panel Settings → Mirror Displays** or Command with Brightness Down when brightness media keys are enabled. This mirrors eligible physical displays from the main screen for the current session. **Stop Mirroring** attempts to restore the previous positions and modes if Panel started mirroring and the same displays remain connected. Hardware controls stay separate. Pointer and focused-window targeting apply to the mirror group. Software overlays affect the whole group, with the strongest requested dimming applied once.

## Link your Macs

Panel pairs two Macs on the local network for display controls, audio adjustments and approved transfers. Apple’s [Universal Control](https://support.apple.com/en-us/102459) handles the keyboard, pointer, trackpad gestures and dragging between screens. Update both copies of Panel together.

1. On the Mac with the displays you want to adjust, choose **Panel → Link → Receive here → Create pairing key**. Share the key only with the Mac you trust.
2. On your other Mac, choose **Link → Link a Mac**. Select the receiver under **Nearby** or enter its address. Enter the 24-character key within two minutes and choose **Pair Mac**. Allow Local Network access on each Mac. Closing the receiver’s invitation cancels an unused key.
3. Choose **Back to Panel**. The main menu now includes a device picker. Select **This Mac** for local controls or the remote Mac for the display and sound controls it reports. A monitor’s own volume and mute controls are separate from the Mac’s active audio output. Use **Arrange Displays…** on this main screen to set the pointer layout in macOS.

### Check Universal Control

On the Mac that started the pairing, **Link → Universal Control** shows the result of the last check. **Connected** beside a saved Mac means the Panel connection is working. **Linked** under Universal Control means Displays reported a linked keyboard and mouse during the check.

Panel checks once when a trusted Mac connects. With Accessibility permission, it can briefly open System Settings → Displays, look for the saved Mac and request a missing keyboard and mouse link. It skips duplicate names and leaves mirroring and existing connections alone. Repeated automatic checks are limited to one per Mac every 30 seconds. Choose **Check & Fix** to retry sooner or after Universal Control drops while Panel is still connected.

The check recognizes English labels in Displays. If macOS hides a control, reports an uncertain result or uses another language, verify the link in Displays. Both Macs must meet Apple’s Universal Control requirements, including the same Apple Account, Wi-Fi, Bluetooth and Handoff. Panel’s device controls and approved transfers remain available independently.

**Add Mac** pairs another device. **Pause**, **Pause All** and **Forget Mac** affect Panel’s own connections. Disconnect Universal Control separately in macOS. A lock or sleep suspends Link and cancels pending checks and transfers. **Open Panel at login** lets enabled Macs reconnect after sign-in. Panel cannot operate at FileVault unlock or the login screen.

See [Mac-to-Mac release checks](LINK.md) for verification steps.

### Send a file, image or text

1. Use the device picker on Panel’s main screen to choose the other Mac. Choose **Clipboard** or **Send File…**, or drag one item onto the share card.
2. Check the destination, name and size, then choose **Send**. Panel sends an offer including a digest of the content. The other Mac must accept before Panel sends the contents.
3. On the receiving Mac, open Panel when the tray icon appears. Choose **Accept** or **Decline**. After verification, drag a file to Finder or choose **Save…**. Drag text or an image into a compatible app or choose **Copy** and paste it yourself.

Transfers work in either direction. Each pair can transfer one item at a time. Limits are 32 MiB for a regular file, 12 MiB and 16 megapixels for a still image, and 1 MiB for UTF-8 text. Use **Send File…** to preserve an image’s original file. Panel reads the clipboard only on request and rejects known private and transient clipboard types. It never opens received files automatically. Unused items expire after two minutes of inactivity. Disconnecting a Mac or locking the session clears pending transfers.

### Network and pairing

Invitations use TCP port 49284. Trusted connections use Bonjour (`_vx-panel._tcp`) and dynamically assigned ports so an IP change doesn’t require another pairing. If a Mac stays on **Waiting**, check Local Network access on both Macs and ensure the network allows Bonjour and direct peer connections. An IP address only substitutes for discovery during the initial invitation.

The one-time key authenticates the initial TLS connection. The Macs use Curve25519 and HKDF to derive a separate secret for each relationship. Panel stores that secret in the local login Keychain. Mac names and pairing preferences are stored in preferences. A saved link grants continuing access while enabled, so pair only Macs you trust.

## Development

Nx runs each Swift package from its project directory. Open [Package.swift](./Package.swift) in Xcode to edit Panel. Use Nx to build the menu bar bundle with its icon and privacy descriptions.

- [Mac/Sources](./Mac/Sources) holds the macOS entry point, SwiftUI views and app logic. [Mac/Resources](./Mac/Resources) holds bundled resources. Panel only targets macOS.
- [DisplayKit](../../packages/panel/display-kit/Package.swift) owns display matching, DDC/CI, native brightness and Core Audio.
- [LinkKit](../../packages/panel/link-kit/Package.swift) owns discovery, pairing, trust storage, transfers and TLS connections.
- Each package owns its tests. Keep local dependencies in [Package.swift](./Package.swift) and `implicitDependencies` in [project.json](./project.json) in sync so Nx can include dependent apps in affected runs.

Panel follows the Apple workspace’s `generate` → `build-mac` sequence. SwiftPM compiles the app directly, so this workflow needs no XcodeGen project. [Scripts/panel.sh](./Scripts/panel.sh) generates the icon and Info.plist under `dist/panel/Mac` using [vx.app.yaml](./vx.app.yaml) for identity and [vx.deploy.yaml](./vx.deploy.yaml) for macOS settings. Keep the deployment target aligned with the minimum in the Swift manifests. SwiftPM builds under `dist/<project>/swift`.

`panel:build` runs `panel:build-mac`. `panel:serve` also opens the bundle. The Panel test, lint and format targets include both libraries.

```sh
pnpm nx run panel:build-mac
pnpm nx run panel:format
pnpm nx run-many -t lint typecheck test build -p panel --parallel=1
```

Run native verification on macOS. The inherited Linux workspace jobs skip native tasks. Run `PANEL_PREVIEWS="$PWD/dist" pnpm nx run panel:test` to render the main and Link views in light and dark mode. The optional preview test uses ScreenCaptureKit to capture only its own windows over a colored test pattern. Check that the labels fit, handles stay hidden at rest, and the menu stays anchored when switching views. ScreenCaptureKit can render the desktop material as a solid color when limited to the test process. Check the running app for background softness between controls and the shadow around the footer. The PNGs can contain device names and stay under the ignored `dist` directory.

Before distributing a build, check DDC reads and writes on the actual monitor and cable, hot-plug, wake, mute, and restoration of software dimming. Run the [Link release checks](LINK.md) on two physical Macs. Review private API usage, permissions, signing and notarization before any public distribution.

## Credits

The DDC implementations and optional macOS indicator draw on [MonitorControl](https://github.com/MonitorControl/MonitorControl) at `7cfe645`. Its [MIT notice](./Mac/Resources/MonitorControl-License.txt) ships inside Panel. The HDMI bridge detection follows the hardware routing documented in [m1ddc #60](https://github.com/waydabber/m1ddc/pull/60). See the repository [license](../../LICENSE).
