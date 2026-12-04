# Konkan 1.2.0 validation

The update replaces elimination with selectable fixed rounds and the confirmed Konkan contracts, points challenges and opposite partnerships. Both native implementations use the rules in [MatchRules.md](MatchRules.md). Team scores are charged once and displayed as two groups, while partner hands remain separate.

Android adds saved Portrait/Landscape selection, safe edges for system bars and display cutouts, animated Settings/help sheets that retain live settings views, separated portrait seats, and compact landscape controls/results. Game events now select the same deterministic sound samples and cue timings as Apple.

Verified on the final sources:

- Swift core: 168 tests, no failures.
- Kotlin core: 166 tests, no failures.
- Apple model suite: interaction, timer, privacy, match, preferences and winning-sound checks pass.
- macOS and iOS Simulator builds pass.
- Android APK assembly, JVM tests and lint pass (zero lint errors).
- Host Android controller: 21 groups pass, including scheduled finishes and sound events.
- Android layout arithmetic: 45 states checked at 400×850, 850×390 and 850×342 logical safe-content sizes; result controls and meld regions remain visible.
- Native Apple team-result capture reviewed: two team groups, shared 200/0 penalties and separate named hands.

An interim Android 16/API36 run verified match setup, preference identity/persistence, final-two mapping, one-round contracts, declaration and the three-pickup limit. The newest orientation, sheet transitions, safe edges and result rendering have not been run on a device. The user requested emulator removal before those final checks; both isolated AVDs and the task-installed API36 image were removed. No emulator was recreated. Physical S26 Ultra testing remains the next device check.

The APK is a locally signed development build, versionName 1.2.0, versionCode 4. Store signing is outside this update.
