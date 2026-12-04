import Foundation

public enum Suit: String, CaseIterable, Codable, Sendable {
    case hearts, clubs, spades, diamonds
    public var symbol: String {
        switch self { case .hearts: "♥"; case .clubs: "♣"; case .spades: "♠"; case .diamonds: "♦" }
    }
    public var isRed: Bool { self == .hearts || self == .diamonds }
}

public enum Rank: Int, CaseIterable, Codable, Sendable {
    case ace = 1, two, three, four, five, six, seven, eight, nine, ten, jack, queen, king
    public var label: String {
        switch self { case .ace: "A"; case .jack: "J"; case .queen: "Q"; case .king: "K"; default: String(rawValue) }
    }
    /// Table rule: the Ace counts 10, like the picture cards, in every meld and when left in hand.
    public var points: Int { self == .ace ? 10 : min(rawValue, 10) }
}

/// Physical deck provenance, independent of a card's red or black suit ink.
public enum DeckColor: String, Codable, Sendable { case red, blue }

/// A physical card has a unique ID, even when its face appears in both decks.
public struct Card: Identifiable, Hashable, Codable, Sendable {
    public let id: Int
    public let rank: Rank?
    public let suit: Suit?
    public init(id: Int, rank: Rank, suit: Suit) { self.id = id; self.rank = rank; self.suit = suit }
    private init(jokerID: Int) { id = jokerID; rank = nil; suit = nil }
    public static func joker(id: Int) -> Card { Card(jokerID: id) }
    public var isJoker: Bool { rank == nil }
    /// Stable catalog IDs: red naturals 0...51, blue naturals 52...103,
    /// red Joker 104, blue Joker 105. No extra serialized field is needed.
    public var deckColor: DeckColor { (id < 52 || id == 104) ? .red : .blue }
    /// What the card costs when it is still in a loser's hand. Table rule: a Joker left in hand counts only 2.
    public var penalty: Int { rank?.points ?? 2 }
    public var label: String { isJoker ? "Joker" : "\(rank!.label)\(suit!.symbol)" }
    public var face: CardFace? {
        guard let rank, let suit else { return nil }
        return CardFace(rank: rank, suit: suit)
    }
}

/// The exact face a Joker represents. It stays fixed while the Joker is on the table.
public struct CardFace: Hashable, Codable, Sendable {
    public let rank: Rank
    public let suit: Suit
    public init(rank: Rank, suit: Suit) { self.rank = rank; self.suit = suit }
    public var points: Int { rank.points }
    public var label: String { "\(rank.label)\(suit.symbol)" }
}

public struct SeededGenerator: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

public enum Deck {
    /// Two distinguishable 53-card packs: 52 naturals and one Joker per deck color.
    public static func standard() -> [Card] {
        var cards: [Card] = []
        for _ in 0..<2 {
            for suit in Suit.allCases {
                for rank in Rank.allCases { cards.append(Card(id: cards.count, rank: rank, suit: suit)) }
            }
        }
        cards.append(.joker(id: 104)); cards.append(.joker(id: 105))
        return cards
    }
    public static func shuffled(seed: UInt64? = nil) -> [Card] {
        var cards = standard()
        if let seed { var rng = SeededGenerator(seed: seed); cards.shuffle(using: &rng) }
        else { cards.shuffle() }
        return cards
    }
}
