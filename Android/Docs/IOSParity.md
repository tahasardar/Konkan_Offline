# Android and iOS presentation parity

The native Android app follows the current Apple app's artwork, layout tokens, labels and motion design. It uses Kotlin, Android Canvas and native views, without Compose or AndroidX. Matching source values does not make native Android and Apple text rendering pixel identical.

## Source mapping

Paths below are relative to the repository root; Android classes live in `Android/app/src/main/java/com/konkan/cardroom/`.

| Apple source | Android counterpart | Ported behavior |
| --- | --- | --- |
| `App/Theme.swift` | `AndroidTheme.kt`; felt drawing in `MainActivity.kt` and `CanvasGameView.kt` | Palette RGB values, cream/gold/dim/ready colors, radii, sparse 120-point weave and menu vignette |
| `App/SplashView.swift`, `App/StartMenuView.swift` | `MainActivity.kt` | Animated card fan and seal; seven-card menu hero; Continue/New game/How to play/Settings rows; in-place player, level and timer setup |
| `App/SettingsView.swift` | `MainActivity.kt` | Felt sheet, table swatches, paired back previews, face rows, sound/volume, pace, level, hand points, help and match/menu actions |
| `App/RulesHelpView.swift` | `MainActivity.kt` | Fifteen numbered sections, sticky topic chips, real-card examples, opening/Joker/Hand/scoring explanations and closing controls |
| `App/GameTableView.swift` and its table components | `CanvasGameView.kt` | Full-width table, small across/left/right name/count labels, floating menu, piles, phase clock, meld area, ready-point boxes and responsive44dp hand controls |
| `App/DealerDeckView.swift` and card motion views | `CanvasGameView.kt` | Split, curved riffle, bridge, square, three-card packets, continuous deck-to-stock slide, arcing card flights and Joker effects |
| Apple meld-choice and result views | `CanvasGameView.kt`, `RoundResultView.kt` | Felt Joker assignment sheet and inline round results, with card inspection and next-round/new-match actions |
| Apple card views and asset catalog | `CardPainter.kt`, `app/src/main/assets/cards/` | The same bundled classic and approved themed artwork, white faces, two pack backs, antialiased corners and soft shadows |

## Appearance and layout

`AndroidTheme` has exactly five table palettes: **Emerald felt, Royal blue, Burgundy, Midnight and Walnut**. Its eight color roles per palette are copied from `App/Theme.swift`; Android converts those normalized RGB values to 8-bit colors. Menu/settings and the table read the same selected palette.

There are six face styles: **Classic, Illustrated Classic, Kurdish, Arab, Football and Celebrities**. There are six paired back styles: **Classic red & blue, Emerald & gold, Onyx & silver, Royal purple & teal, Real Madrid & Barcelona, Zakho & Duhok**. Artwork selections take effect immediately and remain local preferences.

The hand reserves half the full card height at the lower content edge. Selected cards lift; ready-point chips, notices and grouping controls add space above the hand. Meld and Discard are always present; Meld all, Group & front, Switch, Clear, Undo and Put back follow the same availability rules as iOS. A true Hand has its own conditional action. Landscape/wide layouts move actions beside the hand title. Android status/navigation bars and cutouts retain native safe insets.

Apple's system and rounded fonts are not redistributed. Android uses its native serif, sans-serif, medium and monospaced families with the corresponding sizes/tracking. Native font metrics, text wrapping, icons and OS chrome can differ; the port is not a claim of pixel-perfect output on every display.

## Retained rendering

- Card artwork is decoded, cropped and composed on the painter's worker; a frame draws normalized cached bitmaps. A rounded alpha mask fixes the non-antialiased software clip edge, and one cached shadow is reused. Each painter bounds raw source storage to 16 MiB. Settings previews request only their one face or two backs and dispose on detach; help uses one shared painter.
- Felt is baked on size/theme changes. `TableSceneCache` records stationary table content into a composited RenderNode on hardware API 29+, with a retained bitmap fallback for older/software canvases. Its cache is invalidated by state/layout/theme/artwork/visibility changes.
- Dealer and flight frames place moving cards above that stable scene. They do not ask the app to repaint all stationary cards and text each frame. Drag/reordering draws live while cards move. The shuffle mesh has twelve strips, bounded layers and reused vertex arrays.
- `GameController` keeps draft validation and ready analysis outside frame drawing. Computer searches use a worker; cancellation prevents stale results changing a new game. The frame scheduler runs while motion is active.

## Validation and interpretation

The reference was the current iOS app, read alongside its SwiftUI sources. A separate development-only UI-test harness captured fresh menu, setup, table, selection and settings screens in portrait and landscape without changing production Apple code. Its generated artifacts were kept in the development scratch area under `work/ios-reference/harness/` and `work/ios-reference/captures/`; Android comparison captures were under `work/android-parity/`. These local screenshots and harness build products are not app dependencies or included in the source distribution.

The Android build checks are reproducible from the `Android` directory:

```sh
./gradlew :app:assembleDebug :app:testDebugUnitTest :app:lintDebug
```

The JVM rules suite has 166 tests. Emulator interaction checks include 2/3/4-player setup, both orientations, selection, switch/group/insertion, stock and discard actions, computer turns, phase timeouts, menu/settings and saved artwork changes. Screenshots were reviewed against the iOS references; that does not establish pixel identity or physical-device frame timing.

An early lag report came from an emulator forced to SwiftShader software rendering, together with a zero-size app window. That setup was unsuitable for drawing performance conclusions. After correcting the visible window and Pixel 7 host-renderer setup on the M2 Mac, the old APK baseline recorded **407 frames, p95 19 ms**. This is a baseline only; no candidate speedup is inferred from it. Physical Android device timing remains unmeasured.


Version 1.2.1 removes the gameplay toolbar and large side chairs, keeps name/count labels around the table, and adds full-size wrapping selection actions and quiet invalid selections. The splash now plays shared existing cues, and About includes the developer's verified public profile/photo. Compilation and host geometry/controller checks cover these changes; final Samsung camera-hole, immersive navigation and popup/sheet rendering still require a physical-phone check. The user-requested emulator removal remains in effect.
