import Foundation

/// Sound cues raised by the table model. The app plays them (SoundEffects); tests record them.
enum GameSound: String, CaseIterable, Sendable {
    /// A new round starts without showing the shuffle: a brief deck tap.
    case deal
    /// The two packets flex before releasing their edges.
    case shuffleBend
    /// Alternating card edges interleave rapidly.
    case shuffleRiffle
    /// The interleaved cards flutter down out of the bridge.
    case shuffleBridge
    /// The dealer taps the edges of the deck square against the felt.
    case deckSquare
    /// A card is drawn from the stock.
    case draw
    /// The top discard is taken.
    case takeDiscard
    /// A picked-up discard goes back on the pile.
    case putBack
    /// Cards are switched, grouped or moved within a hand.
    case arrange
    /// New melds go onto the table.
    case meld
    /// Cards are added to a meld on the table (Ta7shi).
    case ta7shi
    /// A Joker is taken from the table with its exact card.
    case jokerSwap
    /// A set gets its fourth card; all four go into the discard pile.
    case setComplete
    /// A card is thrown onto the discard pile.
    case discard
    /// It is your turn again.
    case yourTurn
    /// You won the round.
    case win
    /// Another player won the round.
    case lose
    /// A move was refused.
    case invalid
    /// A menu or button tap.
    case tap
}
