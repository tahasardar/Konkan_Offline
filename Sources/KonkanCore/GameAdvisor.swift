import Foundation

/// A bounded local opponent. It sees only the active hand and the public table, and it may take a
/// table Joker with its exact card, keeping it for later or using it in a new meld.
/// Suggestions always pass the same authoritative turn validator as human moves.
///
/// Strength levels, through `plan(for:difficulty:)` and `drawsDiscard(in:difficulty:)`:
/// - Hard is exactly `plan(for:)` and `prefersDiscard(in:)`.
/// - Easy searches less, often skips optional Ta7shi, never takes a table Joker, takes the discard
///   only when it lays it in a new meld or wins with it (and not always), sometimes waits a turn before
///   opening and throws carelessly. Its dice are seeded from the position, so a position always plays
///   the same way.
/// - Very hard does everything Hard does, finishes with a Hand (no Ta7shi) whenever it can, settles
///   close calls toward the more flexible hand, keeps a picked-up card that improves its hand, and
///   throws safely: never a card that extends a table meld or frees a table Joker while another can go,
///   and before opening it keeps the high cards that reach 51.
/// No level looks at another player's hand or at the stock order.
public enum GameAdvisor {
    /// Takes the top discard only when the best plan actually lays it (open players could keep any
    /// card, but a computer that cannot use it draws from the stock instead).
    public static func prefersDiscard(in game: Game) -> Bool {
        if game.state.currentPlayer.contract.requiresKonkan { return KonkanAdvisor.takesDiscard(in: game, difficulty: .hard) }
        guard game.state.phase == .draw, !game.state.discard.isEmpty else { return false }
        var copy = game
        do { try copy.draw(.discard) } catch { return false }
        guard let picked = copy.state.drawnDiscardID, let candidate = plan(for: copy) else { return false }
        return usesCard(picked, plan: candidate, in: copy)
    }
    /// Whether `plan` lays the card (it leaves the hand without being the final discard).
    public static func usesCard(_ id: Int, plan: TurnPlan, in game: Game) -> Bool {
        guard plan.discardCardID != id, let result = try? game.preview(plan) else { return false }
        return !result.players[game.state.currentPlayerIndex].hand.contains { $0.id == id }
    }

    public static func plan(for game: Game) -> TurnPlan? {
        if game.state.currentPlayer.contract.requiresKonkan { return KonkanAdvisor.plan(for: game, difficulty: .hard) }
        guard game.state.phase == .action else { return nil }
        let hand = game.state.currentPlayer.hand
        guard !hand.isEmpty, hand.count <= 16 else { return nil }
        if game.state.mustDiscardToStart {
            guard let discard = hand.max(by: { discardPriority($0, in: hand) < discardPriority($1, in: hand) }) else { return nil }
            return TurnPlan(discardCardID: discard.id)
        }
        var best = searchPlan(for: game, prefix: [])
        // An open computer may take a table Joker with its exact card, keeping it or playing it
        // when that gives a stronger legal turn (the same rule every player follows).
        if game.state.currentPlayer.isOpen {
            for swap in jokerSwaps(in: game) {
                guard let candidate = searchPlan(for: game, prefix: [swap]) else { continue }
                if candidate.value > (best?.value ?? Int.min) { best = candidate }
            }
        }
        return best?.plan
    }

    /// Every Joker on the table whose exact card is in the current player's hand.
    static func jokerSwaps(in game: Game) -> [TurnAction] {
        let hand = game.state.currentPlayer.hand
        return game.state.table.flatMap { meld in
            meld.slots.compactMap { slot -> TurnAction? in
                guard slot.card.isJoker, let card = hand.first(where: { $0.face == slot.face }) else { return nil }
                return .swap(cardID: card.id, meldID: meld.id, jokerID: slot.card.id)
            }
        }
    }

    /// The best turn that starts with `prefix` (e.g. a Joker swap), scored against the hand the
    /// turn began with: cards laid first, then penalty removed; a finish beats everything.
    /// The default style is the Hard search; the other levels change only its knobs. `known` may pass
    /// in `MeldSearch.enumerate` of the hand when the caller already has it (empty prefix only).
    private static func searchPlan(for game: Game, prefix: [TurnAction], style: SearchStyle = SearchStyle(),
                                   known: [MeldCandidate]? = nil) -> Found? {
        let hand = game.state.currentPlayer.hand
        let handPenalty = hand.reduce(0) { $0 + $1.penalty }
        guard let start = try? game.preview(actions: prefix) else { return nil }
        let working = start.currentPlayer.hand
        guard !working.isEmpty, working.count <= 16 else { return nil }
        let enumerated = prefix.isEmpty ? known ?? MeldSearch.enumerate(working) : MeldSearch.enumerate(working)
        let candidates = enumerated.filter { $0.mask.nonzeroBitCount < working.count }
        let shape = style.structure.map { HandShape(cards: working, read: $0) }
        var best: Found?
        var visited: [Int: Int] = [:]
        var visits = 0
        // The same table meld meets the same card at many search nodes: validate each pairing once.
        var extensions: [Extension: Meld?] = [:]
        func extended(_ meld: Meld, with card: Card) -> Meld? {
            let key = Extension(meld: meld, cardID: card.id)
            if let known = extensions[key] { return known }
            let extended = try? MeldValidator.extending(meld, with: [card])
            extensions[key] = extended
            return extended
        }

        func consider(_ melds: [TurnAction]) {
            let actions = prefix + melds
            guard var draft = try? game.preview(actions: actions) else { return }
            var augmented = actions
            if draft.currentPlayer.isOpen {
                let withoutTa7shi = (draft, augmented)
                var progressed = true
                while progressed && draft.currentPlayer.hand.count > 1 {
                    progressed = false
                    let sorted = draft.currentPlayer.hand.sorted {
                        if $0.id == draft.drawnDiscardID { return true }
                        if $1.id == draft.drawnDiscardID { return false }
                        return $0.penalty > $1.penalty
                    }
                    // A Joker is never spent as a table addition: it stays for new melds.
                    outer: for card in sorted where !card.isJoker {
                        for (index, meld) in draft.table.enumerated() {
                            guard mayExtend(meld, with: card), let extended = extended(meld, with: card) else { continue }
                            // The bookkeeping Game.apply does for this addition, without replaying the whole
                            // turn each time; the proposal below still goes through game.preview.
                            if extended.kind == .set && extended.cards.count == 4 {
                                draft.table.remove(at: index)
                                draft.discard.append(contentsOf: extended.cards)
                            } else {
                                draft.table[index] = extended
                            }
                            draft.players[draft.currentPlayerIndex].hand.removeAll { $0.id == card.id }
                            draft.players[draft.currentPlayerIndex].hasLaidCards = true
                            augmented.append(.add(cardIDs: [card.id], to: meld.id)); progressed = true
                            break outer
                        }
                    }
                }
                // Ta7shi skipped this turn: additions stay only when they finish the round.
                if !style.optionalTa7shi && draft.currentPlayer.hand.count > 1 { (draft, augmented) = withoutTa7shi }
            }
            let remaining = draft.currentPlayer.hand
            let throwable = style.throwsAroundPickup ? remaining.filter { $0.id != draft.drawnDiscardID } : remaining
            guard let discard = throwable.max(by: { discardPriority($0, in: remaining) < discardPriority($1, in: remaining) }) else { return }
            // Throwing the picked-up card straight back is never legal: no need to ask game.preview.
            guard discard.id != draft.drawnDiscardID else { return }
            // The turn is scored from the draft; only one that beats the best so far goes through
            // game.preview, which has the final word, so an illegal turn is never kept.
            let left = remaining.filter { $0.id != discard.id }
            let removed = hand.count - left.count
            let finishes = left.isEmpty
            var value = (finishes ? 1_000_000 : 0) + removed * 1_000 + handPenalty - left.reduce(0, { $0 + $1.penalty })
            // Close turns (a few points apart) go to the one whose kept cards hang together best.
            if let shape { value = value * 8 + shape.score(left) }
            guard value > (best?.value ?? Int.min) else { return }
            let proposal = TurnPlan(actions: augmented, discardCardID: discard.id)
            guard (try? game.preview(proposal)) != nil else { return }
            best = Found(plan: proposal, value: value, finishes: finishes)
        }

        // Discard-only is always considered before the search. It is rejected automatically when
        // an unopened player took the public discard (they must open). A taken Joker may stay in hand.
        consider([])
        func search(start: Int, used: Int, points: Int, actions: [TurnAction]) {
            guard visits < style.budget else { return }
            visits += 1
            if game.state.currentPlayer.isOpen || points >= 51 { consider(actions) }
            for i in start..<candidates.count {
                let c = candidates[i]
                guard used & c.mask == 0 else { continue }
                let nextMask = used | c.mask
                guard nextMask.nonzeroBitCount < working.count else { continue }
                let nextPoints = points + c.meld.points
                if let previous = visited[nextMask], previous >= nextPoints { continue }
                visited[nextMask] = nextPoints
                search(start: i + 1, used: nextMask, points: nextPoints, actions: actions + [.meld(c.meld)])
                if best?.finishes == true { return }
            }
        }
        search(start: 0, used: 0, points: 0, actions: [])
        return best
    }

    /// Exact finish search: keep one discard and cover every other unplayed card with new
    /// melds. Existing staged new melds are preserved; declarations never bypass Game.preview.
    public static func handPlan(for game: Game, actions: [TurnAction] = []) -> TurnPlan? {
        if game.state.currentPlayer.contract.requiresKonkan { return KonkanAdvisor.handPlan(for: game, actions: actions) }
        guard game.state.phase == .action, !game.state.mustDiscardToStart,
              let draft = try? game.preview(actions: actions) else { return nil }
        let cards = draft.currentPlayer.hand
        guard !cards.isEmpty, cards.count <= 16, Set(cards.map(\.id)).count == cards.count else { return nil }
        var search = MeldSearch(cards: cards)
        return exactFinish(for: game, after: actions, cards: cards, search: &search)
    }

    /// The finish `handPlan` searches for: after `actions`, every card of `cards` (the hand they leave,
    /// which `search` was built from) but one goes down as new melds and that one is thrown.
    private static func exactFinish(for game: Game, after actions: [TurnAction], cards: [Card], search: inout MeldSearch) -> TurnPlan? {
        for discardIndex in cards.indices {
            let rest = search.fullMask ^ (1 << discardIndex)
            let packing = search.best(for: rest)
            guard packing.coveredMask == rest else { continue }
            let newActions = packing.candidateIndices.map { TurnAction.meld(search.candidates[$0].meld) }
            let proposal = TurnPlan(actions: actions + newActions, discardCardID: cards[discardIndex].id, declaresHand: true)
            if (try? game.preview(proposal)) != nil { return proposal }
        }
        return nil
    }

    /// A cheap necessary condition for `MeldValidator.extending(meld, with: [card])` with one natural
    /// card: a set's rank in a suit it lacks, or a run's suit at the position just before or after it
    /// (existing positions never move). The validator still decides; this only skips hopeless calls.
    private static func mayExtend(_ meld: Meld, with card: Card) -> Bool {
        guard let rank = card.rank, let suit = card.suit else { return true }
        switch meld.kind {
        case .set:
            return meld.slots.count < 4 && meld.slots.allSatisfy { $0.face.rank == rank && $0.face.suit != suit }
        case .run:
            // A table run carries its validated start; a wrong one makes the validator refuse anyway.
            guard meld.slots.first?.face.suit == suit, let start = meld.runStart ?? MeldValidator.resolvedRunStart(meld) else { return false }
            let ends = [start - 1, start + meld.slots.count]
            return rank == .ace ? ends.contains(1) || ends.contains(14) : ends.contains(rank.rawValue)
        }
    }

    private static func discardPriority(_ card: Card, in hand: [Card]) -> Int {
        if card.isJoker { return -100 }
        return card.penalty * 3 - connections(of: card, in: hand)
    }

    /// How a natural card hangs together with the other natural cards held: 14 for each card of its
    /// rank in another suit, 12 for each suit neighbour and 5 for each card two steps away in its suit.
    private static func connections(of card: Card, in hand: [Card]) -> Int {
        guard let rank = card.rank else { return 0 }
        var total = 0
        for other in hand where other.id != card.id && !other.isJoker {
            if card.rank == other.rank && card.suit != other.suit { total += 14 }
            if card.suit == other.suit {
                let a = rank.rawValue, b = other.rank!.rawValue
                let distance = min(abs(a - b), abs((a == 1 ? 14 : a) - (b == 1 ? 14 : b)))
                if distance == 1 { total += 12 }
                else if distance == 2 { total += 5 }
            }
        }
        return total
    }
}

// MARK: - Strength levels

extension GameAdvisor {
    /// The computer's whole turn at `difficulty`, for a game in its action phase. Every plan returned
    /// passes `game.preview(_:)`. `.hard` is exactly `plan(for:)`.
    public static func plan(for game: Game, difficulty: Difficulty) -> TurnPlan? {
        if game.state.currentPlayer.contract.requiresKonkan { return KonkanAdvisor.plan(for: game, difficulty: difficulty) }
        switch difficulty {
        case .easy: return easyPlan(for: game)
        case .hard: return plan(for: game)
        case .veryHard: return veryHardPlan(for: game)
        }
    }

    /// In the draw phase: take the top discard instead of drawing from the stock? `.hard` is exactly
    /// `prefersDiscard(in:)`. Whenever this is true, `plan(for:difficulty:)` after taking the card
    /// returns a legal turn (an unopened player opens with it, as the table rule demands).
    public static func drawsDiscard(in game: Game, difficulty: Difficulty) -> Bool {
        if game.state.currentPlayer.contract.requiresKonkan { return KonkanAdvisor.takesDiscard(in: game, difficulty: difficulty) }
        switch difficulty {
        case .easy: return easyTakesDiscard(in: game)
        case .hard: return prefersDiscard(in: game)
        case .veryHard: return veryHardTakesDiscard(in: game)
        }
    }

    /// The knobs of the shared turn search. The defaults are the Hard search, unchanged.
    private struct SearchStyle {
        /// Search nodes visited before the best turn found so far is taken.
        var budget = 4_000
        /// Rate throws without the picked-up discard. Hard rates every card and then drops a turn
        /// whose worst card is the pickup, since that card cannot go straight back.
        var throwsAroundPickup = false
        /// When false, table additions are made only when they finish the round.
        var optionalTa7shi = true
        /// When set, close turns go to the one whose kept cards hang together best.
        var structure: PublicRead?
    }

    /// A table meld (exactly as it lies) and one card offered to it.
    private struct Extension: Hashable {
        let meld: Meld
        let cardID: Int
    }

    private struct Found {
        let plan: TurnPlan
        let value: Int
        let finishes: Bool
    }

    // MARK: Easy

    private static let easyBudget = 300

    private static func easyPlan(for game: Game) -> TurnPlan? {
        let state = game.state
        guard state.phase == .action else { return nil }
        let hand = state.currentPlayer.hand
        guard !hand.isEmpty, hand.count <= 16 else { return nil }
        var dice = Dice(state)
        if state.mustDiscardToStart {
            return carelessThrow(from: hand, pickup: nil, dice: &dice).map { TurnPlan(discardCardID: $0.id) }
        }
        // A short look that often overlooks optional Ta7shi and never reaches for a table Joker.
        let relaxed = SearchStyle(budget: easyBudget, throwsAroundPickup: true, optionalTa7shi: dice.chance(0.45))
        let melds = MeldSearch.enumerate(hand)
        // Should the short look miss every legal turn after a pickup, the full search keeps it legal.
        guard let found = searchPlan(for: game, prefix: [], style: relaxed, known: melds)
                ?? searchPlan(for: game, prefix: [], style: SearchStyle(throwsAroundPickup: true), known: melds) else { return nil }
        if found.finishes { return found.plan }
        // Not open yet: it sometimes waits a turn although it could open. A picked-up discard forces
        // the opening this turn, so it never waits then.
        if !state.currentPlayer.isOpen, state.drawnDiscardID == nil, !found.plan.actions.isEmpty, dice.chance(0.35),
           let card = carelessThrow(from: hand, pickup: nil, dice: &dice) {
            let wait = TurnPlan(discardCardID: card.id)
            if (try? game.preview(wait)) != nil { return wait }
        }
        guard let draft = try? game.preview(actions: found.plan.actions),
              let card = carelessThrow(from: draft.currentPlayer.hand, pickup: draft.drawnDiscardID, dice: &dice) else { return found.plan }
        let careless = TurnPlan(actions: found.plan.actions, discardCardID: card.id)
        return (try? game.preview(careless)) != nil ? careless : found.plan
    }

    /// Easy takes the discard only when it clearly helps — it completes a new meld or wins the
    /// round — and even then not every time.
    private static func easyTakesDiscard(in game: Game) -> Bool {
        guard game.state.phase == .draw, !game.state.discard.isEmpty else { return false }
        var copy = game
        do { try copy.draw(.discard) } catch { return false }
        guard let picked = copy.state.drawnDiscardID, let candidate = easyPlan(for: copy),
              let result = try? copy.preview(candidate) else { return false }
        if result.phase == .finished { return true }
        guard laysInNewMeld(picked, candidate) else { return false }
        var dice = Dice(copy.state, salt: 0xD15C_A4D5)
        return dice.chance(0.6)
    }

    /// The Easy throw: one of the three worst-connected cards, now and then a middling one. Never the
    /// picked-up card, and a Joker only when nothing else is left.
    private static func carelessThrow(from cards: [Card], pickup: Int?, dice: inout Dice) -> Card? {
        let throwable = cards.filter { $0.id != pickup }
        let naturals = throwable.filter { !$0.isJoker }
        let ranked = (naturals.isEmpty ? throwable : naturals).sorted {
            let a = discardPriority($0, in: cards), b = discardPriority($1, in: cards)
            return a != b ? a > b : $0.id < $1.id
        }
        guard !ranked.isEmpty else { return nil }
        if ranked.count > 3, dice.chance(0.25) {
            let middling = 3..<max(4, ranked.count * 2 / 3)
            return ranked[middling.lowerBound + dice.index(below: middling.count)]
        }
        return ranked[dice.index(below: min(3, ranked.count))]
    }

    /// Whether `plan` puts the card into a meld laid this turn (not only onto one already on the table).
    private static func laysInNewMeld(_ id: Int, _ plan: TurnPlan) -> Bool {
        var laid: Set<UUID> = []
        for action in plan.actions {
            switch action {
            case .meld(let meld):
                laid.insert(meld.id)
                if meld.cards.contains(where: { $0.id == id }) { return true }
            case .add(let ids, let meldID):
                if ids.contains(id) && laid.contains(meldID) { return true }
            case .swap:
                continue
            }
        }
        return false
    }

    /// Easy's dice, seeded from the position (turn, seat, the cards in hand, the pickup): the same
    /// position always plays the same way, and no system randomness is involved.
    private struct Dice {
        private var generator: SeededGenerator
        init(_ state: GameState, salt: UInt64 = 0) {
            var hash: UInt64 = 0xCBF2_9CE4_8422_2325
            func mix(_ value: Int) { hash = (hash ^ UInt64(bitPattern: Int64(value))) &* 0x0000_0100_0000_01B3 }
            mix(state.turnNumber)
            mix(state.currentPlayerIndex)
            for id in state.currentPlayer.hand.map(\.id).sorted() { mix(id) }
            mix(state.drawnDiscardID ?? -1)
            generator = SeededGenerator(seed: hash ^ salt)
        }
        mutating func chance(_ probability: Double) -> Bool { Double(generator.next() >> 11) * 0x1p-53 < probability }
        mutating func index(below count: Int) -> Int { Int(generator.next() % UInt64(max(1, count))) }
    }

    // MARK: Very hard

    private static func veryHardPlan(for game: Game) -> TurnPlan? {
        let state = game.state
        guard state.phase == .action else { return nil }
        let hand = state.currentPlayer.hand
        guard !hand.isEmpty, hand.count <= 16 else { return nil }
        let read = PublicRead(state)
        if state.mustDiscardToStart {
            return safestThrow(from: hand, table: state.table, pickup: nil, isOpen: state.currentPlayer.isOpen, read: read)
                .map { TurnPlan(discardCardID: $0.id) }
        }
        // One reading of the hand's melds serves the turn search and the exact finish below.
        var cover = MeldSearch(cards: hand)
        let sharp = SearchStyle(throwsAroundPickup: true, structure: read)
        var best = searchPlan(for: game, prefix: [], style: sharp, known: cover.candidates)
        if state.currentPlayer.isOpen {
            for swap in jokerSwaps(in: game) {
                guard let candidate = searchPlan(for: game, prefix: [swap], style: sharp) else { continue }
                if candidate.value > (best?.value ?? Int.min) { best = candidate }
            }
        }
        // A Hand (Konkan) is laid without any Ta7shi: never laid before, fifteen cards, every card but
        // the throw goes down as new melds. Hard's search may settle for a Win by adding to the table.
        let handIsPossible = !state.currentPlayer.hasLaidCards && hand.count == 15
        if let found = best, found.finishes {
            guard handIsPossible else { return found.plan }
            if found.plan.actions.allSatisfy({ if case .meld = $0 { return true }; return false }) {
                let declared = TurnPlan(actions: found.plan.actions, discardCardID: found.plan.discardCardID, declaresHand: true)
                return (try? game.preview(declared)) != nil ? declared : found.plan
            }
        }
        // The search did not finish, or only with Ta7shi where a Hand may exist: the exact cover decides.
        // It needs every card but one to sit in some meld, a cheap test before the exact search.
        if cover.candidates.reduce(0, { $0 | $1.mask }).nonzeroBitCount >= hand.count - 1,
           let finish = coveringFinish(for: game, cards: hand, search: &cover) { return finish }
        guard let found = best else { return nil }
        if found.finishes { return found.plan }
        guard let draft = try? game.preview(actions: found.plan.actions),
              let card = safestThrow(from: draft.currentPlayer.hand, table: draft.table, pickup: draft.drawnDiscardID,
                                     isOpen: draft.currentPlayer.isOpen, read: read),
              card.id != found.plan.discardCardID else { return found.plan }
        let safe = TurnPlan(actions: found.plan.actions, discardCardID: card.id)
        return (try? game.preview(safe)) != nil ? safe : found.plan
    }

    /// The exact finish without Ta7shi: every card but the throw goes down as new melds. The best cover
    /// of the whole hand shows at once whether one exists (it reaches all cards but one whenever a
    /// finish does) and, when it leaves exactly one card out, which card to throw. Otherwise every throw
    /// is tried, as `handPlan` does.
    private static func coveringFinish(for game: Game, cards: [Card], search: inout MeldSearch) -> TurnPlan? {
        let whole = search.best(for: search.fullMask)
        let covered = whole.coveredMask.nonzeroBitCount
        guard covered >= cards.count - 1 else { return nil }
        if covered == cards.count - 1 {
            let left = (search.fullMask ^ whole.coveredMask).trailingZeroBitCount
            let melds = whole.candidateIndices.map { TurnAction.meld(search.candidates[$0].meld) }
            let finish = TurnPlan(actions: melds, discardCardID: cards[left].id, declaresHand: true)
            if (try? game.preview(finish)) != nil { return finish }
        }
        return exactFinish(for: game, after: [], cards: cards, search: &search)
    }

    /// Very hard takes the card when its own best turn lays it (as Hard does with its turn, so it takes
    /// almost every card Hard takes), and also a card it keeps for later when that card is worth clearly
    /// more to its hand than a blind stock draw. An unopened player only takes it when its turn opens (51)
    /// the same turn.
    private static func veryHardTakesDiscard(in game: Game) -> Bool {
        guard game.state.phase == .draw, !game.state.discard.isEmpty else { return false }
        var copy = game
        do { try copy.draw(.discard) } catch { return false }
        guard let picked = copy.state.drawnDiscardID, let candidate = veryHardPlan(for: copy),
              let after = try? copy.preview(candidate) else { return false }
        if usesCard(picked, plan: candidate, in: copy) { return true }
        let kept = after.players[copy.state.currentPlayerIndex].hand
        guard let card = kept.first(where: { $0.id == picked }) else { return false }
        let others = kept.filter { $0.id != picked }
        let read = PublicRead(copy.state)
        return read.keepValue(of: card, among: others) >= read.expectedKeepValue(among: others) + 4
    }

    /// The Very hard throw. Never a card that extends a table meld (a set's fourth card included) or
    /// frees a table Joker while another card can go, and a Joker only as the very last resort.
    /// Among the rest: once open, the highest and least connected card, as Hard throws. Before
    /// opening, the card that adds least toward the 51 (an unopened loser pays 100 whatever the hand
    /// holds, so high cards are kept for the opening). A link that nothing out of sight can complete
    /// any more counts for little, and cards near the next player's own melds are held back.
    private static func safestThrow(from cards: [Card], table: [Meld], pickup: Int?, isOpen: Bool, read: PublicRead) -> Card? {
        func feeds(_ card: Card) -> Bool {
            guard let face = card.face else { return false }
            return table.contains { meld in
                meld.slots.contains { $0.card.isJoker && $0.face == face }
                    || (mayExtend(meld, with: card) && (try? MeldValidator.extending(meld, with: [card])) != nil)
            }
        }
        func priority(_ card: Card) -> Int {
            let hold = connections(of: card, in: cards) - read.deadConnections(of: card, among: cards)
            return (isOpen ? 3 * card.penalty : -card.penalty) - hold - 2 * read.interest(of: card, table: table)
        }
        let rated = cards.filter { $0.id != pickup }.map { card in
            (card: card, risk: card.isJoker ? 2 : feeds(card) ? 1 : 0, priority: card.isJoker ? 0 : priority(card))
        }
        return rated.min { ($0.risk, -$0.priority, $0.card.id) < ($1.risk, -$1.priority, $1.card.id) }?.card
    }

    /// What the player to move may know: their own hand and every face-up card (the discard pile and
    /// the table). Other hands and the stock order stay unseen; only how many copies of each face are
    /// still out of sight is counted, the way a player counts cards.
    private struct PublicRead {
        /// The player who can pick up this turn's throw.
        let nextPlayer: Int
        private var outOfSight = [Int](repeating: 2, count: 52)
        private var jokersOutOfSight = 2
        static let jokerWorth = 24

        init(_ state: GameState) {
            nextPlayer = (state.currentPlayerIndex + 1) % state.players.count
            let visible = state.currentPlayer.hand + state.discard + (state.table + state.finishedMelds).flatMap(\.cards)
            for card in visible {
                if let face = card.face { outOfSight[Self.slot(face)] = max(0, outOfSight[Self.slot(face)] - 1) }
                else { jokersOutOfSight = max(0, jokersOutOfSight - 1) }
            }
        }

        /// How much two natural cards help each other toward a meld, by how many cards that could
        /// complete it are still out of sight.
        func link(_ a: CardFace, _ b: CardFace) -> Int {
            if a.rank == b.rank {
                guard a.suit != b.suit else { return 0 }
                return 2 + 2 * Suit.allCases.reduce(0) { $1 == a.suit || $1 == b.suit ? $0 : $0 + live(a.rank, $1) }
            }
            guard a.suit == b.suit, let span = Self.span(a.rank, b.rank) else { return 0 }
            if span.gap == 1 { return 2 + 2 * (live(at: span.low - 1, a.suit) + live(at: span.low + 2, a.suit)) }
            return 1 + 2 * live(at: span.low + 1, a.suit)
        }

        /// What a card is worth to its holder: its links with the other natural cards held. A Joker fits anywhere.
        func keepValue(of card: Card, among cards: [Card]) -> Int {
            guard let face = card.face else { return Self.jokerWorth }
            return cards.reduce(0) { sum, other in
                guard other.id != card.id, let otherFace = other.face else { return sum }
                return sum + link(face, otherFace)
            }
        }

        /// The average worth of a blind stock draw to these cards, every card out of sight being equally likely.
        func expectedKeepValue(among cards: [Card]) -> Int {
            var total = jokersOutOfSight * Self.jokerWorth, count = jokersOutOfSight
            for suit in Suit.allCases {
                for rank in Rank.allCases {
                    let copies = live(rank, suit)
                    guard copies > 0 else { continue }
                    let face = CardFace(rank: rank, suit: suit)
                    total += copies * cards.reduce(0) { sum, other in other.face.map { sum + link(face, $0) } ?? sum }
                    count += copies
                }
            }
            return count == 0 ? 0 : total / count
        }

        /// The part of a card's connections (`GameAdvisor.connections`) that no card out of sight can
        /// complete any more: such a pair is worth 4 instead of 14 or 12, a gap 1 instead of 5.
        func deadConnections(of card: Card, among cards: [Card]) -> Int {
            guard let face = card.face else { return 0 }
            var dead = 0
            for other in cards where other.id != card.id {
                guard let otherFace = other.face else { continue }
                if face.rank == otherFace.rank {
                    let completers = Suit.allCases.reduce(0) { $1 == face.suit || $1 == otherFace.suit ? $0 : $0 + live(face.rank, $1) }
                    if face.suit != otherFace.suit && completers == 0 { dead += 10 }
                } else if face.suit == otherFace.suit, let span = Self.span(face.rank, otherFace.rank) {
                    if span.gap == 1 && live(at: span.low - 1, face.suit) + live(at: span.low + 2, face.suit) == 0 { dead += 8 }
                    if span.gap == 2 && live(at: span.low + 1, face.suit) == 0 { dead += 4 }
                }
            }
            return dead
        }

        /// What the next player shows they collect (0...2). The game keeps no record of who took which
        /// discard, so the melds they laid stand in for it: equal ranks and suit neighbours.
        func interest(of card: Card, table: [Meld]) -> Int {
            guard let face = card.face else { return 0 }
            let shown = table.filter { $0.ownerIndex == nextPlayer }.flatMap { $0.slots.map(\.face) }
            return min(2, shown.filter { $0.rank == face.rank || ($0.suit == face.suit && Self.span($0.rank, face.rank)?.gap == 1) }.count)
        }

        private func live(_ rank: Rank, _ suit: Suit) -> Int { outOfSight[Self.slot(CardFace(rank: rank, suit: suit))] }
        /// Copies out of sight of the card at a run position (low Ace 1 ... high Ace 14) of `suit`.
        private func live(at position: Int, _ suit: Suit) -> Int {
            (1...14).contains(position) ? live(Rank(rawValue: position == 14 ? 1 : position)!, suit) : 0
        }
        private static func slot(_ face: CardFace) -> Int { Suit.allCases.firstIndex(of: face.suit)! * 13 + face.rank.rawValue - 1 }
        private static func positions(of rank: Rank) -> [Int] { rank == .ace ? [1, 14] : [rank.rawValue] }
        /// The closest run reading of two ranks of one suit (an Ace is low or high): the lower position and the gap (1 or 2).
        private static func span(_ a: Rank, _ b: Rank) -> (low: Int, gap: Int)? {
            var best: (low: Int, gap: Int)?
            for x in positions(of: a) {
                for y in positions(of: b) {
                    let gap = abs(x - y)
                    if (1...2).contains(gap), gap < (best?.gap ?? 3) { best = (min(x, y), gap) }
                }
            }
            return best
        }
    }

    /// The pairwise links among the cards one search works with, so each kept hand scores cheaply.
    private struct HandShape {
        private let spot: [Int: Int]
        private let links: [[Int]]

        init(cards: [Card], read: PublicRead) {
            spot = Dictionary(cards.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
            links = cards.map { a in
                cards.map { b -> Int in
                    guard a.id != b.id, let x = a.face, let y = b.face else { return 0 }
                    return read.link(x, y)
                }
            }
        }

        /// Links among the kept cards; a kept Joker fits anywhere.
        func score(_ kept: [Card]) -> Int {
            let spots = kept.compactMap { spot[$0.id] }
            var total = kept.filter(\.isJoker).count * 8
            for i in spots.indices {
                for j in spots.indices where j > i { total += links[spots[i]][spots[j]] }
            }
            return total
        }
    }
}
