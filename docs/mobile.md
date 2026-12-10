# Android and iPhone

Android and iOS have native menus, system sharing, and a touch-accessible board with a label for each square in TalkBack and VoiceOver. Both use the same rules, match controller and ten computer opponents as desktop.

## Install and play

### Android

Download the signed `Kamisado-<version>-Android.apk` from the [latest release](https://github.com/acilione/kamisado/releases/latest) and open it on your phone. Android may ask you to allow installation from the browser or file manager you used. After installation, open **Kamisado** from your apps.

After building, `npm run release:android` collects the APK, start guide, and checksums in `out/release/Android/`. Move an older `Android` output folder elsewhere before collecting another build.

Use the **release APK** for playing. It has optimized code and resources and uses a separate release signing key. The **debug APK** is for development. Switching between the two requires uninstalling the previous app, which removes its preferences. Keep the same release key for future updates; neither build is currently published on Google Play.

Android 7.0 or newer is required, with Android System WebView 100 or newer. Keep WebView up to date. Android draws both board views with Canvas. System WebView runs the shared game logic and offline AI.

### iPhone and iPad

The iOS project is included, but there is no App Store or TestFlight release yet. A maintainer with a Mac must build and sign it in Xcode before it can be installed on an iPhone. The app targets iOS 15.4 or newer.

You can also join a desktop LAN game now by opening its invitation link in Safari. This browser option requires the desktop host to keep running.

### Game modes

- **Computer:** choose a difficulty and match settings, then press **Start game**. All ten levels work offline.
- **Host game:** choose settings, then press **Create game & invite**. On both platforms, tunnl.gg opens the connection by default. Press **Share link**, send the invitation, then return to Kamisado. Your friend opens the link in a browser, without an account or app installation.
- **Join game:** open the HTTPS invitation in your browser, or select **Join game** in the app and paste it there. Your host chooses the match settings. A `kamisado://join/` link opens the P2P join screen. The native apps also accept a manual WebRTC offer and uses the system share sheet to return the reply. A host can include temporary relay access in a private app link. For an older relay-only invitation, use **Relay settings** to paste the provider’s ICE servers JSON.

Android hosting requires Android 10 or newer and is included for arm64 and x86_64 builds. iOS links both connectors into the app. tunnl.gg is selected by default under **Invitation service**; no account or credentials are needed. Its browser welcome page may appear before your friend joins. Older supported Android versions can still play offline and join in a browser. No Termux or router setup is needed. The host phone must remain awake with Kamisado in the foreground; locking it or switching away for an extended period can interrupt the game. There is no background service or permanent wake lock. Hosting keeps a connector and the game WebView running, so it uses more battery than joining; battery consumption has not been benchmarked. Keep brightness modest and use a charger for long games.

The tunnel forwards traffic through the selected provider. tunnl.gg retains its address across reconnects; Cloudflare assigns a new address for each hosting session. Neither guarantees an uninterrupted match. The app closes the connector when you return to the main menu or close the app. Share invitations privately: anyone with the link can try to join or watch. The provider terminates HTTPS and can process the traffic.

If a fresh invitation does not resolve, keep Kamisado open and ask your friend to retry the same link after a minute. If you selected Cloudflare, error **1033** means the connector has lost its connection; allow it to reconnect with the phone awake. If the error persists, return to the main menu and create a new invitation. Mobile hosting is experimental: it passed an on-device game test, but the connection also dropped during repeated testing.

On iPhone, **Host game → Legacy WebRTC setup** opens the earlier peer-to-peer interface for existing players. The usual **Create game & invite** button creates an HTTPS link. ngrok hosting is available on desktop.

Tap a tower, then its destination. In 3D, drag to rotate and pinch to zoom. The view selector and **Symbols** switch are below the board. On Android, use **End game** or the system Back button to return to setup. Leaving an unfinished match asks for confirmation.

Keep multiplayer apps in the foreground. Mobile operating systems can suspend an app when you switch away or lock the screen; the existing reconnect deadlines still apply. In computer games, switching away pauses the playing clock and cancels the current search; returning resumes it. The between-round confirmation countdown still expires normally. Closing the app loses unfinished games. Display and difficulty preferences are saved.

## Build from source

Start with the [developer setup](development.md#get-the-source). Install dependencies, then build and copy the shared web assets into the native projects:

```sh
npm ci
npm run mobile:sync
```

`mobile:sync` builds the shared mobile engine, browser guest, and legacy WebRTC interface. The Android Gradle project stages only the engine and guest directories. `npm run mobile:build` also produces a standalone web bundle in `out/mobile/` for browser tests.

### Android build

Install Android Studio 2025.2.1 or newer, JDK 21, Android SDK platform/build tools 36, Go 1.26 or newer, and Android NDK 26.1 or newer. Set Android Studio's Gradle JDK to 21.

Build the bundled connector once before building the APK (and again when updating its pinned version):

```sh
# Linux/macOS: use your installed NDK path
export ANDROID_NDK_HOME="$ANDROID_HOME/ndk/26.1.10909125"
npm run mobile:tunnel
npm run mobile:android
```

```powershell
# Windows PowerShell: use your installed SDK path
$env:ANDROID_NDK_HOME = "$env:LOCALAPPDATA/Android/sdk/ndk/26.1.10909125"
npm run mobile:tunnel
npm run mobile:android
```

The connector build downloads checksum-pinned Cloudflare source and uses Go's module checksums for dependencies. It adds the small, checked-in `scripts/android-cloudflared-dns.go` adapter so Go DNS queries use Android's resolver, including its VPN/private DNS settings, instead of looking for a Unix `resolv.conf`. It produces `arm64-v8a` and `x86_64` executables under `mobile/android/app/src/main/jniLibs/`. They are packaged as native libraries because Android does not allow apps to execute downloaded files from writable app storage. `KAMISADO_ANDROID_ABIS=arm64-v8a` can restrict a local device build. Go and the NDK are build-time tools; players only install the APK. Without the connector build, offline games still compile, but Android Internet hosting reports a missing connector.

The last command builds the debug APK. To run it from Android Studio, open `mobile/android`, select a device and press **Run**.

For a command-line build, configure `JAVA_HOME` and `ANDROID_HOME` for your installed JDK and SDK, then run:

```sh
npm run mobile:sync
cd mobile/android
./gradlew assembleDebug
```

In Windows PowerShell, use `.\gradlew.bat assembleDebug`. The APK is written to `mobile/android/app/build/outputs/apk/debug/app-debug.apk`. Build on the same operating system as your SDK; a Windows SDK cannot be used directly by Linux Gradle in WSL.

For distribution, use Android Studio's **Generate Signed App Bundle or APK** flow and retain the signing key outside Git. See [Android's signing guide](https://developer.android.com/studio/publish/app-signing). A debug APK is suitable for testing; Google Play distribution needs a signed release bundle.

#### Signed release APK

The command-line build reads signing settings from `~/.kamisado/android-signing.properties` (`%USERPROFILE%\.kamisado\android-signing.properties` on Windows). To use another file, set `KAMISADO_ANDROID_SIGNING_PROPERTIES` to its absolute path. Keep this file and the keystore outside the repository, restrict access to your account, and back them up together. Future updates need the same signing key.

The properties file contains:

```properties
storeFile=/absolute/path/to/android-release.p12
storePassword=your-keystore-password
keyAlias=kamisado-release
keyPassword=your-key-password
```

On Windows, use forward slashes in `storeFile`, for example `C:/Users/your-name/.kamisado/android-release.p12`. Use paths belonging to the operating system running Gradle. You can create a keystore through Android Studio's signing dialog or `keytool`; do not generate a new key for each build.

After building the native connectors as described above, run from the repository root:

```sh
npm run mobile:sync:release
./mobile/android/gradlew -p mobile/android assembleRelease
npm run release:android:signed
```

In PowerShell, replace the Gradle command with `.\mobile\android\gradlew.bat -p mobile/android assembleRelease`. The result is `mobile/android/app/build/outputs/apk/release/app-release.apk`. The collection command copies it to `out/release/Android/Kamisado-1.0.1-Android.apk`, with installation instructions and checksums. Move any previous output elsewhere before collecting a new build.

Release builds use R8 code optimization, obfuscation and resource shrinking. The main JavaScript bundle, embedded AI worker, browser guest bundle and CSS are minified too. The private engine sends bounded messages to one Android JavaScript interface. Keep `mobile/android/app/build/outputs/mapping/release/mapping.txt` with each release so obfuscated crash traces can be decoded. Native tunnel binaries already have their Go debug information removed and remain identical between debug and release.

Without a signing properties file, Gradle produces `app-release-unsigned.apk`. This is useful for CI validation but cannot be installed until signed. A release APK signed with your own key cannot replace an installed debug APK signed with a different key: uninstall the debug app first, which removes its saved settings. Later releases using the same key can update the release app normally.

Run `npm run test:mobile:release` to exercise the minified game, including all ten offline AI levels and multiplayer. `MOBILE_BROWSER=webkit` selects WebKit on Linux/macOS; set `$env:MOBILE_BROWSER='webkit'` in PowerShell.

### iOS build

Use Xcode 26 or newer with an installed iOS simulator runtime, Node from the repository’s .nvmrc and Go 1.26 or newer. Xcode’s build phase needs both node and go on PATH. The first build downloads and verifies the pinned cloudflared source. On Windows or Linux, the **Mobile apps** workflow runs the simulator on a GitHub-hosted Mac.

```sh
npm run mobile:ios
```

In Xcode, select the **App** target, choose your signing team under **Signing & Capabilities**, then select a simulator or connected iPhone and run it. Keep the bundle identifier consistent for future updates. Use **Product > Archive** and Xcode's distribution tools for TestFlight or App Store delivery.

An unsigned simulator build can be checked from the command line:

```sh
xcodebuild -project mobile/ios/App/App.xcodeproj -scheme App \
  -configuration Debug -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath out/ios CODE_SIGNING_ALLOWED=NO build
```

To run the native gameplay test on a Mac, use `bash scripts/test-ios-simulator.sh` after syncing assets. For installation on a physical iPhone, select that device as the destination and enable signing.

## Code and maintenance

| Location | Responsibility |
| --- | --- |
| `src/server/game.ts`, `sessions.ts` and `ai/` | Rules, turns, clocks, match progression and computer search. |
| `src/mobile/local-host.ts`, `worker-runner.ts` | In-process match transport and offline search worker. |
| `src/mobile/native-engine.ts` | Commands from the two native boards, legal destinations, invitations and guest events. |
| `mobile/android/app/src/main/java/io/github/acilione/kamisado/` | `MainActivity` builds the screens and owns their lifecycle. `BoardView` projects the board, handles touch and exposes squares to TalkBack. `GameTunnel` runs the connector and loopback HTTP bridge. |
| `src/mobile/tunnel-guest.ts`, `src/client/http-socket.ts` | The web client and transport supplied to a mobile host’s guests. |
| `public/`, `src/client/`, `src/mobile/main.ts` | Web interface, Three.js board and legacy iOS peer setup. |
| `mobile/ios/App/App/` | `GameScreen` owns the native menu and match controls. `GameBoard` draws tiles and towers. `GameSession` exchanges messages with the local engine and handles invitations and app lifecycle. |
| `native/ios/`, `scripts/build-ios-game.cjs` | The loopback listeners and in-process tunnel connectors linked into the iOS app. |
| `scripts/build-mobile.cjs` | Bundles the engine, guests and iOS assets. |
| `native/tunnl/`, `scripts/build-tunnl.cjs`, `scripts/build-android-tunnel.cjs` | Build the bundled tunnel executables. |

The mobile transport clones messages so a renderer cannot accidentally change the authoritative board. P2P uses the same room restrictions, identity handling, and message limits as desktop. LAN invitations open in the browser; remote pages are not loaded into the app's native bridge.

Both native boards draw sprites rendered from the Three.js tower model. Stonework and metallic rings share a compact image sheet. A separate sheet supplies the eight printed characters and promotion ranks, so they turn with the board. The sheets in `mobile/android/app/src/main/assets/towers/` ship with the source. After editing `src/client/tower-model.ts` or its markings, run `npx playwright install chromium` and `node scripts/generate-android-towers.cjs`, then sync and rebuild the mobile apps. Ordinary builds use the checked-in sheets.

Icons come from `mobile/icon.svg`. After editing it, run `node scripts/generate-mobile-icons.cjs` with Playwright Chromium installed. Commit the generated native artwork along with the SVG. Generated web assets, Gradle outputs, and signing credentials are ignored by Git.

## Verification and CI

```sh
npx playwright install --with-deps chromium webkit
npm test
npm run test:mobile
```

The mobile tests run the actual bundle with phone-sized touch viewports, disable networking for all ten AI levels, check symbols and 2D/3D, and exchange moves with desktop hosts and guests using real WebRTC. To run the same checks with WebKit:

```sh
MOBILE_BROWSER=webkit node tests/browser/test_mobile.cjs
```

In PowerShell, set `$env:MOBILE_BROWSER = 'webkit'` before running the Node command. Browser WebKit tests exercise the web code; they do not replace native iPhone testing.

The **Mobile apps** workflow builds an Android debug APK and an optimized unsigned release APK, plays a computer match in the iPhone simulator, and runs both debug and minified mobile browser tests. Its Android artifacts can be downloaded from the completed Actions run for 14 days. `Kamisado-Android-test` contains an installable development-signed APK; `Kamisado-Android-release-unsigned` contains the unsigned release APK and R8 mapping file. These builds do not publish to an app store or use your private release key.

Install a debug or signed release APK on a test phone or emulator, enable USB debugging, and unlock it. From the main menu, run the following command.

```sh
node scripts/test-mobile-native.cjs
```

The check selects Black, moves a tower using the accessible square labels, waits for the computer's reply, switches board views and exits. Set `ANDROID_SERIAL` if more than one device is connected. The test works with release APKs and does not require WebView debugging.

Before distributing a build, install it on real devices and check screen locking, app switching, sharing an invitation through a messaging app, and P2P between different Internet connections. Automated local tests do not cover every router or mobile operating-system policy.
