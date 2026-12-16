# Panel Link for Mac

Use one keyboard and trackpad across your Macs. Pick the screen edges that fit your desk, adjust a remote monitor or speaker, and send an item directly over your local network. Each Mac keeps its own desktop and apps. Panel pairs devices without a shared Apple Account.

## What works differently

[Apple’s Universal Control guide](https://support.apple.com/en-us/102459) describes using the keyboard or pointer on any linked device, arranging up to two other devices, dragging between apps and disconnecting. Panel’s first release targets Mac-to-Mac use.

| Workflow                   | Panel behavior                                                                                                                | Before demonstrating it                                                                                                                                       |
| -------------------------- | ----------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Pair nearby Macs           | Install the same build and approve a one-time key. Trusted Macs reconnect over the local network.                             | Verify a fresh pairing, relaunch, sleep, wake, a changed IP address and login.                                                                                |
| Control in both directions | Each side separately grants input. A return through the opposite edge works without reverse control.                          | Switch from each physical trackpad. Test typing, shortcuts, Esc, dragging, and a cable or network interruption with a key held.                               |
| Arrange three Macs         | Choose a side or split the right edge in half. One receiver gets input at a time.                                             | Test both halves with a third Mac and a local monitor attached. Return to the controller before crossing to another receiver.                                 |
| Scroll, navigate and zoom  | Two-finger events preserve scroll phases. Desktop gestures and zoom use shortcut equivalents when macOS provides the gesture. | Test Safari, Finder and a document app. Check that the source stays put and that a system-reserved gesture never acts on both Macs.                           |
| Send an item               | Drop onto an edge or the Link card, review, send and accept. The destination can drag the result out or save it.              | Test Finder files, selected text and an image. Check a decline, name collision, disconnect and timeout. A single uninterrupted app-to-app drag remains a gap. |
| Use the clipboard          | Read one selected clipboard item on demand. The recipient chooses when to copy it.                                            | Verify both directions and protected pasteboards. Automatic cross-Mac copy and paste remains a gap.                                                           |
| Pause and recover          | Pause one or all connections. A lock ends input and clears active transfers.                                                  | Test Pause All during a handoff, then resume. Verify paused peers stay paused.                                                                                |
| Adjust sound and displays  | The active audio output and monitor controls are separate.                                                                    | Confirm the actual output and read back volume, mute and brightness on the receiver. Restore starting values.                                                 |

## Release boundaries

Use the [setup guide](README.md#link-your-macs) for the current controls and limits. Keep competing Universal Control connections off the chosen edge during a demo. A paired Mac with input access can operate other apps, including Panel. Pair only devices you trust.

Run the hardware checks on the signed release candidate. Record the macOS versions, devices, physical layout, expected result and observed result. Automated tests can check routing, permissions, protocol behavior and isolated file handling. They cannot establish native gesture fidelity or Finder interoperability on two separate Macs. Review signing, notarization and private display APIs before public distribution.
