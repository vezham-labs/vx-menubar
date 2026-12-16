# Panel Link for Mac

[Setup and troubleshooting](README.md#link-your-macs) covers pairing and Apple’s Universal Control requirements. Run these checks on two signed copies of the same build. Record the OS versions, device names and observed status on each Mac.

| Check                | Expected behavior                                                                                                                                                                                   |
| -------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Existing native link | The initiating Mac checks the mark beside the exact Mac name under **Link Keyboard and Mouse To** in Displays. The peer stays linked and the selected display stays unchanged.                      |
| Missing native link  | With a unique, available keyboard and mouse entry, reconnecting Panel requests it once. Repeat with **Check & Fix** while Panel remains connected. Only a verified result is shown as **Linked**.   |
| No safe match        | A duplicate name, unreadable menu state or mirroring-only entry never starts a connection. Other devices and mirroring stay unchanged.                                                              |
| Permissions          | Without Accessibility, Link explains how to allow a check. Pairing, device controls and transfers still work.                                                                                       |
| Input                | Move across an edge set by macOS, type, scroll and try gestures. Quit Panel and verify that Universal Control remains independent. Only optional local Media Keys should install a Panel event tap. |
| Device controls      | Switch between **This Mac** and the receiver in the main menu. Check brightness, contrast, monitor volume and active audio where supported. Restore all starting values.                            |
| Send an item         | Use **Send File…** or **Clipboard** in the main menu. Verify review, accept, save, decline and a name collision. Compare the saved file to the original.                                            |
| Recovery             | Test sleep, unlock, pause, resume, relaunch and a changed network address. Disconnecting cancels an in-flight check. A paused peer stays paused.                                                    |

The native status is a snapshot. System Settings can change between macOS versions. Automated tests cover matching and cancellation, while the actual display menu and system gestures need live checks. Review signing, notarization and private display APIs before public distribution.
