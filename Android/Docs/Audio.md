# Android sound verification

The Android app plays the same 19 procedural cues as the Apple app. `App/SoundEffects.swift`’s deterministic `SoundSynth.render` recipes were exported to mono 44,100 Hz, signed 16-bit PCM WAV files under `app/src/main/assets/audio/`. Every file has nonzero samples and the intended peak; the full bank is 821,978 bytes. The APK stores all 19 WAV files uncompressed, so SoundPool can load them through asset file descriptors.

`AndroidSound.kt` preloads and decodes asynchronously, mixes up to eight short cues, uses the same cue coalescing intervals and squared volume slider response, and never synthesizes or decodes sound during animation. It respects the Sound effects toggle and the device’s media volume. It does not change system volume or request microphone access.

The isolated development emulator previously disabled speaker output in both its AVD configuration (`hw.audioOutput=no`) and launcher (`-no-audio`). Its workspace launchers now select CoreAudio, with speaker output enabled and microphone input disabled. No global AVD was changed.

Verification on the final version 1.1 APK (`954c1bab4ec79e540644899f6f3ba9d5397df2c5e6320027b29c7256d432811c`):

- All 19 samples loaded successfully.
- Sound effects was enabled through the actual Settings screen; the existing 55% in-game volume was preserved.
- The Play a sample control returned SoundPool stream ID 1 at gain 0.3025, with GAME audio usage.
- AudioFlinger speaker frames increased from 1,335,840 to 1,342,176. Master mute was off and the output reported zero write errors.
- Android media volume was unmuted at 15/15. macOS default output was MacBook Air Speakers at 48 kHz, 81% volume and unmuted.

This verifies decoded samples, successful playback and speaker-output writes. Physical audibility still depends on the user’s selected output device and hardware.


## Version 1.2 event parity

GameController now emits the gameplay cues explicitly, matching the Apple TableModel. Canvas no longer guesses sound names from card flights. Dealt packets use `draw`; returning a discard uses `putBack` then `draw`; staging emits `meld`, `ta7shi` or `jokerSwap`; collecting a normal completed group emits `setComplete`. The shuffle cues occur at 0, 650, 1500 and 2250 ms. Finishing sounds use the resolved match-winning side in the final round, or the round-winning side otherwise, including opposite partners. UI selection and menu taps keep their own tap cue without duplicating gameplay audio.

A host controller harness checks cue order/counts and cancellation. All 19 bundled WAV files retain the exact Apple samples. The latest timing and sheet changes still need a physical-phone check; emulator testing was stopped and the isolated test images removed at the user's request.
