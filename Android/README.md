# Konkan for Android

A native Kotlin version of the Iraqi card room, using Android Canvas and the same bundled card artwork as the iPhone, iPad and Mac game. Default: two individual players and an eight-round match, you against a local computer. Setup supports 1–8 rounds, a separate one-round Konkan mode and four-player opposite partnerships. Android 8.0 (API 26) or newer; phones and tablets, portrait and landscape.

## Open and build

Open this **Android** folder in Android Studio. Let Studio select the local Android SDK, choose a JDK 17 or newer for Gradle, and install SDK Platform 36 when prompted. The checked-in wrapper selects Gradle 8.14; the project uses Android Gradle Plugin 8.11.1 and Kotlin 2.2.20. The development build was verified with Android Studio's JBR 21.

Select the `app` configuration and press Run to install on a connected phone or emulator. From a terminal in this folder:

```sh
./gradlew :app:assembleDebug :app:testDebugUnitTest :app:lintDebug
```

The installable APK is `app/build/outputs/apk/debug/app-debug.apk`. It is a development build signed with the local Android debug key. Store release signing is a separate step.

## Play and arrange

- Tap a card to select it; tap others to select several. Selection is immediate. Tap a selected card to deselect it.
- Drag a card, or a selected packet, to any hand position. A gold marker shows the insertion point. Rearranging is private and remains available during opponents' turns.
- Select exactly two cards and press **Switch** to exchange their positions. **Group & front** moves the selected cards to the front in pick order.
- Adjacent valid runs and sets glow green and show their points. A run must be held in sequence, ascending or descending. Prepared points do not play cards automatically.
- Tap stock or the top discard to draw on your draw phase. A newly drawn card lands on the right.
- Press **Meld** for selected cards or **Meld all** for adjacent prepared melds. On your action phase, select cards and tap a table meld, or drag them onto it, to add or swap its Joker. Ambiguous Joker assignments open a felt sheet with the represented cards shown as choices.
- Double tap one card, select one and press **Discard**, or drag one onto the discard pile to end the turn.
- **Konkan** validates ten cards in new melds plus a separate four-card meld and one discard. After its single pre-opening Ta7shi, the separate meld is three cards instead. Normal points play also keeps the first-drop fourteen-card Hand shortcut; the thirteen-card Konkan finish does not earn that Hand bonus.
- The bottom panel reserves the visible upper part of each card. The hand stays anchored at the lower content edge; selection, green point badges, grouping and information grow upward. **Meld** appears only for a valid selected group, and **Discard** only for one selected card whose complete turn is legal; **Meld all**, **Group & front**, **Switch**, **Clear**, **Undo** and **Put back** appear when applicable. Wide layouts place actions beside the hand header. The system navigation bar hides while the table is active and returns for menus and sheets; a swipe reveals it temporarily. Status-bar and camera-cutout safe edges remain reserved, including a punch-hole bounding-box fallback in landscape.

The computer draws, melds, adds, takes Jokers and discards step by step. Cards fly between their actual table locations; hidden computer cards stay hidden. Each round starts with the same split, curved riffle, bridge and square shuffle timing used on Apple platforms, followed by packets of three in ordinary/extra rounds or **two in the final and separate one-round Konkan modes**, then a continuous deck slide to stock. Tap the table to skip the deal.

The seven-card menu fan, gold spade seal and cream/gold rows follow the current iOS design. **New game** opens the match mode, 1–8 round count, individual/opposite-partner play, player count (2–4), Easy/Hard/Very hard level and 15/30/60-second timer setup before dealing. Settings include a saved **Portrait / Landscape** choice (default Portrait, no automatic rotation), five table palettes, six face styles, six back styles, sound/volume, computer pace, new-game difficulty and hand-point display. The illustrated help sheet has fifteen indexed sections and real-card examples. Joker choices use a full felt sheet; round results appear inside the table with winning melds, remaining hands, penalties, match standings and the next-round button. Menu, help, settings and backgrounding pause play; settings persist locally. Sheets slide and fade over a stable paused screen, and manual orientation changes retain the open sheet and its previews.

## Accepted table rules

The original Kurdish rulebook is preserved in `Docs/Rules.ku.txt`. Later confirmed table rules take precedence, matching the current Apple engine:

- 106 physical cards: two 52-card packs plus one Joker per pack. Fourteen cards each; the starter has fifteen and **discards immediately**. The initial discard pile is empty.
- First opening must total at least 51 in one turn. Ace, J, Q and K count 10; numbers keep their value. A Joker has its represented value in a meld and costs 2 if left in a losing hand.
- Sets have three or four equal ranks with distinct suits. Runs have three or more consecutive cards in one suit; Ace can be low or high, never in K–A–2. A full A–2–…–K–A run may use the two physical Aces.
- An unopened normal points player taking the discard must open with 51 that turn, using that card or other cards. An open player may keep it. Konkan players remain closed while collecting discards: at most three across turns in the extra round, unlimited in final/one-round Konkan play. The picked-up card cannot be thrown straight back; **Put back** restores the draw and staged cards, then draws from stock.
- Open players may add to anyone's active meld. The exact represented card retrieves a table Joker, which may remain in hand. In normal play, a fourth set card sends the whole set to the discard pile; so does a completed fourteen-card run. Other runs stay active. All new melds in a declared/required Konkan finish stay face-up on the table, including completed four-card sets. An early Ta7shi completing an older table meld still uses normal disposal.
- Keep one card for the mandatory discard. Stock exhaustion recycles all discards below the top card.
- Normal penalties: winner 0; unopened losers 100, or 200 only for a first-drop fourteen-card Hand; opened losers count their remaining cards. Every seat stays through the selected rounds. The round finisher starts the next round. In partnerships both winning players score zero, including the partner who still holds cards. A fully unopened losing side receives 100 total, or 200 for a 14-card Hand; a mixed side adds its opened hand to the unopened charge. Team scores are shared, while hands remain separate.
- The final two rounds follow the chosen length: eight rounds gives extra Konkan in seven and the final in eight; five rounds gives four and five. In the final, one side is guaranteed; a gap of 100 or less permits points play or optional Konkan, while more than 100 forces Konkan. For A 200/B 250, B finishing with A holding 50 actual card points wins; 49 means A wins. Ties currently guarantee the first stable side.
- Optional Konkan must be declared at the beginning of the player's own turn, before any draw or placement, and is binding. The finish is 10+4 valid new-meld cards, reduced to 10+3 after one permitted pre-opening Ta7shi; new melds still need 51 points. A thirteen-card finish satisfies Konkan without the fourteen-card Hand bonus.

See [the complete current match rules](Docs/MatchRules.md) for every mode, opposite seats 0+2/1+3, declaration limits and scoring examples. The game is offline with local opponents and no backend.

Matches are held in memory. The running match survives menu use, backgrounding and rotation; ending the app process starts fresh. Settings persist locally.

## Architecture and rendering

`core/` is pure Kotlin: physical deck identities, immutable snapshots, run/set/Joker validation, atomic turn submission, adjacent readiness and local opponents. MatchConfiguration/MatchRound resolve fixed lengths, opposite sides, final-round roles and outcomes; per-player RoundContract/RoundProgress enforce Konkan pickup limits, Ta7shi and finish layouts. `GameController.kt` owns presentation drafts, hand ordering, timed turns, step-by-step opponents, scoring and motion events. Searches run on one worker and cancelled results cannot change a later game.

`CanvasGameView.kt` owns table geometry, compact name/count player labels, stock/discard piles, phase clock, hand and touch input. Gameplay has one floating menu button and no branded toolbar or wide side columns. Across/left/right seating is preserved. Group, Switch and Clear use the same 44-dp button height as Meld and Discard; actions wrap into rows and Meld all reserves measured icon/text padding. Invalid selected groups keep Meld hidden without a warning. It animates card flights, drag previews, Joker peel/spin/sparkles and the dealer with the Android frame scheduler. The curved dealer uses a bounded twelve-strip bitmap mesh with at most twenty visible layers and shared vertex storage.

`CardPainter.kt` builds original-art 220×312 textures on a background worker, including a retained antialiased rounded mask and soft shadow. Drawing neither decodes nor crops the source artwork. Raw sources have a 16 MiB cache limit per painter; menu/settings previews request only their displayed cards and dispose on detach. `TableSceneCache.kt` retains the stable table in a composited RenderNode on hardware API 29+ or a bitmap fallback: dealer and flight overlay frames reuse it rather than repainting every label and stationary card. State, size, theme, texture and card-visibility changes invalidate it; active hand rearrangement draws live.

`MainActivity` reserves status-bar and display-cutout insets on every edge, including landscape camera holes. Navigation bars hide only during the table and reappear for menus, About, settings and help. The manifest identifies the app as a game; Android 16 documents games as an exception to its large-screen orientation override. See [Android 16 behavior changes](https://developer.android.com/about/versions/16/behavior-changes-16).

`AndroidTheme.kt` copies the iOS palette/layout tokens and supplies native vector icons. `MainActivity.kt` owns the splash, menu/setup, settings, illustrated help, saved preferences and lifecycle. See [iOS parity and validation](Docs/IOSParity.md) for the source mapping and current limits.

Classic textures and their CC0 license/provenance are bundled under `app/src/main/assets/licenses`. Approved artwork provenance is retained in `Docs/CardArtwork.md`. All card assets ship inside the APK.

## Verification

The project JVM suite covers match configuration, final-round outcomes, partnerships, declaration timing, persistent Konkan progress, legal contract-aware opponents, and the original rules: physical identities, immutable snapshots, opening/turn rules, Ace endpoints, explicit Joker assignments, recycling, completed sets, adjacent readiness, strict Hand scoring and all opponent levels. `assembleDebug`, `testDebugUnitTest` and Android lint pass. Android 16/API36 testing reproduced and fixed the earlier startup insets crash, verified three cold launches and lifecycle/insets/settings checks. The newest manual orientation, sheets, compact layout, navigation-bar hiding, camera-hole fallback and About page have passed compilation and host checks; final physical-device rendering checks remain pending after emulator testing was stopped on request. Historical API 29 emulator checks cover installation, 2/3/4 players, both orientations, rapid selection, Switch, grouping, insertion, stock drawing, double-tap and drag discarding, bot turns, menu/settings and phase timeouts.

The initial slow emulator was forcing SwiftShader software rendering and had an invalid zero-size app window. With a visible window and corrected Pixel 7 host rendering on the M2 development Mac, the old APK baseline recorded 407 frames with a 19 ms p95. This is an emulator baseline, not a measured gain from the new caching. Frame timing on a physical Android phone has not been measured. Android native fonts, system bars and inset behavior differ from iOS; identical pixels or device performance are not claimed.


## About and intro

About Konkan is reachable from the main menu, Settings and the floating gameplay menu. It describes the game and shows Taha Sardar's public developer profile, portrait and contact links, reused from his Ayko Translation Plus project at his request. The portrait is decoded off the UI thread only when About opens.

The splash plays the existing shuffle-riffle cue as the cards arrive and the your-turn chime as the seal appears. It respects saved sound settings and skips later cues if the intro is skipped or backgrounded. No new sound bank was added.


## Centered table

The stock and discard pair is centered in the board, with a compact countdown below. Melds fill free space above, below and beside the central island. No turn instructions or empty-table teaching box occupy the board. Overflow meld pages use vertical swipes; a long group can pan horizontally within its own clipped area, and tapping still enlarges it. Newly placed melds select their visible page automatically. The small visible menu retains a 44-dp touch target and a gap above the table.

Action rows collapse completely when there is no available action. The engine controls discard availability, so unopened pickups, sub-51 staged openings and throwing back the picked-up card cannot offer an invalid Discard button. Double-tap and drag discarding remain available through their existing validated paths.
