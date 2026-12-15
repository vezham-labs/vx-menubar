# Vezham Panel

Panel (`app.vezham.panel`) controls displays and audio from the macOS menu bar. You can also link two Macs to share a keyboard and trackpad.

## Local build

Use macOS 26 or later with Xcode 26 or later (Swift 6.2+), Node and the pnpm version pinned in [package.json](../../package.json). Run all commands from the `vx-menubar` repository root. Paths in this guide are relative to that root.

```sh
pnpm vx
pnpm nx run panel:serve
```

Click the three vertical sliders in the menu bar. Panel has no Dock window. The build produces `dist/Panel.app` for the current architecture. This development build uses an ad hoc signature. For repeated testing, quit Panel before replacing it and use a consistent app location. macOS may request permissions again after a rebuild.

## Displays

Panel uses native, untinted Clear Liquid Glass for its tiles and footer. macOS handles appearance, accessibility settings and interaction feedback. A single native ultra-thin material sits behind the controls and narrows around the footer. Panel scales the material independently for a subtler blur, leaving the glass and its highlights at their native size. With Reduce Transparency or Increase Contrast enabled, Panel switches to Regular Liquid Glass and removes the extra background. The shadow stays at 6%. Clicks pass through the outer margin. Click **Link** for pairing and **Back to Panel** to return. Open **Panel Settings** at the bottom to refresh devices, open system settings or quit.

Hover over Sound or Display to reveal the slider handle and options chevron. Click the heading or round button for options. On monitors with several sliders, hover over the individual track. The handle stays visible during a drag, including when you move outside the track. Keyboard or accessibility focus also reveals it. Click or drag to adjust. You can also press Tab to focus a slider and use the arrow keys to adjust it. Hold Option and Shift with an arrow key for finer steps. Hover over the track to see the percentage. Click the audio icon on the left to mute or unmute when supported.

Each screen has its own **Display** control and independent brightness slider. Click the round display icon to see the monitor name, resolution and mode, or switch between hardware brightness and software dimming.

- **Apple** uses DisplayServices on compatible displays.
- **DDC/CI** combines hardware brightness and software dimming on supported external monitors. From 100% down to 50%, the slider lowers the backlight to its minimum. Below 50%, Panel holds the backlight there and dims the image with gamma. Moving the slider up restores the original colors before increasing hardware brightness. Media keys and Link use the same range.
- In the display menu, choose **Dimming threshold** to set the handoff for that monitor from 10% to 90% in 5% steps. Changing the percentage moves the slider to reflect the same output. **Hardware only** disables the extra range. **Remove dimming** returns to the threshold. **Use software only** leaves the backlight at its current setting. The built-in Apple display keeps its native brightness range.
- **Monitor controls** use DDC/CI on supported Apple silicon connections. Turn on DDC/CI in the monitor's on-screen menu. Contrast, speaker volume and mute appear when supported. Connections through some HDMI ports or docks do not pass DDC commands. Try a direct USB-C to DisplayPort cable.
- **Software (Gamma)** scales the original RGB curves on each supported display. This leaves the backlight unchanged and avoids a full-screen window. Panel checks the result and restores its adjustment at full brightness, on **Remove dimming**, when switching to hardware, before sleep and on normal quit. Other apps’ color adjustments take precedence.
- **Software (Overlay)** is the fallback for virtual or mirrored displays and for unavailable or conflicting gamma controls. The click-through shade can darken screenshots and shared screens. Choose **Remove dimming** to clear it. Hardware brightness stays preferred when available.
- Audio controls for the default Mac output appear when macOS reports writable volume or mute controls.

**Media Keys** toggles brightness and volume shortcuts and is off at launch. Disable competing key handlers before using Panel's media keys. Allow Panel in System Settings → Privacy & Security → Accessibility. Brightness and supported monitor volume keys follow the pointer. Hold Control with a brightness key to adjust supported contrast, or Option and Shift for smaller steps. Regular macOS output controls remain available when the monitor has no volume controls.

## Link two Macs

Link is experimental. It uses a direct connection between two Macs and sends input events and control levels. No screen capture, relay, Apple Account, SSH or cloud service is needed. Display controls on a single Mac work independently of Link.

1. Run the same build on both Macs. Grant Accessibility on both, plus Local Network and Input Monitoring if macOS requests them. Keep both Macs awake and unlocked. Disconnect any Universal Control link on the same edge to avoid competing input handlers.
2. On the receiving Mac, choose **Link → Receive here → Create pairing key**. Treat the key as private. Whoever connects with it can control the desktop. Invitations expire after two minutes.
3. On the controller, choose **Link → Control a Mac**. Enter the receiver's local host name or IP and the one-time key. Choose the full right edge or one half and click **Connect**. Both Macs must have a local route to TCP port 49284.
4. Adjust the receiver's main display from the Link pane, or push through the selected edge of the controller's main screen. Cross anywhere on the receiver's left edge or press Escape to return. The link icon in the menu bar indicates a session. Choose **End session** to close it.

Link forwards keyboard events, pointer movement, left and right clicks, dragging, scrolling and media keys. The receiver uses its own keyboard layout. The two halves are alternative activation areas for one peer. Concurrent peers, full multi-touch gestures, clipboard sharing, and automatic re-pairing are outside this build. Lock, sleep, protected input or a lost connection can end the session. Pair again to resume. Keys are session-only and are never saved to disk by Panel.

## Development

Nx runs each Swift package from its project directory. Open [Package.swift](./Package.swift) in Xcode to edit Panel. Use Nx to build the menu bar bundle with its icon and privacy descriptions.

- [Mac/Sources](./Mac/Sources) holds the macOS entry point, SwiftUI views and app logic. [Mac/Resources](./Mac/Resources) holds bundled resources. Panel only targets macOS.
- [DisplayKit](../../packages/panel/display-kit/Package.swift) owns display matching, DDC/CI, native brightness and Core Audio.
- [LinkKit](../../packages/panel/link-kit/Package.swift) owns routing, message framing and Network.framework transport with TLS and a random pre-shared key.
- Each package owns its tests. Keep local dependencies in [Package.swift](./Package.swift) and `implicitDependencies` in [project.json](./project.json) in sync so Nx can include dependent apps in affected runs.

Panel follows the Apple workspace’s `generate` → `build-mac` sequence. SwiftPM compiles the app directly, so this workflow needs no XcodeGen project. [Scripts/panel.sh](./Scripts/panel.sh) generates the icon and Info.plist under `dist/panel/Mac` using [vx.app.yaml](./vx.app.yaml) for identity and [vx.deploy.yaml](./vx.deploy.yaml) for macOS settings. Keep the deployment target aligned with the minimum in the Swift manifests. SwiftPM builds under `dist/<project>/swift`.

`panel:build` runs `panel:build-mac`. `panel:serve` also opens the bundle. The Panel test, lint and format targets include both libraries.

```sh
pnpm nx run panel:build-mac
pnpm nx run panel:format
pnpm nx run-many -t lint typecheck test build -p panel --parallel=1
```

Run native verification on macOS. The inherited Linux workspace jobs skip native tasks. Run `PANEL_PREVIEWS="$PWD/dist" pnpm nx run panel:test` to render the main and Link views in light and dark mode. The optional preview test uses ScreenCaptureKit to capture only its own windows over a colored test pattern. Check that the labels fit, handles stay hidden at rest, and the menu stays anchored when switching views. ScreenCaptureKit can render the desktop material as a solid color when limited to the test process. Check the running app for background softness between controls and the shadow around the footer. The PNGs can contain device names and stay under the ignored `dist` directory.

Before distributing a build, check DDC reads and writes on the actual monitor and cable, hot-plug, wake, mute, and restoration of software dimming. Test Link in both directions on two physical Macs, including dragging, modifier keys, Escape and a dropped connection. Review private API usage, permissions, signing and notarization before any public distribution.

## Credits

The Apple silicon DDC implementation draws on [MonitorControl](https://github.com/MonitorControl/MonitorControl) at `7cfe645`. Its [MIT notice](./Mac/Resources/MonitorControl-License.txt) ships inside Panel. See the repository [license](../../LICENSE).
