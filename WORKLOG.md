# Development log

## 2026-12-13 · First Apple silicon build

- Started a Rust library, CLI and static library with a C interface for the Mac client.
- Built Orbit from Objective-C sources for the iPhoneOS device SDK. The sample is a touch game with a six-position target and a small embedded dynamic framework.
- Added staged IPA import with path and size checks, arm64 slice selection, iOS deployment-target parsing, Catalyst conversion and sandboxed ad hoc signing. Each install is committed to the library only after signature checks pass.
- Built the native SwiftUI library, launch flow, layout editor, application-specific preferences and Trash action.
- Connected foreground input to the Rust pointer engine. It supports six mapped actions, keyboard movement, D-pad, analog dead zone and release on focus loss.
- Published source history and an Apple silicon build workflow. The [first windowed run](https://github.com/speedyfriend433/OpenIPA/actions/runs/49073244577) verified both the launcher and an imported UIKit game on macOS 26.

### Verification

Local checks covered formatting, Clippy with warnings denied, Rust unit tests, Swift bridge calls, GameController snapshots, Quartz event positions, a device IPA with an embedded framework, strict signature validation and duplicate rejection.

Six additional malformed archive checks covered parent paths, multiple payload apps, symbolic links, missing payload, missing executable and invalid executable data. Each failed before installation and left an empty temporary library. Import preserved the sample IPA's SHA-256 digest. The local ZIP was expanded into a temporary directory and its launcher signature verified.

### Input delivery

The [first live input check](https://github.com/speedyfriend433/OpenIPA/actions/runs/49073460337) failed to confirm six hits when posting events directly to the guest process. The mapper now checks the foreground process and target ownership on button down and sends the gesture through WindowServer. Orbit reports the score after each hit when launched in test mode. This separates input construction from UIKit delivery and identifies individual misses.

The [WindowServer run](https://github.com/speedyfriend433/OpenIPA/actions/runs/49073696367) verified all six score changes in a live UIKit window after the routing change. The launcher now includes a **Try Orbit** action in builds created with `--example`. Orbit goes through the same import path as other IPAs.

The [polling test](https://github.com/speedyfriend433/OpenIPA/actions/runs/49073886210) confirmed six score changes and a held stick drag through the live mapper. The test uses simulated key and mouse button states and a GameController snapshot. It does not exercise a physical gamepad.

### Finder imports

- Added a window-wide drop target with a visible drop overlay. Multi-file drops and the file picker share a serial import queue. A second batch can arrive while the first is running.
- Added Scratchpad, a native SwiftUI iOS text editor, as a second independent device IPA.
- Verified that mixed file types, uppercase extensions, spaces, duplicate apps and an invalid archive do not prevent valid files from installing. The queue selects the last successful app.

The [desktop import test](https://github.com/speedyfriend433/OpenIPA/actions/runs/49074114831) delivered two file URLs from an AppKit drag source into the release launcher. The test confirmed both library entries and verified that the SwiftUI app and UIKit game each opened a window.

### Loose dynamic libraries

An early importer handled the main executable and the Frameworks directory but missed dynamic libraries loaded next to the executable. The updated importer also converts loose dylibs. Play checks older installations and stages the conversion, verifies the signed copy and performs an atomic directory swap. The test game now depends on both an embedded framework and a separate library addressed through `@executable_path`. The integration test recreates an old install, upgrades it twice and checks the resulting platform and signature.

The [full migration run](https://github.com/speedyfriend433/OpenIPA/actions/runs/49074433102) passed. It launched the upgraded game, verified six mapped hits and a held drag, opened Scratchpad, and confirmed a two-file AppKit drop into the launcher.

### Startup diagnostics

Added an early-exit notification and an optional diagnostic launch that reports the child process status and a bounded standard error tail. Unit tests exercise exit codes and buffer limits. No guest reports are sent to GitHub.

### Swift metadata in weak imports

An iOS test referencing `Optional<AppDistributor>` aborted in Swift type resolution after Catalyst conversion on macOS 27.3. The iOS MarketplaceKit path failed to resolve, while the versioned Apple system framework provided the metadata. The importer now maps that exact weak dependency to the versioned framework. Play checks older main executables and upgrades the staged app if affected. A standalone metadata-only probe tests both fresh import and migration. This makes no distribution query and does not implement or guarantee any marketplace service.

## 0.2.0 · Compatibility updates in the library

OpenIPA displays the installed compatibility revision under the bundle identifier. An older app can be updated from its library page without launching the game or enabling input mapping. The app reads the current revision from Rust and refreshes when the window regains focus. A migration test covers an entry without a revision field and verifies that updating leaves the previous selection intact.

The [0.2.0 desktop run](https://github.com/speedyfriend433/OpenIPA/actions/runs/49075870484) passed. A user confirmed a previously failing game ran after the weak framework fix.

## 0.2.1 · Bundle identifiers and launch diagnostics

Added an opt-in identifier suffix for builds that expect the original bundle ID first. Switching in either direction stages and verifies a signed copy before replacing the app. The library key and control layout stay fixed. macOS may use separate containers for the two identifiers.

A generated iOS fixture has a linked library that exits successfully before main when the host identifier has an unexpected prefix. Tests verify a silent exit, successful startup with the suffix, and a return to the original behavior after restoring the default. Local headless tests use a standalone test signature for the fixture. The desktop workflow retains the app sandbox.

Inspect Libraries reports direct links and bundled files. Run Diagnostics now captures both output streams and shows bundled image and initializer traces when available. The launcher distinguishes a missing launch path from a confirmed different app. Only the sample projects and source code are used by the public tests.

### Release launcher input test

The [0.2.1 desktop run](https://github.com/speedyfriend433/OpenIPA/actions/runs/49076929336) verified the startup fixture under App Sandbox, six mapped actions, a held drag and a two-file drop. The extended desktop test now uses the release launcher's Map controls switch and Play button after the drop. It posts five keys and a right-click on the GitHub-hosted desktop and checks the UIKit score after each action. Orbit displays its score in the window title after each hit.

### App icon and desktop test

The supplied 1024-pixel artwork is in `assets/OpenIPA.png`. Both builds package it as a macOS icon with standard and Retina sizes before signing. The integration test looks up the icon through the built app's Info.plist and decodes each representation with ImageIO.

The [first extended input run](https://github.com/speedyfriend433/OpenIPA/actions/runs/49077275919) stopped with the launcher still in front after Play. The desktop test now runs the release executable as a child of the test runner with console output attached and reports the launcher's visible messages if Play fails.

## 0.2.2 · Suffix by default

A user confirmed that putting the original identifier first restored startup for two games with bundled libraries. New imports use the suffix by default. Older copies keep their selected identifier through upgrades. Tests cover a fresh installation, a migrated legacy app, a silent library exit with the prefix and successful startup after switching back.

The previous 4 KiB error buffer could lose the exception reason at the top of a long trace. Diagnostics now preserve the beginning and end of both streams and a short exception excerpt. Copy Report is a manual action. No reports are uploaded.

The [desktop input run](https://github.com/speedyfriend433/OpenIPA/actions/runs/49077920667) reached five hits from five key events. The right-click missed the sixth target. The mapper now waits until the secondary button is released before sending a short primary tap.

The [0.2.2 desktop test](https://github.com/speedyfriend433/OpenIPA/actions/runs/49078275956) confirmed a real drop into the release launcher, enabling mapping, Play, five WindowServer keyboard actions and the right-click. It also verified controller snapshot input, a stick drag and all icon sizes.

### Keychain diagnostics

A guest reported a failed Keychain write during startup. The report now distinguishes that error from a missing library and explains the limits of ad hoc signing. A separate disposable CI fixture attempts to add a synthetic test value under a fresh ID, reports its status and removes the item if successful. OpenIPA does not run the fixture on users' computers or read Keychain contents.

The [hosted test](https://github.com/speedyfriend433/OpenIPA/actions/runs/49078612056) returned `errSecMissingEntitlement` (-34018) from the sample's Keychain write. This identifies a limitation of the sample's signing configuration. A guest exception without an OSStatus alone cannot establish the same cause. Later in the same run, the two dropped files arrived in a different order. The UI test now explicitly selects Orbit before exercising Play.

The [follow-up desktop test](https://github.com/speedyfriend433/OpenIPA/actions/runs/49079023360) passed the Keychain fixture, drop, selection, Play and all mapped input checks.

## 0.2.3 · Custom input bindings

The six tap actions now have per-app key, secondary mouse and extended gamepad assignments. The editor swaps duplicate bindings and supports disabling a single source. Older layouts retain their coordinates and default assignments. The input tests cover persistence, reassignment, inactive keys and the D-pad.

The desktop controller test supplies an Apple GameController snapshot to the live mapper. It swaps A and B, assigns the triggers and checks the score inside the imported UIKit game after each of six presses. A separate test drives the actual launcher using session key and mouse events. A physical controller is still unverified.

## 0.2.4 · Launch an existing PlayCover installation

Added a one-time launch option for games already installed in both libraries. Rust checks the matching external bundle and signature. Swift verifies the running app's identity before enabling mapped controls. External copies stay outside OpenIPA's repair, diagnostic and removal paths. This leaves native Keychain behavior unchanged.

Tests use a temporary home with a second signed Orbit fixture. They cover missing apps, identifier mismatches, modified metadata, symlinks and unchanged bundle files. The hosted desktop test checks that the external window opens and the OpenIPA library selection stays intact.

## 0.2.5 · Launch progress and PlayCover startup

An external launch could leave the launcher showing Preparing indefinitely. Verification, macOS launch acknowledgement and waiting for a game started inside PlayCover now have separate status messages and time limits. Stop Waiting discards late replies. Diagnostics identify the OpenIPA copy and its actual signed bundle ID.

Open in PlayCover lets the user start the game in PlayCover itself. The launcher checks the signed installation and compares the running executable to the verified copy, including through a shortcut. Open & Remember saves a preference per game after those checks. Direct launch remains available.

Tests simulate a missing reply, a late completion, cancellation and retry. The desktop fixture checks recognition of an already running sample, persistence and reset without installing PlayCover. These tests do not establish compatibility with any third-party game.

## 0.2.6 · Standalone storage experiment and launch confirmation

Added a source-level storage sample for developers. The imported test app uses an in-memory key and disposable records to check encrypted persistence, updates, deletion and rejection of modified or mismatched data. This is independent of the existing synthetic system Keychain test. The launcher does not redirect Keychain operations.

Separated direct launch from the PlayCover handoff. Timeout messages identify the target. A matching running app can now confirm a launch if the macOS open callback is delayed. The desktop test simulates the missing reply and checks that another installation or identifier cannot satisfy the request.

## 0.2.7 · Team-signed Mac Catalyst builds

Link Signed Build and Finder drops accept signed Catalyst products in place. They have distinct library identities and control layouts, even when an imported IPA uses the same original ID. The Rust check verifies platform and signing metadata before linking and before launch. Linked entries cannot enter IPA repair, identifier changes, diagnostics or Trash.

The KeychainCheck Xcode project includes an opt-in round trip for a fresh synthetic item in its own access group. Automated builds compile the sample without a development account, verify rejection of an ad hoc signature and test stale link handling.

On 2026-12-13 a user confirmed that their team-signed Mac Catalyst build of KeychainCheck created, read back and deleted its test item. This verifies native Keychain access for that provisioned sample. Ordinary IPA imports still use ad hoc signing.

## 0.2.8 · Export a local Xcode signing project

Added a Rust exporter, a Finder reveal action and an explanation in Keychain diagnostics. Each export stages an independent Catalyst project with a fresh identifier and one app-specific Keychain group. Xcode manages signing. The launcher keeps the original installation and existing signed links intact.

The integration test exports Orbit, builds the project without a developer account, compares the executable and embedded libraries, verifies a temporary ad hoc signature and checks the original installation. The windowed test also probes the exported product. Provisioning and Keychain behavior require testing the signed app with its developer team.

## 0.2.9 · Mac Catalyst destination selection

Removed an explicit macOS platform override that let Xcode offer two My Mac destinations. The plain macOS build lacked the Catalyst app ID entitlement even though the executable targeted Catalyst. OpenIPA now reports app ID entitlement errors separately from signing identity errors and keeps both checks.

The export test selects My Mac without specifying a variant and checks the Catalyst product directory and iPad device family. The desktop workflow also launches the exported Orbit app and checks for a visible window.
