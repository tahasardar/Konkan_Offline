import XCTest
@testable import KonkanCore

/// Computer strength levels: every level plays only legal turns, Hard is exactly today's advisor,
/// Easy is weaker and replays a position the same way, Very hard does not feed the next player.
final class DifficultyTests: XCTestCase {
    private func c(_ rank: Rank, _ suit: Suit, _ id: Int) -> Card { Card(id: id, rank: rank, suit: suit) }

    private func meld(_ cards: [Card], _ kind: MeldKind, owner: Int = 1) throws -> Meld {
        var meld = try XCTUnwrap(MeldValidator.options(for: cards).first { $0.kind == kind })
        meld.ownerIndex = owner
        return meld
    }

    /// The computer (seat 0) to move, against `others` open opponents holding one card each.
    private func game(hand: [Card], open: Bool = false, table: [Meld] = [], discard: [Card] = [],
                      phase: TurnPhase = .action, turn: Int = 1, others: Int = 1) -> Game {
        let opponents = (1...others).map { Player(id: $0, name: "P\($0)", hand: [c(.king, .diamonds, 200 + $0)], isOpen: true, hasLaidCards: true) }
        return Game(state: GameState(players: [Player(id: 0, name: "Computer", hand: hand, isOpen: open, hasLaidCards: open)] + opponents,
                                     stock: [c(.ace, .clubs, 250)], discard: discard, table: table, phase: phase, turnNumber: turn))
    }

    /// A plan with each new meld's random identifier replaced by its position, so equal decisions compare equal.
    private func signature(_ plan: TurnPlan?) -> String {
        guard let plan else { return "none" }
        var laid: [UUID: Int] = [:]
        func target(_ id: UUID) -> String { laid[id].map { "new meld \($0)" } ?? id.uuidString }
        let actions = plan.actions.map { action -> String in
            switch action {
            case .meld(let meld):
                laid[meld.id] = laid.count
                return "meld \(meld.kind.rawValue) from \(meld.runStart ?? 0): " + meld.slots.map { "\($0.card.id)=\($0.face.label)" }.joined(separator: " ")
            case .add(let ids, let meldID): return "add \(ids) to \(target(meldID))"
            case .swap(let cardID, let meldID, let jokerID): return "swap \(cardID) for Joker \(jokerID) in \(target(meldID))"
            }
        }
        return (actions + ["throw \(plan.discardCardID)" + (plan.declaresHand ? " declaring" : "")]).joined(separator: " | ")
    }

    private func everyCard(_ state: GameState) -> [Card] {
        state.stock + state.discard + state.players.flatMap(\.hand) + (state.table + state.finishedMelds).flatMap(\.cards)
    }

    /// The draw for the player to move at `level`. An empty stock is rebuilt with a seeded shuffle
    /// (the engine's own recycling shuffles at random) so every simulation replays exactly.
    private func draw(_ game: inout Game, level: Difficulty, seed: UInt64) throws -> Bool {
        guard game.state.phase == .draw else { return true }
        if GameAdvisor.drawsDiscard(in: game, difficulty: level) {
            try game.draw(.discard)
            return true
        }
        if game.state.stock.isEmpty {
            guard game.state.discard.count > 1 else { return false }
            var state = game.state
            let top = state.discard.removeLast()
            var generator = SeededGenerator(seed: seed &+ UInt64(state.turnNumber))
            state.stock = state.discard.shuffled(using: &generator)
            state.discard = [top]
            game = Game(state: state)
        }
        try game.draw(.stock)
        return true
    }

    /// Plays a seeded deal with seat `i` at `levels[i]`, checking every turn; `visit` sees each
    /// position before its draw and again before its plan. Returns whether the round was won.
    @discardableResult
    private func play(_ levels: [Difficulty], seed: UInt64, turns: Int = 90,
                      visit: (Game, Difficulty) throws -> Void = { _, _ in }) throws -> Bool {
        var game = try Game(playerNames: levels.map(\.title), seed: seed, startingPlayer: Int(seed % UInt64(levels.count)))
        let ids = Set(everyCard(game.state).map(\.id))
        for _ in 0..<turns {
            if game.state.phase == .finished { return true }
            let level = levels[game.state.currentPlayerIndex]
            try visit(game, level)
            guard try draw(&game, level: level, seed: seed) else { return false }
            try visit(game, level)
            let plan = try XCTUnwrap(GameAdvisor.plan(for: game, difficulty: level),
                                     "\(level.title) found no turn (after a discard pickup: \(game.state.drawnDiscardID != nil))")
            XCTAssertNoThrow(try game.preview(plan), "\(level.title) planned an illegal turn")
            try game.submit(plan)
            let cards = everyCard(game.state)
            XCTAssertEqual(cards.count, 106)
            XCTAssertEqual(Set(cards.map(\.id)), ids)
            for meld in game.state.table + game.state.finishedMelds { XCTAssertNoThrow(try MeldValidator.validate(meld)) }
        }
        return game.state.phase == .finished
    }

    func testEveryLevelPlaysOnlyLegalTurnsAndKeepsAll106Cards() throws {
        for level in Difficulty.allCases {
            var won = 0
            for players in 2...4 where try play(Array(repeating: level, count: players), seed: UInt64(40 + players)) { won += 1 }
            XCTAssertGreaterThan(won, 0, "\(level.title) tables should finish a round")
        }
        // Mixed tables: each seat plays at its own level.
        try play([.easy, .hard, .veryHard], seed: 7)
        try play([.veryHard, .easy, .veryHard, .hard], seed: 2026)
    }

    /// A mid-game table for seat 0: melds laid from seeded slices of the deck (both Jokers among them, so
    /// some stand on the table), 7 to 13 cards in hand, on even seeds the exact card of a table Joker
    /// among them, three cards on the pile and two open opponents. In the draw phase the hand's last
    /// card lies on top of the pile instead.
    private func busyPosition(_ seed: UInt64, phase: TurnPhase = .action) -> Game {
        var deck = Deck.shuffled(seed: seed &+ 7_000)
        let jokers = deck.filter(\.isJoker)
        deck.removeAll(where: \.isJoker)
        var table: [Meld] = []
        for slice in 0..<3 {
            let cards = Array(deck.suffix(14)) + (slice == 0 ? jokers : [])
            deck.removeLast(14)
            var laid: Set<Int> = []
            for found in MeldFinder.analyze(cards).melds where !(found.kind == .set && found.cards.count == 4) {
                guard var meld = try? MeldValidator.normalized(found) else { continue }
                meld.ownerIndex = Int((seed &+ UInt64(table.count)) % 3)
                table.append(meld)
                laid.formUnion(meld.cards.map(\.id))
            }
            deck.insert(contentsOf: cards.filter { !laid.contains($0.id) }, at: 0)
        }
        let held = 7 + Int(seed % 7)
        var hand = Array(deck.suffix(held))
        deck.removeLast(held)
        if seed % 2 == 0, let face = table.flatMap(\.slots).first(where: \.card.isJoker)?.face,
           let exact = deck.firstIndex(where: { $0.face == face }) {
            let card = deck.remove(at: exact)
            deck.append(hand.removeLast())
            hand.insert(card, at: 0)
        }
        var discard = Array(deck.suffix(3))
        deck.removeLast(3)
        if phase == .draw { discard.append(hand.removeLast()) }
        let open = table.contains { $0.ownerIndex == 0 } || seed % 3 != 0
        let opponents = (1...2).map { seat in
            Player(id: seat, name: "P\(seat)", hand: Array(deck.suffix(10 * seat).prefix(10)), isOpen: true, hasLaidCards: true)
        }
        deck.removeLast(20)
        return Game(state: GameState(players: [Player(id: 0, name: "Computer", hand: hand, isOpen: open, hasLaidCards: open)] + opponents,
                                     stock: deck, discard: discard, table: table, phase: phase, turnNumber: Int(seed % 50) + 2))
    }

    /// `.hard` is exactly the advisor as it stood before the levels: `TodaysAdvisor` (end of this file) is a
    /// frozen copy of that code, so a change to the shared search that alters any Hard decision fails here,
    /// on positions from real play and on busier tables with Jokers to take and melds to add to.
    func testHardIsExactlyTodaysAdvisor() throws {
        var plans = 0, draws = 0, frozen = 0, swaps = 0, additions = 0
        // Every position: .hard is plan(for:) / prefersDiscard(in:). On every busy table and every fifth
        // position from play (the frozen copy is slow), both are what the advisor of today decides.
        func compare(_ game: Game, frozenToo: Bool) {
            if game.state.phase == .draw {
                draws += 1
                let hard = GameAdvisor.drawsDiscard(in: game, difficulty: .hard)
                XCTAssertEqual(hard, GameAdvisor.prefersDiscard(in: game))
                guard frozenToo else { return }
                frozen += 1
                XCTAssertEqual(hard, TodaysAdvisor.prefersDiscard(in: game))
            } else {
                plans += 1
                let hard = GameAdvisor.plan(for: game, difficulty: .hard)
                XCTAssertEqual(signature(hard), signature(GameAdvisor.plan(for: game)))
                guard frozenToo else { return }
                frozen += 1
                XCTAssertEqual(signature(hard), signature(TodaysAdvisor.plan(for: game)))
                for action in hard?.actions ?? [] {
                    if case .swap = action { swaps += 1 }
                    if case .add = action { additions += 1 }
                }
            }
        }
        var visits = 0
        for (levels, seed) in [([Difficulty.hard, .easy], UInt64(51)), ([.hard, .veryHard, .hard, .easy], 77), ([.easy, .hard, .hard], 5)] {
            try play(levels, seed: seed, turns: 40) { game, _ in
                visits += 1
                compare(game, frozenToo: visits % 5 == 0)
            }
        }
        for seed in 0..<UInt64(14) {
            compare(busyPosition(seed), frozenToo: true)
            // The plan after taking the pile's top card is what prefersDiscard(in:) decides on.
            var picked = busyPosition(seed, phase: .draw)
            try picked.draw(.discard)
            compare(picked, frozenToo: true)
        }
        print("Hard compared on \(plans) plans and \(draws) draws; \(frozen) against the frozen advisor (\(swaps) Joker swaps, \(additions) additions)")
        XCTAssertGreaterThan(plans, 80)
        XCTAssertGreaterThan(draws, 50)
        XCTAssertGreaterThan(frozen, 40)
        XCTAssertGreaterThan(swaps, 0, "Joker swaps were compared")
        XCTAssertGreaterThan(additions, 10, "Ta7shi was compared")
    }

    func testEasyLaysFewerPointsAndKeepsMorePenaltyThanHard() throws {
        var laid: [Difficulty: Int] = [:], kept: [Difficulty: Int] = [:], positions = 0
        for players in 2...4 {
            try play(Array(repeating: .hard, count: players), seed: UInt64(300 + players), turns: 40) { game, _ in
                guard game.state.phase == .action, game.state.drawnDiscardID == nil, !game.state.mustDiscardToStart else { return }
                positions += 1
                let before = game.state.currentPlayer.hand
                for level in [Difficulty.easy, .hard] {
                    let plan = try XCTUnwrap(GameAdvisor.plan(for: game, difficulty: level))
                    let after = try game.preview(plan).players[game.state.currentPlayerIndex].hand
                    laid[level, default: 0] += before.filter { card in card.id != plan.discardCardID && !after.contains(card) }.reduce(0) { $0 + $1.penalty }
                    kept[level, default: 0] += after.reduce(0) { $0 + $1.penalty }
                }
            }
        }
        XCTAssertGreaterThan(positions, 40)
        XCTAssertLessThan(laid[.easy] ?? 0, laid[.hard] ?? 0, "Easy lays fewer points from the same positions")
        XCTAssertGreaterThan(kept[.easy] ?? 0, kept[.hard] ?? 0, "Easy keeps more penalty in hand")
    }

    func testEasyReplaysTheSamePositionTheSameWay() throws {
        var checked = 0
        for (levels, seed) in [([Difficulty.easy, .easy, .hard], UInt64(11)), ([.easy, .veryHard], 12)] {
            try play(levels, seed: seed, turns: 30) { game, _ in
                let again = Game(state: game.state)
                if game.state.phase == .draw {
                    XCTAssertEqual(GameAdvisor.drawsDiscard(in: game, difficulty: .easy), GameAdvisor.drawsDiscard(in: again, difficulty: .easy))
                } else {
                    XCTAssertEqual(signature(GameAdvisor.plan(for: game, difficulty: .easy)), signature(GameAdvisor.plan(for: again, difficulty: .easy)))
                }
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 50)
    }

    func testEasyNeverTakesATableJoker() throws {
        let joker = Card.joker(id: 104)
        let nines = Meld(kind: .set, slots: [c(.nine, .hearts, 1), c(.nine, .spades, 2)].map { MeldSlot(card: $0, face: $0.face!) }
                         + [MeldSlot(card: joker, face: CardFace(rank: .nine, suit: .clubs))], ownerIndex: 1)
        let hand = [c(.nine, .clubs, 3), c(.five, .diamonds, 5), c(.six, .diamonds, 6), c(.king, .spades, 7), c(.two, .clubs, 8)]
        let isSwap: (TurnAction) -> Bool = { if case .swap = $0 { return true }; return false }
        XCTAssertTrue(try XCTUnwrap(GameAdvisor.plan(for: game(hand: hand, open: true, table: [nines]), difficulty: .hard)).actions.contains(where: isSwap))
        for turn in 1...30 {
            let position = game(hand: hand, open: true, table: [nines], turn: turn)
            let plan = try XCTUnwrap(GameAdvisor.plan(for: position, difficulty: .easy))
            XCTAssertFalse(plan.actions.contains(where: isSwap))
            XCTAssertNoThrow(try position.preview(plan))
        }
    }

    func testEasyOpensWhenThePickupForcesItAndSometimesWaitsOtherwise() throws {
        let hearts = [c(.seven, .hearts, 1), c(.eight, .hearts, 2), c(.nine, .hearts, 3)]
        let clubs = [c(.eight, .clubs, 4), c(.nine, .clubs, 5)], ten = c(.ten, .clubs, 6)
        let spares = [c(.two, .spades, 7), c(.four, .diamonds, 8)]
        var took = 0, waited = 0, opened = 0
        for turn in 1...40 {
            // The 10♣ completes a 51-point opening: once it is taken, the turn must open.
            var picking = game(hand: hearts + clubs + spares, discard: [ten], phase: .draw, turn: turn)
            if GameAdvisor.drawsDiscard(in: picking, difficulty: .easy) { took += 1 }
            try picking.draw(.discard)
            let forced = try XCTUnwrap(GameAdvisor.plan(for: picking, difficulty: .easy))
            XCTAssertTrue(try picking.preview(forced).players[0].isOpen, "A picked-up discard forces the opening")
            // Holding the same cards after a stock draw it may wait a turn; Hard never does.
            let free = game(hand: hearts + clubs + [ten] + spares, turn: turn)
            let plan = try XCTUnwrap(GameAdvisor.plan(for: free, difficulty: .easy))
            if try free.preview(plan).players[0].isOpen { opened += 1 } else { waited += 1 }
            XCTAssertTrue(try free.preview(try XCTUnwrap(GameAdvisor.plan(for: free, difficulty: .hard))).players[0].isOpen)
        }
        XCTAssertGreaterThan(took, 0, "Easy takes a discard that completes a meld…")
        XCTAssertLessThan(took, 40, "…but not every time")
        XCTAssertGreaterThan(waited, 0)
        XCTAssertGreaterThan(opened, waited, "Easy usually opens when it can")
    }

    func testEasyThrowsCarelesslyButNeverAJokerOrThePickup() throws {
        let hand = [c(.king, .spades, 1), c(.queen, .diamonds, 2), c(.nine, .clubs, 3), c(.five, .hearts, 4), c(.five, .clubs, 5),
                    c(.two, .diamonds, 6), c(.three, .diamonds, 7), .joker(id: 104), c(.jack, .hearts, 8)]
        let jack = hand[8]
        let hardThrow = try XCTUnwrap(GameAdvisor.plan(for: game(hand: hand), difficulty: .hard)).discardCardID
        var thrown: Set<Int> = []
        for turn in 1...60 {
            let position = game(hand: hand, turn: turn)
            let plan = try XCTUnwrap(GameAdvisor.plan(for: position, difficulty: .easy))
            XCTAssertNoThrow(try position.preview(plan))
            XCTAssertNotEqual(plan.discardCardID, 104, "Careless, not generous: the Joker stays")
            thrown.insert(plan.discardCardID)
            // After taking the J♥ from the pile it never throws it straight back.
            var picked = game(hand: hand.filter { $0 != jack }, open: true, discard: [jack], phase: .draw, turn: turn)
            try picked.draw(.discard)
            let afterPickup = try XCTUnwrap(GameAdvisor.plan(for: picked, difficulty: .easy))
            XCTAssertNotEqual(afterPickup.discardCardID, jack.id)
            XCTAssertNoThrow(try picked.preview(afterPickup))
        }
        XCTAssertGreaterThanOrEqual(thrown.count, 4, "One of the three worst-connected cards, now and then a middling one")
        XCTAssertTrue(thrown.contains(hardThrow))
    }

    func testVeryHardNeverThrowsACardThatExtendsATableMeld() throws {
        // Unopened, so it cannot add the card itself; on its own it would throw the low 2♠.
        let low = [c(.two, .spades, 1), c(.nine, .diamonds, 2), c(.king, .clubs, 3), c(.five, .hearts, 4), c(.five, .diamonds, 5),
                   c(.seven, .clubs, 6), c(.eight, .clubs, 7)]
        XCTAssertEqual(try XCTUnwrap(GameAdvisor.plan(for: game(hand: low), difficulty: .veryHard)).discardCardID, 1)
        let run = try meld([c(.three, .spades, 20), c(.four, .spades, 21), c(.five, .spades, 22)], .run)
        let threes = try meld([c(.three, .hearts, 23), c(.three, .clubs, 24), c(.three, .spades, 25)], .set)
        let fourth = c(.three, .diamonds, 8)
        let positions: [(hand: [Card], table: [Meld], feeder: Card)] = [
            (low, [run], low[0]),                           // 2♠ extends 3♠ 4♠ 5♠
            (Array(low.dropFirst()) + [fourth], [threes], fourth), // 3♦ would complete the set
            (low + [fourth], [run, threes], fourth)]
        for (hand, table, feeder) in positions {
            let position = game(hand: hand, table: table)
            let plan = try XCTUnwrap(GameAdvisor.plan(for: position, difficulty: .veryHard))
            XCTAssertNoThrow(try position.preview(plan))
            let thrown = try XCTUnwrap(hand.first { $0.id == plan.discardCardID })
            XCTAssertNotEqual(thrown, feeder)
            XCTAssertFalse(table.contains { (try? MeldValidator.extending($0, with: [thrown])) != nil }, "\(thrown.label) feeds the table")
        }
    }

    func testVeryHardDoesNotHandOverATableJoker() throws {
        // J♥ Joker K♥: whoever lays the Q♥ takes the Joker and may keep it. Very hard avoids giving it away.
        let run = Meld(kind: .run, slots: [MeldSlot(card: c(.jack, .hearts, 20), face: CardFace(rank: .jack, suit: .hearts)),
                                           MeldSlot(card: .joker(id: 104), face: CardFace(rank: .queen, suit: .hearts)),
                                           MeldSlot(card: c(.king, .hearts, 21), face: CardFace(rank: .king, suit: .hearts))], ownerIndex: 1, runStart: 11)
        let hand = [c(.queen, .hearts, 1), c(.two, .clubs, 2), c(.three, .diamonds, 3), c(.four, .spades, 4), c(.six, .clubs, 5)]
        XCTAssertEqual(try XCTUnwrap(GameAdvisor.plan(for: game(hand: hand, open: true), difficulty: .veryHard)).discardCardID, 1,
                       "Without the Joker on the table the Q♥ is simply its highest single card")
        let position = game(hand: hand, open: true, table: [run])
        let plan = try XCTUnwrap(GameAdvisor.plan(for: position, difficulty: .veryHard))
        XCTAssertNotEqual(plan.discardCardID, 1)
        XCTAssertNoThrow(try position.preview(plan))
    }

    /// A Hand (Konkan) is laid without any Ta7shi: Very hard lays all fourteen cards as new melds
    /// although adding six of them to the table would also win the round.
    func testVeryHardFinishesWithAHandWithoutTa7shi() throws {
        let hearts = (9...13).map { c(Rank(rawValue: $0)!, .hearts, $0) }
        let queens = [c(.queen, .clubs, 20), c(.queen, .spades, 21), c(.queen, .diamonds, 22)]
        let diamonds = [c(.five, .diamonds, 23), c(.six, .diamonds, 24), c(.seven, .diamonds, 25)]
        let spades = [c(.eight, .spades, 26), c(.nine, .spades, 27), c(.ten, .spades, 28)]
        let runs = [try meld([c(.two, .diamonds, 40), c(.three, .diamonds, 41), c(.four, .diamonds, 42)], .run),
                    try meld([c(.five, .spades, 43), c(.six, .spades, 44), c(.seven, .spades, 45)], .run)]
        // With runs on the table the turn search finds the Ta7shi Win first (Hard keeps it); on a bare
        // table the search lays the Hand itself. Either way Very hard goes out with the Hand, in one move.
        for table in [runs, []] {
            var state = game(hand: hearts + queens + diamonds + spades + [c(.two, .clubs, 30)], table: table, others: 2).state
            state.players[2].isOpen = false
            state.players[2].hasLaidCards = false
            let position = Game(state: state)
            for level in Difficulty.allCases {
                XCTAssertEqual(try position.preview(try XCTUnwrap(GameAdvisor.plan(for: position, difficulty: level))).phase, .finished, level.title)
            }
            if !table.isEmpty {
                XCTAssertEqual(try position.preview(try XCTUnwrap(GameAdvisor.plan(for: position, difficulty: .hard))).result?.isPerfect, false)
            }
            let plan = try XCTUnwrap(GameAdvisor.plan(for: position, difficulty: .veryHard))
            XCTAssertFalse(plan.actions.contains { if case .add = $0 { return true }; return false })
            XCTAssertTrue(plan.declaresHand)
            let result = try XCTUnwrap(try position.preview(plan).result)
            XCTAssertTrue(result.isPerfect)
            XCTAssertEqual(result.penalties[2], 200, "The unopened opponent pays double after a Hand")
        }
    }

    func testVeryHardKeepsHighCardsUntilItHasOpened() throws {
        // An unopened loser pays 100 whatever the hand holds, and high cards reach 51 sooner.
        let hand = [c(.king, .spades, 1), c(.two, .clubs, 2), c(.seven, .hearts, 3), c(.eight, .hearts, 4), c(.queen, .diamonds, 5), c(.queen, .clubs, 6)]
        XCTAssertEqual(try XCTUnwrap(GameAdvisor.plan(for: game(hand: hand), difficulty: .veryHard)).discardCardID, 2)
        XCTAssertEqual(try XCTUnwrap(GameAdvisor.plan(for: game(hand: hand, open: true), difficulty: .veryHard)).discardCardID, 1,
                       "Once open, points left in hand count: the high single goes")
    }

    func testVeryHardTakesADiscardThatImprovesItsHand() throws {
        // 8♥ pairs with 8♣ and sits beside 9♥: no meld yet, but worth more than a blind stock draw.
        let hand = [c(.eight, .clubs, 1), c(.nine, .hearts, 2), c(.king, .spades, 3), c(.two, .diamonds, 4), c(.four, .clubs, 5)]
        let eight = c(.eight, .hearts, 6)
        var open = game(hand: hand, open: true, discard: [eight], phase: .draw)
        XCTAssertFalse(GameAdvisor.drawsDiscard(in: open, difficulty: .hard), "Hard only takes a card it lays")
        XCTAssertTrue(GameAdvisor.drawsDiscard(in: open, difficulty: .veryHard))
        try open.draw(.discard)
        let plan = try XCTUnwrap(GameAdvisor.plan(for: open, difficulty: .veryHard))
        XCTAssertTrue(try open.preview(plan).players[0].hand.contains(eight))
        // An unopened player may only take it when it opens the same turn, which these cards cannot.
        XCTAssertFalse(GameAdvisor.drawsDiscard(in: game(hand: hand, discard: [eight], phase: .draw), difficulty: .veryHard))
    }

    func testVeryHardKeepsTheMoreFlexibleCardsWhenTwoTurnsAreClose() throws {
        // 8♥ 8♣ 8♦ or 7♦ 8♦ 9♦: both lay 24 points; the run keeps the live pair 8♥ 8♣.
        let hand = [c(.eight, .hearts, 1), c(.eight, .clubs, 2), c(.eight, .diamonds, 3), c(.seven, .diamonds, 4), c(.nine, .diamonds, 5),
                    c(.king, .spades, 6), c(.two, .clubs, 7)]
        let position = game(hand: hand, open: true)
        let plan = try XCTUnwrap(GameAdvisor.plan(for: position, difficulty: .veryHard))
        let kept = Set(try position.preview(plan).players[0].hand.map(\.id))
        XCTAssertTrue(kept.isSuperset(of: [1, 2]), "Kept \(kept.sorted())")
    }

    func testPlanningAFifteenCardHandStaysQuick() throws {
        var positions: [Game] = []
        for seed: UInt64 in [3, 8, 21, 34, 55] {
            var game = try Game(playerNames: ["A", "B", "C"], seed: seed)
            try game.submit(try XCTUnwrap(GameAdvisor.plan(for: game)))
            try game.draw(.stock)
            positions.append(game)
        }
        // A worst case that cannot finish: a long run, overlapping sets, a Joker and six table melds to add to.
        let hand = (3...9).map { c(Rank(rawValue: $0)!, .hearts, $0) }
            + [c(.five, .clubs, 20), c(.five, .spades, 21), c(.five, .diamonds, 22), c(.nine, .clubs, 23), c(.nine, .diamonds, 24),
               .joker(id: 104), c(.two, .clubs, 25), c(.king, .spades, 26)]
        let table = [try meld([c(.ten, .clubs, 60), c(.jack, .clubs, 61), c(.queen, .clubs, 62)], .run),
                     try meld([c(.two, .diamonds, 63), c(.three, .diamonds, 64), c(.four, .diamonds, 65)], .run),
                     try meld([c(.queen, .hearts, 66), c(.queen, .diamonds, 67), c(.queen, .spades, 68)], .set),
                     try meld([c(.six, .spades, 69), c(.seven, .spades, 70), c(.eight, .spades, 71)], .run),
                     try meld([c(.ten, .hearts, 72), c(.jack, .hearts, 73), c(.queen, .hearts, 74)], .run, owner: 0),
                     try meld([c(.two, .clubs, 75), c(.two, .hearts, 76), c(.two, .spades, 77)], .set)]
        positions += [game(hand: hand, open: true, table: table), game(hand: hand, table: table)]
        for level in Difficulty.allCases {
            var slowest = 0.0
            for position in positions {
                XCTAssertEqual(position.state.currentPlayer.hand.count, 15)
                let start = Date()
                let plan = GameAdvisor.plan(for: position, difficulty: level)
                slowest = max(slowest, Date().timeIntervalSince(start))
                XCTAssertNoThrow(try position.preview(try XCTUnwrap(plan)))
            }
            print(String(format: "%@ plans a 15-card hand in at most %.3f s over %d positions", level.title, slowest, positions.count))
        }
    }
}

/// `GameAdvisor.plan(for:)` and `prefersDiscard(in:)` exactly as they stood before the difficulty levels,
/// frozen so that `.hard` is held to them. Change it only together with a deliberate change to Hard.
private enum TodaysAdvisor {
    static func prefersDiscard(in game: Game) -> Bool {
        guard game.state.phase == .draw, !game.state.discard.isEmpty else { return false }
        var copy = game
        do { try copy.draw(.discard) } catch { return false }
        guard let picked = copy.state.drawnDiscardID, let candidate = plan(for: copy) else { return false }
        guard candidate.discardCardID != picked, let result = try? copy.preview(candidate) else { return false }
        return !result.players[copy.state.currentPlayerIndex].hand.contains { $0.id == picked }
    }

    static func plan(for game: Game) -> TurnPlan? {
        guard game.state.phase == .action else { return nil }
        let hand = game.state.currentPlayer.hand
        guard !hand.isEmpty, hand.count <= 16 else { return nil }
        if game.state.mustDiscardToStart {
            guard let discard = hand.max(by: { discardPriority($0, in: hand) < discardPriority($1, in: hand) }) else { return nil }
            return TurnPlan(discardCardID: discard.id)
        }
        var best = searchPlan(for: game, prefix: [])
        if game.state.currentPlayer.isOpen {
            let swaps = game.state.table.flatMap { meld in
                meld.slots.compactMap { slot -> TurnAction? in
                    guard slot.card.isJoker, let card = hand.first(where: { $0.face == slot.face }) else { return nil }
                    return .swap(cardID: card.id, meldID: meld.id, jokerID: slot.card.id)
                }
            }
            for swap in swaps {
                guard let candidate = searchPlan(for: game, prefix: [swap]) else { continue }
                if candidate.value > (best?.value ?? Int.min) { best = candidate }
            }
        }
        return best?.plan
    }

    private static func searchPlan(for game: Game, prefix: [TurnAction]) -> (plan: TurnPlan, value: Int)? {
        let hand = game.state.currentPlayer.hand
        guard let start = try? game.preview(actions: prefix) else { return nil }
        let working = start.currentPlayer.hand
        guard !working.isEmpty, working.count <= 16 else { return nil }
        let candidates = MeldSearch.enumerate(working).filter { $0.mask.nonzeroBitCount < working.count }
        var best: TurnPlan?
        var bestValue = Int.min
        var visited: [Int: Int] = [:]
        var visits = 0

        func consider(_ melds: [TurnAction]) {
            let actions = prefix + melds
            guard var draft = try? game.preview(actions: actions) else { return }
            var augmented = actions
            if draft.currentPlayer.isOpen {
                var progressed = true
                while progressed && draft.currentPlayer.hand.count > 1 {
                    progressed = false
                    let sorted = draft.currentPlayer.hand.sorted {
                        if $0.id == draft.drawnDiscardID { return true }
                        if $1.id == draft.drawnDiscardID { return false }
                        return $0.penalty > $1.penalty
                    }
                    outer: for card in sorted where !card.isJoker {
                        for meld in draft.table {
                            guard (try? MeldValidator.extending(meld, with: [card])) != nil else { continue }
                            let action = TurnAction.add(cardIDs: [card.id], to: meld.id)
                            guard let next = try? game.preview(actions: augmented + [action]) else { continue }
                            augmented.append(action); draft = next; progressed = true
                            break outer
                        }
                    }
                }
            }
            let remaining = draft.currentPlayer.hand
            guard let discard = remaining.max(by: { discardPriority($0, in: remaining) < discardPriority($1, in: remaining) }) else { return }
            let proposal = TurnPlan(actions: augmented, discardCardID: discard.id)
            guard let result = try? game.preview(proposal) else { return }
            let left = result.players[game.state.currentPlayerIndex].hand
            let removed = hand.count - left.count
            let value = (result.result != nil ? 1_000_000 : 0) + removed * 1_000 + hand.reduce(0, { $0 + $1.penalty }) - left.reduce(0, { $0 + $1.penalty })
            if value > bestValue { best = proposal; bestValue = value }
        }

        consider([])
        func search(start: Int, used: Int, points: Int, actions: [TurnAction]) {
            guard visits < 4_000 else { return }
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
                if bestValue >= 1_000_000 { return }
            }
        }
        search(start: 0, used: 0, points: 0, actions: [])
        return best.map { ($0, bestValue) }
    }

    private static func discardPriority(_ card: Card, in hand: [Card]) -> Int {
        if card.isJoker { return -100 }
        var priority = card.penalty * 3
        for other in hand where other.id != card.id && !other.isJoker {
            if card.rank == other.rank && card.suit != other.suit { priority -= 14 }
            if card.suit == other.suit {
                let a = card.rank!.rawValue, b = other.rank!.rawValue
                let distance = min(abs(a - b), abs((a == 1 ? 14 : a) - (b == 1 ? 14 : b)))
                if distance == 1 { priority -= 12 }
                else if distance == 2 { priority -= 5 }
            }
        }
        return priority
    }
}
