# Traditional printed card textures

Konkan uses a complete traditional English-pattern playing-card pack, including
52 faces, two historical jester Jokers, and matching patterned red/blue backs.
These are existing printed-style illustrations, not procedurally drawn courts.

## Source and permission

- Creator/publisher: AustinGabriel, Public Domain and CC0 Playing Cards.
- Official source: https://github.com/AustinGabriel/Public-Domain-and-CC0-Playing-Cards
- Pinned source revision: 3765067c32fcef42a30e87022332db729658e7cd
- License: CC0 1.0 Universal Public Domain Dedication (full text in LICENSE.txt).
- The publisher's source and license statement are preserved in UPSTREAM_README.md.
- Original download URLs and SHA-256 checksums are recorded in manifest.json.

## Integration

The original PNG artwork was normalized to 450 × 630 pixels using Lanczos
resampling and is bundled offline in the adjacent Assets.xcassets card_*.imageset
folders. Those asset files remain unchanged.

PrintedClassicFace reuses the original printed characters, narrow rank/suit
glyphs and pips through runtime crops. Ranks, suits and central pips follow the
same small, consistent sizing and clear margins as the other face versions.
Court artwork sits in a padded central box, clear of the corner indices.
ClassicCardView supplies one rounded silhouette without an added border or deck
dot. Hidden cards use the matching printed red/blue back; pack identity comes
from the card's original deck, never from its suit.

Source license does not require attribution, but these records are retained for
maintainers. AppIcon artwork is independently created and is not part of this pack.
