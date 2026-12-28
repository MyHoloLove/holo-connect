<div align="center">

<img src="docs/icon.png" width="128" alt="holo.connect app icon">

# holo.connect

**Your Android phone, right on your Mac.**

Mirror and control your phone, run Android apps in their own windows, move files and photos,
answer calls, send messages and share your clipboard. A native macOS app that feels at home on a Mac.

[**Download the latest release**](https://github.com/MyHoloLove/holo-connect/releases/latest) · macOS 14 Sonoma or later · Apple silicon & Intel

</div>

<p align="center">
  <img src="docs/screenshots/overview.png" alt="holo.connect overview" width="860">
  <br>
  <sub>All pictures are from a real phone, with personal details masked.</sub>
</p>

## Features

### See and control your phone

<img src="docs/screenshots/mirror.png" alt="A phone mirrored in a holo.connect window" width="165" align="right">

- **Screen mirroring inside holo.connect**, in a phone-shaped window like iPhone Mirroring: hardware-decoded video, low latency, the phone's sound on your Mac.
- **Natural controls.** Click to tap, hold to long-press, drag to swipe, two-finger swipe to scroll and fling, pinch to zoom, two-finger double-tap to zoom in.
- **Type with your Mac keyboard**, with Mac shortcuts (⌘C/⌘V, ⌘A, ⌘Z, ⌥←/→ by word, ⌘←/→ to line ends, ⌘⌫).
- **App windows.** Open any Android app in its own Mac window.
- **Desktop Mode.** A large landscape Android desktop with holo.connect’s own app grid and Dock. Apps open as **resizable freeform windows**, and **full screen** (⌃⌘F) resizes the Android display to fit your Mac's screen exactly.
- **Camera.** View your phone's camera live.

<br clear="right">

### Phone Link–style continuity
- **Calls.** An incoming-call alert with Answer and Decline, a dial pad, recents and contacts. **Talk on calls with your Mac's microphone and speakers**, with echo cancellation (Android 13+). Outgoing calls show **Calling…** then **Ringing…**, and the call time starts when they answer. Mute, or move a call between your Mac and your phone, from the call alert.
- **Messages.** Your SMS conversations in an iMessage-style view; reply and start new conversations from your Mac.
- **Notifications.** Your phone's notifications in holo.connect and as native macOS notifications; click one to open the app.
- **Universal clipboard.** Copy on your Mac, paste on your phone, and the other way round. Items marked private by password managers are never shared.

### Files, photos and apps
- **Files.** A Finder-style browser with icon and list views, Quick Look (Space), drag and drop in both directions, rename, new folder, delete and live progress.
- **Photos.** Your camera roll grouped by month, with a zoom slider, multi-select and save to Mac.
- **Apps.** Real app icons and names read straight from your phone; install an APK by dropping it in, open apps in a window or on the phone, uninstall.
- **Send files from anywhere.** Drop files on holo.connect’s Dock icon, use **Open With › holo.connect**, or press ⇧⌘U. They land in your phone's Downloads folder.

### And
- **Connects by itself.** holo.connect remembers your phones and never stops looking for them: a saved phone is back within moments of joining your Wi‑Fi, the Mac waking up, or a cable going in. Plug a phone in once and its Wi‑Fi connection is ready too, so you can pull the cable and carry on.
- **Over your phone's hotspot.** With **Wireless › Over its hotspot** on, the phone also connects when your Mac is on its hotspot, out and about with no Wi‑Fi around.
- **Your phones**, with what's happening to each: connected, being looked for, or here with Wireless debugging off. Switch between them from the arrow next to the phone's name.
- First connection by USB, **QR code** or pairing code.
- An **Overview of your phone's day**, drawn from Android's own records: the phone's live screen, a **24-hour battery timeline** that shows when it was in use, charging or idle (point at it to read any moment), **screen time** by hour with pickups and top apps, messages per day, storage by type, what's playing, and the latest from your phone. Drop files anywhere on it to send them.
- A Control Center–style **menu bar** panel.
- Screenshots, media controls, and "open this link on my phone".
- **Updates itself** from GitHub Releases: it asks before installing, then downloads, verifies and relaunches.
- **Light and dark designs**: a bento of cards on a quiet canvas, large numbers, and one bright accent. Switch between them from the bottom of the navigation, or match your Mac in **Settings › General › Appearance**.

<p align="center">
  <img src="docs/screenshots/mirroring.png" alt="Mirroring" width="49%">
  <img src="docs/screenshots/apps.png" alt="Apps" width="49%">
</p>
<p align="center">
  <img src="docs/screenshots/files.png" alt="Files" width="49%">
  <img src="docs/screenshots/overview-dark.png" alt="Overview in dark mode" width="49%">
</p>

## Install

1. Download **holo.connect-x.y.z.dmg** from the [latest release](https://github.com/MyHoloLove/holo-connect/releases/latest).
2. Open it and drag **holo.connect** into **Applications**.
3. Open holo.connect from Applications. holo.connect isn't signed with an Apple Developer ID, so the first time macOS may say it can't verify the developer: go to **System Settings › Privacy & Security** and click **Open Anyway**. You can also run:
   ```bash
   xattr -dr com.apple.quarantine /Applications/holo.connect.app
   ```

holo.connect is built on two free, open-source tools: **Android Platform Tools** (`adb`) and [**scrcpy**](https://github.com/Genymobile/scrcpy). On first launch holo.connect offers to install them with Homebrew, or you can install them yourself:

```bash
brew install --cask android-platform-tools
```

```bash
brew install scrcpy
```

### Updates

holo.connect checks this repository's releases at launch and every few hours. When there's a new version, it shows what's new and asks: **Install Update**, **Remind Me Later** or **Skip This Version**. Installing downloads the DMG, verifies it against the release's SHA-256 checksum, checks that it holds holo.connect at that version, replaces the app and relaunches. You can also choose **holo.connect › Check for Updates…**, or turn automatic checks off in **Settings › General**. If holo.connect can't write to the folder it's in, it opens the new DMG for you to drag into Applications.

## Set up your phone

1. **Developer options:** open **Settings › About phone** and tap **Build number** seven times. On Xiaomi/Redmi/POCO, tap **OS version**; on Samsung, **Software information › Build number**.
2. **USB debugging:** turn it on in **Developer options**. On Xiaomi phones, also turn on **Install via USB** and **USB debugging (Security settings)**; without the last one you can see the screen but not control it.
3. **Connect** the phone with a USB cable and tap **Allow** (tick *Always allow from this computer*).

holo.connect recognizes a phone that's plugged in with USB debugging off, and shows the steps for that brand.

**Go wireless:** connect the phone with the cable once. On Android 11 or later, holo.connect turns on **Wireless debugging** and connects over Wi‑Fi as well, so the cable can come out. Without a cable, open **Wireless** and scan the QR code from **Developer options › Wireless debugging › Pair device with QR code**.

Android turns Wireless debugging off whenever the phone leaves Wi‑Fi or restarts. **Wireless › Stay reachable** (on by default) has the phone turn it back on when it rejoins Wi‑Fi. After a restart, plug the phone in for a moment, or turn it on in Developer options.

**Over the phone's hotspot:** Wireless debugging only works while the phone is on someone else's Wi‑Fi, so on its own hotspot it can't. Turn on **Wireless › Over its hotspot** (off by default) and holo.connect opens Android's older debugging port (5555) on the phone whenever it's connected, then finds the phone over its hotspot when your Mac joins it. The port stays open until the phone restarts, on every network the phone joins. Only computers the phone already trusts get in, but that port isn't encrypted, which is why it's off by default. After the phone restarts, plug it in once (or have it on the same Wi‑Fi) to open the port again.

**Talk on calls from your Mac:** calls you place or answer in holo.connect play through your Mac's speakers and use its microphone (Android 13 or later; allow microphone access the first time). For a call you picked up on the phone, click **Move call to this Mac** in the call alert. Pairing the phone over Bluetooth in **Calls** is optional and adds dialing, answering and caller ID through the hands-free link.

## Keyboard shortcuts

| Where | Shortcut | Action |
|---|---|---|
| Anywhere | ⇧⌘M | Mirror screen |
| | ⇧⌘S | Take a screenshot |
| | ⇧⌘U | Send files to phone |
| | ⇧⌘L | Lock or wake the phone |
| | ⌘1 – ⌘9 | Jump to a section |
| Mirror window | Right-click / Esc | Back |
| | ⌘1 / ⌘2 / ⌘3 | Home / Recent apps / Notifications |
| | ⌘C ⌘V | Copy and paste between Mac and phone |
| | ⌘+ ⌘− ⌘0 | Window size |
| | ⌃⌘F | Full screen (Desktop Mode, app windows) |
| Files | Space / ⌘[ ⌘] | Quick Look / back, forward |

## How it works

Everything stays between your Mac and your phone, with no cloud, account or companion app to install. The only thing holo.connect fetches from the internet is its own updates, from this repository's GitHub Releases.

- **Device access** uses `adb`, over USB or Wi‑Fi.
- **Staying connected:** holo.connect listens for phones announcing Wireless debugging (Bonjour) and asks each saved phone's last address every few seconds. Android picks a new port each time, and some phones don't announce it, so a phone that's on the network but not where it was is tracked down by its hardware address and by asking its ports, recognizing `adb` by how it answers (about six seconds). Wi‑Fi connections that stop answering are dropped, and everything is looked at again at once when the Mac wakes, the network changes or something is plugged in. **Stay reachable** leaves a small shell script running on the phone (in `/data/local/tmp`) that turns Wireless debugging back on after the phone has been off Wi‑Fi. It ends when the phone restarts, or when you turn the option off. Android's own list of trusted networks still applies.
- **Over the hotspot:** with **Over its hotspot** on, holo.connect runs `adb tcpip 5555` on a connected phone, once per phone start and only while nothing (mirroring, a transfer) is using it, since that restarts `adb` on the phone. When the Mac's network is a phone's hotspot (macOS marks it as expensive, and Android's hotspot marks itself `ANDROID_METERED` when handing out addresses), the router is the phone, so it's asked first. Wireless debugging is still preferred wherever it works. Turning the option off closes the port again with `adb usb`, but only if holo.connect opened it.
- **When macOS is in the way:** `adb`'s background server keeps the identity of the app that started it, so after an update macOS silently drops its local network traffic. holo.connect notices that it can reach the phone while `adb` can't, and starts `adb` again. It also notices when macOS is charging a phone but holding back its data until you click **Allow**, and says so. And if a cable charges the phone but no data ever starts flowing, holo.connect restarts USB on the phone over Wi‑Fi, which does the same as plugging it in again.
- **Mirroring** runs scrcpy's server on the phone. holo.connect implements its protocol natively and decodes the H.264 video with VideoToolbox, then draws it in its own windows.
- **Clipboard sync** keeps a lightweight scrcpy control channel open in the background (no video, and the phone's screen stays off).
- **Call audio** travels over the adb connection, not Bluetooth: current macOS refuses the Bluetooth voice link (SCO) for apps. A small helper ([`android/call-audio`](android/call-audio)) runs on the phone as the shell user, which on Android 13+ holds `CALL_AUDIO_INTERCEPTION`. It records the other party through call redirection and plays the Mac's microphone into the call, as 16 kHz PCM. On the Mac, `AVAudioEngine` with voice processing cancels echo.
- **Call status** (incoming, calling, ringing at the other end, answered) comes from the phone's telephony registry, including its precise call state. The Bluetooth hands-free link reports the same moments as they happen, so the call alert updates right away.
- **Bluetooth hands-free** (`IOBluetoothHandsFreeDevice`) is used for call control: dialing, answering and call status. holo.connect works around two macOS issues here: pairing confirmations go through CoreBluetooth's pairing agent, and the phone's hands-free RFCOMM channel, which IOBluetooth misreads, is corrected.
- **The Overview's charts** read the phone's battery history (`batterystats`), screen and app use (`usagestats`), storage (`diskstats`) and media session through `adb`. The phone filters its own records, so only a few kilobytes are sent, and they stay on your Mac.
- **App icons** are read from each app's APK on the phone: adaptive icons, vector drawables and bitmaps are rendered on the Mac and cached.
- **Updates** come from the GitHub Releases API. A release is installed only after its DMG matches the release's SHA-256 checksum and holds holo.connect at the offered version. A small script swaps the app once it has quit, then reopens it.

## Build from source

Requirements: macOS 14+, Xcode 26 or later.

```bash
git clone https://github.com/MyHoloLove/holo-connect.git
```

```bash
cd holo-connect && scripts/build.sh release --open
```

`scripts/make-dmg.sh` builds the DMG into `build/` (`UNIVERSAL=1` for Apple silicon + Intel). To preview the UI without a phone, run `open build/holo.connect.app --args -demo YES`. To take pictures of a real one, add `-hidePersonal YES`: it masks names, numbers, messages and notifications.

The phone-side call audio helper ships prebuilt as `Resources/holo-call-audio.jar`. After changing [`android/call-audio`](android/call-audio), rebuild it with `scripts/build-call-helper.sh` (needs a JDK 17+ and the Android SDK's `d8` and a platform `android.jar`).

### Releases

Every push to `main` runs [`.github/workflows/release.yml`](.github/workflows/release.yml) on GitHub's macOS runners. It builds a universal app, packages the DMG and publishes a new release with the DMG, its SHA-256 checksum and **What's new**: the text in `docs/releases/<version>.md` if there is one, otherwise the commit titles since the previous release. `CFBundleShortVersionString` in `Resources/Info.plist` sets the series (`2.0`), and releases in it count up: 2.0.0, 2.0.1 and so on. Installed copies pick it up through the in-app updater. Change the series there for a bigger step, like 2.1 or 3.0.

Local builds are versioned `2.0` and count as development builds. They're named **holo.connect Dev**, with their own app ID and a **DEV** badge in the Dock, so they sit next to an installed copy. They don't check for updates automatically, but **Check for Updates…** works. Next to a copy that's already open, a second copy leaves Bluetooth, the clipboard and alerts to the first, and takes over when it quits. To try the updater on a copy, without touching your installed app, run `open -n <copy>.app --args -demo YES -updateSelfTest prompt`, or `install` to update it without asking.

The app icon is `Resources/AppIcon.icon`, which opens in Apple's Icon Composer. It's flat by design; macOS 26 and later make its dark, clear and tinted styles from the layers. After changing it, run `scripts/make-icon.sh` (Xcode 26 or later) to rebuild the files the app ships with.

### Project layout

```
Sources/HoloConnect/
  App/                 App entry, commands, shared state
  Core/                adb wrapper, transfers, libraries, updater
  Core/Connection/     Finding, connecting and remembering phones, USB detection, wireless pairing
  Core/APK/            Android binary XML / resources.arsc readers, icon renderer
  Core/Mirror/         scrcpy protocol client, H.264 + audio decoding, touch translation
  Core/Continuity/     Clipboard bridge, messages, calls, call audio, notifications, Bluetooth hands-free
  UI/                  SwiftUI screens (Overview, Files, Photos, Apps, Mirroring, Wireless…), update window
  UI/Design/           Colors, type, cards and buttons, charts, navigation, the live phone
  UI/Mirror/           Mirror window, launcher and Dock
  UI/Continuity/       Messages, Calls, Notifications, call alert
android/call-audio/    Phone-side call audio helper (Java, run with app_process)
scripts/               build.sh, make-dmg.sh, build-call-helper.sh, make-icon.sh
```

## Troubleshooting

- **Taps don't work while mirroring on Xiaomi:** turn on **USB debugging (Security settings)** in Developer options.
- **Phone not found:** look at **Wireless › Your phones**, which says what's wrong. For a cable, unlock the phone and accept the USB debugging prompt. If your Mac is blocking the cable, plug it in again and click **Allow**, or set **System Settings › Privacy & Security › Allow accessories to connect** to **Automatically When Unlocked**. For Wi‑Fi, check that the phone and Mac are on the same network, that Wireless debugging is on, and that holo.connect is allowed in **System Settings › Privacy & Security › Local Network**. What happened is in `~/Library/Logs/holo.connect/connection.log`.
- **Desktop Mode is black on some phones:** some launchers leave the extra screen empty. Use holo.connect’s app grid (it opens automatically) or the Dock.
- **Sending SMS** uses Android's built-in SMS service and is matched to Android 16. If your phone rejects it, holo.connect shows the error.
- **Bluetooth pairing fails:** start it from **Calls**, check that the codes match, and click **Pair** on both the Mac and the phone within about 30 seconds.
- **An update didn't install:** the update window says why and offers **Download Manually**. If holo.connect is somewhere it can't write, it opens the new DMG for you to drag into Applications. After an update, macOS may ask again for Bluetooth and microphone access, because holo.connect isn't signed with a Developer ID.
- **Call audio stays on the phone:** call audio on the Mac needs Android 13 or later, a phone whose audio hardware allows call redirection, and microphone access for holo.connect (**System Settings › Privacy & Security › Microphone**). The call alert shows why when it can't move the call. Details are in `~/Library/Logs/holo.connect/handsfree.log`.

## Acknowledgements

holo.connect builds on [scrcpy](https://github.com/Genymobile/scrcpy) by Genymobile and Android Platform Tools by Google. Carrying call audio through the phone's shell user follows the approach of [NectarLink](https://github.com/thtbee/nectarlink). holo.connect is an independent project and isn't affiliated with Apple, Google, Microsoft or Xiaomi.

## License

[GPL-3.0](LICENSE)
