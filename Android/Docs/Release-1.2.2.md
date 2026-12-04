# Konkan 1.2.2

Stock and discard stay together at the center of the table. Melds use free regions above, below and on both sides of the central pile/timer area. The layout keeps those interactive areas clear and retains every meld through adaptive sizing and overflow navigation. Drag-to-add, drawing, discarding and flight anchors continue to use the actual card positions.

The menu has a smaller visible circle with a full 44-point touch area, separated from the table border by a gap. Visible turn instructions and the empty-table teaching panel are removed; the active timer shows only its clock/countdown. The detailed rules remain in How to play.

Meld appears only for a valid selected group on the player's turn. Discard appears only for exactly one selected card whose complete turn passes the engine's discard validation. This includes the first-opening threshold and the restriction on throwing back a discard pickup. Group, Switch and Clear remain contextual. With no available actions, the controls row takes no space. Double-tap and drag discarding still validate through the engine and do not depend on a visible Discard button.

All match rules, scoring, About profile and sound samples remain unchanged. This is an offline native Apple/Android update. No Android emulator was recreated; final Samsung rendering and safe-edge behavior need a physical-phone check.


Validation: Android APK assembly, 166 JVM tests and lint passed. Twenty-seven host controller groups cover legal-only action visibility and direct discard paths. The production Android geometry passed 96 direct fixtures, 250 seeded partitions and 3,960 integrated layouts across 495 dynamic control states; no melds were dropped or overlapped, and long fans remain reachable. Apple macOS and iOS builds passed, along with 660 Swift geometry checks and native-hosted screenshots/action probes. Native captures confirm center alignment and the removal of visible instruction blocks. These are host checks; this release has not been rendered on the physical S26 Ultra.
