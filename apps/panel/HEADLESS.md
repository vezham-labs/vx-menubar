# Headless Access checks

## Trust and credentials

- A paired Mac can offer a hostname, short account name and public ED25519 key over Link. The receiver checks the key format, limits offers to active peers, clears them on disconnect and requires explicit comparison. A new offer cannot replace a saved login.
- Compare both screens independently. Panel verifies the SSH key against the confirmed fingerprint before storing the password and for each unlock. The temporary SSH trust file contains one public key and is deleted on normal teardown. Panel does not edit the user's SSH configuration. A fingerprint saved from a system-trusted host also requires a matching OpenSSH record.
- Panel binds the encrypted credential to the peer ID, hostname, account and fingerprint. The local Keychain entry contains AES-GCM ciphertext, an ephemeral public key and the protected representation of a Secure Enclave key. The private operation uses device-only, unlocked access with [Apple user presence](https://developer.apple.com/documentation/security/secaccesscontrolcreateflags). The controlling Mac must have a Secure Enclave. No cloud sync is requested.
- Every automatic unlock requires the pinned key, the FileVault banner and a live waiting helper in the same SSH session. The local approval expires after 90 seconds or earlier if SSH ends. Retry creates a new session. No saved password is replayed on an ordinary SSH prompt. An explicit one-time password can go to the verified Mac's ordinary SSH login if its startup phase has changed.
- The SSH helper receives the password through a pipe. Passwords are absent from the command line, process environment, URLs, preferences, Link messages and diagnostic logs. Native secure fields are cleared on submission or dismissal. Swift, SSH and the OS may retain transient memory copies. This review does not establish that all copies are zeroized.
- SSH checks the responding address before the Screen Sharing handoff. Screen Sharing authenticates independently. A host name can resolve again after handoff. Recheck Apple’s identity prompt on network changes. Panel does not control the remote lock screen, provide internet relay, or start a powered-off Mac.

## Acceptance checks

1. Pair two Macs. Compare both fingerprints. Change an offer, disconnect, or let it expire. Saving must require confirmation of a current identity. Check that a changed pin stops the connection.
2. Try setup with Remote Login off, then with Screen Sharing off. Neither should create a saved login. Check normal setup, edit, deletion and peer removal using a disposable account.
3. With other SSH clients disconnected, restart an idle headless Mac. Approve once with Touch ID. Repeat with the controlling Mac’s password. Check Standard, Apple’s remembered login and manual lock-screen login. Record hardware, OS versions, time to the screen and any additional prompts.
4. Let an approval expire. Choose Retry and check for a new challenge. If the banner is absent, test Sign In Once. Cancel during approval and verify that no saved password is sent. Wait for the two-minute desktop deadline with Screen Sharing unavailable.
5. Check Wi-Fi loss and recovery, changed IPv4, scoped IPv6, stale addresses and two independently configured peers. Sleep, lock and pause must not trigger a password prompt. A reboot with no pre-login network needs local intervention.

## Direct distribution

Run from the workspace root on a Mac configured for Vezham signing. Build and test the same revision. The Nx targets create isolated archives under `dist/panel/distribution.*`. They leave the development app signed for development.

```sh
pnpm exec nx run panel:test
pnpm exec nx run panel:lint
pnpm exec nx run panel:sign-release
```

`panel:sign-release` exports a hardened, timestamped Developer ID Application using Xcode. It checks the app identifier, team, certificate chain, runtime and bundled helper. A successful export alone does not satisfy Gatekeeper.

Only with explicit authorization to submit to the [Apple notary service](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution), run `pnpm exec nx run panel:notarize`. By default it uses Xcode's signed-in account for Developer ID distribution. Set `PANEL_NOTARY_PROFILE` to an existing notarytool Keychain profile name for the notarytool path. Never commit credentials. Validate the staple, Gatekeeper assessment and distribution check on the final archive before any public release. No target publishes a download.
