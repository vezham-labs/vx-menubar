# Panel Link for Mac

Follow [Link your Macs](README.md#link-your-macs) on two signed copies of the same build. Record the OS version and build on each Mac. Test both directions, especially across macOS versions. Keep Universal Control off the same edge. Panel should not open Displays or change Apple’s settings when it connects.

| Check            | Expected behavior                                                                                                                                                                                             |
| ---------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Pairing          | Leave input off on both Macs. Panel connects and supports display, sound and approved transfers. Pushing through an edge keeps the pointer local.                                                             |
| Permissions      | Enable **Control the other Mac** on one side. Input starts only after the other side allows it and the required macOS permissions are present. Turning off either permission during handoff returns control.  |
| Handoff          | Check **Controlling** and **Receiving input**, one visible moving pointer, typing, clicks, a drag, held modifiers and Escape in the remote app. Return through the opposite edge. Repeat with roles reversed. |
| Edge selection   | From **Switch Edge** on the main screen, check each side. Two Macs on **Upper right** and **Lower right** divide the edge evenly. The entire left edge of each destination returns to the controller.         |
| Media keys       | With local Media Keys off, adjust the remote main display and active audio using the physical keys. Check that local levels stay unchanged. Restore the starting levels.                                      |
| Device controls  | Select the receiving Mac on the main screen. Check brightness, contrast, monitor volume and active output where supported. Restore starting values.                                                           |
| Transfers        | Use **Send File…**, **Clipboard** and **Drop to review**. Verify review, accept, save, decline and a name collision. Compare the saved file with the original.                                                |
| Recovery         | Disconnect during a drag with a modifier held. Verify release on both ends and automatic reconnection. Repeat with sleep, lock, relaunch and address changes. Paused peers stay paused.                       |
| Emergency return | From a remote session press **Control–Option–Command–Delete**. Verify the local pointer returns and all links pause until resumed.                                                                            |

## Linked media keys on 28 December 2026

Link uses the sending keyboard’s held modifiers and the receiving Mac’s step sizes. Hold Control with a brightness key to adjust contrast where supported. Hold Option and Shift together to switch between regular and fine steps. Verify that releasing the keys, returning control or enabling Secure Input clears the modifiers.

An encrypted loopback test used the compiled Panel receiver with a simulated display and no system event delivery. All 16 handoffs, 80 actions and 256 step calculations matched expectations for left and right modifiers. The [wireless replay](#wireless-gesture-and-media-replay-on-28-december-2026) checked the combinations over Wi-Fi. Physical media keys and the Dell still need a live check on this revision.

## Trackpad prototype

Link uses [Quartz event serialization](https://developer.apple.com/documentation/coregraphics/cgeventcreatedata) for recognized gestures. The sender and receiver each check the gesture type. The receiver removes the sender’s target, applies local coordinates and timing, and ends active gestures when a session ends. Scrolling has a separate path for pixel deltas, phases and momentum. There is no gesture-to-keystroke mapping.

Gesture classification uses undocumented fields. Compare [Orbit’s forwarding design](https://github.com/mmmago/orbit/blob/fc5ce1d9251de5cfd13679d48bcf7197a785d0e5/src/lib/platform/OSXTrackpadGesture.mm) and [the macOS 27 Dock changes in Mac Mouse Fix](https://github.com/noah-nuebling/mac-mouse-fix/commit/f92d2d53a) when investigating version-specific issues.

### Prototype verification

The macOS 27.2 sender and macOS 26.7.4 receiver exchanged 27 messages over a temporary encrypted LinkKit channel. The receiver counted seven magnify events, seven rotate events, four navigation swipes and seven scroll events between entry and exit. A test sink checked the events in memory and received no keyboard input. This establishes transport and decoding only.

### Initial live receiver checks

A MacBook Air running macOS 27.2 sent generated events to a Mac mini running macOS 26.7.4. A temporary signed Air build fed each event directly to the input handler on a test relay. The saved Link connection carried them to the normal mini build. These checks exercise delivery to Preview and the Dock. They skip the physical trackpad, keyboard, event tap and edge handoff.

- Preview scrolled and panned in both directions, responded to pinch and smart zoom, and rotated a disposable PDF 90° and back. Momentum sequences moved the view both ways. A pinch followed by its inverse left a small zoom difference.
- Discrete vertical swipes moved a four-page PDF from page 2 to 3 and back. **Horizontal page navigation failed.** Both directions went back a page. Check page numbers separately from horizontal panning.
- Two round trips between the desktop and a full-screen app worked. A cancelled swipe kept the original Space. Mission Control opened and closed with nonzero initial motion. The first vertical sequence starting at zero had no visible effect. App Exposé did not open with either one or two Preview windows.
- F1 and F2 changed the reported Dell brightness from 70.25% to 64% and back. F11 and F12 moved speaker volume from 37.5% to 31.25% and back. F10 toggled mute on and off. These are software readings.

#### Timing on the test pair

The same generated PDF ran through PDFKit locally on each Mac. Each result is the median of five run medians, with 100 operations per run. Offscreen layout and bitmap drawing exclude input capture, transport and display presentation.

| Local work          | Air (ms) | Mini (ms) |
| ------------------- | -------: | --------: |
| Vertical scroll     |    0.053 |     0.018 |
| Horizontal pan      |    0.026 |     0.008 |
| Scale change        |    0.149 |     0.062 |
| Quarter turn        |    0.299 |     0.039 |
| Draw 1000 × 1400 px |    2.644 |     0.553 |

A separate encrypted LinkKit channel timed event delivery, decoding on the mini and acknowledgment back to the Air. Each run alternated scroll and pinch, discarded 20 warmups and measured 100 samples per gesture. The receiver decoded into memory. Round trips exclude onscreen rendering and cannot establish finger-to-screen latency.

| Screen Sharing | Scroll median / p95 (ms) | Pinch median / p95 (ms) |
| -------------- | -----------------------: | ----------------------: |
| Connected      |             8.48 / 46.31 |            8.99 / 42.62 |
| Closed         |             8.90 / 33.93 |            9.29 / 36.46 |

With the viewer closed, the slowest round trips were 95 ms for scroll and 128 ms for pinch. A single run per condition cannot establish the cause of these delays.

### Follow-up on the same Macs

These checks used the same generated input method. They cover Air → mini and exclude the physical trackpad and edge detection.

- In Preview, a left swipe advanced from page 1 to 2. A right swipe returned to page 1. Panel adjusts only Preview’s discrete page swipes. Horizontal scrolling, desktop gestures and other apps keep their axes.
- With two Preview windows open, a completed down swipe opened App Exposé and an up swipe dismissed it. A cancelled down swipe left the desktop unchanged. A subsequent up and down pair opened and closed Mission Control. The checks used the visible overview and the mini’s Dock layers. App Exposé acts on release through an optional [private Dock notification](https://github.com/Hammerspoon/hammerspoon/blob/master/extensions/spaces/spaces.lua#L235-L247). It does not follow the fingers interactively. A change to the Dock or its window layers can affect this behavior.
- At 100% magnification, a native scroll view on each Mac returned to its original scale in 52 of 52 reciprocal zoom sequences, up from 12 of 52. This checks rounding around 100% in isolation. Other starting scales and apps can apply their own limits and resistance.
- Before pacing, repeated fast zoom changes merged in the receiving app and some end events were missing. Link combines relative magnification factors within each delivery interval and sends a distinct end phase. With 16 ms pacing, the mini’s PDFKit test window returned to 1.000000 after all 13 reciprocal pairs at the displayed precision. Checks included small and large changes and fast and slow delivery. The test window recorded its own magnify events and PDF scale. It did not inspect the user’s PDF.
- Preview still showed drift with 16 ms spacing, so it uses 33 ms between updates. A reversal from a stripe spacing of about 60 pixels returned to the same spacing. A subsequent sequence of five mixed speeds and a page turn left the spacing near 56 pixels, about 7% smaller. Five high-zoom reversals together preserved 113 pixels, and the final two reversals at the lower scale preserved 56 pixels. These measurements used the same generated PDF and viewer size. Preview can still change scale. Panel does not read or override a document’s zoom setting.

#### Link timing after the changes

With Screen Sharing closed, eight runs alternated the baseline and revised LinkKit channels in the order A B B A B A A B. Each version had 800 measured encrypted round trips, equally split between pinch and scroll. Each run excluded 20 warmups. All messages were acknowledged. The test bypassed display rendering and the pinch delivery timer.

| Round trip |  Median |      p95 |       p99 |   Maximum | Over 16.7 ms | Over 50 ms |
| ---------- | ------: | -------: | --------: | --------: | -----------: | ---------: |
| Baseline   | 8.91 ms | 47.47 ms | 108.59 ms | 340.07 ms |          211 |         35 |
| Revised    | 8.83 ms | 48.88 ms | 120.09 ms | 235.82 ms |          198 |         37 |

The revised channel queues the next read before processing the current batch and avoids copying whole frames. The observed maximum fell, but p95 and p99 rose. These runs do not establish a consistent reduction in network delays. Trials with a different network service class and a process activity assertion did not improve the results, so Panel uses default scheduling.

In a separate local test on the Air, encoding and decoding 64 mixed scroll and gesture messages per batch took 2.58–2.76 ms at p95 before and 1.99–2.47 ms after, across two runs per version with 1,000 measured batches each. This stress test isolates frame handling and does not measure network latency.

#### Two-finger PDF navigation

Make Preview the frontmost app and point at the PDF. Panel checks the document under the pointer in the focused window, including when the thumbnail sidebar has keyboard focus. If the spread is wider than the viewport or the document cannot be verified, Link sends the original pan, lift and momentum events. Panel uses the sender’s [Quartz timestamps](https://developer.apple.com/documentation/coregraphics/cgeventtimestamp) to distinguish a companion swipe from a separate navigation. While the same Preview contact owns the point, a discrete swipe within 200 ms of first lift is suppressed. A swipe at or beyond 200 ms can navigate independently. The receiver still uses its own monotonic clock for the page action deadline. Missing or unordered source times leave the local check in effect.

A generated replay of 168 cases found 72 extra navigations when suppression ended at 150 ms. Sharing the 200 ms cutoff fixed all 168 cases and 24 timed loopback cases. During wireless replay from VEZHAM-1021 to the Air, five of 24 pairs scheduled 170 ms apart reached the receiver more than 200 ms apart and caused a second navigation. This exposed the need to compare source times.

We repeated the wireless check with generated sender timestamps and both versions of the timing problem. Each route covered horizontal and vertical swipes in both directions on a fitted page, a fitted spread and a zoomed pan. The test used temporary LinkKit connections and an in-memory receiver. All 120 cases matched the intended action, including all 240 pan and momentum packets. The installed event tap, physical finger motion and Preview rendering were outside this test.

| Source interval | Send spacing | Router Wi-Fi | Direct Wi-Fi | Result                                                     |
| --------------- | ------------ | -----------: | -----------: | ---------------------------------------------------------- |
| 0 ms            | Together     |        12/12 |        12/12 | Companion suppressed                                       |
| 170 ms          | 170 ms       |        12/12 |        12/12 | Companion suppressed even on the five arrivals past 200 ms |
| 230 ms          | 230 ms       |        12/12 |        12/12 | Independent swipe preserved                                |
| 170 ms          | 305 ms       |        12/12 |        12/12 | Delayed companion suppressed                               |
| 230 ms          | Together     |        12/12 |        12/12 | Independent swipe preserved                                |

For short flicks, Link measures the time between the sender’s first contact and lift. A 60–79 point movement qualifies within 140 ms, including the final distance reported at lift. A slow drag cannot become a flick when the network delivers both ends together. Missing timestamps use the local interval. Reversed timestamps cannot qualify a short flick. The receiver still has 200 ms from the first received lift to start a turn.

In **Continuous Scroll**, Panel uses Preview’s writable vertical Accessibility scroll bar to move the document during a horizontal swipe. It uses the visible page and its neighbors to measure one page of travel. A 360-point swipe covers that distance. At lift, intentional swipes of at least 80 points, or flicks of at least 60 points in 140 ms, settle on the adjacent page. Reversing direction can bring the document back to the starting position. Additional updates during an Accessibility write are combined into the latest position. An unsuccessful first write releases the original pan events.

In **Two Pages**, when both axes fit, Panel checks the visible page indices and the layout of the spread. After 80 points of deliberate motion it asks Preview to show the adjacent spread using the page’s Accessibility action (`AXScrollToVisible`). Moving back within 36 points of the start restores the original spread. A short, fast flick can still turn on release. Preview renders each spread as a unit. Panel does not open the PDF, draw over it or send its contents over Link.

The 36-point return threshold takes effect as soon as Panel requests a turn. If you move 100 points, retreat 50 and lift while Preview is drawing, the new spread stays selected. If you retreat to fewer than 36 points or cancel during the request, Panel can undo a successful turn once. That undo requires the same contact and window, a matching spread and a response within 450 ms of release. New turns still expire after 200 ms.

Panel matches the visible pages’ localized Accessibility labels against Preview’s window title to identify the current page. For a visible pair it checks again when the swipe reaches the turn threshold. If the selection changed while the fingers moved, Panel resolves the targets again from the newly identified side. The page count must still match when resolving new targets. If the title still identifies neither page or both, or the original pair changed, the gesture ends without a page request. When the selected page is known, Panel moves that index by two, stopping at the first or last page. A reversal or cancellation uses the direction back to the original spread to choose which page to paint first. Panel then restores the initial selection. At a cover or unpaired last page there is only one possible selection.

When a turn needs two pages, Panel requests both page references together. If either is missing or the references are identical, that direction is unavailable for the gesture. The next gesture checks again. This also prevents a discrete swipe from bypassing the check.

Panel first asks Preview to show the far page in the direction of travel to reduce blank frames while decoding large scans. If the counter belongs on the other page, Panel checks that the same window is focused in Preview and both target pages are visible together. Panel can use the partner’s single content group if it has zero size, belongs to the partner page and supports the native Show action. This lets Preview update its selection without a second whole-page request. Otherwise Panel asks Preview to show the partner page directly. For example, from page 26, Preview can briefly show 29 before settling on 28. From 27 it goes directly to 29. The check allows up to 450 ms for Preview to respond. A failed check leaves the spread alone. There is no delayed retry.

The same targeted action works over an inactive Preview window if it still owns the point and the document is Preview’s focused document. Panel checks the window, viewport and visible page again before changing the spread. It discards a stale target and suppresses a second turn from lift, momentum or a simultaneous discrete swipe.

In the foreground, **Single Page** and layouts without these page controls use one Quartz swipe on release. The swipe uses the same undocumented Quartz gesture fields as other Link gestures. Panel does not synthesize keyboard shortcuts. A vertical swipe turns a page only when the document fits and Preview exposes no vertical scroll bar. When the document extends vertically, Preview receives the original vertical scroll events, including momentum.

To check a fitted spread, choose **Two Pages**, zoom out until you can see margins on all sides and start over a page. Swipe slowly, pause with two fingers down and check that the new spread is already visible. Lift and verify there is no second turn. Repeat, reversing before lifting. Check both axes for white strips at the margins. Zoom in beyond the viewport height and check that vertical motion pans the document. Check **Continuous Scroll** separately.

##### Optional local transition in Preview

**Panel Settings → Link → Smooth Two Pages turns in Preview** is disabled by default. Enabling it applies to incoming Link input on this Mac. Screen Recording access is separate. With no grant, Panel leaves the normal page action available. No change to pairing or to the sender is needed.

If macOS reports that you stopped the active stream or denied capture at startup, Panel turns off **Smooth Two Pages turns in Preview**. To resume, enable it again in Link settings. Your **Keep a frame ready before swiping** choice stays saved and takes effect only when smoothing is on. If macOS interrupts capture, Panel discards the cached frame and checks the window again before starting a fresh stream.

The receiver checks Preview’s focused document, fitted geometry and selected page. With the option enabled, it can prepare after the pointer rests for 120 ms, on the trackpad’s early contact signal or at the start of a swipe. The window must be entirely on one display. The ScreenCaptureKit filter includes only the identified Preview window and uses that display’s coordinate system and color space. Capture excludes the pointer and audio. Panel keeps only the latest complete surface for the next transition and clears the surface after the page action. The stream expires after 1.6 seconds of inactivity. With both options on, the first contact renews the lookup immediately. At idle expiry, an eligible window can retain its filter alone for up to two seconds. A successful turn clears the old image and restarts the idle timer. A turn with no visible hold also cancels any outstanding still for the previous selection.

**Keep a frame ready before swiping** appears when the first switch is on. It starts off on each Mac. Link checks for a connected Mac requesting permission to send input to this receiver. The receiver must allow that Mac, have Accessibility access and be available for input. Local control of another Mac, a paused link, a locked session or secure input on the route prevents advance preparation.

With both options on, Panel checks the active Preview window from Link’s existing receiver poll. In steady state it checks the viewport, scroll bars and spread geometry through Accessibility up to twice a second. When Preview returns to the foreground, Link checks the layout immediately and can retry once if Accessibility is still switching windows. A matching fitted window can start a window-only stream before the pointer arrives. The macOS recording indicator may appear during this time. Link reuses the stream when the pointer lands elsewhere in the same window. Each swipe still checks the actual pointer position, layout and selection before acting. Losing eligibility cancels preparation and discards the frame. A lock or pause uses the same immediate stop path as Link shutdown.

During an active incoming session, a delayed receiver poll can leave a gap longer than the 1.6-second stream lifetime. With both Preview options enabled and the fitted window already verified, Link can recheck it after one second and again after two seconds. The next normal poll supersedes those checks. They stop if the sender changes, either Mac enters secure input or Preview loses focus. Each check validates the sender again after the window lookup and uses the current selection. The stream still expires after 1.6 seconds without renewal. These checks run outside the 200 ms lift budget.

With both options enabled, Link can stage the current spread in a nonactivating, click-through AppKit panel once the swipe reaches 36 points along the locked axis. This uses the existing retreat distance. It leaves the turn threshold at 80 points and the short flick threshold at 60 points within 140 ms. A previously verified window can supply its current image while Link checks the new layout. Staging alone never starts a stream. The receiver drops the hold if the fresh check calls for panning. With a confirmed spread, window lookup and the first frame share a 67 ms wait during the approach. An unused hold is scheduled for dismissal after 250 ms. A cancelled dismissal timer checks again when it reaches the main actor, so it cannot uncover a turn that reused the same window.

On a fitted spread, movement after lift can finish a deliberate approach. Link counts movement on lift once, including when that event contains the entire swipe. If the last movement is split across reads, Link adds the pieces in the original direction until they reach 80 points. Reversing, changing axes, starting momentum, cancelling, switching focus or starting another contact ends that opportunity. The first lift starts the 200 ms deadline. A repeated lift cannot restart it.

An eligible frame already staged before lift may remain available for the rest of the 145 ms capture budget. Its original dismissal timer and watchdog still run. After lift, Link reserves 50 ms of that budget for AppKit to show a new frame. If the frame misses that earlier deadline, Link can still use an existing hold or request the native page action directly before 200 ms.

At the turn threshold, Link reuses a matching hold or tries to show the latest complete frame within the remaining time. AppKit draws before the receiver rechecks the window. The receiver resolves adjacent page handles only when the swipe qualifies. Link rechecks direction, focus and the 200 ms input expiry before requesting a page. It uses the same Accessibility actions to select and restore pages as before. The hold normally ends 95 ms after the action and has a separate 900 ms limit. The receiver cancels the hold if the owner, window bounds or focus changes, or Link releases control. It never opens the PDF or stores or transmits a window image.

With both options enabled, a verified fitted window can keep its pending window lookup for up to 1.6 seconds. A speculative lookup otherwise expires after 550 ms. On a cold start with a known selection, Link also requests one still from that window while the stream starts. Link sizes the hidden, empty AppKit window while that still and the stream are starting. A confirmed selection invalidates any still with a different or unknown page, including one delivered late. None of these preparations extend the 200 ms cutoff after lift.

If Preview finished painting before the action returned, ScreenCaptureKit can report only idle frames after the old image is cleared. With standby enabled and an empty slot after a completed hold, Link can request one fresh image through the same window filter. The request runs between turns, checks the fitted layout, ignores a late result and never replaces a newer frame. The receiver discards the image on a new stream update or when Link stops.

This covers the redraw on the receiving display. A recording of Preview alone can still show an intermediate counter. An immediate swipe with no preparation, a slow capture, an unavailable window or an expired hold can expose it on screen too. Keep that distinction when evaluating this feature.

##### Focus changes and delayed frames

With both options on, leaving Preview stops capture and discards the image. For up to two seconds Link can keep the window filter, which describes what to capture. On return, Link rechecks permission, focus, window identity, bounds, display and fitted layout before starting capture again. It needs a fresh image even when the filter still matches. If a completed turn leaves an idle stream with no usable frame, Link can retry between swipes. A changed page selection invalidates a still image of the previous selection.

On a validated return to the same window, Link asks ScreenCaptureKit for one fresh still and defers stream startup by 67 ms. Both use the same single-window filter. The first usable image can cover the redraw. Link checks that the window is still eligible before accepting the still. If the same cover is already visible, the 45 ms watchdog is running and no click has intervened since verification, the receiver can reuse the check during the 250 ms staging period. The page action still verifies the focused document, viewport and visible pages. The 200 ms cutoff for starting a request after lift is unchanged.

On 26 December 2026 we checked receiver `05cbe601` on an Air with a Dell SE2726D attached. Each run sent eight forward and eight backward swipes to a generated 28-page PDF. Move the pointer before each swipe, withhold new stream samples after the second completed turn and return to Preview from Finder four times. Wait 650, 250, 100 and 450 ms after activation respectively before checking the window and sending the next swipe. In debug runs, delay stream startup by another 450 ms on each return. A changing marker outside the measured areas keeps both recordings updating during pauses.

| Display | Run            | Destinations reached | Visible samples | Wrong or stale counters | White pages | Latest request after lift |
| ------- | -------------- | -------------------: | --------------: | ----------------------: | ----------: | ------------------------: |
| Air     | Optimized      |                16/16 |             337 |                       0 |           0 |                   46.6 ms |
| Dell    | Optimized      |                16/16 |             446 |                       0 |           0 |                   60.5 ms |
| Air     | Delayed stream |                16/16 |             353 |                       0 |           0 |                   41.8 ms |
| Dell    | Delayed stream |                16/16 |             447 |                       0 |           0 |                  149.6 ms |

With `85c8eed8`, the combined view briefly showed a mismatched counter on 19 → 17 after the 100 ms return on each display. An intermediate build also missed 24 → 26 on the Dell when presentation took 255 ms. Both turns passed in all four final runs. Preview alone continued to draw intermediate counters. The table measures the combined view with the AppKit cover. The largest gap between samples was 66.7 ms, so shorter changes could go undetected. The times measure the decision to request a turn. These tests used generated Link input and exclude physical trackpad, network and subsequent drawing time.

##### Air and mini frame checks on 27 December 2026

Both Macs ran the signed build from `e06d9168`. We kept the 200 ms lift cutoff and used generated input throughout. Each pass alternated between 22–23 and 24–25 in a fitted Two Pages document. The first two turns were horizontal, the next two vertical, then the sequence repeated. Each contact moved 95 points in five changes. The two fixtures used the same spread colors but different PDF encodings.

| Capture                         | Destinations reached | Images | Turns showing 25 before 24 | Turns with a stale counter | Turns with white page samples |
| ------------------------------- | -------------------: | -----: | -------------------------: | -------------------------: | ----------------------------: |
| Air, local receiver, first pass |                  8/8 |    465 |                          4 |                          4 |                             2 |
| Air, local receiver, repeat     |                  8/8 |    543 |                          4 |                          5 |                             1 |
| Mini, wireless, Preview window  |                  8/8 |    137 |                          3 |                          3 |                             0 |

A turn can show both a stale counter and page 25. All three captures missed refreshes at every spread change. The table describes the images we could inspect. It cannot establish uninterrupted coverage or the exact duration of a flash.

On the Air, a local harness compiled the production receiver sources and recorded the generated Preview window together with the receiver’s transition window. It called the receiver directly. Both passes showed page 25 on every forward turn. The first pass contained 15 white samples, the second 26. The 60 Hz checker flagged 456 and 502 timing gaps respectively. During reference setup for the repeat, pages 10 and 11 yielded identical reference crops. We reran the checker with the first pass’s complete reference set. Seventeen of eighteen reference images were identical between passes, and all 543 repeat frames matched unambiguously. Both runs restored Continuous Scroll and closed the fixture.

For the mini, generated events entered the installed Air app through the saved right edge. Screen Sharing observed the receiver while a separate local window on the Air held focus. The final four gestures included momentum. The mini recorded just Preview using macOS window recording. This isolates the app’s redraws and can omit Panel’s separate transition window. The concurrent Screen Sharing view can update the counter and pages at different times. Neither recording establishes every refresh seen on the physical display.

The mini’s 45.01-second movie contained 137 images. Six images across five turns disagreed with the sampled spread. With zero-based indices, 59, 81 and 93 showed 25, while 64, 70 and 92 still showed the preceding page. Frame 92 showed 22, frame 93 showed 25 and frame 94 settled on 24. The next correct image arrived 16.7–50 ms after the first observed mismatch. Intervals preceding the eight spread changes ranged from 116.7 to 916.7 ms in this variable-rate recording. Both Preview preferences on the mini were originally unset. We removed the two temporary values, verified both were absent, restored Continuous Scroll and closed the generated PDF.

##### Preparing the first and next spreads on 27 December 2026

On the Air, the first turn sometimes began before a frame was available. A slow page action could also use up the standby interval for the next turn. We repeated the eight generated turns above with the local receiver and the generated PDF. The capture included the transition and the Preview window. A small animation outside the counter and page samples provided a timing reference.

| Receiver and display           | Destinations | Images | Turns showing 25 | Stale turns | White turns | Changes with gaps |
| ------------------------------ | -----------: | -----: | ---------------: | ----------: | ----------: | ----------------: |
| Original with timing logs, Air |          8/8 |    385 |                1 |           1 |           0 |               8/8 |
| Startup still, Air             |          8/8 |    411 |                0 |           1 |           0 |               8/8 |
| Same build, Air on Automatic   |          8/8 |    300 |                0 |           0 |           0 |               7/8 |
| Idle timer renewed, Air        |          8/8 |    291 |                0 |           0 |           0 |               8/8 |
| Final selection checks, Dell   |          8/8 |    343 |                0 |           0 |           0 |               8/8 |
| Final selection checks, Air    |          8/8 |    328 |                0 |           0 |           0 |               8/8 |

The Air was on AC power with Low Power Mode enabled except for the Automatic comparison. Load also varied, so the single comparison cannot isolate the effect of power mode. We restored the original power setting before the final runs. Each run restored Continuous Scroll and closed the test PDF.

All 671 final images matched their sampled spreads. The longest intervals between images were 48.6 ms on the Dell and 133.4 ms on the Air. The strict checker rejected both recordings at the displays’ respective 144 Hz and 60 Hz. Missing refreshes leave brief flicker possible. These runs establish receiver behavior with generated packets. An installed wireless pass and a physical trackpad check remain open.

##### Split movements after lift on 27 December 2026

Before `35052cec`, 55 points followed by one delayed 25-point movement could turn a spread, while 8, 11 and 6 points arriving separately could not. Tests reproduced 16 missed turns across the two axes, both signs and two layout timings. A separate check caught a second cancellation reaching the fitted spread. A zoomed pan still needs any movement attached to a repeated terminator.

We sent these split movements to a local build of the receiver on the Air. Each pass used eight alternating 22–23 and 24–25 turns in a generated Two Pages PDF, four per axis. The last four included momentum. ScreenCaptureKit recorded the generated Preview window, the receiver’s transition and a timing marker together. Each pass restored Continuous Scroll and closed the fixture. The measured interval starts at lift and ends when the receiver requests the page. Preview can finish drawing later.

| Receiver                               | Display | Correct destinations | Complete images | Median request | Latest request | Changes with missing refreshes |
| -------------------------------------- | ------- | -------------------: | --------------: | -------------: | -------------: | -----------------------------: |
| Split movements, instrumented          | Air     |                  8/8 |             345 |       123.5 ms |         159 ms |                            7/8 |
| Split movements, instrumented          | Dell    |                  8/8 |             345 |       103.5 ms |         116 ms |                            8/8 |
| Frame reuse, repeat                    | Air     |                  8/8 |             315 |        54.5 ms |         109 ms |                            8/8 |
| Frame reuse and presentation allowance | Air     |                  8/8 |             415 |        72.5 ms |         194 ms |                            8/8 |
| Frame reuse and presentation allowance | Dell    |                  8/8 |             368 |        40.5 ms |          63 ms |                            8/8 |

An earlier uninstrumented Air pass reached all eight destinations but captured nine white images, eight incorrect page numbers and one stale counter in 439 images. With reuse alone, one additional run under compiler load stopped after the first miss. Its frame arrived about 138 ms after lift. Presentation finished at 232 ms and the receiver correctly refused the expired action. This led to the presentation allowance in `be7f5a1f`. Tests cover 94, 95, 138, 199 and 200 ms.

In the final two runs, the receiver reused a staged frame on seven Air turns and all eight Dell turns. No white pages, wrong counters or stale counters appeared in 783 sampled images. Both recordings failed the strict refresh check, with 392 intervals over budget at 60 Hz on the Air and 722 at 144 Hz on the Dell. System load varied. These are generated local replays and cannot establish gap-free presentation, physical trackpad behavior or the performance of an installed wireless update.

##### Air update and wireless input on 27 December 2026

Apple accepted the Developer ID build from `8a28caec`. The archive passed the distribution check, including Gatekeeper and the stapled ticket, before installation on the receiving Air. The new app has the previous designated requirement and CDHash `ef98c44a3ad8174fde8864d3dc15c07a583a6b0d`. The saved VEZHAM-1021 sender reconnected automatically. The mini was offline. Both saved routes and both enabled Preview options were unchanged.

Screen Sharing supplied generated input to the second Air. Background event delivery did not reliably start a handoff. With the sender viewer active, the installed receiver logged entry and return. Recentring the viewer late sent a large movement back toward the return edge. The measured run recentered immediately after the crossing, moved into a disposable window and restored focus to that window for scrolling.

The window accepted only scroll events attributed to the installed Panel process. Both axes delivered +55 and −71 points, including −16 points of momentum on both negative sweeps. All four sequences retained their begin, movement and end boundaries. The window received 19 events for 38 generated events. The intermediate samples differed in every sequence. This path includes Screen Sharing and cannot isolate where coalescing occurred.

A separate minute of sampling the established Wi-Fi socket yielded 60 smoothed TCP round-trip estimates. The median was 28.3 ms and the range was 8.3–54.4 ms. These include idle intervals and do not measure input-to-display latency. Secure Input stayed active on the receiver, so keyboard, media and transfer actions remained protected.

A second run timed 12 bursts using the same 7-event positive and 12-event negative sequences as the previous signed build. The installed receiver delivered 56 events out of 114 generated, with correct distances and phase boundaries in all 12 bursts. The first nonzero movement arrived 29.5–79.4 ms after dispatch, with a median of 49.1 ms. The last event took up to 175.4 ms. The previous median was 58.3 ms. Both measurements include Screen Sharing, wireless Link and AppKit. Conditions varied between runs, so this comparison cannot attribute a speed change to the build.

With the saved peer selected in the installed app, the transfer card explained why Secure Input disabled **Send File** and **Clipboard**. No file or clipboard content was sent. The test restored **This Mac**. In an isolated window using the same model and a simulated Secure Input change, both actions became available without reconnecting. A prepared item remained visible through a simulated lock and unlock. **Cancel** remained available and **Send** recovered automatically.

##### Wireless Preview on the installed Air update

Screen Sharing delivered generated gestures to VEZHAM-1021. The Air received them over Link with both Preview options on. Secure Input was active, which pauses standby frame preparation. Preview displayed a generated, fitted Two Pages PDF on the Air. Each run alternated 22–23 and 24–25 horizontally and vertically. The final four turns included momentum. The split gesture sent 55 points before lift, followed by 8, 11 and 6 points. The other run sent 95 points before lift.

| Gesture   | Correct destinations | Complete images | Right page white | Counter mismatches with both pages visible | Refresh gaps |
| --------- | -------------------: | --------------: | ---------------: | -----------------------------------------: | -----------: |
| Split     |                  8/8 |             444 |               24 |                                         10 |          372 |
| 95 points |                  8/8 |             467 |               36 |                                          3 |          380 |

The split recording included the verified Panel transition window, the test window and the timing marker. On turns 2, 4, 5 and 8 the observer saw the transition. All 209 images from those turns matched. On turns 1 and 6 the visible counter disagreed with the spread. On turns 3 and 7 the right page patch went white. The first and last white samples on turn 3 were 416.7 ms apart. Gaps prevent a claim of continuous blanking.

For the 95-point run, no transition appeared during three warmups or in the periodic checks. Only Preview and the marker were recorded. An unobserved overlay could have hidden some of the recorded changes. All four forward turns had white samples on the right. Three returns had a stale counter with both pages visible.

The counts are disjoint. A white image has at least 80% white pixels in a sampled page patch. The counter comparison excludes these images. The verifier matched all 911 title crops to reference labels. Every counter change had a gap at 60 Hz. Neither run establishes uninterrupted rendering or physical gesture behavior. The 200 ms cutoff remains unchanged. Both runs restored Continuous Scroll, closed only the generated document and returned the pointer.

##### Repeat on the installed Air receiver, 27 December 2026

Panel on the Air still matched the notarized `8a28caec` build. Screen Sharing timed out by name and IPv4. The viewer reached the saved VEZHAM-1021 sender using its link-local IPv6 address on Wi-Fi. The existing Panel connection stayed up. The viewer supplied generated events, so these measurements include Screen Sharing, Link and AppKit.

A blank receiving window accepted only events from the installed Panel process. Each run alternated +55 and −71 points on both axes. The negative sequences included −16 points of momentum. The first run used five changes before lift. The second used one.

| Input per burst       | Correct distance and phase boundaries | Delivered / generated events | Exact phase sequences |
| --------------------- | ------------------------------------: | ---------------------------: | --------------------: |
| Five movement changes |                                 12/12 |                       55/114 |                  0/12 |
| One movement change   |                                 12/12 |                        54/66 |                  6/12 |

All 12 negative sweeps delivered the correct momentum distance. In the five-change run, the first nonzero movement arrived a median 43.7 ms after batch dispatch, with a range of 15.9–171.3 ms. A separate attempt to space events 16.7 ms apart stopped when the window received an event from outside Panel. Sending directly to the viewer process also failed to deliver a complete sequence. These attempts are excluded. They cannot identify where intermediate events combined.

Both generated PDF tests captured Preview, the verified Panel transition window and a timing marker on the Air. Each alternated 22–23 and 24–25 horizontally and vertically. The last four turns included momentum.

| Gesture   | Landed | Images | Counter and spread disagree | White page samples | Changes with gaps |
| --------- | -----: | -----: | --------------------------: | -----------------: | ----------------: |
| Split     |    8/8 |    382 |                          10 |                  0 |               8/8 |
| 95 points |    8/8 |    377 |                           9 |                  0 |               8/8 |

All 526 images from the 11 turns with an observed transition matched. The other five turns were forward turns. Among their 233 images, 14 showed an intermediate counter and five showed a stale one. Polling may have missed a brief transition. Both recordings failed the 60 Hz check with intervals up to 50 ms. Zero sampled white pages cannot rule out a shorter flash.

The test returned the pointer, restored Continuous Scroll and the viewer position, closed the generated document and test viewer, and verified the saved routes. Secure Input remained active on the Air. It paused standby preparation and prevented live keyboard and transfer checks.

##### Transfer handling on the Air

The receiver in `65ce339e` reserves space after acceptance and verifies approved bytes incrementally. An optimized in-memory Swift driver compared it with the previous implementation in four blocks, in old, new, new, old order. Each block warmed up both sizes and ran six repetitions per size. All 48 transfers preserved the payload, exact acknowledgement offsets and approval boundaries.

| Payload | Median final chunk before | Median final chunk after | Slowest new chunk across all runs |
| ------- | ------------------------: | -----------------------: | --------------------------------: |
| 1 MiB   |                   1.34 ms |                 0.015 ms |                          0.068 ms |
| 32 MiB  |                  46.18 ms |                 0.018 ms |                          0.338 ms |

The timings measure synchronous transfer processing only. They exclude networking, window updates, file I/O and sender preparation. In `1355161c`, the sender prepares its offer off the main actor. The review remains local until the user chooses Send. Automated checks cover interruption during transfer, delayed publication, replayed offer IDs and cancellation. The local changes have not been installed on either Mac.

##### Motion at lift on 27 December 2026

In a separate check of the installed `8a28caec` Air receiver, VEZHAM-1021 sent generated early-contact and scroll events through wireless Link. Screen Sharing supplied those events. The contact lead is the time between dispatches on the test Mac, including checks of the viewer. It does not measure time between fingers touching a trackpad and moving. Secure Input prevented standby capture. The observer included the verified Panel transition window, Preview’s generated PDF and a timing mark.

| Contact lead | Motion in points before / on / after lift | Turns landed | Transition observed | Complete images | Counter mismatches |
| ------------ | ----------------------------------------- | -----------: | ------------------: | --------------: | -----------------: |
| 918–981 ms   | 55 / 0 / 25                               |          8/8 |                   8 |             324 |                  0 |
| 906–1,007 ms | 95 / 0 / 0                                |          8/8 |                   8 |             333 |                  0 |
| 65–136 ms    | 55 / 0 / 25                               |          5/6 |                   3 |             254 |                  5 |
| 75–176 ms    | 95 / 0 / 0                                |          8/8 |                   4 |             330 |                 15 |
| 93–149 ms    | 55 / 0 / 25                               |          8/8 |                   7 |             319 |                  7 |
| 983 ms       | 39 / 16 / 25                              |          0/1 |                   0 |              42 |                  0 |

Both misses stopped their runs. The full fixture check rejected those runs. The table counts only the turns attempted, including the missed destinations. The first miss was a return from 24 to 22 with momentum. Its repeat succeeded. The other was a forward turn from 22. No sampled page patch went white. All 1,223 images from the 30 turns with an observed transition matched. The observer polled periodically and can miss a brief transition. All six recordings had refresh gaps, including 35 of the 37 observed counter changes.

In an empty AppKit window, all 12 generated wireless sequences from the installed apps preserved the distance on both axes and in both directions. Four sequences per case carried 0, 16 or 95 points on lift. After lift, the window received remaining movement as standalone deltas. The first nonzero event took 15.1–148.4 ms from dispatch, with a median of 32.6 ms. This includes Screen Sharing and AppKit. The check cannot isolate network latency or identify what reached Preview during the earlier miss.

The receiver used to resolve the axis before considering motion on lift and only saved an unfinished approach on an empty lift. Tests reproduced a missed vertical turn with 95 points on lift, and a missed turn on either axis with 39 points before lift, 16 on lift and 25 after. In `5118bfdc`, the swipe accumulator counts the lift motion once before resolving the axis and saving the approach. A zoomed pan still forwards the original event. The first lift still sets the 200 ms cutoff. This fix does not explain the separate miss with an empty lift.

##### Local replay of the motion-at-lift fix

A separate receiver compiled from the Swift sources of `5118bfdc` replayed both lift cases in Preview. The Dell was attached to the Air. Each trial began with a generated early-contact signal and a 945 ms wait before movement. The last four turns in each pass included momentum. The measured interval ends at the first Accessibility page request. Preview can finish rendering later.

| Display | Before / on / after lift | Turns landed | First request after lift | Images | Counter changes with gaps |
| ------- | ------------------------ | -----------: | -----------------------: | -----: | ------------------------: |
| Air     | 39 / 16 / 25             |          8/8 |                69–118 ms |    721 |                         5 |
| Dell    | 39 / 16 / 25             |          8/8 |                 63–98 ms |    776 |                         8 |
| Air     | 0 / 95 / 0               |          8/8 |                39–135 ms |    725 |                         6 |
| Dell    | 0 / 95 / 0               |          8/8 |                 51–90 ms |    827 |                         8 |

The transition appeared on all 32 turns. All 3,049 sampled images matched the visible spread. Neither page patch went white. All four recordings missed refreshes at the displays’ native rates. The 27 gaps at counter changes prevent ruling out shorter flashes. These are generated local inputs. Testing the patched installed receiver over wireless Link and physical trackpad gestures remains open.

In a separate Air test with no early contact or standby frame, discovery of the window took 149–261 ms across eight turns. Reusing the window description still left the first image too late. Skipping the cold image wait also left four turns with counter flicker. Neither experiment changed the app’s capture policy.

##### First use of the Preview window on 27 December 2026

A generated 10 → 12 swipe missed even though the frame was ready before lift. Preview's transition finished preparing after 205 ms and the receiver correctly discarded the turn. In `d3980753`, the opt-in standby stream now creates and sizes its empty AppKit window after capture starts. It stays hidden until presentation validates the image and current owner. The 200 ms cutoff and the time reserved for presentation are unchanged.

On the Air, a separate test rotated three strategies across 36 presentations of the same fitted test document. Each presentation used a fresh window and the same active stream. Median time from request to return was 56.4 ms on demand, 33.7 ms after sizing the hidden window and 35.8 ms with an additional forced flush. Each group had 12 trials. Preparing the hidden window cost a median 5.7 ms before the request. The first on-demand trial was also the first window in that process and took 275 ms. This experiment measures presentation cost alone.

For the wireless check, Screen Sharing supplied generated scrolls to VEZHAM-1021. Panel `8a28caec` received them on the Air over the saved Link connection. A temporary observer accepted only scrolls from that process inside a blank test pad. A separate local receiver passed those deltas, phases and momentum to the Preview code at a fixed point in a disposable PDF. This tested delivery over Link and the patched receiver in sequence. The installed app still runs `8a28caec`.

Each recording alternated 22–23 and 24–25 in both directions on both axes. Split turns used 39 points before lift and 41 on lift. The other turns used 95 points on lift. Trials 5–8 added 16 points of momentum. An early contact preceded movement by 895–999 ms. The first 10 → 12 swipe in each process was outside the recorded sequence.

| Receiver and input       | First swipe | Recorded turns landed | Images | Mismatches | Changes with gaps |
| ------------------------ | ----------- | --------------------: | -----: | ---------: | ----------------: |
| `5118bfdc`, split        | Landed      |                   8/8 |    324 |          0 |               7/8 |
| `5118bfdc`, lift         | Missed      |                   8/8 |    326 |          0 |               7/8 |
| `d3980753`, split        | Landed      |                   8/8 |    319 |          0 |               8/8 |
| `d3980753`, lift         | Landed      |                   8/8 |    319 |          0 |               8/8 |
| `5118bfdc`, extra checks | Missed      |                   4/5 |    200 |          0 |               3/4 |
| `d3980753`, extra checks | Landed      |                   8/8 |    319 |          4 |               8/8 |

In the four standard runs, the median time from the local receiver handling lift to the first Accessibility page request was 80.9 ms before the change and 70.7 ms afterward. This excludes the sender, network, observer overhead and Preview rendering. Load varied across runs. The small sample cannot establish a change in wireless latency.

The stress runs added synchronous focus and geometry checks to every delivered event. The earlier run stopped on the first miss. In the patched run, the transition request arrived 115 and 138 ms after lift on turns 5 and 6. The receiver preserved the remaining time for the page action. The forward turn showed 22, 25 and 25 over a spread starting at 24. The return showed 24 over a spread starting at 22. These four images account for every sampled mismatch. No sampled page patch went white. Every recording failed the 60 Hz coverage check. Physical trackpad input, shorter flashes and the patched installed path remain unverified.

Each run restored Continuous Scroll and closed the fixture. The test restored the viewer size, disconnected the test viewer and verified the saved routes. Secure Input on the Air continued to pause keyboard sharing.

##### Reusing a verified frame during a slow layout check

On 27 December 2026, the saved VEZHAM-1021 sender delivered generated scrolls over wireless Link to the Air running Panel `8a28caec`. The same temporary observer as above passed Panel’s scrolls from a blank test pad to an isolated receiver compiled from the indicated Swift sources with timing markers. Screen Sharing supplied the gestures. No physical finger timing was measured.

In `ba0b8c77`, the early-contact probe checks the fitted spread at the pointer and passes its selected page to the existing capture setup. A recognized lift can use an already verified foreground image while the new layout check runs. When no standby poll is active, this work yields to queued input first. An undecided approach still requires standby eligibility. Staging cannot start a stream. A pan, focus loss or cancellation discards the hold. The page action still checks the live spread.

The stress trace exposed a timing gap. The receiver accepted a turn 129 ms after lift, then spent another 99 ms checking the destination before requesting the page. The input and Accessibility handlers now share the first lift timestamp. The latter rechecks it immediately before the first page write, even if the lift arrived while checking the destination. The counter update and any rollback can finish an accepted turn. A separate test delayed the write check to 231 ms. The receiver issued no page action and all 40 recorded images stayed on page 22. That deliberate expiry is excluded from the navigation totals.

Each recording alternated forward and backward between spreads 22–23 and 24–25 on both axes. The last four planned turns included momentum. Split swipes used 39 points before lift and 41 on lift. Other swipes used 95 points on lift. The delayed runs held the result of the native layout query until at least 115 ms after lift. The extra checks ran synchronous focus and geometry checks in the test observer on every delivered event. They can block the receiver's main thread and are absent from the shipping input path.

| Receiver and test          | Correct destinations | Images | Counter mismatches | First page request after lift | Counter changes with gaps |
| -------------------------- | -------------------: | -----: | -----------------: | ----------------------------: | ------------------------: |
| `d3980753`, delayed layout |                  8/8 |    331 |                 17 |                    122–176 ms |                       8/8 |
| `ba0b8c77`, delayed layout |                  8/8 |    325 |                  0 |                    120–145 ms |                       8/8 |
| `ba0b8c77`, split swipe    |                  8/8 |    322 |                  1 |                     40–113 ms |                       8/8 |
| `d3980753`, extra checks   |                  8/8 |    328 |                  2 |                     42–176 ms |                       8/8 |
| `ba0b8c77`, extra checks   |                  8/8 |    323 |                  2 |                     69–177 ms |                       8/8 |

Times start when the test receiver processes lift and end at the first page request, excluding transport, observer checks before delivery and subsequent drawing. The deadline test and the intermediate variants are separate from the paired comparisons. Across the earlier variants, extra checks caused missed turns at 266, 264 and 210 ms. The first two runs stopped at their first miss. An additional handoff arrived too late to start its recording and was released before retry.

The final receiver reached all 24 destinations across the three runs. Three of 970 sampled images showed a different counter from the visible spread. On split swipe 8, the first still arrived 534 ms after lift. One image showed 24 over spread 22–23. On turn 5 with extra checks, the layout arrived 175 ms after lift. Two images showed 22 and then 25 over spread 24–25. Neither turn had a visible hold. No sampled page patch went white.

All 24 counter changes crossed gaps in the 60 Hz recording. Requesting unrestricted updates in a separate native recording also left gaps. The samples cannot rule out shorter flashes. The installed Air app remained at `8a28caec`. The test left the saved pairing and routes in place, restored the viewer size and closed the test session.

##### Contact and display timing over wireless Link

On 27 December we repeated the generated VEZHAM-1021 → Air check above using Panel `8a28caec` as the installed receiver and a temporary, instrumented copy of the Preview code to drive the test window. A split swipe delivered 39 points before lift and 41 on lift. The other gestures delivered 95 points on lift. Each run requested momentum on turns 5–8.

In `c56a215a`, an early contact renews the window lookup before yielding. If the normal 1.6-second timer fires first, Link still discards the image and stops capture. A valid, unobscured window with standby enabled can keep its window filter for up to two seconds. Reuse requires a fresh permission check, the same window and screen, verified fitted geometry and a new image. A completed turn without a hold also clears the previous image and cancels any pending still for that selection.

| Test                             | First 10 → 12 | Recorded turns landed | Images | Counter mismatches | Counter changes crossing gaps |
| -------------------------------- | ------------- | --------------------: | -----: | -----------------: | ----------------------------: |
| A · Animated marker, split       | Missed        |                   8/8 |    320 |                  1 |                           8/8 |
| B · Extra observer checks, lift  | Landed        |                   5/6 |    244 |                  5 |                           5/5 |
| C · Static marker, split         | Landed        |                   8/8 |    315 |                  0 |                           8/8 |
| E · Metal marker, split          | Landed        |                   8/8 |    317 |                  0 |                           8/8 |
| F · Metal marker, lift           | Missed        |                   8/8 |    321 |                  0 |                           8/8 |
| G · Metal marker, delayed layout | Landed        |                   8/8 |    308 |                  0 |                           8/8 |
| H · Metal marker, short contact  | Landed        |                   8/8 |    331 |                 10 |                           8/8 |
| I · Metal marker, extra checks   | Landed        |                   8/8 |    330 |                 12 |                           8/8 |

A’s sixth contact reached the receiver after the expiry. It reused the filter, but the new image arrived too late. The reverse swipe showed 24 over 22–23 for one sampled image. In B the observer rechecked focus and geometry synchronously for every event. Turn 5 showed five mismatches. On turn 6 these checks delayed the layout result to 199 ms after lift. The final check rejected the page request and the recording stopped. These additional checks run only in the observer.

The initial 10 → 12 swipe preceded each recording. In A, presentation took the receiver past 200 ms. In F, the startup still arrived before the stream started and the first window had to be sized on demand. The final check prevented a late page action in both cases. In `ead8b9b9`, an early probe with a selected page schedules sizing of the empty hidden panel during startup. Runs G, H and I used this revision. Their setup swipes requested a page 103, 111 and 94 ms after lift. These three observations cannot establish a reliable cold-start rate.

G held the layout result until at least 115 ms after lift. H shortened the time from dispatching early contact to dispatching movement to 141–209 ms. Four turns had no observed hold and all four showed mismatches. On turn 4 the observer received early contact more than 960 ms after dispatching the movement. The final label was correct, but the recording ended before 200 ms of stable destination footage. The full check rejected this recording. The separate image comparison still includes it. I repeated the per-event checks from B. The last four layouts arrived 134–168 ms after lift, outside the 95 ms window for starting a new hold.

We logged every ScreenCaptureKit callback with display time, arrival time, status and crop outcome. No callback inside the measured intervals was lost to status filtering or a failed crop. The first Metal recorder stopped during export. That run supplied no image evidence and is excluded. After fixing its cleanup, we matched all 311 presented Metal markers in E and all 310 in F to captured colors in order. Even the marker presentations usually arrived more than one 60 Hz interval apart. Marker identity cannot establish that every Preview redraw was captured.

Across the eight recordings, 61 of 62 turns reached the intended destination. All 1,991 sampled images in the 50 turns with an observed hold matched. The other 12 turns contributed 28 mismatches in 495 images. No sampled page patch went white. Counting just G, H and I, 24 of 24 turns landed and 22 of 969 images disagreed with the spread. No run passed the continuous 60 Hz check. The first page request stayed below the 200 ms deadline in all completed turns. These results describe generated gestures and an isolated build. Physical trackpad input and an updated installed receiver remain unverified.

We restored Continuous Scroll, closed the fixture and test viewer, and verified the original viewer size and saved routes. The Air still reported Secure Input from Screen Sharing after closing the VEZHAM-1021 viewer. Keyboard and transfer checks remain open.

##### Frames arriving between lift and layout on 27 December 2026

A short swipe can deliver the final movement and lift together. Before `6b927943`, the receiver tried once to stage an image during layout. If the first image was still pending, the remaining time after layout could be too short to present it. The receiver can now check again every 15 ms, up to five times, while the same contact and window are eligible. It stops on a resolved layout and reserves time for presentation. The page action never waits for this retry task. It still has to start within 200 ms of lift.

Screen Sharing supplied generated scrolls to VEZHAM-1021. The Air’s installed `8a28caec` received them over the saved wireless Link. A temporary observer accepted only events from that Panel process in a blank test area. Instrumented copies of the Preview code handled those packets on a generated PDF in Two Pages mode. The measurements below exclude the warm-up and the network time before the observer received lift. We disabled the observer’s 12 ms window-list polling during each turn.

For the controlled comparison, the test withheld the image from the staging check for 25 ms and returned the layout no sooner than 115 ms after lift. The entire 95-point swipe traveled with lift. The other runs split 39 points of movement and 41 at lift without adding either delay. Each complete run used both axes and both directions, with momentum on the last four turns.

| Receiver and contact         | Landed | Counter mismatches / images | Gaps at 60 Hz | First page request after observed lift |
| ---------------------------- | -----: | --------------------------: | ------------: | -------------------------------------- |
| `1fffc367`, controlled delay |    8/8 |                    23 / 337 |           290 | 122–146 ms                             |
| `6b927943`, controlled delay |    8/8 |                     0 / 332 |           283 | 120–133 ms                             |
| `6b927943`, ordinary contact |    8/8 |                     0 / 325 |           286 | 41–116 ms                              |
| `6b927943`, short contact A  |    1/2 |                      5 / 84 |            68 | 93 ms on turn 1                        |
| `6b927943`, short contact B  |    2/3 |                     5 / 125 |           107 | 69–90 ms on turns 1 and 2              |
| `6b927943`, short contact C  |    2/3 |                     6 / 126 |           105 | 79–99 ms on turns 1 and 2              |

The patched receiver returned a transition token on all 16 turns across the controlled and ordinary contact runs. It returned none in the original controlled run. A token records an AppKit submission. Only the captured counter and page samples show what was visible. The three complete runs had gaps on all 24 counter changes, with intervals up to 50 ms. No sampled page went white. A shorter flash can still fall inside a gap.

The three short-contact runs stopped at the first miss. All 16 mismatches occurred on their first turns without a transition. A’s second and C’s third contact produced only early contact and cancellation at the pad. B’s third delivered the full downward motion and lift. Presentation returned without a token 98 ms later, and the receiver never entered the page action. That recording lacks the reason for stopping. Its first still arrived 389 ms after lift.

Before C, we relaunched the same signed Air build. The saved sender reconnected. The 10 → 12 warm-up in C also stayed on page 10. The receiver submitted its cover and entered the page handler at about 192 ms. No first page action was recorded. The measured sequence began separately at page 22. The two incomplete inputs and B’s missed action remain unresolved. These generated swipes cannot verify physical finger tracking.

We restored Continuous Scroll and the original viewer position, closed the generated document and test viewer, and verified the routes and both Preview preferences. Secure Input paused keyboard sharing, so live typing and file transfer were left open.

##### Scroll delivery across overlapping windows on 27 December 2026

When Preview has focus but another app owns the window under the pointer, the other app should receive the scroll without waiting for Preview. We opened a generated test PDF and put a nonactivating AppKit panel over it. A local driver fed the receiver eight packets per swipe, including initial contact, cancellation, movement, lift and momentum. It simulated layout completion at 199 or 200 ms after lift and pointer displacement of 5 or 6 points on both swipe axes.

On `06552eb9`, none of the eight swipes over the panel reached the forwarding callback in full before layout. Only two arrived intact afterwards. The other six stopped at contact and cancellation. On `db54694d`, all eight arrived intact before layout, without requesting PDF navigation. A mouse-transparent panel and the uncovered PDF still followed the Preview path in all eight cases each. The 200 ms cutoff is unchanged. The simulated delays test routing, not rendering or wireless latency.

Separately, we used Screen Sharing to deliver generated input to VEZHAM-1021. Its installed Panel sent the events over wireless Link to the Air running `8a28caec`. A blank foreground AppKit window counted only scroll events from the Air’s Panel process. An earlier attempt stopped after five swipes when events from another source arrived. We excluded that incomplete run and tagged the generated events in two complete runs. Between them we reconnected after a network interruption and reversed the order of the early-contact and ordinary starts.

| Generated input | Correct distance and phases | With momentum | Median to begin | Slowest to begin | Slowest to lift |
| --------------- | --------------------------: | ------------: | --------------: | ---------------: | --------------: |
| Early contact   |                       16/16 |           8/8 |         24.6 ms |         125.6 ms |        155.9 ms |
| Ordinary start  |                       16/16 |           8/8 |         40.8 ms |         196.8 ms |        200.6 ms |

Both runs entered through the sender’s right edge and returned through the receiver’s left edge. All swipes moved 80 points along the requested axis. Momentum added 16 points when requested. Timings start at dispatch of the movement batch, exclude the early-contact lead and include Screen Sharing, Link and event delivery to the test window. The page deadline starts at receiver lift. These timings cannot isolate Link latency or establish a physical trackpad result.

The installed test used an unobstructed target and predates the window routing fix. It did not measure Preview frames. Secure Input paused keyboard sharing. We closed the temporary viewer and verified that both saved routes and Preview options matched the original settings.

##### Replaying short wireless contacts in Preview on 27 December 2026

We replayed the observed packets and relative arrival times from the first three turns of short-contact run B and the last five turns of the ordinary run. A local receiver drove Preview on the Air using the generated 28-page PDF in Two Pages mode. The third turn repeated the downward motion that had previously ended without a page action. Secure Input was active. The receiver ran with background preparation disabled. We restored Continuous Scroll and closed the fixture after each recording.

After lift, the receiver resolves only the adjacent spread in the committed direction. While the fingers are moving, both directions remain available. The receiver requests the owner, parent and bounds of the document in one Accessibility call. It still verifies the focused window, viewport, current pages and original 200 ms deadline before asking Preview to change pages.

| Playback                                    | Warm-up 10 → 12 | Landed | First page request after lift | Mismatches / images | Missing nominal refreshes |
| ------------------------------------------- | --------------- | -----: | ----------------------------: | ------------------: | ------------------------: |
| `0065b3fd`                                  | Missed          |    8/8 |                     34–194 ms |             5 / 341 |                       334 |
| Revised receiver                            | Landed          |    8/8 |                     32–107 ms |             5 / 334 |                       326 |
| Revised receiver with display-linked marker | Landed          |    8/8 |                       5–94 ms |             5 / 336 |                       329 |
| Separate window filter experiment           | Landed          |    8/8 |                     36–115 ms |             3 / 342 |                       336 |

The timing ranges exclude warm-up. The original warm-up reached its final check after 201 ms and skipped the request. In the first two runs, the median interval from entering the page handler to requesting a page fell from 2.66 to 1.99 ms. Presentation and scheduling also varied. These runs cannot attribute the whole difference in request times to the code change.

The first short contact exposed a counter mismatch in every recording. In the last run we temporarily kept just the window description long enough to reuse it after waiting for the title references. The fresh still arrived about 199 ms after lift. The receiver had already requested the next page at 107 ms. Panel keeps the original two-second limit on reusing a filter.

The display-linked recorder used a `CAMetalDisplayLink` requesting 60 Hz and a one-frame latency. The median interval between marker presentations stayed at 33.3 ms. No sampled page turned white and every measured turn ended with the expected counter. All 32 counter changes spanned gaps in the 60 Hz timeline. The tests replayed input locally. They do not verify a new installed build, the physical trackpad or end-to-end wireless latency.

##### Installed Air to mini input and local Preview replay on 27 December 2026

We tested the installed notarized build `90658b61` on both Macs over the local Wi-Fi network. The Air generated Quartz events and entered through the full right edge. A temporary AppKit window on the mini counted only events delivered to that window by the running Panel process. The pointer returned to the Air after each run. Screen Sharing did not supply the events. Secure Input on the Air paused keyboard sharing.

| Input                          | Sent events | Received events | Result                                                                  |
| ------------------------------ | ----------: | --------------: | ----------------------------------------------------------------------- |
| Four scrolls with 45 ms pauses |          28 |              28 | Each preserved 40 points of contact and 20 of momentum                  |
| Four scrolls targeting 60 Hz   |          68 |              61 | Each preserved 60 points of contact and 20 of momentum                  |
| Pinch                          |          10 |              10 | Both signs of 0.125, reversal, cancellation and completion matched      |
| Rotation                       |          10 |              10 | Both signs of 12 degrees, reversal, cancellation and completion matched |

All eight scrolls kept the expected axis, sign and phase order. Some faster updates arrived combined. The longest interval between received events within a faster swipe was 43.1 ms. That interval measures event spacing on the mini. Physical trackpad response and display latency remain unverified.

In a **separate local test**, the Air replayed the same recorded Link packets in Preview using a generated PDF. The recording now starts before the first contact signal, including the interval before motion begins. A first pass with the new invalidation check missed the third turn. Its layout result arrived 227 ms after lift. We grouped the hit-test and layout reads, while retaining the focused-window, page and viewport checks before Show. In 72 alternating measurements per version, median layout time changed from 2.44 to 2.23 ms and p95 from 12.13 to 12.42 ms. The largest observation changed from 18.38 to 14.47 ms. These isolated reads do not establish an improvement under all loads. Zooming in selected panning on both pages. Restoring the fitted width selected the spread again.

| Revised receiver      | Turns landed | Request after lift | Counter mismatches / images | Sampled white pages | Gaps at 60 Hz |
| --------------------- | -----------: | -----------------: | --------------------------: | ------------------: | ------------: |
| Air                   |          8/8 |          62–134 ms |                     7 / 500 |                   0 |           432 |
| Dell connected to Air |          8/8 |          43–112 ms |                     3 / 636 |                   0 |           480 |

Only the first turn on each display showed a mismatch. Secure Input prevented background frame preparation and no hold was observed on either first turn. The 200 ms cutoff stayed in place. The replay used a generated timing marker, display timestamps and the same 60 Hz coverage target for both screens. Both recordings failed coverage, with gaps around six of eight counter changes on each display. Idle callbacks contributed timing only. We restored Continuous Scroll and closed the generated PDF and the mini’s disposable test windows.

##### Air to mini checks after restarting the Air on 27 December 2026

Both Macs ran the installed `90658b61` build. Secure Input was off on both after the restart. The earlier owner could not be confirmed. The Air still used the full right edge for the mini.

- **Keyboard.** The Air generated X down and up, then repeated the pair with Shift set. A disposable AppKit window on the mini verified the source process, key code, modifier and order of all four events. The local test window received none. The pointer returned to the Air.
- **Media keys.** Generated volume keys moved the mini’s output from 3.41% to 9.66% and back, with mute off throughout. Brightness moved from 100% to 93.75% and back. The mini used software dimming. Physical keys and hardware monitor brightness remain separate checks.
- **File transfer.** The Air sent an 18,800-byte generated file through **Send File…**. With the mini’s menu already open on **This Mac**, the menu bar indicated a transfer. Reopening Panel showed the incoming offer. After acceptance, the mini reported **Ready on this Mac** and the Air reported **Delivered**. We discarded the received item before saving and returned both pickers to **This Mac**. Screen Sharing operated the mini’s review controls only.

The uncached Panel, LinkKit and DisplayKit test targets passed. The live transfer checked delivery through the final acknowledgement. Saving, name collisions and clipboard handling were covered by local tests.

##### Reconnection and startup frame recovery on 27 December 2026

The installed Air and VEZHAM-1021 kept the same established Wi-Fi socket across 60 one-second samples after the interruption. Traffic increased in both directions. The Air recorded no new TCP retransmissions and 82 duplicate received bytes. The median of the smoothed round-trip estimates was 47.9 ms, with a range of 24.7–63.5 ms. These socket samples include idle time. Secure Input remained active, so the check did not include typing or sending files.

The receiver checks standby eligibility again when it accepts a sender. If the selected page changes before the first turn, the next eligible poll can refill an empty slot even when the stream emits only idle updates. Tests cover selection changes before and after the startup still arrives, a late untagged still, and a new frame arriving before the post-turn selection check.

We compared two ScreenCaptureKit screenshot calls with a display filter restricted to the test window and a desktop-independent filter for the same window. Each of the four combinations captured the fitted spread six times. All 24 images measured 2100 × 1488 pixels and matched the sampled title and page regions. Median capture times ranged from 134.5 to 148 ms. Even the fastest sample took 96 ms. The receiver reserves 50 ms of the 145 ms capture budget for presentation and keeps the 200 ms limit on starting a page request after lift.

A separate local replay on the Air reached all eight destinations. Requests started 40–93 ms after lift. Four of 335 images showed the wrong counter, all on the first turn after expiry. No sampled pages went white. All eight changes spanned recording gaps at 60 Hz. Standby was off during replay, so this tests page handling under Secure Input. It cannot establish the effect of the standby fix on a live wireless session.

##### Zoomed panning control

The receiving Air zoomed the test PDF from a page width of 424.5 to 779.2 points. Four generated pans requested −95 and +95 points vertically, then −95 and +95 horizontally. A temporary read-only observer saw Panel deliver all four begin, movement and end sequences at the test window. Fresh measurements of the same page after each pan gave 0, +95, 0 and +95 points. Direct replay of the same three-event bursts in Preview on the Air, without the sender or wireless transport, produced the identical sequence. Both runs kept the same page number, restored the original page width and returned to Continuous Scroll.

Other runs differed. Returning the automation pointer to the test document immediately after dispatch produced a −438-point horizontal movement and selected page 11 within the same spread. Five direct 19-point changes spaced about 16 ms apart also overshot and selected page 11. Both probes stopped when the selection changed and restored the fitted view. These checks establish that passing a scroll packet through Link does not guarantee a particular displacement in Preview. They cannot distinguish an issue with generated events from physical trackpad behavior.

The sender remained paired with input enabled. The test restored the viewer size and closed only the test connection. The Air's temporary scroll observer exited.

##### Scroll phases on 27 December 2026

A native local window compared the production decoder, receiver and AppKit on the Air. Four generated sequences contained 38 events. With individual 16 ms waits all 38 reached the window unchanged. With all events decoded from one read, the receiver posted 18 events and AppKit received those 18. With individual reads posted in bursts, the receiver posted 38 and AppKit delivered 18. All three paths preserved phase boundaries and signed distances. Sample count alone cannot identify a broken phase.

Separately, the installed Air receiver still ran `42d35394`. Screen Sharing supplied generated input to the second Air. Its installed app sent input over wireless Link to a disposable AppKit window on the first Air. We checked the receiver process ID. All 12 timed batches preserved signed distance, begin, change and end on both axes, including momentum on the six negative sweeps. The window received 55 events for 114 sent. The first movement arrived in 19.0–149.3 ms with a median of 58.3 ms for the **entire loop**, including Screen Sharing. This cannot measure one-way Link latency. Paced trials encountered mixed input sources or late changes and remain unverified. The Air still reported Secure Input. The test left both pairings, directions and Preview settings unchanged.

##### Preview transitions when the last movements arrive together

On 27 December 2026 we repeated the eight alternating turns on the Air’s 60 Hz display, with momentum in the last four. Each contact sent either 95 points before lift or 55 points followed by lift and changes of 8, 11 and 6 points in a single batch. We tracked the generated Preview window, its transition window and a 6-point timing marker. The title and two page samples came from the same image.

| Input path                             | Movement | Destinations | Images | Mismatched images | Affected turns | Refresh gaps |
| -------------------------------------- | -------- | -----------: | -----: | ----------------: | -------------: | -----------: |
| Installed wireless receiver `42d35394` | 95       |          8/8 |    334 |                 6 |              3 |          315 |
| Installed wireless receiver `42d35394` | 55 + 25  |          8/8 |    327 |                 6 |              2 |          315 |
| Local receiver `be7f5a1f`              | 95       |          8/8 |    431 |                 0 |              0 |          407 |
| Local receiver `be7f5a1f`              | 55 + 25  |          8/8 |    513 |                 4 |              3 |          472 |
| Revised local receiver, first pass     | 55 + 25  |          8/8 |    447 |                 0 |              0 |          420 |
| Revised local receiver, second pass    | 55 + 25  |          8/8 |    456 |                 0 |              0 |          423 |

For the installed runs, Screen Sharing supplied generated events to the second Air. Its Panel sent input to the first Air over the saved wireless link. The local runs passed the packets directly to the receiver without network delivery or event coalescing. The recordings have different lengths. No run measured physical finger movement. All runs restored Continuous Scroll and closed the generated document.

The installed runs contained eight images showing page 25 and four with the previous counter. In all five affected turns the observer did not see the transition window during the turn. Polling can miss a brief appearance. The direct split replay also exposed missed transitions. All recordings had missing refreshes, so zero observed white frames does not establish continuous coverage.

A split movement could reach 80 points after lift while the layout probe was pending. The original preparation check only recognized a direction selected at lift. The receiver now considers the accepted late direction as well and rechecks eligibility when the task runs. It can use an existing frame during the first 95 ms after lift. The 145 ms presentation budget and 200 ms input cutoff are unchanged. The test reproduced missing preparation on both axes before the fix. It also checks short movements, pan routing, the reserved interval and expired input.

In the two revised local passes, the observer saw a transition on every turn. All 903 sampled images agreed with the visible spread. Every counter change still had a recording gap and the longest update interval was 83.33 ms. The revised receiver has yet to be verified in an installed wireless session.

##### Standby checks and display timing on 27 December 2026

We replayed the same split movements against the local receiver in `999ac24b` on the Air. Each run used eight alternating page turns with momentum on the last four. The Dell was a second display. No wireless connection or physical touch was involved in these runs. The test filtered capture to the generated Preview window, transition and a 6-point timing marker, then restored Continuous Scroll.

| Display      | Standby checks  | Images | Mismatched images | Affected turns | Presented markers found | Page changes with a refresh gap |
| ------------ | --------------- | -----: | ----------------: | -------------: | ----------------------: | ------------------------------: |
| Air, 60 Hz   | Initial, sparse |    458 |                 0 |              0 |                 449/449 |                             8/8 |
| Dell, 144 Hz | Initial, sparse |    483 |                 4 |              2 |                 480/480 |                             8/8 |
| Dell, 144 Hz | Every 250 ms    |    459 |                 0 |              0 |                 455/455 |                             8/8 |
| Dell, 144 Hz | Sparse repeat   |    473 |                 1 |              1 |                 469/469 |                             8/8 |
| Air, 60 Hz   | Every 250 ms    |    548 |                 0 |              0 |                 541/541 |                             7/8 |

All 40 turns reached the expected spread. No sampled image was white. The sparse runs checked readiness during observation and at the end of a turn. This can leave more than 1.6 seconds between checks, enough for the prepared frame to expire. The application schedules checks at 250 ms intervals. With that schedule, the observer saw the transition on all 16 turns. The three affected Dell turns in sparse runs had no observed transition. Load varied and the observer can miss a short appearance.

With the application interval, the first request to the receiver’s spread action started 19.51–37.98 ms after lift on the Air and 51.00–80.44 ms on the Dell. Median time from lift to the first recorded destination image was 196.6 ms and 328.3 ms respectively. That time includes Preview, the transition and capture delay. The request deadline remains 200 ms.

Each Metal drawable encoded a sequence number in its color. We matched nonzero [presentation times](https://developer.apple.com/documentation/metal/mtldrawable/presentedtime) to observed marker values in order within 200 ms on the same host clock. That matching window only identifies the marker and is independent of the input cutoff. The matched samples can precede the drawable’s presentation. The marker itself skipped refreshes. Finding all 2,394 presented values in the recordings cannot establish that every Preview update was sampled. The strict timeline check failed on all five runs.

##### Page action timing on 27 December 2026

A local timing probe in the receiver from `999ac24b` separated the first request to Preview from the first recorded image of its destination. The Air drove both displays. Each run used eight generated 22 ↔ 24 turns on a fitted Two Pages fixture. Each turn sent 55 points before lift and 25 immediately after. The last four included momentum. Standby checks ran on a 250 ms timer. A preliminary Dell run stopped before recording any turns and is excluded.

Times below are medians in milliseconds after lift, except for the last column. Action is the instant just before the first native page reveal. Finish is the start of transition cleanup after the page and any counter selection requests returned. Image is the first complete sample showing the destination. It includes the post-action hold and capture delay.

| Display | Hold after actions | Images | Action | Finish | Image | Slowest image |
| ------- | -----------------: | -----: | -----: | -----: | ----: | ------------: |
| Air     |      95 ms default |    253 |   80.6 |  167.0 | 349.1 |         660.9 |
| Dell    |      95 ms default |    292 |   66.3 |  252.5 | 437.9 |         756.2 |
| Air     |        50 ms trial |    248 |   80.6 |  118.5 | 232.8 |         480.2 |
| Dell    |        50 ms trial |    269 |   63.2 |  105.2 | 212.1 |         628.4 |

All 32 first actions started within 107.3 ms. The 200 ms cutoff governs admission. On the slowest Dell turn the first action started at 77.5 ms and returned at 287.9 ms. The counter selection returned at 560.2 ms. The first destination image arrived at 756.2 ms. These measurements exclude wireless transport and physical input.

Every turn reached its target. All 1,062 images matched the counter to the visible spread with no white pages. All 32 spread changes had a recording gap at the display’s nominal refresh rate. The shortest visible glitch we can rule out is limited by those gaps. Preview itself responded faster during the shorter-hold runs, so the difference cannot be attributed solely to the timer. The 50 ms trial changed only the isolated receiver. Panel retains 95 ms. Each run restored Continuous Scroll and closed the generated PDF.

##### Installed input recovery and wireless checks on 27 December 2026

The Air was connected to both peers when its local input handler stopped. **Retry input** restored pointer and scroll capture on the previous build. Its log did not distinguish a timeout from an explicit stop. macOS Secure Input remained active, so we left typing and media keys paused.

We installed the signed, notarized build from `42d35394` on the Air alone. Both saved peers reconnected after relaunch. The directions, edges, two enabled Preview options and 200 ms cutoff stayed unchanged. The uncached checks passed lint, type checking and 624 tests (565 Panel, 36 LinkKit, 23 DisplayKit). Tests simulated a successful restart, a repeat timeout within 30 seconds and explicit stops. We did not force a live timeout.

- **Air to mini.** With the Dell to the right of the built-in display, generated motion crossed the Dell’s far-right edge. The installed app reported control of the mini and received its return request at the opposite edge.
- **Second Air to Air.** We sent generated input through Screen Sharing to the second Air. Its installed Panel forwarded input over wireless Link to a disposable window on the first Air. That window recorded ten pointer positions and four scroll sequences from the local Panel process. We excluded runs with mixed input sources or incomplete delivery.

All four signed distances matched. Each axis received +55 points and −71 points, including −16 points of momentum on the negative sweep. None of the four phase sequences matched exactly. The receiver recorded 30 events for 38 generated events. Both momentum tails arrived as one movement and an end event. Each generated sequence took 0.50–0.98 seconds, with uneven timing before Link. This test cannot isolate which stage changed the phases or establish physical trackpad timing. It did not measure Preview refresh coverage.

##### Installed wireless input on 26 December 2026

Two MacBook Airs on macOS 27.2 ran the notarized Developer ID build from `23f07f61` (CDHash `b330a778e76fe576409995c5cba4980191edd5c3`). We created a temporary pairing in Panel with the second Air sending input through its right edge. The receiving Air accepted control and had both Preview options enabled. We verified the Panel process had an established IPv6 connection on Wi-Fi. Pausing only the test pair kept the Mac mini connected. Resuming established a new connection without another key.

The sender reported **Connected** even before it had Accessibility permission. Its Keyboard & Trackpad section identified the missing permission. After approval, it displayed the right-edge instructions. For this check, Screen Sharing carried generated macOS events to the sender. Both installed Panel processes handled the Link session. A separate AppKit test window on the receiver checked event provenance. The installed Panel process delivered pointer movement and a horizontal scroll with begin, a −95-point change and end. We excluded events attributed to the test driver. This did not exercise physical finger detection.

With a generated 28-page PDF fitted in Preview’s Two Pages mode, the test set up page 22 once, then sent alternating ±95-point horizontal swipes. It read the title after each turn. Each of four fresh entries reached its destination (22 → 24 → 22 → 24 → 22). The receiving Panel logged four accepted entries and four returns at the opposite edge. The check restored Continuous Scroll and closed the generated document. The title checks establish the final spread only. They cannot rule out transient counter changes or measure physical input latency.

A second pass kept the pointer on the receiver throughout all four turns. The same sequence reached all four destinations with one entry and one edge return. Across both passes, the installed apps independently logged five entries and five returns. Earlier setup attempts stopped before a reverse swipe when the automation pointer left the test window. The final driver verified that the pointer was over the shared sender before continuing.

These are end-to-end horizontal swipe checks. Screen Sharing sometimes split a sequence of small changes and produced extra end events. We used one change per swipe in the two recorded passes. The checks do not establish continuous finger tracking or a complete keyboard, click or vertical gesture cycle.

We removed the temporary pairing on both Macs and revoked the temporary Accessibility grant for Panel on the sender. The receiver retained its existing Mac mini pairing.

##### Installed keyboard, vertical scrolling and frame checks on 26 December 2026

We repeated the temporary wireless pairing with the same installed build. Screen Sharing delivered generated events to the sending Air. We checked the source process ID of each test event in a dedicated AppKit window on the receiving Air. The installed Panel process delivered a press and release for both `x` and `Shift-X`. Each vertical scroll arrived as a precise begin, change and end, with zero horizontal movement and a single change of −95 or +95 points.

For the frame check, enter through the sender’s right edge, focus the fitted Two Pages test document on the receiver and alternate between 22–23 and 24–25. Keep both Preview options on and use one phased change per gesture. Pass 1 used two down/up pairs followed by two horizontal forward/back pairs. Pass 2 used one horizontal pair followed by three down/up pairs. Stay linked throughout each pass and return through the opposite edge afterwards.

| Pass | ScreenCaptureKit recording      | Completed turns | Samples | Wrong counter | Stale counter | White page |
| ---- | ------------------------------- | --------------: | ------: | ------------: | ------------: | ---------: |
| 1    | Preview alone                   |             8/8 |     536 |            15 |             7 |          0 |
| 1    | Preview with Panel’s transition |             8/8 |     530 |             0 |             0 |          0 |
| 2    | Preview with Panel’s transition |             8/8 |     429 |             0 |             0 |          0 |

Pass 1 recorded the same eight turns twice in parallel. The Preview-only recording excluded Panel’s transition window. Pass 2 used one stream to reduce capture overhead. The frame checker matched saved title crops against 18 reference labels and checked the color patches on both pages. All 959 visible samples agreed with the displayed spread. The gap across each visible page change ranged from 50 to 66.7 ms in pass 1 and 33.3 to 50 ms in pass 2. The longest gap anywhere in either pass was 100 ms. Shorter artifacts can escape detection.

This covers installed event delivery with generated input. Physical finger recognition, continuous tracking and other keyboard layouts remain outside this check. We kept the 200 ms cutoff, restored Continuous Scroll, closed the fixture, removed both test pairings and confirmed Panel was absent from the sender’s Accessibility list after revocation.

##### Refresh coverage on the installed wireless path

On 26 December 2026 the same two installed apps repeated eight turns per pass on the Air’s 60 Hz display. The first two turns were horizontal and the other six were vertical. Each generated contact had one 95-point change. The test used Screen Sharing to supply input to the sender. Both Preview options stayed on, and the release cutoff remained 200 ms.

| Pass | Recording change                                                       | Images | Idle updates | Intervals over budget | Longest update interval | Final counter captured |
| ---- | ---------------------------------------------------------------------- | -----: | -----------: | --------------------: | ----------------------: | ---------------------: |
| J    | Keep explicit ScreenCaptureKit idle timestamps                         |    436 |           49 |                   415 |                116.7 ms |                    8/8 |
| K    | Drive the sampling marker with a display link                          |    344 |           38 |                   324 |                  100 ms |                    8/8 |
| L    | Generate events in the recorder and move app polling outside each turn |    225 |           17 |                   187 |                   50 ms |                    7/8 |
| M    | Reduce the fixture to 880 × 635 points and observe longer              |    439 |           44 |                   370 |                   50 ms |                    8/8 |

Each pass failed the strict 60 Hz check. Recording durations varied, so counts of gaps alone cannot compare the runs. In pass L the first recording ended before the counter settled. The separate accessibility check saw the intended destination. In pass J, turn 5 showed 25 on the 24–25 spread in five visible images spanning 150 ms before the counter reached 24. None of the 1,444 captured images showed a white page. Missing refreshes leave the visual result inconclusive.

A separate AppKit test on the sender saw all four generated 95-point scrolls with one begin and end each. Repeating a nine-change gesture through the round trip produced mixed event sources on the Air. Exclude those trials from gesture fidelity claims. Physical contact recognition remains untested. The pairing stayed saved after the temporary sender permission was revoked.

##### Batched lift and transfer checks on 26 December 2026

A scroll change and its lift can arrive before Preview finishes resolving the page layout. The receiver now checks for an eligible prepared frame at that point. The 145 ms capture budget and 200 ms cutoff after lift still apply.

We compiled the receiver from `727257b9` into a local harness on the Air, using both its built-in screen and a Dell SE2726D. Preview opened a generated 28-page PDF in Two Pages and restored Continuous Scroll afterward. With both transition options enabled, we alternated 22 → 24 and 24 → 22 on both axes. Each pass started with four generated, seven-change swipes at 10 ms intervals and ended with four swipes batched through lift. We checked page colors, white areas and title crops in the same composite samples.

| Sampling marker      | Correct destinations | Images | Idle updates | Intervals over budget | Longest update interval |
| -------------------- | -------------------: | -----: | -----------: | --------------------: | ----------------------: |
| Air, display link    |                  8/8 |    399 |           42 |                   349 |                66.67 ms |
| Air, Core Animation  |                  8/8 |    421 |            2 |                   371 |                   50 ms |
| Dell, Core Animation |                  8/8 |    446 |          295 |                   564 |                34.73 ms |

No sampled image had a wrong, early or stale label, mixed pages or a white page. All three captures **failed** the common 60 Hz coverage test. The Dell reported a maximum of 144 Hz. The Air reported Low Power Mode enabled. We left it unchanged and did not establish causation. These were local receiver tests using generated packets. They do not cover physical input or the installed wireless path.

For a separate wireless test, both installed copies of Panel showed the existing pair as connected. The sender on the second Air also showed input paused. The first Air sent a 131,093-byte generated text file to the second through the device picker. We checked the name and 128 KB size before accepting. The first Air showed **Delivered** and the second showed **Ready on this Mac** after the receiver validated the transfer digest. We discarded the received test item in Panel and returned the sender to **This Mac**. This did not test saving to disk or sending in the reverse direction.

An 80-packet ICMP check between the Airs had no loss, with a 5.306 ms minimum, 45.070 ms average and 255.247 ms maximum round trip. These are network timings only. The separate encrypted loopback regression interleaves drag, key, reversal, momentum and return events with a multi-chunk file and verifies their order and the received bytes.

##### Wireless follow-up after the address changed

The same saved device was connected again after its Wi-Fi address changed. The second Air sent generated input via the installed Panel pair. Enabling Panel’s temporary Accessibility grant and choosing **Retry input** activated sending. The receiver identified the installed Panel process as the source of pointer movement and both press and release for `x` and `Shift-X`. The opposite edge returned control.

An early scroll test mixed events from the driver and Panel. In the repeat, the app received both vertical ±95-point contacts with begin, change and end from Panel. On the horizontal pass, the app received −60 points, an end, then another −35 points, followed by a full momentum sequence totaling −28 points. The total distance survived, but the arrival order was wrong. Screen Sharing also transforms generated scroll input, so this result does not isolate the cause. A separate attempt to deliver a drag to the test window produced no button or drag events. Physical gestures and drag behavior remain unverified.

The installed receiver still used the earlier signed build. The test captured the generated Preview window, Panel and the sampling marker. The recorded wireless pass used two horizontal and six vertical generated swipes with one 95-point change per contact. All eight reached the intended spread with no sampled white pages or counter errors. The 357 images and 14 explicit idle updates contained 348 intervals over the 60 Hz budget. The longest update interval was 66.66 ms. This recording fails the refresh check and cannot establish the absence of flicker.

Afterward we verified Continuous Scroll, closed the generated document, revoked Panel’s temporary Accessibility approval on the sender and confirmed the pair still showed **Connected**. The saved connection supports file transfer independently of the permission for sending input.

##### Late motion and installed update on 26 December 2026

A replay of the wireless trace exposed two receiver problems. An extra −35 points after lift could reach Preview ahead of the buffered pan or bounce a fitted spread. In a slow replay, the first −60 points took 280 ms and the page stayed on 22. The last −35 points would have taken the swipe past the full turn threshold.

- `1de5009e` places delayed motion before a buffered lift and momentum. Quartz events get their timestamps when posted. A pan that AppKit has already received cannot be reordered.
- `50f1255b` lets a fitted Two Pages spread use one final change in the original direction after a deliberate approach. It must meet the full threshold. The first lift still sets the strict 200 ms cutoff. Cancellation, reversal, momentum, a new contact or loss of focus disqualifies recovery. The receiver rechecks the original document, visible pages and viewport before requesting a change.

Both Airs ran the notarized update from `50f1255b`, with CDHash `9759cb3eb8efbc36fd94c901d930e34d93384ef1`. The Air sent the 4,818,452-byte ZIP to VEZHAM-1021 using the previous installed pair. Panel reported delivery. After saving it on the second Mac, we verified the same SHA-256 on both ends, the app signature and Gatekeeper acceptance. Both updated copies reconnected with the saved pairing. This exercised file transfer and saving in one direction using the previous version.

We used a generated PDF in Two Pages with both transition options enabled. The Air and Dell local replays injected packets directly into the receiver. In the wireless checks Screen Sharing supplied generated input on VEZHAM-1021 and both installed copies of Panel handled the handoff. The counter alternated between 22 and 24 on horizontal and vertical swipes.

| Run                           | Expected destinations reached | Images | Idle updates | Intervals over budget | Turns with a gap at counter change |
| ----------------------------- | ----------------------------: | -----: | -----------: | --------------------: | ---------------------------------: |
| Air receiver, late change     |                           8/8 |    394 |            3 |                   346 |                                  8 |
| Dell receiver, late change    |                           8/8 |    498 |          129 |                   394 |                                  8 |
| Wireless, one 95-point change |                           8/8 |    370 |           14 |                   357 |                                  8 |
| Wireless, slower first pass   |                 4/4 attempted |    278 |           90 |                   129 |                                  2 |
| Wireless, slower repeat       |                           8/8 |    547 |          203 |                   264 |                                  6 |

The slower input requested a 235 ms pause between changes of 60 and 35 points. The first pass stopped before the fifth swipe. Panel logged a return at the edge and stayed connected. No sampled image showed a white page, mixed pages or a wrong counter. **All five runs failed 60 Hz coverage.** In 16 of 20 wireless turns, an update was missing between the last image of the starting counter and the first image of the destination. The longest wireless update interval was 50 ms. One slow trial first showed the expected label 1.8 seconds into its recording. That timing includes the driver, input, Preview and capture.

The blank test window received movement and both press and release of `x` and `Shift-X` from the updated Air process. A scroll-only trace showed a change after an end and repeated momentum starts before AppKit delivery. The window also received some boundaries from the driver. This cannot establish faithful wireless scroll or momentum delivery. A separate encrypted loopback test on the earlier local receiver delivered a click, drag and release and preserved all 95 points of movement and 28 points of momentum in ten ordered trials. Physical input, wireless drag and a comparable Universal Control measurement remain open.

We restored Continuous Scroll, closed the generated document and revoked Panel’s temporary Accessibility grant on VEZHAM-1021. Its menu showed **Connected** and **Input paused**. The saved pairing remains available.

##### Duplicate lifts and wireless retest on 26 December 2026

A captured sequence contained an empty lift, the final movement and another empty lift. The second lift could reach AppKit before a buffered Preview pan or clear the state needed to complete a short spread swipe. `b5435590` ignores a repeated empty lift for the same contact. A new contact keeps its own boundaries. The original release time still applies, including rejection at exactly 200 ms.

After a lift has reached AppKit, `7a8f1915` delivers late movement as standalone pixel deltas. It preserves movement in repeated momentum starts and drops redundant empty markers. The test window received one lift and a single momentum stream when replaying the earlier malformed trace at 32 ms, 8 ms and in a burst over encrypted loopback. The three clean controls kept their original boundaries, 95 points of movement and 28 points of momentum.

Both Macs ran the notarized Developer ID build `b5435590` with CDHash `5c6e9f3ce11f0a3c2c37f1f40803d454b9dc2f02`. The 4.6 MB archive arrived over Link with identical SHA-256 on both Macs. The second Air launched from its user Applications folder. The saved pair reconnected after relaunch.

Each wireless pass used generated input in the VEZHAM-1021 Screen Sharing session and the installed receiver on the Air. Four horizontal and four vertical turns alternated pages 22 and 24 in Two Pages. The split input used 60 and 35 points with a requested 235 ms pause. The single input used 95 points. A small Metal marker kept the cropped display stream updating independently of Preview's content. The checker used ScreenCaptureKit display timestamps, both page probes and the original counter crops. No samples were interpolated.

| Pass           | Turns landed | Images | Idle | Gaps over 60 Hz budget | Changes spanning a gap |
| -------------- | -----------: | -----: | ---: | ---------------------: | ---------------------: |
| Split          |          8/8 |    909 |    5 |                     92 |                      2 |
| Single         |          8/8 |    795 |    3 |                     80 |                      2 |
| Split, repeat  |          8/8 |    987 |    0 |                     17 |                      0 |
| Single, repeat |          8/8 |    866 |    0 |                     12 |                      0 |

No sampled image showed an incorrect, early or stale counter, mismatched pages or a white flash. The user reported interacting during the first runs. The repeat had continuous coverage across all 16 counter changes. The full timelines still failed the strict 60 Hz check, with intervals up to 33.33 ms. The difference cannot be attributed to user interaction alone.

In a separate local replay with duplicate lifts, the Air passed all eight turns at 60 Hz with 685 images and no gaps. The Dell had 817 images and 55 gaps at the same threshold, none spanning a counter change. At its native 144 Hz the Dell had 771 gaps including all eight changes. A second Dell test with a Metal display link had two changes spanning a gap at 60 Hz.

Pointer entry, opposite-edge return and X and Shift-X press and release came from the installed receiver. A blank test window also confirmed button-down and release. During drag, the driver could receive motion locally. The scroll trace had one momentum start and end, but the observed deltas differed between the generated sequence, receiver events and AppKit. Wireless drag, momentum fidelity, physical finger recognition and comparative Universal Control latency remain unverified.

Continuous Scroll was restored and the generated PDF and VEZHAM-1021 test sharing window closed. Panel remained connected. The user opted to keep Panel's Accessibility grant on the second Air.

##### Reverse input and repeated lifts on 26 December 2026

**Installed wireless test.** Both Airs ran `b5435590`. The Air sent a 23,940-byte plain text file through Panel to VEZHAM-1021. The receiver accepted it, saved it in the temporary folder and opened the numbered rows in TextEdit. We selected Full left on the Air before enabling the temporary direction. The mini kept Full right. Screen Sharing observed the second Air from the Dell and stayed out of focus during input.

Generated Quartz input entered via the Air’s left edge and returned through the opposite edge on VEZHAM-1021. Dragging selected a longer span on row 9 than a click and five Shift–Right presses. The two selection captures were distinct. We closed the file, restored both directions and the inactive lower-right assignment, selected This Mac on both Airs and closed the test sharing window. The saved connection and Accessibility permission stayed enabled.

**Scroll measurements.** Each of two continuous sessions contained eight generated scrolls with alternating directions, four including momentum. A listen-only observer counted 72 tagged events at the sender in each session. Signed vertical deltas summed to zero. We requested spacing of 32 ms and 8 ms. The text moved in both directions. Its final visible row varied. These observations do not establish every receiver delta, physical finger tracking or a latency comparison with Universal Control.

The same generated sequences in a local AppKit scroll view produced different visual distances even without Link. At the 32 ms spacing, the four momentum sequences moved 197–200.5 points with the default event source and 197–199 points with the private event source used by the receiver. The largest paired difference was 2 points. At 8 ms, AppKit sometimes combined adjacent events, and the visual distances varied more. We kept the existing scale.

**Local receiver tests.** The tests for `51d0854d` reproduced an extra momentum ending and a repeated lift carrying motion that could get ahead of a queued pan. A lift with motion now follows the same ordering as a late change. A pan that reached AppKit keeps the remaining motion as standalone pixels. A fitted spread keeps its original deadline of less than 200 ms after lift. Late momentum cannot reopen an ended stream.

The local harness used the updated receiver with a generated Two Pages PDF. Each run alternated 22 → 24 and 24 → 22, with four horizontal and four vertical inputs. All completed trials reached the requested destination with no white page, early or stale label, or incorrect counter in the sampled images. The last two rows describe the same eight turns, observed independently. The gap threshold is 60 Hz with a 0.25 ms tolerance.

| Run                                                         | Images | Idle updates | Intervals over budget | Turns with a gap at the counter change |
| ----------------------------------------------------------- | -----: | -----------: | --------------------: | -------------------------------------: |
| Air                                                         |    529 |          112 |                    35 |                                    3/8 |
| Dell                                                        |    637 |            4 |                   345 |                                    4/8 |
| Air, two streams with matching samples at shared timestamps |    379 |          238 |                    67 |                                    3/8 |
| Dell, independent stream A                                  |    495 |          253 |                   257 |                                    4/8 |
| Dell, independent stream B                                  |    495 |          393 |                   179 |                                    2/8 |

The first attempt to merge two Dell streams stopped when their samples disagreed at one timestamp. We excluded that incomplete run and restored Continuous Scroll. In the independent repeat the 495 images at matching times agreed, but idle update coverage differed. The first Dell run at its native 144 Hz had 629 gaps, including all eight counter changes. None of these runs proves uninterrupted coverage. Each completed run restored Continuous Scroll and closed the test PDF.

##### Installed input from the Air to VEZHAM-1021 on 28 December 2026

The Air ran `dac190ea` (CDHash prefix `94712777`). The second Air used its existing installation (CDHash prefix `5c6e9f3c`). A disposable AppKit window on the second Air counted events delivered to that window from its running Panel process. Generated Quartz input started in a separate window on the Air. The temporary sender used the full left edge. The mini retained the full right edge. Screen Sharing stayed out of focus during input.

| Requested spacing | Keyboard and modifier events | Scroll events at receiver |  Drag | Sender parked |
| ----------------- | ---------------------------: | ------------------------: | ----: | ------------: |
| 45 ms             |                        12/12 |                     28/28 | 80 pt |         11/11 |
| 8 ms              |                        12/12 |                     27/28 | 80 pt |         11/11 |

Both runs moved 720 points left, reversed 90 points and delivered mouse down, two drag updates and mouse up. X, Shift-X, Escape and Command-Left arrived with the expected press, release and modifier transitions. In each direction, contact moved 35 points and momentum moved another 10. All four contact and momentum sequences ended with zero movement and the expected phases. At 8 ms the rightward 27 and 8 point changes arrived as one 35 point change. The entire path can coalesce events, so compare signed travel and phases separately from event counts.

A second fixture recorded the values of all 12 gesture events. Rotation and magnification each began, changed by +0.125 and −0.125 and ended. Four discrete swipes had the expected unit deltas on both axes in both directions. No shortcut produced these gestures. These tests verify generated events through the installed controller and receiver. They cannot establish physical finger recognition, system gesture animation or a Universal Control comparison.

**Delivery time.** The Air sent 220 four-point leftward moves per run. We timed from immediately before constructing and posting each movement on the Air to its position reaching the receiving app’s local event monitor. The clocks used system uptime in nanoseconds. The remote fixture reported positions separately over UDP. We matched unique positions through the first arrival at x = 547 and excluded return travel. Both runs reached that point in order, and the sender stayed parked for all 440 checks. Returning through the receiver’s right edge restored local control.

| Requested spacing | Positions matched | Clock probes |  Median |     p95 |      Max | Clock offset uncertainty |
| ----------------- | ----------------: | -----------: | ------: | ------: | -------: | -----------------------: |
| 16 ms             |               184 |          190 | 12.4 ms | 32.2 ms | 108.3 ms |                  ±2.6 ms |
| 8 ms              |                97 |          163 | 12.1 ms | 41.9 ms | 123.7 ms |                  ±2.3 ms |

For each probe, the receiver timestamp fell between the Air’s request and response times after applying the clock offset. We used the midpoint of the intersection of these offset ranges, assuming a constant offset during each short run. The uncertainty column rounds the half-width up. Three matched positions at 16 ms spacing and two at 8 ms exceeded 50 ms even at the lower bound. Two of 190 reported motion events in the first run lacked a UDP observation. In the second run all 101 were observed. These totals include entry and return. Unobserved intermediate positions cannot be assigned latency. The measurements exclude physical touch and presentation. Spikes remain.

When Screen Sharing itself drove the opposite direction, the receiver also observed compensating movements. The virtual pointer could reach the edge without pushing beyond it. Pausing and resuming just that pair released the handoff. After the reverse tests we restored the original sender and receiver switches, the inactive lower-right assignment, the mini’s full right edge and the local device picker. Both saved connections returned.

##### Installed transfer from the Air to VEZHAM-1021 on 28 December 2026

With the original input routes restored, we used **Send File** in the same two installed apps. The receiver showed the generated filename, the sending Mac and the matching size. Declining the offer produced **Transfer cancelled** on the sender. We dismissed that result and offered the same file again without reconnecting.

Accepting the second offer delivered 77,824 bytes across ten chunks, including a 4 KiB final chunk. Panel showed **Ready on this Mac** on the receiver and **Delivered** on the sender. The protocol checks the digest before the final acknowledgement. We discarded the verified copy in memory. Neither test used the clipboard or saved the file on the receiver. The tests cover the two menu flows over the saved connection. They do not exercise dragging into Finder or writing to disk.

##### Native transfer and drop checks on 28 December 2026

Two temporary processes used Panel’s LinkShare, SharedItem and SharedDrag sources and LinkKit over local Wi-Fi. The Air and VEZHAM-1021 each declined a generated file, then accepted the retry, UTF-8 text, a PNG and an empty file. Both endpoints confirmed all ten results on the same connection. Each sender waited for review before offering the item. Text and pixel checks used private pasteboards.

Both receivers preserved existing files on collision and saved the retry with matching bytes, mode 0600 and quarantine metadata. The file writer and the text and image providers refused requests after the receiver cleared the transfer.

On the Air, a generated pointer drag took the 98,317-byte file sent by VEZHAM-1021 through Panel’s drag source into an AppKit test window. The destination requested the file during the drop and verified its contents and metadata. The frontmost app stayed the same. The pointer returned within half a point. This exercised a native file promise in the temporary receiver. A physical drag from the installed app into Finder remains unverified.

##### Pointer retest with both Airs idle on 28 December 2026

The installed apps repeated two runs of 220 generated moves from the Air to VEZHAM-1021. The sender stayed parked at all 440 checks. Neither side reported outside movement, the keyboard stayed idle and the receiving window kept focus. Both runs reached x = 547 in order and returned control. Of the receiver’s 186 and 95 motion events including entry and return, the observer received 185 and 95.

| Requested spacing | Matched positions | Clock probes |  Median |     p95 |      Max | Offset uncertainty |
| ----------------- | ----------------: | -----------: | ------: | ------: | -------: | -----------------: |
| 16 ms             |               181 |          164 | 14.0 ms | 45.3 ms | 111.6 ms |            ±2.7 ms |
| 8 ms              |                91 |          130 | 13.6 ms | 56.7 ms | 102.5 ms |            ±2.4 ms |

Eleven matched positions took over 50 ms even at the lower clock bound. For ten of them the UDP probe starting closest to the input overlapped its delivery interval and took 49.4–131.9 ms round trip. Three positions shared a probe. The spikes recur without user movement. These measurements include scheduling and socket delays and cannot isolate Wi-Fi or establish physical input-to-display latency. The test restored both direction switches and the original routes.

##### Universal Control comparison on 26 December 2026

The receiving Air had all three Universal Control settings on. Initially the other Air appeared only in the mirroring section. After temporarily enabling its main Universal Control switch, it appeared under **Link keyboard and mouse to** and in Arrange to the right of the Dell. Panel’s temporary sender permission had already been revoked.

Two process-directed movement attempts produced no events in a dedicated receiving window before focus changed. A repeat with three generated Quartz movement sequences through Screen Sharing also produced no movement in that window. The test required a received movement before sending a scroll. No comparable page turn or latency measurement was obtained. These results cannot predict physical trackpad performance. We restored the second Air’s original switch states, verified that its native display tile disappeared and confirmed that Panel’s saved connection remained active.

##### First refresh on 26 December 2026

The first wireless pass below showed 18, briefly returned to 16, then settled on 18. In `23f07f61`, Panel flushes the AppKit cover transaction before Preview gets the page request. A newly displayed cover can use up to one estimated refresh interval from the remaining capture budget. A cover staged earlier uses only the remainder of that interval. After the wait, the receiver rechecks the generation, active app, cancellation and release deadline. A request at 200 ms is still rejected.

Both MacBook Airs ran the notarized Developer ID build with CDHash `b330a778e76fe576409995c5cba4980191edd5c3`. We repeated the per-packet focus checks over a temporary authenticated Wi-Fi link, this time using IPv6. The generated input reached a separate instrumented receiver using the release LinkKit. The sender generated phased scroll events in memory. Both Preview options were on. The recorded document returned to Continuous Scroll and closed.

| Air recording   | Turns completed | Samples | Turns with counter errors | White frames | Latest request after lift |
| --------------- | --------------: | ------: | ------------------------: | -----------: | ------------------------: |
| Before, visible |           16/16 |     428 |                         1 |            0 |                  109.5 ms |
| After, visible  |           16/16 |     433 |                         0 |            0 |                  198.1 ms |

The repeat included 16 → 18, 22 → 24 and four returns from Finder. No visible sample returned to the starting spread after reaching the destination. Preview alone still showed intermediate counters. The maximum sampling gap was 66.7 ms. The two runs used different network routes and had different scheduling delays, so request times are observations only.

The network changed before we could establish a temporary pairing between the installed apps. The installed sender’s event tap, edge handoff, saved connection, receiving app and physical trackpad remain unverified together.

##### Wireless Preview checks on 26 December 2026

We installed and relaunched the notarized Developer ID build from `97358f6e` on the Air. The last receiver change was `05cbe601`. The signature and stapled ticket validated after installation. Both Preview options stayed enabled.

A second MacBook Air generated phased horizontal scroll events in memory and sent them over an authenticated, temporary LinkKit connection on Wi-Fi. A separate instrumented receiver on the updated Air used the release LinkKit and Panel’s Preview logic. Each run turned eight spreads forward and eight back, with four returns from Finder. The PDF was fitted in Two Pages. The Dell was attached to the receiving Air.

| Visible recording | Turns completed | Samples | Turns with flicker | White frames | Latest request after lift |
| ----------------- | --------------: | ------: | -----------------: | -----------: | ------------------------: |
| Air, first pass   |           16/16 |     428 |                  1 |            0 |                  109.5 ms |
| Air, repeat       |           16/16 |     431 |                  0 |            0 |                  112.6 ms |
| Dell SE2726D      |           16/16 |     537 |                  0 |            0 |                   96.2 ms |

On the first 16 → 18 turn the title lagged for one sample, showed 19, then reached 18. The old spread and title returned for four samples before settling on 18. The first harness checked the focused window on every packet. The other runs moved those checks to swipe boundaries and continued checking app activation. The repeat did not establish the cause of the flicker. All three 22 → 24 turns were clean in the visible recordings.

The longest gaps between visible samples were 66.7 ms on the Air and 55.6 ms on the Dell. Shorter artifacts can go undetected. The 200 ms cutoff applies to the receiver requesting a page after lift. These timings exclude physical gesture recognition and do not measure end-to-end latency. The tests bypassed edge entry, saved pairing and the installed app’s input path. We verified Continuous Scroll separately after the Dell run and closed the generated document.

##### Release deadline on the Air and Dell

In a vertical run with `e2a8b1cd`, the Dell stayed on 22. The transition was ready 237 ms after lift and Link rejected the request. With `823c2a22`, Link checked 22 → 24 at 1.4 ms, 14 → 16 at 26 ms and 15 → 13 at 18 ms after lift. Preview briefly showed 25 in its own title. The combined recording held 22 until both page colors and the title matched 24 at 778 ms from the first sample. The cutoff applies to requesting the turn. Rendering may take longer.

We replayed generated Link packets against the same fitted Two Pages test document in a separate receiver process on the Air, with the SE2726D attached. Both Preview options were enabled. Each initial check verified a ready frame before moving the pointer. The sequential runs used eight forward and eight backward swipes without an intentional pointer dwell. The return runs count each outward and return leg separately.

| Display | Horizontal turns | Vertical turns | Outward and return legs | Visible samples | Misses | Wrong or stale counter | White frames |
| ------- | ---------------: | -------------: | ----------------------: | --------------: | -----: | ---------------------: | -----------: |
| Air     |               16 |             16 |                      16 |             967 |      0 |                      0 |            0 |
| Dell    |               16 |             16 |                      16 |           1,069 |      0 |                      0 |            0 |

Both displays passed the first and last page checks, zoomed panning and restoration of the original view. The longest visible sample gaps were 83.3 ms on the Air and 62.5 ms on the Dell. The captures cannot exclude flashes between samples. These checks cover the local receiver with a ready frame. They exclude physical trackpad timing and network transit.

A separate Dell horizontal run lost foreground focus twice. Link declined 12 → 14. Two turns showed temporary counter mismatches after focus changed, with seven wrong and two stale samples. No white frames were detected in that run. Link still discards late requests and stops holding the old image on loss of focus.

A diagnostic build on the Dell suppressed new stream frames after the second turn. The receiver refilled the empty slot through ScreenCaptureKit and read the new image for the next turn. In the unoptimized build, 14 of 16 turns reached their destination. Two later checks finished at 251 and 292 ms after lift, so Link rejected those requests. None of the 387 visible samples showed a wrong or stale counter or white pages. The optimized stress run lost focus before its first swipe and supplied no comparison. These diagnostic runs are excluded from the table.

##### Immediate swipes on 25 December 2026

On the Air’s Retina display, the receiver prepared the front window with both options enabled in the test process. We replayed generated Link scroll packets against a 28-page test PDF in Preview on macOS 27.2. Each swipe began immediately after pointer movement over the document, without a dwell or advance contact packet. Two turns followed 2.5 seconds of inactivity. These measurements start after Preview was already eligible and the stream had started. Opening Preview and swiping before the first frame arrives remains a separate case.

| Test                       | Recording     | Samples | Wrong number | Stale number | White pages | Median time to matching pages and title |
| -------------------------- | ------------- | ------: | -----------: | -----------: | ----------: | --------------------------------------: |
| 16 turns                   | Preview alone |     315 |           20 |           13 |           0 |                                  292 ms |
| 16 turns                   | Visible       |     323 |            0 |            0 |           0 |                                  458 ms |
| 16 outward and return legs | Preview alone |     285 |            8 |           13 |           0 |                                  192 ms |
| 16 outward and return legs | Visible       |     285 |            0 |            0 |           0 |                                  283 ms |

The 22 → 24 recording showed 25 in Preview’s own title at 267 ms. The receiver held 22 and showed 24 at 517 ms. Each stream uses its own first sample as time zero. The longest sampling gap was 66.7 ms. The recordings measure local receiver behavior and cannot exclude changes between samples.

Four reversals and four cancellations restored the original selection on pages 22 through 25. Outward swipes on pages 1 and 28 stayed put. After zooming in, both 105-point pans passed through without a turn or a transition. The capture stopped on zoom and on receiver withdrawal. The test restored Zoom to Fit and Continuous Scroll and closed its own document. The Dell was disconnected during this run. We repeated both axes after reconnecting it later that day.

##### Vertical turns on 25 December 2026

We repeated the same sequence on Retina with vertical Link packets using receiver `74dcc35e`. We removed the test harness’s image readiness check before contact. All 16 turns reached the intended selection. All four reversals and four cancellations returned to their original page. We checked both boundaries and confirmed that the receiver forwarded both vertical pans on a zoomed page without a discrete swipe.

| Test                       | Recording     | Samples | Wrong number | Stale number | White pages | Median time to matching pages and title |
| -------------------------- | ------------- | ------: | -----------: | -----------: | ----------: | --------------------------------------: |
| 16 turns                   | Preview alone |     309 |           13 |           18 |           0 |                                  250 ms |
| 16 turns                   | Visible       |     313 |            0 |            0 |           0 |                                  383 ms |
| 16 outward and return legs | Preview alone |     284 |            9 |           13 |           0 |                                  208 ms |
| 16 outward and return legs | Visible       |     285 |            0 |            0 |           0 |                                  333 ms |

On 22 → 24, Preview’s own title showed 25 at 367 ms. The visible title changed directly from 22 to 24 at 600 ms. The longest sampling gap was 66.7 ms. The horizontal and vertical recordings together contain 1,206 visible samples.

A separate receiver check used the generated PDF without sending gesture packets. Zooming past the viewport cleared the stream and frame. Restoring Zoom to Fit prepared a new frame. Opting out, pausing the receiver and withdrawing input availability during startup also cleared the prepared state. The test used temporary preferences and simulated receiver availability. It left the Mac unlocked and restored Continuous Scroll.

##### Dell verification of the prepared frame

With the SE2726D connected to the Air at 2560 × 1440 without mirroring, we used the same `74dcc35e` receiver, generated document and pointer movement sequence. Each recording below includes 16 legs. The longest gap between measured samples was 76.4 ms. The prepared runs on the Dell and Retina together contain 2,654 visible samples. The separate capture reset test below is excluded from that total.

| Axis and gesture             | Recording     | Samples | Wrong number | Stale number | White pages | Median time to matching pages and title |
| ---------------------------- | ------------- | ------: | -----------: | -----------: | ----------: | --------------------------------------: |
| Horizontal turns             | Preview alone |     382 |           19 |           11 |           0 |                                  323 ms |
| Horizontal turns             | Visible       |     391 |            0 |            0 |           0 |                                  452 ms |
| Horizontal holds and returns | Preview alone |     327 |            8 |           10 |           0 |                                  215 ms |
| Horizontal holds and returns | Visible       |     330 |            0 |            0 |           0 |                                  361 ms |
| Vertical turns               | Preview alone |     398 |           24 |           15 |           0 |                                  465 ms |
| Vertical turns               | Visible       |     401 |            0 |            0 |           0 |                                  656 ms |
| Vertical holds and returns   | Preview alone |     321 |           12 |           12 |           0 |                                  250 ms |
| Vertical holds and returns   | Visible       |     326 |            0 |            0 |           0 |                                  372 ms |

The 22 → 24 turns showed only 22 and 24 on the receiving display. Preview alone briefly showed 25 on each axis. The slowest visible vertical turn took 889 ms from its first sample. All four reversals and four cancellations per axis restored their starting selection. Both axes stopped at pages 1 and 28. Zoomed pans in either direction reached the receiver’s scroll path on page 22 without a turn or transition. After each recording the test restored the original view mode and closed its document.

##### Swipe immediately after a capture reset

We repeated the vertical sequence on Retina with receiver `74dcc35e`, calling `PreviewPageTurn.cancel()` before each trial. The test confirmed the receiver had discarded its stream and image before all 16 turns. This isolates loss of preparation while keeping the generated Preview window open. It does not measure how often a reset occurs in normal use.

- All 15 turns that started immediately showed a temporary mismatch. Across 294 visible samples, 20 showed the adjacent number and nine kept the old number after the pages changed. On 22 → 24 the title showed 25 at 200 ms and settled on 24 at 317 ms.
- The direction change required positioning the selection on 27 and waiting 450 ms before swiping back to 25. This was the only turn with a visible transition when the handler returned. All 24 samples matched.
- All 16 turns ended on the intended page, with no white samples. The maximum sample gap was 66.7 ms. Preview returned to Continuous Scroll and the generated document closed.

The attached Dell repeated the same 16 resets with the same receiver. The 15 immediate turns showed 21 adjacent numbers and ten stale titles across 348 visible samples. On 22 → 24, the old title remained at 347 ms, the title showed 25 at 389 ms and it settled on 24 at 528 ms. All 24 samples of the 27 → 25 turn with setup matched. All 16 turns ended on the intended page with no white samples. The longest sampling gap was 55.6 ms. The test restored Continuous Scroll and closed the generated document.

Keep the 200 ms expiry for starting a turn after release, including the first swipe after reconnecting. If no frame is ready, the ordinary Preview action can briefly expose the old or adjacent number. The deadline applies to accepting input. Preview can finish drawing later. Report immediate starts separately from prepared turns and check focus, reversal and window identity before requesting a page.

##### Paired window checks on 24 December 2026

With receiver `2f982fe`, we replayed eight forward and eight backward swipes per display on the Air using the same generated 28-page document. Each trial sent a 150 ms early contact interval, five 19-point changes and lift. Two simultaneous streams sampled Preview alone and Preview with the transition. We compared each toolbar crop to settled number references and checked both page interiors and their order. The checker required the entire 16-turn sequence for each recording.

| Display      | Recording     | Samples | Wrong number | Stale number | White pages | Median time to matching pages and title |
| ------------ | ------------- | ------: | -----------: | -----------: | ----------: | --------------------------------------: |
| Retina       | Preview alone |     379 |           21 |           10 |           0 |                                  458 ms |
| Retina       | Visible       |     379 |            0 |            0 |           0 |                                  575 ms |
| Dell SE2726D | Preview alone |     560 |           23 |           13 |           0 |                                  424 ms |
| Dell SE2726D | Visible       |     567 |            0 |            0 |           0 |                                  545 ms |

All turns ended on the selected destination. On 22 → 24, Preview alone still showed 25 on both displays. The visible samples moved from 22 directly to 24, with both page colors changing together. Neither visible recording showed an early label, mixed pages or a missing destination. The largest sample gaps were 66.7 ms on Retina and 62.5 ms on Dell. Timings start at the first recorded sample, including early contact, and measure local generated input. Neither the physical trackpad nor the network was timed.

The first prototype exposed five incorrect frames and two white samples on the Dell when its 650 ms hold expired. An earlier immediate start on Retina without the early signal or pointer dwell exposed two wrong-number frames on the first swipe. Runs interrupted by focus loss were excluded from the paired results. These checks establish the behavior of captured samples with a prepared transition.

In a separate series on each display, four held swipes were reversed and four were cancelled. For each set we started on 22, 23, 24 and 25. All 16 gestures across the two displays restored the selected page. All 279 visible samples on Retina and 354 on Dell passed the same counter and page checks, including each outward and return leg. Swiping past 1 or 28 stopped at that boundary. After zooming in on page 22, the receiver forwarded both 105-point pans with their start and end events, without a discrete turn or a transition. The harness observed the forwarded events at the receiver. We restored Zoom to Fit and Continuous Scroll and closed the generated document.

##### Wireless Preview checks with VEZHAM-1021 on 28 December 2026

VEZHAM-1021 sent generated scroll packets to the Air through temporary LinkKit connections built from `b67089d0`. Each run alternated 22 → 24 → 22 in a generated Two Pages PDF. We repeated next, previous, down and up twice. Each contact moved 41, 33 and 21 points before lift, followed by momentum of 13 and 7 points and a terminal packet. The receiver checked the sequence and signed motion, allowing LinkKit to combine adjacent changes. It used Panel’s Preview receiver with both transition options enabled in the test process and the original 200 ms lift cutoff.

| Connection and recorder setup                      | Turns | Images | Gaps at 60 Hz | Spread changes with gaps |
| -------------------------------------------------- | ----: | -----: | ------------: | -----------------------: |
| LAN, animated marker                               |   8/8 |    267 |            49 |                        0 |
| LAN, timed marker                                  |   8/8 |    266 |            39 |                        1 |
| LAN, timed marker with experimental 60 Hz receiver |   8/8 |    248 |            39 |                        0 |
| LAN, separate marker process                       |   8/8 |    272 |            47 |                        1 |
| LAN, two recorders, second stream                  |   8/8 |    260 |            66 |                        3 |
| Direct Wi-Fi, observer requesting 60 Hz            |   8/8 |    256 |           117 |                        3 |
| Direct Wi-Fi, animated marker                      |   8/8 |    248 |            93 |                        3 |

All 1,817 images matched the visible spread and counter. Neither sampled page patch flashed white. **Every run failed continuous 60 Hz coverage.** Eleven of the 56 spread changes spanned a gap. These samples cannot exclude a short flash. We excluded two starts that ended before the first turn after loss of focus or a missing marker.

At the first spread change, none of the 56 turns had complete images on adjacent 60 Hz refreshes. In 45 turns, ScreenCaptureKit explicitly reported an idle refresh between the two images. In the other 11, at least one refresh was missing. An idle refresh reports no change but supplies no new pixels. The checker counts a transition with both idle and missing updates once under missing refreshes.

The two simultaneous recorders agreed on the title crop and both page measurements at all 258 shared image timestamps. Combining genuine display timestamps still left 66 gaps. We counted only the second stream in the table. We did not interpolate, substitute repeats or treat an idle callback as an image. Changing the receiver request from 30 to 60 Hz left 39 gaps in both timed-marker trials, so we kept the existing receiver setting.

This measured generated network input through the receiver and real Preview rendering on the built-in display. It excludes physical touch, the installed sender’s event tap and Universal Control. The test restored Continuous Scroll and the original window bounds, closed the fixture and left both saved connections intact.

##### Preview retest with both Airs idle on 28 December 2026

VEZHAM-1021 generated wireless LinkKit input for the Air’s receiver harness. The Air ran Preview on the built-in display with Low Power Mode on. The input idle times on both Macs advanced across all four runs and Preview kept focus. Three runs targeted the Air’s LAN address. The fourth confirmed direct Wi-Fi. The original 200 ms cutoff applied throughout.

| Run          | Correct destinations | Images | 60 Hz gaps | Spread changes with a gap | Counter issues |
| ------------ | -------------------: | -----: | ---------: | ------------------------: | -------------: |
| LAN 1        |                  8/8 |    183 |        168 |                         6 |              0 |
| LAN 2        |                  8/8 |    195 |        177 |                         6 |              1 |
| LAN 3        |                  8/8 |    191 |        178 |                         8 |              0 |
| Direct Wi-Fi |                  8/8 |    191 |        177 |                         5 |              0 |

All 32 turns landed. Neither page patch went white in the 760 complete images. **One image showed a stale counter.** In LAN 2, trial 2, the title crop at 433.32 ms (image 11, counting from zero) matched 24 exactly while both pages showed 22–23. The next complete image 50 ms later read 22. This interval bounds the next observation and does not measure the duration of the flicker.

All four recordings failed continuous 60 Hz coverage. Twenty-five spread changes spanned a missing refresh. The other seven included explicit idle updates. These gaps persisted without user interaction. The earlier recordings used several different configurations, so the counts cannot quantify the effect of user activity. The test restored Preview’s window and scroll mode. Physical trackpad behavior remains unmeasured.

##### Preview frame replacement on 28 December 2026

ScreenCaptureKit can deliver another complete surface while VideoToolbox converts the current one. Previously, the conversion rejected the superseded surface. The standby check could then report that no image was available even when the new surface was ready. The receiver now tries the current surface once more if it changed during conversion. It stops on another replacement, a selection change, a discard or shutdown. No sleep, extra capture or change to the 200 ms lift deadline is involved.

Two runs per version used three synthetic 2260 × 1516 surfaces at a requested 30 Hz. The previous code returned no image with a replacement waiting on 8 of 5,957 reads. An immediate second read succeeded all eight times. With the retry there were no such misses in 5,710 reads. This isolates a race. It cannot identify the cause of the earlier stale counter.

A temporary receiver on the Air recorded when it displayed the transition, requested the page, finished the request and dismissed the transition. The local tests sent generated input directly. The wireless tests sent generated packets from VEZHAM-1021 through LinkKit to the same receiver path. Each set had three runs of eight alternating turns. Preview showed only the generated document. ScreenCaptureKit supplied digit crops and two interior page measurements.

| Path               | Landed | Requests with cover | Images | Counter issues | White images | 60 Hz gaps | Changes with gap |
| ------------------ | -----: | ------------------: | -----: | -------------: | -----------: | ---------: | ---------------: |
| Local, original    |  24/24 |               24/24 |    591 |              0 |            0 |        568 |               24 |
| Wireless, original |  24/24 |               24/24 |    609 |              0 |            0 |        552 |               23 |
| Wireless, retry    |  24/24 |               24/24 |    567 |              0 |            0 |        499 |               23 |

The previous single visibility check ran after dismissal on 14 local turns. Timing the actual display and dismissal showed that those requests did have a cover. The timestamps establish the AppKit call order. They do not prove when a physical display showed the window. All recordings failed the continuous 60 Hz check. The earlier counter flash remains unconfirmed on the revised path. Neither this replay nor the synthetic test measures a physical trackpad or the installed sender’s event tap.

##### Counter frames after a completed turn on 28 December 2026

Preview can report that Show finished while its title still shows the wrong page. In one local recording, Panel’s window stream sampled two mismatches 12 and 18 ms after their respective turns completed. The cover hid them. The previous cache reset at completion made these intermediate images eligible for reuse if later callbacks stalled. Panel now resets the cache when it dismisses a completed cover. It rejects late samples from the covered interval. A preloaded cover with no turn keeps its original behavior. The 95 ms settling delay and 200 ms lift cutoff are unchanged.

We compared the underlying Preview stream with a separate recording of Preview and the cover on the Air’s built-in display. All runs used generated packets and a generated PDF alternating between 22–23 and 24–25. The stall simulation delivered the first frame after completion and withheld later updates from the cache for the remainder of 300 ms. The measurement stream kept observing Preview. Four incorrect cached images in the original run each preceded a visible mismatch on the next turn.

| Visible result                               | Turns landed | Images | Images with a counter issue | White images | Spread changes with a 60 Hz gap |
| -------------------------------------------- | -----------: | -----: | --------------------------: | -----------: | ------------------------------: |
| Original reset, simulated stall              |          8/8 |    193 |                          17 |            0 |                             8/8 |
| Revised reset, simulated stall               |          8/8 |    193 |                           0 |            0 |                             8/8 |
| Revised reset, local packets without a stall |          8/8 |    211 |                           0 |            0 |                             8/8 |
| Revised reset, wireless without a stall      |        16/16 |    474 |                           0 |            0 |                           12/16 |

An initial rapid-reversal recording stopped each leg 162 ms after the receiver returned. It missed the final image on five turns. Keeping both recorders running between legs captured all eight destinations. There were no mismatches or white flashes in the 116 visible images, but the next turn came too soon to verify 200 ms of settled output. With a longer pause all eight turns met that check. All 143 visible images matched. Six changes in the longer run spanned refresh gaps.

The Air initiated two temporary LinkKit connections to VEZHAM-1021 over Wi-Fi. VEZHAM-1021 sent both horizontal and vertical scrolls with momentum. Preview alone showed 22 mismatched counter samples during these 16 turns. The table counts the combined view only. Both wireless runs kept Preview in focus. Neither recording achieved continuous 60 Hz coverage. Shorter flashes between samples remain possible. The test used the receiver sources, excluded physical input and the installed event tap, and restored the original Preview view and bounds.

##### Return swipes after an uncovered page turn on 28 December 2026

When a first swipe has no image ready, Preview can turn the spread before its counter settles. With a stalled stream, the first intermediate image then appeared on the next swipe. The receiver now applies the existing 95 ms settling interval to the capture timestamp of the next reusable frame and the request time of a still. This also applies when the stream is starting. A selection change cannot shorten the interval. The page action proceeds immediately and the 200 ms lift cutoff still applies.

The Air showed a generated PDF in Two Pages mode. In each stress run we withheld the cover on the four forward turns from 22 to 24. We let the cache receive the first stream update after each forward turn and withheld subsequent stream updates for 1.5 seconds. An independent recorder continued sampling the visible window and any cover. We measured the following return turns separately. The forced first turns can still show Preview’s own counter change.

| Receiver and input                     | Turns | Images | Incorrect counter images | Affected turns |
| -------------------------------------- | ----: | -----: | -----------------------: | -------------: |
| Previous, local return after a stall   |     8 |    237 |                       39 |              7 |
| Updated, local return after a stall    |     8 |    257 |                        0 |              0 |
| Updated, ordinary local swipes         |     8 |    253 |                        0 |              0 |
| Updated, wireless return after a stall |     8 |    215 |                        0 |              0 |
| Updated, ordinary wireless swipes      |     8 |    214 |                        0 |              0 |

VEZHAM-1021 generated both horizontal and vertical scroll sequences with momentum over temporary wireless LinkKit connections. All 24 measured turns reached the intended spread. The eight intentionally uncovered forward turns showed 19 mismatched counter images across 213 samples. The returning counter never showed the intermediate 25. No white page was observed. The original reference crops failed to match the first three wireless recordings after a toolbar shift. We excluded those recordings and repeated the three runs with references collected in the same Preview session, using the same thresholds.

The updated wireless recordings had gaps across 22 of 24 spread changes at 60 Hz. They cannot exclude flashes between samples. These tests used the receiver sources and generated input. They did not exercise physical fingers or the installed app’s input tap. Preview returned to Continuous Scroll at its original bounds. Both saved Panel connections remained active.

##### Matching the cover against Preview on 28 December 2026

VEZHAM-1021 sent eight runs of eight generated swipes over temporary wireless LinkKit connections. The Air ran the receiver sources from `cc7195a8` with both Preview options enabled in the test process. Horizontal and vertical turns with momentum alternated between 22–23 and 24–25. The Air’s built-in display reported 60 Hz. Low Power Mode stayed on.

We recorded Preview alone and the visible result with Panel’s cover. For each stream we classified the counter against settled reference digits and measured both page interiors. We paired complete images only when their run, turn and ScreenCaptureKit display timestamps were identical. We saved the timestamps on the common host clock before resetting the elapsed time for each turn. No nearest-frame matching, idle substitution or interpolation was used.

- Preview alone showed 76 counter mismatches across 50 turns. All 76 had a simultaneous image in the combined recording. Each showed the correct original counter and both original pages. All 76 timestamps fell between the cover’s display and dismissal calls.
- Of 1,736 complete Preview images, 1,726 had a simultaneous combined image. None of the ten unmatched Preview images showed a counter error.
- All 64 turns reached their target. No counter error or white page appeared in the 1,784 combined images. The receiver requested each turn with a cover. These runs exclude the deliberately uncovered case above.

| Recorder marker                                | Turns | Combined images | Idle updates | Changes with a 60 Hz gap |
| ---------------------------------------------- | ----: | --------------: | -----------: | -----------------------: |
| Core Animation                                 |     8 |             235 |           52 |                        7 |
| Metal with display sync                        |     8 |             235 |           32 |                        5 |
| Metal with a 1/60 s minimum duration           |    16 |             453 |           77 |                       15 |
| Metal without display sync, 60 requests/s cap  |    16 |             443 |           74 |                       16 |
| Metal without display sync, 110 requests/s cap |    16 |             418 |          105 |                       16 |

All eight recordings failed continuous 60 Hz coverage. Of the 64 spread changes, 59 crossed a missing update. The other five included idle updates. None had complete images on adjacent refreshes. The matched images verify the cover at the observed glitches only. A marker presentation provides no evidence about the PDF pixels between samples.

In the three display-synchronized Metal runs, 339 of 736 missing nominal refreshes had a marker presentation within 1 ms of the expected tick. This diagnostic used Metal presentation times independently of the exact image matching above. It supplied no replacement frames. We excluded a separate marker-only probe that failed during shutdown, corrected its semaphore cleanup and repeated the probe. Changing the recorder marker and trying a desktop-independent window filter in a stationary comparison did not establish a reliable improvement. Panel’s capture configuration and the 200 ms lift deadline are unchanged.

Preview returned to Continuous Scroll and its original bounds. Both saved connections stayed active. The runs used generated packets and a temporary receiver. Physical trackpad input, the installed input tap and Universal Control were outside these recordings.

##### Rapid return swipes on 28 December 2026

A small pointer movement during lift could discard the previous cover just before a quick return. The Air reproduced this with a generated Two Pages PDF. Four stationary round trips showed no counter error. With a two-point shift, all four returns showed 24 over pages 22–23. A separate run of the original code under load stopped early after a return landed on 20 instead of 22. We excluded that partial run from the comparison.

When the next swipe qualifies, Panel now keeps the existing cover in place before starting its layout check. Reuse requires the same process, window bounds and selection. A changed point must be inside the window, within the existing five-point lift tolerance, and checked against the live window before reuse. A reservation is bounded at 250 ms from completion of the previous write. An abandoned probe restores the original 95 ms deadline. The **200 ms cutoff after lift** still gates each new page request.

We alternated horizontal and vertical pairs of generated scroll sequences with momentum. Each pair requested 22 → 24 and an immediate return to 22. Both opt-ins were enabled only in a temporary receiver on the Air. VEZHAM-1021 sent the wireless packets over temporary authenticated LinkKit connections. The receiver applied the small pointer offset locally.

| Test                                          | Return pairs | Visible images | Counter errors | White pages |
| --------------------------------------------- | -----------: | -------------: | -------------: | ----------: |
| Original, two points, local repeat            |            4 |            102 |              4 |           0 |
| Initial change, two or five points, local     |           12 |            269 |              0 |           0 |
| Initial change, two points, wireless          |           12 |            304 |              1 |           0 |
| Synchronous reservation, two points, wireless |           12 |            291 |              0 |           0 |

In the initial wireless run the last packet of a return arrived before dismissal, but the layout task ran too late to reserve the cover. After moving the reservation to input delivery, all 24 native page actions succeeded. The receiver reached the page request 8.5–146.2 ms after processing lift. This excludes network and display delays.

Preview alone showed both correct destinations for all 12 pairs and 19 mismatched counter images. Each mismatch had a correct combined image at the identical display timestamp. On ten rapid reversals one cover stayed visible through both actions, so the intermediate spread was never sampled in the combined view. On the other two it was visible. All three recordings still had gaps at 60 Hz. Shorter flashes between samples remain possible. These tests did not exercise a physical trackpad or the installed input tap. The test restored Preview’s mode and bounds and left both saved connections active.

##### Preview window checks under load on 28 December 2026

On the Air, a generated forward swipe reached the last deadline check 207.6 ms after lift. Link dropped it. The next swipe correctly moved back one spread from 22, landing on 20. The trace showed 145 ms spent reaching the point where Link could use the cover and a further 63 ms resolving and verifying the destination. Preview’s initial layout check ran concurrently with cover setup.

A synchronous window description lookup right after flushing the cover can stall the main thread. Link now rechecks Preview’s owner, visibility and bounds immediately after ordering the cover, before the final draw and flush. It still checks which window is under the pointer after the flush. Link still checks focus and the document before acting. The watchdog and 200 ms cutoff are unchanged. A regression test splits 199, 200 and 208 ms between presentation and destination work, then checks a fresh return swipe.

We compared the change with `0fc47495` on the same generated PDF. Each row covers eight pairs with a two-point pointer shift. Half reversed immediately after completion and half waited another 150 ms. Cover setup measures only newly drawn covers. The last two columns measure time from processing lift on the receiver to requesting the native page action. They exclude transport and rendering.

| Input on the Air | Receiver | Median cover setup | Median request | Slowest request |
| ---------------- | -------- | -----------------: | -------------: | --------------: |
| Local            | Original |            96.0 ms |       108.4 ms |        191.0 ms |
| Local            | Revised  |            48.7 ms |        86.0 ms |        136.5 ms |
| VEZHAM-1021      | Original |            25.4 ms |        29.5 ms |         66.0 ms |
| VEZHAM-1021      | Revised  |             2.1 ms |        25.1 ms |        115.1 ms |

The median improved in both comparisons. The wireless maximum increased, so these runs do not establish a lower worst-case latency. The new code still selected pan at increased zoom, spread at Zoom to Fit, fitted page in Single Page and continuous navigation in Continuous Scroll.

Including four additional immediate wireless returns, the revised receiver completed 24 of 24 page actions. All 12 pairs reached 24 and returned to 22. In seven pairs one hold covered the entire reversal. Of 332 Preview-only images, 23 showed an intermediate counter. All 23 had a correct combined image at the same display timestamp, matching across trial boundaries when the two capture callbacks fell on different sides of a return. No combined image among 343 showed a wrong counter or white page. Every pair had a recording gap at 60 Hz, so shorter artifacts remain possible. The tests used generated input over temporary authenticated LinkKit connections and an instrumented receiver. Physical finger motion and installed-app latency remain unverified.

##### Wireless direction changes on 28 December 2026

Preview chooses the swipe axis when travel first reaches eight points on either axis. LinkKit could combine two curved movements before Preview saw that decision. For example, (11, 1) followed by (1, 95) became (12, 96). Separate delivery locked horizontal movement and left the page alone. The combined movement locked vertical and turned a page.

LinkKit and Preview now use the same travel calculation. LinkKit keeps the early update separate if a later movement would change the initial axis. It retains subthreshold travel across reads, waits for no additional input and continues combining compatible updates after the decision. The wire format and 200 ms release cutoff are unchanged.

We used generated movements in both directions. In 110 targeted local replays through the fitted-page handler, the previous receiver made 26 extra turns and missed 16 relative to separate delivery. The revision matched all 110 decisions. These cases intentionally stress the boundary and do not estimate the frequency in everyday use.

A separate deterministic check replayed 1,024 generated streams with four read patterns each. All 4,096 preserved the initial axis, signed motion, absolute travel, keyboard and pointer markers, and momentum totals. Batching reduced 51,696 messages to 44,366 and combined updates in 3,344 runs.

VEZHAM-1021 then sent the same four challenging paths in both directions to the Air over temporary authenticated LinkKit connections. We ran original, revised, revised, original with a generated Two Pages PDF. Each run expected four gestures to stay on page 22 and four to turn 22 → 24 → 22 on the horizontal and vertical axes. We restored the expected starting page before a trial when necessary.

| Receiver   | Correct decisions | Extra turns | Missed turns |
| ---------- | ----------------: | ----------: | -----------: |
| `4b764873` |              3/16 |           6 |            7 |
| Revised    |             16/16 |           0 |            0 |

All 13 errors corresponded to a merged pair of updates. All 32 sequences retained the lift and all three momentum phases. Neither revised run needed a page reset. The eight intended page requests reached Preview 26.5–71.7 ms after the receiver processed lift.

Of 255 Preview-only images on the revised runs, 12 showed an intermediate counter. All 12 had a correct visible image at the identical display timestamp. All 253 visible images matched the page spread and neither sampled page patch went white. Every trial had gaps at 60 Hz. This check used temporary receivers and generated input. Shorter flashes, physical trackpad behavior and installed-app performance remain unverified.

##### Isolating recording gaps on 28 December 2026

VEZHAM-1021 sent generated swipes to the Air over temporary authenticated LinkKit connections. The Air ran the receiver code from `40aace07` with both Preview options on. Each run alternated 22 → 24 → 22 horizontally and vertically twice. The first 32 turns all preserved 95 points of contact, lift, 20 points of momentum and the terminal event. Fourteen page requests preceded lift. The other 18 took 1.8–43.6 ms from receiver lift to request.

In the marker comparison each pair of runs used the same recorder and sampled the counter and both page interiors. The run order was animation, timer, timer, animation. In the standby comparison we paused the installed copy’s standby option so only the test receiver prepared frames. We started its stream before the recorder and kept the timer marker. The diagnostic recorder always requested native cadence.

| Comparison       | Correct turns | Visible images | Idle updates | Intervals over budget | Spread changes with gaps |
| ---------------- | ------------: | -------------: | -----------: | --------------------: | -----------------------: |
| Animated marker  |         16/16 |            371 |          146 |                   340 |                    13/16 |
| Timer every 4 ms |         16/16 |            308 |          188 |                   284 |                    16/16 |
| Standby at 30 Hz |         16/16 |            419 |           81 |                   350 |                    15/16 |
| Standby at 60 Hz |         16/16 |            413 |           82 |                   362 |                    16/16 |

The standby rows use a complete repeat at 60, 30, 30 and 60 Hz. The original 30 and 60 Hz passes each landed 8/8 turns. On the third pass the first turn expired and the run stopped before trial six at the window or focus check. The external display reported 144 Hz before this series and 120 Hz afterward. We did not change display settings or establish the cause. The built-in display stayed at 60 Hz.

All 1,511 combined images in the table had matching counters and spreads without a white page patch. All 76 intermediate counters from the Preview-only streams had a correct combined image at exactly the same display timestamp. Every recording failed strict 60 Hz coverage. Shorter glitches remain possible. We kept the 30 Hz standby request and restored the installed copy’s preference, Preview mode and original window bounds.

With a stationary spread and no gestures, the Air reported 120 display-link targets in two seconds. ScreenCaptureKit delivered 55 complete images and 10 idle updates. Disabling all pixel reads still produced 52 gaps, the same count as the original run. Varying resolution, window size, queue depth or marker placement did not establish continuous coverage. A display-link target supplies timing only.

##### Expired swipes and slow layout checks on 28 December 2026

In the interrupted run above, a layout check started 710 ms after lift. It took another 112 ms to resolve before the receiver rejected the stale turn. Expired contacts could also fill the three available slots and send a fresh swipe down the raw scrolling path.

Link now skips layout checks for expired swipes. At capacity it reclaims expired waiters while keeping the in-flight operation and other valid contacts in order. A swipe that reaches the front after lift can use a verified standby frame while Preview resolves its layout. The page action still checks its target and expires at 200 ms.

A local clock replay varied the number of older contacts from one to three, their age across 200, 201 and 710 ms, and lookup time across 0, 25 and 112 ms. The fresh swipe produced the intended turn in 12/27 cases before the queue fix and 27/27 afterward.

A second local replay covered both axes and directions with zero to three expired contacts ahead of the gesture and layout costs from 0 to 200 ms. All 1,200 cases matched the expected result. There were 192 page turns and 192 pans with all five packets in order. Cancellations, short movements, loss of focus during lookup and lookups ending at the cutoff produced no turn or pan.

For the wireless check VEZHAM-1021 sent four generated swipes per trial over LinkKit. The Air delivered the group in one batch to a temporary receiver controlling Preview. We simulated the age of the first three swipes and, for some runs, imposed a minimum lookup time. The last swipe was fresh. The harness counted raw scrolling without posting it. It restored the expected starting spread between trials when needed.

| Receiver                | Older lifts | Minimum lookup | Fresh page actions | Counter mismatches in visible images |
| ----------------------- | ----------: | -------------: | -----------------: | -----------------------------------: |
| `40aace07`              |      710 ms |           None |                0/8 |                  No turns to compare |
| Queue fix               |      710 ms |           None |                8/8 |                                4/189 |
| Queue fix               |      200 ms |           None |                8/8 |                                0/192 |
| Queue fix               |      710 ms |         102 ms |                8/8 |                10/202 across 7 turns |
| Queue and standby fixes |      710 ms |         102 ms |                8/8 |                                0/227 |
| Queue and standby fixes |      200 ms |         102 ms |                8/8 |                                0/213 |
| Queue and standby fixes |      710 ms |           None |                8/8 |                                0/184 |

The original receiver forwarded all eight fresh swipes as raw scrolling. With both fixes all 24 requests reached the page action 26.6–125.7 ms after receiver lift. All 624 captured images matched the spread without a white page patch. Each of the 25 mismatches in the underlying Preview stream had a correct combined image at that timestamp. There were gaps during 22 of the 24 spread changes. These results cannot exclude shorter flashes or establish physical trackpad performance.

##### Panning into a fitted page turn on 28 December 2026

AppKit can receive a tentative touch while the previous pan still has momentum. If Preview then takes over for a page turn, AppKit never receives a new pan to end the old one. Link now ends the delivered momentum and cancels the tentative touch when it claims the gesture. It keeps each new touch in order during layout. A zoomed pan or a failed continuous navigation request keeps its original scroll stream.

We replayed the same 128 generated sequences through LinkKit’s frame decoder and the compiled receiver. The sequences varied the axis, direction, delivery in one or two reads, previous momentum, tentative contact and Preview layout.

| Check                                          | Before | After |
| ---------------------------------------------- | -----: | ----: |
| End or cancellation delayed until leaving Link |     50 |     0 |
| A new touch overtook the previous pan          |     32 |     0 |
| Incorrect page turn count                      |      0 |     0 |

A second replay split pairs of pans, fitted page turns and spread turns at every packet boundary, including cancelled touches. All 2,232 event sequences matched. Two encrypted LinkKit endpoints on the Air then exercised 432 handoffs through the input relay with no event ordering or release errors. The receiver recorded events in memory using simulated Preview layouts. These checks do not measure screen presentation, wireless latency or physical trackpad input. The 200 ms deadline from first lift is unchanged.

##### Wireless gesture and media replay on 28 December 2026

VEZHAM-1021 sent the same 432 generated sequences over one encrypted LinkKit connection to the Air. The test used the compiled receiver from `deaaea18`. With the Air listening, two attempts reached TCP but did not complete Link setup. The first timed out during the eight-second handshake. With VEZHAM-1021 listening, the Air initiated the connection and received all trials. The Air’s TCP path used Wi-Fi (`en0`). We left firewall settings, permissions and saved pairing records unchanged. The isolated listener timeouts do not establish a failure of the installed apps.

Each trial paired two gestures from zoomed pan, fitted page and two-page spread. The sender included both axes and directions, with or without an explicit momentum end and with or without a cancelled touch. It sent the sequence together or waited for an acknowledgement after packet three or seven. The receiver checked the order of scroll phases and page actions before handoff ended, then checked that releasing control posted nothing extra.

| Check                                              |      Result |
| -------------------------------------------------- | ----------: |
| Completed handoffs                                 |     432/432 |
| Scroll packets received                            | 6,264/6,264 |
| Simulated page actions                             |     576/576 |
| Wrong sequences or late scroll endings             |           0 |
| Brightness, contrast, volume and mute actions      | 2,160/2,160 |
| Step calculations across fine and regular settings | 6,912/6,912 |

The Air was locked. Both test programs ran separately from the installed apps. The receiver used simulated Preview layouts and keyboard availability and recorded events in memory. No test input reached the desktop, monitor or audio output. This verifies wireless delivery and receiver decisions. Physical gestures, visible counters and hardware changes require an unlocked test.

**Bonjour follow-up.** The first wireless run used an explicit address. We repeated the test with the Bonjour service naming, dynamic ports and TCP channels used by saved Macs. Each connection used a disposable service and key. VEZHAM-1021 always generated the input, regardless of which Mac opened the connection. Both endpoints reported the transport on successful connections. `nettop` independently identified the TCP interface on the Air.

| Listening Mac | Air interface         | Handoffs | Result                     |
| ------------- | --------------------- | -------: | -------------------------- |
| Air           | Router Wi-Fi (`en0`)  |        0 | Setup stalled before input |
| Air           | Direct Wi-Fi (`awdl`) |        0 | Setup stalled before input |
| VEZHAM-1021   | Router Wi-Fi (`en0`)  |  432/432 | Passed                     |
| VEZHAM-1021   | Direct Wi-Fi (`awdl`) |  432/432 | Passed                     |

Each successful Bonjour run matched every count in the table above. Together with the explicit-address run, 1,296 handoffs completed on three connections. The four other connection attempts failed before any input could be tested. The firewall status query reported that incoming connections were permitted. The live decision log below explains why the first attempt could still stall.

##### Incoming connections on the Air on 28 December 2026

The application firewall requested a decision for the disposable `Rx` executable at 06:11:30. It received the answer at 13:37:08 after unlock. LinkKit had already discarded the unauthenticated connection after eight seconds. A fresh receiver on the unlocked Air reproduced the wait. The firewall prompted at 13:49:49.724, allowed that process at 13:49:54.244 and the server completed TLS at 13:49:55.169. The Air then received 432/432 handoffs over router Wi-Fi and 432/432 over direct Wi-Fi. The first test harness hit its own overall timeout during the reverse-direction run.

Use the same approved executable for repeats. Before counting a run, verify the peer name through the saved session and refresh its current address. A separate stale test address caused the temporary package server to reject a download before Link started. For inbound stalls, compare the listening process and the time of the firewall decision with the TLS server connection time. An app status lookup alone can miss a pending prompt. Keep the firewall on and the handshake deadline intact.

**Installed app.** Both Airs ran the notarized `deaaea18` build with the same code signature and their existing pairing. On this Air, macOS recognized the signed Panel process immediately. The installed app completed server handshakes at 13:52:09.175 and 13:52:56.821, the latter following the VEZHAM-1021 relaunch. Both an `en0` and an `awdl0` connection reached Established. The disposable helper’s wait did not recur in the installed app. These measurements concern connection setup, not input latency.

##### Four wireless paths and transfer load on 28 December 2026

After installation, the Air and VEZHAM-1021 repeated the generated replay with temporary LinkKit channels. The same approved receiver handled all runs. Giving the test harness time to finish all four connections did not change the eight-second handshake deadline or Preview’s 200 ms lift cutoff.

| Listening Mac | Interface | Handoffs | Scroll packets | Page actions | Media actions | Step checks |
| ------------- | --------- | -------: | -------------: | -----------: | ------------: | ----------: |
| Air           | en0       |      432 |          6,264 |          576 |         2,160 |       6,912 |
| Air           | awdl0     |      432 |          6,264 |          576 |         2,160 |       6,912 |
| VEZHAM-1021   | en0       |      432 |          6,264 |          576 |         2,160 |       6,912 |
| VEZHAM-1021   | awdl0     |      432 |          6,264 |          576 |         2,160 |       6,912 |

No late posts, ordering errors or incorrect media actions were recorded. These counts come from an in-memory event sink. A separate loopback regression leaves a client waiting at the start of the handshake, observes the server close that attempt and verifies delivery from a new authenticated client on the original port.

**Transfers.** The two Macs ran the current transfer code in temporary processes. Both directions passed all five cases over each interface. We declined one offer, accepted a 98,317-byte file, copied multilingual text and a PNG, and accepted an empty file. The checks covered a file promise, collision and retry, quarantined non-executable output, and expired drag providers. The tests used isolated pasteboards and generated files.

**Timing under load.** The Air measured movement request to matching echo, including the wireless round trip. VEZHAM-1021 listened on a new connection for each row. Each trial began with 320 samples, followed by 480 before the transfer, as many as fit during delivery and 480 afterward. Each sent 34 bytes of text, a 393,217-byte file and an empty file alongside 33 generated input messages. All 5,802 echoes and all twelve transfers completed. Times are in milliseconds.

| Route in run order | Before median / p95 | During samples | During median / p95 | After median / p95 |
| ------------------ | ------------------: | -------------: | ------------------: | -----------------: |
| Router             |      32.48 / 222.24 |            229 |      37.74 / 195.90 |     32.02 / 210.86 |
| Direct             |       5.47 / 165.46 |             97 |      10.24 / 136.07 |      5.43 / 124.20 |
| Direct             |       5.08 / 123.84 |             96 |       8.99 / 124.06 |      5.60 / 220.60 |
| Router             |      43.09 / 549.63 |            260 |      46.36 / 310.17 |     76.06 / 301.27 |

Direct Wi-Fi had lower medians on this pair. Large delays also occurred without a transfer. The highest router sample was 773.69 ms before a transfer. These trials do not isolate a cause, measure physical input to display latency or establish a Universal Control comparison.

##### Wireless input and delayed Preview companions on 28 December 2026

We compiled the controller and receiver from `d3524287` into separate test processes. VEZHAM-1021 fed generated Quartz events to the controller's input filter. The Air ran the receiving input relay. Neither process installed an event tap, moved the system cursor or posted keys to other apps. The test supplied timestamps at the sender because a newly constructed scroll event can have a zero timestamp. The channel carried the lift time and gesture archive using the normal Link encoder. Network monitoring confirmed the interface for each run.

The test combined both axes and directions with a fitted page, fitted spread and zoomed pan. Source intervals included 199,999,999 ns and 200,000,000 ns. We deliberately batched independent gestures and delayed matching companions. All 84 local, 84 router and 84 direct Wi-Fi cases passed. Each wireless run delivered all 504 scroll packets. Arrival times alone would have placed 49 router and 51 direct pairs on the wrong side of the cutoff. Each route also passed generated edge entry, motion, a drag, X and Escape down and up, and opposite-edge return. The receiver collected these events in memory.

We then used Preview on the Air with a generated two-page spread, alternating 22 → 24 and 24 → 22 horizontally and vertically. The companion carried a source interval of 170 ms or 199,999,999 ns. It reached the receiver at least 200 ms after lift in 31 of 32 turns. All 32 reached the expected page without an extra navigation. Both transition options applied only in the test process. The buffer count belongs to the recorder's Metal marker.

| Marker buffers | Interface | Correct turns | Captured images | Mismatched images | Changes with a 60 Hz gap |
| -------------- | --------- | ------------: | --------------: | ----------------: | -----------------------: |
| 2              | en0       |           8/8 |             311 |                 0 |                      1/8 |
| 2              | awdl0     |           8/8 |             328 |                 0 |                      1/8 |
| 3              | en0       |           8/8 |             278 |                 2 |                      8/8 |
| 3              | awdl0     |           8/8 |             232 |                 0 |                      8/8 |

No sampled page patch went white. In the third router turn with three buffers, both page patches changed first. The counter showed 22, then 25, then 24 over 83.3 ms. This is a visible mismatch independent of any gaps. All four runs had missing refreshes. Changing the marker did not establish continuous coverage.

Those four runs requested standby on entry but omitted the [250 ms receiver poll](Mac/Sources/link-model.swift). A separate run repeated the readiness check and introduced 2.15 s pauses between turns. All seven completed turns acquired a transition token before the Air locked. The focus guard stopped the run and no complete recording was produced. A token alone cannot prove the counter was covered. The cause of the mismatch, uninterrupted capture and physical trackpad behavior remain open.

##### Delayed readiness checks on 28 December 2026

We repeated the test with a generated 28-page PDF on the Air. VEZHAM-1021 sent generated horizontal and vertical events through Link over the router and direct Wi-Fi. Each run alternated between 22 and 24 eight times per route. We suspended the normal receiver poll for 2.15 seconds before turns 3, 4, 7 and 8 on each route. The receiver used the app's Swift test build with both Preview options enabled in the test process. The 200 ms limit from the first lift stayed in force.

| Receiver and recorder                                                  | Correct turns | Holds | Visible counter mismatches | Spread changes with a 60 Hz gap |
| ---------------------------------------------------------------------- | ------------: | ----: | -------------------------: | ------------------------------: |
| Original, two Retina streams                                           |         16/16 |  8/16 |            6 of 440 images |                           15/16 |
| Two readiness checks, same recorder                                    |         16/16 | 16/16 |            0 of 477 images |                           13/16 |
| Two readiness checks, one nominal stream and a two-buffer Metal marker |         16/16 | 16/16 |            0 of 575 images |                           12/16 |
| Two readiness checks, independent timing process                       |         16/16 | 16/16 |            0 of 475 images |                           14/16 |

The paired streams sampled Preview alone and the visible result including the temporary hold. We matched each counter against calibrated digits and sampled both page patches. In the original run Preview's counter disagreed with the spread in 21 images. Six discrepancies remained visible on turns 3, 7 and 8 on each route. With the new checks we found 11 underlying discrepancies on the router and 10 on direct Wi-Fi. All 21 had a correct visible image at the same display timestamp. No visible sample in these runs showed a white page.

These are completed recordings. Two retests stopped on missed turns under load. Staging took 177 ms and 105 ms on those turns. We minimized the two Screen Sharing viewers and repeated the tests after the load fell. Another run with Metal and a display link in the receiver process missed turn seven when staging took 215 ms. It had 180 clean visible samples from its first six turns. We excluded these incomplete runs from the table.

The three completed retests still had gaps during 39 of 48 counter changes. The longest interval between captured updates at a counter change was 50 ms. Explicit capture intervals, different marker buffer counts and moving the marker to its own process did not establish continuous coverage. Low Power Mode stayed on. No frames were interpolated. Physical trackpad input and the missing intervals remain unverified. We restored Preview's Continuous Scroll view, original window bounds and both Screen Sharing viewers.

##### Timing the first missed turn on 28 December 2026

We timed the receiver from `a1d4032e` in a separate process on the Air. VEZHAM-1021 sent the generated horizontal swipe over router Wi-Fi. Each of three runs stayed on page 22 instead of reaching 24. The harness stopped on the first miss, so none supplied a complete recording or reached the direct Wi-Fi leg. These failures are separate from the 48 completed turns above.

- With the existing ordering, staging took 120.5 ms. Assigning the image and calling `displayIfNeeded()` took 0.9 ms. Ordering the window took 40.4 ms and the work after flushing took 46.5 ms.
- A temporary variant checked the window stack just before flushing, then checked again if submission took a refresh interval. Its first run logged a 182.7 ms input callback before lift and a 67.1 ms callback after lift. It never reached staging. Callback times include the test harness and only time after lift counts toward the 200 ms cutoff.
- We minimized the two small Screen Sharing viewers and repeated the variant. Staging took 175.9 ms, including 36.5 ms for the foreground lookup and 103.7 ms to order the window. The final check took 0.03 ms. A single fast check did not prevent the missed turn.

An independent test alternated 20 presentations per method on the built-in display. With the same generated 2260 × 1516 image size and a verified test window, median setup took 6.70 ms with NSImageView and 6.14 ms with CALayer. That test excluded Preview and transport. We kept the existing renderer, post-flush validation and 200 ms cutoff. The next measurement should separate the cost of ordering the window from the time waiting for Preview's layout response under load.

##### Live Preview on the unlocked Air on 28 December 2026

VEZHAM-1021 sent generated horizontal and vertical scrolls with momentum to the Air’s test receiver compiled from `deaaea18`. The receiver used both Preview options for this process only. Each run alternated 22 → 24 and 24 → 22 four times in a generated 28-page Two Pages document. ScreenCaptureKit observed the counter and two page patches together. The native checker calibrated against pages 10 through 27.

| Capture       | Path   | Correct destinations | Images | Counter changes with a gap |
| ------------- | ------ | -------------------: | -----: | -------------------------: |
| Single stream | Router |                  8/8 |    245 |                        7/8 |
| Single stream | Direct |                  8/8 |    240 |                        8/8 |
| Two streams   | Router |                  8/8 |    219 |                        8/8 |
| Two streams   | Direct |                  8/8 |    199 |                        8/8 |

For two streams we merged exact display timestamps, keeping an image over an idle update. No same-timestamp images disagreed. Those runs also changed the timing marker and requested a user-initiated, latency-critical activity. The second stream added only one unique image across both runs. None of the 903 distinct captured images showed a white patch, mixed pages, or a counter out of sync with the spread. All four runs failed strict 60 Hz coverage. Intervals of up to 66.67 ms remain unobserved. Low Power Mode stayed on. We restored Continuous Scroll, the thumbnail sidebar, Zoom to Fit and the original window bounds before closing the generated document.

**Air and Dell follow-up.** We repeated the same generated wireless turns with a small animated Metal marker. Each row combines eight router and eight direct Wi-Fi turns. The Dell was an external display on the receiving Air. The final run moved capture into a separate process and changed the marker size. We evaluated the same Dell recordings twice.

| Display and capture     | Images | Correct turns | Counter changes with a gap at 60 Hz | With a gap at display rate |
| ----------------------- | -----: | ------------: | ----------------------------------: | -------------------------: |
| Air at 60 Hz            |    475 |         16/16 |                               16/16 |                      16/16 |
| Dell at 120 Hz          |    654 |         16/16 |                                4/16 |                      16/16 |
| Dell, separate recorder |    726 |         16/16 |                                5/16 |                      16/16 |

All 1,855 captured images matched. No sampled page patch went white. The longest interval between updates bracketing a counter change was 33.33 ms. The checker now reports the requested rate and the longest such gap separately from the time between images, which can include several idle updates. A pair of images 16.67 ms apart can meet the 60 Hz target while missing a 120 Hz refresh. No run proved continuous coverage. We restored the original Preview view and window bounds and closed the generated PDF.

##### Check a Two Pages capture

Run `swift apps/panel/Scripts/check-preview-frames.swift frames.csv` from the repository root. This offline check reads measurements only. For each ScreenCaptureKit sample, record the page number matched against settled toolbar images on the same display and the white percentage in each page interior as defined below. Use this CSV header.

```csv
Display,Scenario,Version,Trial,Gesture,Page at start,Page expected,Elapsed ms,Title match,Left white %,Right white %
```

The first five fields identify a turn. Give each reversal or cancellation leg a distinct key. Include the starting label, then use increasing display timestamps relative to the turn start or the start of a [continuous recording](#continuous-recordings). Leave an unreadable title empty. The checker exits with 2 for invalid data or a missing start, 1 for an unexpected counter, a return to the old number, a white page or an incorrect final number, and 0 for a clean sample sequence. Check page colors separately. Sampling gaps can hide brief changes.

For a fixed refresh rate, append `--refresh-hz 60` (or the measured rate) after all other options. Include a `Frame status` column. Start each independent recording at zero with a `complete` image. Use ScreenCaptureKit’s display timestamps for every update. Write `idle` only when ScreenCaptureKit explicitly reports an unchanged display. Leave all image measurements empty on that row. Only complete images advance the crop index. Never infer idle rows or repeat pixels to fill a gap.

The checker reports how many nominal refreshes were missing inside gaps that fit a whole number of refresh intervals within 0.25 ms. It counts irregular gaps separately. For each gap it compares the measurements at the two endpoints, including the exact title crop and page colors when supplied. A separate count covers gaps with an explicitly idle endpoint. Matching measurements cannot establish what happened between samples. Every gap still fails the check.

On 27 December 2026 we rechecked the three complete wireless recordings from the delayed frame comparison. The original delayed run had 268 gaps with matching endpoints and 22 with different measurements. The revised delayed run had 275 and 8, and the ordinary run had 278 and 8. All three lacked 348 nominal refreshes apiece at 60 Hz. No interval ended or started with an idle sample. Both revised runs still lacked coverage across every observed counter change.

For the eight alternating turns, run the following from the repository root. Set the rate to the measured refresh rate for the display. Check a common 60 Hz budget separately when comparing screens.

```sh
swift apps/panel/Scripts/check-preview-frames.swift frames.csv --check-spread-sync --title-crops crops --require-alternating --refresh-hz 60
```

This mode checks trials 1 through 8 in order on the same display and OS version. Each trial uses the gesture `turn`. Repeat `next`, `previous`, `down`, `up` twice, alternating 22 → 24 and 24 → 22. Keep recording for at least 200 ms after both the destination spread and its title appear. This observation period is separate from the input deadline, which still starts when the fingers lift. A truncated run, an unexpected direction or an early stop fails even if every saved counter looks correct.

###### Continuous recordings

Use one clock when a single recording spans the whole fixture. Put `--continuous` after `--require-sequence`, `--require-returns` or `--require-alternating` and before `--refresh-hz`.

```sh
swift apps/panel/Scripts/check-preview-frames.swift frames.csv --check-spread-bands --title-crops crops --require-alternating --continuous --refresh-hz 60
```

Set `Elapsed ms` to zero once, at the first complete image. Subtract that same display timestamp from every subsequent update. Each trial starts on a complete image of its starting spread. Keep any idle updates before that image in the preceding trial. Number the title crops from zero within each trial.

The checker carries the refresh interval, accumulated drift and previous measurements across trial boundaries. It reports boundary gaps separately and includes them in the total. A timestamp reset, repeat or reversal invalidates the recording. For separate recordings, omit `--continuous` and start each trial at zero. Their intervening time cannot be checked.

###### Interpreting the results

The counter and spread disagreement total counts each readable image once. It includes a previous label still visible after the spread changes, a new label appearing early and any other page number that disagrees with the spread. A counter can be stale and also regress in the sequence. Do not add those category totals. White, mixed and incorrectly ordered pages have separate checks.

With both `--check-spread-sync` and `--refresh-hz`, the checker measures the first visible spread change separately from title changes. It needs an intact origin image immediately before the first intact destination image. A white, mixed or incorrectly ordered image between them makes that interval unavailable. Actual idle ticks can bridge two images. Any missing refresh between those images still counts as a gap. In the installed wireless split run, all eight title changes had gaps while seven visible spread changes had gaps.

The checker reports image intervals separately from refresh intervals. Unsupported statuses, repeated timestamps and malformed idle rows invalidate the recording and return 2. For valid samples, a visible failure returns 1 even if coverage is incomplete. The checker reports any gaps and cumulative drift on standard error in either case.

With no observed visual failure, the checker returns 2 for updates more than 0.25 ms late or when smaller delays within a turn accumulate to a nominal refresh within that tolerance. For example, 72 intervals of 16.9 ms span 1,216.8 ms, about 73 periods at 60 Hz. This fails the requested recording rate even though each interval passes individually. It does not establish which physical refresh was missed. Check each recorded turn from before the gesture to after the counter settles. The checker cannot detect missing time outside those boundaries.

To verify the page numbers independently from saved title crops, run `swift apps/panel/Scripts/check-preview-frames.swift frames.csv --check-spread-sync --title-crops crops`. This mode is for the 28-page color fixture with recorded selections from 10 through 27. Use one directory per display and recording.

- Save unmodified, equal-sized 8-bit grayscale PGM crops in binary P5 format with a three-line header. Use the same title region and color channel for samples and references.
- Supply settled titles `ref-10.pgm` through `ref-27.pgm`. If the window changed focus, supply the other appearance as `active-10.pgm` through `active-27.pgm`. Capture the focused appearance separately and use the dimmed titles as the first set.
- Name frames `<trial>-<frame>.pgm` using the unique numeric trial from the CSV and zero-based sample order within that trial. Keep the `Title match` column. Leave the value empty for an unreadable title. The checker verifies every existing label against its crop and rejects corrupt, ambiguous, reused or unaccounted-for samples.
- Exit 2 means the recording could not be verified. Exit 1 means the samples include a defect. The tool reads only the recorded files and leaves Preview alone.

For the full sequential fixture, append `--require-sequence` after the crop directory. Record each display and each source separately. Use trials 0–7 for 10 → 12 through 24 → 26 and 8–15 for 27 → 25 through 13 → 11. Start the clock at zero on each trial. The checker rejects interrupted runs, skipped or reordered trials, and mixed sources. A short run can still be inspected without this option. Check that Preview restored the original mode and closed the fixture separately.

For a return run, append `--require-returns` instead. Record four holds followed by reversals, then four holds followed by cancellations. In each set use 22 → 24, 23 → 25, 24 → 22 and 25 → 23. Give the outward and return legs consecutive trials from 0 through 15. Use the scenario `undo` for the outward leg and `reversal` or `cancellation` for the return. The simultaneous recording of Preview alone uses `native` throughout. The checker verifies each leg in order and rejects missing legs or mixed recordings.

On 19 December 2026 we tested the eight forward turns from 10 to 26 in a generated 28-page PDF on each display. These turns all require a counter correction in Panel. We compared generated scrolls through the local receiver with direct requests for the intended page in Preview. For four direct requests on each display, we first brought both destination thumbnails into view for at least a second and confirmed the original page was still selected.

| Display | Receiver turns with flicker | Receiver turns with white pages | Direct turns with white pages, thumbnails prepared | Direct turns with white pages, no preparation |
| ------- | --------------------------: | ------------------------------: | -------------------------------------------------: | --------------------------------------------: |
| Air     |                         8/8 |                             0/8 |                                                3/4 |                                           2/4 |
| Dell    |                         8/8 |                             0/8 |                                                3/4 |                                           4/4 |

All 32 turns ended on the expected number. The 781 receiver samples included 46 wrong-number frames. The 865 direct samples included 14 white frames and no wrong numbers. The longest gap was 178.3 ms. Showing thumbnails did not reliably prepare the full pages, so Panel leaves the sidebar alone.

On 20 December 2026 we tried three more ways to reach the intended page in the generated 28-page PDF. Each method covered eight forward and eight backward turns per display. Reading the destination pages’ sizes and positions before Show left a blank page on 7 Air and 4 Dell turns. Asking the scroll area to reveal the far page with `AXScrollToShowDescendant` before Show left blanks on 14 Air and 4 Dell turns. Using Preview’s Go menu (Down or Up) left blanks on 13 turns on the Air and one on the Dell. All 96 turns ended with the correct number and colors. The 1,529 samples showed no intermediate number. All 43 turns with a blank lost the right page going forward or the left page going back. Gaps of up to 1.13 seconds including the time before the action limit the comparison.

We also tested selecting thumbnails through `AXSelectedChildren`. Selecting one thumbnail flashed white on two of eight forward turns. Selecting both and then restoring just the intended thumbnail kept both pages visible across 2,473 samples on the Air and Dell. The counter went straight to the target on all 32 forward turns. On every backward turn it briefly showed the lower number, such as 24 on the way from 27 to 25, regardless of the order of the two thumbnails in the request. Of 32 backward captures, 31 included both endpoints. The other began with the wrong number, so it fails the starting-frame check. This approach also temporarily selects two pages. If focus changes before the correction, an edit could affect both. Panel does not use it.

For the generated color test, append `Left red mean,Right red mean` to the CSV header. Record the average red channel (0–255) in each page's interior sample. Pages 2–3 start below 128 on both sides, pages 4–5 are at or above 128, and the pattern repeats. Use `swift apps/panel/Scripts/check-preview-frames.swift frames.csv --check-spread-sync` for turns of exactly two pages within this pattern. The check fails if the old number remains after both colors change, the new number appears before them, the pages disagree, or the destination is missing. In the generated PDF the right page is brighter by 5–22 red levels after display conversion. The checker enforces this range within each light or dark pair to detect duplicated or swapped pages. Use this option only with that fixture and verify the color range on each display. The counter summary counts each affected image once, including stale and early labels even when the number sequence is valid. For each affected turn it prints the time, zero-based image index and label of the first issue. The spread diagnostics and white frame counts remain separate. Lag is the first sampled time of the new number minus the first sampled time of the new pair of colors. Idle intervals between captured frames can affect this estimate.

For partial redraws, use `--check-spread-bands` in place of `--check-spread-sync`. Sample the upper and lower interiors of each page independently at the same timestamp. Replace the two mean columns with `Upper left red mean,Upper right red mean,Lower left red mean,Lower right red mean`. The same fixture, title crops, sequence checks and refresh options apply. Leave all four values empty on idle updates.

For example, a turn from 22 to 24 may show red values of 210 and 222 above, with 54 and 66 below. Whole-page means of 132 and 144 would look like a complete destination. The four measurements identify the split and fail the check even when the counter reads 24. A split is reported separately from a wrong counter. That sample cannot establish the time of a complete spread change.

##### Unlocked Air recording on 24 December 2026

We compiled the receiver from `e0b9b11` and sent it 48 local gestures over the generated 28-page PDF. We also tried a single Show action for the desired selection on 16 matched transitions, once with a page index check alone and once with additional character count and visible range reads on the other page. The order was reversed on the second pass through the same open document, so previously drawn pages may have affected timing. The experiment did not read page text.

| Method                                  | Frames | Turns | Turns showing the neighboring number | Neighboring frames | Old number over new pages | White frames |
| --------------------------------------- | -----: | ----: | -----------------------------------: | -----------------: | ------------------------: | -----------: |
| Link, two actions                       |  1,732 |    32 |                                   26 |                 38 |                        27 |            0 |
| Link, selection already on the far side |    861 |    16 |                                    0 |                  0 |                         7 |            0 |
| Experiment, one action with index check |    711 |    16 |                                    0 |                  0 |                         3 |            7 |
| Experiment, one action with extra reads |    669 |    16 |                                    0 |                  0 |                         2 |            3 |

The checker verified all 3,973 title samples against the recorded title crops. The largest sampling gaps were 33.3 ms for Link and 66.7 ms for the experiment. All 80 turns ended on the requested number with the expected page colors. Four of the five 22 → 24 Link turns showed 25 briefly. The extra-read experiment showed the right page white for one frame on 22 → 24. Both recordings failed the strict synchronization check. The one-action experiment remains outside Panel.

These measurements cover the local receiver on the built-in Retina screen. The Dell was absent from the Air’s display list. Both runs restored Continuous Scroll and closed the generated document.

##### Localized counters and PDFKit page changes

Link checks the total in a two-number counter against the document’s page count. It compares the selected number with both visible page labels when the labels differ only in their numeric field. For example, in the Korean title “24/25페이지” the text “25페이지” describes the total. Choosing the complete matching label would select the wrong page.

We paired the installed Preview and PDFKit translation templates for 43 locales on the Air. Across 2,580 generated cases with a left, right or stale selection, the previous parser chose the wrong side 12 times, accepted 12 stale counters and missed 456 valid selections. The new parser handled all cases. Replaying the existing Air and Dell samples reproduced the threshold results below. The templates test parsing separately from live Accessibility and the timing of title updates.

In a hidden test window, we asked Apple’s PDFKit to show page 25 and then page 24 without waiting between requests. PDFKit notified observers of page 25 before the first call returned at 51 ms and page 24 before the second returned at 93 ms. Both notifications reported the same visible spread. Removing the delay alone cannot prevent the intermediate selection.

We then tested a single request for the chosen page with 24 pairs of fresh PDFKit documents. Each pair used the same turn in both runs. One run also queried the other page’s character count and visible character range about 100 ms before the request. All 48 runs produced exactly one selection notification for the requested page. We recorded the first native drawing callback to finish for each page. Reading the metadata reduced the time to both callbacks in 10 of 24 pairs. The median paired difference was 3.18 ms slower. Link omits these extra reads. These offscreen checks cannot tell which frames Preview presented on either monitor.

##### A new swipe while the counter is settling

A title from the previous spread does not identify either visible page. In the last two after-build captures, the target page colors were present in 1,145 Air samples and 447 Dell samples. Of those, 51 Air titles and 27 Dell titles still belonged to the preceding spread. In another 85 Air samples and 38 Dell samples the title belonged to the adjacent page. White samples are excluded from these counts.

We replayed those 201 visible mismatches as hypothetical starting points for a second swipe. The simulation used the last sample at or before 90 ms after the starting frame, with a maximum age of 45 ms. It excluded 36 cases where a sample was too old. The 165 remaining cases used simulated Accessibility responses based on the recorded digits. At the threshold, 101 identified the intended side, 60 still identified the adjacent page and four still had an unrelated title. All 161 simulated reversals restored the side identified at the threshold. These are overlapping samples from recorded swipes, not 165 separate live gestures. The measured title pixels do not establish when Accessibility reports the same value.

The mock also covered 36 combinations of side, direction, settled and changing labels, absent titles, replaced pages, a changed page count, window focus and viewport size. It exercised 12 returns and a zoomed document. These checks establish the page requests under simulated conditions. They cannot establish that Preview has stopped displaying an intermediate number or a blank page.

##### Page identity and counter checks on 24 December 2026

Panel reads a visible page’s role, index, position, size and localized label together. It checks both visible pages against the document’s children and verifies the index of each destination before navigating. If the visible pair changes during this check, the gesture stops. For titles with Preview’s “ – ” separator, Panel looks only after the filename. It ignores partial numbers such as “Page 3” inside “Page 30”.

For the local receiver test, Preview displayed a generated 28-page PDF. The first 16 gestures moved from 10 through 26 and back from 27 through 11. Another 16 alternated between 18 → 20 and 21 → 19, then 22 → 24 and 25 → 23. Each gesture sent five 19-point changes spaced 18 ms apart. The recorder waited for the starting selection and both page colors before beginning each gesture. It saved each subsequent toolbar title and both page measurements, including failures.

During a build we checked the batched reads before moving the final identity check after layout validation. All 64 turns reached their targets. The Air showed an intermediate number on 29 turns, with 98 incorrect counter frames and two white frames in 968 samples. The Dell showed an intermediate number on 29 turns, with 105 incorrect counter frames and nine white frames in 1,073 samples.

We repeated the test after the build with the final checks in place. We added 16 turns starting from the other side of the spread, from 11 through 27 and back from 26 through 10. Those turns select the far page directly. Each recording used its own reference titles. The Dell was attached to the Air. These results exclude physical input and wireless transport.

| Display and action count | Samples | Final page and colors | Turns with adjacent number | Adjacent frames | Stale frames | White frames |
| ------------------------ | ------: | --------------------: | -------------------------: | --------------: | -----------: | -----------: |
| Air Retina, two          |   1,085 |                 32/32 |                      29/32 |              91 |           34 |            8 |
| Air Retina, one          |     574 |                 16/16 |                       0/16 |               0 |           17 |            0 |
| Dell SE2726D, two        |     360 |                 32/32 |                      28/32 |              38 |           20 |            0 |
| Dell SE2726D, one        |     170 |                 16/16 |                       0/16 |               0 |            7 |            0 |

The counter briefly displayed 25 during all five 22 → 24 turns on each display. The Air recorded 18 samples showing 25 and the Dell recorded eight. On one Air turn the right page was white for seven samples. The other Air white frame appeared on 23 → 21. A stale frame shows the previous number after both new pages appear. This occurred even with one request. All four groups failed the strict frame check.

The largest sample gaps were 116.7 ms on the Air and 771 ms on the Dell. Gaps include periods with no recorded display updates, so a zero count cannot rule out shorter flashes. The timing difference between displays does not establish a speedup. Both windows returned to Continuous Scroll.

##### Preview menu commands and Link on 24 December 2026

Preview exposed horizontal and vertical page actions on its scroll area. All eight attempts on fitted spreads returned `attributeUnsupported` and left the page unchanged. Preview listed individual pages in navigation order. The destination rectangles occupied the same positions as the visible ones.

We then compared Preview’s Next Item and Previous Item commands with the receiver in `0cbaf8e`. Each display used a single Preview window and the same 28-page fixture. For a forward pass from 10 to 26 we used the menu, then Link for the backward pass from 27 to 11. For the second pass we reversed which method went first in each direction. Each Link turn used five 19-point changes at 18 ms intervals. We selected the menu commands through Accessibility. The test used local input and sampled the title and two interior patches with ScreenCaptureKit.

| Display and method | Samples | Turns showing an adjacent number | Adjacent frames | Turns with white samples | White frames | Settled by last sample |
| ------------------ | ------: | -------------------------------: | --------------: | -----------------------: | -----------: | ---------------------: |
| Air, menu          |     337 |                             0/16 |               0 |                    14/16 |           14 |                  16/16 |
| Air, Link          |     432 |                            11/16 |              27 |                     0/16 |            0 |                  16/16 |
| Dell, menu         |     378 |                             0/16 |               0 |                    10/16 |           22 |                  15/16 |
| Dell, Link         |     517 |                            14/16 |              41 |                     1/16 |            8 |                  16/16 |

On 22 → 24 the Air menu recording showed the right page white once. The Dell menu recording ended with the title still on 22 and the right page white after 11 white samples. Preview subsequently reported 24 through Accessibility. On that turn Link showed 25 for four frames on the Air and three on the Dell. Neither Link recording showed white on 22 → 24. The maximum sample gap was 173.6 ms. Both methods failed the strict frame check. Panel continues to use targeted page actions.

An earlier Air pass ended one Link turn on 18 when the expected page was 20. A direct request for 20 during reference collection also reported 18. We excluded that recording because reference collection failed. In the matched run the setup re-read the page by index and checked its window and index before requesting it. The earlier failure did not recur. Its cause remains uncertain.

##### Releasing during a Two Pages turn on 24 December 2026

We sent a 100-point move to the local Link receiver, then moved 50 points back and lifted while Preview was processing the first Show request. The test scheduled the return 5 ms into that request and checked that it ran before Show returned. The four turns on each display were 10 → 12, 22 → 24, 25 → 23 and 13 → 11. We also repeated the 16 consecutive turns described below. Preview drew the generated 28-page PDF on the Air and its attached Dell. These measurements exclude wireless transport and physical input.

| Display and gesture     | Samples | Correct final page and colors | White frames | Turns showing the adjacent number | Frames showing that number | Frames with the old number over new pages |
| ----------------------- | ------: | ----------------------------: | -----------: | --------------------------------: | -------------------------: | ----------------------------------------: |
| Air, partial retreat    |     118 |                           4/4 |            0 |                               3/4 |                         10 |                                         2 |
| Dell, partial retreat   |     116 |                           4/4 |            0 |                               2/4 |                          8 |                                         2 |
| Air, consecutive turns  |     458 |                         16/16 |            0 |                             14/16 |                         23 |                                        14 |
| Dell, consecutive turns |     492 |                         16/16 |            0 |                             14/16 |                         30 |                                         9 |

Before the change, two of four Air turns and three of four Dell turns returned to the starting page. We repeated the original Dell recording because its title samples were unreadable and one gesture missed the spread route. The updated receiver kept the requested spread on all eight partial retreats. On 22 → 24 in the consecutive run, Preview still showed 25 for two sampled frames on the Air and four on the Dell. The strict frame check failed on both displays. The largest sample gap was 166.7 ms. Shorter defects may have escaped capture.

##### Follow-up on the committed receiver

We repeated the 16 consecutive turns and four partial retreats against `0cbaf8e`. We added four cases where a new stationary contact began during the turn before the first contact sent a lift. Each display used its own reference titles.

| Display      | Samples | Final selection and colors | Turns showing the adjacent number | White frames | Frames showing 25 on the ordinary 22 → 24 turn |
| ------------ | ------: | -------------------------: | --------------------------------: | -----------: | ---------------------------------------------: |
| Air Retina   |     790 |                      24/24 |                             20/24 |            1 |                                              3 |
| Dell SE2726D |     719 |                      24/24 |                             17/24 |           16 |                                              5 |

On the Air, a partial retreat from 10 to 12 briefly left the right side white. Two Dell recordings had unreadable toolbar titles during the first five turns. We retained their page checks separately. One had nine white samples on a partial retreat from 22 to 24. The other had 16 across five turns, including two ordinary turns. Increasing the reference delay and reversing the order left the same first five titles unreadable and 16 white samples. The strict check still fails. Reaching the correct final page does not guarantee that every intermediate frame was correct.

For the Dell row we moved the five turns starting on pages 10 to 18 after the other eleven ordinary turns. The window title dimmed when Preview lost focus. We retained the title crops and collected an independent set of focused references for pages 10 through 27. For each page we took the smaller mean absolute error across its two appearances, then compared the two best distinct page numbers. Each appearance used only pixels whose intensity varied by more than 35 across its references. We still required error below 1 and a lead above 1. This identified 603 focused and 116 dimmed samples without changing any previously recognized number. No samples were discarded. The largest gap between samples was 50 ms on the Air and 111.1 ms on the Dell.

All 32 ordinary swipes in the matched runs finished on the intended selection without white samples. Each display showed a white right page for one sample on a partial retreat from 10 to 12. The remaining 15 white samples came from two Dell turns with an interrupted contact, including one sample before the spread changed. The recordings establish a remaining rendering problem but do not isolate its cause.

In a separate Air experiment, requesting the same thumbnail twice changed the page on only two of 16 turns. Another test revealed the far page first. The sidebar still reported the old selection when the new pair was visible, so the test stopped before modifying the selection. Panel leaves the sidebar alone.

##### Sequential counter checks on 24 December 2026

On the Air, repeating 22 → 24 and 25 → 23 after Preview had painted both spreads concealed a rendering problem. Showing the desired page through its content group left no white frames in that short test. Over consecutive spreads it left at least one white sample on all 16 Air turns and on 8 of 16 Dell turns. Directly showing the intended page twice also left white frames on all 16 Air turns. Inspecting the partner’s content geometry before showing the intended page left white frames on 7 of 16 Dell turns. Using the deepest available Show action on the partner after revealing the far page left the wrong final selection on all seven Dell turns ending on pages with selectable text. None of these alternatives is enabled.

We repeated the sequence through the local receiver from `1eb0578` on both displays. Each trial sent five horizontal changes of 19 points in the direction of travel, spaced 18 ms apart. Eight turns from 10 through 26 and eight back from 27 through 11 required a counter correction. The two columns for intermediate numbers exclude stale starting labels. A turn can have both.

| Display               | Samples | Turns with an intermediate number | Frames with an intermediate number | Old number on the new spread | White frames | Correct final number and colors |
| --------------------- | ------: | --------------------------------: | ---------------------------------: | ---------------------------: | -----------: | ------------------------------: |
| Air Retina            |     514 |                             15/16 |                                 34 |                    15 frames |            0 |                           16/16 |
| Attached Dell SE2726D |     404 |                             16/16 |                                 33 |                     8 frames |            0 |                           16/16 |

For 22 → 24, the Retina capture showed 25 for five samples and the Dell for three. No frame had a missing title match. Both sides retained the expected color order. The largest gap between captured updates was 180.6 ms. These captures establish visible errors. They cannot exclude additional errors between samples. A separate Dell probe that checked character count before choosing the counter action also showed 25 for five samples. It left the receiver unchanged.

##### Same-window 22 → 24 comparison on 23 December 2026

The receiver reads each element’s position and size together, rejects incomplete geometry and uses the page returned by the current visibility check for the optional counter lookup. It checks cancellation again after reading the visible pair and before checking focus. Preview still needs two Show actions when page 25 must paint first and page 24 must remain selected.

We alternated the previous and revised receivers in one Preview window per display, with eight turns per version. Each generated swipe sent five horizontal changes of −19 at 18 ms intervals. The 28-page test PDF had selectable text over scans on pages 20–28.

| Local receiver          | Turns showing 25 | Frames showing 25 | Median time from first packet to first sampled 24 |
| ----------------------- | ---------------: | ----------------: | ------------------------------------------------: |
| Air Retina, previous    |              6/8 |                10 |                                          184.5 ms |
| Air Retina, revised     |              8/8 |                 9 |                                          180.6 ms |
| Attached Dell, previous |              8/8 |                16 |                                          203.1 ms |
| Attached Dell, revised  |              8/8 |                10 |                                          193.5 ms |

All 32 turns ended on 24 with both page colors correct. The 925 samples showed no white page. The largest gap between samples was 133.3 ms, so the timing differences do not establish a consistent speedup. The counter still flickers. In separate checks, all 24 reversal and cancellation gestures returned to the original selection. Both displays preserved the document boundaries and allowed zoomed panning in either direction within the same spread.

These measurements exclude wireless transport. In a separate Universal Control experiment with another Mac, macOS accepted three pointer handoffs, but the receiving test window recorded no scroll or swipe during those intervals. That leaves no comparable Universal Control page turn.

##### Testing a temporary counter on 20 December 2026

In a standalone test, ScreenCaptureKit sampled the counter line of a generated PDF in Preview. A click-through AppKit panel kept that line visible while the receiver changed spreads. In simultaneous recordings of 32 turns, Preview showed an intermediate number on 24 turns. The combined view showed none. An earlier variation with two recording streams caught a white frame during one backward turn.

We then sampled the combined view alone, including reversals and cancellations. We repeated the Dell reversal and cancellation run to include the starting numbers missing from two recordings. All 64 turns ended with the correct number and both page colors. None of the 985 samples showed an intermediate number or a white page. The longest gap was 729 ms including idle time before a swipe.

| Display       | Turns with the old number over the new spread | Frames with the old number over the new spread | Median observed lag | Maximum observed lag |
| ------------- | --------------------------------------------: | ---------------------------------------------: | ------------------: | -------------------: |
| Air Retina    |                                         29/32 |                                            117 |            166.7 ms |             383.3 ms |
| Attached Dell |                                         28/32 |                                            102 |            111.1 ms |             263.9 ms |

Keeping the previous number visible still leaves a measurable mismatch. The prototype requires screen capture access. Panel does not use it.

##### Incomplete spread checks on 18 December 2026

We simulated Preview withholding page 4 on a swipe from 2. The previous receiver selected 5. With `87b6ce1`, Preview stayed on 2 and then moved to 4 when we repeated the swipe with both references present.

With complete pairs, we replayed 48 transitions each on the Air and attached Dell, including text over scans, reversals and cancellations. All 96 ended on the intended page with both colors correct. None of the 3,061 sampled frames showed a white page. One Dell sequence lacked its final title reading and was repeated. The largest sample gap was 58.4 ms. Preview still briefly showed the adjacent number on 23 Air turns and 14 Dell turns. We also verified both document boundaries and zoomed panning.

##### When the intermediate number appears

We compared ScreenCaptureKit display timestamps with the receiver’s monotonic clock around the two native Show calls in `87b6ce1`. A separate run on the Air and attached Dell covered 64 turns, split equally between the displays. All 32 one-action turns went directly to the intended number. The other 32 split into two groups.

| Page contents   | Median time between actions | Median second action | Turns showing the adjacent number |
| --------------- | --------------------------: | -------------------: | --------------------------------: |
| Scans           |                      3.8 ms |               6.8 ms |                             11/16 |
| Text over scans |                      4.2 ms |             109.2 ms |                             16/16 |

On scans, the first sampled frame with the adjacent number always came after the second call returned. On text over scans, it came during that call 15 times and before it once. The timing measures the first captured frame, which may lag the visible change. All 64 turns settled correctly and none of the 1,981 samples showed white. Samples were up to 44 ms apart on Retina and 523 ms on the Dell. A successful call alone does not establish which number Preview has painted.

##### Selectable text and scans on 18 December 2026

With `0ccca50`, Preview accepted Show on a visible text group but could leave the counter on page 5 after a turn from 2 to 4. In `da69333`, Panel checks the group’s role, parent and size together. It uses the whole page for visible text. The fast path for scans still requires one zero-sized group with a matching parent and a Show action. Panel does not read the text.

We generated a 68-page test document with identical selectable text on a solid background and over large JPEG scans. We also repeated the scan-only test below. The local receiver ran generated scroll sequences in both directions from both starting selections. We matched the toolbar crop against settled page numbers on each display and checked both page interiors for white frames. Each display contributed 16 transitions with text, 16 with text over scans, 24 with scans alone and 8 on reversal or cancellation, counting both legs.

| Display                          | Final page and colors correct | White page observed | Adjacent number observed | Median when visible |
| -------------------------------- | ----------------------------: | ------------------: | -----------------------: | ------------------: |
| Air Retina                       |                         64/64 |                0/64 |                    30/64 |             24.0 ms |
| Dell SE2726D attached to the Air |                         64/64 |                0/64 |                    25/64 |             18.1 ms |

The 4,313 samples included 138 frames with the other page number. The median when visible was 16.8 ms on ordinary scan-only turns and 93.4 ms on text over scans. The longest observed transition was 177.2 ms. The largest sample gaps were 60.2 ms on Retina and 57.0 ms on the Dell. Shorter flashes can fall between samples. These checks exercise the receiver on one Mac, without wireless transport or a physical trackpad.

All 64 turns that needed one Show action went directly to the selected number. Of the 64 turns that needed a second Show action, 30 of 32 on Retina and 25 of 32 on the Dell briefly showed the other number.

In a separate experiment we wrapped both actions in an [AppKit animation group](https://developer.apple.com/documentation/appkit/nsanimationcontext) and a Core Animation transaction with implicit animations disabled. These group changes on the calling thread. Preview still displayed the adjacent number in 12 of 24 attempts on Retina and 6 of 16 on the Dell. One Air swipe passed through as a scroll. The repeat completed all eight turns but still had four counter flashes. We excluded this experiment from Panel.

A direct request for the intended page avoided the intermediate number. It left the far page white on all six text-over-scan turns on the Air and none of the six solid-background turns. The two sets had the same accessible text geometry. Text availability alone cannot identify a safe direct turn.

The receiver also stopped at pages 1 and 68 on the Dell and turned inward to 3 and 66. While zoomed, the same horizontal input panned within pages 6–7 on both displays. The document moved 250 points on the Air and 237 points on the Dell, then moved back on the opposite swipe.

##### Reversals and cancellations on 18 December 2026

We replayed generated gestures through the local receiver on the Air. The Dell SE2726D was connected as its external display. For each display we turned forward eight times and back eight times from each of pages 2 and 3. We also started on 3, moved to 5 and returned without committing the turn, then repeated from 10 to 8. Each direction included two reversals and two cancellations. The table counts both the outward and return transitions. We checked the starting page before each run and compared the captured toolbar digits with settled numbers on the same display.

| Receiver build and display | Correct final page and colors | White page observed | Adjacent number observed | Median when visible |
| -------------------------- | ----------------------------: | ------------------: | -----------------------: | ------------------: |
| `6c3daac` on Retina        |                         48/48 |                0/48 |                    20/48 |             16.9 ms |
| `6c3daac` on Dell          |                         48/48 |                0/48 |                    14/48 |             13.8 ms |

With `ea69b4e`, all 16 return legs showed a white page. Using the far page on return reduced this to 0/16. The tradeoff is a brief adjacent number on 11 of those 16 returns. Regular turns still showed it on 23/64 transitions. ScreenCaptureKit sampled 1,889 frames in the updated runs. The longest gap between samples within a window of measurement was 52 ms on the Air and 275 ms on the Dell. These results cannot exclude shorter flashes between frames.

In separate trials, repeating a request for the desired page and selecting it through a visible thumbnail still exposed blank paper. Responding to Preview’s Accessibility notifications left intermediate digits visible on both displays. Neither experimental path is part of Link. A complete fix needs to show the original number followed by the intended number, keep both pages painted and restore the selected page on cancellation in both directions.

##### Counter timing on 18 December 2026

We compared the receiver from `564f15c` with `3cfa3f0` using the same 68-page scan in Two Pages. For the first three rows and each receiver we replayed eight generated swipes forward and eight back from page 2 and then from page 3. We checked the final number in Preview’s window title, the color on both pages and the toolbar digits in the recorded frames. The Dell was attached to the Air. The third run on the Air overlapped a release build. The last row repeats the 16 turns from page 3 after a gap in the Retina capture.

| Air display and workload | Previous median | Updated median | Updated turns showing the other number | Updated turns with a white page |
| ------------------------ | --------------: | -------------: | -------------------------------------: | ------------------------------: |
| Retina                   |           65 ms |          33 ms |                                  14/32 |                            0/32 |
| Dell                     |           66 ms |          12 ms |                                   9/32 |                            0/32 |
| Retina during build      |          130 ms |          32 ms |                                  12/32 |                            0/32 |
| Retina repeat            |           85 ms |          30 ms |                                   7/16 |                            0/16 |

Medians include only turns with a sampled intermediate number. We matched each 32 × 18 point grayscale toolbar crop to the settled starting, adjacent and target page numbers on the same display. We used a maximum mean absolute difference of 1.6 on a scale of 0–255. Duration runs from the first sample of the adjacent number to the next change, using the display timestamps. This is a different measurement from the earlier 113 ms estimate, which counted any intermediate toolbar change.

All 112 updated turns ended on the expected page with the expected colors. None of the 3,063 sampled frames showed a white page by the threshold below. Preview can still show the adjacent number. The first Retina pass had a 663 ms sample gap and an estimated 334 ms counter transition. During the repeat, the largest gap inside a turn was 39.4 ms and the longest observed transition was 34 ms. Short flashes may fall between samples.

A direct request for the desired page removed the intermediate number but flashed white on all four forward trials. In an earlier trial during compilation, inspecting offscreen content groups before the turn coincided with white frames in 7 of 40 turns. The final implementation leaves offscreen content groups alone and only checks the partner after Preview exposes both pages together.

##### Earlier Two Pages counter checks on 18 December 2026

The Air ran Preview on its Retina display and on an attached Dell SE2726D. We used the 68-page scan described below. A generated discrete Quartz swipe in Preview provided a reference for the counter. The Panel runs used generated phased scrolls through the local receiver. The final run on each display covered 32 forward turns from page 2, 12 backward turns from 26 and four turns each way from 3.

| Display | Reference counter matches | Previous Panel (a4800b3) | Updated Panel (564f15c) | Updated turns with white frames |
| ------- | ------------------------: | -----------------------: | ----------------------: | ------------------------------: |
| Retina  |                     16/16 |                     0/16 |                   52/52 |                            0/52 |
| Dell    |                     16/16 |                     0/16 |                   52/52 |                            0/52 |

Both page colors also matched after all 104 turns. ScreenCaptureKit sampled 2,385 frames in the measurement windows. The toolbar crop differed from both the starting and settled values for a median of 113 ms on the 66 turns with an intermediate state. This measures a visual change, not recognition of every digit. Preview controls the actual painting. Short flashes can fall between samples. Earlier runs with the initial counter correction showed white pages under load and a missed selection when a 60 ms visibility check expired.

The locked mini ran 33 Preview tests through Rex. These checks did not include its display, a live Link handoff or physical trackpad input.

##### Earlier image-heavy spread checks on 18 December 2026

We generated 68 colored PDF pages with a 2580 × 3620 JPEG on each. Each Mac started on pages 2–3, took 16 forward turns with Preview’s discrete swipe, returned through the same spreads with Panel, then took 16 forward turns with Panel (`a4800b3`). All runs reached the expected spreads. The table counts turns where either page flashed white. The Air ran the receiver locally. For the mini, Link carried both the generated discrete swipe and the two-finger scroll sequence. We observed the mini through Screen Sharing.

| Receiver | Preview forward | Panel forward | Panel backward |
| -------- | --------------: | ------------: | -------------: |
| Air      |           16/16 |          0/16 |           0/16 |
| Mini     |            4/16 |          0/16 |           0/16 |

ScreenCaptureKit sampled an interior region of each page and the upper margin. A page region counted as white when at least 80% of sampled pixels had red, green and blue values of 245 or more. Both page regions had to change to the expected color to confirm a turn. The 96 turns included 3,087 sampled frames in the measurement windows. The longest observed white intervals were 50 ms on the Air and 32 ms in the mini viewer. Shorter flashes can fall between samples, especially over Screen Sharing. The passes used generated input and a fixed test order. PDF caching and decoding time can affect results.

In an earlier mixed pass on the mini, 5 of 8 forward turns with the old first-page target showed a white frame. Selecting the far page requires one [native Accessibility action](https://developer.apple.com/documentation/appkit/nsaccessibility-swift.struct/action/scrolltovisibleaction) per turn. Panel leaves rendering to Preview.

##### Two Pages checks on 17 December 2026

With the receiver from `3a1a45f`, the Air’s test spread changed before lift, held through a pause of more than a second and returned on reversal. The first page stopped at the document boundary. Zoomed swipes moved horizontally within the same pair of pages. In a separate baseline, sending phased pixel scrolls directly to Preview produced elastic movement without changing the fitted spread.

On the mini, we sampled two page regions and the upper margin in Screen Sharing. We sent generated gestures over Link from the Air. These measurements include the viewer’s delay and exclude physical trackpad recognition.

| Gesture in Two Pages                     | Result observed in the viewer                               |
| ---------------------------------------- | ----------------------------------------------------------- |
| Horizontal, Preview in front             | The spread changed 587 ms and 541 ms before lift.           |
| Vertical, Preview in front               | The spread changed 435 ms and 568 ms before lift.           |
| Horizontal, Preview in the background    | The spread changed 487 ms and 514 ms before lift.           |
| Reverse without lifting, both directions | The original spread returned 292 ms and 162 ms before lift. |

The upper margin stayed dark in these checks. Before the change, up to 44% of the sampled margin turned white during a background swipe. A separate transient appeared inside the right page. Its sampled region was mostly white for about 98 ms on the first forward turn. A discrete Quartz swipe to another spread showed a similar patch for about 17 ms. Repeating the forward turn with a discrete swipe showed no patch. These observations do not establish the cause or rule out longer redraws.

##### Continuous Scroll comparison on 17 December 2026

We recorded cropped Preview windows showing identical striped PDFs. Each run used 15 generated page turns and an out-and-back trace. The sequence included flicks, momentum, small pointer movements at lift and a swipe with two holds. The Air ran the local receiver. The mini received the Air’s generated events through the signed Link apps. We checked the network interface on both Macs.

| Receiver and build           | Motion before lift | Median start | Slowest start |
| ---------------------------- | -----------------: | -----------: | ------------: |
| Air local, `075ec88`         |              16/16 |        13 ms |         38 ms |
| Mini direct Wi-Fi, `075ec88` |              16/16 |        24 ms |         52 ms |
| Mini direct Wi-Fi, `707542b` |              16/16 |        26 ms |         36 ms |
| Mini LAN, `707542b`          |              12/16 |        46 ms |        389 ms |

Each focused run turned exactly one page for each intended turn, returned to the same page after reversal, and finished on page 12. Separate zoomed checks showed the stripes moving horizontally in both directions while the page number stayed at 12. One additional LAN recording left Screenshot in front. All gestures stayed on page 1 in that run, so it is excluded from the focused measurements.

Start is the estimated time from the first generated sample until two successive captured frames show change, timed at the first frame. We sampled the PDF below a clock strip, using a mean absolute color change greater than 3 on a 0–255 scale. The final direct run had clock offsets of 33.7 and 32.8 ms before and after recording. Timing precision is limited by clock alignment, capture cadence and display refresh. These short, sequential runs exclude physical trackpad recognition. Network conditions and the selected route can change between sessions.

#### Preview and scroll follow-up

The Air ran macOS 27.2 and the mini ran macOS 26.7.4. These tests used generated native events and a disposable striped PDF. They exclude physical trackpad recognition.

- Preview can absorb part of a pinch while laying out the page. For two reciprocal pinches within two seconds at the same point, Panel can compare the first page’s size before and after. The measurement runs off the input thread and never reads document text. It skips a late starting measurement, a different page, changed proportions, an error at or below half a point, or a correction over 20%. It sends at most two more magnify updates before the end phase. Interrupted gestures cancel the check. A slow or unavailable Preview response can still leave drift.
- In five local pairs on the Air, the starting width was 1098.648 points. Each zoom changed the scale and each return was within 0.00001 point of the original. Over Link, a separate zoom on the mini changed stripe spacing from 114.875 to 232.75 pixels and back. Five subsequent reciprocal pairs at mixed speeds ended between 114.875 and 115 pixels, measured in the Screen Sharing window. These are screen measurements, with limited pixel precision.
- Panel moves periodic audio reads off the main thread and combines adjacent, same-direction scroll changes already in a single network read. A simulated 64-frame burst produced three Quartz events, retaining the initial and final phases and all 310 pixels of motion.

Local processing time in milliseconds for that burst, measured separately on each Mac. Each of three runs interleaved both modes and measured 1,000 bursts per mode after warmup. Each column shows the median of the three runs for that percentile.

| Mac  | p95 before | p95 after | p99 before | p99 after |
| ---- | ---------: | --------: | ---------: | --------: |
| Air  |      1.531 |     1.406 |      2.453 |     2.280 |
| mini |      0.637 |     0.622 |      0.985 |     0.931 |

These timings include decoding and Quartz event construction. They exclude posting, network travel, rendering and the audio poll. Some individual p99 and maximum times increased. The runs do not demonstrate an end-to-end latency guarantee.

#### App Exposé with the receiving Mac’s gesture enabled

Panel passes vertical motion, reversals and completion to the Dock without keyboard shortcuts. With the mini’s App Exposé gesture unset, the windows stayed still during both pauses. Panel used the release action described above. After enabling the gesture on the mini and relaunching its Dock, we repeated the same Air → mini sequences. The first Preview window started at 1,122 points wide, held near 1,055 and 1,004 at the two pauses and reached 965 before release. Reversal and cancellation restored both original widths. Swiping up also dismissed the completed overview interactively.

This test used an explicit change to the mini’s gesture preference. Panel leaves system preferences alone. See [Apple’s trackpad settings](https://support.apple.com/guide/mac-help/mchlp1226/mac) and [Mac Mouse Fix’s App Exposé notes](https://github.com/noah-nuebling/mac-mouse-fix/blob/master/Readme.md#L148-L156).

#### Wi-Fi input to presentation

We compared the receivers from `afd1eec` and `3dc2477` in an isolated fixture. An Air sent generated one-pixel scroll updates at a target of 120 per second over an encrypted LinkKit channel to a mini. The mini reconstructed Quartz events and passed them directly to an AppKit view that advanced a Metal strip. The local control used the same view and events on the mini without a network hop. The endpoint was the [drawable presentation timestamp](https://developer.apple.com/documentation/metal/mtldrawable/presentedtime). This measures generated input through presentation in the fixture. It excludes physical input capture, global event injection and arbitrary apps. Apple Universal Control was outside this test.

Each network run sent 415 inputs and excluded 30 warmups. Coalesced inputs share the frame that included their movement. We bounded the clock offset using 30 timestamp exchanges before each stream and 30 after it. The midpoint estimate has up to ±3.6 ms of clock uncertainty assuming negligible drift during each run. We alternated decoder versions in blocks of eight and reversed the order for the second 2.4 GHz block. All timings below are in milliseconds.

| Path                          | Decoder | Inputs | Median |   p95 |    p99 |    Max |
| ----------------------------- | ------- | -----: | -----: | ----: | -----: | -----: |
| Native local on mini          | Direct  |    770 |  11.54 | 14.46 |  15.89 |  21.36 |
| Both on 2.4 GHz               | Before  |  3,080 |  17.96 | 90.90 | 125.78 | 164.74 |
| Both on 2.4 GHz               | Updated |  3,080 |  19.11 | 87.47 | 123.13 | 240.19 |
| Air on 5 GHz, mini on 2.4 GHz | Before  |  1,540 |  18.17 | 92.79 | 106.73 | 122.76 |
| Air on 5 GHz, mini on 2.4 GHz | Updated |  1,540 |  18.25 | 94.10 | 109.01 | 124.53 |

The first block favored the old decoder at p95, and the second favored the new one. During the second block a build was running on the Air. In the mixed-band comparison the test listener stopped after three completed runs. The remaining five ran on another port. The Air returned to its original network afterward. These measurements do not establish a consistent end-to-end improvement.

The updated 2.4 GHz path reached the receiver at p95 in 74.48 ms, before the test view handled the event. Separate peer pings also showed delays over 300 ms. We tested TCP acknowledgment behavior, network traffic classes and extra return traffic. None consistently reduced the stalls, so production network settings remain unchanged.

To isolate decoder cost, we reconstructed the 4,400 read sizes observed in the two 2.4 GHz blocks. Of these, 488 contained multiple updates. After warmup we replayed each batch four times per version in alternating order. Both versions produced identical scroll totals. For the multi-update reads, p95 decode time fell from 45.67 to 32.42 microseconds on the mini and from 155.04 to 22.00 microseconds on the Air. The optimization reuses an identical motion frame only within the same read. It adds no timer and preserves pointer deltas and scroll boundaries.

#### Direct Wi-Fi

A MacBook Air and Mac mini exchanged encrypted LinkKit movement messages over the same Wi-Fi setup. The mini echoed each message immediately without moving the pointer. The Air measured each round trip on its own clock, excluding discovery, connection setup and the first 30 messages per run. The target was 120 messages per second. The order was LAN, automatic, direct, direct, LAN, LAN, direct. Each row pools all measured messages for that route. Times are in milliseconds.

| Route     | Samples | Median |   p95 |    p99 |    Max | Over 50 ms |
| --------- | ------: | -----: | ----: | -----: | -----: | ---------: |
| LAN       |   1,800 |   9.16 | 59.51 | 102.11 | 117.41 |        124 |
| Automatic |     600 |   8.74 | 75.57 | 108.85 | 143.84 |         52 |
| Direct    |   1,800 |   5.22 | 12.49 |  87.56 | 162.52 |         31 |

The automatic trial allowed peer-to-peer connections and still used the LAN. Scoping the Bonjour service to a discovered AWDL interface carried traffic on `awdl0` on both Macs, verified with Network.framework transfer reports. The direct runs had fewer long delays but the single slowest round trip. These figures measure message delivery and echo. They exclude the trackpad, screen presentation and Universal Control.

The option starts off. For an opted-in pair, Link looks for the saved service on a direct interface for up to three seconds. If it finds the service, it keeps the browser alive until the connection authenticates or the attempt ends. Only the first result can start a connection. If discovery finds no candidate, Link uses the LAN. A direct handshake has four seconds to complete. If the direct connection fails or drops, the next retry uses the LAN. An established LAN connection stays in place until reconnection. The receiver advertises over both routes while enabled. [Apple’s guidance on peer-to-peer Wi-Fi](https://developer.apple.com/documentation/technotes/tn3213-moving-from-multipeer-connectivity-to-network-framework) explains the effect on other Wi-Fi traffic.

With the signed Panel app running on both Macs, the mini recorded 10 of 10 generated right-edge entries on each route. The direct connection used `awdl0` on both Macs before the test and the same socket afterward on the Air. We timed the first outward Quartz move on the Air to the first matching pointer position on the mini. The LAN block ran first. Estimated median and maximum times were 8.2 and 267.9 ms on LAN, then 6.6 and 143.6 ms direct. The first entry was the slowest in both blocks. When the mini relaunched with direct Wi-Fi off, the Air reconnected over LAN with its input handler active and no manual retry.

Clock offsets were estimated from separate timestamp exchanges bracketing the blocks, interpolating between midpoints of the possible offsets. The clock uncertainty at each check was up to ±2.6 ms before pointer polling and scheduling delays. The median difference is too small to resolve with this setup. This is a handoff check with generated input, separate from the message benchmark above.

#### Discovery and transfer checks with VEZHAM-1021 on 27 December 2026

We tested the two Airs using temporary native endpoints and fresh pairing codes. The installed apps kept their saved connections. In four instrumented attempts per variant, ending discovery at the first direct match left the connection preparing on `awdl0` until timeout (0/4 connected). Keeping the browser through authentication connected 4/4 times. In separate trials, requiring the interface again or increasing the handshake timeout to eleven seconds each failed to connect. The four-second handshake limit stays in place.

We then linked the probe against the Nx-built LinkKit from `b67089d0` and ran direct, router, router, direct. Both endpoints confirmed the direct interface for both direct trials. Router trials used the peer’s local Wi-Fi address. We timed echoes on the sending Mac’s continuous clock at a target interval of 15 ms. Samples began immediately after connection. The second block ended when the transfers finished. All times are round trips in milliseconds.

| Route    | Block           | Echoes | Median |    p95 |    Max |
| -------- | --------------- | -----: | -----: | -----: | -----: |
| Direct 1 | Before transfer |    260 |  33.58 | 628.12 | 858.36 |
| Direct 1 | During transfer |     35 |   8.91 | 124.39 | 160.24 |
| Router 1 | Before transfer |    260 |  20.56 | 194.53 | 256.37 |
| Router 1 | During transfer |     66 |  20.20 | 228.40 | 289.16 |
| Router 2 | Before transfer |    260 |  18.73 | 199.08 | 262.10 |
| Router 2 | During transfer |     93 |  55.74 | 236.89 | 300.28 |
| Direct 2 | Before transfer |    260 |   6.40 | 629.19 | 853.99 |
| Direct 2 | During transfer |     35 |   7.89 | 122.75 | 145.22 |

Each run verified an ordered sequence of 33 generated messages including pointer movement, drag, keyboard, scroll and momentum on both axes. The receiver accepted only the expected fixtures. It verified the 34-byte UTF-8 message, 262,147-byte file and empty file byte for byte. All four runs reached the final acknowledgement. The probe exercised the channel and transfer protocol. It never posted input, read a clipboard or opened a document.

Startup delays still matter. In four longer trials we compared stopping discovery at authentication with leaving it running. Both policies produced long first-block delays and later spikes. Link stops discovery at authentication. Keep router Wi-Fi as the default. The saved route was unchanged. These results do not measure physical gesture latency or Universal Control.

#### Installed Air to mini route comparison on 27 December 2026

Both Macs ran the same notarized Panel build (`90658b61`). We sampled the mini’s established Panel socket on the Air with `nettop` once a second. We tested direct Wi-Fi first, then turned off **Try direct Wi-Fi** for the mini on the Air and verified the new interface. Each route had one idle run and one run that included a single generated right-edge crossing, movement and return. Panel reported control of the mini and a return to the connected state on both routes.

| Route and run               | Samples | Median (ms) | Max (ms) | Retransmitted bytes |
| --------------------------- | ------: | ----------: | -------: | ------------------: |
| Direct (`awdl0`), idle      |      24 |      183.64 |   258.47 |                   0 |
| Local network (`en0`), idle |      24 |       11.11 |    39.34 |                 164 |
| Direct, with handoff        |      30 |      207.72 |   252.78 |                   0 |
| Local network, with handoff |      30 |       54.25 |   277.28 |                 164 |
| Local network, follow-up    |      60 |       36.58 |    88.88 |                 328 |

Times summarize the TCP stack’s smoothed round-trip estimates over each entire run. Retransmission counts are the change between the first and last sample. The local network had lower medians and the highest single estimate. We kept it for this pair. The observations cover one network and one order of testing. They cannot establish a general route preference, physical input latency or frame presentation time. Secure Input paused keyboard sharing throughout the checks.

#### AWDL latency after pauses

We tested two ways to reduce occasional long delays with the saved pair set to direct Wi-Fi. The separate encrypted echo probe verified `awdl0` on both ends. No message in the probe controlled the other Mac.

For the pause test, the Air sent 48 bursts of 12 movement messages per run. Each pause lasted 1.25–2.45 seconds. We compared Link’s normal heartbeat (A) with an extra ping every 100 ms during the pause (B), alternating ABBA or BAAB within each group of four. A run interrupted by sleep was excluded. The mini reported a locked session during the initial completed run. We repeated the test twice after unlocking it. While locked, the signed app had suspended Link, leaving only the probe on the direct route. The signed apps had an active direct connection during the unlocked runs. The two states are different test conditions.

| Mini state and order | Normal p95 | Extra pings p95 | Normal max | Extra pings max | Over 50 ms, normal / extra |
| -------------------- | ---------: | --------------: | ---------: | --------------: | -------------------------: |
| Locked, ABBA         |     129.19 |           19.26 |     220.14 |          206.77 |                    36 / 12 |
| Unlocked, BAAB       |       5.36 |            5.81 |       7.73 |            8.20 |                      0 / 0 |
| Unlocked, ABBA       |       5.47 |            5.63 |       7.07 |            7.50 |                      0 / 0 |

Each run measured 288 round trips per variant. Times are in milliseconds. The apparent benefit of extra traffic while locked did not carry over to the unlocked sessions. Link keeps the normal heartbeat.

In a separate test we compared the Air’s default [Network.framework service class](https://developer.apple.com/documentation/network/nwparameters/serviceclass-swift.enum) with `.responsiveData` while the real Panel pair remained connected. Each run opened a fresh direct socket and sent 630 messages at a target of 120 per second. We included every message from the first one after the handshake. The order was DRRDRDDR and then RDDRDRRD, where D is default and R is responsive data. The mini echoed with its usual settings. This measures new sockets on an already active radio. It does not measure cold radio startup, physical input or presentation.

| Service class   | Round trips | Median |  p95 |  p99 |   Max | Over 50 ms |
| --------------- | ----------: | -----: | ---: | ---: | ----: | ---------: |
| Default         |       5,040 |   4.23 | 5.56 | 6.98 | 23.63 |          0 |
| Responsive data |       5,040 |   4.25 | 5.57 | 7.23 | 38.78 |          0 |

Times are in milliseconds. Responsive data had the lowest maximum in the first block of eight connections and the highest maximum in the second. Neither change reliably reduced delays during normal use. We kept the default service class.

#### Simultaneous Wi-Fi measurements on 28 December 2026

The Air used the saved VEZHAM-1021 Rex profile for two tests. Temporary LinkKit processes echoed generated movement messages without posting input. The installed apps, their settings and the saved pairing were unchanged. We verified the sockets on `en0` and `awdl0` with `nettop`. All timings here are round trips on the Air’s clock, from just before sending to the matching reply. They exclude setup, physical movement and rendering.

**Separate echoes.** With the Air unlocked, we opened two authenticated connections. Each run had twelve blocks of 480 movements at a target of 120 per second. We used router only (L), direct only (D) or both connections (B), in the orders `LBDDBLBLDLDB` and `BDLDLBBLDDLB`. Both sockets stayed open. In B blocks we alternated which sent first and recorded both replies. All 15,360 replies arrived in order on their respective sockets.

| Replies counted  | Samples | Median ms | p95 ms | p99 ms | Max ms | Over 50 ms |
| ---------------- | ------: | --------: | -----: | -----: | -----: | ---------: |
| Router alone     |   3,840 |      9.54 |  74.52 | 114.57 | 225.48 |        333 |
| Direct alone     |   3,840 |      5.24 |  36.78 | 267.89 | 368.99 |        179 |
| Router in B      |   3,840 |      8.35 |  61.46 |  99.41 | 147.37 |        244 |
| Direct in B      |   3,840 |      5.78 | 145.72 | 279.51 | 339.04 |        366 |
| First reply in B |   3,840 |      5.77 |  17.04 |  33.76 |  82.32 |         11 |

Taking the earlier echo gives an optimistic estimate. An actual receiver has to preserve order across both paths, including any click or key event preceding a movement. A replay of the paired replies accepted only the next movement in order, always taking the first movement of each block from the direct path. That raised the count over 50 ms from 11 to 51.

**Ordered prototype.** In a separate test the Air was locked. The temporary receiver used a direct stream carrying every message. A second encrypted connection could carry copies of consecutive movements. The receiver accepted only the next sequence number and suppressed its later duplicate. Click, key and scroll markers stayed on the direct stream, along with the first movement after each marker group.

We alternated copies on and off across twelve 480-movement blocks, then inverted the order on a new connection. Both directions delivered all 11,520 movements and all 120 markers exactly once in order. The Air received 409 movements first through the second connection. We split out the first two seconds after observing that the last delayed request began 1.82 seconds into a run.

| Time from first movement | Copies | Samples | Median ms | p95 ms | Max ms | Over 50 ms |
| ------------------------ | ------ | ------: | --------: | -----: | -----: | ---------: |
| First 2 s                | Off    |     240 |      5.63 | 409.91 | 508.90 |         67 |
| First 2 s                | On     |     240 |     55.31 | 317.43 | 408.60 |        124 |
| After 2 s                | Off    |   5,520 |      5.18 |   8.56 |  49.97 |          0 |
| After 2 s                | On     |   5,520 |      5.35 |   9.42 |  34.98 |          0 |

Each mode had just one startup interval. All 191 delays above 50 ms occurred in those intervals. The unlocked test also had late spikes, so this finding cannot be generalized across sessions. The extra connection did not consistently improve the ordered result. Panel keeps the single connection and does not delay input at startup. A physical trackpad comparison with Universal Control remains open.

### Physical checks

Use a physical trackpad and watch both screens. Record any unsupported gesture or local action, including the app and macOS version. A decoded event alone cannot demonstrate that a remote app or the Dock accepted it.

- Scroll vertically and horizontally. Stop mid-scroll and verify that momentum does not continue after a handoff ends.
- In Preview, slowly zoom and rotate an image. Reverse the movement without lifting your fingers. Check intermediate sizes and angles.
- In Safari, start a page swipe, reverse it and cancel. Repeat and complete the navigation.
- With two Spaces, swipe halfway, reverse, then release. Check that only the remote desktop moves and settles on the original Space. Repeat with a full swipe and with Mission Control.
- Interrupt a gesture by pausing or disconnecting. Check for stuck animations or stray keyboard events on either Mac.

Treat Spaces and Mission Control as experimental until verified on each supported macOS pair. Review signing, notarization and undocumented gesture and display interfaces before public distribution.
