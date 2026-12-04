import XCTest
@testable import KonkanCore

final class ArchiveAndHandTests: XCTestCase {
    private func c(_ rank: Rank, _ suit: Suit, _ id: Int) -> Card { Card(id: id, rank: rank, suit: suit) }
    private func meld(_ cards: [Card], kind: MeldKind) throws -> Meld { try XCTUnwrap(MeldValidator.options(for: cards).first { $0.kind == kind }) }
    private func game(hand: [Card], table: [Meld] = [], archived: [Meld] = [], opened: Bool = true) -> Game {
        Game(state: GameState(players: [Player(id: 0, name: "You", hand: hand, isOpen: opened, hasLaidCards: opened), Player(id: 1, name: "AI", hand: [c(.two, .clubs, 100)])], table: table, finishedMelds: archived))
    }
    private func perfectFixture(opened: Bool = false) throws -> (game: Game, melds: [Meld], discard: Card) {
        let groups = [
            [c(.three, .hearts, 1), c(.four, .hearts, 2), c(.five, .hearts, 3), c(.six, .hearts, 4), c(.seven, .hearts, 5)],
            [c(.eight, .clubs, 6), c(.nine, .clubs, 7), c(.ten, .clubs, 8)],
            [c(.jack, .spades, 9), c(.queen, .spades, 10), c(.king, .spades, 11)],
            [c(.two, .hearts, 12), c(.two, .clubs, 13), c(.two, .diamonds, 14)]]
        let melds = try groups.enumerated().map { try meld($0.element, kind: $0.offset == 3 ? .set : .run) }
        let discard = c(.four, .diamonds, 15)
        let state = GameState(players: [
            Player(id: 0, name: "Winner", hand: groups.flatMap { $0 } + [discard], isOpen: opened, hasLaidCards: opened),
            Player(id: 1, name: "Closed", hand: [c(.two, .spades, 30)]),
            Player(id: 2, name: "Opened", hand: [c(.eight, .diamonds, 31), c(.king, .clubs, 32)], isOpen: true, hasLaidCards: true)])
        return (Game(state: state), melds, discard)
    }

    /// Table rule: a completed four-card set (Ta7shi) goes straight into the discard pile.
    func testFourCardSetGoesStraightIntoTheDiscardPile() throws {
        let queens = [c(.queen, .hearts, 1), c(.queen, .clubs, 2), c(.queen, .spades, 3), c(.queen, .diamonds, 4)]
        let set = try meld(queens, kind: .set)
        var game = game(hand: queens + [c(.two, .hearts, 5), c(.three, .spades, 6)])
        try game.submit(TurnPlan(actions: [.meld(set)], discardCardID: 5))
        XCTAssertTrue(game.state.table.isEmpty)
        XCTAssertTrue(game.state.finishedMelds.isEmpty)
        XCTAssertEqual(Set(game.state.discard.dropLast().map(\.id)), [1, 2, 3, 4])
        XCTAssertEqual(game.state.discard.last?.id, 5, "The turn's own discard stays on top")
    }

    func testAddingFourthCardDiscardsTheSetButRunsRemainActive() throws {
        let set = try meld([c(.queen, .hearts, 1), c(.queen, .clubs, 2), c(.queen, .spades, 3)], kind: .set)
        var completing = game(hand: [c(.queen, .diamonds, 4), c(.two, .hearts, 5), c(.three, .spades, 6)], table: [set])
        try completing.submit(TurnPlan(actions: [.add(cardIDs: [4], to: set.id)], discardCardID: 5))
        XCTAssertTrue(completing.state.table.isEmpty)
        XCTAssertEqual(Set(completing.state.discard.dropLast().map(\.id)), [1, 2, 3, 4])
        let run = try meld([c(.five, .hearts, 10), c(.six, .hearts, 11), c(.seven, .hearts, 12), c(.eight, .hearts, 13)], kind: .run)
        var extending = game(hand: [c(.nine, .hearts, 14), c(.two, .clubs, 15), c(.three, .spades, 16)], table: [run])
        try extending.submit(TurnPlan(actions: [.add(cardIDs: [14], to: run.id)], discardCardID: 15))
        XCTAssertEqual(extending.state.table[0].cards.count, 5)
        XCTAssertTrue(extending.state.finishedMelds.isEmpty)
    }

    func testCompletedSetRejectsFurtherAddsAndReusedMeldIdentifiers() throws {
        let set = try meld([c(.queen, .hearts, 1), c(.queen, .clubs, 2), c(.queen, .spades, 3), c(.queen, .diamonds, 4)], kind: .set)
        let runCards = [c(.five, .hearts, 10), c(.six, .hearts, 11), c(.seven, .hearts, 12)]
        var game = game(hand: runCards + [c(.queen, .hearts, 13), c(.two, .clubs, 14)], archived: [set])
        XCTAssertThrowsError(try game.submit(TurnPlan(actions: [.add(cardIDs: [13], to: set.id)], discardCardID: 14)))
        let run = try meld(runCards, kind: .run)
        let duplicateID = Meld(id: set.id, kind: .run, slots: run.slots, runStart: run.runStart)
        XCTAssertThrowsError(try game.submit(TurnPlan(actions: [.meld(duplicateID)], discardCardID: 14)))
        XCTAssertEqual(game.state.finishedMelds, [set])
        XCTAssertEqual(game.state.players[0].hand.count, 5)
    }

    func testJokerInACompletedSetIsDead() throws {
        let queens = [c(.queen, .hearts, 1), c(.queen, .clubs, 2), c(.queen, .spades, 3)]
        let joker = Card.joker(id: 104)
        let set = Meld(kind: .set, slots: queens.map { MeldSlot(card: $0, face: $0.face!) } + [MeldSlot(card: joker, face: CardFace(rank: .queen, suit: .diamonds))])
        let five = c(.five, .hearts, 5), six = c(.six, .hearts, 6), replacement = c(.queen, .diamonds, 4)
        var game = game(hand: [replacement, five, six, c(.two, .diamonds, 7)], archived: [set])
        let swap = TurnAction.swap(cardID: 4, meldID: set.id, jokerID: joker.id)
        XCTAssertThrowsError(try game.submit(TurnPlan(actions: [swap, .meld(try meld([five, six, joker], kind: .run))], discardCardID: 7)))
    }

    /// Reported table rule: whoever lays a set Joker's exact card takes the Joker; any other suit
    /// completes the set, and all four cards (the Joker too) go into the discard pile.
    func testSetJokerGoesToItsExactCardOtherwiseTheWholeSetIsDiscarded() throws {
        let nines = [c(.nine, .hearts, 1), c(.nine, .spades, 2)]
        let joker = Card.joker(id: 104)
        let set = Meld(kind: .set, slots: nines.map { MeldSlot(card: $0, face: $0.face!) } + [MeldSlot(card: joker, face: CardFace(rank: .nine, suit: .clubs))])
        let five = c(.five, .diamonds, 5), six = c(.six, .diamonds, 6), spare = c(.two, .spades, 7)
        var taking = game(hand: [c(.nine, .clubs, 3), five, six, spare], table: [set])
        try taking.submit(TurnPlan(actions: [.swap(cardID: 3, meldID: set.id, jokerID: 104), .meld(try meld([five, six, joker], kind: .run))], discardCardID: 7))
        XCTAssertEqual(Set(try XCTUnwrap(taking.state.table.first { $0.id == set.id }).cards.map(\.id)), [1, 2, 3])
        XCTAssertTrue(taking.state.table.contains { $0.id != set.id && $0.cards.contains(joker) })
        var completing = game(hand: [c(.nine, .diamonds, 4), spare], table: [set])
        try completing.submit(TurnPlan(actions: [.add(cardIDs: [4], to: set.id)], discardCardID: 7))
        XCTAssertTrue(completing.state.table.isEmpty)
        XCTAssertEqual(Set(completing.state.discard.dropLast().map(\.id)), [1, 2, 4, 104])
    }

    func testSetJokerMayBeKeptAfterExactReplacementAndDiscard() throws {
        let joker = Card.joker(id: 104)
        let set = Meld(kind: .set, slots: [
            MeldSlot(card: c(.ace, .hearts, 1), face: CardFace(rank: .ace, suit: .hearts)),
            MeldSlot(card: joker, face: CardFace(rank: .ace, suit: .clubs)),
            MeldSlot(card: c(.ace, .spades, 2), face: CardFace(rank: .ace, suit: .spades))], ownerIndex: 1)
        let replacement = c(.ace, .clubs, 3), spare = c(.five, .diamonds, 4)
        var taking = game(hand: [replacement, spare, c(.king, .clubs, 5)], table: [set])
        try taking.submit(TurnPlan(actions: [.swap(cardID: replacement.id, meldID: set.id, jokerID: joker.id)], discardCardID: spare.id))
        XCTAssertEqual(Set(taking.state.players[0].hand.map(\.id)), [5, 104])
        XCTAssertEqual(Set(try XCTUnwrap(taking.state.table.first).cards.map(\.id)), [1, 2, 3])
        XCTAssertEqual(taking.state.discard.map(\.id), [spare.id], "The three-card set remains active after a swap")
    }

    func testAdvisorsCanKeepRetrievedJokerWhenNoNewMeldIsAvailable() throws {
        let joker = Card.joker(id: 104)
        let set = Meld(kind: .set, slots: [
            MeldSlot(card: c(.nine, .hearts, 1), face: CardFace(rank: .nine, suit: .hearts)),
            MeldSlot(card: joker, face: CardFace(rank: .nine, suit: .clubs)),
            MeldSlot(card: c(.nine, .spades, 2), face: CardFace(rank: .nine, suit: .spades))], ownerIndex: 1)
        let hand = [c(.nine, .clubs, 3), c(.two, .clubs, 4), c(.king, .spades, 5), c(.seven, .diamonds, 6)]
        let position = game(hand: hand, table: [set])
        for level in Difficulty.allCases {
            let plan = try XCTUnwrap(GameAdvisor.plan(for: position, difficulty: level))
            let result = try position.preview(plan)
            XCTAssertEqual(result.phase, .draw)
            XCTAssertEqual(result.currentPlayerIndex, 1)
            if level != .easy {
                XCTAssertTrue(plan.actions.contains(.swap(cardID: 3, meldID: set.id, jokerID: 104)), "\(level) takes the exact-card Joker even without a new meld")
                XCTAssertTrue(result.players[0].hand.contains(joker), "\(level) can keep the retrieved Joker")
                XCTAssertFalse(plan.actions.contains { if case .meld = $0 { return true }; return false })
            }
        }
    }

    /// Table rule: a run built from Ace to Ace (A 2 … K A, 14 cards) can take nothing more, so it is complete:
    /// like a set of four, all its cards go into the discard pile — by Ta7shi or laid at once.
    func testAceToAceRunIsCompleteAndGoesToTheDiscardPile() throws {
        let deck = Deck.standard()
        let hearts = Rank.allCases.map { rank in deck.first { $0.suit == .hearts && $0.rank == rank && $0.deckColor == .red }! }
        let highAce = try XCTUnwrap(deck.first { $0.suit == .hearts && $0.rank == .ace && $0.deckColor == .blue })
        let spare = try XCTUnwrap(deck.first { $0.suit == .clubs && $0.rank == .two && $0.deckColor == .blue })
        let other = try XCTUnwrap(deck.first { $0.suit == .clubs && $0.rank == .five && $0.deckColor == .blue })
        let run13 = try XCTUnwrap(MeldValidator.options(for: hearts).first { $0.kind == .run })
        XCTAssertFalse(run13.isComplete, "A to K can still take the high Ace")
        var adding = game(hand: [highAce, spare, other], table: [run13])
        try adding.submit(TurnPlan(actions: [.add(cardIDs: [highAce.id], to: run13.id)], discardCardID: spare.id))
        XCTAssertFalse(adding.state.table.contains { $0.id == run13.id }, "The finished run leaves the table")
        XCTAssertTrue((hearts + [highAce]).allSatisfy(adding.state.discard.contains), "All 14 cards go into the discard pile")
        XCTAssertEqual(adding.state.discard.last?.id, spare.id, "The turn's own discard lands on top")
        // Laid at once from the hand, it goes straight to the pile too.
        let full = try XCTUnwrap(MeldValidator.options(for: hearts + [highAce]).first { $0.kind == .run })
        XCTAssertTrue(full.isComplete)
        var laying = game(hand: hearts + [highAce, spare, other], table: [])
        try laying.submit(TurnPlan(actions: [.meld(full)], discardCardID: spare.id))
        XCTAssertTrue(laying.state.table.isEmpty && (hearts + [highAce]).allSatisfy(laying.state.discard.contains))
    }

    /// With a useful new meld available, the computer can take and immediately reuse a Joker.
    func testComputerTakesAJokerWithItsExactCard() throws {
        let nines = [c(.nine, .hearts, 1), c(.nine, .spades, 2)]
        let joker = Card.joker(id: 104)
        let set = Meld(kind: .set, slots: nines.map { MeldSlot(card: $0, face: $0.face!) } + [MeldSlot(card: joker, face: CardFace(rank: .nine, suit: .clubs))])
        let hand = [c(.nine, .clubs, 3), c(.five, .diamonds, 5), c(.six, .diamonds, 6), c(.king, .spades, 7), c(.two, .clubs, 8)]
        let advised = game(hand: hand, table: [set])
        let plan = try XCTUnwrap(GameAdvisor.plan(for: advised))
        XCTAssertTrue(plan.actions.contains(.swap(cardID: 3, meldID: set.id, jokerID: 104)), "9♣ takes the Joker")
        let result = try advised.preview(plan)
        XCTAssertTrue(result.table.contains { $0.id != set.id && $0.cards.contains(joker) }, "The taken Joker goes into a new meld")
        XCTAssertEqual(result.players[0].hand.count, 1)
        // Without the exact card there is nothing to take.
        let other = game(hand: [c(.nine, .diamonds, 4), c(.five, .diamonds, 5), c(.six, .diamonds, 6), c(.king, .spades, 7)], table: [set])
        XCTAssertFalse(try XCTUnwrap(GameAdvisor.plan(for: other)).actions.contains { if case .swap = $0 { return true }; return false })
    }

    func testDiscardPickupMayBeUsedInASetThatGoesStraightToTheDiscardPile() throws {
        let queens = [c(.queen, .hearts, 1), c(.queen, .clubs, 2), c(.queen, .spades, 3)]
        let picked = c(.queen, .diamonds, 4), spare = c(.two, .clubs, 5)
        var game = Game(state: GameState(players: [Player(id: 0, name: "You", hand: queens + [spare], isOpen: true, hasLaidCards: true), Player(id: 1, name: "AI", hand: [])], discard: [picked], phase: .draw))
        try game.draw(.discard)
        try game.submit(TurnPlan(actions: [.meld(try meld(queens + [picked], kind: .set))], discardCardID: spare.id))
        XCTAssertTrue(game.state.discard.contains(picked))
        XCTAssertEqual(game.state.phase, .finished)
    }

    func testArchivePreservesAll106CardsAndSurvivesSerialization() throws {
        let deck = Deck.standard()
        let queens = deck.filter { $0.rank == .queen && $0.deckColor == .red }
        let rest = deck.filter { !queens.contains($0) }
        let human = queens + Array(rest.prefix(2))
        let opponent = Array(rest.dropFirst(2).prefix(14))
        var game = Game(state: GameState(players: [Player(id: 0, name: "You", hand: human, isOpen: true, hasLaidCards: true), Player(id: 1, name: "AI", hand: opponent)], stock: Array(rest.dropFirst(16))))
        try game.submit(TurnPlan(actions: [.meld(try meld(queens, kind: .set))], discardCardID: human[4].id))
        let state = try JSONDecoder().decode(GameState.self, from: JSONEncoder().encode(game.state))
        let all = state.players.flatMap(\.hand) + state.stock + state.discard + (state.table + state.finishedMelds).flatMap(\.cards)
        XCTAssertEqual(all.count, 106)
        XCTAssertEqual(Set(all.map(\.id)).count, 106)
        XCTAssertTrue(state.finishedMelds.isEmpty)
        XCTAssertTrue(queens.allSatisfy(state.discard.contains), "The completed set went into the discard pile")
    }

    func testHandBonusDoublesOnlyUnopenedLosers() throws {
        var fixture = try perfectFixture()
        try fixture.game.submit(TurnPlan(actions: fixture.melds.map(TurnAction.meld), discardCardID: fixture.discard.id, declaresHand: true))
        XCTAssertEqual(fixture.game.state.result?.isPerfect, true)
        XCTAssertEqual(fixture.game.state.result?.scoreChanges, [0, 200, 18])
    }

    func testPreviouslyOpenedHandFinishDoesNotDoubleAnyLoser() throws {
        var fixture = try perfectFixture(opened: true)
        try fixture.game.submit(TurnPlan(actions: fixture.melds.map(TurnAction.meld), discardCardID: fixture.discard.id, declaresHand: true))
        XCTAssertEqual(fixture.game.state.result?.isPerfect, false)
        XCTAssertEqual(fixture.game.state.result?.scoreChanges, [0, 100, 18])
    }

    func testDeclaredHandCannotEndEarlyButWinningAdditionsRemainLegal() throws {
        var fixture = try perfectFixture()
        XCTAssertThrowsError(try fixture.game.submit(TurnPlan(actions: [.meld(fixture.melds[0])], discardCardID: fixture.discard.id, declaresHand: true)))
        XCTAssertTrue(fixture.game.state.table.isEmpty)
        XCTAssertEqual(fixture.game.state.players[0].hand.count, 15)
        let run = try meld([c(.five, .hearts, 1), c(.six, .hearts, 2), c(.seven, .hearts, 3)], kind: .run)
        var adding = game(hand: [c(.eight, .hearts, 4), c(.two, .clubs, 5)], table: [run])
        try adding.submit(TurnPlan(actions: [.add(cardIDs: [4], to: run.id)], discardCardID: 5, declaresHand: true))
        XCTAssertEqual(adding.state.table[0].cards.count, 4)
        XCTAssertEqual(adding.state.result?.isPerfect, false)
        XCTAssertEqual(adding.state.result?.scoreChanges, [0, 100])
    }


    func testFirstOpeningThatFinishesUsingTableAdditionsHasNoHandBonus() throws {
        let first = [c(.seven, .hearts, 1), c(.eight, .hearts, 2), c(.nine, .hearts, 3)]
        let second = [c(.eight, .clubs, 4), c(.nine, .clubs, 5), c(.ten, .clubs, 6)]
        let table = try meld([c(.two, .diamonds, 20), c(.three, .diamonds, 21), c(.four, .diamonds, 22)], kind: .run)
        let additions = (5...12).enumerated().map { c(Rank(rawValue: $0.element)!, .diamonds, 30 + $0.offset) }
        let discard = c(.two, .spades, 50)
        var game = game(hand: first + second + additions + [discard], table: [table], opened: false)
        let actions: [TurnAction] = [.meld(try meld(first, kind: .run)), .meld(try meld(second, kind: .run)), .add(cardIDs: additions.map(\.id), to: table.id)]
        try game.submit(TurnPlan(actions: actions, discardCardID: discard.id, declaresHand: true))
        XCTAssertEqual(game.state.phase, .finished)
        XCTAssertEqual(game.state.result?.isPerfect, false, "First-ever emptying of15 cards is insufficient when some cards were added rather than placed in new melds")
        XCTAssertEqual(game.state.result?.scoreChanges, [0, 100])
    }

    func testExactHandPlannerFinishesValid14AndPreservesStagedMelds() throws {
        let fixture = try perfectFixture()
        let firstAction = TurnAction.meld(fixture.melds[0])
        let plan = try XCTUnwrap(GameAdvisor.handPlan(for: fixture.game, actions: [firstAction]))
        XCTAssertTrue(plan.declaresHand)
        XCTAssertEqual(plan.actions.first, firstAction)
        let result = try fixture.game.preview(plan)
        XCTAssertEqual(result.phase, .finished)
        XCTAssertEqual(result.result?.scoreChanges, [0, 200, 18])
        XCTAssertTrue(fixture.game.state.table.isEmpty)
    }


    func testHandPlannerPreservesAnAlreadyStagedTableAddition() throws {
        let table = try meld([c(.five, .hearts, 1), c(.six, .hearts, 2), c(.seven, .hearts, 3)], kind: .run)
        let cards = [c(.eight, .hearts, 4), c(.eight, .clubs, 5), c(.nine, .clubs, 6), c(.ten, .clubs, 7), c(.two, .diamonds, 8)]
        let game = game(hand: cards, table: [table])
        let addition = TurnAction.add(cardIDs: [4], to: table.id)
        let plan = try XCTUnwrap(GameAdvisor.handPlan(for: game, actions: [addition]))
        XCTAssertEqual(plan.actions.first, addition)
        XCTAssertTrue(plan.declaresHand)
        let result = try game.preview(plan)
        XCTAssertEqual(result.phase, .finished)
        XCTAssertEqual(result.result?.isPerfect, false)
        XCTAssertEqual(result.result?.scoreChanges, [0, 100])
        XCTAssertEqual(game.state.players[0].hand.count, 5, "Planning must not commit the staged addition")
    }


    func testHandPlannerReusesJokerFromAnAlreadyStagedSwap() throws {
        let queens = [c(.queen, .hearts, 1), c(.queen, .clubs, 2)]
        let joker = Card.joker(id: 104)
        let set = Meld(kind: .set, slots: queens.map { MeldSlot(card: $0, face: $0.face!) } + [MeldSlot(card: joker, face: CardFace(rank: .queen, suit: .diamonds))])
        let cards = [c(.queen, .diamonds, 4), c(.five, .hearts, 5), c(.six, .hearts, 6), c(.two, .diamonds, 7)]
        let game = game(hand: cards, table: [set])
        let swap = TurnAction.swap(cardID: 4, meldID: set.id, jokerID: joker.id)
        let plan = try XCTUnwrap(GameAdvisor.handPlan(for: game, actions: [swap]))
        XCTAssertEqual(plan.actions.first, swap)
        let result = try game.preview(plan)
        XCTAssertEqual(result.phase, .finished)
        XCTAssertTrue(result.table.contains { $0.id != set.id && $0.cards.contains(joker) })
        XCTAssertEqual(Set(try XCTUnwrap(result.table.first { $0.id == set.id }).cards.map(\.id)), [1, 2, 4])
        XCTAssertNotEqual(plan.discardCardID, joker.id)
        XCTAssertEqual(result.result?.scoreChanges, [0, 100])
    }

    func testHandPlannerHasNoFalsePositiveFor15CardsCoveredOnlyInTriples() throws {
        let ranks: [Rank] = [.three, .five, .seven, .nine, .jack]
        var cards: [Card] = []
        for rank in ranks { for suit in [Suit.hearts, .clubs, .spades] { cards.append(c(rank, suit, cards.count)) } }
        let game = game(hand: cards, opened: false)
        XCTAssertEqual(MeldFinder.analyze(cards).unmatched.count, 0)
        XCTAssertNil(GameAdvisor.handPlan(for: game), "Covering15 cards cannot replace the requirement to cover exactly14 and discard one")
    }

    func testMeldFinderFindsMaximalDisjointCoverageRatherThanGreedyRun() throws {
        var cards = (3...9).enumerated().map { c(Rank(rawValue: $0.element)!, .hearts, $0.offset) }
        cards += [c(.five, .clubs, 20), c(.five, .spades, 21), c(.six, .clubs, 22), c(.six, .spades, 23)]
        let analysis = MeldFinder.analyze(cards)
        let used = analysis.melds.flatMap(\.cards)
        XCTAssertEqual(used.count, 9)
        XCTAssertEqual(Set(used.map(\.id)).count, used.count)
        XCTAssertEqual(analysis.unmatched.count, 2)
        XCTAssertEqual(analysis.points, analysis.melds.reduce(0) { $0 + $1.points })
        XCTAssertEqual(Set((used + analysis.unmatched).map(\.id)), Set(cards.map(\.id)))
    }

    func testFinderAndHandPlannerRejectOversizedOrDuplicatedPhysicalHands() throws {
        let deck = Deck.standard()
        XCTAssertTrue(MeldFinder.analyze(Array(deck.prefix(17))).melds.isEmpty)
        let duplicate = [deck[0], deck[0], deck[1], deck[2]]
        XCTAssertTrue(MeldFinder.analyze(duplicate).melds.isEmpty)
        XCTAssertNil(GameAdvisor.handPlan(for: game(hand: Array(deck.prefix(17)))))
    }

    func testSixteenCardAnalysisProducesALegalDisjointPartition() throws {
        let deck = Deck.standard()
        let stress = Array(deck.prefix(13)) + [.joker(id: 104), .joker(id: 105), deck[20]]
        let start = Date()
        let analysis = MeldFinder.analyze(stress)
        let elapsed = Date().timeIntervalSince(start)
        print(String(format: "MeldFinder16-card Debug analysis: %.3f seconds", elapsed))
        let used = analysis.melds.flatMap(\.cards)
        XCTAssertEqual(Set(used.map(\.id)).count, used.count)
        XCTAssertEqual(used.count + analysis.unmatched.count, 16)
        XCTAssertEqual(Set((used + analysis.unmatched).map(\.id)), Set(stress.map(\.id)))
        for meld in analysis.melds { XCTAssertNoThrow(try MeldValidator.validate(meld)) }
    }
}
