# OpenIPA

An experimental Apple silicon launcher for unencrypted arm64 iOS apps and games. Rust handles IPA import, Mach-O validation, the local library and the single-pointer control engine. A SwiftUI shell uses AppKit, GameController and Quartz for the Mac interface and hardware input.

## Try it

Use an Apple silicon Mac running macOS 15 or newer. Install Apple's Command Line Tools for the platform tools used at import time. Building from source also requires stable Rust with Cargo and Swift 6.2 or newer. The sample game needs full Xcode with the iPhoneOS SDK.

```sh
git clone https://github.com/speedyfriend433/OpenIPA.git
cd OpenIPA
scripts/build.sh --example
open dist/OpenIPA.app
```

Drag one or more trusted **.ipa** files from Finder onto the OpenIPA window. Release when the drop overlay appears. Installation starts automatically. You can drop another batch while an installation is running. Unrelated files are ignored in mixed drops, and failures are reported after the queue finishes. OpenIPA selects the last successful installation. Press **Play** to launch it.

Choose **Try Orbit** in an empty library to use the bundled sample. You can also use **Import IPA** (⌘O) and select **target/example/Orbit.ipa**. Orbit is a small UIKit game included as source. Click the star to move it. For a launcher without the bundled sample, run `scripts/build.sh` without arguments. The launcher and imported builds are ad hoc signed locally. The project does not ship a notarized installer.

Only import trusted builds you have permission to run. Imported apps execute native code. The importer creates a separate copy, changes its bundle identifier, targets Mac Catalyst and signs it with App Sandbox and outgoing network access. The source IPA stays untouched. Installed copies live in `~/Library/Application Support/OpenIPA/Apps`. Use the game's menu to reveal the copy or move it to the Trash.

## Export a local signing project

For a trusted build you have permission to repackage and sign, including its embedded libraries, choose **… → Export Signing Project…** on the imported copy. Apply any pending compatibility update first. Finder reveals a private project in `~/Library/Application Support/OpenIPA/DeveloperBuilds`. It contains a copy of the app. Keep that directory private.

1. Open **OpenIPAGuest.xcodeproj**, select the **OpenIPAGuest** target, and choose your team in **Signing & Capabilities** with automatic signing enabled.
2. Select **My Mac (Mac Catalyst)** and press **⌘B**. Under **Products**, right-click **OpenIPAGuest.app** and choose **Show in Finder**.
3. Drag that product into OpenIPA and press **Play** on the **Signed** entry. To see startup errors, run the same project in Xcode with **⌘R**.

For a project exported by 0.2.8, Xcode may offer two Mac destinations with the same name. To keep the existing app ID, select the target, go to **Build Settings**, and delete the target's **Supported Platforms** override (`macosx`) so it inherits the iOS SDK defaults. Keep **Mac Catalyst** enabled. Rebuild and link the product under **Debug-maccatalyst**. The older product under **Debug** can contain a Catalyst executable inside a macOS-only wrapper.

Each export creates a new bundle ID. Rebuild the same project to keep that identity. Xcode handles provisioning for the app's own Keychain group. Saves, publisher access groups and account sessions are not transferred. Apps that require the original identity, specific services or the original resource layout may still fail. The export preserves the compiled executable and libraries and cannot change how the app requests Keychain access.

The CLI equivalent is `target/release/openipa export-project BUNDLE_ID`. Set `OPENIPA_PROJECTS` to choose an output folder outside the installed app library.

## Use your own signed Mac Catalyst build

If you develop an app that needs Apple's Keychain, build it with your team in Xcode. OpenIPA can link that signed **.app** in place, preserving its original profile and entitlements. For a small example, open [KeychainCheck.xcodeproj](examples/KeychainCheck/KeychainCheck.xcodeproj) in Xcode.

1. Select the KeychainCheck target. Under **Signing & Capabilities**, enable **Automatically manage signing**, choose your team and set a unique bundle ID you control. Keep your credentials in Xcode.
2. Select **My Mac (Mac Catalyst)** as the destination and build. Find **KeychainCheck.app** in **Products**, then choose **Show in Finder**.
3. In OpenIPA, click **Link Signed Build…** or drop the **.app** into the library. Select the entry marked **Signed** and press **Play**.
4. Choose **Run Keychain Check** in the sample. It creates a random test item in the app's own group, verifies its contents and attempts to delete the item. The check only runs when you press the button.

The launcher checks the arm64 Catalyst platform, embedded profile presence, signature, signing team and app ID entitlements. macOS enforces provisioning at launch. You can check the build without linking or running it with `target/release/openipa catalyst-build /path/to/YourApp.app`. The team and bundle ID must match the saved link on each launch. Link the build again if it moves. **Remove Link** leaves your build and its data in place.

Your team's Keychain access applies to the app IDs and groups it is authorized to use. It cannot supply another publisher's signing entitlements. An ordinary IPA import still uses ad hoc signing. See Apple's [development signing instructions](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices) and [Keychain access groups](https://developer.apple.com/documentation/security/sharing-access-to-keychain-items-among-a-collection-of-apps).

### Updating from early builds

Quit the old OpenIPA, open the current build and press **Play**. Each library entry shows a compatibility revision. Revision 2 includes the loose-library and Swift metadata fixes. When a newer revision is available, **Update Now** applies it without launching the app. Play also checks older installations automatically. If needed, it adapts a staged copy, verifies signatures and swaps in the repaired app. It preserves the game identifier, preferences and saved layout. Reimporting is unnecessary. The first launch after updating may take longer for a large app.

## Map controls

Leave **Map controls** off to use standard Mac pointer input and the game's built-in keyboard or controller support. To map taps and movement, enable it, choose an action, then click a target on the grid or adjust its sliders. The map represents the game window's content. Set the title bar height to zero in full screen. Each app has its own saved layout.

Select any of the six tap actions and choose a **Key or mouse** input and a **Controller** button. The controller menu includes both shoulders and both triggers. **Mouse 2** means right-click. Choose **Off** to disable one source for an action. Choosing an input already assigned to another action swaps the two. Keyboard labels refer to physical US key positions. WASD, the left stick and the D-pad are reserved for movement. Use **Reset layout** to restore the defaults below.

Press **Play** to apply the layout and keep OpenIPA open. Mapped controls require macOS Accessibility access for OpenIPA. If prompted, review that permission in System Settings → Privacy & Security → Accessibility. The mapper reads the listed keys only while the selected game is active. Mapped clicks move the system pointer. Keep the target area visible. It does not suppress the game's native input, so disable mapping if actions fire twice.

| Keyboard or mouse | Extended gamepad | Default Orbit target |
| --- | --- | --- |
| Space | A | Center |
| E | B | Lower left |
| Q | X | Upper right |
| R | Y | Lower center |
| F | Left shoulder | Lower right |
| Right click | Right shoulder | Upper left |
| WASD | Left stick or D-pad | Drag from the stick origin |
| Left click and drag | | Direct pointer |

Try the six actions in order in Orbit. Hold a key to hold the pointer down. A right-click triggers a tap on release. Buttons take priority over movement and the stick resumes when released. One pointer is supported, so simultaneous multi-touch gestures are unavailable.

## Compatibility

- The importer checks for an arm64 iOS device executable, rejects encrypted executables and processes embedded frameworks and loose dynamic libraries. It skips app extensions, Watch apps, App Clips and provisioning profiles.
- Simulator builds, encrypted App Store binaries, packages with symbolic links, archives larger than 32 GiB unpacked and archives with more than 250,000 entries are unsupported.
- Games may depend on unavailable hardware, frameworks, signing entitlements, online services, their original identifier or multi-touch. A successful import cannot guarantee launch or gameplay. No third-party compatibility list has been verified.
- Game code runs through the system's Catalyst runtime. Rust is used for the host logic. Game frame rates have not been benchmarked.

## Development

```sh
cargo test --locked
cargo clippy --locked --all-targets -- -D warnings
scripts/test.sh
scripts/test.sh --windows
```

The first integration command builds the launcher, Orbit and a SwiftUI iOS text editor called Scratchpad. It imports Orbit into a temporary library, checks its embedded framework and signatures, and tests input with a GameController snapshot. The windowed run also opens all three apps in a logged-in desktop session and checks for normal on-screen windows. It exercises the production polling loop with a GameController snapshot, six custom button assignments and a held stick drag against Orbit when the test process has Accessibility access. A skip in the logs means live input delivery was unverified.

To try the SwiftUI sample separately, run `scripts/scratchpad.sh` and drag `target/scratchpad/Scratchpad.ipa` into OpenIPA. The batch tests mix both apps with damaged and duplicate files. A separate GitHub-hosted desktop test drags both samples into the launcher, enables Map controls, presses Play and sends keyboard and right-click events through WindowServer.

To select an iPhone SDK separately from the active Mac toolchain, set `IOS_DEVELOPER_DIR` for the test script or `DEVELOPER_DIR` for the example script to the Xcode Developer directory.

The Rust command line tool shares the library by default. Override its root with `OPENIPA_LIBRARY`. It launches with native input. Use the Mac app for mapping.

```sh
target/release/openipa import target/example/Orbit.ipa
target/release/openipa list
target/release/openipa libraries org.openipa.example.orbit
target/release/openipa launch org.openipa.example.orbit
```

See the [work log](WORKLOG.md), [commit history](https://github.com/speedyfriend433/OpenIPA/commits/main/) and [Mac builds](https://github.com/speedyfriend433/OpenIPA/actions/workflows/mac.yml). Released under the [MIT license](LICENSE).

## Troubleshoot an early exit

Select **… → Inspect Libraries** to compare the main executable’s local dependencies with files in the installed app. This check runs without launching the app. It checks common bundle locations for `@rpath` references. A library without a direct reference can still load through another framework. An optional library can be absent.

Quit the OpenIPA copy, open its **…** menu and select **Diagnose OpenIPA Copy**. The report starts with the bundle identifier of the tested installation. This action always tests OpenIPA's own copy, even when Play uses PlayCover. This launches the signed executable directly with native input, separately from the normal Play path. A direct launch can behave differently from Launch Services. After eight seconds a running guest stays open. If the guest closes earlier, the report shows its exit code or signal. It retains the first and last 16 KiB of each output stream, with a separate excerpt for exception reasons. Use **Copy Report** to put the result on your clipboard. When available, the report lists up to 32 local images and 32 images whose initializers started, as reported by the dynamic loader. An initializer can stop the app before the main program runs, even with exit code 0. Missing trace data is inconclusive. The diagnostic buffer stays in memory. Review any output for private details before sharing.

### Bundle identifier compatibility

New imports run with the original identifier first. For example, `com.example.game` becomes `com.example.game.openipa.guest`. Older installations keep their current identifiers, even when updated. Quit the game and choose **… → Use Identifier Suffix… → Apply** to switch a previous installation. **Use Legacy Identifier Prefix…** restores `org.openipa.guest.com.example.game`. Press **Play** after the change. Apps already using the reserved `org.openipa.guest.` prefix retain prefix mode to prevent identifier collisions. Both options keep the original IPA, linked libraries and control layout intact. macOS can use a different sandbox container for each ID. Saves and preferences are not copied between them.

The CLI equivalents are `suffix-id BUNDLE_ID` and `prefix-id BUNDLE_ID`. Quit the app first and use the original ID from `list`.

### Framework compatibility

For an exact weak reference to the iOS MarketplaceKit framework, OpenIPA uses the versioned Apple framework under macOS iOSSupport. This can resolve missing Swift type metadata on systems that provide it. [Apple documents platform limitations](https://developer.apple.com/documentation/marketplacekit/distributing-your-app-on-an-alternative-marketplace) for Catalyst. Apps that require marketplace services can still fail.

### Keychain write failures

Mac Catalyst apps use the data protection Keychain, whose access groups come from the app's signing entitlements. OpenIPA's local ad hoc signature does not provide a provisioned group. Switching identifier formats cannot grant access. An app that requires this capability at startup may need a developer-provisioned Mac build. A generic write failure does not establish the precise system error. See Apple's [Mac Keychain overview](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains) and [provisioning profile guide](https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles).

### Standalone storage for apps you develop

If you control the source, you can include [OpenIPAStore.swift](guest/OpenIPAStore.swift) in a sandboxed app. This optional Swift actor stores a small dictionary of app-owned data in Application Support. It uses [CryptoKit AES-GCM](https://developer.apple.com/documentation/cryptokit/aes/gcm) and authenticates the file format version and the current bundle ID. Use one instance per app and file. For example, given an existing 256-bit CryptoKit `SymmetricKey` supplied by your app, you can write and read a preference.

```swift
let store = try OpenIPAStore(key: appKey)
try await store.set(Data("blue".utf8), for: "theme")
let theme = try await store.value(for: "theme")
try await store.set(nil, for: "theme")
```

The app must manage the key separately and supply it again on each launch. Losing the key makes the file unreadable. Never embed a shared key in the app or store it alongside the data. The [test app](tests/StandaloneStore.swift) uses a random key in memory and temporary synthetic data. It exercises reopening, updates, deletion, a different bundle ID, the wrong key and file tampering after IPA import. Run `scripts/test.sh` to reproduce the test.

This sample has no access to system Keychain items. It requires explicit calls in the app's source and cannot fix Keychain calls in a prebuilt IPA.

### Launch an existing PlayCover copy

If the game is installed in both launchers, select it in OpenIPA and choose **… → Open in PlayCover…**. The same action is available from startup diagnostics.

- Choose **Open PlayCover** and start the game inside PlayCover. OpenIPA waits up to two minutes for the running game. If it's already running, OpenIPA checks it immediately.
- **Open & Remember** also makes **Play via PlayCover** the default for this game once the running installation is verified. Choose **… → Use OpenIPA Copy for Play** to switch back.
- The separate **… → Launch PlayCover Copy Directly…** command asks macOS to open the external game without [PlayCover's startup steps](https://github.com/PlayCover/PlayCover/blob/3.1.0/PlayCover/Model/PlayApp.swift#L35-L90). Some games need those steps.

OpenIPA checks the original identifier, verifies the signature of `~/Library/Containers/io.playcover.PlayCover/Applications/<original-id>.app` and matches the running executable, including through PlayCover's shortcut. Only launch copies you trust. Signature verification alone cannot establish the publisher of an ad hoc signed app. The CLI command `target/release/openipa playcover-path BUNDLE_ID` checks the installation without launching.

The status bar identifies the current step and target. OpenIPA waits up to 90 seconds for external verification and 30 seconds for macOS to acknowledge an open request. While waiting, it also checks for a fully launched process with the expected identifier and executable. **Stop Waiting** releases the launcher. A pending macOS request may still open a window, but its late reply cannot enable mapping or change your preference.

**Map controls** applies the selected game's OpenIPA layout. If actions fire twice, disable mapping in one launcher. Diagnostics, compatibility updates and Trash still apply only to the OpenIPA copy. OpenIPA does not bundle [PlayTools](https://github.com/PlayCover/PlayTools), replace Keychain calls or transfer saves. If the game also fails in PlayCover itself, the handoff cannot fix that failure.
