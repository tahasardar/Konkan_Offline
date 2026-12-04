import XCTest
@testable import KonkanCore

final class RoundContractTests: XCTestCase {
    private let deck = Deck.standard()
    private func c(_ rank: Int, _ suit: Suit, blue: Bool = false) -> Card {
        deck.first { $0.rank?.rawValue == rank && $0.suit == suit && $0.deckColor == (blue ? .blue : .red) }!
    }
    private func run(_ ranks: ClosedRange<Int>, _ suit: Suit) -> [Card] { ranks.map { c($0, suit) } }
    private func meld(_ cards: [Card], kind: MeldKind = .run) throws -> Meld {
        try XCTUnwrap(MeldValidator.options(for: cards).first { $0.kind == kind })
    }
    private func position(_ hand: [Card], contract: RoundContract = .konkan(), progress: RoundProgress = RoundProgress(),
                          table: [Meld] = [], discard: [Card] = [], phase: TurnPhase = .action,
                          mixedLosers: Bool = false) -> Game {
        var used = Set((hand + discard + table.flatMap(\.cards)).map(\.id))
        let opponents: [Player]
        if mixedLosers {
            let closed = [Card.joker(id: 105)], opened = [c(8, .diamonds), c(13, .clubs)]
            opponents = [Player(id: 1, name: "Closed", hand: closed),
                         Player(id: 2, name: "Opened", hand: opened, isOpen: true, hasLaidCards: true)]
        } else {
            opponents = [Player(id: 1, name: "Opponent", hand: Array(deck.filter { !used.contains($0.id) }.prefix(2)))]
        }
        used.formUnion(opponents.flatMap(\.hand).map(\.id))
        return Game(state: GameState(players: [Player(id: 0, name: "Konkan", hand: hand, contract: contract, roundProgress: progress)] + opponents,
                                     stock: deck.filter { !used.contains($0.id) }, discard: discard, table: table, phase: phase))
    }
    private func snapshot(_ state: GameState) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        return try encoder.encode(state)
    }
    private func assertConserved(_ game: Game, file: StaticString = #filePath, line: UInt = #line) {
        let state = game.state
        let cards = state.players.flatMap(\.hand) + state.stock + state.discard + (state.table + state.finishedMelds).flatMap(\.cards)
        XCTAssertEqual(cards.count, 106, file: file, line: line)
        XCTAssertEqual(Set(cards.map(\.id)).count, 106, file: file, line: line)
    }
    private func opponentTurn(_ game: inout Game) throws {
        XCTAssertEqual(game.state.currentPlayerIndex, 1)
        try game.draw(.stock)
        try game.submit(TurnPlan(discardCardID: try XCTUnwrap(game.state.currentPlayer.hand.last).id))
        XCTAssertEqual(game.state.currentPlayerIndex, 0)
    }
    private func fails(_ expected: GameError, game: inout Game, _ plan: TurnPlan,
                       file: StaticString = #filePath, line: UInt = #line) throws {
        let before = try snapshot(game.state)
        XCTAssertThrowsError(try game.submit(plan), file: file, line: line) { XCTAssertEqual($0 as? GameError, expected, file: file, line: line) }
        XCTAssertEqual(try snapshot(game.state), before, file: file, line: line)
    }

    func testContractsAreInjectedWithoutChangingDealAndDefaultToStandard() throws {
        let plain = try Game(seed: 73)
        let injected = try Game(seed: 73, roundContracts: [.konkan(maxDiscardPickups: 3), .standard])
        XCTAssertEqual(plain.state.players.map(\.contract), [.standard, .standard])
        XCTAssertEqual(plain.state.players.map(\.hand), injected.state.players.map(\.hand))
        XCTAssertEqual(plain.state.stock, injected.state.stock)
        XCTAssertEqual(injected.state.players[0].contract.maxDiscardPickups, 3)
        XCTAssertEqual(injected.state.players.map(\.roundProgress), [RoundProgress(), RoundProgress()])
        XCTAssertThrowsError(try Game(roundContracts: [.konkan()]))
        XCTAssertThrowsError(try Game(roundContracts: [.konkan(maxDiscardPickups: -1), .standard]))
        XCTAssertThrowsError(try Game(roundContracts: [.konkan(ta7shiAllowance: 2), .standard]))
    }

    func testThreeDiscardPickupsPersistAcrossRealTurnsAndFourthDoesNotConsumeStock() throws {
        var game = position(run(1...13, .hearts) + [c(1, .hearts, blue: true)], contract: .konkan(maxDiscardPickups: 3), discard: [c(13, .spades)], phase: .draw)
        for count in 1...3 {
            let thrown = game.state.currentPlayer.hand[0]
            try game.draw(.discard)
            try game.submit(TurnPlan(discardCardID: thrown.id))
            XCTAssertEqual(game.state.players[0].roundProgress.discardPickups, count)
            XCTAssertFalse(game.state.players[0].isOpen)
            try opponentTurn(&game)
            assertConserved(game)
        }
        let before = try snapshot(game.state)
        XCTAssertThrowsError(try game.draw(.discard)) { XCTAssertEqual($0 as? GameError, .discardPickupLimit) }
        XCTAssertEqual(try snapshot(game.state), before)
        let stockTop = try XCTUnwrap(game.state.stock.last)
        try game.draw(.stock)
        XCTAssertEqual(game.state.currentPlayer.roundProgress.discardPickups, 3)
        XCTAssertTrue(game.state.currentPlayer.hand.contains(stockTop))
        assertConserved(game)
    }

    func testUnlimitedKonkanAllowsMoreThanThreePublicPickups() throws {
        var game = position(run(1...13, .hearts) + [c(1, .hearts, blue: true)], discard: [c(13, .spades)], phase: .draw)
        for count in 1...6 {
            let thrown = game.state.currentPlayer.hand[0]
            try game.draw(.discard); try game.submit(TurnPlan(discardCardID: thrown.id))
            XCTAssertEqual(game.state.players[0].roundProgress.discardPickups, count)
            try opponentTurn(&game)
        }
        assertConserved(game)
    }

    func testUndoPublicDrawRefundsPickupAndFailedThrowKeepsTheAcceptedDrawAtomic() throws {
        let pickup = c(13, .diamonds)
        var game = position([c(2, .clubs), c(9, .spades)], contract: .konkan(maxDiscardPickups: 3),
                            progress: RoundProgress(discardPickups: 2), discard: [pickup], phase: .draw)
        let before = try snapshot(game.state)
        try game.draw(.discard)
        XCTAssertEqual(game.state.currentPlayer.roundProgress.discardPickups, 3)
        try fails(.discardPickupThrownBack, game: &game, TurnPlan(discardCardID: pickup.id))
        try game.undoDraw()
        XCTAssertEqual(try snapshot(game.state), before)
        try game.draw(.discard)
        try game.submit(TurnPlan(discardCardID: c(2, .clubs).id))
        XCTAssertTrue(game.state.players[0].hand.contains(pickup))
        XCTAssertFalse(game.state.players[0].isOpen)
        XCTAssertEqual(game.state.players[0].roundProgress.discardPickups, 3)
    }

    func testEmptyDiscardDoesNotConsumePickupAllowance() throws {
        var game = position([c(2, .clubs), c(9, .spades)], contract: .konkan(maxDiscardPickups: 3), progress: RoundProgress(discardPickups: 2), phase: .draw)
        let before = try snapshot(game.state)
        XCTAssertThrowsError(try game.draw(.discard)) { XCTAssertEqual($0 as? GameError, .emptyPile) }
        XCTAssertEqual(try snapshot(game.state), before)
    }

    func testLayoutAcceptsTenPlusFourRunOrSetAndThirteenOnlyAfterOneTa7shi() throws {
        let ten = try meld(run(2...11, .hearts))
        let fourRun = try meld(run(5...8, .clubs))
        let fourSet = try meld(Suit.allCases.map { c(13, $0) }, kind: .set)
        let three = try meld(run(5...7, .clubs))
        XCTAssertTrue(KonkanLayout.isValid(melds: [ten, fourRun]))
        XCTAssertTrue(KonkanLayout.isValid(melds: [ten, fourSet]))
        XCTAssertFalse(KonkanLayout.isValid(melds: [ten, three]))
        XCTAssertTrue(KonkanLayout.isValid(melds: [ten, three], usedPreOpeningTa7shi: 1))
        XCTAssertFalse(KonkanLayout.isValid(melds: [ten, fourRun], usedPreOpeningTa7shi: 1))
        XCTAssertFalse(KonkanLayout.isValid(melds: [ten, three], usedPreOpeningTa7shi: 2))
        let dividedTen = try [meld(run(2...5, .hearts)), meld(run(6...8, .hearts)), meld(run(9...11, .hearts))]
        XCTAssertTrue(KonkanLayout.isValid(melds: dividedTen + [fourRun]))
    }

    func testLayoutRejectsSevenPlusSevenSingleLongRunAndRepeatedPhysicalCards() throws {
        XCTAssertFalse(KonkanLayout.isValid(melds: try [meld(run(2...8, .hearts)), meld(run(2...8, .clubs))]))
        let allHearts = run(1...13, .hearts) + [c(1, .hearts, blue: true)]
        XCTAssertFalse(KonkanLayout.isValid(melds: [try meld(allHearts)]))
        XCTAssertFalse(KonkanLayout.isValid(melds: try [meld(run(2...11, .hearts)), meld(run(5...8, .hearts))]))
    }

    func testLayoutRejectsOneAndTwoCardGroupsEvenWithFourteenTotalCards() throws {
        let ten = run(2...11, .hearts), four = try meld(run(5...8, .clubs))
        for smallCount in 1...2 {
            let small = Meld(kind: .run, slots: ten.prefix(smallCount).map { MeldSlot(card: $0, face: $0.face!) })
            let rest = try meld(Array(ten.dropFirst(smallCount)))
            XCTAssertFalse(KonkanLayout.isValid(melds: [small, rest, four]))
        }
    }

    func testPartialNewMeldMayBePreviewedButCannotBeCommitted() throws {
        let ten = try meld(run(2...11, .hearts)), four = run(5...8, .clubs), spare = c(2, .spades)
        var game = position(ten.cards + four + [spare])
        let before = try snapshot(game.state)
        let draft = try game.preview(actions: [.meld(ten)])
        XCTAssertEqual(draft.players[0].hand.count, 5)
        XCTAssertTrue(draft.players[0].isOpen)
        XCTAssertEqual(try snapshot(game.state), before)
        try fails(.konkanRequiresFinish, game: &game, TurnPlan(actions: [.meld(ten)], discardCardID: spare.id))
    }

    func testWrongCompleteLayoutIsRejectedWithoutMovingAnyCards() throws {
        let groups = try [meld(run(2...8, .hearts)), meld(run(2...8, .clubs))], spare = c(2, .spades)
        var game = position(groups.flatMap(\.cards) + [spare])
        try fails(.invalidKonkanLayout, game: &game, TurnPlan(actions: groups.map(TurnAction.meld), discardCardID: spare.id))
    }

    func testCompleteLayoutStillNeedsOpeningFiftyOneAndFinalDiscard() throws {
        let groups = try [false, true].flatMap { blue in
            [try meld(Suit.allCases.map { c(2, $0, blue: blue) }, kind: .set),
             try meld([Suit.hearts, .clubs, .spades].map { c(3, $0, blue: blue) }, kind: .set)]
        }
        XCTAssertTrue(KonkanLayout.isValid(melds: groups))
        XCTAssertEqual(groups.reduce(0) { $0 + $1.points }, 34)
        let spare = c(13, .diamonds)
        var low = position(groups.flatMap(\.cards) + [spare])
        try fails(.openingRequired, game: &low, TurnPlan(actions: groups.map(TurnAction.meld), discardCardID: spare.id))
        let valid = try [meld(run(2...11, .hearts)), meld(run(5...8, .clubs))]
        var noDiscard = position(valid.flatMap(\.cards))
        try fails(.leaveOneToDiscard, game: &noDiscard, TurnPlan(actions: valid.map(TurnAction.meld), discardCardID: valid[0].cards[0].id))
    }

    func testOnePreOpeningTa7shiCanCommitButSecondAndBatchAddsAreAtomicFailures() throws {
        let existing = try meld(run(5...7, .diamonds)), eight = c(8, .diamonds), nine = c(9, .diamonds), spare = c(2, .clubs)
        var game = position([eight, nine, spare, c(3, .spades)], table: [existing])
        try fails(.konkanTa7shiUnavailable, game: &game, TurnPlan(actions: [.add(cardIDs: [eight.id, nine.id], to: existing.id)], discardCardID: spare.id))
        try fails(.konkanTa7shiUnavailable, game: &game, TurnPlan(actions: [.add(cardIDs: [eight.id], to: existing.id), .add(cardIDs: [nine.id], to: existing.id)], discardCardID: spare.id))
        try game.submit(TurnPlan(actions: [.add(cardIDs: [eight.id], to: existing.id)], discardCardID: spare.id))
        XCTAssertFalse(game.state.players[0].isOpen)
        XCTAssertEqual(game.state.players[0].roundProgress.usedPreOpeningTa7shi, 1)
        XCTAssertEqual(game.state.table[0].cards.count, 4)
        try opponentTurn(&game); try game.draw(.stock)
        try fails(.konkanTa7shiUnavailable, game: &game, TurnPlan(actions: [.add(cardIDs: [nine.id], to: existing.id)], discardCardID: c(3, .spades).id))
        assertConserved(game)
    }

    func testZeroAllowanceAndNewlyStagedMeldAreNotEligibleForEarlyTa7shi() throws {
        let existing = try meld(run(5...7, .diamonds)), eight = c(8, .diamonds), spare = c(2, .spades)
        var disabled = position([eight, spare, c(3, .clubs)], contract: .konkan(ta7shiAllowance: 0), table: [existing])
        try fails(.konkanTa7shiUnavailable, game: &disabled, TurnPlan(actions: [.add(cardIDs: [eight.id], to: existing.id)], discardCardID: spare.id))
        let fresh = try meld(run(2...4, .hearts))
        var newTarget = position(fresh.cards + [c(5, .hearts), spare])
        try fails(.konkanTa7shiUnavailable, game: &newTarget, TurnPlan(actions: [.meld(fresh), .add(cardIDs: [c(5, .hearts).id], to: fresh.id)], discardCardID: spare.id))
    }

    func testFailedInvalidAddDoesNotSpendTheOneCardAllowance() throws {
        let existing = try meld(run(5...7, .diamonds)), wrong = c(10, .diamonds), eight = c(8, .diamonds), spare = c(2, .spades)
        var game = position([wrong, eight, spare], table: [existing])
        let before = try snapshot(game.state)
        XCTAssertThrowsError(try game.submit(TurnPlan(actions: [.add(cardIDs: [wrong.id], to: existing.id)], discardCardID: spare.id)))
        XCTAssertEqual(try snapshot(game.state), before)
        try game.submit(TurnPlan(actions: [.add(cardIDs: [eight.id], to: existing.id)], discardCardID: spare.id))
        XCTAssertEqual(game.state.players[0].roundProgress.usedPreOpeningTa7shi, 1)
    }

    func testJokerSwapCannotBeUsedAsTheAllowedKonkanTa7shi() throws {
        let joker = Card.joker(id: 104)
        let target = Meld(kind: .run, slots: [MeldSlot(card: c(5, .diamonds), face: c(5, .diamonds).face!),
                                            MeldSlot(card: joker, face: c(6, .diamonds).face!),
                                            MeldSlot(card: c(7, .diamonds), face: c(7, .diamonds).face!)])
        let spare = c(2, .spades)
        var game = position([c(6, .diamonds), spare, c(3, .clubs)], table: [target])
        try fails(.konkanTa7shiUnavailable, game: &game, TurnPlan(actions: [.swap(cardID: c(6, .diamonds).id, meldID: target.id, jokerID: joker.id)], discardCardID: spare.id))
    }

    func testThirteenCardKonkanAfterAnEarlierTurnAddIsNotALegacyPerfectWin() throws {
        let groups = try [meld(run(2...11, .hearts)), meld(run(5...7, .clubs))]
        let existing = try meld(run(5...7, .diamonds)), early = c(8, .diamonds), spare = c(2, .spades)
        var game = position(groups.flatMap(\.cards) + [early, spare], table: [existing])
        try game.submit(TurnPlan(actions: [.add(cardIDs: [early.id], to: existing.id)], discardCardID: spare.id))
        XCTAssertEqual(game.state.players[0].hand.count, 13)
        try opponentTurn(&game); try game.draw(.stock)
        let last = try XCTUnwrap(game.state.currentPlayer.hand.last)
        try game.submit(TurnPlan(actions: groups.map(TurnAction.meld), discardCardID: last.id, declaresHand: true))
        let result = try XCTUnwrap(game.state.result)
        XCTAssertTrue(result.isKonkan); XCTAssertFalse(result.isPerfect)
        XCTAssertEqual(result.penalties, [0, 100])
        XCTAssertEqual(game.state.players[0].roundProgress.usedPreOpeningTa7shi, 1)
        XCTAssertEqual(game.state.discard.last, last)
        assertConserved(game)
    }

    func testFinishingTa7shiCanComeBeforeOrAfterTheNewMelds() throws {
        let groups = try [meld(run(2...11, .hearts)), meld(run(5...7, .clubs))]
        let existing = try meld(run(5...7, .diamonds)), early = c(8, .diamonds), spare = c(2, .spades)
        let add = TurnAction.add(cardIDs: [early.id], to: existing.id), lays = groups.map(TurnAction.meld)
        for actions in [[add] + lays, lays + [add]] {
            var game = position(groups.flatMap(\.cards) + [early, spare], table: [existing])
            try game.submit(TurnPlan(actions: actions, discardCardID: spare.id, declaresHand: true))
            XCTAssertTrue(try XCTUnwrap(game.state.result).isKonkan)
            XCTAssertFalse(try XCTUnwrap(game.state.result).isPerfect)
            XCTAssertEqual(game.state.result?.penalties, [0, 100])
            assertConserved(game)
        }
    }

    func testFourteenCardContractFinishDoesNotChangeLegacyPerfectBonusRules() throws {
        let groups = try [meld(run(2...11, .hearts)), meld(run(5...8, .clubs))], spare = c(2, .spades)
        for declares in [false, true] {
            var game = position(groups.flatMap(\.cards) + [spare], mixedLosers: true)
            try game.submit(TurnPlan(actions: groups.map(TurnAction.meld), discardCardID: spare.id, declaresHand: declares))
            XCTAssertEqual(game.state.phase, .finished)
            XCTAssertTrue(try XCTUnwrap(game.state.result).isKonkan)
            XCTAssertEqual(game.state.result?.isPerfect, declares)
            XCTAssertEqual(game.state.result?.penalties, [0, declares ? 200 : 100, 18])
            assertConserved(game)
        }
    }

    func testStandardPlayersStillMayOpenPartiallyAndFinishWithOtherLayouts() throws {
        let ten = try meld(run(2...11, .hearts)), spare = c(2, .spades)
        var opening = position(ten.cards + run(5...8, .clubs) + [spare], contract: .standard)
        try opening.submit(TurnPlan(actions: [.meld(ten)], discardCardID: spare.id))
        XCTAssertTrue(opening.state.players[0].isOpen)
        XCTAssertNil(opening.state.result)
        let groups = try [meld(run(2...8, .hearts)), meld(run(2...8, .clubs))]
        var finish = position(groups.flatMap(\.cards) + [spare], contract: .standard)
        try finish.submit(TurnPlan(actions: groups.map(TurnAction.meld), discardCardID: spare.id, declaresHand: true))
        XCTAssertTrue(try XCTUnwrap(finish.state.result).isPerfect)
        XCTAssertFalse(try XCTUnwrap(finish.state.result).isKonkan)
        var closedPickup = position([c(2, .clubs), c(9, .spades)], contract: .standard, discard: [c(13, .diamonds)], phase: .draw)
        try closedPickup.draw(.discard)
        try fails(.discardMustOpen, game: &closedPickup, TurnPlan(discardCardID: c(2, .clubs).id))
    }
    func testDeclarationBindsBeforeDrawAndSurvivesUndoWithoutChangingCards() throws {
        var game = position([c(2, .clubs), c(9, .spades)], contract: .standard, discard: [c(13, .diamonds)], phase: .draw)
        let hand = game.state.currentPlayer.hand, stock = game.state.stock, discard = game.state.discard
        try game.declareKonkan(playerID: 0, maxDiscardPickups: 3)
        XCTAssertEqual(game.state.currentPlayer.contract, .konkan(maxDiscardPickups: 3))
        XCTAssertEqual(game.state.currentPlayer.hand, hand); XCTAssertEqual(game.state.stock, stock); XCTAssertEqual(game.state.discard, discard)
        let bound = try snapshot(game.state)
        XCTAssertThrowsError(try game.declareKonkan(playerID: 0)) { XCTAssertEqual($0 as? GameError, .invalidKonkanDeclaration) }
        XCTAssertEqual(try snapshot(game.state), bound)
        try game.draw(.discard); try game.undoDraw()
        XCTAssertEqual(try snapshot(game.state), bound)
    }

    func testStarterMayDeclareBeforeItsMandatoryFirstDiscard() throws {
        var game = try Game(seed: 8)
        try game.declareKonkan(playerID: 0)
        XCTAssertTrue(game.state.mustDiscardToStart)
        XCTAssertEqual(game.state.currentPlayer.hand.count, 15)
        try game.submit(TurnPlan(discardCardID: game.state.currentPlayer.hand[0].id))
        XCTAssertTrue(game.state.players[0].contract.requiresKonkan)
        XCTAssertFalse(game.state.mustDiscardToStart)
        XCTAssertEqual(game.state.currentPlayerIndex, 1)
    }

    func testLateOutOfTurnOrPreviouslyOpenedDeclarationsAreRejectedAtomically() throws {
        let base = position([c(2, .clubs), c(9, .spades)], contract: .standard, phase: .draw)
        var wrongSeat = base
        let before = try snapshot(wrongSeat.state)
        XCTAssertThrowsError(try wrongSeat.declareKonkan(playerID: 1)) { XCTAssertEqual($0 as? GameError, .invalidKonkanDeclaration) }
        XCTAssertEqual(try snapshot(wrongSeat.state), before)
        var afterStock = base; try afterStock.draw(.stock)
        let drawn = try snapshot(afterStock.state)
        XCTAssertThrowsError(try afterStock.declareKonkan(playerID: 0)) { XCTAssertEqual($0 as? GameError, .invalidKonkanDeclaration) }
        XCTAssertEqual(try snapshot(afterStock.state), drawn)
        for flag in 0...3 {
            var state = base.state
            if flag == 0 { state.players[0].isOpen = true }
            if flag == 1 { state.players[0].hasLaidCards = true }
            if flag == 2 { state.players[0].roundProgress.usedPreOpeningTa7shi = 1 }
            if flag == 3 { state.phase = .finished }
            var game = Game(state: state); let original = try snapshot(game.state)
            XCTAssertThrowsError(try game.declareKonkan(playerID: 0)) { XCTAssertEqual($0 as? GameError, .invalidKonkanDeclaration) }
            XCTAssertEqual(try snapshot(game.state), original)
        }
    }

    func testContractAdvisorFindsTenPlusFourInsteadOfInvalidSingleFourteenRun() throws {
        let hearts = run(1...13, .hearts) + [c(1, .hearts, blue: true)], spare = c(2, .spades)
        let game = position(hearts + [spare])
        let plan = try XCTUnwrap(GameAdvisor.handPlan(for: game))
        let next = try game.preview(plan)
        XCTAssertTrue(try XCTUnwrap(next.result).isKonkan)
        let groups = plan.actions.compactMap { action -> Meld? in if case .meld(let value) = action { value } else { nil } }
        XCTAssertTrue(KonkanLayout.isValid(melds: groups))
        XCTAssertGreaterThan(groups.count, 1)
    }

    func testAllAdvisorLevelsFallbackLegallyWithoutCommittingPartialKonkanMelds() throws {
        let game = position(run(2...11, .hearts) + [c(2, .spades), c(9, .diamonds)])
        XCTAssertNil(GameAdvisor.handPlan(for: game))
        let before = try snapshot(game.state)
        for level in Difficulty.allCases {
            let plan = try XCTUnwrap(GameAdvisor.plan(for: game, difficulty: level))
            let next = try game.preview(plan)
            XCTAssertNil(next.result)
            XCTAssertFalse(plan.actions.contains { if case .meld = $0 { return true }; return false })
            XCTAssertEqual(next.players[0].hand.count, game.state.players[0].hand.count - 1)
        }
        XCTAssertEqual(try snapshot(game.state), before)
    }

    func testAdvisorPreservesAnAlreadyCompletePrefixAndFindsFinishAfterEarlyAdd() throws {
        let fourGroups = try [meld(run(2...11, .hearts)), meld(run(5...8, .clubs))], spare = c(2, .spades)
        let complete = position(fourGroups.flatMap(\.cards) + [spare])
        let prefix = fourGroups.map(TurnAction.meld)
        let ready = try XCTUnwrap(GameAdvisor.handPlan(for: complete, actions: prefix))
        XCTAssertEqual(ready.actions, prefix)
        XCTAssertTrue(try XCTUnwrap(complete.preview(ready).result).isKonkan)
        let threeGroups = try [meld(run(2...11, .hearts)), meld(run(5...7, .clubs))]
        let existing = try meld(run(5...7, .diamonds)), early = c(8, .diamonds)
        let game = position(threeGroups.flatMap(\.cards) + [early, spare], table: [existing])
        let add = TurnAction.add(cardIDs: [early.id], to: existing.id)
        let finish = try XCTUnwrap(GameAdvisor.handPlan(for: game, actions: [add]))
        XCTAssertEqual(finish.actions.first, add)
        XCTAssertTrue(try XCTUnwrap(game.preview(finish).result).isKonkan)
        for level in Difficulty.allCases {
            let planned = try XCTUnwrap(GameAdvisor.plan(for: game, difficulty: level))
            XCTAssertTrue(try XCTUnwrap(game.preview(planned).result).isKonkan)
        }
    }

    func testAdvisorDeclinesPublicPickupWhenContractLimitIsSpent() throws {
        let game = position(run(2...10, .hearts) + [c(2, .spades), c(9, .diamonds)], contract: .konkan(maxDiscardPickups: 3),
                            progress: RoundProgress(discardPickups: 3), discard: [c(11, .hearts)], phase: .draw)
        for level in Difficulty.allCases { XCTAssertFalse(GameAdvisor.drawsDiscard(in: game, difficulty: level)) }
        XCTAssertFalse(GameAdvisor.prefersDiscard(in: game))
    }

    func testUndoCannotReopenDeclarationWindowButNextTurnCan() throws {
        var game = position([c(2, .clubs), c(9, .spades)], contract: .standard, discard: [c(13, .diamonds)], phase: .draw)
        try game.draw(.discard); try game.undoDraw()
        let before = try snapshot(game.state)
        var copy = game
        XCTAssertThrowsError(try copy.declareKonkan(playerID: 0)) { XCTAssertEqual($0 as? GameError, .invalidKonkanDeclaration) }
        XCTAssertEqual(try snapshot(copy.state), before)
        try game.draw(.stock); try game.submit(TurnPlan(discardCardID: c(2, .clubs).id))
        try opponentTurn(&game)
        try game.declareKonkan(playerID: 0, maxDiscardPickups: 3)
        XCTAssertTrue(game.state.currentPlayer.contract.requiresKonkan)
    }

    func testNewKonkanFourCardSetStaysFaceUpWithOnlyTheFinalCardDiscarded() throws {
        let groups = try [meld(run(2...11, .hearts)), meld(Suit.allCases.map { c(12, $0) }, kind: .set)], spare = c(2, .spades)
        var game = position(groups.flatMap(\.cards) + [spare])
        try game.submit(TurnPlan(actions: groups.map(TurnAction.meld), discardCardID: spare.id, declaresHand: true))
        XCTAssertTrue(try XCTUnwrap(game.state.result).isKonkan)
        XCTAssertEqual(game.state.table.count, 2)
        XCTAssertTrue(game.state.table.contains { $0.kind == .set && $0.cards.count == 4 })
        XCTAssertEqual(game.state.discard, [spare])
        assertConserved(game)
    }

    func testKonkanEarlyAddStillCollectsAnExistingNormalSetWhenItCompletes() throws {
        let queens = [c(12, .hearts), c(12, .clubs), c(12, .spades)]
        var existing = try meld(queens, kind: .set); existing.ownerIndex = 1
        let fourth = c(12, .diamonds), spare = c(2, .spades)
        var game = position([fourth, spare, c(9, .diamonds)], table: [existing])
        try game.submit(TurnPlan(actions: [.add(cardIDs: [fourth.id], to: existing.id)], discardCardID: spare.id))
        XCTAssertTrue(game.state.table.isEmpty)
        XCTAssertEqual(Set(game.state.discard.dropLast().map(\.id)), Set((queens + [fourth]).map(\.id)))
        XCTAssertEqual(game.state.discard.last, spare)
        XCTAssertEqual(game.state.players[0].roundProgress.usedPreOpeningTa7shi, 1)
        assertConserved(game)
    }

}
