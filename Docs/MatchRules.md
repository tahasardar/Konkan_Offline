# Match rules

These are the current confirmed table rules for the native Apple and Android games. The original Kurdish rulebook remains unchanged as historical source material in `Rules.ku.txt`; later confirmed rules below take precedence.

## Choose the match

The default is **eight rounds**, with two individual players. New-game setup offers:

- A fixed match of **one to eight rounds**.
- A separate **one-round Konkan game**, where everyone must finish with Konkan and the first valid finisher wins.
- Individual play with two, three or four players, or **opposite partnerships with exactly four**.

There is no elimination threshold. Every seat stays in the match until it ends. Play is offline against local computers; no account, backend or network service is used. Match state is held in memory; settings persist locally.

The special rounds follow the selected length, rather than always being numbered seven and eight:

| Selected length | Ordinary rounds | Extra-Konkan round | Final round |
| --- | --- | --- | --- |
| 8 | 1–6 | 7 | 8 |
| 5 | 1–3 | 4 | 5 |
| 2 | None | 1 | 2 |
| 1 | 1 | None | None |

Choosing one round in the normal match mode plays one ordinary round. Its finisher wins the match.

The separate one-round Konkan mode has no guaranteed points player: everyone has the Konkan objective from the start.

## Deal and play

There are 106 physical cards: two 52-card packs plus one Joker per pack. Everyone receives 14 cards; the starter receives 15 and must immediately discard one, before drawing, adding or melding. The discard pile starts empty. The round finisher starts the next round. Turns pass counterclockwise.

Ordinary and extra-Konkan rounds deal in packets of three. The final round and the separate one-round Konkan game deal **two by two**. The total hand sizes do not change.

After the starter's first discard, each turn draws one card, optionally plays legal cards, then discards exactly one. A stock draw cannot be undone. A discard pickup cannot be thrown straight back; Put back restores that pickup and the staged turn, then draws from stock. An empty stock recycles every discard except the visible top card.

Normal points play retains the 51-point opening rule: new melds in the initial drop must total at least 51 in one turn. An unopened points player taking the discard must open that turn, using the picked card or other cards. After opening, a points player may add to anyone's active meld or replace a Joker with its exact represented card.

## Extra-Konkan round

Players or partnerships whose cumulative penalties are higher than the leading side may choose to **declare Konkan**. Otherwise they continue normal points play. Sides tied for the lowest total do not receive this extra declaration option.

A declaration is binding for that round. Make it at the beginning of your own turn, **before drawing or placing cards**; the starter may declare before the required first discard. A player who has already opened or placed cards cannot declare. Drawing and putting the card back does not reopen the declaration window.

A declared extra-Konkan player may take at most **three discard cards across all their turns**, not three per turn. Returning an uncommitted discard pickup with Put back restores the pickup count. Stock draws are not limited by this rule.

## Final round

Roles are resolved from cumulative penalties at the beginning of the final round; lower totals lead. In partnership play, use each side's summed total.

One side is **guaranteed** and continues normal points play. The current tie default selects the first stable side when leading totals are equal: the first seat in individual play, or the first opposite pair in partnership play. Other sides tied with it have a gap of zero and remain points-eligible.

For every other side, compare its total with the guaranteed side:

- A gap of **100 or less**, including exactly 100: it may play for points or declare Konkan.
- A gap **greater than 100**: it must play Konkan.

For example:

| Player | Total | Gap behind A | Final-round role |
| --- | ---: | ---: | --- |
| A | 200 | 0 | Guaranteed; points play |
| B | 250 | 50 | Points or optional Konkan |
| C | 320 | 120 | Must finish Konkan |
| D | 400 | 200 | Must finish Konkan |

A player declaring or required to play Konkan in the final round has **unlimited discard pickups**. The same applies to everyone in the separate one-round Konkan game.

A Konkan finisher wins the match for their side. If the guaranteed side finishes first, it wins. A different points player who finishes first must cover the gap using the guaranteed side's **actual cards remaining in hand**:

- A starts at 200 and B at 250: if B finishes and A holds cards worth 50 or more, B wins.
- If A's remaining cards total 49, A wins instead, even though B finished the round first.

Use actual remaining card values for this comparison, not the unopened 100-point charge or a doubled 200-point charge. In partnerships, add the actual cards remaining in both guaranteed partners' hands.

## The Konkan finish

A player with the Konkan objective remains closed while collecting cards. Taking a discard does **not** force a same-turn51-point opening. They cannot play partial new melds to the table; their new melds must go down as one complete legal finish.

The finish contains:

- **Ten cards in valid new melds**, plus a separate **four-card meld**.
- Exactly one additional card for the mandatory final discard.

The ten cards may be divided among valid groups, for example 10,7+3,6+4,5+5 or4+3+3. The separate four-card meld may be a run **or** a set. Every card is used once. Each run or set follows the usual suit, rank, Ace and Joker rules. The new melds must still total at least **51 points**. Every new meld in a declared or required Konkan finish stays face-up on the table, including completed four-card sets. Only the final discarded card goes to the discard pile; this exception does not change normal players' completed-meld disposal or an early Ta7shi that completes an older table meld.

A Konkan player may use **one pre-opening Ta7shi card during the round**: add that one card to an existing active table meld without opening. This may happen on an earlier turn or as part of the finishing turn. It does not permit a Joker swap, a two-card addition or an addition to a new meld being prepared in the same turn. The player remains closed and keeps the final discard obligation.

After that single Ta7shi, the final new-meld layout becomes **ten cards plus a separate three-card meld**, followed by one discard. The earlier added card does not count toward the new melds' 51-point opening total. A second pre-opening Ta7shi is rejected.

Arrange the human hand's melds next to each other; runs must be held in sequence. The finish control validates the complete layout. Reordering or grouping cards privately never plays them automatically.

## Partnerships and penalties

Opposite seats form the teams: **0+2 versus 1+3**. A side's cumulative score is the sum of its two members' scores. In ordinary rounds the normal round penalties accumulate. If either partner finishes the round, that side wins the round and **both winning partners receive zero**, including any cards left in the non-finishing partner's hand.

Individual normal penalties remain: the finisher receives 0; an unopened loser receives 100; an opened loser receives the actual value of cards left in hand.

Partnership scores are shared and displayed as one side total; the hands stay separate. Both winning partners receive zero. On the losing side:

- Both partners unopened: 100 total for the side, or 200 total when the winning finish earns the 14-card Hand bonus.
- One partner opened: that partner's remaining cards plus 100 for the unopened partner after a normal finish, or plus 200 when the 14-card Hand bonus applies. For example 20+100=120 in a normal round.
- Both partners opened: add their actual remaining-card values.

The side total is charged once, not once to each partner. The UI shows the shared team score.

Numbers retain face value; Ace, J, Q and K count 10 everywhere. A Joker counts its represented value in a meld and 2 when left in a losing hand.

The existing **Hand bonus** is separate from satisfying a Konkan contract: a first-ever drop of all 14 cards as new melds, with the 15th discarded and no earlier placement or Ta7shi, doubles only unopened opponents' penalties to 200. Already-open opponents keep their normal remaining-card penalties. A valid 13-card Konkan after the permitted Ta7shi still wins its Konkan objective, but **does not receive this 14-card Hand bonus**.

The final match winner is resolved by the final-round rules above, not by assuming that the first player to empty their hand always wins the match or by applying an elimination limit.
