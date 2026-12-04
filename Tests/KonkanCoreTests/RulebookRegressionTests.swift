import XCTest
@testable import KonkanCore

final class RulebookRegressionTests: XCTestCase {
    private func c(_ rank: Rank, _ suit: Suit, _ id: Int) -> Card { Card(id: id, rank: rank, suit: suit) }
    private func run(_ cards: [Card]) throws -> Meld { try XCTUnwrap(MeldValidator.options(for: cards).first { $0.kind == .run }) }

    func testStarterMustDiscardBeforeAnyMeldAndThereIsNoInitialFaceUpCard() throws {
        let first = [c(.seven, .hearts, 1), c(.eight, .hearts, 2), c(.nine, .hearts, 3)]
        let second = [c(.eight, .clubs, 4), c(.nine, .clubs, 5), c(.ten, .clubs, 6)]
        let hand = first + second + [c(.two, .spades, 7)]
        var game = Game(state: GameState(players: [Player(id: 0, name: "You", hand: hand), Player(id: 1, name: "AI", hand: [c(.king, .diamonds, 8)])], mustDiscardToStart: true))
        XCTAssertTrue(game.state.discard.isEmpty)
        let actions = [TurnAction.meld(try run(first)), .meld(try run(second))]
        XCTAssertThrowsError(try game.preview(actions: actions))
        XCTAssertThrowsError(try game.submit(TurnPlan(actions: actions, discardCardID: 7)))
        XCTAssertEqual(game.state.players[0].hand, hand)
        XCTAssertTrue(game.state.table.isEmpty)
        try game.submit(TurnPlan(discardCardID: 7))
        XCTAssertFalse(game.state.mustDiscardToStart)
        XCTAssertEqual(game.state.discard.last?.id, 7)
        XCTAssertEqual(game.state.currentPlayerIndex, 1)
        XCTAssertEqual(game.state.phase, .draw)
    }

    func testEmptyStockRecyclesEveryDiscardExceptTheVisibleTop() throws {
        let top = c(.king, .clubs, 4)
        var game = Game(state: GameState(players: [Player(id: 0, name: "You", hand: [c(.two, .hearts, 1)]), Player(id: 1, name: "AI", hand: [])], discard: [c(.five, .clubs, 2), c(.six, .diamonds, 3), top], phase: .draw))
        try game.draw(.stock)
        XCTAssertEqual(game.state.discard, [top])
        XCTAssertEqual(game.state.stock.count, 1)
        XCTAssertEqual(game.state.players[0].hand.count, 2)
        let recycled = game.state.stock + game.state.players[0].hand.filter { $0.id != 1 }
        XCTAssertEqual(Set(recycled.map(\.id)), [2, 3])
        XCTAssertFalse(game.state.players[0].hand.contains(top))
        XCTAssertThrowsError(try game.undoDraw(), "A recycled stock draw still cannot be undone to peek")
    }

    func testRepeatedRecyclingKeeps106PhysicalCardsAcross250Turns() throws {
        var game = try Game(seed: 77)
        for _ in 0..<250 {
            if game.state.phase == .draw { try game.draw(.stock) }
            let player = game.state.currentPlayer
            try game.submit(TurnPlan(discardCardID: player.hand[0].id))
            let cards = game.state.stock + game.state.discard + game.state.players.flatMap(\.hand) + (game.state.table + game.state.finishedMelds).flatMap(\.cards)
            XCTAssertEqual(cards.count, 106)
            XCTAssertEqual(Set(cards.map(\.id)).count, 106)
            XCTAssertFalse(game.state.discard.isEmpty)
        }
    }

    /// Table rule from the user (overrides the rulebook's 11 / 1): the Ace counts 10 everywhere.
    func testAceCountsTenInSetsRunsAndHand() throws {
        let aces = [c(.ace, .hearts, 1), c(.ace, .clubs, 2), c(.ace, .spades, 3)]
        let set = try XCTUnwrap(MeldValidator.options(for: aces).first { $0.kind == .set })
        XCTAssertEqual(set.points, 30)
        XCTAssertEqual(try run([aces[0], c(.two, .hearts, 4), c(.three, .hearts, 5)]).points, 15)
        XCTAssertEqual(try run([c(.queen, .hearts, 6), c(.king, .hearts, 7), aces[0]]).points, 30)
        XCTAssertEqual(aces[0].penalty, 10, "An Ace left in hand costs 10")
    }

    func testThirteenCardRunKeepsBothAceOrientationsAndTheirValues() throws {
        let cards = Rank.allCases.enumerated().map { c($0.element, .hearts, $0.offset) }
        let options = MeldValidator.options(for: cards).filter { $0.kind == .run }
        XCTAssertEqual(Set(options.map(\.points)), [94], "Low or high, the Ace counts 10")
        XCTAssertTrue(options.contains { $0.runStart == 1 && $0.points == 94 })
        XCTAssertTrue(options.contains { $0.runStart == 2 && $0.points == 94 })
        for option in options {
            XCTAssertNoThrow(try MeldValidator.validate(option))
            let decoded = try JSONDecoder().decode(Meld.self, from: JSONEncoder().encode(option))
            XCTAssertEqual(decoded.points, option.points)
            XCTAssertEqual(decoded.runStart, option.runStart)
        }
    }

    func testFourteenCardRunMayHaveTwoPhysicalAcesAtOppositeEnds() throws {
        let deck = Deck.standard()
        let cards = deck.filter { $0.suit == .hearts && ($0.deckColor == .red || $0.rank == .ace) }
        XCTAssertEqual(cards.count, 14)
        let options = MeldValidator.options(for: cards).filter { $0.kind == .run }
        XCTAssertFalse(options.isEmpty)
        for meld in options {
            XCTAssertEqual(meld.points, 104)
            XCTAssertEqual(meld.slots.first?.face.rank, .ace)
            XCTAssertEqual(meld.slots.last?.face.rank, .ace)
            XCTAssertNotEqual(meld.slots.first?.card.id, meld.slots.last?.card.id)
            XCTAssertEqual(Set(meld.cards.map(\.id)).count, 14)
            XCTAssertNoThrow(try MeldValidator.validate(meld))
        }
    }


    func testFourteenCardAceToAceRunCanWinWithOneFinalDiscard() throws {
        let deck = Deck.standard()
        let cards = deck.filter { $0.suit == .hearts && ($0.deckColor == .red || $0.rank == .ace) }
        let spare = try XCTUnwrap(deck.first { $0.suit == .diamonds && $0.rank == .two })
        let meld = try run(cards)
        var game = Game(state: GameState(players: [Player(id: 0, name: "Winner", hand: cards + [spare]),
            Player(id: 1, name: "Closed", hand: [.joker(id: 105)])]))
        try game.submit(TurnPlan(actions: [.meld(meld)], discardCardID: spare.id, declaresHand: true))
        XCTAssertTrue(game.state.players[0].hand.isEmpty)
        XCTAssertEqual(game.state.phase, .finished)
        XCTAssertEqual(game.state.discard.last?.id, spare.id)
        // Complete from Ace to Ace, the run goes into the discard pile (under the final discard).
        XCTAssertTrue(game.state.table.isEmpty)
        XCTAssertTrue(cards.allSatisfy(game.state.discard.contains))
        XCTAssertEqual(game.state.result?.isPerfect, true)
        XCTAssertEqual(game.state.result?.scoreChanges, [0, 200])
    }

    func testDuplicateNaturalRankInsideLongRunIsStillIllegal() throws {
        let cards = Rank.allCases.enumerated().map { c($0.element, .hearts, $0.offset) } + [c(.two, .hearts, 52)]
        XCTAssertTrue(MeldValidator.options(for: cards).isEmpty)
        XCTAssertTrue(MeldValidator.options(for: [c(.king, .hearts, 1), c(.ace, .hearts, 2), c(.two, .hearts, 3)]).isEmpty)
    }

    func testForgedHighAceOrientationCannotInflateALowRun() throws {
        let cards = [c(.ace, .hearts, 1), c(.two, .hearts, 2), c(.three, .hearts, 3)]
        for start in [12, 0, -1, Int.min, Int.max] {
            let forged = Meld(kind: .run, slots: cards.map { MeldSlot(card: $0, face: $0.face!) }, runStart: start)
            XCTAssertThrowsError(try MeldValidator.validate(forged))
            XCTAssertEqual(forged.points, 0, "Invalid orientation metadata cannot inflate points or overflow")
        }
    }

    /// Table rule: an unopened player who takes the top discard must open that same turn, but the
    /// picked-up card itself does not have to be in the opening — it may stay in hand.
    func testUnopenedDiscardPickupNeedsAnOpeningButNotThePickedCard() throws {
        let kings = [c(.king, .spades, 1), c(.king, .hearts, 2), c(.king, .clubs, 3)]
        let diamonds = [c(.five, .diamonds, 4), c(.six, .diamonds, 5), c(.seven, .diamonds, 6), c(.eight, .diamonds, 7)]
        let hearts = [c(.ten, .hearts, 8), c(.jack, .hearts, 9)]
        let spare = c(.two, .clubs, 10), picked = c(.nine, .hearts, 11)
        let opponentRun = try run([c(.six, .hearts, 20), c(.seven, .hearts, 21), c(.eight, .hearts, 22)])
        var game = Game(state: GameState(players: [
            Player(id: 0, name: "Closed", hand: kings + diamonds + hearts + [spare]),
            Player(id: 1, name: "Open", hand: [c(.three, .clubs, 23)], isOpen: true, hasLaidCards: true)],
            discard: [picked], table: [opponentRun], phase: .draw))
        try game.draw(.discard)
        let opening: [TurnAction] = [.meld(try XCTUnwrap(MeldValidator.options(for: kings).first)), .meld(try run(diamonds))]
        // Not opening at all: rejected.
        XCTAssertThrowsError(try game.preview(TurnPlan(discardCardID: spare.id))) { error in
            XCTAssertEqual(error as? GameError, .discardMustOpen)
        }
        // 26 points is not an opening.
        XCTAssertThrowsError(try game.preview(TurnPlan(actions: [opening[1]], discardCardID: spare.id))) { error in
            XCTAssertEqual(error as? GameError, .openingRequired)
        }
        // The picked card still cannot be thrown straight back.
        XCTAssertThrowsError(try game.preview(TurnPlan(actions: opening, discardCardID: picked.id))) { error in
            XCTAssertEqual(error as? GameError, .discardPickupThrownBack)
        }
        // After the 56-point opening it may go on the opponent's run, or into a new meld.
        XCTAssertNoThrow(try game.preview(TurnPlan(actions: opening + [.add(cardIDs: [picked.id], to: opponentRun.id)], discardCardID: spare.id)))
        XCTAssertNoThrow(try game.preview(TurnPlan(actions: opening + [.meld(try run([picked] + hearts))], discardCardID: spare.id)))
        // Or it simply stays in hand: opening with the other cards is enough.
        try game.submit(TurnPlan(actions: opening, discardCardID: spare.id))
        XCTAssertTrue(game.state.players[0].isOpen)
        XCTAssertTrue(game.state.players[0].hand.contains(picked))
        XCTAssertEqual(game.state.currentPlayerIndex, 1)
    }

    func testDiscardPickupMayExtendAnOpeningMeldLaidThisTurn() throws {
        let diamonds = [c(.five, .diamonds, 1), c(.six, .diamonds, 2), c(.seven, .diamonds, 3)]
        let kings = [c(.king, .spades, 4), c(.king, .hearts, 5), c(.king, .clubs, 6)]
        let queens = [c(.queen, .spades, 7), c(.queen, .hearts, 8), c(.queen, .clubs, 9)]
        let spare = c(.two, .clubs, 10), extra = c(.four, .spades, 12), picked = c(.eight, .diamonds, 11)
        var game = Game(state: GameState(players: [
            Player(id: 0, name: "Closed", hand: diamonds + kings + queens + [spare, extra]),
            Player(id: 1, name: "Other", hand: [c(.three, .clubs, 23)])], discard: [picked], phase: .draw))
        try game.draw(.discard)
        let run = try run(diamonds)
        let actions: [TurnAction] = [.meld(run), .meld(try XCTUnwrap(MeldValidator.options(for: kings).first)),
                                     .meld(try XCTUnwrap(MeldValidator.options(for: queens).first)), .add(cardIDs: [picked.id], to: run.id)]
        try game.submit(TurnPlan(actions: actions, discardCardID: spare.id))
        XCTAssertTrue(game.state.players[0].isOpen)
        XCTAssertEqual(game.state.table.first { $0.id == run.id }?.cards.count, 4)
    }

    /// Reported: a Hand (Konkan) is laid without any Ta7shi. Adding to your own new melds in the
    /// finishing turn makes it an ordinary Win.
    func testOneTurnFinishWithTa7shiIsAWinNotAHand() throws {
        let hearts = [c(.seven, .hearts, 1), c(.eight, .hearts, 2), c(.nine, .hearts, 3)]
        let clubs = [c(.eight, .clubs, 4), c(.nine, .clubs, 5), c(.ten, .clubs, 6)]
        let kings = [c(.king, .spades, 7), c(.king, .hearts, 8), c(.king, .clubs, 9)]
        let diamonds = [c(.two, .diamonds, 10), c(.three, .diamonds, 11), c(.four, .diamonds, 12)]
        let tenHearts = c(.ten, .hearts, 13), fiveDiamonds = c(.five, .diamonds, 14), last = c(.queen, .spades, 15)
        let heartRun = try run(hearts), diamondRun = try run(diamonds)
        var game = Game(state: GameState(players: [
            Player(id: 0, name: "Winner", hand: hearts + clubs + kings + diamonds + [tenHearts, fiveDiamonds, last]),
            Player(id: 1, name: "Closed", hand: [c(.three, .clubs, 23)])]))
        try game.submit(TurnPlan(actions: [.meld(heartRun), .meld(try run(clubs)), .meld(try XCTUnwrap(MeldValidator.options(for: kings).first)),
                                           .meld(diamondRun), .add(cardIDs: [tenHearts.id], to: heartRun.id), .add(cardIDs: [fiveDiamonds.id], to: diamondRun.id)],
                                 discardCardID: last.id))
        XCTAssertEqual(game.state.result?.isPerfect, false, "Two cards went down as Ta7shi, so this is a Win")
        XCTAssertEqual(game.state.result?.scoreChanges, [0, 100])
    }

    /// Before opening you may add to a meld you laid this turn; the added card counts toward the 51.
    func testAddingToYourOwnNewMeldCountsTowardTheOpening() throws {
        let hearts = [c(.five, .hearts, 1), c(.six, .hearts, 2), c(.seven, .hearts, 3)]
        let kings = [c(.king, .clubs, 4), c(.king, .diamonds, 5), c(.king, .spades, 6)]
        let eight = c(.eight, .hearts, 7), spare = c(.two, .clubs, 8)
        var game = Game(state: GameState(players: [
            Player(id: 0, name: "Closed", hand: hearts + kings + [eight, spare, c(.four, .spades, 9)]),
            Player(id: 1, name: "Other", hand: [c(.three, .clubs, 23)])]))
        let heartRun = try run(hearts), kingSet = try XCTUnwrap(MeldValidator.options(for: kings).first)
        // 18 + 30 = 48 is not an opening.
        XCTAssertThrowsError(try game.preview(TurnPlan(actions: [.meld(heartRun), .meld(kingSet)], discardCardID: spare.id))) { error in
            XCTAssertEqual(error as? GameError, .openingRequired)
        }
        // Adding the 8♥ to the new run makes 56.
        try game.submit(TurnPlan(actions: [.meld(heartRun), .meld(kingSet), .add(cardIDs: [eight.id], to: heartRun.id)], discardCardID: spare.id))
        XCTAssertTrue(game.state.players[0].isOpen)
        XCTAssertEqual(game.state.table.first { $0.id == heartRun.id }?.cards.count, 4)
        // Someone else's meld still needs you to be open first.
        var other = Game(state: GameState(players: [
            Player(id: 0, name: "Closed", hand: [eight, spare, c(.four, .spades, 9)]),
            Player(id: 1, name: "Open", hand: [c(.three, .clubs, 23)], isOpen: true, hasLaidCards: true)], table: [heartRun]))
        XCTAssertThrowsError(try other.submit(TurnPlan(actions: [.add(cardIDs: [eight.id], to: heartRun.id)], discardCardID: spare.id)))
    }

    func testOpenPlayerMayStillAddTheDiscardPickupToATableMeld() throws {
        let picked = c(.nine, .hearts, 11), spare = c(.two, .clubs, 10)
        let tableRun = try run([c(.six, .hearts, 20), c(.seven, .hearts, 21), c(.eight, .hearts, 22)])
        var game = Game(state: GameState(players: [
            Player(id: 0, name: "Open", hand: [spare, c(.four, .spades, 12)], isOpen: true, hasLaidCards: true),
            Player(id: 1, name: "Other", hand: [c(.three, .clubs, 23)])], discard: [picked], table: [tableRun], phase: .draw))
        try game.draw(.discard)
        try game.submit(TurnPlan(actions: [.add(cardIDs: [picked.id], to: tableRun.id)], discardCardID: spare.id))
        XCTAssertEqual(game.state.table[0].cards.count, 4)
    }

    func testUnopenedLoserReceives100RegardlessOfCardsLeft() throws {
        let table = try run([c(.five, .hearts, 1), c(.six, .hearts, 2), c(.seven, .hearts, 3)])
        var game = Game(state: GameState(players: [Player(id: 0, name: "Winner", hand: [c(.eight, .hearts, 4), c(.two, .diamonds, 5)], isOpen: true, hasLaidCards: true), Player(id: 1, name: "Closed", hand: [c(.two, .clubs, 6)])], table: [table]))
        try game.submit(TurnPlan(actions: [.add(cardIDs: [4], to: table.id)], discardCardID: 5))
        XCTAssertEqual(game.state.result?.penalties, [0, 100])
        XCTAssertEqual(game.state.result?.scoreChanges, [0, 100])
    }

    func testRulebookFourPlayerPenaltyExample() throws {
        let table = try run([c(.five, .hearts, 1), c(.six, .hearts, 2), c(.seven, .hearts, 3)])
        var game = Game(state: GameState(players: [
            Player(id: 0, name: "Winner", hand: [c(.eight, .hearts, 4), c(.two, .diamonds, 5)], isOpen: true, hasLaidCards: true),
            Player(id: 1, name: "Open18", hand: [c(.eight, .diamonds, 6), c(.king, .clubs, 7)], isOpen: true),
            Player(id: 2, name: "Open14", hand: [c(.ace, .spades, 8), c(.three, .hearts, 9)], isOpen: true),
            Player(id: 3, name: "Closed100", hand: [c(.two, .clubs, 10)])], table: [table]))
        try game.submit(TurnPlan(actions: [.add(cardIDs: [4], to: table.id)], discardCardID: 5))
        XCTAssertEqual(game.state.result?.scoreChanges, [0, 18, 13, 100], "A♠ 10 + 3♥ 3 (the rulebook's 14 used Ace 11)")
    }
}
