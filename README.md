# Hear

Live captions on the iPhone for a hard-of-hearing, older reader. Free on the
[App Store](https://apps.apple.com/app/id6830777667). Point the phone
at whoever is speaking and their words appear about a third of a second later,
in large type. Nothing is recorded or saved, and nothing leaves the phone: the
conversation exists only on screen, and **Stop** throws it away.

| | |
|---|---|
| Speech recognition | **Parakeet Unified 0.6B**, streaming, 640 ms tier: NVIDIA parakeet-unified-en-0.6b, Core ML conversion by Fluid Inference. ~2.2–2.4% WER on LibriSpeech clean, English only. **Licensed by NVIDIA Corporation under the NVIDIA Open Model License** (commercial use allowed; the conversion's CC-BY-4.0 label doesn't replace NVIDIA's terms) |
| Runtime | **FluidAudio 0.17.7** (Apache-2.0), Core ML on the Neural Engine |

(The Xcode project and folder are still called Verbatim. The permanent App Store
ID is `com.parispremdas.hear`, and the home-screen name is **Hear**.)

Building, installing and releasing: see [BUILD.md](BUILD.md). The store listing is in [AppStore/listing.md](AppStore/listing.md).

## What it does

- **Opens listening.** Captions fill the screen, newest at the bottom; a new
  paragraph starts at each pause. The paragraph being spoken is full strength,
  older ones step back. The screen stays awake while listening.
- **Pause** stops listening and keeps the conversation on screen to scroll and
  read (its last words are flushed on). **Resume** carries on in a new paragraph.
  **Stop** ends it and clears the screen.
- **Upside down:** hold the phone upside down and the whole UI turns 180° to
  stay readable. iOS won't rotate an iPhone app upside down, so the app watches
  gravity itself (`FlipDetector`); it works with rotation lock on.
- **Large text**, sans-serif throughout: three steps above the iPhone default,
  A− / A+ in the header and in About, never below the phone's own setting.
- Leaving the app pauses listening; coming back resumes it. A phone call does the same.

## How it's built

```
Verbatim/
  Core/Captions.swift        CaptionText (paragraphs), FlipState. Plain Swift, runs on macOS.
  Audio/Microphone.swift     AVAudioEngine tap → 16 kHz, nothing written anywhere.
  Audio/StreamConverter.swift  One long-lived resampler per stream (no drift).
  Engine/SpeechEngine.swift  Model download/load; RecogniserGate.
  Engine/CaptionStream.swift One stretch of listening: buffers in, caption pieces out.
  Engine/Captioner.swift     Start / Pause / Resume / Stop.
  UI/                        ListenView, SetupView, Orientation (flip), Theme (text size).
Tools/
  logiccheck/   Captions, flip hysteresis, resampler — 18 checks on macOS.
  enginecheck/  The app's caption code with the real model on a file, with a
                pause halfway; --real-time measures delay. timingcheck compares
                Unified's word times with Parakeet TDT.
  screenshots/  Every screen across iPhone sizes and text settings, in the simulator.
  appstore/     release.sh (archive, upload), store screenshots, licences and web pages.
AppStore/       Listing text, store screenshots (1206x2622), the public privacy and support pages.
Archive/v2-recordings/  The earlier recording + saved-transcript app, kept for reference.
```

Decisions worth knowing:

- **Caption delay**, measured at real time on an M1 Pro (the iPhone 12's Neural
  Engine generation): median 0.31 s after a word ends, 0.64 s worst. The first
  version's sliding-window preview: median 4.9 s, worst 12.8 s.
- **The flip** rotates the safe-area content about its centre. The safe area
  maps onto itself under a 180° turn, so nothing else changes; the status bar is
  hidden while flipped. Thresholds ±0.4 g with hysteresis, so tilting the phone
  back to read doesn't flicker it.
- **Audio held** while the model loads or if it falls behind: ~85 s, then the
  oldest is dropped so captions stay on what's being said now.
- **Pausing mid-sentence** ends that stretch; the model may close it with a full stop.
