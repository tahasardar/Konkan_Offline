import XCTest
@testable import KonkanCore

final class KonkanCoreTests: XCTestCase {
    private func card(_ rank: Rank, _ suit: Suit, _ id: Int) -> Card {
        Card(id: id, rank: rank, suit: suit)
    }

    private func naturalMeld(_ cards: [Card], kind: MeldKind = .run, owner: Int = 0) throws -> Meld {
        var meld = try XCTUnwrap(MeldValidator.options(for: cards).first { $0.kind == kind })
        meld.ownerIndex = owner
        return meld
    }

    private func fixture(hand: [Card], isOpen: Bool = false, hasLaidCards: Bool = false,
                         table: [Meld] = [], stock: [Card] = [], discard: [Card] = [],
                         phase: TurnPhase = .action, drawnDiscardID: Int? = nil,
                         opponentHand: [Card]? = nil, opponentIsOpen: Bool = false) -> Game {
        Game(state: GameState(
            players: [Player(id: 0, name: "You", hand: hand, isOpen: isOpen, hasLaidCards: hasLaidCards),
                      Player(id: 1, name: "Computer", hand: opponentHand ?? [card(.king, .diamonds, 100)], isOpen: opponentIsOpen)],
            stock: stock, discard: discard, table: table, phase: phase, drawnDiscardID: drawnDiscardID))
    }

    private func openingHand() -> (hand: [Card], melds: [Meld], discard: Card) {
        let first = [card(.seven, .hearts, 1), card(.eight, .hearts, 2), card(.nine, .hearts, 3)]
        let second = [card(.eight, .clubs, 4), card(.nine, .clubs, 5), card(.ten, .clubs, 6)]
        let discard = card(.two, .spades, 7)
        return (first + second + [discard, card(.four, .diamonds, 8)],
                [try! naturalMeld(first), try! naturalMeld(second)], discard)
    }


    func testEachNaturalFaceHasOneRedDeckAndOneBlueDeckCopy() throws {
        let cards = Deck.standard()
        for suit in Suit.allCases {
            for rank in Rank.allCases {
                let copies = cards.filter { $0.suit == suit && $0.rank == rank }
                XCTAssertEqual(copies.count, 2)
                XCTAssertEqual(copies.filter { $0.deckColor == .red }.count, 1)
                XCTAssertEqual(copies.filter { $0.deckColor == .blue }.count, 1)
                XCTAssertNotEqual(copies[0], copies[1], "Matching faces from different decks are distinct physical cards")
                XCTAssertEqual(copies[0].face, copies[1].face)
                XCTAssertEqual(copies[0].penalty, copies[1].penalty)
            }
        }
    }

    func testEachDeckColorContains52NaturalsAndOneJoker() throws {
        let cards = Deck.standard()
        for color in [DeckColor.red, .blue] {
            let pack = cards.filter { $0.deckColor == color }
            XCTAssertEqual(pack.count, 53)
            XCTAssertEqual(pack.filter { !$0.isJoker }.count, 52)
            XCTAssertEqual(pack.filter(\.isJoker).count, 1)
            for suit in Suit.allCases {
                XCTAssertEqual(Set(pack.filter { $0.suit == suit }.compactMap(\.rank)), Set(Rank.allCases))
            }
        }
        XCTAssertEqual(cards.first { $0.id == 104 }?.deckColor, .red)
        XCTAssertEqual(cards.first { $0.id == 105 }?.deckColor, .blue)
    }

    func testDeckColorIsIndependentOfRedAndBlackSuitInk() throws {
        let cards = Deck.standard()
        let redSpade = try XCTUnwrap(cards.first { $0.suit == .spades && $0.deckColor == .red })
        let blueHeart = try XCTUnwrap(cards.first { $0.suit == .hearts && $0.deckColor == .blue })
        XCTAssertFalse(try XCTUnwrap(redSpade.suit).isRed)
        XCTAssertTrue(try XCTUnwrap(blueHeart.suit).isRed)
    }

    func testDeckColorIdentityAndScoringSurviveCodableRoundTrip() throws {
        let originals = Deck.shuffled(seed: 106)
        let restored = try JSONDecoder().decode([Card].self, from: JSONEncoder().encode(originals))
        XCTAssertEqual(restored, originals)
        XCTAssertEqual(restored.map(\.deckColor), originals.map(\.deckColor))
        XCTAssertEqual(restored.map(\.face), originals.map(\.face))
        XCTAssertEqual(restored.map(\.penalty), originals.map(\.penalty))
        XCTAssertEqual(restored.reduce(0) { $0 + $1.penalty }, 756, "Eight Aces at 10 each; the two Jokers at 2 each")
        XCTAssertEqual(restored.filter(\.isJoker).map(\.penalty), [2, 2], "A Joker left in hand counts 2")
    }

    func testDeckColorsDoNotChangeMeldLegalityOrPoints() throws {
        let deck = Deck.standard()
        func face(_ rank: Rank, _ suit: Suit, _ color: DeckColor) throws -> Card {
            try XCTUnwrap(deck.first { $0.rank == rank && $0.suit == suit && $0.deckColor == color })
        }
        let mixedRun = try [face(.five, .hearts, .red), face(.six, .hearts, .blue), face(.seven, .hearts, .red)]
        XCTAssertEqual(try naturalMeld(mixedRun).points, 18)
        let duplicateSuitSet = try [face(.seven, .hearts, .red), face(.seven, .hearts, .blue), face(.seven, .clubs, .red)]
        XCTAssertTrue(MeldValidator.options(for: duplicateSuitSet).isEmpty, "Different deck colors cannot legalize duplicate suits in a set")
        let mixedSet = try [face(.king, .hearts, .red), face(.king, .clubs, .blue), face(.king, .spades, .red)]
        XCTAssertEqual(try naturalMeld(mixedSet, kind: .set).points, 30)
    }

    func testDefaultDealUsesTwoPlayersAndStarterHasFifteen() throws {
        let game = try Game(seed: 51)
        XCTAssertEqual(game.state.players.count, 2)
        XCTAssertEqual(game.state.players.map { $0.hand.count }, [15, 14])
        XCTAssertEqual(game.state.stock.count, 77)
        XCTAssertEqual(game.state.discard.count, 0)
        XCTAssertTrue(game.state.mustDiscardToStart)
        XCTAssertEqual(game.state.phase, .action)
        XCTAssertEqual(game.state.currentPlayerIndex, 0)
    }

    func testDeckHas106DistinctPhysicalCardsAndTwoOfEveryNaturalFace() throws {
        let state = try Game(seed: 1).state
        let cards = state.players.flatMap(\.hand) + state.stock + state.discard
        XCTAssertEqual(cards.count, 106)
        XCTAssertEqual(Set(cards.map(\.id)).count, 106)
        XCTAssertEqual(cards.filter(\.isJoker).count, 2)
        for suit in Suit.allCases {
            for rank in Rank.allCases {
                XCTAssertEqual(cards.filter { $0.suit == suit && $0.rank == rank }.count, 2)
            }
        }
    }

    func testSetupSupportsTwoThreeAndFourPlayersAndRotatedStarter() throws {
        for count in 2...4 {
            let game = try Game(playerNames: (0..<count).map { "P\($0)" }, seed: 7, startingPlayer: count - 1)
            XCTAssertEqual(game.state.currentPlayerIndex, count - 1)
            XCTAssertEqual(game.state.players.map { $0.hand.count }, (0..<count).map { $0 == count - 1 ? 15 : 14 })
            XCTAssertEqual(game.state.stock.count, 106 - count * 14 - 1)
        }
        XCTAssertThrowsError(try Game(playerNames: ["Only one"]))
        XCTAssertThrowsError(try Game(playerNames: ["A", "B", "C", "D", "E"]))
    }

    func testSeedProducesRepeatableShuffle() throws {
        let first = try Game(seed: 42).state
        let second = try Game(seed: 42).state
        XCTAssertEqual(first.stock.map(\.id), second.stock.map(\.id))
        XCTAssertEqual(first.players[0].hand.map(\.id), second.players[0].hand.map(\.id))
        XCTAssertNotEqual(first.stock.map(\.id), try Game(seed: 43).state.stock.map(\.id))
    }

    func testStarterCannotDrawAgainAndDiscardAdvancesToDrawPhase() throws {
        var game = try Game(seed: 1)
        XCTAssertThrowsError(try game.draw(.stock))
        try game.submit(TurnPlan(discardCardID: game.state.players[0].hand[0].id))
        XCTAssertEqual(game.state.currentPlayerIndex, 1)
        XCTAssertEqual(game.state.phase, .draw)
        XCTAssertEqual(game.state.players[0].hand.count, 14)
        XCTAssertThrowsError(try game.submit(TurnPlan(discardCardID: game.state.players[1].hand[0].id)))
        try game.draw(.stock)
        XCTAssertEqual(game.state.players[1].hand.count, 15)
        XCTAssertEqual(game.state.phase, .action)
        XCTAssertThrowsError(try game.draw(.stock))
    }

    func testUndoDiscardDrawRestoresDiscardAndTurnPhase() throws {
        var game = fixture(hand: [card(.two, .hearts, 1)], discard: [card(.three, .hearts, 2)], phase: .draw)
        try game.draw(.discard)
        XCTAssertEqual(game.state.players[0].hand.count, 2)
        try game.undoDraw()
        XCTAssertEqual(game.state.players[0].hand.map(\.id), [1])
        XCTAssertEqual(game.state.discard.map(\.id), [2])
        XCTAssertEqual(game.state.phase, .draw)
    }

    func testEmptyStockCannotRecycleTheOnlyTopDiscard() throws {
        var game = fixture(hand: [card(.two, .hearts, 1)], discard: [card(.five, .clubs, 2)], phase: .draw)
        XCTAssertThrowsError(try game.draw(.stock))
        XCTAssertEqual(game.state.discard.count, 1)
        XCTAssertEqual(game.state.phase, .draw)
    }

    func testSetsRequireThreeOrFourDifferentSuits() throws {
        let valid = [card(.seven, .hearts, 1), card(.seven, .clubs, 2), card(.seven, .spades, 3)]
        XCTAssertEqual(try naturalMeld(valid, kind: .set).points, 21)
        XCTAssertNoThrow(try naturalMeld(valid + [card(.seven, .diamonds, 4)], kind: .set))
        XCTAssertTrue(MeldValidator.options(for: Array(valid.prefix(2))).isEmpty)
        XCTAssertTrue(MeldValidator.options(for: valid + [card(.seven, .hearts, 5)]).isEmpty)
        XCTAssertTrue(MeldValidator.options(for: [valid[0], card(.seven, .hearts, 5), valid[1]]).isEmpty)
    }

    func testRunsRequireSameSuitConsecutiveRanksWithoutDuplicateRank() throws {
        let valid = [card(.five, .hearts, 1), card(.six, .hearts, 2), card(.seven, .hearts, 3)]
        XCTAssertEqual(try naturalMeld(valid).points, 18)
        XCTAssertTrue(MeldValidator.options(for: [valid[0], valid[1], card(.seven, .clubs, 4)]).isEmpty)
        XCTAssertTrue(MeldValidator.options(for: [valid[0], valid[1], card(.eight, .hearts, 4)]).isEmpty)
        XCTAssertTrue(MeldValidator.options(for: [valid[0], valid[1], card(.six, .hearts, 4)]).isEmpty)
    }

    func testAceMayBeLowOrHighButNeverWrap() throws {
        let low = [card(.ace, .hearts, 1), card(.two, .hearts, 2), card(.three, .hearts, 3)]
        let high = [card(.queen, .hearts, 4), card(.king, .hearts, 5), low[0]]
        XCTAssertEqual(try naturalMeld(low).points, 15, "Table rule: the Ace counts 10, also in A–2–3")
        XCTAssertEqual(try naturalMeld(high).points, 30)
        XCTAssertTrue(MeldValidator.options(for: [high[1], low[0], low[1]]).isEmpty)
    }

    func testWildcardsScoreAsReplacedCardIncludingAce() throws {
        let joker = Card.joker(id: 3)
        let options = MeldValidator.options(for: [card(.two, .hearts, 1), card(.three, .hearts, 2), joker])
        XCTAssertTrue(options.contains { $0.points == 15 && $0.slots.contains { $0.card.id == 3 && $0.face.rank == .ace } })
        XCTAssertTrue(options.contains { $0.points == 9 && $0.slots.contains { $0.card.id == 3 && $0.face.rank == .four } })
        let set = try naturalMeld([card(.king, .hearts, 1), card(.king, .clubs, 2), joker], kind: .set)
        XCTAssertEqual(set.points, 30)
    }

    func testExplicitJokerAssignmentCannotMaskAnInvalidNaturalCard() throws {
        let invalid = Meld(kind: .run, slots: [
            MeldSlot(card: card(.two, .hearts, 1), face: CardFace(rank: .two, suit: .hearts)),
            MeldSlot(card: card(.three, .clubs, 2), face: CardFace(rank: .three, suit: .hearts)),
            MeldSlot(card: Card.joker(id: 3), face: CardFace(rank: .four, suit: .hearts))])
        XCTAssertThrowsError(try MeldValidator.validate(invalid))
    }

    func testSamePhysicalCardCannotAppearTwiceInAMeld() throws {
        let c = card(.seven, .hearts, 1)
        XCTAssertTrue(MeldValidator.options(for: [c, c, Card.joker(id: 2)]).isEmpty)
    }

    func testInitialOpeningMayCombineMeldsToExactly51() throws {
        let opening = openingHand()
        XCTAssertEqual(opening.melds.reduce(0) { $0 + $1.points }, 51)
        var game = fixture(hand: opening.hand)
        try game.submit(TurnPlan(actions: opening.melds.map(TurnAction.meld), discardCardID: opening.discard.id))
        XCTAssertTrue(game.state.players[0].isOpen)
        XCTAssertTrue(game.state.players[0].hasLaidCards)
        XCTAssertEqual(game.state.table.count, 2)
        XCTAssertEqual(game.state.players[0].hand.count, 1)
    }

    func testUnder51OpeningFailsAtomically() throws {
        let cards = [card(.six, .hearts, 1), card(.seven, .hearts, 2), card(.eight, .hearts, 3), card(.two, .clubs, 4)]
        var game = fixture(hand: cards)
        let ids = game.state.players[0].hand.map(\.id)
        XCTAssertThrowsError(try game.submit(TurnPlan(actions: [.meld(try naturalMeld(Array(cards.prefix(3))))], discardCardID: 4)))
        XCTAssertEqual(game.state.players[0].hand.map(\.id), ids)
        XCTAssertTrue(game.state.table.isEmpty)
        XCTAssertFalse(game.state.players[0].isOpen)
        XCTAssertEqual(game.state.currentPlayerIndex, 0)
    }

    func testOpenPlayerMayDropSmallMeld() throws {
        let cards = [card(.two, .hearts, 1), card(.three, .hearts, 2), card(.four, .hearts, 3), card(.king, .spades, 4), card(.five, .clubs, 5)]
        var game = fixture(hand: cards, isOpen: true, hasLaidCards: true)
        try game.submit(TurnPlan(actions: [.meld(try naturalMeld(Array(cards.prefix(3))))], discardCardID: 4))
        XCTAssertEqual(game.state.table.count, 1)
        XCTAssertEqual(game.state.players[0].hand.map(\.id), [5])
    }

    func testClosedPlayerCannotAddToTableWithoutOpening() throws {
        let table = try naturalMeld([card(.five, .hearts, 1), card(.six, .hearts, 2), card(.seven, .hearts, 3)], owner: 1)
        var game = fixture(hand: [card(.eight, .hearts, 4), card(.two, .clubs, 5)], table: [table])
        XCTAssertThrowsError(try game.submit(TurnPlan(actions: [.add(cardIDs: [4], to: table.id)], discardCardID: 5)))
        XCTAssertEqual(game.state.table[0].cards.count, 3)
    }

    func testOpenPlayerMayAddToOpponentsMeld() throws {
        let table = try naturalMeld([card(.five, .hearts, 1), card(.six, .hearts, 2), card(.seven, .hearts, 3)], owner: 1)
        var game = fixture(hand: [card(.eight, .hearts, 4), card(.two, .clubs, 5), card(.three, .spades, 6)], isOpen: true, hasLaidCards: true, table: [table])
        try game.submit(TurnPlan(actions: [.add(cardIDs: [4], to: table.id)], discardCardID: 5))
        XCTAssertEqual(game.state.table[0].cards.count, 4)
        XCTAssertEqual(game.state.table[0].ownerIndex, 1)
    }

    func testOpeningCanBeFollowedByAdditionInSameTurn() throws {
        let opening = openingHand()
        let table = try naturalMeld([card(.ace, .diamonds, 20), card(.two, .diamonds, 21), card(.three, .diamonds, 22)], owner: 1)
        var game = fixture(hand: opening.hand, table: [table])
        try game.submit(TurnPlan(actions: opening.melds.map(TurnAction.meld) + [.add(cardIDs: [8], to: table.id)], discardCardID: 7))
        XCTAssertTrue(game.state.players[0].isOpen)
        XCTAssertEqual(game.state.table[0].cards.count, 4)
    }

    /// Table rule: once open, a picked-up discard may stay in hand; it just cannot be thrown straight back.
    func testOpenPlayerMayKeepADiscardPickupButNotThrowItBack() throws {
        let picked = card(.seven, .hearts, 3)
        var game = fixture(hand: [card(.five, .hearts, 1), card(.six, .hearts, 2), card(.king, .clubs, 4)], isOpen: true, discard: [picked], phase: .draw)
        try game.draw(.discard)
        XCTAssertThrowsError(try game.submit(TurnPlan(discardCardID: picked.id))) { error in
            XCTAssertEqual(error as? GameError, .discardPickupThrownBack)
        }
        XCTAssertEqual(game.state.phase, .action)
        XCTAssertEqual(game.state.players[0].hand.count, 4)
        try game.submit(TurnPlan(discardCardID: 4))
        XCTAssertTrue(game.state.players[0].hand.contains(picked), "The picked card stays in the open player's hand")
        XCTAssertEqual(game.state.currentPlayerIndex, 1)
    }

    func testUnopenedPlayerWhoDoesNotOpenCannotKeepADiscardPickup() throws {
        let picked = card(.seven, .hearts, 3)
        var game = fixture(hand: [card(.five, .hearts, 1), card(.six, .hearts, 2), card(.king, .clubs, 4)], discard: [picked], phase: .draw)
        try game.draw(.discard)
        XCTAssertThrowsError(try game.submit(TurnPlan(discardCardID: 4))) { error in
            XCTAssertEqual(error as? GameError, .discardMustOpen)
        }
        XCTAssertEqual(game.state.phase, .action, "The pickup stays undoable: Put back, then draw from the stock")
    }


    func testOpponentDiscardCanCompleteAnExactly51PointOpening() throws {
        let opening = openingHand()
        let picked = try XCTUnwrap(opening.hand.first { $0.id == 6 })
        var game = fixture(hand: opening.hand.filter { $0.id != picked.id }, discard: [picked], phase: .draw)
        let originalCount = game.state.players[0].hand.count
        try game.draw(.discard)
        XCTAssertEqual(game.state.players[0].hand.count, originalCount + 1)
        XCTAssertEqual(game.state.drawnDiscardID, picked.id)
        XCTAssertEqual(game.state.phase, .action)
        XCTAssertThrowsError(try game.draw(.stock), "Taking the opponent's discard is the turn's single draw")
        try game.submit(TurnPlan(actions: opening.melds.map(TurnAction.meld), discardCardID: opening.discard.id))
        XCTAssertTrue(game.state.players[0].isOpen)
        XCTAssertEqual(game.state.table.reduce(0) { $0 + $1.points }, 51)
        XCTAssertTrue(game.state.table.contains { $0.cards.contains { $0.id == picked.id } })
        XCTAssertEqual(game.state.discard.last?.id, opening.discard.id)
        XCTAssertNil(game.state.drawnDiscardID)
        XCTAssertEqual(game.state.currentPlayerIndex, 1)
    }

    func testDiscardPickupMustAlsoPassOpeningThreshold() throws {
        let picked = card(.seven, .hearts, 3)
        var game = fixture(hand: [card(.five, .hearts, 1), card(.six, .hearts, 2), card(.king, .clubs, 4)], discard: [picked], phase: .draw)
        try game.draw(.discard)
        let meld = try naturalMeld(game.state.players[0].hand.filter { $0.id != 4 })
        XCTAssertThrowsError(try game.submit(TurnPlan(actions: [.meld(meld)], discardCardID: 4)))
        try game.undoDraw()
        XCTAssertEqual(game.state.discard.last?.id, picked.id)
        XCTAssertEqual(game.state.players[0].hand.count, 3)
    }

    private func jokerTable() -> Meld {
        Meld(kind: .run, slots: [
            MeldSlot(card: card(.five, .hearts, 1), face: CardFace(rank: .five, suit: .hearts)),
            MeldSlot(card: Card.joker(id: 2), face: CardFace(rank: .six, suit: .hearts)),
            MeldSlot(card: card(.seven, .hearts, 3), face: CardFace(rank: .seven, suit: .hearts))], ownerIndex: 1)
    }

    func testRunJokerMayBeKeptAfterExactReplacementAndDiscard() throws {
        let table = jokerTable()
        let cards = [card(.six, .hearts, 4), card(.nine, .clubs, 5), card(.ten, .clubs, 6), card(.two, .diamonds, 7), card(.three, .spades, 8)]
        var game = fixture(hand: cards, isOpen: true, hasLaidCards: true, table: [table])
        let swap = TurnAction.swap(cardID: 4, meldID: table.id, jokerID: 2)
        try game.submit(TurnPlan(actions: [swap], discardCardID: 7))
        XCTAssertEqual(game.state.table[0].slots[1].card.id, 4)
        XCTAssertEqual(game.state.table[0].slots[1].face, CardFace(rank: .six, suit: .hearts))
        XCTAssertEqual(Set(game.state.players[0].hand.map(\.id)), [2, 5, 6, 8])
        XCTAssertEqual(game.state.discard.last?.id, 7)
        XCTAssertEqual(game.state.currentPlayerIndex, 1)
        XCTAssertEqual(game.state.phase, .draw)
        XCTAssertEqual(game.state.table.count, 1, "Taking a Joker does not require laying a new meld")

        // Using the retrieved Joker immediately remains optional and legal.
        var remelding = fixture(hand: cards, isOpen: true, hasLaidCards: true, table: [table])
        let newMeld = try naturalMeld([cards[1], cards[2], Card.joker(id: 2)])
        try remelding.submit(TurnPlan(actions: [swap, .meld(newMeld)], discardCardID: 7))
        XCTAssertTrue(remelding.state.table[1].cards.contains { $0.id == 2 })
    }

    func testOpenPlayerMayKeepJokerTakenWithDiscardPickup() throws {
        let table = jokerTable()
        let picked = card(.six, .hearts, 4)
        var game = fixture(hand: [card(.two, .clubs, 5), card(.king, .diamonds, 6)],
                           isOpen: true, hasLaidCards: true, table: [table], discard: [picked], phase: .draw)
        try game.draw(.discard)
        try game.submit(TurnPlan(actions: [.swap(cardID: picked.id, meldID: table.id, jokerID: 2)], discardCardID: 6))
        XCTAssertEqual(Set(game.state.players[0].hand.map(\.id)), [2, 5])
        XCTAssertEqual(game.state.table[0].slots[1].card, picked)
        XCTAssertNil(game.state.drawnDiscardID)
        XCTAssertEqual(game.state.discard.last?.id, 6)
    }

    func testUnopenedPlayerCannotTakeTableJoker() throws {
        let table = jokerTable()
        let hand = [card(.six, .hearts, 4), card(.two, .clubs, 5), card(.king, .diamonds, 6)]
        var game = fixture(hand: hand, table: [table])
        XCTAssertThrowsError(try game.submit(TurnPlan(actions: [.swap(cardID: 4, meldID: table.id, jokerID: 2)], discardCardID: 6))) { error in
            XCTAssertEqual(error as? GameError, .openingRequired)
        }
        XCTAssertEqual(game.state.players[0].hand, hand)
        XCTAssertEqual(game.state.table, [table])
    }

    func testWrongRankCannotTakeJoker() throws {
        let table = jokerTable()
        let hand = [card(.eight, .hearts, 4), card(.two, .diamonds, 5)]
        var game = fixture(hand: hand, isOpen: true, table: [table])
        XCTAssertThrowsError(try game.submit(TurnPlan(actions: [.swap(cardID: 4, meldID: table.id, jokerID: 2)], discardCardID: 5)))
        XCTAssertEqual(game.state.players[0].hand, hand)
        XCTAssertEqual(game.state.table, [table])
    }

    func testWrongSuitCannotStealJoker() throws {
        let table = jokerTable()
        var game = fixture(hand: [card(.six, .clubs, 4), card(.two, .diamonds, 5)], isOpen: true, table: [table])
        XCTAssertThrowsError(try game.submit(TurnPlan(actions: [.swap(cardID: 4, meldID: table.id, jokerID: 2)], discardCardID: 5)))
        XCTAssertEqual(game.state.table[0].slots[1].card.id, 2)
    }

    func testRetrievedJokerMayExtendAnExistingMeldWithoutNewMeld() throws {
        let table = jokerTable()
        let other = try naturalMeld([card(.nine, .clubs, 10), card(.ten, .clubs, 11), card(.jack, .clubs, 12)], owner: 1)
        var game = fixture(hand: [card(.six, .hearts, 4), card(.two, .diamonds, 5), card(.three, .spades, 6)], isOpen: true, table: [table, other])
        try game.submit(TurnPlan(actions: [.swap(cardID: 4, meldID: table.id, jokerID: 2), .add(cardIDs: [2], to: other.id)], discardCardID: 5))
        XCTAssertEqual(game.state.table[0].slots[1].card.id, 4)
        XCTAssertEqual(game.state.table[1].cards.count, 4)
        XCTAssertTrue(game.state.table[1].cards.contains { $0.id == 2 })
        XCTAssertEqual(game.state.players[0].hand.map(\.id), [6])
    }

    func testMustKeepOneCardForFinalDiscard() throws {
        let cards = [card(.five, .hearts, 1), card(.six, .hearts, 2), card(.seven, .hearts, 3)]
        var game = fixture(hand: cards, isOpen: true)
        XCTAssertThrowsError(try game.submit(TurnPlan(actions: [.meld(try naturalMeld(cards))], discardCardID: 3)))
        XCTAssertEqual(game.state.phase, .action)
        XCTAssertTrue(game.state.table.isEmpty)
    }

    func testNormalWinScoresAceFacesAndJokerPenalties() throws {
        let table = try naturalMeld([card(.five, .hearts, 1), card(.six, .hearts, 2), card(.seven, .hearts, 3)])
        let opponents = [Card.joker(id: 30), card(.ace, .clubs, 31), card(.queen, .diamonds, 32), card(.nine, .spades, 33)]
        var game = fixture(hand: [card(.eight, .hearts, 4), card(.two, .diamonds, 5)], isOpen: true, hasLaidCards: true, table: [table], opponentHand: opponents, opponentIsOpen: true)
        try game.submit(TurnPlan(actions: [.add(cardIDs: [4], to: table.id)], discardCardID: 5))
        let result = try XCTUnwrap(game.state.result)
        XCTAssertEqual(result.winnerIndex, 0)
        XCTAssertFalse(result.isPerfect)
        XCTAssertEqual(result.penalties, [0, 31], "Joker 2 + Ace 10 + Q 10 + 9")
        XCTAssertEqual(result.scoreChanges, [0, 31])
        XCTAssertTrue(game.state.players[0].hand.isEmpty)
        XCTAssertEqual(game.state.discard.last?.id, 5)
        XCTAssertEqual(game.state.phase, .finished)
        XCTAssertThrowsError(try game.draw(.stock))
        XCTAssertThrowsError(try game.submit(TurnPlan(discardCardID: 5)))
    }

    func testPerfectWinRequiresFirstDropOfFourteenAndDoublesLosers() throws {
        let groups = [
            [card(.three, .hearts, 1), card(.four, .hearts, 2), card(.five, .hearts, 3), card(.six, .hearts, 4), card(.seven, .hearts, 5)],
            [card(.eight, .clubs, 6), card(.nine, .clubs, 7), card(.ten, .clubs, 8)],
            [card(.jack, .spades, 9), card(.queen, .spades, 10), card(.king, .spades, 11)],
            [card(.two, .hearts, 12), card(.two, .clubs, 13), card(.two, .diamonds, 14)]]
        let melds = try groups.enumerated().map { try naturalMeld($0.element, kind: $0.offset == 3 ? .set : .run) }
        let hand = groups.flatMap { $0 } + [card(.four, .diamonds, 15)]
        var game = fixture(hand: hand, opponentHand: [Card.joker(id: 50), card(.king, .clubs, 51)])
        // Melds laid one by one earlier in the turn, then the last discard: a Win, not a Hand.
        XCTAssertEqual(try game.preview(TurnPlan(actions: melds.map(TurnAction.meld), discardCardID: 15)).result?.isPerfect, false)
        try game.submit(TurnPlan(actions: melds.map(TurnAction.meld), discardCardID: 15, declaresHand: true))
        let result = try XCTUnwrap(game.state.result)
        XCTAssertTrue(result.isPerfect)
        XCTAssertEqual(result.penalties, [0, 200])
        XCTAssertEqual(result.scoreChanges, [0, 200])
    }

    func testPriorDropPreventsPerfectWinEvenWithFourteenLaidNow() throws {
        let hand = [card(.seven, .hearts, 1), card(.eight, .hearts, 2), card(.nine, .hearts, 3), card(.two, .clubs, 4)]
        var game = fixture(hand: hand, isOpen: true, hasLaidCards: true)
        try game.submit(TurnPlan(actions: [.meld(try naturalMeld(Array(hand.prefix(3))))], discardCardID: 4))
        XCTAssertFalse(try XCTUnwrap(game.state.result).isPerfect)
    }

    func testPreviewDoesNotMutateAuthoritativeState() throws {
        let opening = openingHand()
        let game = fixture(hand: opening.hand)
        let preview = try game.preview(TurnPlan(actions: opening.melds.map(TurnAction.meld), discardCardID: opening.discard.id))
        XCTAssertEqual(preview.table.count, 2)
        XCTAssertTrue(game.state.table.isEmpty)
        XCTAssertEqual(game.state.players[0].hand.count, opening.hand.count)
        XCTAssertFalse(game.state.players[0].isOpen)
    }


    func testJokerMayBeReacquiredFromANewMeldAndKept() throws {
        let table = jokerTable()
        let replacement = card(.six, .hearts, 4)
        let nine = card(.nine, .clubs, 5)
        let ten = card(.ten, .clubs, 6)
        let jack = card(.jack, .clubs, 7)
        let spare = card(.two, .diamonds, 8)
        let newMeld = Meld(kind: .run, slots: [
            MeldSlot(card: nine, face: CardFace(rank: .nine, suit: .clubs)),
            MeldSlot(card: ten, face: CardFace(rank: .ten, suit: .clubs)),
            MeldSlot(card: Card.joker(id: 2), face: CardFace(rank: .jack, suit: .clubs))])
        var game = fixture(hand: [replacement, nine, ten, jack, spare], isOpen: true, hasLaidCards: true, table: [table])
        let actions: [TurnAction] = [
            .swap(cardID: 4, meldID: table.id, jokerID: 2),
            .meld(newMeld),
            .swap(cardID: 7, meldID: newMeld.id, jokerID: 2)]
        try game.submit(TurnPlan(actions: actions, discardCardID: 8))
        XCTAssertEqual(game.state.table.count, 2)
        XCTAssertEqual(game.state.players[0].hand.map(\.id), [2])
        XCTAssertEqual(Set(game.state.table.flatMap(\.cards).map(\.id)), [1, 3, 4, 5, 6, 7])
        XCTAssertEqual(game.state.discard.last?.id, 8)
    }

    func testAddingCannotMoveJokerToAnotherRank() throws {
        let table = jokerTable()
        // The natural six cannot replace the wild six by silently moving it to eight.
        XCTAssertThrowsError(try MeldValidator.extending(table, with: [card(.six, .hearts, 4)]))
        let extended = try MeldValidator.extending(table, with: [card(.eight, .hearts, 5)])
        XCTAssertEqual(extended.slots.first { $0.card.id == 2 }?.face.rank, .six)
    }

    func testForgedFaceWithExistingPhysicalIDIsRejectedAtomically() throws {
        let hand = [card(.five, .hearts, 1), card(.six, .hearts, 2), card(.king, .clubs, 3), card(.two, .diamonds, 4)]
        let fake = try naturalMeld([hand[0], hand[1], card(.seven, .hearts, 3)])
        var game = fixture(hand: hand, isOpen: true)
        XCTAssertThrowsError(try game.submit(TurnPlan(actions: [.meld(fake)], discardCardID: 4)))
        XCTAssertEqual(game.state.players[0].hand, hand)
        XCTAssertTrue(game.state.table.isEmpty)
    }

    func testSameCardCannotBeSpentInTwoMelds() throws {
        let shared = card(.seven, .hearts, 1)
        let runCards = [card(.five, .hearts, 2), card(.six, .hearts, 3), shared]
        let setCards = [shared, card(.seven, .clubs, 4), card(.seven, .spades, 5)]
        let hand = runCards + Array(setCards.dropFirst()) + [card(.king, .diamonds, 6)]
        var game = fixture(hand: hand, isOpen: true)
        XCTAssertThrowsError(try game.submit(TurnPlan(actions: [.meld(try naturalMeld(runCards)), .meld(try naturalMeld(setCards, kind: .set))], discardCardID: 6)))
        XCTAssertEqual(game.state.players[0].hand, hand)
        XCTAssertTrue(game.state.table.isEmpty)
    }

    func testFaceDownStockDrawCannotBeUndoneToPeek() throws {
        var game = fixture(hand: [card(.two, .hearts, 1)], stock: [card(.three, .hearts, 2)], phase: .draw)
        try game.draw(.stock)
        XCTAssertThrowsError(try game.undoDraw())
        XCTAssertEqual(game.state.players[0].hand.count, 2)
        XCTAssertTrue(game.state.stock.isEmpty)
    }


    func testAdvisorFindsCombined51PointOpening() throws {
        let opening = openingHand()
        let game = fixture(hand: opening.hand)
        let plan = try XCTUnwrap(GameAdvisor.plan(for: game))
        let result = try game.preview(plan)
        XCTAssertTrue(result.players[0].isOpen)
        XCTAssertEqual(result.table.count, 2)
        XCTAssertEqual(result.table.reduce(0) { $0 + $1.points }, 51)
    }

    func testAdvisorUsesDrawnDiscardInNewMeld() throws {
        let picked = card(.seven, .hearts, 3)
        var game = fixture(hand: [card(.five, .hearts, 1), card(.six, .hearts, 2), card(.king, .clubs, 4)], isOpen: true, discard: [picked], phase: .draw)
        XCTAssertTrue(GameAdvisor.prefersDiscard(in: game))
        XCTAssertEqual(game.state.phase, .draw)
        try game.draw(.discard)
        let plan = try XCTUnwrap(GameAdvisor.plan(for: game))
        let result = try game.preview(plan)
        XCTAssertTrue(result.table.contains { $0.cards.contains { $0.id == picked.id } })
        XCTAssertNotEqual(plan.discardCardID, picked.id)
    }

    func testAdvisorDeclinesUnusableDiscardAndHandlesEmptyStock() throws {
        let game = fixture(hand: [card(.five, .hearts, 1), card(.six, .hearts, 2), card(.king, .clubs, 4)], discard: [card(.seven, .hearts, 3)], phase: .draw)
        // This eighteen-point run cannot satisfy a closed player's initial51.
        XCTAssertFalse(GameAdvisor.prefersDiscard(in: game))
        XCTAssertNil(GameAdvisor.plan(for: game))
    }

    func testAdvisorSimulationsProduceLegalTurnsAndConserveAllCards() throws {
        var finished = 0
        for seed: UInt64 in [51, 2026] {
            var game = try Game(seed: seed)
            let initial = Set((game.state.stock + game.state.discard + game.state.players.flatMap(\.hand)).map(\.id))
            for _ in 0..<100 {
                if game.state.phase == .finished { finished += 1; break }
                if game.state.phase == .draw {
                    if GameAdvisor.prefersDiscard(in: game) { try game.draw(.discard) }
                    else if !game.state.stock.isEmpty || game.state.discard.count > 1 { try game.draw(.stock) }
                    else { break }
                }
                let plan = try XCTUnwrap(GameAdvisor.plan(for: game), "There must be a legal discard after drawing stock, or a legal use of a preferred discard.")
                try game.submit(plan)
                let all = game.state.stock + game.state.discard + game.state.players.flatMap(\.hand) + (game.state.table + game.state.finishedMelds).flatMap(\.cards)
                XCTAssertEqual(all.count, 106)
                XCTAssertEqual(Set(all.map(\.id)), initial)
                for meld in game.state.table + game.state.finishedMelds { XCTAssertNoThrow(try MeldValidator.validate(meld)) }
            }
        }
        XCTAssertGreaterThan(finished, 0, "At least one deterministic simulated game should reach a winner.")
    }

    func testPhysicalCardConservationAcrossDrawAndDiscardCycles() throws {
        var game = try Game(seed: 2026)
        func ids(_ state: GameState) -> [Int] {
            state.players.flatMap(\.hand).map(\.id) + state.stock.map(\.id) + state.discard.map(\.id) + (state.table + state.finishedMelds).flatMap(\.cards).map(\.id)
        }
        let expected = Set(ids(game.state))
        for turn in 0..<35 {
            if game.state.phase == .draw { try game.draw(.stock) }
            let current = game.state.currentPlayerIndex
            try game.submit(TurnPlan(discardCardID: game.state.players[current].hand[turn % game.state.players[current].hand.count].id))
            let actual = ids(game.state)
            XCTAssertEqual(actual.count, 106)
            XCTAssertEqual(Set(actual), expected)
        }
    }
}
