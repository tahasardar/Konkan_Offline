# Konkan 1.2.1

Gameplay has no branded toolbar. A 44-point floating menu keeps navigation, help, Settings and About available. Player labels keep their across/left/right positions, show only names and card counts, and leave the meld area full width.

Group & front, Switch and Clear appear only for the relevant selection and use the same 44-point control height as Meld and Discard. Controls wrap into rows and Meld all reserves measured text/icon padding. An invalid selected group leaves Meld disabled; direct invalid attempts preserve the selection without a warning or sound. Valid groups below 51 can still be staged toward an opening.

Android hides navigation bars only while the table is active; swipe reveals them temporarily and menus/sheets restore them. Status bars and camera holes keep safe insets. The cutout's physical bounding box provides a fallback for edge-to-edge device modes reporting zero safe insets.

About Konkan is available from the main menu, Settings and gameplay menu. It includes game facts and Taha Sardar's public developer biography, portrait and links, reused from his Ayko Translation Plus project at his instruction. The portrait is unchanged and Android decodes it off the UI thread. Contact actions open an external app; they do not send messages automatically.

The splash plays the existing shuffle-riffle effect at 60 ms and your-turn chime at 800 ms. Reduced-motion intros use one chime. Audio respects saved volume/enabled settings and later cues do not play after a skip. The existing 19-cue sound bank remains unchanged.

Validation: Android assembly, 166 JVM tests and lint pass; 22 host controller groups include quiet invalid selection and legal sub-51 staging. Both Apple builds pass and native-hosted layouts were checked at 320, 428 and 1180 points. Final Android geometry checks cover 450 normal-font states, including 320×640 small portrait and 850×342 short landscape; each retains at least 48 dp of meld space, with 44-dp controls and non-overlapping pile targets. No Android emulator was recreated; the newest notch handling, immersive navigation and popup/About rendering still need a physical-phone check.
