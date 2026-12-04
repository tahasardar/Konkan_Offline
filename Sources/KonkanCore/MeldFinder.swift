import Foundation

public struct MeldAnalysis: Sendable {
    public let melds: [Meld]
    public let unmatched: [Card]
    public var points: Int { melds.reduce(0) { $0 + $1.points } }
    public init(melds: [Meld], unmatched: [Card]) { self.melds = melds; self.unmatched = unmatched }
}

/// Reads a private hand without changing its order, playing cards, or advancing a turn.
public enum MeldFinder {
    /// Maximum number of disjoint matched cards, breaking ties by their meld points.
    /// The search is exact for hands of up to sixteen physical cards.
    public static func analyze(_ cards: [Card]) -> MeldAnalysis {
        guard cards.count <= 16, Set(cards.map(\.id)).count == cards.count else {
            return MeldAnalysis(melds: [], unmatched: cards)
        }
        var search = MeldSearch(cards: cards)
        return search.analysis(for: search.fullMask)
    }
    public static func analyze(cards: [Card]) -> MeldAnalysis { analyze(cards) }

    /// Reads a hand the way a player holds it: a meld counts only when all of its cards sit
    /// next to each other in `ordered`, and a run only when it is held in sequence
    /// (A♣ 2♣ 3♣ or 3♣ 2♣ A♣, never 2♣ A♣ 3♣). A set's cards may be in any order.
    /// Each range in `locked` (a player's own group that is already a legal meld) is never cut: a block
    /// either leaves it alone or holds all of it — the next card in sequence may extend the group
    /// (7♠ 8♠ 9♠ 10♠ grouped, then J♠ beside it, is one run) — and a block never joins two groups.
    /// A Joker held between two groups it could complete joins
    /// the group before it (the hand reads left to right): 8♦ 8♠ 🃏 9♣ 9♥ is three 8s.
    /// The best split scores the most opening points, then covers the most cards, then uses the
    /// fewest (longest) groups.
    public static func analyzeAdjacent(_ ordered: [Card], locked: [Range<Int>] = []) -> AdjacentMeldAnalysis {
        guard Set(ordered.map(\.id)).count == ordered.count else { return AdjacentMeldAnalysis(blocks: []) }
        struct Best { var covered = 0; var points = 0; var blocks: [AdjacentMeld] = [] }
        func respectsGroups(_ range: Range<Int>) -> Bool {
            var held = 0
            for group in locked where group.overlaps(range) {
                guard range.lowerBound <= group.lowerBound && group.upperBound <= range.upperBound else { return false }
                held += 1
            }
            return held <= 1
        }
        // Jokers that can close a group to their left: such a Joker never opens a group to its right.
        let closesLeftGroup = Set(ordered.indices.filter { position in
            ordered[position].isJoker && stride(from: position - 2, through: max(0, position - 13), by: -1).contains { start in
                let range = start..<(position + 1)
                guard respectsGroups(range) else { return false }
                let block = Array(ordered[range])
                return couldFormMeld(block) && heldMeld(block) != nil
            }
        })
        var best = [Best()]
        for end in ordered.indices.map({ $0 + 1 }) {
            var choice = best[end - 1]
            for start in stride(from: end - 3, through: max(0, end - 14), by: -1) {
                let range = start..<end
                guard respectsGroups(range) else { continue }
                if closesLeftGroup.contains(start) && !locked.contains(where: { $0.lowerBound == start && $0.upperBound <= end }) { continue }
                let block = Array(ordered[range])
                guard couldFormMeld(block), let meld = heldMeld(block) else { continue }
                let previous = best[start]
                let covered = previous.covered + block.count
                let points = previous.points + meld.points
                let blockCount = previous.blocks.count + 1
                if points > choice.points || (points == choice.points && (covered > choice.covered
                    || (covered == choice.covered && blockCount < choice.blocks.count))) {
                    choice = Best(covered: covered, points: points, blocks: previous.blocks + [AdjacentMeld(meld: meld, range: range)])
                }
            }
            best.append(choice)
        }
        return AdjacentMeldAnalysis(blocks: best[ordered.count].blocks)
    }

    /// The best legal reading of a block as it is held: a set in any order, or a run that runs
    /// low-to-high or high-to-low exactly as laid out. A Joker stands for the card whose place it holds.
    static func heldMeld(_ block: [Card]) -> Meld? {
        var readings = MeldValidator.options(for: block).filter { $0.kind == .set }
        if let run = runInSequence(block) { readings.append(run) }
        if let run = runInSequence(block.reversed()) { readings.append(run) }
        return readings.max { $0.points < $1.points }
    }

    /// A run using `cards` in exactly this left-to-right order, ascending.
    static func runInSequence(_ cards: [Card]) -> Meld? {
        guard (3...14).contains(cards.count), cards.filter(\.isJoker).count <= 2,
              let anchor = cards.indices.first(where: { !cards[$0].isJoker }),
              let suit = cards[anchor].suit, let anchorRank = cards[anchor].rank,
              cards.allSatisfy({ $0.isJoker || $0.suit == suit }) else { return nil }
        // An Ace may be low (value 1, first in the run) or high (value 14, last in the run).
        for anchorValue in anchorRank == .ace ? [1, 14] : [anchorRank.rawValue] {
            let start = anchorValue - anchor
            guard start >= 1, start + cards.count - 1 <= 14 else { continue }
            var slots: [MeldSlot] = []
            for (offset, card) in cards.enumerated() {
                let value = start + offset
                let rank = Rank(rawValue: value == 14 ? 1 : value)!
                guard card.isJoker || card.rank == rank else { slots = []; break }
                slots.append(MeldSlot(card: card, face: CardFace(rank: rank, suit: suit)))
            }
            guard slots.count == cards.count else { continue }
            let run = Meld(kind: .run, slots: slots, runStart: start)
            if (try? MeldValidator.validate(run)) != nil { return run }
        }
        return nil
    }

    /// Cheap rejection before the full Joker resolver: one rank (up to four cards) or one suit.
    private static func couldFormMeld(_ cards: [Card]) -> Bool {
        let naturals = cards.filter { !$0.isJoker }
        guard !naturals.isEmpty, cards.count - naturals.count <= 2 else { return false }
        let sameRank = cards.count <= 4 && Set(naturals.compactMap(\.rank)).count == 1
        return sameRank || Set(naturals.compactMap(\.suit)).count == 1
    }
}

/// One ready meld made of adjacent cards, with its position range in the analyzed order.
public struct AdjacentMeld: Sendable {
    public let meld: Meld
    public let range: Range<Int>
}

public struct AdjacentMeldAnalysis: Sendable {
    /// Ready blocks in hand order; ranges never overlap.
    public let blocks: [AdjacentMeld]
    public var melds: [Meld] { blocks.map(\.meld) }
    public var points: Int { blocks.reduce(0) { $0 + $1.meld.points } }
}

struct MeldCandidate {
    let mask: Int
    let meld: Meld
    let priority: Int
}

struct MeldPacking {
    var candidateIndices: [Int] = []
    var coveredMask: Int = 0
    var points: Int = 0
}

/// Shared physical-card subset enumeration and memoized disjoint packing.
/// A subset needs only its highest-scoring interpretation for opening/finish feasibility.
struct MeldSearch {
    let cards: [Card]
    let candidates: [MeldCandidate]
    let byCardIndex: [[Int]]
    var memo: [Int: MeldPacking] = [:]
    var fullMask: Int { (1 << cards.count) - 1 }

    init(cards: [Card]) {
        self.cards = cards
        candidates = Self.enumerate(cards)
        var byIndex = Array(repeating: [Int](), count: cards.count)
        for (index, candidate) in candidates.enumerated() {
            for cardIndex in cards.indices where candidate.mask & (1 << cardIndex) != 0 {
                byIndex[cardIndex].append(index)
            }
        }
        byCardIndex = byIndex
    }

    mutating func best(for mask: Int) -> MeldPacking {
        if mask == 0 { return MeldPacking() }
        if let known = memo[mask] { return known }
        let first = mask.trailingZeroBitCount
        var result = best(for: mask & ~(1 << first))
        for candidateIndex in byCardIndex[first] {
            let candidate = candidates[candidateIndex]
            guard candidate.mask & mask == candidate.mask else { continue }
            var option = best(for: mask ^ candidate.mask)
            option.candidateIndices.append(candidateIndex)
            option.coveredMask |= candidate.mask
            option.points += candidate.meld.points
            if option.coveredMask.nonzeroBitCount > result.coveredMask.nonzeroBitCount ||
                (option.coveredMask.nonzeroBitCount == result.coveredMask.nonzeroBitCount && option.points > result.points) {
                result = option
            }
        }
        memo[mask] = result
        return result
    }

    mutating func analysis(for mask: Int) -> MeldAnalysis {
        let solution = best(for: mask)
        let melds = solution.candidateIndices.map { candidates[$0].meld }
        let unmatched = cards.indices.compactMap { index in
            mask & (1 << index) != 0 && solution.coveredMask & (1 << index) == 0 ? cards[index] : nil
        }
        return MeldAnalysis(melds: melds, unmatched: unmatched)
    }

    static func enumerate(_ cards: [Card]) -> [MeldCandidate] {
        guard !cards.isEmpty, cards.count <= 16, Set(cards.map(\.id)).count == cards.count else { return [] }
        // Reject impossible subsets using integers before allocating card arrays or invoking
        // the full Joker resolver. Most of the 65,536 possible masks cannot form a meld.
        let rankBits = cards.map { card in card.rank.map { 1 << ($0.rawValue - 1) } ?? 0 }
        let suitBits = cards.map { card in card.suit.map { 1 << Suit.allCases.firstIndex(of: $0)! } ?? 0 }
        let penalties = cards.map(\.penalty)
        var intervalMasks = Array(repeating: [Int](), count: 15)
        for size in 3...14 {
            for start in 1...(15 - size) {
                var pattern = 0
                for position in start..<(start + size) {
                    pattern |= 1 << ((position == 14 ? 1 : position) - 1)
                }
                if !intervalMasks[size].contains(pattern) { intervalMasks[size].append(pattern) }
            }
        }
        var result: [MeldCandidate] = []
        for mask in 1..<(1 << cards.count) {
            let size = mask.nonzeroBitCount
            guard (3...14).contains(size) else { continue }
            var remaining = mask
            var ranks = 0, suits = 0, duplicateRanks = 0, jokerCount = 0, aceCount = 0
            var repeatsSuit = false
            var priority = size * 100
            while remaining != 0 {
                let index = remaining.trailingZeroBitCount
                remaining &= remaining - 1
                priority += penalties[index]
                let rank = rankBits[index], suit = suitBits[index]
                if rank == 0 { jokerCount += 1; continue }
                duplicateRanks |= ranks & rank
                repeatsSuit = repeatsSuit || suits & suit != 0
                ranks |= rank; suits |= suit
                if rank == 1 { aceCount += 1 }
            }
            guard jokerCount <= 2 else { continue }
            let couldBeSet = size <= 4 && ranks != 0 && ranks & (ranks - 1) == 0 && !repeatsSuit
            var couldBeRun = suits != 0 && suits & (suits - 1) == 0 && duplicateRanks & ~1 == 0
                && (aceCount <= 1 || size == 14 && aceCount == 2)
            if couldBeRun {
                // Natural ranks must fit some interval of exactly this subset's length.
                // Remaining positions are filled by its actual Joker count, not by gaps.
                couldBeRun = intervalMasks[size].contains { ranks & ~$0 == 0 }
            }
            guard couldBeSet || couldBeRun else { continue }
            var subset: [Card] = []
            subset.reserveCapacity(size)
            remaining = mask
            while remaining != 0 {
                let index = remaining.trailingZeroBitCount
                remaining &= remaining - 1
                subset.append(cards[index])
            }
            guard let meld = MeldValidator.options(for: subset).first else { continue }
            result.append(MeldCandidate(mask: mask, meld: meld, priority: priority))
        }
        return result.sorted { $0.priority > $1.priority }
    }
}
