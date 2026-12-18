# Verbatim v2 — recording + saved transcripts (retired)

The app before it became **Hear** (live captions only, nothing kept). Kept for
reference; nothing here is compiled. It recorded audio (PCM CAF → AAC),
kept a library of speaker-labelled transcripts (Parakeet Unified words + pyannote
diarization), with tap-to-play, search, rename/merge speakers and txt/srt export.

Worth reusing if recording comes back:
- `Store/Library.swift` — folders on disk, crash recovery, a cancellable queue
  that yields the recogniser to live captions.
- `Core/TranscriptBuilder.swift` — words + speaker turns → paragraphs.
- `Engine/SpeechEngine.swift` — includes the 0.32 s emission-lag correction
  (`Piece.init`) needed to line streamed words up with diarizer turns.
- `Tools/logiccheck` — 77 checks for all of the above.
