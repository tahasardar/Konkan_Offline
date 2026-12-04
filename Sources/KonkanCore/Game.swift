import Foundation

public enum GameError: Error, LocalizedError, Equatable, Sendable {
    case invalidSetup(String), wrongPhase, emptyPile, cardNotInHand, invalidMeld(String)
    case openingRequired, discardMustOpen, discardPickupThrownBack, leaveOneToDiscard, noDrawToUndo, initialDiscardRequired, invalidHandDeclaration
    case invalidRoundContract(String), discardPickupLimit, konkanRequiresFinish, invalidKonkanLayout, konkanTa7shiUnavailable, invalidKonkanDeclaration
    public var errorDescription: String? {
        switch self {
        case .invalidSetup(let message), .invalidMeld(let message), .invalidRoundContract(let message): message
        case .wrongPhase: "This action is not available in the current turn phase."
        case .emptyPile: "No card is available. An empty stock can recycle discards only when cards remain beneath the top discard."
        case .cardNotInHand: "That card is not in the current player's hand."
        case .openingRequired: "Your first drop must contain new melds worth at least 51 points in this turn. Open before adding or swapping."
        case .discardMustOpen: "Before you have opened, taking the discard means you must open this turn with 51 points of new melds. The picked-up card may stay in your hand."
        case .discardPickupThrownBack: "You cannot throw back the card you just took. Tap Put back to return it and draw from the stock instead."
        case .leaveOneToDiscard: "Keep one final card to discard."
        case .noDrawToUndo: "There is no uncommitted draw to undo."
        case .initialDiscardRequired: "The starting player must discard one card immediately, before any draw or meld."
        case .invalidHandDeclaration: "Hand requires a complete legal finish and one final discard."
        case .discardPickupLimit: "You have used every discard pickup allowed by your Konkan contract."
        case .konkanRequiresFinish: "A Konkan player can lay new melds only as a complete Konkan finish."
        case .invalidKonkanLayout: "Konkan requires ten cards in valid new melds and a separate four-card meld, or a three-card meld after one pre-opening Ta7shi."
        case .konkanTa7shiUnavailable: "Konkan permits only its unused one-card Ta7shi into an existing table meld; a Joker swap does not count."
        case .invalidKonkanDeclaration: "Declare Konkan once, at the beginning of your own turn before drawing or placing cards."
        }
    }
}

public struct Player: Identifiable, Hashable, Codable, Sendable {
    public let id: Int
    public var name: String
    public var hand: [Card]
    public var isOpen: Bool
    public var hasLaidCards: Bool
    public var contract: RoundContract
    public var roundProgress: RoundProgress
    public init(id: Int, name: String, hand: [Card], isOpen: Bool = false, hasLaidCards: Bool = false, contract: RoundContract = .standard, roundProgress: RoundProgress = RoundProgress()) {
        self.id = id; self.name = name; self.hand = hand; self.isOpen = isOpen; self.hasLaidCards = hasLaidCards
        self.contract = contract; self.roundProgress = roundProgress
    }
    public var penalty: Int { hand.reduce(0) { $0 + $1.penalty } }

    private enum CodingKeys: String, CodingKey { case id, name, hand, isOpen, hasLaidCards, contract, roundProgress }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(Int.self, forKey: .id), name: try c.decode(String.self, forKey: .name),
                  hand: try c.decode([Card].self, forKey: .hand), isOpen: try c.decode(Bool.self, forKey: .isOpen),
                  hasLaidCards: try c.decode(Bool.self, forKey: .hasLaidCards),
                  contract: try c.decodeIfPresent(RoundContract.self, forKey: .contract) ?? .standard,
                  roundProgress: try c.decodeIfPresent(RoundProgress.self, forKey: .roundProgress) ?? RoundProgress())
        try roundProgress.validate(for: contract)
    }
}

public enum TurnPhase: String, Codable, Sendable { case draw, action, finished }
public enum DrawSource: String, Codable, Sendable { case stock, discard }

public struct RoundResult: Hashable, Codable, Sendable {
    public let winnerIndex: Int
    public let isPerfect: Bool
    /// A finish satisfying an injected Konkan contract; independent of the legacy perfect-win bonus.
    public let isKonkan: Bool
    /// Penalties accumulate positively; lower totals are better.
    public let penalties: [Int]
    public var scoreChanges: [Int] { penalties }
    public init(winnerIndex: Int, isPerfect: Bool, penalties: [Int], isKonkan: Bool = false) {
        self.winnerIndex = winnerIndex; self.isPerfect = isPerfect; self.penalties = penalties; self.isKonkan = isKonkan
    }
    private enum CodingKeys: String, CodingKey { case winnerIndex, isPerfect, penalties, isKonkan }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(winnerIndex: try c.decode(Int.self, forKey: .winnerIndex), isPerfect: try c.decode(Bool.self, forKey: .isPerfect),
                  penalties: try c.decode([Int].self, forKey: .penalties), isKonkan: try c.decodeIfPresent(Bool.self, forKey: .isKonkan) ?? false)
    }
}

public struct GameState: Codable, Sendable {
    public var players: [Player]
    public var currentPlayerIndex: Int
    /// The top of either pile is its last element.
    public var stock: [Card]
    public var discard: [Card]
    public var table: [Meld]
    /// Four-card sets are complete and stay face-up here. Runs remain on the active table.
    public var finishedMelds: [Meld]
    public var phase: TurnPhase
    public var drawnDiscardID: Int?
    public var result: RoundResult?
    public var turnNumber: Int
    public var mustDiscardToStart: Bool
    public init(players: [Player], currentPlayerIndex: Int = 0, stock: [Card] = [], discard: [Card] = [], table: [Meld] = [], phase: TurnPhase = .action, drawnDiscardID: Int? = nil, result: RoundResult? = nil, turnNumber: Int = 1, mustDiscardToStart: Bool = false, finishedMelds: [Meld] = []) {
        self.players = players; self.currentPlayerIndex = currentPlayerIndex; self.stock = stock
        self.discard = discard; self.table = table; self.finishedMelds = finishedMelds; self.phase = phase; self.drawnDiscardID = drawnDiscardID
        self.result = result; self.turnNumber = turnNumber; self.mustDiscardToStart = mustDiscardToStart
    }
    public var currentPlayer: Player { players[currentPlayerIndex] }
}

public enum TurnAction: Hashable, Codable, Sendable {
    case meld(Meld)
    case add(cardIDs: [Int], to: UUID)
    case swap(cardID: Int, meldID: UUID, jokerID: Int)
}

public struct TurnPlan: Hashable, Codable, Sendable {
    public var actions: [TurnAction]
    public var discardCardID: Int
    /// The finish is played as one move straight from the hand (the Hand button, or a computer's whole turn).
    /// Only such a finish can be a Hand (Konkan); the hand must end empty.
    public var declaresHand: Bool
    public init(actions: [TurnAction] = [], discardCardID: Int, declaresHand: Bool = false) {
        self.actions = actions; self.discardCardID = discardCardID; self.declaresHand = declaresHand
    }
}

/// Value-type rules engine. UI drafts cannot change live state; a whole turn commits atomically.
public struct Game: Sendable {
    public private(set) var state: GameState
    private var beforeDraw: GameState?
    private var hasDrawnThisTurn = false

    public init(playerNames: [String] = ["You", "Computer"], seed: UInt64? = nil, startingPlayer: Int = 0, roundContracts: [RoundContract]? = nil) throws {
        guard (2...4).contains(playerNames.count), playerNames.indices.contains(startingPlayer) else {
            throw GameError.invalidSetup("Konkan requires two to four players and a valid starting player.")
        }
        let contracts = roundContracts ?? Array(repeating: .standard, count: playerNames.count)
        guard contracts.count == playerNames.count else { throw GameError.invalidRoundContract("Provide one round contract for each player.") }
        try contracts.forEach { try $0.validate() }
        var deck = Deck.shuffled(seed: seed)
        var players = playerNames.enumerated().map { Player(id: $0.offset, name: $0.element, hand: [], contract: contracts[$0.offset]) }
        for _ in 0..<14 { for i in players.indices { players[i].hand.append(deck.removeLast()) } }
        players[startingPlayer].hand.append(deck.removeLast())
        state = GameState(players: players, currentPlayerIndex: startingPlayer, stock: deck, discard: [], phase: .action, mustDiscardToStart: true)
    }

    /// Scenario injection for tests, saved games, and authoritative server state.
    public init(state: GameState) { self.state = state }

    /// The match layer decides who may declare. The round engine enforces declaration timing and binding.
    public mutating func declareKonkan(playerID: Int, maxDiscardPickups: Int? = nil) throws {
        let contract = RoundContract.konkan(maxDiscardPickups: maxDiscardPickups)
        try contract.validate()
        let player = state.currentPlayer
        guard player.id == playerID, state.phase == .draw || (state.phase == .action && state.mustDiscardToStart),
              beforeDraw == nil, !hasDrawnThisTurn, state.drawnDiscardID == nil, !player.hasLaidCards, !player.isOpen,
              player.roundProgress.usedPreOpeningTa7shi == 0, !player.contract.requiresKonkan else {
            throw GameError.invalidKonkanDeclaration
        }
        try player.roundProgress.validate(for: contract)
        state.players[state.currentPlayerIndex].contract = contract
    }

    public mutating func draw(_ source: DrawSource) throws {
        guard state.phase == .draw else { throw GameError.wrongPhase }
        try state.currentPlayer.roundProgress.validate(for: state.currentPlayer.contract)
        if source == .discard, let maximum = state.currentPlayer.contract.maxDiscardPickups,
           state.currentPlayer.roundProgress.discardPickups >= maximum { throw GameError.discardPickupLimit }
        var next = state
        if source == .stock, next.stock.isEmpty, next.discard.count > 1 {
            let topDiscard = next.discard.removeLast()
            next.stock = next.discard.shuffled()
            next.discard = [topDiscard]
        }
        guard !(source == .stock ? next.stock : next.discard).isEmpty else { throw GameError.emptyPile }
        let card = source == .stock ? next.stock.removeLast() : next.discard.removeLast()
        next.players[next.currentPlayerIndex].hand.append(card)
        if source == .discard {
            let increment = next.currentPlayer.roundProgress.discardPickups.addingReportingOverflow(1)
            guard !increment.overflow else { throw GameError.invalidRoundContract("The discard pickup counter exceeds its supported range.") }
            next.players[next.currentPlayerIndex].roundProgress.discardPickups = increment.partialValue
        }
        next.drawnDiscardID = source == .discard ? card.id : nil
        next.phase = .action
        beforeDraw = state
        state = next
        hasDrawnThisTurn = true
    }

    /// Only a public discard draw can be undone: a face-down draw must not reveal a free card.
    public mutating func undoDraw() throws {
        guard state.drawnDiscardID != nil, let previous = beforeDraw, state.phase == .action else { throw GameError.noDrawToUndo }
        state = previous; beforeDraw = nil
    }

    public func preview(actions: [TurnAction]) throws -> GameState {
        try apply(actions: actions, finalDiscard: nil)
    }

    public func preview(_ plan: TurnPlan) throws -> GameState {
        try apply(actions: plan.actions, finalDiscard: plan.discardCardID, declaresHand: plan.declaresHand)
    }

    public mutating func submit(_ plan: TurnPlan) throws {
        let next = try preview(plan)
        state = next
        beforeDraw = nil
        hasDrawnThisTurn = false
    }

    private func apply(actions: [TurnAction], finalDiscard: Int?, declaresHand: Bool = false) throws -> GameState {
        guard state.phase == .action else { throw GameError.wrongPhase }
        guard !state.mustDiscardToStart || actions.isEmpty else { throw GameError.initialDiscardRequired }
        var draft = state
        let index = draft.currentPlayerIndex
        let original = draft.players[index]
        try original.roundProgress.validate(for: original.contract)
        var player = original
        let requiresKonkan = original.contract.requiresKonkan
        let existingMeldIDs = Set(state.table.map(\.id))
        var newMelds: [Meld] = []
        var openingPoints = 0
        var newlyMelded: Set<Int> = []
        /// Melds laid this turn. Cards added to them with "+" are part of the same drop.
        var newMeldIDs: Set<UUID> = []
        var cardsWerePlaced = false
        /// A Ta7shi (adding to a table meld, or taking a Joker with its card) this turn: then a finish is a Win, never a Hand.
        var madeTa7shi = false

        func handCards(_ ids: [Int], hand: [Card]) throws -> [Card] {
            guard !ids.isEmpty, Set(ids).count == ids.count else { throw GameError.cardNotInHand }
            return try ids.map { id in
                guard let card = hand.first(where: { $0.id == id }) else { throw GameError.cardNotInHand }
                return card
            }
        }
        for action in actions {
            switch action {
            case .meld(var meld):
                meld = try MeldValidator.normalized(meld)
                guard !(draft.table + draft.finishedMelds).contains(where: { $0.id == meld.id }) else { throw GameError.invalidMeld("Each meld must have a unique identifier.") }
                let cards = try handCards(meld.cards.map(\.id), hand: player.hand)
                guard Set(cards) == Set(meld.cards) else { throw GameError.cardNotInHand }
                let ids = Set(cards.map(\.id))
                player.hand.removeAll { ids.contains($0.id) }
                newlyMelded.formUnion(ids)
                newMeldIDs.insert(meld.id)
                newMelds.append(meld)
                openingPoints += meld.points
                if !player.isOpen && openingPoints >= 51 { player.isOpen = true }
                meld.ownerIndex = index
                // Table rule: a completed meld (a set of four, a run from Ace to Ace) goes straight into the discard pile.
                if meld.isComplete && !requiresKonkan { draft.discard.append(contentsOf: meld.cards) }
                else { draft.table.append(meld) }
                cardsWerePlaced = true
            case .add(let ids, let meldID):
                if requiresKonkan {
                    guard !original.isOpen, ids.count == 1, existingMeldIDs.contains(meldID),
                          player.roundProgress.usedPreOpeningTa7shi < original.contract.ta7shiAllowance else {
                        throw GameError.konkanTa7shiUnavailable
                    }
                }
                // Before opening you may add only to a meld you laid this turn: it is part of your opening drop.
                guard requiresKonkan || player.isOpen || newMeldIDs.contains(meldID) else { throw GameError.openingRequired }
                let cards = try handCards(ids, hand: player.hand)
                guard let m = draft.table.firstIndex(where: { $0.id == meldID }) else { throw GameError.invalidMeld("That table meld no longer exists.") }
                let pointsBefore = draft.table[m].points
                draft.table[m] = try MeldValidator.extending(draft.table[m], with: cards)
                if newMeldIDs.contains(meldID) {
                    openingPoints += draft.table[m].points - pointsBefore
                    if !player.isOpen && openingPoints >= 51 { player.isOpen = true }
                }
                // The fourth card completes the set: all four cards (a Joker included) go into the discard pile.
                if draft.table[m].isComplete {
                    draft.discard.append(contentsOf: draft.table.remove(at: m).cards)
                }
                let used = Set(ids)
                player.hand.removeAll { used.contains($0.id) }
                if requiresKonkan { player.roundProgress.usedPreOpeningTa7shi += 1 }
                // Extending a meld laid earlier this turn counts toward the opening; it is still a Ta7shi,
                // so a finish that uses it is a Win, never a Hand.
                if newMeldIDs.contains(meldID) { newlyMelded.formUnion(used) }
                cardsWerePlaced = true
                madeTa7shi = true
            case .swap(let cardID, let meldID, let jokerID):
                if requiresKonkan { throw GameError.konkanTa7shiUnavailable }
                guard player.isOpen else { throw GameError.openingRequired }
                let actual = try handCards([cardID], hand: player.hand)[0]
                // Only a Joker still on the table can be taken; one in a completed set has left play.
                guard !actual.isJoker, let activeIndex = draft.table.firstIndex(where: { $0.id == meldID }) else {
                    throw GameError.invalidMeld("That table meld no longer exists.")
                }
                var target = draft.table[activeIndex]
                guard let slot = target.slots.firstIndex(where: { $0.card.id == jokerID && $0.card.isJoker }),
                      actual.face == target.slots[slot].face else {
                    throw GameError.invalidMeld("Swap a Joker with the exact rank and suit it represents.")
                }
                let joker = target.slots[slot].card
                let face = target.slots[slot].face
                target.slots[slot] = MeldSlot(card: actual, face: face)
                draft.table[activeIndex] = target
                player.hand.removeAll { $0.id == cardID }
                player.hand.append(joker)
                newlyMelded.remove(joker.id)
                cardsWerePlaced = true
                madeTa7shi = true
            }
        }
        guard !player.hand.isEmpty else { throw GameError.leaveOneToDiscard }
        if cardsWerePlaced { player.hasLaidCards = true }
        draft.players[index] = player
        // Draft previews deliberately permit incomplete initial drops.
        guard let finalDiscard else { return draft }
        if requiresKonkan && !newMelds.isEmpty && player.hand.count != 1 { throw GameError.konkanRequiresFinish }
        if cardsWerePlaced && !player.isOpen && (!requiresKonkan || !newMelds.isEmpty) { throw GameError.openingRequired }
        if let required = draft.drawnDiscardID {
            // Taking the top discard and throwing it straight back would skip the turn's draw.
            if finalDiscard == required { throw GameError.discardPickupThrownBack }
            // Table rule: the picked-up card may stay in hand. A player who had not opened must
            // open this same turn (51 points of new melds), with that card or with other cards.
            if !player.isOpen && !requiresKonkan { throw GameError.discardMustOpen }
        }
        guard let discardIndex = player.hand.firstIndex(where: { $0.id == finalDiscard }) else { throw GameError.cardNotInHand }
        let discarded = player.hand.remove(at: discardIndex)
        if requiresKonkan {
            if !newMelds.isEmpty && !player.hand.isEmpty { throw GameError.konkanRequiresFinish }
            if player.hand.isEmpty {
                guard KonkanLayout.isValid(melds: newMelds, usedPreOpeningTa7shi: player.roundProgress.usedPreOpeningTa7shi) else {
                    throw GameError.invalidKonkanLayout
                }
                guard openingPoints >= 51 else { throw GameError.openingRequired }
            }
        }
        if declaresHand {
            guard player.hand.isEmpty else { throw GameError.invalidHandDeclaration }
        }
        draft.discard.append(discarded)
        draft.players[index] = player
        draft.drawnDiscardID = nil
        draft.mustDiscardToStart = false
        if player.hand.isEmpty {
            let cardsToMeld = Set(original.hand.filter { $0.id != finalDiscard }.map(\.id))
            // Hand (Konkan): you go out straight from your hand — never melded before (not in an earlier turn, not
            // earlier in this turn: the finish is declared as one move), every card goes down as new melds, no Ta7shi.
            let perfect = declaresHand && !original.hasLaidCards && original.hand.count == 15 && cardsToMeld.isSubset(of: newlyMelded) && !madeTa7shi
            let penalties = draft.players.indices.map { playerIndex in
                if playerIndex == index { return 0 }
                let opponent = draft.players[playerIndex]
                return opponent.isOpen ? opponent.penalty : (perfect ? 200 : 100)
            }
            draft.result = RoundResult(winnerIndex: index, isPerfect: perfect, penalties: penalties, isKonkan: requiresKonkan)
            draft.phase = .finished
        } else {
            draft.currentPlayerIndex = (index + 1) % draft.players.count
            draft.phase = .draw
            draft.turnNumber += 1
        }
        return draft
    }
}
