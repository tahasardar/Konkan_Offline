import Foundation
import KonkanCore

@main @MainActor struct PrivateGroupingSmoke {
    static func card(_ rank: Rank, _ suit: Suit, _ id: Int) -> Card { Card(id: id, rank: rank, suit: suit) }
    static func model(hand: [Card], isOpen: Bool = false, table: [Meld] = [], archived: [Meld] = [],
                      phase: TurnPhase = .action, currentPlayerIndex: Int = 0, mustDiscardToStart: Bool = false) -> TableModel {
        TableModel(game: Game(state: GameState(players: [
            Player(id: 0, name: "You", hand: hand, isOpen: isOpen, hasLaidCards: isOpen),
            Player(id: 1, name: "Narin", hand: [card(.king, .clubs, 90), card(.queen, .clubs, 91)])],
            currentPlayerIndex: currentPlayerIndex, stock: [card(.ace, .spades, 99)],
            discard: mustDiscardToStart ? [] : [card(.two, .clubs, 98)], table: table,
            phase: phase, mustDiscardToStart: mustDiscardToStart, finishedMelds: archived)))
    }
    static func fingerprint(_ model: TableModel) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(model.state)
    }
    static func check(_ value: Bool, _ message: String) { precondition(value, message) }
    static func noPlay(_ model: TableModel, before: Data, _ message: String) throws {
        check(try fingerprint(model) == before, "\(message): engine changed")
        check(model.actions.isEmpty && model.options.isEmpty && !model.showingMeldChoice && model.openingPoints == 0,
              "\(message): private arrangement staged an action")
    }
    static func groupIDs(_ model: TableModel, containing card: Card) -> Set<Int> {
        guard let index = model.groupIndex(for: card) else { return [] }
        return Set(model.handGroups[index].cardIDs)
    }
    static func perfectModel(opened: Bool = false) throws -> TableModel {
        let groups = [
            [card(.three, .hearts, 1), card(.four, .hearts, 2), card(.five, .hearts, 3), card(.six, .hearts, 4), card(.seven, .hearts, 5)],
            [card(.eight, .clubs, 6), card(.nine, .clubs, 7), card(.ten, .clubs, 8)],
            [card(.jack, .spades, 9), card(.queen, .spades, 10), card(.king, .spades, 11)],
            [card(.two, .hearts, 12), card(.two, .clubs, 13), card(.two, .diamonds, 14)]]
        let hand = groups.flatMap { $0 } + [card(.four, .diamonds, 15)]
        let model = TableModel(game: Game(state: GameState(players: [
            Player(id: 0, name: "You", hand: hand, isOpen: opened, hasLaidCards: opened),
            Player(id: 1, name: "Closed", hand: [card(.two, .spades, 30)]),
            Player(id: 2, name: "Open", hand: [card(.eight, .diamonds, 31), card(.king, .clubs, 32)], isOpen: true, hasLaidCards: true)])))
        return arranged(model, hand)
    }
    /// Holds the cards in exactly this order, the way a player arranges them.
    @discardableResult
    static func arranged(_ model: TableModel, _ cards: [Card]) -> TableModel {
        for card in cards { _ = model.moveCards(["konkan:\(card.id)"], to: model.hand.count) }
        return model
    }
    /// Waits (up to about `seconds`) until `done` holds.
    static func waitUntil(_ seconds: Double = 5, _ done: () -> Bool) async throws {
        for _ in 0..<Int(seconds * 50) where !done() { try await Task.sleep(for: .milliseconds(20)) }
    }

    /// Move the monotonic clock past a deadline without waiting 15–60 real seconds per scenario.
    static func expireTimer(_ model: TableModel) {
        model.updateTurnTimer(now: .now.advanced(by: .seconds(model.turnDuration + 1)))
    }

    static func timerChecks() async throws {
        let hand = [card(.three, .hearts, 1), card(.four, .clubs, 2), card(.eight, .diamonds, 3)]
        let automaticDraw = model(hand: hand, phase: .draw)
        automaticDraw.configureTurnTimer(seconds: 15)
        expireTimer(automaticDraw)
        check(automaticDraw.state.phase == .action && automaticDraw.state.currentPlayerIndex == 0
              && automaticDraw.state.players[0].hand.count == 4 && automaticDraw.hand.last?.id == 99,
              "Draw timeout must draw exactly one stock card without advancing the player")
        check(automaticDraw.timerIsRunning && automaticDraw.turnTimeRemaining == 15,
              "An automatic draw must start a full, separate discard timer")
        automaticDraw.selected = [1]
        let turn = automaticDraw.state.turnNumber
        expireTimer(automaticDraw)
        check(automaticDraw.state.turnNumber == turn + 1 && automaticDraw.state.currentPlayerIndex == 1
              && automaticDraw.state.discard.last?.id == 1 && automaticDraw.state.players[0].hand.count == 3,
              "Action timeout must discard one legal card and advance exactly once")
        check(automaticDraw.timerIsRunning && automaticDraw.turnTimeRemaining == 15,
              "The next player receives a full timer")
        automaticDraw.newGame()

        for source in [DrawSource.stock, .discard] {
            let manual = model(hand: hand, phase: .draw)
            manual.configureTurnTimer(seconds: 30)
            manual.updateTurnTimer(now: .now.advanced(by: .seconds(8)))
            check(manual.turnTimeRemaining <= 23, "The draw countdown must decrease")
            manual.draw(source)
            check(manual.state.phase == .action && manual.turnTimeRemaining == 30 && manual.timerIsRunning,
                  "A manual \(source) draw must reset the discard allowance")
            manual.updateTurnTimer(now: .now.advanced(by: .seconds(5)))
            let remaining = manual.turnTimeRemaining
            _ = manual.moveCards(["konkan:1"], to: manual.hand.count)
            check(manual.turnTimeRemaining == remaining, "Rearranging cannot reset the turn clock")
            manual.newGame()
        }

        let starter = model(hand: hand, mustDiscardToStart: true)
        starter.configureTurnTimer(seconds: 60)
        let stockCount = starter.state.stock.count
        expireTimer(starter)
        check(starter.state.players[0].hand.count == hand.count - 1 && starter.state.discard.count == 1
              && starter.state.stock.count == stockCount && starter.state.currentPlayerIndex == 1,
              "The starter's timeout discards immediately without drawing")
        starter.newGame()
        print("PASS: separate player timers, automatic draws/discards, manual resets and starter timeout")

        let run = [card(.five, .hearts, 11), card(.six, .hearts, 12), card(.seven, .hearts, 13)]
        let leftovers = [card(.two, .diamonds, 14), card(.king, .spades, 15)]
        let validDraft = model(hand: run + leftovers, isOpen: true)
        validDraft.configureTurnTimer(seconds: 15)
        validDraft.selected = [11, 12, 13]; validDraft.stageSelection()
        validDraft.selected = [14]
        expireTimer(validDraft)
        check(validDraft.state.table.count == 1 && Set(validDraft.state.table[0].cards.map(\.id)) == [11, 12, 13]
              && validDraft.state.discard.last?.id == 14 && validDraft.error == nil,
              "A complete legal staged turn must be retained when time expires")
        validDraft.newGame()

        let incomplete = model(hand: run + leftovers)
        incomplete.configureTurnTimer(seconds: 15)
        incomplete.actions = [.meld(MeldValidator.options(for: run).first!)]
        check(incomplete.openingPoints == 18, "Fixture must restore a legacy incomplete opening")
        expireTimer(incomplete)
        check(incomplete.state.table.isEmpty && incomplete.actions.isEmpty && !incomplete.state.players[0].isOpen
              && incomplete.state.players[0].hand.count == 4 && incomplete.error == nil,
              "An opening below 51 must roll back before the automatic discard")
        check(Set(incomplete.state.players[0].hand.map(\.id) + incomplete.state.discard.map(\.id)) == [11, 12, 13, 14, 15, 98],
              "Rolling back an incomplete opening must preserve every physical card")
        incomplete.newGame()

        let jokerSet = Meld(kind: .set, slots: [
            MeldSlot(card: card(.nine, .hearts, 70), face: CardFace(rank: .nine, suit: .hearts)),
            MeldSlot(card: .joker(id: 105), face: CardFace(rank: .nine, suit: .clubs)),
            MeldSlot(card: card(.nine, .spades, 71), face: CardFace(rank: .nine, suit: .spades))], ownerIndex: 1)
        let stolen = model(hand: [card(.nine, .clubs, 72)] + leftovers, isOpen: true, table: [jokerSet])
        stolen.configureTurnTimer(seconds: 15)
        stolen.selected = [72]; stolen.add(to: jokerSet)
        check(stolen.hand.contains { $0.id == 105 }, "Fixture must take the table Joker")
        stolen.selected = [14]
        expireTimer(stolen)
        check(stolen.state.table.first?.id == jokerSet.id && stolen.state.table.first?.cards.contains { $0.id == 72 } == true
              && stolen.state.table.first?.cards.contains { $0.id == 105 } == false
              && stolen.state.players[0].hand.contains { $0.id == 105 } && stolen.state.players[0].hand.count == 2
              && stolen.state.discard.last?.id == 14 && stolen.error == nil,
              "Timeout must preserve a legal Joker swap and let the player keep the Joker after discarding another card")
        stolen.newGame()

        let pickup = model(hand: hand, phase: .draw)
        pickup.configureTurnTimer(seconds: 30)
        pickup.draw(.discard)
        expireTimer(pickup)
        check(pickup.state.phase == .draw && pickup.state.discard.last?.id == 98 && pickup.isFinishing
              && !pickup.timerIsRunning, "An unusable pickup returns to the pile before the stock draw")
        try await waitUntil(3) { !pickup.isFinishing }
        check(pickup.state.phase == .action && pickup.state.drawnDiscardID == nil && pickup.hand.last?.id == 99
              && pickup.state.players[0].hand.count == 4 && pickup.turnTimeRemaining == 30 && pickup.timerIsRunning,
              "After the return animation, draw one stock card and grant a fresh discard timer")
        pickup.newGame()
        print("PASS: timeout preserves legal drafts and kept Jokers, rolls back incomplete openings and replaces unusable pickups")

        let bot = model(hand: hand)
        bot.configureTurnTimer(seconds: 15)
        bot.discardCard(hand[0])
        check(bot.isThinking && bot.state.currentPlayerIndex == 1 && bot.state.phase == .draw,
              "Fixture must have a pending computer turn")
        expireTimer(bot)
        check(bot.state.currentPlayerIndex == 1 && bot.state.phase == .action && bot.state.players[1].hand.count == 3
              && bot.turnTimeRemaining == 15, "A computer draw timeout also starts a fresh action allowance")
        expireTimer(bot)
        let afterTimeout = try fingerprint(bot)
        check(bot.state.currentPlayerIndex == 0 && bot.state.phase == .draw && !bot.isThinking,
              "A computer action timeout must return play to the human")
        try await Task.sleep(for: .milliseconds(800))
        check(try fingerprint(bot) == afterTimeout, "Cancelled computer searches must not apply a stale turn later")
        check(bot.cardMotions.filter { $0.source == .stock && $0.destination == .player(1) }.count == 1
              && bot.cardMotions.filter { $0.source == .player(1) && $0.destination == .discard }.count == 1,
              "Computer timeout produces one draw and one discard, without duplicate animation events")
        bot.newGame()

        let dealing = TableModel()
        dealing.animatesDeal = true
        dealing.newGame(turnDuration: 60)
        let dealState = try fingerprint(dealing)
        expireTimer(dealing)
        let afterDealTick = try fingerprint(dealing)
        check(dealing.isDealing && !dealing.timerIsRunning && dealing.dealerTopCard != nil && afterDealTick == dealState,
              "Shuffling and dealing must not consume player time")
        dealing.skipDeal()
        check(dealing.timerIsRunning && dealing.turnTimeRemaining == 60 && dealing.dealerTopCard == nil,
              "Skipping the deal starts a full timer and removes the center deck")
        dealing.updateTurnTimer(now: .now.advanced(by: .seconds(10)))
        dealing.animatesDeal = false
        dealing.newGame(turnDuration: 15)
        check(dealing.turnDuration == 15 && dealing.turnTimeRemaining == 15 && dealing.state.mustDiscardToStart,
              "A new match must replace the old countdown and duration")
        dealing.newGame(keepScores: true)
        check(dealing.turnDuration == 15 && dealing.turnTimeRemaining == 15 && dealing.roundNumber == 2,
              "Next round must retain the selected timer with a fresh allowance")
        dealing.newGame()

        let completeDeal = TableModel()
        var dealCues: [GameSound] = []
        completeDeal.onSound = { dealCues.append($0) }
        completeDeal.animatesDeal = true
        completeDeal.newGame(playerCount: 2, turnDuration: 15)
        let beforeFullDeal = try fingerprint(completeDeal)
        try await waitUntil(12) { completeDeal.dealStage == .collecting }
        check(completeDeal.dealStage == .collecting && !completeDeal.timerIsRunning
              && completeDeal.dealerTopCard == completeDeal.state.stock.last
              && completeDeal.undealt.isEmpty && completeDeal.state.players.map { completeDeal.heldCount($0) } == [15, 14],
              "After dealing, the remaining deck collects into the stock while the clock stays stopped")
        expireTimer(completeDeal)
        let whileCollecting = try fingerprint(completeDeal)
        check(whileCollecting == beforeFullDeal && !completeDeal.timerIsRunning,
              "Clock ticks during deck collection must not draw, discard or alter the dealt game")
        try await waitUntil(3) { !completeDeal.isDealing }
        check(!completeDeal.isDealing && completeDeal.dealerTopCard == nil && completeDeal.timerIsRunning && completeDeal.turnTimeRemaining == 15
              && completeDeal.state.mustDiscardToStart && completeDeal.state.currentPlayerIndex == 0,
              "The starter receives a full timer only when the collected stack has landed")
        check(Array(dealCues.prefix(4)) == [.shuffleBend, .shuffleRiffle, .shuffleBridge, .deckSquare],
              "Bend, riffle, bridge and square cues must follow the visible shuffle phases")
        let dealtCards = completeDeal.state.players.flatMap(\.hand)
        let physicalCards = dealtCards + completeDeal.state.stock + completeDeal.state.discard
        check(dealtCards.count == 29 && physicalCards.count == 106 && Set(physicalCards.map(\.id)).count == 106,
              "The complete animated deal must preserve all 106 physical cards without duplicates")
        check(completeDeal.cardMotions.count == 29 && completeDeal.cardMotions.allSatisfy { $0.source == .dealer }
              && Set(completeDeal.cardMotions.map(\.card.id)) == Set(dealtCards.map(\.id)),
              "Every dealt card must leave the center dealer once, without an extra stock draw")
        completeDeal.animatesDeal = false
        completeDeal.newGame()

        let finished = model(hand: [card(.queen, .diamonds, 25)])
        finished.configureTurnTimer(seconds: 15)
        expireTimer(finished)
        check(finished.state.phase == .finished && !finished.timerIsRunning,
              "A timeout that ends the round must stop its clock")
        let resultState = try fingerprint(finished)
        expireTimer(finished)
        check(try fingerprint(finished) == resultState, "A finished round must ignore later clock ticks")
        print("PASS: computer timeout cancellation, complete dealer/collection sequence, match reset, round duration and finished clocks")
    }
    static func main() async throws {
        let five = card(.five, .hearts, 1), six = card(.six, .hearts, 2), seven = card(.seven, .hearts, 3), eight = card(.eight, .hearts, 4)
        let spare = card(.two, .diamonds, 5), other = card(.nine, .spades, 6)
        let cards = [five, six, seven, eight, spare, other]

        let moving = model(hand: cards)
        let original = try fingerprint(moving)
        moving.selected = [spare.id]
        check(moving.moveCards([moving.dragPayload(for: five)], to: 0), "Single card should insert at the front")
        check(moving.hand.first == five && moving.handGroups.isEmpty && moving.selected.isEmpty,
              "Free insertion must clear the old selection without creating a group")
        check(moving.moveCards([moving.dragPayload(for: five)], to: moving.hand.count), "Single card should insert at the end")
        check(moving.hand.last == five, "End insertion used the wrong boundary")
        moving.selected = [1, 2, 3]
        let stablePacket = moving.hand.filter { moving.selected.contains($0.id) }.map(\.id)
        check(moving.moveCards([moving.dragPayload(for: five)], to: 0), "Selected packet should move together")
        check(Array(moving.hand.prefix(3)).map(\.id) == stablePacket && moving.selected.isEmpty,
              "Packet insertion must preserve relative order, then deselect the moved cards")
        check(moving.moveCards(["konkan:1,2,3,4"], to: moving.hand.count), "Four-card legal run should remain freely movable")
        check(moving.hand.count == 6 && moving.visibleTable.isEmpty && moving.visibleFinishedMelds.isEmpty, "Valid run drag must remain private")
        try noPlay(moving, before: original, "Single/packet insertion")
        print("PASS: free front/end insertion and stable selected packets never auto-meld")

        let switching = model(hand: cards)
        let beforeSwitch = try fingerprint(switching), beforeOrder = switching.hand.map(\.id)
        switching.selected = [beforeOrder[0], beforeOrder[4]]
        switching.switchSelected()
        var expected = beforeOrder; expected.swapAt(0, 4)
        check(switching.hand.map(\.id) == expected && switching.selected.isEmpty,
              "Switch2 must exchange exactly the two chosen positions and clear their selection")
        switching.selected = [beforeOrder[0]]; switching.switchSelected()
        check(switching.hand.map(\.id) == expected && switching.selected == [beforeOrder[0]],
              "Rejected one-card Switch must preserve the order and selection")
        switching.selected = [1, 2, 3]; switching.switchSelected()
        check(switching.hand.map(\.id) == expected && switching.selected == [1, 2, 3],
              "Rejected three-card Switch must preserve the order and selection")
        try noPlay(switching, before: beforeSwitch, "Switch2")
        print("PASS: Switch2 swaps exactly two positions without spending a turn")

        let grouping = model(hand: cards)
        let beforeGroup = try fingerprint(grouping)
        let selectedIDs: Set<Int> = [1, 2, 6]
        let groupOrder = grouping.hand.filter { selectedIDs.contains($0.id) }.map(\.id)
        grouping.selected = selectedIDs; grouping.groupSelectedAtFront()
        check(Array(grouping.hand.prefix(3)).map(\.id) == groupOrder && grouping.selected.isEmpty, "Group button must move stable selected order to the front")
        let persistentGroups = grouping.handGroups
        check(groupIDs(grouping, containing: five) == selectedIDs, "Explicit group must retain persistent highlight")
        check(grouping.dragPayload(for: five) == "konkan:1", "An unselected grouped card must remain independently movable")
        _ = grouping.moveCards([grouping.dragPayload(for: five)], to: grouping.hand.count)
        check(grouping.hand.last == five && grouping.handGroups == persistentGroups, "Free movement must preserve existing group membership")
        grouping.select(spare); grouping.clearSelection()
        check(grouping.handGroups == persistentGroups, "Transient selection must not clear persistent grouping")
        try noPlay(grouping, before: beforeGroup, "Private explicit grouping")
        print("PASS: explicit grouping persists while individual cards remain freely movable")

        let invalid = model(hand: cards)
        invalid.selected = [1, 2]; invalid.groupSelectedAtFront(); invalid.selected = [5]
        let invalidState = try fingerprint(invalid), invalidOrder = invalid.hand.map(\.id), invalidGroups = invalid.handGroups, invalidSelection = invalid.selected
        for payloads in [["hello"], ["konkan:"], ["konkan:99999"], ["konkan:1,99999"], ["konkan:abc"], ["konkan:1,1"], ["konkan:1", "foreign"]] {
            check(!invalid.moveCards(payloads, to: 0), "Malformed/foreign/duplicate payload must be rejected")
            check(invalid.hand.map(\.id) == invalidOrder && invalid.handGroups == invalidGroups && invalid.selected == invalidSelection, "Rejected payload changed private UI state")
            try noPlay(invalid, before: invalidState, "Rejected payload")
        }
        check(!invalid.moveCards(["konkan:1"], to: -1) && !invalid.moveCards(["konkan:1"], to: invalid.hand.count + 1), "Invalid insertion boundaries must be rejected")
        check(!invalid.dropCards(["konkan:1"]), "A drop with no destination must not play a card")
        check(invalid.selected == invalidSelection, "Rejected boundaries and destinations must retain the selection")
        print("PASS: malformed payloads and invalid boundaries are rejected atomically")

        let invalidMeld = model(hand: cards)
        invalidMeld.selected = [five.id, spare.id, other.id]
        invalidMeld.error = "An earlier warning"
        var invalidMeldSounds: [GameSound] = []
        invalidMeld.onSound = { invalidMeldSounds.append($0) }
        let beforeInvalidMeld = try fingerprint(invalidMeld)
        invalidMeld.stageSelection()
        check(invalidMeldSounds == [.invalid] && invalidMeld.error == nil,
              "An invalid meld must play only its rejection sound, with no visible warning")
        check(invalidMeld.selected == [five.id, spare.id, other.id],
              "An invalid meld must retain the selected cards so the player can adjust them")
        try noPlay(invalidMeld, before: beforeInvalidMeld, "Sound-only invalid meld")
        print("PASS: invalid melds give sound-only feedback without changing cards or selection")

        let deck = Deck.standard()
        let copies = deck.filter { $0.rank == .seven && $0.suit == .hearts }
        let duplicateFaces = model(hand: copies + Array(deck.filter { $0.rank == .king && $0.suit != .hearts }.prefix(2)))
        let beforeCopies = try fingerprint(duplicateFaces)
        duplicateFaces.selected = Set(copies.map(\.id)); duplicateFaces.groupSelectedAtFront()
        check(Set(duplicateFaces.hand.prefix(2).map(\.id)) == Set(copies.map(\.id)), "Same-face red/blue copies must remain two physical cards")
        check(Set(duplicateFaces.hand.map(\.id)).count == 4, "Moving duplicate faces must not collapse identity")
        try noPlay(duplicateFaces, before: beforeCopies, "Duplicate-face packet")
        print("PASS: two-deck copies remain distinct during movement and grouping")

        for opponentTurn in [false, true] {
            let arranging = model(hand: cards, phase: opponentTurn ? .action : .draw, currentPlayerIndex: opponentTurn ? 1 : 0)
            arranging.isThinking = opponentTurn
            let beforeArrange = try fingerprint(arranging)
            arranging.selected = [1, 3]; arranging.groupSelectedAtFront()
            _ = arranging.moveCards([arranging.dragPayload(for: five)], to: arranging.hand.count)
            arranging.selected = [2, 6]; arranging.switchSelected()
            arranging.stageSelection(); arranging.meldAll(); arranging.meldReady(at: 0); arranging.discardCard(spare); arranging.finishHand()
            check(arranging.canArrange && !arranging.canMeld && !arranging.canFinishHand, "Off-turn arrangement must not enable gameplay actions")
            try noPlay(arranging, before: beforeArrange, "Draw/AI-turn arrangement")
            arranging.selected = [1, 4]
            arranging.toggleSort()
            check(arranging.handGroups.isEmpty && arranging.selected.isEmpty, "Sorting must clear manual groups and transient selection")
        }
        print("PASS: draw and opponent turns permit arrangement while gameplay actions stay blocked")

        let run = MeldValidator.options(for: [five, six, seven]).first!
        let adding = model(hand: [eight, spare, other], isOpen: true, table: [run])
        let beforeAdd = try fingerprint(adding)
        check(adding.dropCards(["konkan:4"], meld: run), "Open player must be able to add to an active table run by drop")
        check(adding.actions.count == 1 && adding.draft.table[0].cards.count == 4 && adding.hand.count == 2, "Table drop must stage the actual legal addition")
        check(try fingerprint(adding) == beforeAdd, "Table drop must wait for final discard before committing")
        adding.clearDraft(); check(adding.hand.count == 3 && adding.state.table[0].cards.count == 3, "Undo must restore a staged table addition")
        for blocked in [model(hand: [eight, spare, other], table: [run]), model(hand: [eight, spare, other], isOpen: true, table: [run], phase: .draw), model(hand: [eight, spare, other], isOpen: true, table: [run], currentPlayerIndex: 1)] {
            let before = try fingerprint(blocked)
            check(!blocked.dropCards(["konkan:4"], meld: run), "Closed/draw/off-turn players cannot add by dropping")
            try noPlay(blocked, before: before, "Blocked table addition")
        }
        print("PASS: active-table drops stage additions only for an open player on their turn")

        let queens = deck.filter { $0.rank == .queen && $0.deckColor == .red }
        let completedSet = MeldValidator.options(for: queens).first!
        let archived = model(hand: [deck.first { $0.rank == .queen && $0.suit == .hearts && $0.deckColor == .blue }!, spare, other], isOpen: true, archived: [completedSet])
        let beforeArchived = try fingerprint(archived)
        check(!archived.dropCards([archived.dragPayload(for: archived.hand.first!)], meld: completedSet), "Completed sets cannot accept further cards")
        check(try fingerprint(archived) == beforeArchived && archived.actions.isEmpty && archived.visibleFinishedMelds.count == 1, "Rejected archived add must preserve the archive")
        print("PASS: completed-set archive remains visible and rejects additions")

        let queenCards = [deck.first { $0.rank == .queen && $0.suit == .spades && $0.deckColor == .red }!, deck.first { $0.rank == .queen && $0.suit == .hearts && $0.deckColor == .blue }!, deck.first { $0.rank == .queen && $0.suit == .clubs && $0.deckColor == .red }!]
        let ready = model(hand: queenCards + [spare, other])
        let beforeReady = try fingerprint(ready)
        // Suit order holds them apart: Q♣ 2♦ 9♠ Q♠ Q♥. Cards in different places never count.
        check(ready.readyMelds.isEmpty && ready.preparedPoints == 0...0 && queenCards.allSatisfy { ready.readyMeldIndex(for: $0) == nil }, "Queens in different places must not count")
        _ = ready.moveCards([ready.dragPayload(for: queenCards[2])], to: ready.hand.count)
        check(ready.handGroups.isEmpty && ready.readyMelds.count == 1 && ready.preparedPoints == 30...30 && ready.readyRanges == [2..<5], "Three Queens side by side must show one ready 30-point set without grouping")
        check(queenCards.allSatisfy { ready.readyMeldIndex(for: $0) != nil }, "Every ready Queen needs its matching highlight")
        let readyIDs = ready.readyMelds.map(\.id)
        ready.selected = [spare.id]; ready.clearSelection()
        check(ready.readyMelds.map(\.id) == readyIDs, "Selection alone must reuse the cached ready analysis")
        _ = ready.moveCards([ready.dragPayload(for: spare)], to: 3)
        check(ready.readyMelds.isEmpty && ready.preparedPoints == 0...0, "Splitting the Queens apart must stop counting them")
        try noPlay(ready, before: beforeReady, "Adjacent ready highlight")
        let pair = model(hand: [five, six, spare, other])
        check(pair.readyMelds.isEmpty && pair.preparedPoints == 0...0, "Two-card pairs must not count as ready melds")
        let joker = model(hand: [card(.two, .hearts, 11), card(.three, .hearts, 12), .joker(id: 104), spare, other])
        check(joker.preparedPoints == 9...9 && !joker.showingMeldChoice, "An adjacent Joker should take its best value without playing anything")

        // The reported hand: only Q♥ K♥ Joker sit together, so it is worth 31, not 79.
        func face(_ rank: Rank, _ suit: Suit) -> Card { deck.first { $0.rank == rank && $0.suit == suit && $0.deckColor == .red }! }
        let reported = [face(.queen, .hearts), face(.king, .hearts), .joker(id: 104), face(.two, .clubs), face(.seven, .clubs), face(.nine, .clubs),
                        face(.queen, .spades), face(.six, .diamonds), face(.eight, .diamonds), face(.nine, .spades), face(.ace, .hearts),
                        face(.three, .spades), face(.five, .hearts), .joker(id: 105)]
        let screenshot = model(hand: reported)
        for card in reported { _ = screenshot.moveCards([screenshot.dragPayload(for: card)], to: screenshot.hand.count) }
        check(screenshot.hand == reported, "Fixture must reproduce the reported order")
        check(screenshot.preparedPoints == 30...30 && screenshot.readyRanges == [0..<3], "Reported hand must count only its adjacent Q♥ K♥ Joker (Ace counts 10)")

        // A manual group edge splits blocks: 7♥ 8♥ 9♥ | 9♣ 9♠ keeps the grouped run.
        let nines = model(hand: [card(.seven, .hearts, 21), card(.eight, .hearts, 22), card(.nine, .hearts, 23), card(.nine, .clubs, 25), other])
        for id in [21, 22, 23, 25, 6] { _ = nines.moveCards(["konkan:\(id)"], to: nines.hand.count) }
        check(nines.preparedPoints == 27...27 && nines.readyRanges == [2..<5], "Ungrouped, the adjacent 27-point set wins the tie")
        nines.selected = [21, 22, 23]; nines.groupSelectedAtFront()
        check(nines.preparedPoints == 24...24 && nines.readyRanges == [0..<3], "A grouped run keeps its 9♥ inside the group")
        print("PASS: only adjacent cards count; groups bound blocks; the reported hand is worth 31")

        let first = [card(.seven, .hearts, 21), card(.eight, .hearts, 22), card(.nine, .hearts, 23)]
        let second = [card(.eight, .clubs, 24), card(.nine, .clubs, 25), card(.ten, .clubs, 26)]
        let opening = model(hand: first + second + [spare, other])
        let beforeOpening = try fingerprint(opening)
        check(opening.preparedPoints == 51...51 && !opening.human.isOpen, "Ready51 points must remain informational until explicit play")
        opening.selected = [21, 22, 23]; opening.stageSelection()
        check(!opening.canMeldSelection && !opening.human.isOpen && opening.visibleTable.isEmpty && opening.openingPoints == 0 && opening.preparedPoints == 51...51,
              "An unrelated ready group cannot authorize a selected drop below 51")
        opening.meldAll()
        check(opening.human.isOpen && opening.visibleTable.count == 2, "A combined 51-point opening must appear in one batch")
        check(try fingerprint(opening) == beforeOpening, "Opening must not commit before discard")
        opening.clearDraft(); check(opening.hand.count == 8 && opening.actions.isEmpty, "Undo must restore all prepared cards")
        // The entire first visible drop must reach 51. Individual small chips remain private.
        let all = model(hand: first + second + [spare, other])
        check(all.canMeldReady, "51 ready points must offer Meld all")
        all.meldAll()
        check(all.human.isOpen && all.visibleTable.count == 2 && all.readyMelds.isEmpty && all.hand.count == 2, "Meld all must lay both ready groups and open")
        let oneByOne = model(hand: first + second + [spare, other])
        oneByOne.meldReady(at: 0)
        check(!oneByOne.human.isOpen && oneByOne.visibleTable.isEmpty && oneByOne.canMeldReady && !oneByOne.canMeldReady(at: 0),
              "A small ready chip cannot expose part of the opening")
        let short = model(hand: first + [spare, other])
        check(!short.canMeldReady, "Below 51 an unopened player gets no Meld buttons")
        short.meldAll(); short.meldReady(at: 0)
        check(short.actions.isEmpty, "Meld all / Meld must do nothing below 51")
        let jokerOpeningCards = first + [card(.queen, .hearts, 80), card(.queen, .spades, 81), .joker(id: 104), spare]
        let jokerOpening = arranged(model(hand: jokerOpeningCards), jokerOpeningCards)
        let beforeJokerOpening = try fingerprint(jokerOpening)
        jokerOpening.meldAll()
        check(jokerOpening.showingMeldChoice && jokerOpening.actions.isEmpty && jokerOpening.visibleTable.isEmpty && jokerOpening.hand == jokerOpeningCards,
              "A mixed natural/Joker opening stays in hand while its Joker face is unresolved")
        jokerOpening.showingMeldChoice = false
        try noPlay(jokerOpening, before: beforeJokerOpening, "Cancel opening Joker choice")
        jokerOpening.meldAll()
        jokerOpening.stage(jokerOpening.options[0])
        check(jokerOpening.human.isOpen && jokerOpening.openingPoints == 54 && jokerOpening.actions.count == 2,
              "The chosen Joker group and natural group open together at 54")
        let doubleJokerCards = [card(.queen, .hearts, 80), card(.queen, .spades, 81), Card.joker(id: 104),
                                card(.king, .hearts, 82), card(.king, .spades, 83), Card.joker(id: 105), spare]
        let doubleJoker = arranged(model(hand: doubleJokerCards), doubleJokerCards)
        doubleJoker.meldAll()
        check(doubleJoker.showingMeldChoice && doubleJoker.actions.isEmpty, "Both Joker groups wait for choices")
        doubleJoker.stage(doubleJoker.options[0])
        check(doubleJoker.showingMeldChoice && doubleJoker.actions.isEmpty && doubleJoker.hand == doubleJokerCards,
              "The first Joker choice cannot expose part of a two-choice opening")
        doubleJoker.stage(doubleJoker.options[0])
        check(!doubleJoker.showingMeldChoice && doubleJoker.human.isOpen && doubleJoker.openingPoints == 60 && doubleJoker.actions.count == 2,
              "The second Joker choice publishes the entire 60-point opening")
        // Reported: J♦ J♣ grouped, J♥ beside them — the three Jacks must count.
        let jacks = model(hand: [card(.jack, .diamonds, 60), card(.jack, .clubs, 61), card(.jack, .hearts, 62), card(.ten, .clubs, 63),
                                 card(.five, .diamonds, 64), card(.six, .diamonds, 65), card(.seven, .diamonds, 66)])
        for id in 60...66 { _ = jacks.moveCards(["konkan:\(id)"], to: jacks.hand.count) }
        jacks.selected = [60, 61]; jacks.groupSelectedAtFront()
        check(jacks.preparedPoints == 48...48 && jacks.readyRanges == [0..<3, 4..<7], "A two-card group must not stop three adjacent Jacks from counting")
        print("PASS: opening drops reach 51 atomically; unrelated ready groups cannot authorize smaller chips")

        let finishing = try perfectModel()
        check(finishing.canFinishHand && finishing.handPlan?.declaresHand == true && finishing.finishIsKonkan, "Exact14-card completion must enable Hand (Konkan)")
        let alreadyOpen = try perfectModel(opened: true)
        check(!alreadyOpen.canFinishHand && alreadyOpen.handPlan == nil && !alreadyOpen.finishIsKonkan,
              "A previously opened player gets no automatic Win suggestion")
        finishing.finishHand()
        check(finishing.isFinishing && !finishing.canAct && !finishing.canFinishHand, "Your controls wait while the finish plays out")
        try await waitUntil { finishing.state.phase == .finished }
        check(finishing.state.phase == .finished && finishing.hand.isEmpty && finishing.state.result?.isPerfect == true, "Hand must meld and make the final discard")
        check(!finishing.showsResult, "The result waits for the last card to land")
        try await waitUntil { finishing.showsResult }
        check(finishing.showsResult, "Then the round result shows")
        check(finishing.state.result?.scoreChanges == [0, 200, 18] && finishing.scores == [0, 200, 18], "Hand doubles only unopened opponents")
        check(finishing.cardMotions.contains { $0.source == .player(0) && $0.destination == .discard && !$0.faceDown }, "Hand's final discard requires a visible motion event")
        let placements = finishing.cardMotions.filter { motion in
            switch motion.destination { case .table, .finished: true; default: false }
        }
        check(placements.count == 14 && Set(placements.map { $0.card.id }).count == 14 && placements.allSatisfy { !$0.faceDown && $0.source == .player(0) }, "Hand must animate each of its14 public placements exactly once")
        check(finishing.cardMotions.last?.destination == .discard, "Final discard must follow all Hand placements")
        // Ordinary finishes remain manual: the player chooses each Ta7shi and final discard.
        let ta7shiFinish = try perfectModel(opened: true)
        for ids in [[1, 2, 3, 4], [6, 7, 8], [9, 10, 11], [12, 13, 14]] { ta7shiFinish.selected = Set(ids); ta7shiFinish.stageSelection() }
        check(ta7shiFinish.human.isOpen && ta7shiFinish.hand.count == 2 && !ta7shiFinish.canFinishHand && ta7shiFinish.handPlan == nil,
              "A finish requiring Ta7shi gets no automatic Win suggestion")
        let finishingHearts = ta7shiFinish.visibleTable.first { $0.cards.contains { $0.id == 1 } }!
        ta7shiFinish.selected = [5]; ta7shiFinish.add(to: finishingHearts)
        ta7shiFinish.discardCard(card(.four, .diamonds, 15))
        check(ta7shiFinish.state.phase == .finished && ta7shiFinish.state.result?.isPerfect == false,
              "Manually adding and discarding must still finish the round normally")
        // Staged melds remove Hand; the last card is thrown explicitly.
        let stagedFinish = try perfectModel()
        stagedFinish.meldAll()
        check(stagedFinish.hand.count == 1 && !stagedFinish.canFinishHand && stagedFinish.handPlan == nil,
              "Even one remaining discard must not produce an automatic Win button")
        stagedFinish.discardCard(card(.four, .diamonds, 15))
        check(stagedFinish.state.phase == .finished && stagedFinish.state.result?.isPerfect == false,
              "Explicitly discarding after manual melds finishes normally")
        let openedFinish = try perfectModel(opened: true)
        check(!openedFinish.canFinishHand && openedFinish.handPlan == nil, "Previously opened hands require manual play")
        openedFinish.meldAll(); openedFinish.discardCard(card(.four, .diamonds, 15))
        try await waitUntil { openedFinish.showsResult }
        check(openedFinish.state.result?.isPerfect == false && openedFinish.scores == [0, 100, 18], "A manually finished opened hand uses normal penalties")
        let archiveFinish = arranged(model(hand: queens + [spare], isOpen: true), queens + [spare])
        check(!archiveFinish.canFinishHand && archiveFinish.handPlan == nil, "An opened set-and-discard finish has no Win shortcut")
        let finishStart = archiveFinish.cardMotions.count
        archiveFinish.selected = Set(queens.map(\.id)); archiveFinish.stageSelection()
        let sawWholeSet = archiveFinish.visibleTable.contains { $0.cards.count == 4 }
        archiveFinish.discardCard(spare)
        for _ in 0..<250 where archiveFinish.state.phase != .finished {
            try await Task.sleep(for: .milliseconds(20))
        }
        check(sawWholeSet, "The four queens first show whole on the table")
        check(archiveFinish.visibleFinishedMelds.isEmpty && archiveFinish.visibleTable.isEmpty && queens.allSatisfy(archiveFinish.state.discard.contains), "Then the completed set goes into the discard pile")
        let archiveFlights = archiveFinish.cardMotions.filter { $0.destination == .discard && queens.contains($0.card) }
        check(archiveFlights.count == 4 && archiveFlights.allSatisfy { !$0.faceDown }, "Completed-set finish should emit four face-up archive flights")
        let finishMoves = Array(archiveFinish.cardMotions.dropFirst(finishStart))
        let landed = finishMoves.firstIndex { motion in if case .table = motion.destination { return queens.contains(motion.card) }; return false } ?? -1
        let piled = finishMoves.firstIndex { motion in if case .table = motion.source { return motion.destination == .discard }; return false } ?? -1
        check(landed >= 0 && landed < piled && finishMoves.last?.card.id == spare.id && finishMoves.last?.destination == .discard,
              "A finishing set lands on the table, then goes to the pile, then the last card is thrown")
        try await waitUntil { archiveFinish.showsResult }
        check(archiveFinish.showsResult, "The round result shows after the last card")

        // Readiness may outline groups, but ordinary finishes never produce a Win hint.
        let tens = [card(.ten, .clubs, 40), card(.ten, .diamonds, 41), card(.ten, .hearts, 42)]
        let threeQueens = [card(.queen, .clubs, 43), card(.queen, .spades, 44), card(.queen, .hearts, 45)]
        let nineHearts = card(.nine, .hearts, 46), tenSpades = card(.ten, .spades, 47)
        let apart = arranged(model(hand: tens + threeQueens + [nineHearts, tenSpades], isOpen: true), tens + threeQueens + [nineHearts, tenSpades])
        check(apart.readyMelds.count == 2 && !apart.canFinishHand && apart.handPlan == nil, "Scattered cards get no Win suggestion")
        _ = apart.moveCards(["konkan:47"], to: 3)
        check(apart.readyRanges.first == 0..<4 && !apart.canFinishHand && apart.handPlan == nil,
              "Putting all four 10s together still requires manual play after opening")
        apart.meldAll(); apart.discardCard(nineHearts)
        try await waitUntil { apart.state.phase == .finished }
        check(apart.state.phase == .finished && apart.state.result?.isPerfect == false,
              "Manual melds and the last discard must finish the arranged opened hand")
        let tableTens = Meld(kind: .set, slots: tens.map { MeldSlot(card: $0, face: $0.face!) }, ownerIndex: 1)
        let onTable = arranged(model(hand: threeQueens + [nineHearts, tenSpades], isOpen: true, table: [tableTens]), threeQueens + [nineHearts, tenSpades])
        check(!onTable.canFinishHand && onTable.handPlan == nil, "Table additions must not suggest an automatic Win")
        onTable.selected = [43, 44, 45]; onTable.stageSelection()
        onTable.selected = [47]; onTable.add(to: tableTens)
        onTable.discardCard(nineHearts)
        try await waitUntil { onTable.state.phase == .finished }
        check(onTable.state.phase == .finished && onTable.state.result?.isPerfect == false,
              "The player can finish by explicitly melding, adding and discarding")
        let unopened = arranged(model(hand: threeQueens + [nineHearts, tenSpades], table: [tableTens]), threeQueens + [nineHearts, tenSpades])
        check(!unopened.canFinishHand, "Below 51 an unopened player cannot finish")
        print("PASS: exact Hand finish, archive flights and bonus scope are atomic")

        let starting = model(hand: cards, mustDiscardToStart: true)
        let beforeStarting = try fingerprint(starting)
        starting.selected = [1, 2, 3]; starting.groupSelectedAtFront(); starting.stageSelection(); starting.meldAll(); starting.finishHand()
        check(starting.canArrange && starting.canAct && !starting.canMeld && !starting.canFinishHand, "Starter may arrange/discard but cannot meld or Hand before the first discard")
        try noPlay(starting, before: beforeStarting, "Mandatory first discard")
        starting.discardCard(spare)
        check(starting.state.discard.map(\.id) == [spare.id] && !starting.state.mustDiscardToStart, "First discard must start the public pile")
        starting.newGame()
        print("PASS: mandatory first discard blocks both explicit meld and Hand shortcuts")

        // Reported: Narin's 9♥ Joker(9♣) 9♠. Putting the real 9♣ on it takes the Joker;
        // the other suit completes the set and all four cards (the Joker too) go into the discard pile.
        let jokerSet = Meld(kind: .set, slots: [MeldSlot(card: card(.nine, .hearts, 70), face: CardFace(rank: .nine, suit: .hearts)),
                                                MeldSlot(card: .joker(id: 105), face: CardFace(rank: .nine, suit: .clubs)),
                                                MeldSlot(card: card(.nine, .spades, 71), face: CardFace(rank: .nine, suit: .spades))], ownerIndex: 1)
        let taker = model(hand: [card(.nine, .clubs, 72), card(.five, .diamonds, 73), card(.six, .diamonds, 74), spare], isOpen: true, table: [jokerSet])
        taker.selected = [72]; taker.add(to: jokerSet)
        check(taker.error == nil && taker.hand.contains { $0.id == 105 } && taker.visibleTable[0].cards.contains { $0.id == 72 }, "+ with the Joker's exact card must take the Joker")
        check(taker.cardMotions.contains { $0.card.id == 105 && $0.destination == .player(0) }, "The taken Joker must fly into your hand")

        // Once open, taking a table Joker does not require remelding it before the final discard.
        let keeperAfterPickup = model(hand: [card(.nine, .clubs, 72), card(.five, .diamonds, 73), card(.six, .diamonds, 74), spare],
                                      isOpen: true, table: [jokerSet], phase: .draw)
        keeperAfterPickup.draw(.discard)
        keeperAfterPickup.selected = [72]; keeperAfterPickup.add(to: jokerSet)
        keeperAfterPickup.discardCard(spare)
        check(keeperAfterPickup.error == nil && keeperAfterPickup.state.currentPlayerIndex == 1
              && keeperAfterPickup.state.phase == .draw && keeperAfterPickup.state.discard.last == spare,
              "An open player may take a public discard, replace a table Joker and legally discard another card")
        check(Set(keeperAfterPickup.state.players[0].hand.map(\.id)) == [73, 74, 98, 105]
              && keeperAfterPickup.state.table.first?.cards.contains { $0.id == 72 } == true
              && keeperAfterPickup.state.table.first?.cards.contains { $0.id == 105 } == false,
              "The committed swap leaves its exact natural on the table and keeps both the Joker and the different picked-up card")
        keeperAfterPickup.newGame()

        let closedTaker = model(hand: [card(.nine, .clubs, 72), spare, other], table: [jokerSet], phase: .draw)
        closedTaker.draw(.discard)
        closedTaker.selected = [72]
        let beforeClosedSwap = try fingerprint(closedTaker)
        check(!closedTaker.dropCards(["konkan:72"], meld: jokerSet) && !closedTaker.hand.contains { $0.id == 105 },
              "An unopened player still cannot take the table Joker before opening")
        try noPlay(closedTaker, before: beforeClosedSwap, "Unopened Joker replacement")
        let completer = model(hand: [card(.nine, .diamonds, 75), spare, other], isOpen: true, table: [jokerSet])
        check(completer.dropCards(["konkan:75"], meld: jokerSet), "Another suit may be dropped onto the set")
        check(completer.draft.table.isEmpty && Set(completer.draft.discard.suffix(4).map(\.id)) == [70, 71, 75, 105], "The completed set goes into the discard pile")
        check(completer.isLingering(jokerSet.id) && completer.visibleTable.first?.cards.count == 4 && !completer.visibleDiscard.contains { $0.id == 75 },
              "It first shows whole on the table, with its fourth card")
        check(completer.cardMotions.last.map { $0.card.id == 75 && $0.destination == .table(jokerSet.id) } == true, "The fourth card lands on the set first")
        try await Task.sleep(for: .milliseconds(1_300))
        check(!completer.isLingering(jokerSet.id) && completer.visibleTable.isEmpty && Set(completer.visibleDiscard.suffix(4).map(\.id)) == [70, 71, 75, 105],
              "Then the set leaves the table")
        check(completer.cardMotions.filter { $0.source == .table(jokerSet.id) && $0.destination == .discard }.count == 4, "All four cards then fly into the discard pile")
        completer.clearDraft()
        check(completer.visibleTable.count == 1 && completer.hand.contains { $0.id == 75 }, "Undo brings the set back to the table")
        // Undo while the set still shows: the fourth card flies straight back to the hand.
        check(completer.dropCards(["konkan:75"], meld: jokerSet) && completer.isLingering(jokerSet.id), "The set lingers again")
        completer.clearDraft()
        check(completer.lingeringSets.isEmpty && completer.visibleTable.first?.cards.count == 3 && completer.hand.contains { $0.id == 75 }
              && completer.cardMotions.last.map { $0.card.id == 75 && $0.source == .table(jokerSet.id) && $0.destination == .player(0) } == true,
              "Undo during the pause returns the fourth card to the hand")
        check(completer.dropCards(["konkan:75"], meld: jokerSet) && completer.isLingering(jokerSet.id), "The set lingers once more")
        completer.discardCard(spare)
        check(completer.isFinishing && completer.lingeringSets.isEmpty && completer.state.currentPlayerIndex == 0,
              "A throw during the pause waits: the set goes into the pile first")
        try await waitUntil { !completer.isFinishing }
        check(completer.state.discard.last?.id == spare.id && completer.state.currentPlayerIndex == 1, "Then the throw lands on top")
        // Laying a set with a Joker asks which suit the Joker stands for.
        let chooser = model(hand: [card(.queen, .hearts, 80), card(.queen, .spades, 81), .joker(id: 104), card(.five, .clubs, 82),
                                   card(.six, .clubs, 83), card(.seven, .clubs, 84), card(.eight, .clubs, 85), spare], isOpen: true)
        for id in [80, 81, 104, 82, 83, 84, 85, 5] { _ = chooser.moveCards(["konkan:\(id)"], to: chooser.hand.count) }
        chooser.meldAll()
        check(chooser.showingMeldChoice && chooser.options.count == 2 && chooser.visibleTable.isEmpty && chooser.actions.isEmpty,
              "Meld all keeps its groups private until the Joker's suit is chosen")
        let diamonds = chooser.options.first { $0.slots.contains { $0.card.isJoker && $0.face.suit == .diamonds } }!
        chooser.stage(diamonds)
        check(!chooser.showingMeldChoice && chooser.visibleTable.count == 2 && chooser.visibleTable.contains { $0.slots.contains { $0.card.isJoker && $0.face == CardFace(rank: .queen, suit: .diamonds) } }, "The chosen suit is the Joker's card")
        print("PASS: a Joker goes to whoever lays its exact card; completed sets go into the discard pile; set Jokers get a chosen suit")

        // A drawn card lands at the right end; the rest of the arrangement stays put.
        for source in [DrawSource.stock, .discard] {
            let drawing = model(hand: cards, phase: .draw)
            let before = drawing.hand.map(\.id)
            drawing.selected = [five.id, six.id]
            drawing.draw(source)
            let drawnID = source == .stock ? 99 : 98
            check(drawing.hand.last?.id == drawnID && Array(drawing.hand.dropLast()).map(\.id) == before, "A card drawn from the \(source) must join the right end of the hand")
            check(drawing.selected.isEmpty, "A successful \(source) draw must clear the previous selection")
            let flight = drawing.cardMotions.last!
            check(flight.destination == .player(0) && !flight.endsFaceDown && flight.startsFaceDown == (source == .stock), "Your draw must fly in and land face up")
        }
        let rejectedDraw = model(hand: cards)
        rejectedDraw.selected = [five.id, six.id]
        let beforeRejectedDraw = try fingerprint(rejectedDraw)
        rejectedDraw.draw(.stock)
        check(rejectedDraw.selected == [five.id, six.id] && rejectedDraw.error != nil,
              "A draw rejected outside the draw phase must retain the selection")
        check(try fingerprint(rejectedDraw) == beforeRejectedDraw, "A rejected draw must leave the engine unchanged")
        print("PASS: drawn cards fly to the right end of the hand")

        // Dragging one card onto the discard pile discards it; packets and off-phase drops snap back.
        let dropping = model(hand: cards)
        check(!dropping.dropDiscard(["konkan:1,2"]) && dropping.error != nil && dropping.state.discard.last?.id == 98, "Two cards cannot be dropped on the discard pile")
        check(!dropping.dropDiscard(["konkan:99999"]) && dropping.state.discard.last?.id == 98, "A foreign card cannot be dropped on the discard pile")
        check(dropping.dropDiscard(["konkan:\(spare.id)"]) && dropping.state.discard.last?.id == spare.id && dropping.state.currentPlayerIndex == 1, "One card dropped on the pile is discarded")
        check(dropping.cardMotions.last?.card.id == spare.id && dropping.cardMotions.last?.destination == .discard, "A dropped discard still reports its move")
        let drawPhase = model(hand: cards, phase: .draw)
        check(!drawPhase.dropDiscard(["konkan:\(spare.id)"]) && drawPhase.state.discard.last?.id == 98, "No discard by drop before drawing")
        print("PASS: one card dragged onto the discard pile is discarded under the normal rules")

        // An unusable discard pickup goes back on the pile (with any staged cards), then the stock is drawn.
        let putBack = model(hand: cards, phase: .draw)
        let orderBefore = putBack.hand.map(\.id)
        putBack.draw(.discard)
        putBack.selected = [1, 2, 3]; putBack.stageSelection()
        putBack.selected = [5]; putBack.discard()
        check(putBack.error?.contains("Put back") == true && putBack.state.phase == .action, "A rejected pickup turn must point to Put back")
        putBack.undoDraw()
        check(putBack.state.phase == .draw && putBack.state.discard.last?.id == 98 && putBack.actions.isEmpty && putBack.hand.map(\.id) == orderBefore,
              "Put back must return the card, clear staged moves and restore the draw phase and hand")
        check(putBack.cardMotions.last?.card.id == 98 && putBack.cardMotions.last?.destination == .discard, "Put back must fly the card onto the discard pile")
        check(putBack.isFinishing && !putBack.isHumanTurn, "While the card flies back, your controls wait")
        try await waitUntil(3) { !putBack.isFinishing }
        check(putBack.hand.last?.id == 99 && putBack.state.phase == .action && putBack.state.drawnDiscardID == nil,
              "Then the stock card is drawn for you: the same discard cannot be taken again")
        print("PASS: an unusable discard pickup can be put back before drawing from the stock")

        // Table rule: an unopened player who takes the discard may open with other cards and keep it.
        let keeper = model(hand: first + second + [spare, other], phase: .draw)
        keeper.draw(.discard)
        check(keeper.notice.contains("may stay in your hand"), "The pickup notice explains the rule")
        keeper.meldAll()
        keeper.selected = [spare.id]; keeper.discard()
        check(keeper.error == nil && keeper.state.players[0].isOpen && keeper.state.players[0].hand.contains { $0.id == 98 },
              "Opening with other cards keeps the picked-up card in hand")
        keeper.newGame()
        print("PASS: an unopened player may keep a discard pickup when opening with other cards")

        // Keyboard shortcuts: D draw, S switch, G group (in pick order), M meld, B put back.
        let keys = model(hand: [card(.three, .clubs, 61), card(.ace, .clubs, 62), card(.two, .clubs, 63), card(.king, .hearts, 64), card(.five, .spades, 65)], isOpen: true, phase: .draw)
        keys.perform(.putBack); keys.perform(.meld)
        check(keys.state.phase == .draw && keys.actions.isEmpty && keys.error == nil, "B and M do nothing before drawing")
        keys.perform(.draw)
        check(keys.state.phase == .action && keys.hand.last?.id == 99, "D draws from the stock")
        keys.perform(.draw)
        check(keys.hand.count == 6 && keys.error == nil, "A second D does nothing")
        keys.select(card(.two, .clubs, 63)); keys.select(card(.ace, .clubs, 62)); keys.select(card(.three, .clubs, 61))
        check(keys.selectionOrder == [63, 62, 61], "The pick order is remembered")
        keys.perform(.switchCards)
        check(keys.hand.prefix(3).map(\.id) == [62, 63, 61] && keys.selected == [61, 62, 63],
              "S needs exactly two selected cards and leaves an invalid selection intact")
        keys.perform(.group)
        check(keys.hand.prefix(3).map(\.id) == [63, 62, 61] && keys.handGroups.first?.cardIDs == [63, 62, 61] && keys.selected.isEmpty,
              "G groups at the front in the order the cards were picked (first picked first)")
        keys.select(card(.two, .clubs, 63)); keys.select(card(.ace, .clubs, 62))
        keys.perform(.switchCards)
        check(keys.hand.prefix(3).map(\.id) == [62, 63, 61] && keys.selected.isEmpty,
              "S switches the two selected cards and deselects them")
        keys.select(card(.ace, .clubs, 62)); keys.select(card(.two, .clubs, 63))
        keys.select(card(.three, .clubs, 61))
        keys.perform(.meld)
        check(keys.actions.count == 1 && keys.visibleTable.count == 1, "M melds the selected cards")
        keys.perform(.putBack)
        check(keys.actions.count == 1 && keys.state.phase == .action, "B does nothing after a stock draw")
        let meldKeys = model(hand: first + second + [spare, other])
        meldKeys.perform(.meld)
        check(meldKeys.actions.count == 2 && meldKeys.human.isOpen, "M with nothing selected melds every ready group")
        let fKey = model(hand: [card(.king, .hearts, 64), card(.five, .spades, 65)], phase: .draw)
        fKey.perform(.takeDiscard)
        check(fKey.state.drawnDiscardID == 98 && fKey.hand.last?.id == 98, "F takes the top discard")
        let backKey = model(hand: [card(.king, .hearts, 64), card(.five, .spades, 65)], phase: .draw)
        backKey.draw(.discard)
        backKey.perform(.putBack)
        check(backKey.state.phase == .draw && backKey.state.discard.last?.id == 98 && backKey.hand.count == 2, "B puts the picked-up card back")
        print("PASS: keyboard shortcuts D, S, G, M and B; groups keep the pick order")

        // Every round opens with a shuffle and a deal: cards reach the hands three at a time, the starter's last.
        let dealing = TableModel()
        dealing.animatesDeal = true
        dealing.newGame(playerCount: 3)
        check(dealing.dealStage == .shuffling && dealing.hand.isEmpty && dealing.stockCount == 106 - 0 - dealing.state.discard.count
              && dealing.state.players.allSatisfy { dealing.heldCount($0) == 0 } && !dealing.canArrange && !dealing.isHumanTurn,
              "While the deck is shuffled nobody holds a card yet")
        try await waitUntil(7) { dealing.dealStage == .dealing && dealing.cardMotions.count >= 6 }
        let firstDeals = Array(dealing.cardMotions.prefix(6))
        check(firstDeals.allSatisfy { $0.source == .dealer } && Set(firstDeals.prefix(3).map(\.destination)).count == 1
              && firstDeals[0].destination != firstDeals[3].destination, "Three cards to one player, then three to the next")
        let mineSoFar = dealing.hand.map(\.id)
        check(!mineSoFar.isEmpty && mineSoFar == Array(dealing.cardMotions.filter { $0.destination == .player(0) }.map(\.card.id).prefix(mineSoFar.count)),
              "Your cards line up left to right in the order they were dealt")
        dealing.skipDeal()
        check(!dealing.isDealing && dealing.undealt.isEmpty && dealing.state.players.map { dealing.heldCount($0) }.sorted() == [14, 14, 15]
              && dealing.hand.count == dealing.human.hand.count, "Skipping finishes the deal: 14 each and 15 for the starter")
        dealing.newGame()
        print("PASS: the shuffle and the deal, three cards at a time; the winner starts the next round")

        // Review follow-ups ------------------------------------------------------------------
        // A pickup can be finished manually: add the picked-up 4♥, then throw 9♣.
        let heartsRun = MeldValidator.options(for: [card(.five, .hearts, 52), card(.six, .hearts, 53), card(.seven, .hearts, 54)]).first!
        let clubsRun = MeldValidator.options(for: [card(.six, .clubs, 55), card(.seven, .clubs, 56), card(.eight, .clubs, 57)]).first!
        let pickupWin = TableModel(game: Game(state: GameState(players: [
            Player(id: 0, name: "You", hand: [card(.nine, .clubs, 58)], isOpen: true, hasLaidCards: true),
            Player(id: 1, name: "Narin", hand: [card(.king, .spades, 59), card(.queen, .spades, 60)], isOpen: true, hasLaidCards: true)],
            stock: [card(.two, .spades, 61)], discard: [card(.four, .hearts, 62)], table: [clubsRun, heartsRun], phase: .draw)))
        pickupWin.draw(.discard)
        check(!pickupWin.canFinishHand && pickupWin.handPlan == nil,
              "A discard pickup requiring a table addition gets no automatic Win suggestion")
        pickupWin.selected = [62]; pickupWin.add(to: heartsRun)
        pickupWin.discardCard(card(.nine, .clubs, 58))
        check(pickupWin.state.phase == .finished && pickupWin.state.result?.isPerfect == false
              && pickupWin.state.discard.last?.id == 58 && pickupWin.state.table.contains { $0.cards.contains { $0.id == 62 } },
              "Manual table addition keeps the pickup off the final discard and finishes normally")
        // A finish whose Ta7shi completes a set on the table: the set shows whole, goes to the pile, then the last card.
        let tensOnTable = Meld(kind: .set, slots: [card(.ten, .clubs, 63), card(.ten, .diamonds, 64), card(.ten, .hearts, 65)].map { MeldSlot(card: $0, face: $0.face!) }, ownerIndex: 1)
        let tenFinish = arranged(model(hand: [card(.ten, .spades, 66), card(.four, .diamonds, 67)], isOpen: true, table: [tensOnTable]),
                                 [card(.ten, .spades, 66), card(.four, .diamonds, 67)])
        check(!tenFinish.canFinishHand && tenFinish.handPlan == nil, "Completing a table set must not produce a Win shortcut")
        let tenStart = tenFinish.cardMotions.count
        tenFinish.selected = [66]; tenFinish.add(to: tensOnTable)
        let sawTens = tenFinish.visibleTable.contains { $0.id == tensOnTable.id && $0.cards.count == 4 && $0.ownerIndex == 1 }
        tenFinish.discardCard(card(.four, .diamonds, 67))
        check(tenFinish.phaseLabel.contains("Laying"), "The explicit discard waits for the set to land: \(tenFinish.phaseLabel)")
        tenFinish.clearDraft()
        check(tenFinish.isFinishing && !tenFinish.actions.isEmpty, "Undo does nothing while an explicit discard waits for the completed set")
        for _ in 0..<250 where tenFinish.state.phase != .finished {
            try await Task.sleep(for: .milliseconds(20))
        }
        let tenMoves = Array(tenFinish.cardMotions.dropFirst(tenStart))
        let tenLanded = tenMoves.firstIndex { $0.card.id == 66 && $0.destination == .table(tensOnTable.id) } ?? -1
        let tensLeft = tenMoves.firstIndex { $0.source == .table(tensOnTable.id) && $0.destination == .discard } ?? -1
        check(sawTens && tenLanded >= 0 && tenLanded < tensLeft && tenMoves.last?.card.id == 67, "The tens show whole where they were (still Narin's), go to the pile, then the last card")
        try await waitUntil { tenFinish.showsResult }

        // Exact reported screenshot: A♦ A♣ 5♠ 6♠ blue Joker, with the red Joker representing A♣ on the table.
        // The player chooses the run, A♦ addition and A♣ discard; none of those moves is suggested by Win.
        let aceDiamonds = face(.ace, .diamonds), aceClubs = face(.ace, .clubs)
        let fiveSpades = face(.five, .spades), sixSpades = face(.six, .spades)
        let screenshotAces = Meld(kind: .set, slots: [
            MeldSlot(card: face(.ace, .hearts), face: CardFace(rank: .ace, suit: .hearts)),
            MeldSlot(card: .joker(id: 104), face: CardFace(rank: .ace, suit: .clubs)),
            MeldSlot(card: face(.ace, .spades), face: CardFace(rank: .ace, suit: .spades))], ownerIndex: 1)
        let screenshotCards = [aceDiamonds, aceClubs, fiveSpades, sixSpades, Card.joker(id: 105)]
        let manualScreenshot = arranged(model(hand: screenshotCards, isOpen: true, table: [screenshotAces]), screenshotCards)
        check(!manualScreenshot.canFinishHand && manualScreenshot.handPlan == nil,
              "The screenshot's opened hand must never show the green Win hint")
        manualScreenshot.selected = [fiveSpades.id, sixSpades.id, 105]
        manualScreenshot.stageSelection()
        if manualScreenshot.showingMeldChoice {
            let chosenRun = manualScreenshot.options.first { $0.kind == .run && $0.runStart == 5 }!
            manualScreenshot.stage(chosenRun)
        }
        check(manualScreenshot.visibleTable.contains { $0.kind == .run && $0.cards.contains { $0.id == 105 } },
              "The player can explicitly meld 5♠ 6♠ and the blue Joker")
        manualScreenshot.selected = [aceDiamonds.id]; manualScreenshot.add(to: screenshotAces)
        manualScreenshot.discardCard(aceClubs)
        try await waitUntil { manualScreenshot.state.phase == .finished }
        check(manualScreenshot.state.phase == .finished && manualScreenshot.state.result?.isPerfect == false
              && manualScreenshot.state.discard.last == aceClubs && manualScreenshot.state.discard.contains(aceDiamonds)
              && manualScreenshot.state.discard.contains(.joker(id: 104))
              && manualScreenshot.state.table.contains { $0.kind == .run && $0.cards.contains { $0.id == 105 } },
              "Manual play finishes the screenshot normally: the completed Aces go into the pile, A♣ is thrown and the blue Joker stays in its run")
        // Hand points count every card, grouped or not.
        let pointsHand = model(hand: [card(.ace, .hearts, 68), card(.king, .clubs, 69), card(.seven, .spades, 70), .joker(id: 104)])
        check(pointsHand.handPoints == 10 + 10 + 7 + 2, "Hand points: Ace 10, King 10, 7 and a Joker 2")
        pointsHand.select(card(.ace, .hearts, 68)); pointsHand.select(card(.seven, .spades, 70))
        check(pointsHand.selectedPoints == 17, "Selected cards show their own total")
        // Before opening you may add to a meld you laid this turn, and it counts toward 51.
        let ownAdd = arranged(model(hand: [card(.five, .hearts, 71), card(.six, .hearts, 72), card(.seven, .hearts, 73), card(.king, .clubs, 74),
                                           card(.king, .diamonds, 75), card(.king, .spades, 76), card(.eight, .hearts, 77), card(.two, .spades, 78)]),
                              [card(.five, .hearts, 71), card(.six, .hearts, 72), card(.seven, .hearts, 73), card(.two, .spades, 78), card(.king, .clubs, 74),
                               card(.king, .diamonds, 75), card(.king, .spades, 76), card(.eight, .hearts, 77)])
        ownAdd.actions = [
            .meld(MeldValidator.options(for: ownAdd.hand.filter { [71, 72, 73].contains($0.id) }).first!),
            .meld(MeldValidator.options(for: ownAdd.hand.filter { [74, 75, 76].contains($0.id) }).first!)
        ]
        check(ownAdd.openingPoints == 48 && !ownAdd.human.isOpen, "18 + 30 is not yet an opening")
        let ownRun = ownAdd.visibleTable.first { $0.cards.contains { $0.id == 71 } }!
        check(ownAdd.canAdd(to: ownRun), "Your own new meld accepts a Ta7shi before opening")
        ownAdd.selected = [77]; ownAdd.add(to: ownRun)
        check(ownAdd.error == nil && ownAdd.openingPoints == 56 && ownAdd.human.isOpen, "Adding 8♥ to your new run opens you with 56")
        // Sound cues: each action has its own.
        var heard: [GameSound] = []
        let noisy = model(hand: [card(.five, .hearts, 71), card(.six, .hearts, 72), card(.seven, .hearts, 73), card(.two, .spades, 78)], isOpen: true, phase: .draw)
        noisy.onSound = { heard.append($0) }
        noisy.draw(.stock)
        noisy.selected = [72, 71]; noisy.switchSelected()
        noisy.selected = [71, 72, 73]; noisy.stageSelection()
        noisy.selected = [99]; noisy.discard()
        noisy.selected = [5]; noisy.discard()
        check(heard.prefix(5) == [.draw, .arrange, .meld, .discard], "Cues follow the moves: \(heard)")
        noisy.newGame()
        print("PASS: manual pickup/table-addition finishes without Win hints, locked undo, hand points, own-meld Ta7shi and sound cues")

        // A run built from Ace to Ace is complete: it shows whole on the table, then all 14 cards go to the pile.
        let fullDeck = Deck.standard()
        let redHearts = Rank.allCases.map { rank in fullDeck.first { $0.suit == .hearts && $0.rank == rank && $0.deckColor == .red }! }
        let blueAce = fullDeck.first { $0.suit == .hearts && $0.rank == .ace && $0.deckColor == .blue }!
        let longRun = MeldValidator.options(for: redHearts).first { $0.kind == .run }!
        let runModel = model(hand: [blueAce, card(.two, .spades, 78), card(.five, .spades, 79)], isOpen: true, table: [longRun])
        runModel.selected = [blueAce.id]
        check(runModel.accepts(longRun), "The high Ace fits the run")
        runModel.add(to: longRun)
        check(runModel.draft.table.isEmpty && runModel.isLingering(longRun.id) && runModel.visibleTable.first?.cards.count == 14,
              "The finished run first shows whole, with its 14 cards")
        try await waitUntil { !runModel.isLingering(longRun.id) }
        check(runModel.visibleTable.isEmpty && runModel.cardMotions.filter { $0.source == .table(longRun.id) && $0.destination == .discard }.count == 14,
              "Then all 14 cards fly into the discard pile")
        print("PASS: an Ace-to-Ace run is complete and goes into the discard pile")

        // Staging, opening and undo fly every visible card instead of jumping.
        let staging = model(hand: first + second + [spare, other])
        let startCount = staging.cardMotions.count
        staging.meldAll()
        let landsOnTable: (CardMotion) -> Bool = { if case .table = $0.destination { return true }; return false }
        let firstGroup = Array(staging.cardMotions.dropFirst(startCount))
        check(staging.human.isOpen && firstGroup.count == 6 && firstGroup.allSatisfy { $0.source == .player(0) && landsOnTable($0) && !$0.startsFaceDown && !$0.endsFaceDown },
              "Both groups in the opening batch must fly from the hand onto the table")
        staging.clearDraft()
        let backHome = Array(staging.cardMotions.dropFirst(startCount + 6))
        check(backHome.count == 6 && backHome.allSatisfy { $0.destination == .player(0) && !$0.faceDown }, "Undo must fly every staged card back to the hand")
        print("PASS: staging, opening and undo emit face-up flights")

        // A computer taking the public top discard shows its face, then hides it in the hand.
        let pickup = TableModel(game: Game(state: GameState(players: [
            Player(id: 0, name: "You", hand: [card(.nine, .hearts, 40), card(.two, .clubs, 41), card(.four, .spades, 42)]),
            Player(id: 1, name: "Narin", hand: [card(.seven, .hearts, 43), card(.eight, .hearts, 44), card(.king, .spades, 45)], isOpen: true, hasLaidCards: true)],
            stock: [card(.ace, .clubs, 46), card(.three, .diamonds, 47)], discard: [card(.five, .clubs, 48)])))
        pickup.discardCard(card(.nine, .hearts, 40))
        for _ in 0..<250 where pickup.isThinking { try await Task.sleep(for: .milliseconds(100)) }
        check(pickup.cardMotions.contains { $0.card.id == 40 && $0.source == .discard && $0.destination == .player(1) && !$0.startsFaceDown && $0.endsFaceDown }, "A computer's discard pickup must leave the pile face up")
        check(pickup.cardMotions.contains { motion in
            guard motion.card.id == 40, motion.source == .player(1), case .table = motion.destination else { return false }
            return motion.startsFaceDown && !motion.endsFaceDown
        }, "Laid from the hidden hand, the picked-up card must turn face up on the table")
        print("PASS: public discard pickups by a computer stay face up until they join its hand")

        // Let one deterministic opponent turn run so hidden/public animation visibility is tested.
        let animated = model(hand: cards, phase: .draw)
        animated.draw(.stock)
        check(animated.cardMotions.last?.source == .stock && animated.cardMotions.last?.destination == .player(0) && animated.cardMotions.last?.faceDown == false, "Human stock draw should animate into the visible local hand")
        animated.discardCard(spare)
        for _ in 0..<250 where animated.isThinking { try await Task.sleep(for: .milliseconds(100)) }
        check(!animated.isThinking && animated.state.currentPlayerIndex == 0 && animated.state.phase == .draw, "Computer should complete its animated turn")
        let botDraws = animated.cardMotions.filter { $0.source == .stock && $0.destination == .player(1) }
        check(!botDraws.isEmpty && botDraws.allSatisfy(\.faceDown), "Bot stock draws must never expose their face")
        check(animated.cardMotions.contains { $0.source == .player(1) && $0.destination == .discard && !$0.faceDown && $0.startsFaceDown && !$0.endsFaceDown }, "Bot discard must leave its hidden hand face down and land face up")
        check(animated.cardMotions.contains { $0.source == .player(0) && $0.destination == .discard && !$0.faceDown }, "Human discard must animate face up")
        check(Set(animated.cardMotions.map(\.id)).count == animated.cardMotions.count, "Each animation event must have a distinct identity")
        animated.newGame(); check(animated.cardMotions.isEmpty, "New round must clear old animation events")
        print("PASS: human and bot draw/discard motion events preserve hidden-card privacy")

        // Reported: the computer played too fast. Its turn now goes step by step: draw, meld,
        // each Ta7shi; a set it completes shows whole, then all four cards go to the pile; then it throws.
        let ninesSet = Meld(kind: .set, slots: [card(.nine, .hearts, 89), card(.nine, .spades, 90), card(.nine, .clubs, 91)].map { MeldSlot(card: $0, face: $0.face!) }, ownerIndex: 0)
        let paced = TableModel(game: Game(state: GameState(players: [
            Player(id: 0, name: "You", hand: [card(.queen, .hearts, 80), card(.jack, .clubs, 81), card(.three, .spades, 82)]),
            Player(id: 1, name: "Narin", hand: [card(.five, .clubs, 83), card(.six, .clubs, 84), card(.seven, .clubs, 85), card(.nine, .diamonds, 86),
                                                card(.king, .spades, 87), card(.two, .hearts, 88)], isOpen: true, hasLaidCards: true)],
            stock: [card(.four, .spades, 92), card(.three, .diamonds, 93)], discard: [card(.ten, .spades, 94)], table: [ninesSet])))
        let pacedStart = paced.cardMotions.count
        let clock = ContinuousClock(), began = clock.now
        paced.discardCard(card(.queen, .hearts, 80))
        var steps: [String] = []
        for _ in 0..<600 where paced.isThinking {
            if steps.last != paced.phaseLabel { steps.append(paced.phaseLabel) }
            try await Task.sleep(for: .milliseconds(25))
        }
        let elapsed = clock.now - began
        check(!paced.isThinking && paced.state.currentPlayerIndex == 0 && paced.error == nil, "The paced computer turn must finish")
        let wanted = ["Narin draws", "Narin melds", "Narin adds (Ta7shi)", "Narin completes a set"]
        var cursor = 0
        for label in steps where cursor < wanted.count && label.hasPrefix(wanted[cursor]) { cursor += 1 }
        check(cursor == wanted.count, "Each step must show on its own, in order: \(steps)")
        check(elapsed > .seconds(4), "The computer's turn must be slow enough to follow (took \(elapsed))")
        check(paced.notice.hasPrefix("Narin threw K"), "Its throw is announced: \(paced.notice)")
        let moves = Array(paced.cardMotions.dropFirst(pacedStart + 1))
        func position(_ test: (CardMotion) -> Bool) -> Int { moves.firstIndex(where: test) ?? -1 }
        let drew = position { $0.source == .stock && $0.destination == .player(1) && $0.faceDown }
        let melded = position { $0.card.id == 83 && $0.source == .player(1) && $0.startsFaceDown && !$0.endsFaceDown }
        let added = position { $0.card.id == 86 && $0.source == .player(1) && $0.destination == .table(ninesSet.id) }
        let cleared = position { $0.source == .table(ninesSet.id) && $0.destination == .discard }
        let threw = position { $0.card.id == 87 && $0.source == .player(1) && $0.destination == .discard }
        check(drew >= 0 && drew < melded && melded < added && added < cleared && cleared < threw, "Draw, meld, Ta7shi, set to the pile, throw — in that order")
        let setSource = CardLocation.table(ninesSet.id)
        let toPile = moves.filter { (motion: CardMotion) in motion.source == setSource && motion.destination == .discard }
        check(toPile.count == 4, "All four set cards fly from the table into the pile")
        let pileTop: [Int] = paced.state.discard.suffix(5).map { (card: Card) in card.id }
        check(paced.state.table.count == 1 && Set(pileTop.prefix(4)) == [89, 90, 91, 86] && pileTop.last == 87, "The set sits in the pile under the computer's throw: \(pileTop)")
        print("PASS: the computer draws, melds, adds and throws one visible step at a time")

        func completedRound(_ penalties: [Int]) -> Game {
            Game(state: GameState(players: penalties.indices.map { Player(id: $0, name: ["You", "Narin", "Dara", "Roj"][$0], hand: []) }, phase: .finished, result: RoundResult(winnerIndex: 0, isPerfect: false, penalties: penalties)))
        }
        let continuing = TableModel(game: completedRound([0,100]), standings: [MatchStanding(id:0,name:"You"),MatchStanding(id:1,name:"Narin",score:400)])
        check(continuing.totalRounds == 8 && continuing.scores == [0,500] && continuing.matchWinnerName == nil && !continuing.standings[1].eliminated, "500 is a cumulative total, never elimination in a fixed-round match")
        continuing.newGame(keepScores:true)
        check(continuing.roundNumber == 2 && continuing.scores == [0,500] && continuing.seatIDs == [0,1] && continuing.state.players[0].hand.count == 15, "Every seat and score survives; the previous winner starts")
        continuing.newGame()
        check(continuing.roundNumber == 1 && continuing.scores == [0,0], "New match resets scores and round progress")
        let names=["You","Narin","Dara","Roj"]
        let totals=[200,250,320,400]
        func finalModel(remaining:Int) -> TableModel {
            let leader=[card(.king,.clubs,10),card(.king,.hearts,11),card(.king,.spades,12),card(.king,.diamonds,13),card(remaining == 50 ? .ten : .nine,.clubs,14)]
            let players=names.enumerated().map { Player(id:$0.offset,name:$0.element,hand:$0.offset == 0 ? leader : []) }
            return TableModel(game:Game(state:GameState(players:players,phase:.finished,result:RoundResult(winnerIndex:1,isPerfect:false,penalties:[100,0,100,100]))),standings:names.enumerated().map { MatchStanding(id:$0.offset,name:$0.element,score:totals[$0.offset]) },roundNumber:8)
        }
        let fifty=finalModel(remaining:50), fortyNine=finalModel(remaining:49)
        check(fifty.matchWinnerSide == 1 && fifty.pointsChallengeSucceeded == true && fifty.matchWinnerName == "Narin", "B wins when A's actual remaining points equal the captured 50-point gap")
        check(fortyNine.matchWinnerSide == 0 && fortyNine.pointsChallengeSucceeded == false && fortyNine.matchWinnerName == "You", "A remains guaranteed with only49actualpoints")
        check(!fifty.didLocalSideWinResult && fortyNine.didLocalSideWinResult,"Win/lose sound follows the resolved match side even when another player finished")
        check(fifty.roundRules.gaps == [0,50,120,200] && fifty.roundRules.roles == [.guaranteed,.pointsOptional,.forcedKonkan,.forcedKonkan], "Final roles and gaps remain those captured at round start")
        fifty.newGame(keepScores:true)
        check(fifty.roundNumber == 1 && fifty.scores == [0,0,0,0] && fifty.matchWinnerName == nil,"Continue after the final round starts a fresh match")
        let teamConfig=try MatchConfiguration(mode:.singleKonkan,teams:.oppositePairs)
        let teamPlayers=names.enumerated().map { Player(id:$0.offset,name:$0.element,hand:$0.offset == 1 ? [card(.king,.clubs,27)] : [],contract:.konkan()) }
        let teams=TableModel(game:Game(state:GameState(players:teamPlayers,phase:.finished,result:RoundResult(winnerIndex:3,isPerfect:true,penalties:[200,200,200,0],isKonkan:true))),configuration:teamConfig)
        check(teams.roundPenalties == [200,0,0,0] && teams.roundSidePenalties == [200,0] && teams.sideStandings.map(\.score) == [200,0] && teams.matchWinnerSide == 1 && teams.matchWinnerName == "Narin + Roj", "Either opposite partner wins for both; the winning partner's remainder contributes zero")
        let normalTeamConfig=try MatchConfiguration(teams:.oppositePairs)
        let normalTeamPlayers=names.enumerated().map { Player(id:$0.offset,name:$0.element,hand:$0.offset == 3 ? [] : [card(.king,.clubs,$0.offset+30)]) }
        let normalTeamResult=RoundResult(winnerIndex:3,isPerfect:false,penalties:[100,100,100,0])
        let normalTeams=TableModel(game:Game(state:GameState(players:normalTeamPlayers,phase:.finished,result:normalTeamResult)),configuration:normalTeamConfig)
        check(normalTeams.roundSidePenalties == [100,0] && normalTeams.scores == [100,0,100,0] && normalTeams.humanScore == 100,"Normal both-closed team penalty is100total and both HUD seats show the shared total")
        var mixedTeamPlayers=normalTeamPlayers
        mixedTeamPlayers[0].hand=[card(.king,.clubs,40),card(.queen,.hearts,41)];mixedTeamPlayers[0].isOpen=true;mixedTeamPlayers[0].hasLaidCards=true
        let mixedTeams=TableModel(game:Game(state:GameState(players:mixedTeamPlayers,phase:.finished,result:RoundResult(winnerIndex:3,isPerfect:false,penalties:[20,100,100,0]))),configuration:normalTeamConfig)
        check(mixedTeams.roundSidePenalties == [120,0] && mixedTeams.scores == [120,0,120,0],"One opened partner's20actualpoints plus a closed partner's100 makes one120pointteamtotal")
        teams.newGame(keepScores:true)
        check(teams.state.players.count == 4 && teams.state.players.allSatisfy { $0.contract.requiresKonkan } && teams.roundRules.dealBatchSize == 2,"A fresh single-Konkan team match forces every player and deals pairs")
        print("PASS: fixed-round continuation, final49/50 challenge, stable opposite teams and partner-zero scoring")

        let single=try MatchConfiguration(mode:.singleKonkan)
        func contractModel(_ hand:[Card],table:[Meld]=[]) -> TableModel {
            let value=TableModel(game:Game(state:GameState(players:[Player(id:0,name:"You",hand:hand,contract:.konkan()),Player(id:1,name:"Narin",hand:[card(.queen,.diamonds,95)],contract:.konkan())],table:table)),configuration:single)
            for card in hand.reversed() { _=value.moveCards([value.dragPayload(for:card)],to:0) }
            return value
        }
        let konkanLongRun=(1...13).map { card(Rank(rawValue:$0)!, .spades, $0) } + [card(.ace,.spades,52)]
        let adjacentRun=contractModel(konkanLongRun+[card(.five,.hearts,60)])
        check(!adjacentRun.canMeld && !adjacentRun.canMeldAll && adjacentRun.canFinishHand && adjacentRun.handPlan != nil,"A fourteen-card adjacent run can split4+10 into a complete private Konkan")
        adjacentRun.selected=Set(konkanLongRun.prefix(3).map(\.id));adjacentRun.stageSelection()
        check(adjacentRun.actions.isEmpty && adjacentRun.visibleTable.isEmpty,"A Konkan contract never exposes a partial selected meld")
        let sevens=(2...8).map { card(Rank(rawValue:$0)!, .hearts,$0) } + (2...8).map { card(Rank(rawValue:$0)!, .clubs,$0+20) }
        let splitSevens=contractModel(sevens+[card(.king,.diamonds,61)])
        check(splitSevens.readyMelds.map { $0.cards.count } == [7,7] && splitSevens.canFinishHand,"Adjacent7+7 may split one run4+3 to leave a ten-card body")
        var target=MeldValidator.options(for:[card(.two,.clubs,71),card(.three,.clubs,72),card(.four,.clubs,73)]).first!
        target.ownerIndex=1
        let ten=(1...10).map { card(Rank(rawValue:$0)!, .spades,$0) }
        let three=(3...5).map { card(Rank(rawValue:$0)!, .hearts,$0+30) }
        let earlyCard=card(.five,.clubs,74)
        let early=contractModel(ten+three+[earlyCard,card(.king,.diamonds,75)],table:[target])
        early.selected=[earlyCard.id];early.add(to:target)
        check(early.human.roundProgress.usedPreOpeningTa7shi == 1 && early.canFinishHand && !early.canAdd(to:target),"ExactlyoneearlyTa7shi permits adjacent10+3+discard but nosecondaddition")
        check(early.handPlan?.actions.contains { if case .add = $0 { true } else { false } } == true,"The complete finish preserves its staged early addition")
        let retainedSet=[card(.king,.hearts,81),card(.king,.spades,82),card(.king,.clubs,83),card(.king,.diamonds,84)]
        let retained=contractModel(retainedSet+ten+[card(.five,.hearts,85)])
        check(retained.canFinishHand,"A four-card set plus ten-card run is a complete adjacent Konkan")
        retained.finishHand()
        for _ in 0..<400 where retained.isFinishing || retained.holdsResult { try await Task.sleep(for:.milliseconds(25)) }
        check(retained.state.result?.isKonkan == true && retained.state.table.flatMap(\.cards).count == 14 && retained.state.discard.count == 1,"Every Konkan meld, including a full four-card set, remains face up after the final discard")
        let optionalGame=Game(state:GameState(players:[Player(id:0,name:"You",hand:ten+three+[earlyCard]),Player(id:1,name:"Narin",hand:[])],phase:.draw))
        let optional=TableModel(game:optionalGame,standings:[MatchStanding(id:0,name:"You",score:300),MatchStanding(id:1,name:"Narin",score:200)],roundNumber:7)
        check(optional.canDeclareKonkan,"A nonleader can choose the extra-round contract before drawing")
        optional.declareKonkan()
        check(optional.human.contract.requiresKonkan && optional.human.contract.maxDiscardPickups == 3 && !optional.canDeclareKonkan,"The declaration is binding and the extra-round pickup cap is three")
        print("PASS: private adjacent Konkan layouts, long-run splits, one early Ta7shi, face-up retention and declaration")
        let prefsName="KonkanMatchSmoke.\(UUID().uuidString)"
        let prefs=UserDefaults(suiteName:prefsName)!
        defer { prefs.removePersistentDomain(forName:prefsName) }
        let defaults=AppSettings(defaults:prefs)
        check(defaults.matchMode == .fixedRounds && defaults.roundCount == 8 && defaults.teamMode == .individuals,"Fresh match defaults are eight individual rounds")
        defaults.teamMode = .oppositePairs
        check(defaults.playerCount == 4,"Choosing pairs forces four players")
        defaults.playerCount=3
        check(defaults.teamMode == .individuals,"Choosing three players resets individual play")
        defaults.roundCount=5;defaults.matchMode = .singleKonkan
        let reloaded=AppSettings(defaults:prefs)
        check(reloaded.roundCount == 5 && reloaded.matchConfiguration.effectiveRoundCount == 1,"One-round Konkan preserves the saved points-match length")
        prefs.set("invalid",forKey:"settings.matchMode");prefs.set(99,forKey:"settings.roundCount");prefs.set("oppositePairs",forKey:"settings.teamMode");prefs.set(2,forKey:"settings.playerCount")
        let repaired=AppSettings(defaults:prefs)
        check(repaired.matchMode == .fixedRounds && repaired.roundCount == 8 && repaired.teamMode == .individuals,"Invalid saved formats and non-four-player partnerships fall back safely")
        print("PASS: isolated match-preference persistence, validation and team/player invariants")
        try await timerChecks()
        print("ALL INTERACTION, HAND, ARCHIVE AND MATCH CHECKS PASSED")
    }
}
