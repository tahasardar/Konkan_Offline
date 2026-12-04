import Foundation

/// Contract planning is separate from ordinary opening/layoff search: partial Konkan drops never commit.
enum KonkanAdvisor {
    static func handPlan(for game: Game, actions: [TurnAction]) -> TurnPlan? {
        guard var solver = FinishSearch(game) else { return nil }
        return solver.finish(after: actions)
    }

    static func plan(for game: Game, difficulty: Difficulty) -> TurnPlan? {
        guard game.state.phase == .action else { return nil }
        if game.state.mustDiscardToStart { return discardPlan(for: game, actions: [], difficulty: difficulty) }
        guard var solver = FinishSearch(game) else { return nil }
        if let finish = solver.finish(after: []) { return finish }
        let additions = earlyAdditions(in: game)
        // Enumerate physical subsets once, reusing the exact packing memo across every candidate addition.
        for addition in additions {
            if let finish = solver.finish(after: [addition]) { return finish }
        }
        var best = discardPlan(for: game, actions: [], difficulty: difficulty)
        var value = best.flatMap { try? game.preview($0).players[game.state.currentPlayerIndex].hand }.map { score($0) } ?? Int.min
        for addition in additions {
            guard let candidate = discardPlan(for: game, actions: [addition], difficulty: difficulty),
                  let remaining = try? game.preview(candidate).players[game.state.currentPlayerIndex].hand else { continue }
            let candidateValue = score(remaining)
            if candidateValue > value { best = candidate; value = candidateValue }
        }
        return best
    }

    static func takesDiscard(in game: Game, difficulty: Difficulty) -> Bool {
        guard game.state.phase == .draw, !game.state.discard.isEmpty else { return false }
        var copy = game
        guard (try? copy.draw(.discard)) != nil, let candidate = plan(for: copy, difficulty: difficulty),
              let result = try? copy.preview(candidate) else { return false }
        if result.phase == .finished { return true }
        let before = MeldFinder.analyze(game.state.currentPlayer.hand)
        let after = MeldFinder.analyze(copy.state.currentPlayer.hand)
        let oldCoverage = before.melds.reduce(0) { $0 + $1.cards.count }
        let newCoverage = after.melds.reduce(0) { $0 + $1.cards.count }
        return newCoverage > oldCoverage || (newCoverage == oldCoverage && after.points > before.points)
    }

    private static func score(_ hand: [Card]) -> Int { -hand.count * 1_000 - hand.reduce(0) { $0 + $1.penalty } }

    private static func earlyAdditions(in game: Game) -> [TurnAction] {
        let player = game.state.currentPlayer
        guard !player.isOpen, player.roundProgress.usedPreOpeningTa7shi < player.contract.ta7shiAllowance else { return [] }
        return player.hand.compactMap { card in
            for meld in game.state.table {
                let action = TurnAction.add(cardIDs: [card.id], to: meld.id)
                if (try? game.preview(actions: [action])) != nil { return action }
            }
            return nil
        }
    }

    private static func discardPlan(for game: Game, actions: [TurnAction], difficulty: Difficulty) -> TurnPlan? {
        guard let draft = try? game.preview(actions: actions) else { return nil }
        let throwable = draft.currentPlayer.hand.filter { $0.id != draft.drawnDiscardID }
        let values = Dictionary(uniqueKeysWithValues: throwable.map {
            ($0.id, discardValue($0, hand: draft.currentPlayer.hand, table: draft.table, difficulty: difficulty))
        })
        let ordered = throwable.sorted { values[$0.id]! > values[$1.id]! }
        for card in ordered {
            let proposal = TurnPlan(actions: actions, discardCardID: card.id)
            if (try? game.preview(proposal)) != nil { return proposal }
        }
        return nil
    }

    private static func discardValue(_ card: Card, hand: [Card], table: [Meld], difficulty: Difficulty) -> Int {
        if card.isJoker { return -100_000 }
        if difficulty == .easy { return card.penalty * 3 }
        var value = card.penalty * 3
        for other in hand where other.id != card.id && !other.isJoker {
            if card.rank == other.rank && card.suit != other.suit { value -= 14 }
            if card.suit == other.suit, let a = card.rank?.rawValue, let b = other.rank?.rawValue {
                let distance = min(abs(a - b), abs((a == 1 ? 14 : a) - (b == 1 ? 14 : b)))
                if distance == 1 { value -= 12 } else if distance == 2 { value -= 5 }
            }
        }
        if difficulty == .veryHard && table.contains(where: { meld in
            (try? MeldValidator.extending(meld, with: [card])) != nil || meld.slots.contains { $0.card.isJoker && $0.face == card.face }
        }) { value -= 1_000 }
        return value
    }

    private struct FinishSearch {
        let game: Game
        let cards: [Card]
        let indices: [Int: Int]
        var search: MeldSearch

        init?(_ game: Game) {
            let cards = game.state.currentPlayer.hand
            guard game.state.phase == .action, !game.state.mustDiscardToStart, cards.count <= 16,
                  !cards.isEmpty, Set(cards.map(\.id)).count == cards.count else { return nil }
            self.game = game; self.cards = cards
            indices = Dictionary(uniqueKeysWithValues: cards.enumerated().map { ($0.element.id, $0.offset) })
            search = MeldSearch(cards: cards)
        }

        mutating func finish(after actions: [TurnAction]) -> TurnPlan? {
            guard let draft = try? game.preview(actions: actions) else { return nil }
            let laid = actions.compactMap { action -> Meld? in if case .meld(let meld) = action { meld } else { nil } }
            let laidCount = laid.reduce(0) { $0 + $1.cards.count }
            let size = draft.currentPlayer.roundProgress.usedPreOpeningTa7shi == 0 ? 4 : 3
            guard draft.currentPlayer.hand.count + laidCount == 11 + size else { return nil }
            var heldMask = 0
            for card in draft.currentPlayer.hand {
                guard let index = indices[card.id] else { return nil }
                heldMask |= 1 << index
            }
            for discard in draft.currentPlayer.hand where discard.id != draft.drawnDiscardID {
                let rest = heldMask ^ (1 << indices[discard.id]!)
                if laid.contains(where: { $0.cards.count == size }) {
                    let packing = search.best(for: rest)
                    if packing.coveredMask == rest,
                       let finish = proposal(actions, meldIndices: packing.candidateIndices, discardID: discard.id) { return finish }
                } else {
                    for index in search.candidates.indices {
                        let terminal = search.candidates[index]
                        guard terminal.meld.cards.count == size, terminal.mask & rest == terminal.mask else { continue }
                        let body = rest ^ terminal.mask
                        guard body.nonzeroBitCount + laidCount == 10 else { continue }
                        let packing = search.best(for: body)
                        if packing.coveredMask == body,
                           let finish = proposal(actions, meldIndices: packing.candidateIndices + [index], discardID: discard.id) { return finish }
                    }
                }
            }
            return nil
        }

        private func proposal(_ prefix: [TurnAction], meldIndices: [Int], discardID: Int) -> TurnPlan? {
            let plan = TurnPlan(actions: prefix + meldIndices.map { .meld(search.candidates[$0].meld) },
                                discardCardID: discardID, declaresHand: true)
            return (try? game.preview(plan)) != nil ? plan : nil
        }
    }
}
