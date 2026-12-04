# Konkan — Iraqi Card Room

Native SwiftUI for iPhone, iPad, and Mac. Default: **two individual players** and an **eight-round match**, you against a local computer. Setup supports 1–8 rounds, a separate one-round Konkan game, three or four individual players, and four-player opposite partnerships. The accepted Kurdish rulebook in `Docs/Rules.ku.txt` replaces the earlier GDD. Current match rules are documented in [Docs/MatchRules.md](Docs/MatchRules.md). Later confirmed requests refine it: only unopened opponents are doubled on a first-drop Hand; **the Ace counts 10** everywhere (the rulebook text gives 11, or 1 in A–2–3); a completed four-card set in normal play goes straight into the discard pile; and a set's Joker goes to whoever lays the exact card it stands for.

## Open and run

1. Open `Konkan.xcodeproj` in Xcode.
2. Select **Konkan** and **My Mac** or an iPhone/iPad simulator.
3. Press **Run** (⌘R).

Requirements: Swift 6, macOS 14+ or iOS/iPadOS 17+. No third-party code packages, accounts, or network access are required. For a physical iPhone, select your development team and a personal bundle identifier in Signing & Capabilities.

## Arrange your hand

On wide windows (Mac, iPad) the hand panel stays pinned at the bottom, so your cards, Meld and Discard are always in view while the table scrolls above.


- **Single click/tap:** select or deselect a card at once. Multiple selection is supported. Selected cards rise slightly.
- **Drag within your hand:** insert a card at any position, before/after a card or at either end. A gold insertion marker shows the destination; the card follows your pointer and settles into its slot when released. Hand drops change indices only. Select several cards first to move them together; otherwise one card moves at a time. Rearrangement remains available outside your turn.
- **Switch:** select exactly two cards and tap Switch to exchange their indices, preserving every other card’s position. Selection clears after every successful arrangement or game action; rejected actions keep it for correction.
- **Group & front (G):** gather selected cards at the beginning of your hand, in the order you picked them. **Clear** only clears selection. Click a group chip to select the whole group.
- **Hand drops rearrange; table-meld drops add cards (Ta7shi)** — a dropped card settles from where you released it into its place in the meld. On your action phase in normal points play after opening with 51, select cards and press a meld’s **+** button or drop them onto that active meld. A declared or required Konkan player instead has a single pre-opening Ta7shi allowance and must keep new melds for the complete finish. Invalid additions and out-of-turn table actions are rejected. Draw/discard remain explicit actions.
- **Every card move flies** along a curve from the card's own slot to its destination: draws, throws, staging, undo, Hand and computer placements. A card you draw from the stock or the discard pile lands at the **right end of your hand**; the rest of your arrangement stays put. Stock cards entering a computer's hand stay face-down. A public discard taken by a computer leaves the pile face up and turns over as it joins the hidden hand; computer discards and placements turn face up on the way. While a card flies onto the discard pile, the card beneath stays visible. A set that gets its fourth card shows whole on the table for a moment (its last card lands on it), then all four cards fly into the discard pile.
- **Keyboard shortcuts** (plain letter keys): **D** draws from the stock; **F** takes the top discard; **S** switches the two selected cards; **G** groups the selected cards at the front of your hand **in the order you picked them** (the first card picked comes first); **M** melds the selected cards, or every ready group (Meld all); **B** puts a picked-up discard back. A key does nothing when its move is not available.
- **The computer plays step by step**, with a pause after each step and the step named in the status line: it draws; takes a Joker if it holds the exact card; lays its new melds; adds (Ta7shi) one card at a time; a set it completes shows whole, then goes into the discard pile; then it throws its discard. Reduce Motion skips the flight effects.
- **A meld counts only when its cards sit next to each other in your hand**, and a run only when it is held in order: A♣ 2♣ 3♣ (or high-to-low) counts, 2♣ A♣ 3♣ does not; a Joker stands for the card whose place it holds. Set cards may be in any order. Each such block gets a soft green glow with its points, and its chip lists the exact cards, e.g. `Q♥ K♥ ★A♥ · 30` (a Joker shows the card it stands for). Scattered cards that could form a meld elsewhere are not counted; drag them together first. A manual group that is itself a legal meld is never cut, but the next card in sequence beside it extends it (7♠ 8♠ 9♠ 10♠ grouped, J♠ beside it: 7♠–J♠); a partial group (two of three Jacks) never stops the others from counting. A Joker held between two groups it could complete joins the group **before** it (8♦ 8♠ 🃏 9♣ 9♥ is three 8s; put it after the 9s to give it to them). Otherwise, when blocks compete for a card, the split with the most opening points wins. Manual groups are not outlined.
- **Q♠ + Q♥ + Q♣ side by side = 30**, shown in the prepared score and the chip. Click a chip to select that meld. Pairs may be arranged manually but count no opening points.
- Prepared points are informational, even at 51. Use **Meld** explicitly to play a new group, **+** or a table-meld drop to add, or a table-meld drop to swap a Joker with its exact card.
- **Hand / Konkan:** a Konkan contract finishes with ten cards in valid new melds and a separate four-card meld, plus the final discard. After its one permitted pre-opening Ta7shi, the separate meld has three cards instead. Human melds must be adjacent and runs held in sequence. Normal points play keeps the first-drop 14-card Hand shortcut; a 13-card Konkan finish after Ta7shi does not receive that Hand bonus. Ordinary wins still require playing melds/additions and discarding. Finish animations play step by step; controls wait until they complete.
- **Double click/tap:** discard that one card on your action phase, subject to all obligations. Alternatively select one card and press **Discard**, or **drag the card onto the discard pile** (the pile lights up gold; a multi-card drag is refused).
- The hand keeps your own arrangement: there is no automatic sort button and no hint button. Movement animates and respects Reduce Motion.

## Deal and turns

- **Player timer:** choose **15 seconds**, **30 seconds**, or **1 minute** when creating a game. Every player (including computers) gets one allowance to draw and a fresh allowance to meld and discard after drawing. The table shows the active phase and countdown. Expiry draws one stock card or discards one legal card automatically. Incomplete staged openings are undone before the automatic discard; legal Joker swaps remain committed and the Joker may stay in hand; an unusable discard pickup is returned and replaced from the stock. Shuffling, dealing, and an already committed finishing animation do not consume player time. The chosen duration continues through the match.

- **106 physical cards:** two distinguishable 53-card packs, each containing 52 naturals and one Joker. Each natural face appears once in the red deck and once in the blue deck.
- Deal 14 cards per player and a 15th to the starter. The stock contains all remaining cards; the discard pile is initially empty.
- The starter **immediately discards one card** without drawing or melding. Other turns are draw → optional meld/add/swap → mandatory discard.
- Draw from stock or take the last discarded card. **You may simply keep a picked-up discard in your hand** (table rule); it just cannot be thrown straight back the same turn. An unopened **normal points player** who takes it must open with 51 in that same turn, **with the picked-up card or with other cards**. A Konkan player stays closed and may keep collecting discards across turns: at most three after an extra-round declaration, unlimited in the final or separate one-round Konkan game. Computers follow the active contract and take useful discards. If you cannot open, tap **Put back**: it returns to the discard pile (any staged cards return to your hand) and, once it has landed, a card is drawn from the stock for you (the same discard cannot be taken again). A stock draw cannot be undone, since it would reveal a hidden card.
- First drop in normal points play: new valid melds totaling **51 or more** in the same turn. A Konkan player may play new melds only as a complete legal finish; those new melds must also reach 51. Groups you lay wait on the table until your discard commits the turn (undo takes them back); the turn cannot end below 51. After opening, play any valid new meld or extend anyone's meld.
- When stock is empty, preserve the top discard and shuffle the rest into a new stock before drawing. If no cards are available to recycle, drawing from stock reports that no card is available.
- **Every round opens with a shuffle and a deal:** the deck splits into two bending packs, riffles together, bridges down and squares in the middle of the table. Cards are dealt from that same stack, three at a time in ordinary and extra rounds, **two at a time in the final or separate one-round Konkan game**, until everyone has 14; the starter takes a 15th. The remaining deck slides into the draw area before the first timer starts. Tap the table to skip.
- **The winner of a round starts the next one** with 15 cards (the first round of a match: you). Play passes to the right (counterclockwise): the next player sits on your right; the table seats everyone accordingly.

## Melds and values

- **Set:** 3–4 equal ranks with different suits. Two identical faces from the double deck cannot share a set.
- **Run:** 3+ consecutive ranks of one suit. Ace can start A–2–3 or end Q–K–A; K–A–2 is invalid.
- The guide's 14-card-run allowance is interpreted as **A–2–…–Q–K–A**, using distinct physical Aces at the two endpoints. The Ace cannot occur in the middle.
- Numbers score face value; J/Q/K **and the Ace** score 10 — low (A–2–3), high (Q–K–A), in a set or left in hand. A Joker uses the value of its represented card.
- Joker assignments and run orientation remain explicit so opening points cannot be inflated by silently changing them. Ambiguous interpretations are offered when choosing a meld.
- In normal points play, a completed **four-card set** goes **straight into the discard pile** (under the turn's own discard), including sets laid with four cards directly. So does a **run built from Ace to Ace** (A 2 … K A, 14 cards): nothing more can be added, so all 14 cards go into the pile. Its cards, a Joker included, are out of play until the pile is reshuffled into an empty stock. Runs remain active and extendable. **Exception:** every new meld in a declared/required Konkan finish remains face-up on the table, even a completed four-card set; an early Ta7shi completing an older table meld still follows normal disposal.
- When you lay a set with a Joker you **choose which card it stands for** (Meld all and Meld ask). Once open, whoever lays that exact card on the meld, with + or by dropping it, **takes the Joker**. An open player may **keep the retrieved Joker in hand for later or play it immediately**; there is no same-turn remeld obligation. Any other suit completes the set and sends all four cards, the Joker too, into the discard pile.
- Keep a final card to discard. Playing every card without a final discard is rejected.

## Scoring and match

- Default **eight rounds**; choose any fixed length from **1–8**, or the separate one-round everyone-Konkan mode. The special rounds follow the chosen length: for five rounds, round four offers extra Konkan and round five is final.
- In the extra round, trailing players may declare Konkan before their own draw. Declaration is binding and allows at most **three discard pickups across turns**.
- In the final round, one leading side is guaranteed and plays normally. Other sides within **100 points inclusive** may play points or declare Konkan; those more than 100 behind must finish Konkan. Konkan discard pickups are unlimited. Tied leaders currently use the first stable side as the guaranteed side.
- A final points challenger must cover its gap with the guaranteed side's **actual remaining cards**. With A 200/B 250, B finishing while A holds 50 wins; A holding 49 means A wins instead.
- Four-player partnerships are opposite seats **0+2 versus 1+3**, with summed totals. Either partner finishing wins the round for that side; both winning partners receive **zero**, including the non-finisher's remaining hand. A fully unopened losing team receives 100 total, or 200 for the 14-card Hand bonus; mixed teams add the opened hand to the unopened charge.
- Normal penalties: winner 0; unopened loser 100; opened loser the remaining cards' value. Ace 10 and a Joker left in hand 2. A first-drop 14-card Hand doubles only unopened opponents to 200. A 13-card Konkan after one Ta7shi wins the contract but does not earn that bonus.
- Penalties accumulate positively. Every player stays for the selected rounds; there is no elimination limit. Final match victory follows the points/Konkan rules rather than automatically following the first empty hand.

See [the complete match rules and worked examples](Docs/MatchRules.md), including declaration timing, 10+4/10+3 layouts and the one-round mode. Play is offline with local opponents and no backend.

## Card artwork

**Classic**, the original printed deck, is the default. Settings also offers **Illustrated Classic**, **Kurdish**, **Arab**, **Football**, and **Celebrities** faces. Every version uses small, consistently sized ranks and suits with equal clear margins, plus smaller central pips. Classic keeps its original characters and narrow printed glyphs; court artwork sits in a padded central box clear of the corner indices. Original assets and approved illustration sheets stay intact and are cropped only at render time. Card faces have one clean rounded edge, with conventional red hearts/diamonds and black clubs/spades.

Backs are a separate choice. **Classic red & blue** remains the default; paired club options give one physical pack **Real Madrid** and the other **Barcelona**, or one **Zakho** and the other **Duhok**. Club crests sit directly on the jersey patterns. Existing Emerald & gold, Onyx & silver, and Royal purple & teal backs remain available.

Original printed textures: [Austin Gabriel’s Public Domain and CC0 Playing Cards](https://github.com/AustinGabriel/Public-Domain-and-CC0-Playing-Cards), with pinned revision, checksums, and CC0 license under `App/CardTextures`. Approved generated sheets and supplied-art provenance are recorded in [Docs/CardArtwork.md](Docs/CardArtwork.md).

## Architecture

| File | Responsibility |
| --- | --- |
| `Sources/KonkanCore/Cards.swift` | Physical IDs, deck provenance, rank/suit values, shuffling |
| `Sources/KonkanCore/Melds.swift` | Runs/sets, explicit Joker faces and run orientation, validation and extension |
| `Sources/KonkanCore/Game.swift` | Deal, starter discard, draws/recycling, atomic turn validation, round scoring |
| `Sources/KonkanCore/GameAdvisor.swift`, `KonkanAdvisor.swift` | Normal opponent strategy and contract-specific exact Konkan planning |
| `Sources/KonkanCore/Match.swift`, `MatchRules.swift` | Validated match configuration, opposite sides, round roles and match outcomes |
| `Sources/KonkanCore/KonkanRules.swift` | Injected player contracts, pickup/Ta7shi progress and finish layout validation |
| `Sources/KonkanCore/MeldFinder.swift` | Exact disjoint hand analysis, adjacent-block ready analysis and shared candidate search |
| `App/TableModel.swift` | Free hand insertion/Switch, ready analysis, Hand finishing, motion events, computer turns and match standings |
| `App/GameTableView.swift` | Adaptive table, drag destinations, ready highlights, Konkan/Switch controls, finished sets and card-flight layer |
| `App/ClassicCardView.swift` | Approved sheet regions, uniform card indices/pips and card backs |
| `App/PrintedClassicFace.swift` | Original printed characters and glyph crops within the shared small-index layout |
| `Tests/AppModelSmoke/PrivateGroupingSmoke.swift` | Reproducible integration checks for private UI model behavior |

`Game` is a value type. `preview(actions:)` supports incomplete private preparations; `preview(plan)` and `submit(plan)` validate the complete turn, including exactly one mandatory discard. Failed validation leaves live state unchanged. A complete plan advances the turn or finishes the round.

`Game(state:)` is a trusted fixture/restoration entry point; do not supply unvalidated remote data. Games and match scores are currently held in memory. Public core models support Codable for a future save format. The computer uses bounded meld search and legal additions, and takes a table Joker with its exact card when that improves its turn, keeping it or playing it under the same rules as the human.

## Verify

```sh
swift test
./Scripts/test-app-model.sh
xcodebuild -project Konkan.xcodeproj -scheme Konkan -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project Konkan.xcodeproj -scheme Konkan -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

Core validation covers fixed match lengths, partnerships, final points challenges, binding declarations, across-turn Konkan progress, exact 10+4/10+3 planning, and the original rules: adjacent-only ready analysis, the opening rule for discard pickups, the computer's Joker taking, physical deck conservation including archived sets, Ace orientation, Joker replacement, opening/turn obligations, recycling, exact hand analysis, Hand planning and bonus boundaries. The app model suite verifies insertion at every boundary, Switch, automatic readiness, on-turn table drops, atomic Hand, public/hidden motion events, match standings, the computer's step-by-step turn and completed sets pausing on the table. Performance checks validate exact partitions and report timings without machine-dependent thresholds.

## Shuffle performance

The shuffle caches card-back textures and felt grain, uses an adaptive curved mesh, and drives the final deck-to-stock slide with explicit progress. See `Docs/ShufflePerformance.md` for measured before/after Instruments results and `./Scripts/benchmark-deal.sh --trace` to reproduce the capture.


## Compact table and About

Gameplay uses a full-width board with small across/left/right name-and-card-count labels. The branded gameplay toolbar is replaced by one floating menu for navigation, help, Settings and About. Selection actions use 44-point buttons that wrap to fit; Group appears for two or more selected cards, Switch for exactly two and Clear for any selection. Invalid meld selections keep Meld hidden without a warning.

About Konkan includes game facts and Taha Sardar's public developer profile, portrait and links, reused from his Ayko Translation Plus project at his request. The splash uses the same existing card-riffle and chime sounds on Apple and Android, respecting sound preferences and skip/reduced-motion behavior.


The centered table places stock/discard at its geometric middle and uses four free regions around the piles and timer for melds. Overflow pages and local horizontal card scrolling retain access to crowded/long groups. The visible board keeps only the timer, with no turn instructions or empty-table teaching block. Meld and Discard appear only when their selected action is valid; empty action rows take no space.
