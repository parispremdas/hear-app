# Getting Hear onto your iPhone

`Verbatim.xcodeproj` is the Xcode project for **Hear** (the project kept its first
name; the app's home-screen name is Hear). It's installed on the iPhone 12 from this Mac.

## 1. Xcode

Done: Xcode 27.1 is installed. Terminal commands still use the 2023 Command Line
Tools until you run this once (optional; Xcode itself doesn't need it):

```bash
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
```

## 2. Open and sign

```bash
open ~/Documents/Verbatim/Verbatim.xcodeproj
```

Xcode fetches the FluidAudio package (pinned to 0.17.7) on first open.

Select the **Verbatim** target → **Signing & Capabilities**:

- tick **Automatically manage signing**
- **Team**: 748PH4PRGP (the paid Developer Program account). Add it under
  Xcode ▸ Settings ▸ Accounts if it isn't there.
- **Bundle Identifier** is `com.parispremdas.hear`, the App Store ID.

## 3. Run it on the phone

1. Plug the iPhone in, unlock it, and tap **Trust** if asked.
2. The first time only: on the phone, go to **Settings ▸ Privacy & Security ▸
   Developer Mode**, turn it on, and let the phone restart.
3. Pick the phone in Xcode's device menu (not a simulator) and press **⌘R**.
4. If the first launch is blocked as an untrusted developer, go to **Settings ▸
   General ▸ VPN & Device Management ▸** your Apple ID **▸ Trust**, then press ⌘R
   again.

On first launch the app asks to download its speech model, about **610 MB**
(Parakeet Unified). Use Wi-Fi. After that it never touches the network.

Needs **iOS 17 or newer**.

## 4. The seven-day thing

A free Apple ID signs the app for 7 days. After that it won't launch until you plug
in and press ⌘R again. (Or ask Claude: it reinstalls through Xcode from the Mac.)
The downloaded model is kept. The paid Developer Program makes
it a year.

## 5. Check the speech engine on the Mac (recommended)

This runs the app's own caption code (`SpeechEngine`, `CaptionStream`,
`StreamConverter`, `CaptionText`) on a recording, with the real model, pausing halfway:

```bash
cd ~/Documents/Verbatim/Tools/enginecheck && swift run -c release enginecheck "/path/to/speech.m4a" --real-time
```

It prints the captions as the screen would show them, how quickly Pause flushes,
and with `--real-time` how fast words reach the screen; `--reference script.txt`
adds a word error rate. The first run downloads the same 610 MB model to
~/Library/Application Support/FluidAudio.

## Releasing to the App Store

Team 748PH4PRGP (Paris Premdas, paid individual). App ID `com.parispremdas.hear`.

```bash
Tools/appstore/release.sh 1.0 2 --upload
```

Takes a version and a build number; every upload needs a new build number. Run
`Tools/screenshots/run.sh` first after any UI change. `Tools/appstore/screenshots.sh`
remakes the store screenshots, `make_licences.py` the in-app licenses (after changing
FluidAudio), and `make_pages.py you@example.com` the public pages. The in-app
`Verbatim/Resources/Privacy.txt` and `AppStore/site/privacy.html` must stay in step.

Before each release, re-scan the binary for required-reason APIs and keep
`Verbatim/PrivacyInfo.xcprivacy` matching (currently UserDefaults CA92.1 and
File Timestamp C617.1, the latter for `fstat`).

## What has and hasn't been verified

Verified on the Mac (Xcode 27.1, macOS 27.0.1):

- **The app builds for iOS with no errors or warnings in its own code.**
- **`Tools/logiccheck/run.sh`: 18 checks pass.** They cover caption paragraphs
  and the resume break, the upside-down hysteresis, and resampler drift and
  route changes.
- **`Tools/enginecheck`** feeds a recording through the app's caption code at
  real time with the real model, pausing halfway. Pause flushes the last words
  in 0.05 s and resume opens a new paragraph. A 60 s three-voice script came out
  at 5.5% WER, mostly digits vs words ("40" for "forty").

Installed on the iPhone 12 through Xcode, from this Mac.

Not verified on a device: the upside-down turn (and that scrolling and buttons
behave while turned), the large-text layout, phone-call interruptions, and
battery over an hour.
