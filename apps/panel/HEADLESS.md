# Headless Access checks

## Trust and credentials

- A paired Mac can offer a hostname, short account name and public ED25519 key over Link. The receiver checks the key format, limits offers to active peers, clears them on disconnect and requires explicit comparison. A new offer cannot replace a saved login.
- Compare both screens independently. Panel verifies the SSH key against the confirmed fingerprint before storing the password and for each unlock. The temporary SSH trust file contains one public key and is deleted on normal teardown. Panel does not edit the user's SSH configuration. A fingerprint saved from a system-trusted host also requires a matching OpenSSH record.
- Panel binds the encrypted credential to the peer ID, hostname, account and fingerprint. The local Keychain entry contains AES-GCM ciphertext, an ephemeral public key and the protected representation of a Secure Enclave key. The private operation uses device-only, unlocked access with [Apple user presence](https://developer.apple.com/documentation/security/secaccesscontrolcreateflags). The controlling Mac must have a Secure Enclave. No cloud sync is requested.
- Every automatic unlock requires the pinned key, the FileVault banner and a live waiting helper in the same SSH session. The local approval expires after 90 seconds or earlier if SSH ends. Retry creates a new session. No saved password is replayed on an ordinary SSH prompt. An explicit one-time password can go to the verified Mac's ordinary SSH login if its startup phase has changed.
- The SSH helper receives the password through a pipe. Passwords are absent from the command line, process environment, URLs, preferences, Link messages and diagnostic logs. Native secure fields are cleared on submission or dismissal. Swift, SSH and the OS may retain transient memory copies. This review does not establish that all copies are zeroized.
- SSH checks the responding address before the Screen Sharing handoff. Screen Sharing authenticates independently. A host name can resolve again after handoff. Recheck Apple’s identity prompt on network changes. Panel does not control the remote lock screen, provide internet relay, or start a powered-off Mac.

## Wi-Fi recovery before login

**Complete for now.** On the Air and mini, Panel recovered during a router outage at startup, opened Screen Sharing after FileVault approval and reconnected Link after desktop login. A full power-off start with the router already down is deferred. No further router cycle is scheduled.

The controller watches the saved Mac for up to two minutes after a disconnect. Each scheduled check covers earlier network and address announcements. If an announcement arrives during the last wait or an unanswered probe that runs past the deadline, Panel makes one final check. It preserves a verified FileVault challenge that was already in flight. The approval timeout and host identity checks still apply. An unavailable Mac can trigger a fresh watch when it reappears.

Before the first unlock, macOS on the receiving Mac handles Wi-Fi. [Apple lists previously joined WPA2 Personal networks for FileVault](https://support.apple.com/en-nz/guide/deployment/dep82064ec40/web). Check Auto-Join on the receiver and verify the saved hostname over both IPv4 and scoped IPv6. Record a restart with the access point already available separately from a simultaneous power outage. A DHCP lease issued after login alone cannot establish when the Mac first joined Wi-Fi.

### Headless mini restart with the router running, 27 December 2026

Both Macs ran the installed `90658b61` build. The controller observed Bonjour passively on Wi-Fi. The mini ran macOS 26.7.4 with FileVault on, its monitor disconnected and automatic startup unchanged. Auto-Join was already enabled on both saved home networks. The router stayed online with its original configuration.

| Local time  | Observation                                                                                                                          |
| ----------- | ------------------------------------------------------------------------------------------------------------------------------------ |
| 21:35:45    | After two idle checks, the Air requested a normal restart of the mini.                                                               |
| 21:36:02    | The mini recorded its new boot time.                                                                                                 |
| 21:36:14–15 | Remote Login reappeared, followed by IPv6 and IPv4 address announcements.                                                            |
| 21:36:32    | The mini obtained its Wi-Fi lease and advertised Screen Sharing.                                                                     |
| 21:37–21:38 | The IPv4 Screen Sharing check timed out. Scoped IPv6 returned the Screen Sharing greeting and opened a working window.               |
| 21:38       | The user logged in. Panel launched at 21:38:36. Both Screen Sharing routes subsequently answered and Link reconnected automatically. |

The Wi-Fi lease preceded desktop login by about two minutes. Rex displayed the earlier FileVault challenge. The controller did not record a Panel approval in this run. Treat the expected post-login Rex password sign-in as a separate step from Wi-Fi and Link recovery. The test did not cycle power to the router or exercise the later discovery fix in `5f8b2cd1`.

### Delayed controller and manual fallback on `ae1289b9`, 27 December 2026

The Air and mini ran the same notarized build. The Air observed the mini’s Bonjour announcements independently of Panel. The router stayed online with its existing configuration. Two checks found the mini idle before the normal restart request at 22:01:00 local time. The only delay was on the Air.

| Elapsed | Observation                                                                                                                                                                               |
| ------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 2 s     | Remote Login and Screen Sharing disappeared.                                                                                                                                              |
| 28–29 s | Remote Login reappeared, followed by IPv6 and IPv4. Panel was still closed on the Air.                                                                                                    |
| 60 s    | The controller reopened Panel after a measured 60.035-second wait.                                                                                                                        |
| 65 s    | The mini advertised Screen Sharing.                                                                                                                                                       |
| 72–75 s | Scoped IPv6 replied on Wi-Fi. The IPv4 greeting timed out.                                                                                                                                |
| 90–91 s | With Link still waiting, **Open Screen Sharing** verified the saved mini over IPv6 and opened Apple’s Screen Sharing app. The Air had an established IPv6 connection to the login screen. |

The mini recorded boot at 22:01:16 and an active Wi-Fi lease at 22:02:04, before the 22:03 console login. The user confirmed reaching the desktop in the viewer and signed in to Rex separately. Panel launched at 22:04:11 with the same Developer ID build. Link reconnected and exposed the mini’s display, sound and transfer controls. Both Screen Sharing routes responded after login. The monitor remained disconnected, FileVault stayed on and automatic restart after power loss remained enabled.

The Screen Sharing connection was initiated manually through Link. No automatic Panel FileVault approval was observed. Delaying the controller exercises discovery after the first announcements. Losing the access point during boot remains a separate test.

### Router outage with a running mini on `ae1289b9`, 27 December 2026

The Air lost the mini’s Bonjour services at 22:11:26. A brief Wi-Fi return canceled the conditional restart. During the longer outage the Air reported no Wi-Fi link from 22:11:58 to 22:14:48. Remote Login and Screen Sharing reappeared at 22:14:49. The mini acquired a different IPv4 address at 22:14:52. Its boot time and Panel process start time were unchanged. Link recovered with both peers connected and both IPv4 and IPv6 Screen Sharing probes succeeded. This run covers address changes on a running Mac only.

A second router cycle left the Air offline from 22:21:42 to 22:24:14. The mini held its restart at the idle check. Build activity was logged close to that check. Its Wi-Fi lease renewed at 22:24:28. The boot and Panel launch times again stayed unchanged. The mini was screen-locked. Both Screen Sharing routes answered while Link waited, and Rex remained accessible. A locked desktop and a Mac waiting for its first FileVault unlock are separate cases.

### FileVault recovery during a router outage on `ae1289b9`, 27 December 2026

Link reconnected after the mini was unlocked. The Air showed both saved Macs and the mini’s active brightness, sound and transfer controls without a manual retry. Both Macs stayed powered. After two idle checks, the Air requested a normal restart of the mini. The router was then switched off and back on. Panel on the Air ran throughout the outage. The observations below use local time.

| Time              | Observation on the Air                                                                                            |
| ----------------- | ----------------------------------------------------------------------------------------------------------------- |
| 22:33:54–57       | The mini accepted the restart request and withdrew Remote Login and Screen Sharing.                               |
| 22:34:29–22:36:59 | The Air reported Wi-Fi down for 150 seconds.                                                                      |
| 22:37:02          | The mini advertised Remote Login and network addresses, three seconds after the Air rejoined Wi-Fi.               |
| 22:37:06–11       | Panel detected a verified FileVault challenge and the user approved it locally.                                   |
| 22:37:22          | The mini advertised Screen Sharing before desktop login.                                                          |
| 22:37:29          | Panel verified IPv6 and automatically opened Apple’s Screen Sharing app, 30 seconds after the Air rejoined Wi-Fi. |

The mini recorded its new boot at 22:34:11 and an active Wi-Fi lease at 22:37:38. That lease time came after the verified FileVault prompt and the working IPv6 session. The console login was at 22:40 and Panel launched at 22:40:39. FileVault and automatic startup after power loss remained enabled. The user confirmed the desktop was accessible after signing in and reconnected Rex separately. Link reconnected with both peers. Both IPv4 and IPv6 returned Screen Sharing greetings. Panel did not require **Retry** or the separate **Open Screen Sharing** action.

This run verifies recovery before desktop login after a real router outage during startup. The router was switched off after the restart request. The Air recorded Wi-Fi loss 18 seconds after the mini’s recorded boot time. The mini’s filtered network logs had a gap between shutdown at 22:33:56 and 22:37:13, then recorded a successful Wi-Fi join at 22:37:21. An earlier brief association cannot be ruled out. The test used a normal restart with the mini continuously powered. A start from full power loss with Wi-Fi already absent remains untested.

## Acceptance checks

1. Pair two Macs. Compare both fingerprints. Change an offer, disconnect, or let it expire. Saving must require confirmation of a current identity. Check that a changed pin stops the connection.
2. Try setup with Remote Login off, then with Screen Sharing off. Neither should create a saved login. Check normal setup, edit, deletion and peer removal using a disposable account.
3. With other SSH clients disconnected, restart an idle headless Mac. Approve once with Touch ID. Repeat with the controlling Mac’s password. Check Standard, Apple’s remembered login and manual lock-screen login. Record hardware, OS versions, time to the screen and any additional prompts.
4. Let an approval expire. Choose Retry and check for a new challenge. If the banner is absent, test Sign In Once. Cancel during approval and verify that no saved password is sent. Wait for the two-minute desktop deadline with Screen Sharing unavailable.
5. Check Wi-Fi loss and recovery, changed IPv4, scoped IPv6, stale addresses and two independently configured peers. Sleep, lock and pause must not trigger a password prompt. A reboot with no pre-login network needs local intervention.
6. With Link waiting for an enabled Mac, select **Open Screen Sharing** under **Headless Access**. Cancel any active connection attempt first. A healthy, verified route should open the native viewer directly. With only Screen Sharing responding, check that **Open Screen Sharing App…** passes no destination. A changed identity must block the handoff. Confirm the saved credentials and the automatic connection preference stay unchanged.

### Opt-in enrollment test

Run the isolated live test from `apps/panel` on the controlling Mac with a paired, unlocked test Mac available on the local network. Set `PANEL_TEST_HEADLESS=1`, `PANEL_TEST_HOST` to its Bonjour hostname, `PANEL_TEST_USER` to the short account name and `PANEL_TEST_ED25519` to the independently verified base64 blob of the remote Mac’s public ED25519 host key. Never supply a password or private key. Run `swift test --scratch-path ../../dist/panel/swift --no-parallel --filter headlessLiveEnrollmentAndRemoval`. This uses a fresh peer ID, isolated preferences and a random temporary value. It checks that silent retrieval is denied and deletes the test item.

## Direct distribution

Run from the workspace root on a Mac configured for Vezham signing. Build and test the same revision. The Nx targets create isolated archives under `dist/panel/distribution.*`. They leave the development app signed for development.

```sh
pnpm exec nx run panel:test
pnpm exec nx run panel:lint
pnpm exec nx run panel:sign-release
```

`panel:sign-release` exports a hardened, timestamped Developer ID Application using Xcode. It checks the app identifier, team, certificate chain, runtime and bundled helper. A successful export alone does not satisfy Gatekeeper.

Only with explicit authorization to submit to the [Apple notary service](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution), run `pnpm exec nx run panel:notarize`. By default it uses Xcode's signed-in account for Developer ID distribution. Set `PANEL_NOTARY_PROFILE` to an existing notarytool Keychain profile name for the notarytool path. Never commit credentials. Validate the staple, Gatekeeper assessment and distribution check on the final archive before any public release. No target publishes a download.

Xcode can finish uploading before Apple finishes processing. The script waits up to 20 minutes. To resume a pending submission, run `bash Scripts/distribution.sh resume distribution.XXXXXXXX` from `apps/panel`, using the directory name printed by the original run. This checks the existing archive without submitting it again.

## Candidate verification

The Apple silicon candidate from `d9f2f2b` has executable UUID `6A0795BD-F691-342F-8D58-FEDA52D7C07E`. The signed development builds were exercised on the two Macs. The separately signed Developer ID build in the ZIP has the same executable UUID. SHA-256 of the ZIP is `300dcd302dec5e97abd58270186aadc2af57082907e084e0462ab7e792cdb291`.

| Check              | Result                                                                                                                                                                                                                                                                                                                                                                                                     |
| ------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Headless restart   | Apple silicon Mac on macOS 26.7.4, FileVault on, display disconnected. The controller on macOS 27.2 approved with Touch ID. Standard Screen Sharing opened over IPv6 in 18.9 seconds from approval. The user signed in manually at the lock screen.                                                                                                                                                        |
| Password fallback  | A separate end-to-end restart before Touch ID enrollment passed on an earlier development build.                                                                                                                                                                                                                                                                                                           |
| Host verification  | Live SSH and Screen Sharing checks for IPv4 and scoped IPv6 passed. The changed public key was rejected.                                                                                                                                                                                                                                                                                                   |
| Setup and recovery | The Air’s editor, fingerprint details and send action were inspected. Automated tests cover peer isolation, stale offers, prompt expiry and offline state. A disposable enrollment against the live remote Mac saved a new protected login, denied silent unlock and confirmed removal. A clean first launch, deliberately expired live FileVault approval and physical Wi-Fi change need separate checks. |
| Tests              | 488 Panel, 35 LinkKit and 23 DisplayKit tests passed. One transfer timeout during the initial parallel run passed three isolated retries, a serial run and a parallel rerun. All three lint targets passed.                                                                                                                                                                                                |
| Distribution       | Developer ID Application with hardened runtime, Apple notarization, stapled ticket, Gatekeeper and distribution checks passed. The extracted ZIP passed signature, ticket and Gatekeeper checks.                                                                                                                                                                                                           |

Changing from development to Developer ID signing may trigger fresh macOS permission or Keychain prompts. Verify first launch and subsequent updates with the distribution signature on a clean Mac before public rollout. Keep the lock-screen login manual.

### Developer ID update check

On an Apple silicon Mac running macOS 27.2, the first launch of `0eddf9ca` completed with no existing Panel app, preferences domain or Link pairing entry detected. Gatekeeper accepted the Developer ID signature and the stapled ticket validated. We upgraded that copy in the user Applications folder to `d7476d25`. Its designated requirement matched, Gatekeeper and stapling checks passed again, and a second launch completed with a new process. The account still had no persisted Panel preferences. This checks a clean installation and in-place update. It does not exercise permission transfer from a development signature.

The tested arm64 ZIP for `d7476d25` has SHA-256 `03b3f8fe7c4af3bb7c79ccaed8252871fec7e87f522212e6ec7e73042a41756a`. The main executable’s CDHash was `e83126aba772726e5deeb49903706f9b3b71bde5` on the fresh installation, controller and headless Mac.

### Network recovery candidate

The regression test for `d7476d25` reproduced two UI errors. Panel could miss the local network warning when the network monitor reported loss before Link. If Link returned before the network monitor, the warning could remain after reconnection.

In `dea1994e`, the same check passes for all four combinations of event order on loss and recovery. All 505 Panel, 35 LinkKit and 23 DisplayKit tests passed, along with lint. Apple notarization, ticket validation, Gatekeeper and the distribution check passed for the arm64 ZIP with SHA-256 `a3e769cebb763797580eee17e01715e226f1cebeab4390b2c4559374577285ac`. The main executable’s CDHash is `b894840f061c9a4a3549dea9d0d5ae704761ea56`.

For the remaining physical checks, verify the installed CDHash first. Confirm the waiting message clears after a real Wi-Fi outage without a login prompt. During an idle headless restart, let the first approval expire without responding. Verify that no password is sent and that Retry produces a fresh approval. After approval, check Standard Screen Sharing and sign in manually at the lock screen. Record the time to the lock screen separately from the time spent waiting for approval.

### Physical Wi-Fi recovery on `e2a8b1cd`

The MacBook Air and a second MacBook Air on macOS 27.2 and the Mac mini on macOS 26.7.4 all ran the same notarized Developer ID build (CDHash `bf9e14aff4daf25bd64ac20f85a4cee3fb0beb5c`). This build includes the recovery fix from `dea1994e`. The mini and second Air updated in place from `d7476d25`.

With the mini connected over the local network and **Connect after restart** on, we turned off the controlling Air’s Wi-Fi radio for about 17 seconds. Panel showed **Disconnected** and **Waiting for the local network…** by the six-second sample. About 13 seconds after Wi-Fi came back, the same Panel process showed **Connected** and the warning was gone. No Headless Access prompt or Screen Sharing launch was recorded. Both remote hosts were reachable again in Rex. These are observed times for one run.

### Headless restart on `e2a8b1cd`

The Mac mini was on macOS 26.7.4 with FileVault enabled and no physical display. The controller was a MacBook Air on macOS 27.2. We disconnected the two Rex clients and closed the existing mini Screen Sharing window before a normal, idle-guarded restart.

Panel detected the verified FileVault prompt at 14:07:59 local time. The user approved on the Air at 14:08:06. Panel verified the IPv4 route and opened native Screen Sharing at 14:08:28, 21.8 seconds after approval. The user confirmed reaching the desktop with only the manual lock-screen login. Standard mode required no sharing-type selection or separate connection password. This first request was approved before expiry.

### Expired approval and one-time recovery on `e2a8b1cd`

We repeated the headless restart with both Rex clients disconnected. Panel detected FileVault at 14:13:06 local time. The SSH session ended at 14:14:30, 90 seconds after it began. The Air showed the expiry message and offered **Retry** and **Sign In Once**. Panel recorded no approval or saved password handoff.

The mini did not repeat the FileVault message on Retry. Its host key matched over IPv4 and IPv6. The original build waited through the desktop timeout before offering manual recovery again. The user entered the remote password in **Sign In Once**. Panel opened native Screen Sharing over IPv4 at 14:21:11. The user confirmed reaching the desktop with only the manual lock-screen login afterward. Both Rex clients reconnected, and the mini reported FileVault on and two established SSH connections.

In `53b19702`, Retry offers **Sign In Once** after the first unsuccessful desktop check if there is no fresh FileVault prompt. The desktop wait continues for up to two minutes unless the user chooses manual recovery. Selecting manual recovery stops the wait. Automatic unlock still requires a verified FileVault prompt and fresh local approval. Tests cover immediate and delayed desktop readiness, fresh challenges and changed host identity. Lint and all 525 Panel, 35 LinkKit and 23 DisplayKit tests passed. The earlier availability of the button was tested in code. The physical restart used the preceding build.

### Live recovery verification on `53b19702`

The Air and headless mini ran the same notarized Developer ID build (CDHash `72c620221ef18545f357c7cd775b144cbe1b9a63`). The first restart exercised the approved path. We repeated the restart after the mini became idle and disconnected both Rex clients.

On the repeat, the SSH session ran from 15:07:17 to 15:08:47 local time. Panel detected the FileVault prompt at 15:07:22.676 and reported expiry with no approval or saved-password handoff logged. Retry began at 15:08:54.615. The mini did not repeat the FileVault prompt. We observed **Cancel** and **Sign In Once** together 4.84 seconds after starting Retry, during the two-minute desktop wait. Selecting **Sign In Once** opened the form immediately.

The user submitted the one-time login. Panel verified IPv4 and opened native Screen Sharing about 16 seconds after the manual SSH session began. The user reached the desktop with only the mini’s lock-screen login, without a sharing-type chooser or separate connection password. The saved Headless Access and input-route settings were unchanged. Link reconnected with both input handlers active. Both Rex clients reconnected and the mini confirmed two SSH sessions and FileVault on. Timings describe this run.
