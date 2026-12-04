# Android startup fix — 1.1.1

Version 1.1 accessed PhoneWindow’s WindowInsetsController before setContentView installed DecorView. That code path runs on API30+, while the original API29 emulator used a different path. The unchanged 1.1 APK was reproduced crashing on an isolated AOSP Android16/API36 ARM64 runtime with the exact null DecorView stack.

Version 1.1.1 installs content before configuring the window. Structural window flags are applied once, repeated bar appearances are cached, and inset callbacks only update geometry. Empty RoomFeltDrawable bounds return before creating a radial gradient. The main-menu status area now uses the same toolbar color as the game header.

Validation on the unchanged signed 1.1.1 APK:

- Three real process-stop/cold launches on Android16: 389ms, 328ms and 304ms; no crash entries.
- Activity recreation, 0×0/0×16/16×0 drawable bounds and twenty repeated inset dispatches passed.
- Menu/table visibility and actual toolbar/status pixel colors matched.
- Tap and pointer-hover magnification, enlarged-area dismissal, selected-card additions, rapid adjacent selection and persistent Settings root/body/previews/scroll passed.
- Gradle assembly, all111 JVM rules tests, lint and APK signature verification passed.

The Samsung handset was not connected; Android16 reproduction and verification used the emulator. Development crash logs, the original bugreport, APK hashes and capture harness live in the workspace scratch area, not in the app.

1.1.1 APK SHA-256: `d4c25512f324cf060293b77620cfe77426bfa607cdb8cbc3f86acd49d0bb9a31`.
