# Card artwork

The original printed **Classic** deck is the default. Optional faces are **Illustrated Classic**, **Kurdish**, **Arab**, **Football**, and **Celebrities**. Faces and backs are separate preferences. The earlier Large corners option is retired; its saved preference resolves to Classic.

## Original printed deck

The original `card_*.imageset` faces, two Jokers, and red/blue backs come from Austin Gabriel’s *Public Domain and CC0 Playing Cards*. The pinned revision, download URLs, image checksums, and CC0 license are recorded in `App/CardTextures/README.md`, `manifest.json`, and `LICENSE.txt`. These textures remain bundled and unchanged. The Classic option reuses their original characters, narrow printed rank/suit glyphs, and pips through runtime crops.

## Approved generated sheets

The user approved the following generated artwork. Its original generation files were saved under `/Users/mlstore/.codex/generated_images/01a1c1f4-f617-76f1-9dcf-f2f4d1fabe56/`.

| Face option / purpose | Bundled asset name | Original generation file |
| --- | --- | --- |
| Illustrated Classic court sheet | `deck_classic_art` | `exec-c07d8cd3-6cf2-416f-9d05-83eb135735ac.png` |
| Supplemental Classic Jack and blue Joker | `deck_classic_extra` | `exec-0dc147ba-75ef-4485-af16-6e7c37dbc135.png` |
| Kurdish court sheet | `deck_kurdish_art` | `exec-b5b0c3bd-2fd9-4f04-b0c7-3fc99f2c3903.png` |
| Arab court sheet | `deck_arab_art` | `exec-af56fb31-5e70-4193-8151-96988abf2002.png` |

The Illustrated Classic label distinguishes the approved generated portraits from the original Classic printed pack.

## User-supplied artwork

These images were supplied as attachments in this project’s conversation. The original attachment files were available under `/var/folders/br/x4tjy0611276j8qnc5b5z0h40000gn/T/` during authoring; bundled copies are the runtime sources.

| Purpose | Bundled asset name | Original attachment file |
| --- | --- | --- |
| Football faces: Neymar, Ronaldo, Messi and Suárez | `deck_football_art` | `codex-clipboard-5a424e82-579b-4f7a-a40b-9ef6f30598ca.png` |
| Celebrities: Kevin Hart, Shakira, The Rock and Margot Robbie | `deck_celebrities_art` | `codex-clipboard-771badbb-4d35-4fd7-99df-22e6bd19d658.png` |
| Zakho crest | `club_zakho` | `codex-clipboard-dcf6ccec-2998-4e77-a733-4dfdd3d7af67.png` |
| Duhok crest, transparent replacement | `club_duhok` | `codex-clipboard-5f5f742e-449c-4492-927c-ca5000fdb79d.png` |

## Official club crest sources

Retrieved on 10 November 2026:

| Bundled asset | Source |
| --- | --- |
| `club_madrid` | [Real Madrid's original header SVG](https://www.realmadrid.com/StaticFiles/RealMadridResponsive/images/header_logo_mobile.svg), saved without changes; viewBox `0 0 32 43`. |
| `club_barcelona` | The `fc-barcelona` symbol in [FC Barcelona's official SVG sprite](https://www.fcbarcelona.com/resources/v14.0.5-9439/i/svg-output/icn.svg#fc-barcelona), wrapped as a standalone SVG with its original paths, fills and viewBox `0 0 559.078 566`. |

The Duhok replacement is the original 1500 × 1500 RGBA attachment, copied without changing its raster pixels; its alpha channel includes fully transparent pixels outside the crest.

## Rendering and pack identity

All face styles share adaptive corner dimensions. Small cards keep legible ranks; larger cards grow the lettering more slowly than the artwork. The vertical gap follows the visible rank height, and the suit stays centered beneath it, including two-digit ranks. The lower corner mirrors the upper one. Hover magnification uses the visible card size throughout its animation. Number-card pips share a smaller fixed ink height.

`ClassicCardView.swift` keeps approved illustration sheets intact and selects card regions at runtime. `PrintedClassicFace.swift` does the same for the original printed pack, retaining its original characters and narrow printed glyphs. Source PNGs are not rewritten into a replacement set of card textures.

All face versions share small rank/suit indices with consistent visible ink size and clear top/side margins. Smaller central pips retain the exact number-card count and a common scale. Classic court illustrations sit inside a padded central box so portraits and borders stay clear of the corner rank and suit. Source indices can be masked before the exact current card indices are drawn; layout follows the current card value rather than labels baked into a reference sheet.

The default **Classic red & blue** backs retain the original printed back textures. Club choices are **paired packs**, each shown as two different backs in Settings:

| Setting | Red physical pack | Blue physical pack |
| --- | --- | --- |
| Real Madrid & Barcelona | White, navy and gold Madrid kit | Blue and burgundy Barcelona kit |
| Zakho & Duhok | White/red/sky-blue Zakho kit and supplied crest | Blue/yellow Duhok stripes and supplied crest |

Club crests are rendered directly over the kit pattern, without a white patch or decorative spade medallion behind them. Emerald & gold, Onyx & silver, and Royal purple & teal remain separate back choices. The two physical packs retain distinct identities even when their natural card faces match.

`AppSettings` migration version 2 restores original Classic faces once for earlier builds that defaulted to Kurdish. Later launches preserve the player’s chosen face style. Previous single-club back preferences map to their corresponding paired option.
