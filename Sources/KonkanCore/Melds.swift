import Foundation

public enum MeldKind: String, Codable, Sendable { case run, set }

public struct MeldSlot: Hashable, Codable, Sendable {
    public let card: Card
    public let face: CardFace
    public init(card: Card, face: CardFace) { self.card = card; self.face = face }
}

public struct Meld: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public let kind: MeldKind
    public var slots: [MeldSlot]
    public var ownerIndex: Int
    /// Absolute first run position: low Ace=1, 2...K=2...13, high Ace=14.
    /// Explicit positions are checked against slot order. Nil supports legacy fixtures.
    public let runStart: Int?
    public init(id: UUID = UUID(), kind: MeldKind, slots: [MeldSlot], ownerIndex: Int = 0, runStart: Int? = nil) {
        self.id = id; self.kind = kind; self.slots = slots; self.ownerIndex = ownerIndex; self.runStart = runStart
    }
    public var cards: [Card] { slots.map(\.card) }
    /// Nothing more can be added: a set of four, or a run from Ace to Ace (A 2 … K A, 14 cards).
    /// Table rule: a completed meld goes straight into the discard pile.
    public var isComplete: Bool { kind == .set ? slots.count >= 4 : slots.count >= 14 }
    public var points: Int {
        if kind == .set { return slots.reduce(0) { $0 + $1.face.points } }
        guard let start = MeldValidator.resolvedRunStart(self) else { return 0 }
        return (start..<(start + slots.count)).reduce(0) { sum, value in
            sum + (value == 1 || value == 14 ? 10 : min(value, 10))  // a low or high Ace counts 10
        }
    }
}

public enum MeldValidator {
    public static func validate(_ meld: Meld) throws {
        guard meld.slots.count >= 3, meld.slots.count <= 14 else { throw GameError.invalidMeld("A meld needs at least three cards; a run cannot exceed fourteen.") }
        guard Set(meld.cards.map(\.id)).count == meld.cards.count else { throw GameError.invalidMeld("A physical card cannot appear twice.") }
        for slot in meld.slots {
            if !slot.card.isJoker && slot.card.face != slot.face { throw GameError.invalidMeld("Natural cards cannot change rank or suit.") }
        }
        let faces = meld.slots.map(\.face)
        switch meld.kind {
        case .set:
            guard faces.count <= 4, Set(faces.map(\.rank)).count == 1, Set(faces.map(\.suit)).count == faces.count else {
                throw GameError.invalidMeld("A set needs three or four equal ranks, all in different suits.")
            }
        case .run:
            guard resolvedRunStart(meld) != nil else {
                throw GameError.invalidMeld("A run needs one suit in consecutive order. Aces belong only at the ends; a fourteen-card run is A through K through A.")
            }
        }
    }

    /// Resolves contextual Ace value without trusting an inconsistent runStart field.
    static func resolvedRunStart(_ meld: Meld) -> Int? {
        let faces = meld.slots.map(\.face)
        guard (3...14).contains(faces.count), Set(faces.map(\.suit)).count == 1 else { return nil }
        let ranks = faces.map(\.rank)
        func expected(_ start: Int) -> [Rank]? {
            guard (1...14).contains(start), start + ranks.count - 1 <= 14 else { return nil }
            return (start..<(start + ranks.count)).map { Rank(rawValue: $0 == 14 ? 1 : $0)! }
        }
        if let explicit = meld.runStart {
            guard let sequence = expected(explicit), sequence == ranks else { return nil }
            return explicit
        }
        // Older unordered construction is normalized before reaching the public table.
        // Exact ordered interpretations take priority, including either thirteen-card Ace end.
        let starts = Array(1...(15 - ranks.count))
        if let ordered = starts.first(where: { expected($0) == ranks }) { return ordered }
        let counts = Dictionary(grouping: ranks, by: { $0 }).mapValues(\.count)
        return starts.first { start in
            guard let sequence = expected(start) else { return false }
            return Dictionary(grouping: sequence, by: { $0 }).mapValues(\.count) == counts
        }
    }

    public static func normalized(_ meld: Meld) throws -> Meld {
        try validate(meld)
        guard meld.kind == .run, let start = resolvedRunStart(meld) else { return meld }
        var remaining = meld.slots
        let slots = (start..<(start + meld.slots.count)).map { value in
            let rank = Rank(rawValue: value == 14 ? 1 : value)!
            let index = remaining.firstIndex { $0.face.rank == rank }!
            return remaining.remove(at: index)
        }
        return Meld(id: meld.id, kind: .run, slots: slots, ownerIndex: meld.ownerIndex, runStart: start)
    }

    /// Every legal interpretation, including Joker faces and both orientations of A..K.
    public static func options(for cards: [Card]) -> [Meld] {
        guard cards.count >= 3, cards.count <= 14, Set(cards.map(\.id)).count == cards.count else { return [] }
        let naturals = cards.filter { !$0.isJoker }
        let jokers = cards.filter(\.isJoker).sorted { $0.id < $1.id }
        guard !naturals.isEmpty, jokers.count <= 2 else { return [] }
        var result: [Meld] = []
        if cards.count <= 4, let rank = naturals.first?.rank,
           naturals.allSatisfy({ $0.rank == rank }), Set(naturals.compactMap(\.suit)).count == naturals.count {
            let missing = Suit.allCases.filter { suit in !naturals.contains { $0.suit == suit } }
            for suits in combinations(missing, count: jokers.count) {
                let naturalSlots = naturals.map { MeldSlot(card: $0, face: $0.face!) }
                for orderedJokers in permutations(jokers) {
                    let wildSlots = zip(orderedJokers, suits).map { MeldSlot(card: $0, face: CardFace(rank: rank, suit: $1)) }
                    let slots = (naturalSlots + wildSlots).sorted { Suit.allCases.firstIndex(of: $0.face.suit)! < Suit.allCases.firstIndex(of: $1.face.suit)! }
                    result.append(Meld(kind: .set, slots: slots))
                }
            }
        }
        if let suit = naturals.first?.suit, naturals.allSatisfy({ $0.suit == suit }) {
            let naturalCounts = Dictionary(grouping: naturals, by: { $0.rank! }).mapValues(\.count)
            for start in 1...(15 - cards.count) {
                let ranks = (start..<(start + cards.count)).map { Rank(rawValue: $0 == 14 ? 1 : $0)! }
                let needed = Dictionary(grouping: ranks, by: { $0 }).mapValues(\.count)
                guard naturalCounts.allSatisfy({ rank, count in count <= (needed[rank] ?? 0) }) else { continue }
                // Distinct physical Aces can occupy both endpoints of a fourteen-card run.
                func assign(_ position: Int, remaining: [Card], slots: [MeldSlot]) {
                    guard position < ranks.count else {
                        if remaining.isEmpty { result.append(Meld(kind: .run, slots: slots, runStart: start)) }
                        return
                    }
                    let rank = ranks[position]
                    for index in remaining.indices where remaining[index].isJoker || remaining[index].rank == rank {
                        var rest = remaining
                        let card = rest.remove(at: index)
                        assign(position + 1, remaining: rest, slots: slots + [MeldSlot(card: card, face: CardFace(rank: rank, suit: suit))])
                    }
                }
                assign(0, remaining: cards, slots: [])
            }
        }
        var keys: Set<String> = []
        return result.filter { meld in
            let key = meld.kind.rawValue + ":\(meld.runStart ?? 0):" + meld.slots.map { "\($0.card.id):\($0.face.rank.rawValue):\($0.face.suit.rawValue)" }.joined(separator: ",")
            return keys.insert(key).inserted
        }.sorted { $0.points > $1.points }
    }

    /// Add only at run endpoints; existing Joker faces and low/high Ace positions stay fixed.
    public static func extending(_ meld: Meld, with cards: [Card]) throws -> Meld {
        let base = try normalized(meld)
        guard !cards.isEmpty else { throw GameError.invalidMeld("Choose at least one card to add.") }
        let candidates = options(for: base.cards + cards)
        guard let candidate = candidates.first(where: { option in
            guard option.kind == base.kind else { return false }
            return base.slots.enumerated().allSatisfy { oldOffset, existing in
                guard let newOffset = option.slots.firstIndex(where: { $0.card.id == existing.card.id && $0.face == existing.face }) else { return false }
                if base.kind == .run { return base.runStart! + oldOffset == option.runStart! + newOffset }
                return true
            }
        }) else { throw GameError.invalidMeld("These cards cannot extend this meld without changing its existing card or Joker positions.") }
        return Meld(id: base.id, kind: candidate.kind, slots: candidate.slots, ownerIndex: base.ownerIndex, runStart: candidate.runStart)
    }

    private static func combinations<T>(_ values: [T], count: Int) -> [[T]] {
        if count == 0 { return [[]] }
        guard values.count >= count else { return [] }
        if values.count == count { return [values] }
        return combinations(Array(values.dropFirst()), count: count - 1).map { [values[0]] + $0 }
            + combinations(Array(values.dropFirst()), count: count)
    }

    private static func permutations<T>(_ values: [T]) -> [[T]] {
        if values.isEmpty { return [[]] }
        return values.indices.flatMap { index in
            var rest = values; let first = rest.remove(at: index)
            return permutations(rest).map { [first] + $0 }
        }
    }
}
