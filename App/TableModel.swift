import Foundation
import Observation
import KonkanCore

/// Private hand organization. It carries no melding or scoring meaning.
struct HandGroup: Identifiable, Equatable {
    let id: UUID
    var cardIDs: [Int]
}

/// A stable match seat. Fixed-round matches keep every player at the table.
struct MatchStanding: Identifiable, Equatable {
    let id: Int
    let name: String
    var score: Int
    var eliminated: Bool

    init(id: Int, name: String, score: Int = 0, eliminated: Bool = false) {
        self.id = id; self.name = name; self.score = score; self.eliminated = eliminated
    }
}

/// View-independent animation events. Player indices refer to the current round's seats.
/// `card` anchors one physical card.
enum CardLocation: Hashable {
    case stock, dealer, discard, player(Int), table(UUID), finished, card(Int)
}

/// How a flight is drawn. A Joker swap gets its own showpiece: glow, spin and sparkles.
enum MotionStyle: Equatable, Sendable { case plain, jokerSwap }

struct CardMotion: Identifiable, Equatable {
    let id: UUID
    let card: Card
    let source: CardLocation
    let destination: CardLocation
    /// The face shown as the card leaves and as it arrives; a change flips it mid-flight.
    let startsFaceDown: Bool
    let endsFaceDown: Bool
    /// True when the face is never shown, e.g. a computer's stock draw.
    var faceDown: Bool { startsFaceDown && endsFaceDown }
    let style: MotionStyle

    init(card: Card, source: CardLocation, destination: CardLocation, faceDown: Bool) {
        self.init(card: card, source: source, destination: destination, startsFaceDown: faceDown, endsFaceDown: faceDown)
    }
    init(card: Card, source: CardLocation, destination: CardLocation, startsFaceDown: Bool, endsFaceDown: Bool, style: MotionStyle = .plain) {
        id = UUID(); self.card = card; self.source = source; self.destination = destination
        self.startsFaceDown = startsFaceDown; self.endsFaceDown = endsFaceDown; self.style = style
    }
}

/// A set completed a moment ago. The engine has already put its four cards into the discard
/// pile; the table still shows it whole (where it was) until they fly there.
struct LingeringSet: Equatable {
    let meld: Meld
    let index: Int
}

/// Cache key for the adjacent ready analysis: the hand order and each card's manual group.
private struct ReadyKey: Equatable {
    let cards: [Card]
    let groups: [UUID?]
}

private struct HandPlanFingerprint: Encodable {
    let state: GameState
    let actions: [TurnAction]
    /// The finish follows the arrangement: the hand order and the player's own groups.
    let order: [Int]
    let groups: [[Int]]
}

@MainActor @Observable
final class TableModel {
    private(set) var game: Game {
        didSet { synchronizeTurnTimer() }
    }
    var actions: [TurnAction] = []
    var selected: Set<Int> = [] {
        // Remember the order cards were picked: a group puts the first-picked card first.
        // Cards selected together (a ready chip, a drag) follow their order in the hand.
        didSet {
            let added = selected.subtracting(selectionOrder)
            let kept = selectionOrder.filter { selected.contains($0) }
            guard added.count > 1 else { selectionOrder = kept + added; return }
            let inHand = hand.map(\.id).filter { added.contains($0) }
            selectionOrder = kept + inHand + added.subtracting(inHand).sorted()
        }
    }
    /// The selected cards' ids in the order they were picked.
    @ObservationIgnored private(set) var selectionOrder: [Int] = []
    var error: String?
    var notice = "You have 15 cards. Discard one card to begin the round."
    var isThinking = false
    var sortByRank = false
    private var manualOrder: [Int] = []
    private(set) var handGroups: [HandGroup] = []
    private var groupsBeforeDraft: [HandGroup]?
    var playerCount = 2
    var options: [Meld] = []
    var showingMeldChoice = false {
        didSet {
            if !showingMeldChoice { pendingChoices = []; pendingMelds = []; options = [] }
        }
    }
    /// Sets with a Joker still waiting for you to pick the suit the Joker stands for.
    @ObservationIgnored private var pendingChoices: [[Meld]] = []
    /// Chosen and unambiguous groups stay private until the whole drop is ready.
    @ObservationIgnored private var pendingMelds: [Meld] = []
    var roundNumber = 1
    private(set) var scores: [Int] = [0, 0]
    private(set) var standings: [MatchStanding] = []
    /// Current engine player index -> original, stable match seat.
    private(set) var seatIDs: [Int] = []
    private(set) var matchWinnerName: String?
    private(set) var configuration: MatchConfiguration = .standard
    private(set) var roundRules: MatchRound
    private(set) var roundPenalties: [Int] = []
    private(set) var roundSidePenalties: [Int] = []
    private(set) var matchWinnerSide: Int?
    private(set) var pointsChallengeSucceeded: Bool?
    private(set) var completedRoundPenalties: [[Int]] = []
    private var lastStarterSeatID = 0
    /// The previous round's winner starts the next round (with 15 cards).
    private var lastWinnerSeatID: Int?
    /// The opening of a round: the deck is shuffled, then dealt three cards at a time around the table.
    enum DealStage: Equatable { case shuffling, dealing, collecting }
    private(set) var dealStage: DealStage? {
        didSet { synchronizeTurnTimer() }
    }
    var isDealing: Bool { dealStage != nil }
    /// Cards still in the deck while the deal is shown: nobody holds them yet.
    private(set) var undealt: Set<Int> = []
    /// The next physical card on the center deck, so the departing back matches its top.
    private(set) var dealerTopCard: Card?
    @ObservationIgnored private var dealTask: Task<Void, Never>?
    /// Show the shuffle and the deal at the start of each round (the app turns this on).
    @ObservationIgnored var animatesDeal = false
    private var scoredRoundNumber: Int?
    private var aiTask: Task<Void, Never>?
    private(set) var cardMotions: [CardMotion] = []
    /// Completed sets still shown on the table for a moment before they leave for the pile.
    private(set) var lingeringSets: [LingeringSet] = []
    @ObservationIgnored private var lingerTask: Task<Void, Never>?
    /// Plays the table's sound cues (the app sets it; tests record them).
    @ObservationIgnored var onSound: ((GameSound) -> Void)?
    /// The computer opponents' level for this match.
    private(set) var difficulty: Difficulty = .hard
    /// Multiplies the computer's pauses (Settings → Computer speed).
    @ObservationIgnored var paceFactor: Double = 1
    /// Flights emitted by the last change, to time pauses until they have all landed.
    @ObservationIgnored private var lastMotionCount = 0
    private func sound(_ cue: GameSound) { onSound?(cue) }
    /// Milliseconds until a batch of flights has landed: each takes 530 ms and the view staggers them by 35 ms (at most 8 steps).
    private static func landing(_ count: Int) -> Int { 530 + min(max(count - 1, 0), 8) * 35 }
    /// True while your finishing move plays out step by step (your controls wait).
    private(set) var isFinishing = false {
        didSet { synchronizeTurnTimer() }
    }
    @ObservationIgnored private var finishTask: Task<Void, Never>?
    /// True from the round's last throw until that card has landed on the pile.
    private(set) var holdsResult = false
    @ObservationIgnored private var resultTask: Task<Void, Never>?
    /// The round result shows once the last card has landed.
    var showsResult: Bool { state.result != nil && !holdsResult }
    /// The value of every card in your hand (a Joker counts 2), grouped or not — for information.
    var handPoints: Int { hand.reduce(0) { $0 + $1.penalty } }
    var selectedPoints: Int { selectedCards.reduce(0) { $0 + $1.penalty } }
    @ObservationIgnored private var analysisKey: ReadyKey?
    @ObservationIgnored private var cachedAnalysis: AdjacentMeldAnalysis?
    @ObservationIgnored private var finishPlanKey: Data?
    @ObservationIgnored private var cachedFinishPlan: TurnPlan?

    /// Each player gets this allowance separately for drawing and for melding/discarding.
    private(set) var turnDuration = 30
    private(set) var turnTimeRemaining = 30
    private(set) var timerIsRunning = false
    @ObservationIgnored private var timerEnabled = false
    @ObservationIgnored private var resettingGame = false
    @ObservationIgnored private var resolvingTimeout = false
    @ObservationIgnored private var turnDeadline: ContinuousClock.Instant?
    @ObservationIgnored private var turnClockTask: Task<Void, Never>?
    @ObservationIgnored private var timeoutTask: Task<Void, Never>?
    private struct TurnClockKey: Equatable {
        let turn: Int
        let player: Int
        let phase: TurnPhase
    }
    @ObservationIgnored private var turnClockKey: TurnClockKey?

    /// Also useful when attaching a clock to an already-created table.
    func configureTurnTimer(seconds: Int) {
        guard [15, 30, 60].contains(seconds) else { return }
        turnDuration = seconds
        timerEnabled = true
        stopTurnTimer()
        synchronizeTurnTimer()
    }

    private func stopTurnTimer() {
        turnClockTask?.cancel(); turnClockTask = nil
        turnDeadline = nil; turnClockKey = nil; timerIsRunning = false
    }

    /// Observe engine transitions rather than individual buttons: keyboard, bots and automatic moves
    /// all start exactly the same fresh phase clock. A committed finish can complete its animations.
    private func synchronizeTurnTimer() {
        guard timerEnabled, !resettingGame, !resolvingTimeout, !isDealing, !isFinishing,
              state.phase != .finished else { stopTurnTimer(); return }
        let key = TurnClockKey(turn: state.turnNumber, player: state.currentPlayerIndex, phase: state.phase)
        guard key != turnClockKey || !timerIsRunning else { return }
        stopTurnTimer()
        turnClockKey = key
        turnTimeRemaining = turnDuration
        turnDeadline = ContinuousClock.now.advanced(by: .seconds(turnDuration))
        timerIsRunning = true
        turnClockTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                self?.updateTurnTimer()
                if self == nil { return }
            }
        }
    }

    /// Uses a monotonic deadline, so a delayed UI tick never grants extra time.
    func updateTurnTimer(now: ContinuousClock.Instant = .now) {
        guard timerIsRunning, let deadline = turnDeadline else { return }
        let remaining = now.duration(to: deadline).components
        turnTimeRemaining = max(0, Int(ceil(Double(remaining.seconds) + Double(remaining.attoseconds) / 1e18)))
        if now >= deadline { handleTurnTimeout() }
    }

    private func handleTurnTimeout() {
        guard !resolvingTimeout, !isDealing, !isFinishing, state.phase != .finished else { return }
        resolvingTimeout = true
        stopTurnTimer()
        // A bot's detached search may still return, but its cancelled turn task cannot apply it.
        aiTask?.cancel(); aiTask = nil; isThinking = false; botStep = nil
        showingMeldChoice = false; options = []
        let index = state.currentPlayerIndex
        if state.phase == .draw {
            drawAfterTimeout(for: index)
            return
        }

        // Keep staged moves only if they form a complete legal turn. Incomplete openings return
        // to the hand before the compulsory discard; a legal Joker swap stays committed.
        var plan = timeoutDiscardPlan(actions: actions + botActions)
        if plan == nil {
            withMotion(for: index) {
                actions = []; botActions = []; selected = []; restoreDraftGroups()
            }
            plan = timeoutDiscardPlan(actions: [])
        }
        guard let plan else {
            // An unopened discard pickup cannot be kept without opening. Return it, then draw
            // from the stock and grant a full discard allowance, just like the Put back control.
            if state.drawnDiscardID != nil {
                do {
                    try withMotion(for: index) { try game.undoDraw() }
                    sound(.putBack)
                    isFinishing = true
                    timeoutTask = Task { @MainActor [weak self] in
                        guard await Self.pause(Self.landing(self?.lastMotionCount ?? 1) + 80), let self else { return }
                        self.isFinishing = false
                        self.drawAfterTimeout(for: index)
                    }
                    return
                } catch { self.error = error.localizedDescription }
            } else { error = "No legal automatic discard is available." }
            resolvingTimeout = false
            return
        }
        if !lingeringSets.isEmpty {
            withMotion(for: index) {}
            let wait = Self.landing(lastMotionCount) + 100
            isFinishing = true
            timeoutTask = Task { @MainActor [weak self] in
                guard await Self.pause(wait), let self else { return }
                self.isFinishing = false
                self.discardAfterTimeout(plan, for: index)
            }
        } else { discardAfterTimeout(plan, for: index) }
    }

    private func timeoutDiscardPlan(actions staged: [TurnAction]) -> TurnPlan? {
        guard let preview = try? game.preview(actions: staged) else { return nil }
        let held = preview.currentPlayer.hand
        // Respect an already selected discard when legal; otherwise throw one card from the end.
        let preferred = selected.count == 1 ? selected.first : nil
        let ids = [preferred].compactMap { $0 } + held.reversed().map(\.id)
        for id in ids {
            let plan = TurnPlan(actions: staged, discardCardID: id)
            if (try? game.preview(plan)) != nil { return plan }
        }
        return nil
    }

    private func drawAfterTimeout(for index: Int) {
        do {
            try game.draw(.stock)
            selected = []
            if let card = state.players[index].hand.last {
                if index == localPlayerIndex { placeAtRightEnd(card.id) }
                emitMotion(card, from: .stock, to: .player(index), startsFaceDown: true, endsFaceDown: index != localPlayerIndex)
            }
            sound(.draw); error = nil
            notice = "Time is up. \(state.players[index].name) drew from the stock. A fresh discard timer has started."
            resolvingTimeout = false
            synchronizeTurnTimer()
            runComputers()
        } catch {
            self.error = error.localizedDescription
            resolvingTimeout = false
            // With no stock or recyclable discards there is no legal automatic stock draw.
            // Leave the table usable without a loop of repeated timeout failures.
        }
    }

    private func discardAfterTimeout(_ plan: TurnPlan, for index: Int) {
        do {
            let name = state.players[index].name
            try withMotion(for: index) {
                try game.submit(plan)
                actions = []; botActions = []; selected = []; groupsBeforeDraft = nil
                trimGroupsToHand()
            }
            error = nil; sound(.discard)
            notice = "Time is up. \(name) automatically discarded one card."
            resolvingTimeout = false
            if state.phase == .finished { holdResult() } else { synchronizeTurnTimer(); runComputers() }
        } catch {
            self.error = error.localizedDescription
            resolvingTimeout = false
        }
    }

    init(game: Game? = nil, standings: [MatchStanding]? = nil, seatIDs: [Int]? = nil, lastStarterSeatID: Int? = nil,
         configuration: MatchConfiguration = .standard, roundNumber: Int = 1) {
        let supplied = game ?? (try! Game(playerNames: configuration.teams == .oppositePairs ? ["You", "Narin", "Dara", "Roj"] : ["You", "Narin"]))
        let players = supplied.state.players
        let ids = seatIDs ?? Array(players.indices)
        precondition(ids.count == players.count && Set(ids).count == ids.count, "Each engine player needs one unique match seat.")
        let initial = standings ?? players.enumerated().map { MatchStanding(id: ids[$0.offset], name: $0.element.name) }
        precondition(Set(initial.map(\.id)).count == initial.count && ids.allSatisfy { id in initial.contains { $0.id == id } }, "Match standings must contain every active seat.")
        self.configuration = configuration
        self.roundNumber = roundNumber
        let rules = try! MatchRound(configuration: configuration, number: roundNumber, seatScores: initial.map(\.score))
        self.roundRules = rules
        self.game = game ?? (try! Game(playerNames: players.map(\.name), roundContracts: rules.initialContracts))
        self.seatIDs = ids
        self.standings = initial.map { MatchStanding(id: $0.id, name: $0.name, score: $0.score) }
        self.lastStarterSeatID = lastStarterSeatID ?? ids[self.game.state.currentPlayerIndex]
        playerCount = initial.count
        updateActiveScores()
        if self.game.state.phase == .finished { finishRound() }
        else if localPlayerIndex == nil { notice = "Watching the table." }
        else if self.game.state.mustDiscardToStart { notice = "The starting player has 15 cards and must discard one to begin." }
    }
    var state: GameState { game.state }
    /// Your staged moves, or the computer's while it lays its turn out step by step.
    var draft: GameState { (try? game.preview(actions: actions + botActions)) ?? state }
    /// The computer's turn so far (draw done; melds and Ta7shi shown one step at a time).
    private(set) var botActions: [TurnAction] = []
    /// What the computer is doing right now, for the status line.
    private(set) var botStep: String?
    var localPlayerIndex: Int? { seatIDs.firstIndex(of: 0) }
    var humanScore: Int { sideStandings.first(where: { $0.id == sideID(for: 0) })?.score ?? 0 }
    /// Only trusted spectator fixtures lack the local seat; fixed-round matches never eliminate players.
    var isEliminated: Bool { localPlayerIndex == nil }
    var totalRounds: Int { configuration.effectiveRoundCount }
    var roundTitle: String { "Round \(roundNumber) of \(totalRounds)" }
    var roundKindTitle: String {
        switch roundRules.kind { case .regular: "Points round"; case .extraKonkan: "Extra Konkan"; case .finalKonkan: "Final Konkan"; case .singleKonkan: "One-round Konkan" }
    }
    var sideStandings: [MatchStanding] {
        if configuration.teams == .individuals { return standings }
        return (0...1).map { side in
            let members = standings.filter { $0.id % 2 == side }
            return MatchStanding(id: side, name: members.map(\.name).joined(separator: " + "), score: members.reduce(0) { $0 + $1.score })
        }
    }
    func sideID(for seat: Int) -> Int { configuration.teams == .oppositePairs ? seat % 2 : seat }
    func isRoundWinner(_ playerIndex: Int) -> Bool {
        guard let winner = state.result?.winnerIndex else { return false }
        return sideID(for: playerIndex) == sideID(for: winner)
    }
    var didLocalSideWinResult: Bool {
        guard let local=localPlayerIndex, let result=state.result else { return false }
        return (matchWinnerSide ?? sideID(for:result.winnerIndex)) == sideID(for:local)
    }
    func scoreLabel(for playerIndex: Int) -> String {
        let side = sideID(for: seatIDs.indices.contains(playerIndex) ? seatIDs[playerIndex] : playerIndex)
        return "\(sideStandings.first(where: { $0.id == side })?.score ?? 0) pts"
    }
    func contractLabel(for player: Player) -> String {
        if player.contract.requiresKonkan {
            let limit = player.contract.maxDiscardPickups.map { " · \(player.roundProgress.discardPickups)/\($0) pickups" } ?? ""
            return "Konkan\(limit)"
        }
        switch roundRules.roles.indices.contains(player.id) ? roundRules.roles[player.id] : .standard {
        case .guaranteed: return "Guaranteed"
        case .pointsOptional: return "Points · gap \(roundRules.gaps[player.id])"
        case .extraOptional: return "Points / Konkan"
        default: return player.isOpen ? "Open" : "Closed"
        }
    }
    var humanRoundRoleText: String? {
        guard let local=localPlayerIndex, roundRules.roles.indices.contains(local), roundRules.kind != .regular else { return nil }
        if human.contract.requiresKonkan { return "Konkan contract · keep new melds private until the full finish · one early Ta7shi" }
        switch roundRules.roles[local] {
        case .guaranteed: return "You are guaranteed · a normal finish wins; challengers must cover their round-start gap"
        case .pointsOptional: return "Points challenge · round-start gap \(roundRules.gaps[local]) · Konkan is optional before drawing"
        case .extraOptional: return "Extra Konkan is optional before drawing · declaring limits you to 3 discard pickups"
        default: return "Leading side · play this round normally"
        }
    }
    var canDeclareKonkan: Bool {
        guard let local = localPlayerIndex, isHumanTurn, state.phase != .finished, !isDealing, !isFinishing, actions.isEmpty,
              roundRules.canDeclareKonkan(seat: local), !human.contract.requiresKonkan, !human.hasLaidCards, !human.isOpen else { return false }
        var trial = game
        return (try? trial.declareKonkan(playerID: local, maxDiscardPickups: roundRules.kind == .extraKonkan ? 3 : nil)) != nil
    }
    func declareKonkan() {
        guard canDeclareKonkan, let local = localPlayerIndex else { return }
        do {
            try game.declareKonkan(playerID: local, maxDiscardPickups: roundRules.kind == .extraKonkan ? 3 : nil)
            selected = []; analysisKey = nil; finishPlanKey = nil
            notice = "Konkan declared. Keep new melds in hand until the complete finish; one early Ta7shi is allowed."
            error = nil; sound(.tap)
        } catch { self.error = error.localizedDescription }
    }
    var human: Player {
        guard let index = localPlayerIndex, !isEliminated else {
            return Player(id: -1, name: standings.first(where: { $0.id == 0 })?.name ?? "You", hand: [])
        }
        return draft.players[index]
    }
    var isHumanTurn: Bool {
        guard let index = localPlayerIndex, !isEliminated else { return false }
        return state.currentPlayerIndex == index && state.phase != .finished && !isThinking && !isFinishing && !isDealing
    }
    var canAct: Bool { isHumanTurn && state.phase == .action }
    var canDrawDiscard: Bool {
        guard isHumanTurn, state.phase == .draw, !state.discard.isEmpty else { return false }
        return human.contract.maxDiscardPickups.map { human.roundProgress.discardPickups < $0 } ?? true
    }
    var canPlayCards: Bool { canAct && !state.mustDiscardToStart }
    var canMeld: Bool { canPlayCards && !human.contract.requiresKonkan }
    private var selectedMeldOptions: [Meld] {
        guard canMeld, selected.count >= 3 else { return [] }
        return MeldValidator.options(for: selectedCards).filter { canStageMelds([$0]) }
    }
    var canMeldSelection: Bool { !selectedMeldOptions.isEmpty }
    /// Offer the final throw only when the complete staged turn passes the engine's rules.
    var canDiscardSelection: Bool {
        guard canAct, selected.count == 1, let id = selected.first else { return false }
        return (try? game.preview(TurnPlan(actions: actions, discardCardID: id))) != nil
    }
    /// Reordering and selecting your own hand never spends a turn or exposes a card.
    var canArrange: Bool { localPlayerIndex != nil && !isEliminated && state.phase != .finished && !isDealing }
    /// How many cards a player visibly holds (during the deal, only those dealt so far).
    func heldCount(_ player: Player) -> Int {
        undealt.isEmpty ? player.hand.count : player.hand.filter { !undealt.contains($0.id) }.count
    }
    /// The stock as it looks: during the deal it still holds every card not dealt yet.
    var stockCount: Int { state.stock.count + undealt.count }
    /// Staged melds wait on the table until the discard commits the turn; undo takes them back.
    /// A set completed a moment ago still shows, whole, where it was.
    var visibleTable: [Meld] {
        let current = draft
        var table = current.table
        for set in lingering(in: current) { table.insert(set.meld, at: min(set.index, table.count)) }
        return table
    }
    var visibleFinishedMelds: [Meld] { draft.finishedMelds }
    /// The discard pile as this turn would leave it: a set you complete goes in (after a moment on the table).
    var visibleDiscard: [Card] {
        let current = draft
        let shown = Set(lingering(in: current).flatMap { $0.meld.cards.map(\.id) })
        return shown.isEmpty ? current.discard : current.discard.filter { !shown.contains($0.id) }
    }
    /// A completed set still waiting on the table (it never accepts more cards).
    func isLingering(_ meldID: UUID) -> Bool { lingeringSets.contains { $0.meld.id == meldID } }
    private func lingering(in current: GameState) -> [LingeringSet] {
        guard !lingeringSets.isEmpty else { return [] }
        let pile = Set(current.discard.map(\.id))
        return lingeringSets.filter { $0.meld.cards.allSatisfy { pile.contains($0.id) } }
    }
    var hand: [Card] {
        let held = undealt.isEmpty ? human.hand : human.hand.filter { !undealt.contains($0.id) }
        let sorted = held.sorted {
            let a = sortByRank ? ($0.rank?.rawValue ?? 20) * 10 + suitOrder($0) : suitOrder($0) * 20 + ($0.rank?.rawValue ?? 15)
            let b = sortByRank ? ($1.rank?.rawValue ?? 20) * 10 + suitOrder($1) : suitOrder($1) * 20 + ($1.rank?.rawValue ?? 15)
            return a == b ? $0.id < $1.id : a < b
        }
        guard !manualOrder.isEmpty else { return sorted }
        let positions = Dictionary(uniqueKeysWithValues: manualOrder.enumerated().map { ($0.element, $0.offset) })
        let fallback = Dictionary(uniqueKeysWithValues: sorted.enumerated().map { ($0.element.id, $0.offset + manualOrder.count) })
        return sorted.sorted { (positions[$0.id] ?? fallback[$0.id]!) < (positions[$1.id] ?? fallback[$1.id]!) }
    }
    func toggleSort() {
        sortByRank.toggle(); manualOrder = []; handGroups = []; groupsBeforeDraft = nil; selected = []
    }
    /// A freshly drawn card joins the right end of the hand; every other card keeps its place.
    private func placeAtRightEnd(_ cardID: Int) {
        manualOrder = hand.map(\.id).filter { $0 != cardID } + [cardID]
    }
    func groupIndex(for card: Card) -> Int? {
        handGroups.firstIndex { $0.cardIDs.contains(card.id) }
    }
    /// A prepared group scores only when it is a legal meld. Joker choices can span a range.
    func points(for group: HandGroup) -> ClosedRange<Int>? {
        let ids = Set(group.cardIDs)
        let cards = hand.filter { ids.contains($0.id) }
        guard ids.count == group.cardIDs.count, cards.count == ids.count else { return nil }
        let values = MeldValidator.options(for: cards).map(\.points)
        guard let minimum = values.min(), let maximum = values.max() else { return nil }
        return minimum...maximum
    }
    /// Ready melds follow the player's arrangement: a meld counts only when all of its cards sit
    /// next to each other in the hand. A manual group that is itself a legal meld and sits together
    /// stays one block; a partial group (say two of three Jacks) never blocks anything.
    /// The same analysis drives every ready outline, chip, Meld button and the prepared total.
    private var readyAnalysis: AdjacentMeldAnalysis {
        let cards = canArrange ? hand : []
        let groupIDs = cards.map { card in handGroups.first { $0.cardIDs.contains(card.id) }?.id }
        let key = ReadyKey(cards: cards, groups: groupIDs)
        if analysisKey != key || cachedAnalysis == nil {
            let locked: [Range<Int>] = handGroups.compactMap { group in
                let positions = cards.indices.filter { groupIDs[$0] == group.id }
                guard let first = positions.first, let last = positions.last, positions.count >= 3,
                      last - first + 1 == positions.count,
                      MeldValidator.options(for: positions.map { cards[$0] }).first != nil else { return nil }
                return first..<(last + 1)
            }
            analysisKey = key
            cachedAnalysis = MeldFinder.analyzeAdjacent(cards, locked: locked)
        }
        return cachedAnalysis!
    }
    var readyMelds: [Meld] { readyAnalysis.melds }
    /// Positions in `hand` covered by each ready meld, in the same order as `readyMelds`.
    var readyRanges: [Range<Int>] { readyAnalysis.blocks.map(\.range) }
    func readyMeldIndex(for card: Card) -> Int? {
        readyMelds.firstIndex { $0.slots.contains { $0.card.id == card.id } }
    }
    /// Arrangement never changes the rules engine; ready groups are informational.
    var preparedPoints: ClosedRange<Int> {
        let total = openingPoints + readyAnalysis.points
        return total...total
    }
    /// Ready groups can be laid on your action phase once they reach the 51 opening (or you are open).
    var canMeldReady: Bool {
        canStageMelds(readyMelds)
    }
    func canMeldReady(at index: Int) -> Bool {
        readyMelds.indices.contains(index) && canStageMelds([readyMelds[index]])
    }
    private func canStageMelds(_ melds: [Meld]) -> Bool {
        guard canMeld, !melds.isEmpty,
              let proposed = try? game.preview(actions: actions + melds.map { TurnAction.meld($0) }) else { return false }
        return human.isOpen || proposed.currentPlayer.isOpen
    }
    /// Meld all needs one card left over for the discard.
    var canMeldAll: Bool {
        canMeldReady && readyRanges.reduce(0) { $0 + $1.count } < hand.count
    }
    /// Lays every ready group at once, each in its best-scoring reading.
    func meldAll() {
        guard canMeldAll else { return }
        stageReady(readyMelds)
    }
    /// Lays one ready group; the others stay in your hand.
    func meldReady(at index: Int) {
        guard canMeldReady(at: index) else { return }
        stageReady([readyMelds[index]])
    }
    /// Lays ready groups. A set with a Joker asks which suit the Joker stands for (whoever later
    /// lays that exact card takes the Joker); everything else is laid at once.
    private func stageReady(_ melds: [Meld]) {
        guard canStageMelds(melds) else { return }
        showingMeldChoice = false
        var choices: [[Meld]] = []
        var direct: [Meld] = []
        for meld in melds {
            let suits = meld.kind == .set && meld.cards.contains(where: \.isJoker)
                ? MeldValidator.options(for: meld.cards).filter { $0.kind == .set } : []
            if suits.count > 1 { choices.append(suits) } else { direct.append(meld) }
        }
        if let first = choices.first {
            pendingMelds = direct
            options = first
            pendingChoices = Array(choices.dropFirst())
            showingMeldChoice = true
        } else {
            append(direct.map { TurnAction.meld($0) })
        }
    }
    /// A true Hand/Konkan is the only finish shortcut. Ordinary wins require playing each
    /// meld and Ta7shi yourself, then discarding; the UI must not reveal those opportunities.
    var handPlan: TurnPlan? {
        guard canPlayCards, let index = localPlayerIndex,
              human.contract.requiresKonkan || (actions.isEmpty && !human.hasLaidCards) else { return nil }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let key = try? encoder.encode(HandPlanFingerprint(state: state, actions: actions, order: hand.map(\.id), groups: handGroups.map(\.cardIDs)))
        if key == nil || finishPlanKey != key {
            finishPlanKey = key
            cachedFinishPlan = finishPlan(for: index)
        }
        return cachedFinishPlan
    }
    /// Only adjacent ready blocks count. A continuous run may be split at an end into
    /// the required separate 4-card (or 3-card) final meld; no scattered hand search is used.
    private func finishPlan(for index: Int) -> TurnPlan? {
        var layouts = [readyMelds]
        if human.contract.requiresKonkan {
            let target = human.roundProgress.usedPreOpeningTa7shi == 0 ? 4 : 3
            for (offset, meld) in readyMelds.enumerated() where meld.kind == .run && meld.cards.count >= target + 3 {
                let cards = meld.cards
                for atFront in [true, false] {
                    let first = Array(atFront ? cards.prefix(target) : cards.dropLast(target))
                    let second = Array(atFront ? cards.dropFirst(target) : cards.suffix(target))
                    for a in MeldValidator.options(for: first) where a.kind == .run {
                        for b in MeldValidator.options(for: second) where b.kind == .run {
                            var layout = readyMelds; layout.replaceSubrange(offset...offset, with: [a,b]); layouts.append(layout)
                        }
                    }
                }
            }
        }
        for layout in layouts {
            let melds = actions + layout.map { TurnAction.meld($0) }
            guard let preview = try? game.preview(actions: melds), preview.players[index].hand.count == 1,
                  let discard = preview.players[index].hand.first else { continue }
            let plan = TurnPlan(actions: melds, discardCardID: discard.id, declaresHand: true)
            if let finished = try? game.preview(plan), finished.result?.isKonkan == true || finished.result?.isPerfect == true { return plan }
        }
        return nil
    }
    var canFinishHand: Bool { canPlayCards && handPlan != nil }
    /// "Hand" (Konkan) is only a first-ever drop of every card at once; any other finish is a plain win.
    var finishIsKonkan: Bool {
        guard let plan = handPlan, let result = try? game.preview(plan) else { return false }
        return result.result?.isKonkan == true || result.result?.isPerfect == true
    }
    func finishHand() {
        guard canPlayCards, let plan = handPlan else {
            error = "Hand requires all 14 cards in new melds at once, before you have laid any cards, with one final card to discard."
            return
        }
        play(finish: plan)
    }
    /// The sound of a group of staged actions.
    private static func cue(for actions: [TurnAction]) -> GameSound {
        if actions.contains(where: { if case .swap = $0 { return true }; return false }) { return .jokerSwap }
        if actions.contains(where: { if case .meld = $0 { return true }; return false }) { return .meld }
        return .ta7shi
    }
    private static func pause(_ milliseconds: Int) async -> Bool {
        do { try await Task.sleep(for: .milliseconds(milliseconds)) } catch { return false }
        return !Task.isCancelled
    }
    /// A finish plays out the way it is played at the table: the new melds go down, each Ta7shi
    /// lands on its meld, a completed set shows whole and then goes into the discard pile, and the
    /// last card is thrown. The result appears once that card has landed.
    private func play(finish plan: TurnPlan) {
        guard let index = localPlayerIndex else { return }
        showingMeldChoice = false
        let steps = Self.steps(of: Array(plan.actions.dropFirst(actions.count)))
        error = nil
        isFinishing = true
        finishTask?.cancel()
        finishTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for step in steps {
                guard (try? self.game.preview(actions: self.actions + step)) != nil else {
                    self.isFinishing = false
                    self.error = "The finish no longer fits the table. Check your cards and try again."
                    return
                }
                self.withMotion(for: index) {
                    if self.groupsBeforeDraft == nil { self.groupsBeforeDraft = self.handGroups }
                    self.actions.append(contentsOf: step); self.selected = []; self.trimGroupsToHand()
                }
                self.sound(Self.cue(for: step))
                // Every card of the step lands before the next one moves.
                guard await Self.pause(Self.landing(self.lastMotionCount) + 120) else { return }
                if !self.lingeringSets.isEmpty {
                    // The completed set shows whole for a moment, then its four cards go into the pile.
                    guard await Self.pause(450) else { return }
                    self.withMotion(for: index) {}
                    guard await Self.pause(Self.landing(self.lastMotionCount) + 100) else { return }
                }
            }
            self.isFinishing = false
            self.submitHumanTurn(TurnPlan(actions: self.actions, discardCardID: plan.discardCardID, declaresHand: plan.declaresHand))
        }
    }
    /// The result waits until the round's last card has landed on the pile.
    private func holdResult() {
        holdsResult = true
        resultTask?.cancel()
        resultTask = Task { @MainActor [weak self] in
            guard await Self.pause(750), let self else { return }
            self.holdsResult = false
            self.finishRound()
            self.sound(self.didLocalSideWinResult ? .win : .lose)
        }
    }
    func clearSelection() { selected = [] }
    /// Switch is a private arrangement action, available even during another player's turn.
    func switchSelected() {
        guard canArrange else { return }
        let current = hand
        let positions = current.indices.filter { selected.contains(current[$0].id) }
        guard selected.count == 2, positions.count == 2 else { error = "Select exactly two cards to switch their positions."; return }
        var order = current.map(\.id)
        order.swapAt(positions[0], positions[1])
        manualOrder = order
        selected = []; error = nil
        sound(.arrange)
    }
    /// Selection is independent of grouping: a group keeps its highlight after deselection.
    /// The group keeps the order the cards were picked in: the first-picked card comes first.
    func groupSelectedAtFront() {
        guard canArrange else { return }
        let current = hand
        let owned = Set(current.map(\.id))
        let picked = selectionOrder.filter { owned.contains($0) }
        guard picked.count >= 2 else { return }
        let ids = Set(picked)
        manualOrder = picked + current.filter { !ids.contains($0.id) }.map(\.id)
        persistGroup(cardIDs: picked)
        selected = []; error = nil
        sound(.arrange)
    }
    /// Keyboard shortcuts, without modifier keys. Each does nothing when its move is not available.
    enum Shortcut: String, CaseIterable {
        /// D: draw from the stock.
        case draw = "d"
        /// F: take the top card of the discard pile.
        case takeDiscard = "f"
        /// S: switch the two selected cards.
        case switchCards = "s"
        /// G: group the selected cards, in the order they were picked, at the front of the hand.
        case group = "g"
        /// M: meld the selected cards, or else every ready group (Meld all).
        case meld = "m"
        /// B: put a picked-up discard back.
        case putBack = "b"
        var title: String {
            switch self {
            case .draw: "Draw from the stock"
            case .takeDiscard: "Take the top discard"
            case .switchCards: "Switch the two selected cards"
            case .group: "Group the selected cards"
            case .meld: "Meld"
            case .putBack: "Put the picked-up card back"
            }
        }
    }
    func perform(_ shortcut: Shortcut) {
        switch shortcut {
        case .draw:
            if isHumanTurn && state.phase == .draw && !(state.stock.isEmpty && state.discard.count <= 1) { draw(.stock) }
        case .takeDiscard:
            if isHumanTurn && state.phase == .draw && !state.discard.isEmpty { draw(.discard) }
        case .switchCards:
            if canArrange && selected.count == 2 { switchSelected() }
        case .group:
            if canArrange && selected.count >= 2 { groupSelectedAtFront() }
        case .meld:
            if canMeld && selected.count >= 3 { stageSelection() }
            else if canMeldAll { meldAll() }
            else if let index = readyMelds.indices.first(where: { canMeldReady(at: $0) }) { meldReady(at: index) }
        case .putBack:
            if canAct && state.drawnDiscardID != nil { undoDraw() }
        }
    }
    private func persistGroup(cardIDs: [Int]) {
        let ids = Set(cardIDs)
        guard ids.count >= 2 else { return }
        if let index = handGroups.firstIndex(where: { Set($0.cardIDs) == ids }) {
            let group = HandGroup(id: handGroups[index].id, cardIDs: cardIDs)
            handGroups[index] = group
            if let savedIndex = groupsBeforeDraft?.firstIndex(where: { $0.id == group.id }) {
                groupsBeforeDraft?[savedIndex] = group
            }
            return
        }
        let group = HandGroup(id: UUID(), cardIDs: cardIDs)
        handGroups.removeAll { !Set($0.cardIDs).isDisjoint(with: ids) }
        handGroups.append(group)
        if groupsBeforeDraft != nil {
            groupsBeforeDraft?.removeAll { !Set($0.cardIDs).isDisjoint(with: ids) }
            groupsBeforeDraft?.append(group)
        }
    }
    private func trimGroupsToHand() {
        let owned = Set(human.hand.map(\.id))
        handGroups = handGroups.compactMap { group in
            let remaining = group.cardIDs.filter { owned.contains($0) }
            return remaining.count >= 2 ? HandGroup(id: group.id, cardIDs: remaining) : nil
        }
        selected.formIntersection(owned)
    }
    private func restoreDraftGroups() {
        if let previous = groupsBeforeDraft { handGroups = previous }
        groupsBeforeDraft = nil
        trimGroupsToHand()
    }
    var selectedCards: [Card] { hand.filter { selected.contains($0.id) } }
    /// Points laid this turn toward the 51 opening: new melds, plus cards added to those same new melds.
    var openingPoints: Int {
        let current = draft
        var total = 0
        var laid: Set<UUID> = []
        for action in actions {
            switch action {
            case .meld(let meld):
                laid.insert(meld.id); total += meld.points
            case .add(let ids, let meldID) where laid.contains(meldID):
                let slots = current.table.first { $0.id == meldID }?.slots ?? []
                total += ids.reduce(0) { sum, id in sum + (slots.first { $0.card.id == id }?.face.rank.points ?? (human.hand.first { $0.id == id }?.rank?.points ?? 0)) }
            default:
                break
            }
        }
        return total
    }
    /// Ta7shi needs you to be open, except on a meld you laid yourself this turn (it is part of your drop).
    func canAdd(to meld: Meld) -> Bool {
        guard canPlayCards else { return false }
        if human.contract.requiresKonkan {
            return !human.isOpen && human.roundProgress.usedPreOpeningTa7shi < human.contract.ta7shiAllowance && state.table.contains { $0.id == meld.id }
        }
        return human.isOpen || actions.contains { if case .meld(let laid) = $0 { return laid.id == meld.id }; return false }
    }
    var phaseLabel: String {
        if let winner = matchWinnerName { return "\(winner) wins the match" }
        if state.phase == .finished { return "Round complete" }
        if isEliminated { return botStep ?? "Watching \(state.currentPlayer.name)" }
        if dealStage == .shuffling { return "Shuffling the cards…" }
        if dealStage == .dealing { return "Dealing the cards…" }
        if dealStage == .collecting { return "Placing the remaining deck…" }
        if isThinking { return botStep ?? "Computer is thinking…" }
        if isFinishing { return "Your turn · Laying your cards…" }
        if !isHumanTurn { return state.currentPlayerIndex == localPlayerIndex ? "Your turn" : "\(state.currentPlayer.name)’s turn" }
        if state.mustDiscardToStart { return "Your first move · Discard one card" }
        return state.phase == .draw ? "Your turn · Draw one card" : "Your turn · Meld, then discard"
    }
    private func suitOrder(_ c: Card) -> Int {
        guard let suit = c.suit else { return 5 }
        switch suit { case .clubs: return 0; case .diamonds: return 1; case .spades: return 2; case .hearts: return 3 }
    }
    func select(_ card: Card) {
        guard canArrange, human.hand.contains(card) else { return }
        if selected.contains(card.id) { selected.remove(card.id) } else { selected.insert(card.id) }
    }
    /// Double tap uses the same authoritative final-discard path as the button.
    func discardCard(_ card: Card) {
        guard canAct, human.hand.contains(card) else { return }
        selected = [card.id]
        discard()
    }
    /// Dragging one card onto the discard pile discards it, under the same rules as the button.
    /// Returns whether the discard happened, so a rejected drop snaps back.
    @discardableResult
    func dropDiscard(_ payloads: [String]) -> Bool {
        guard canAct, let ids = decodePayloads(payloads) else { return false }
        guard ids.count == 1, let card = human.hand.first(where: { ids.contains($0.id) }) else {
            error = "Drag a single card onto the discard pile."
            return false
        }
        let before = (state.turnNumber, state.phase)
        discardCard(card)
        // A throw waiting for a completed set to reach the pile counts as accepted.
        return (state.turnNumber, state.phase) != before || isFinishing
    }
    /// A selected packet moves together; an unselected card can be placed independently.
    func dragPayload(for card: Card) -> String {
        guard canArrange, human.hand.contains(card) else { return "" }
        let owned = Set(human.hand.map(\.id))
        let moving: Set<Int>
        if selected.contains(card.id) { moving = selected.intersection(owned) }
        else { moving = [card.id] }
        let ids = hand.filter { moving.contains($0.id) }.map(\.id)
        return "konkan:" + ids.map(String.init).joined(separator: ",")
    }
    @discardableResult
    func dropCards(_ payloads: [String], onto target: Card? = nil, meld: Meld? = nil) -> Bool {
        if let meld {
            guard target == nil, canAdd(to: meld),
                  let ids = decodePayloads(payloads), !ids.isEmpty else { return false }
            return placeOnMeld(ids.sorted(), meld: meld)
        }
        guard let target, let index = hand.firstIndex(where: { $0 == target }) else { return false }
        return moveCards(payloads, to: index)
    }
    /// An insertion boundary is measured before removal (0 is the front, count is the end).
    /// Validation completes before any private ordering, selection, or groups are changed.
    @discardableResult
    func moveCards(_ payloads: [String], to index: Int) -> Bool {
        guard canArrange else { return false }
        let original = hand
        guard (0...original.count).contains(index), let ids = decodePayloads(payloads) else { return false }
        let moving = original.filter { ids.contains($0.id) }.map(\.id)
        guard !moving.isEmpty else { return false }
        let insertion = original.prefix(index).filter { !ids.contains($0.id) }.count
        var order = original.filter { !ids.contains($0.id) }.map(\.id)
        order.insert(contentsOf: moving, at: insertion)
        manualOrder = order
        selected = []; error = nil
        sound(.arrange)
        return true
    }
    private func decodePayloads(_ payloads: [String]) -> Set<Int>? {
        guard !payloads.isEmpty else { return nil }
        var ids: Set<Int> = []
        for payload in payloads {
            guard payload.hasPrefix("konkan:") else { return nil }
            let tokens = payload.dropFirst(7).split(separator: ",", omittingEmptySubsequences: false)
            let parsed = tokens.compactMap { Int($0) }
            guard !parsed.isEmpty, parsed.count == tokens.count, Set(parsed).count == parsed.count else { return nil }
            ids.formUnion(parsed)
        }
        let owned = Set(human.hand.map(\.id))
        guard !ids.isEmpty, ids.isSubset(of: owned) else { return nil }
        return ids
    }
    func draw(_ source: DrawSource) {
        guard isHumanTurn else { return }
        do {
            try game.draw(source)
            showingMeldChoice = false
            selected = []
            if let index = localPlayerIndex, let card = state.players[index].hand.last {
                placeAtRightEnd(card.id)
                // A stock card turns face up on its way into your own hand.
                emitMotion(card, from: source == .stock ? .stock : .discard, to: .player(index),
                           startsFaceDown: source == .stock, endsFaceDown: false)
            }
            error = nil
            sound(source == .stock ? .draw : .takeDiscard)
            if source == .discard {
                notice = human.isOpen ? "Meld it or keep it, then discard another card."
                    : "Open with 51 this turn (the picked-up card may stay in your hand), or tap Put back and draw from the stock."
            } else {
                notice = "Choose cards to meld, or select one card to discard."
            }
        } catch { self.error = error.localizedDescription; sound(.invalid) }
    }
    func undoDraw() {
        guard isHumanTurn else { return }
        do {
            // The picked card flies back onto the pile, staged cards back into the hand.
            try withLocalMotion {
                try game.undoDraw(); actions = []; selected = []; restoreDraftGroups()
            }
            showingMeldChoice = false
            error = nil; notice = "The card is back on the pile. You draw from the stock."
            sound(.putBack)
            // The same card cannot be taken again: once it has landed on the pile, you draw from the stock.
            let wait = Self.landing(lastMotionCount) + 80
            isFinishing = true
            finishTask?.cancel()
            finishTask = Task { @MainActor [weak self] in
                guard await Self.pause(wait), let self else { return }
                self.isFinishing = false
                self.draw(.stock)
            }
        }
        catch { self.error = error.localizedDescription; sound(.invalid) }
    }
    func stageSelection() {
        guard canMeld else { return }
        showingMeldChoice = false
        options = selectedMeldOptions
        guard !options.isEmpty else { error = nil; sound(.invalid); return }
        if options.count == 1 { stage(options[0]) } else { showingMeldChoice = true }
    }
    func stage(_ meld: Meld) {
        guard canMeld else { return }
        if showingMeldChoice {
            guard options.contains(meld) else { return }
            pendingMelds.append(meld)
            if !pendingChoices.isEmpty {
                options = pendingChoices.removeFirst()
                return
            }
            append(pendingMelds.map { TurnAction.meld($0) })
            showingMeldChoice = false
        } else {
            append(.meld(meld))
            options = []
        }
    }
    func add(to meld: Meld) {
        guard canPlayCards && !selected.isEmpty else { return }
        placeOnMeld(selected.sorted(), meld: meld)
    }
    /// Cards put on a table meld (with + or by dropping). A card that is exactly what one of the
    /// meld's Jokers stands for takes that Joker, which may be kept in hand or played.
    /// Any other card is added; a fourth card completes a set (and an Ace-to-Ace run is complete too):
    /// a completed meld goes into the discard pile.
    /// The moves that put these cards on a meld: an exact card takes the matching Joker, the rest are added.
    private func placement(_ ids: [Int], on meld: Meld) -> [TurnAction] {
        let live = visibleTable.first { $0.id == meld.id } ?? meld
        var remaining = ids
        var placed: [TurnAction] = []
        for slot in live.slots where slot.card.isJoker && !human.contract.requiresKonkan {
            if let index = remaining.firstIndex(where: { id in human.hand.first(where: { $0.id == id })?.face == slot.face }) {
                placed.append(.swap(cardID: remaining.remove(at: index), meldID: live.id, jokerID: slot.card.id))
            }
        }
        if !remaining.isEmpty { placed.append(.add(cardIDs: remaining.sorted(), to: live.id)) }
        return placed
    }
    /// Whether the selected cards can go onto this meld right now (a Ta7shi, or taking a Joker with its card).
    func accepts(_ meld: Meld) -> Bool {
        guard canAdd(to: meld), !selected.isEmpty else { return false }
        let placed = placement(selected.sorted(), on: meld)
        return !placed.isEmpty && (try? game.preview(actions: actions + placed)) != nil
    }
    @discardableResult
    private func placeOnMeld(_ ids: [Int], meld: Meld) -> Bool {
        let placed = placement(ids, on: meld)
        guard append(placed) else { return false }
        if placed.contains(where: { if case .swap = $0 { return true }; return false }) {
            notice = "You took the Joker. Keep it or play it, then discard one card."
        }
        return true
    }
    func swap(in meld: Meld, joker: Card) {
        guard canMeld else { return }
        guard let cardID = selected.first, selected.count == 1 else { error = "Select the exact natural card represented by this Joker first."; return }
        append(.swap(cardID: cardID, meldID: meld.id, jokerID: joker.id))
    }
    @discardableResult
    private func append(_ action: TurnAction) -> Bool { append([action]) }
    @discardableResult
    private func append(_ newActions: [TurnAction]) -> Bool {
        guard canPlayCards, !newActions.isEmpty else { return false }
        if human.contract.requiresKonkan && newActions.contains(where: { if case .meld = $0 { true } else { false } }) { return false }
        do {
            let proposed = try game.preview(actions: actions + newActions)
            guard human.contract.requiresKonkan || human.isOpen || proposed.currentPlayer.isOpen else {
                error = nil
                return false
            }
            withLocalMotion {
                if groupsBeforeDraft == nil { groupsBeforeDraft = handGroups }
                actions.append(contentsOf: newActions); selected = []; error = nil
                trimGroupsToHand()
            }
            notice = "Cards staged. Finish your opening with 51+ points, then discard one card."
            if human.isOpen { notice = "Cards staged. Add more, or select one card and discard to finish." }
            sound(Self.cue(for: newActions))
            return true
        } catch { self.error = error.localizedDescription; sound(.invalid); return false }
    }
    func clearDraft() {
        // Not while a finish or a throw is playing out: those moves are already on their way.
        guard isHumanTurn else { return }
        showingMeldChoice = false
        withLocalMotion {
            actions = []; selected = []; restoreDraftGroups()
        }
        error = nil; notice = "Your staged moves have been returned to your hand."
    }
    func discard() {
        guard canAct, selected.count == 1, let id = selected.first else { error = "Select exactly one card to discard."; return }
        submitHumanTurn(TurnPlan(actions: actions, discardCardID: id))
    }
    private func submitHumanTurn(_ plan: TurnPlan) {
        guard canAct, let index = localPlayerIndex else { return }
        do {
            // Staged melds already flew to the table while staging; only the throw flies now.
            _ = try game.preview(plan)
            showingMeldChoice = false
            guard let discarded = human.hand.first(where: { $0.id == plan.discardCardID }) else { throw GameError.cardNotInHand }
            if !lingeringSets.isEmpty {
                // A set completed a moment ago goes into the pile first; the throw follows once it has landed.
                withMotion(for: index) {}
                let staged = actions, wait = Self.landing(lastMotionCount) + 100
                isFinishing = true
                finishTask?.cancel()
                finishTask = Task { @MainActor [weak self] in
                    guard await Self.pause(wait), let self else { return }
                    self.isFinishing = false
                    guard self.actions == staged else { return }
                    self.submitHumanTurn(plan)
                }
                return
            }
            try game.submit(plan)
            emitMotion(discarded, from: .player(index), to: .discard, faceDown: false)
            sound(.discard)
            actions = []; selected = []; error = nil
            groupsBeforeDraft = nil; trimGroupsToHand()
            if state.phase == .finished { holdResult() } else { runComputers() }
        } catch {
            self.error = error.localizedDescription
            sound(.invalid)
            // The usual way out of an unusable pickup: return it and draw from the stock.
            if state.drawnDiscardID != nil, let rule = error as? GameError,
               [.discardMustOpen, .openingRequired].contains(rule) {
                self.error = error.localizedDescription + " If you cannot, tap Put back and draw from the stock."
            }
        }
    }
    func hint() {
        guard canAct else { return }
        guard let plan = GameAdvisor.plan(for: game) else {
            error = state.drawnDiscardID != nil ? "You cannot open this turn after the pickup. Tap Put back and draw from the stock."
                : "No complete legal turn is available."
            return
        }
        withLocalMotion {
            let originalGroups = groupsBeforeDraft ?? handGroups
            groupsBeforeDraft = plan.actions.isEmpty ? nil : originalGroups
            handGroups = originalGroups
            actions = plan.actions
            selected = [plan.discardCardID]
            trimGroupsToHand()
        }
        error = nil
        notice = plan.actions.isEmpty ? "Suggested discard selected. Keep useful pairs and runs together." : "Suggested melds staged and discard selected. Review, then finish your turn."
    }
    func newGame(playerCount count: Int? = nil, difficulty level: Difficulty? = nil, turnDuration seconds: Int? = nil, keepScores: Bool = false, configuration chosenConfiguration: MatchConfiguration? = nil) {
        let requestedCount = count ?? playerCount
        guard (2...4).contains(requestedCount) else { error = "Choose two to four players for a new match."; return }
        guard seconds == nil || [15, 30, 60].contains(seconds!) else { error = "Choose a 15-second, 30-second or 1-minute timer."; return }
        let chosen = chosenConfiguration ?? configuration
        do { try chosen.validatePlayerCount(requestedCount) } catch { self.error = error.localizedDescription; return }
        resettingGame = true
        defer { resettingGame = false; synchronizeTurnTimer() }
        timeoutTask?.cancel(); timeoutTask = nil; resolvingTimeout = false
        stopTurnTimer()
        if let seconds { turnDuration = seconds; timerEnabled = true }
        turnTimeRemaining = turnDuration
        let changedCount = count.map { $0 != playerCount } ?? false
        if let level { difficulty = level }
        dealTask?.cancel(); dealTask = nil; dealStage = nil; undealt = []; dealerTopCard = nil
        aiTask?.cancel(); isThinking = false; botActions = []; botStep = nil
        lingerTask?.cancel(); lingerTask = nil; lingeringSets = []
        finishTask?.cancel(); finishTask = nil; isFinishing = false
        resultTask?.cancel(); resultTask = nil; holdsResult = false
        let continueMatch = keepScores && !changedCount && chosen == configuration && matchWinnerName == nil && roundNumber < chosen.effectiveRoundCount
        configuration = chosen
        if continueMatch {
            roundNumber += 1
            seatIDs = standings.map(\.id)
            if let winner = lastWinnerSeatID { lastStarterSeatID = winner }
        } else {
            playerCount = requestedCount
            roundNumber = 1
            standings = ["You", "Narin", "Dara", "Roj"].prefix(playerCount).enumerated().map { MatchStanding(id: $0.offset, name: $0.element) }
            seatIDs = standings.map(\.id)
            lastStarterSeatID = 0; lastWinnerSeatID = nil
            matchWinnerName = nil; matchWinnerSide = nil; completedRoundPenalties = []
        }
        roundPenalties = []; roundSidePenalties = []; pointsChallengeSucceeded = nil
        roundRules = try! MatchRound(configuration: configuration, number: roundNumber, seatScores: standings.map(\.score))
        let names = seatIDs.map { id in standings.first(where: { $0.id == id })!.name }
        let starter = seatIDs.firstIndex(of: lastStarterSeatID) ?? 0
        game = try! Game(playerNames: names, startingPlayer: starter, roundContracts: roundRules.initialContracts)
        scoredRoundNumber = nil
        updateActiveScores()
        actions = []; selected = []; manualOrder = []; handGroups = []; groupsBeforeDraft = nil
        options = []; showingMeldChoice = false; error = nil
        cardMotions = []
        analysisKey = nil; cachedAnalysis = nil; finishPlanKey = nil; cachedFinishPlan = nil
        if isEliminated { notice = "Watching the table." }
        else if state.currentPlayerIndex == localPlayerIndex { notice = "You have 15 cards. Discard one card to begin the round." }
        else { notice = "A new round is on the table. The starting player discards first." }
        if animatesDeal { playDeal() }
        else {
            sound(.deal)
            if state.currentPlayerIndex != localPlayerIndex { runComputers() }
        }
    }
    /// The deck riffles and bridges in the center, deals three cards at a time, then moves the
    /// remaining stack into the draw area. The turn clock starts only after the stack lands.
    /// Deal three cards at a time to each
    /// player in turn, starting with the round's starter, until everyone has 14; the starter takes a 15th.
    private func playDeal() {
        let players = state.players
        let starter = state.currentPlayerIndex
        let order = players.indices.map { (starter + $0) % players.count }
        var chunks: [[(card: Card, seat: Int)]] = []
        var dealt = Array(repeating: 0, count: players.count)
        while order.contains(where: { dealt[$0] < min(14, players[$0].hand.count) }) {
            for seat in order where dealt[seat] < min(14, players[seat].hand.count) {
                let take = min(roundRules.dealBatchSize, min(14, players[seat].hand.count) - dealt[seat])
                chunks.append(players[seat].hand[dealt[seat]..<(dealt[seat] + take)].map { ($0, seat) })
                dealt[seat] += take
            }
        }
        for seat in order where players[seat].hand.count > dealt[seat] {
            chunks.append(players[seat].hand[dealt[seat]...].map { ($0, seat) })
        }
        undealt = Set(players.flatMap(\.hand).map(\.id))
        dealerTopCard = chunks.first?.first?.card
        dealStage = .shuffling
        dealTask = Task { @MainActor [weak self] in
            guard let self else { return }
            // Split, bend both inner edges, interleave, bridge down and square the deck.
            self.sound(.shuffleBend)
            guard await Self.pause(650) else { return }
            self.sound(.shuffleRiffle)
            guard await Self.pause(850) else { return }
            self.sound(.shuffleBridge)
            guard await Self.pause(750) else { return }
            self.sound(.deckSquare)
            guard await Self.pause(150) else { return }
            self.dealStage = .dealing
            for (chunkIndex, chunk) in chunks.enumerated() {
                for (card, seat) in chunk {
                    // Each card you receive joins the right end of your hand, in the order it arrives.
                    if seat == self.localPlayerIndex { self.manualOrder.append(card.id) }
                    self.undealt.remove(card.id)
                    // Your own cards turn face up as they reach you; the others stay hidden.
                    self.emitMotion(card, from: .dealer, to: .player(seat), startsFaceDown: true, endsFaceDown: seat != self.localPlayerIndex)
                }
                self.dealerTopCard = chunks.indices.contains(chunkIndex + 1) ? chunks[chunkIndex + 1].first?.card : self.state.stock.last
                self.sound(.draw)
                guard await Self.pause(300) else { return }
            }
            guard await Self.pause(450) else { return }
            self.dealStage = .collecting
            guard await Self.pause(550) else { return }
            self.finishDeal()
        }
    }
    /// Skips the rest of the shuffle and the deal.
    func skipDeal() {
        guard isDealing else { return }
        dealTask?.cancel()
        finishDeal()
    }
    private func finishDeal() {
        // Skipped: the cards still on their way join the right end of your hand.
        if let index = localPlayerIndex {
            let placed = Set(manualOrder)
            manualOrder += state.players[index].hand.map(\.id).filter { !placed.contains($0) }
        }
        dealTask = nil; undealt = []; dealerTopCard = nil; dealStage = nil
        if state.currentPlayerIndex != localPlayerIndex { runComputers() } else { sound(.yourTurn) }
    }
    private func updateActiveScores() {
        scores = seatIDs.map { id in sideStandings.first(where: { $0.id == sideID(for: id) })?.score ?? 0 }
    }
    private func finishRound() {
        guard let result = state.result, scoredRoundNumber != roundNumber else { return }
        do {
            // The policy retains the round-start gap; resolve before adding this round's penalties.
            let outcome = try roundRules.resolve(result: result, players: state.players)
            guard outcome.penalties.count == seatIDs.count else { throw GameError.invalidSetup("Round scores must include every seat.") }
            roundPenalties = outcome.penalties
            roundSidePenalties = outcome.sidePenalties
            for (index, penalty) in outcome.penalties.enumerated() {
                guard let standing = standings.firstIndex(where: { $0.id == seatIDs[index] }) else { continue }
                standings[standing].score += penalty
            }
            completedRoundPenalties.append(outcome.penalties)
            scoredRoundNumber = roundNumber
            lastWinnerSeatID = seatIDs[result.winnerIndex]
            pointsChallengeSucceeded = outcome.pointsChallengeSucceeded
            updateActiveScores()
            matchWinnerSide = outcome.winnerSide
            if let side = outcome.winnerSide { matchWinnerName = sideStandings.first(where: { $0.id == side })?.name }
            if let winner = matchWinnerName { notice = "\(winner) wins the match." }
            else { notice = "\(roundTitle) is complete. Scores carry into the next round." }
        } catch { self.error = error.localizedDescription }
    }
    private func emitMotion(_ card: Card, from source: CardLocation, to destination: CardLocation, faceDown: Bool) {
        emitMotion(card, from: source, to: destination, startsFaceDown: faceDown, endsFaceDown: faceDown)
    }
    private func emitMotion(_ card: Card, from source: CardLocation, to destination: CardLocation, startsFaceDown: Bool, endsFaceDown: Bool, style: MotionStyle = .plain) {
        cardMotions.append(CardMotion(card: card, source: source, destination: destination, startsFaceDown: startsFaceDown, endsFaceDown: endsFaceDown, style: style))
        if cardMotions.count > 128 { cardMotions.removeFirst(cardMotions.count - 128) }
    }
    /// Where each card sits for one seat: that seat's hand, the table melds, the discard pile.
    private func places(for playerIndex: Int) -> [(card: Card, place: CardLocation)] {
        guard draft.players.indices.contains(playerIndex) else { return [] }
        let held = playerIndex == localPlayerIndex ? hand : draft.players[playerIndex].hand
        return held.map { ($0, CardLocation.player(playerIndex)) }
            + visibleTable.flatMap { meld in meld.cards.map { ($0, CardLocation.table(meld.id)) } }
            + visibleFinishedMelds.flatMap(\.cards).map { ($0, CardLocation.finished) }
            + visibleDiscard.map { ($0, CardLocation.discard) }
    }
    /// Every card whose place changed gets a flight, so nothing jumps. A computer's own cards leave
    /// and enter its hidden hand face down. A set still lingering on the table leaves for the pile
    /// with this change; a set this change completes lingers until the next one (or `setLinger`).
    @discardableResult
    private func withMotion<T>(for playerIndex: Int, _ change: () throws -> T) rethrows -> T {
        let hidden = playerIndex != localPlayerIndex
        let before = Dictionary(places(for: playerIndex).map { ($0.card.id, $0.place) }, uniquingKeysWith: { first, _ in first })
        let previous = draft
        let wasLingering = Set(lingeringSets.map { .table($0.meld.id) as CardLocation })
        lingeringSets = []; lingerTask?.cancel(); lingerTask = nil
        func emitMoves() {
            var count = 0, setLeft = false
            let moves = places(for: playerIndex).compactMap { card, place -> (Card, CardLocation, CardLocation)? in
                guard let old = before[card.id], old != place else { return nil }
                return (card, old, place)
            }
            // A Joker taken with its exact card: the Joker leaves a table meld for the hand while the natural card
            // takes its slot. Both flights get the swap showpiece.
            let jokerLeft = Set(moves.compactMap { card, old, place -> UUID? in
                guard card.isJoker, case .table(let id) = old, place == .player(playerIndex) else { return nil }
                return id
            })
            for (card, old, place) in moves {
                var style = MotionStyle.plain
                if case .table(let id) = old, card.isJoker, jokerLeft.contains(id) { style = .jokerSwap }
                if case .table(let id) = place, !card.isJoker, old == .player(playerIndex), jokerLeft.contains(id) { style = .jokerSwap }
                emitMotion(card, from: old, to: place,
                           startsFaceDown: hidden && old == .player(playerIndex),
                           endsFaceDown: hidden && place == .player(playerIndex), style: style)
                count += 1
                if place == .discard && wasLingering.contains(old) { setLeft = true }
            }
            lastMotionCount = count
            if setLeft { sound(.setComplete) }
        }
        do {
            let result = try change()
            lingeringSets = Self.completedSets(from: previous, to: draft, by: playerIndex, laid: actions + botActions)
            emitMoves()
            return result
        } catch {
            emitMoves()
            throw error
        }
    }
    /// Sets that a change completed (a fourth card added, or four laid at once), as they looked
    /// whole. The engine has already moved their cards to the end of the discard pile.
    private static func completedSets(from previous: GameState, to current: GameState, by playerIndex: Int, laid: [TurnAction]) -> [LingeringSet] {
        let old = previous.discard.map(\.id)
        guard current.discard.count > old.count, current.discard.prefix(old.count).map(\.id) == old else { return [] }
        let added = Array(current.discard.dropFirst(old.count))
        let stillOnTable = Set(current.table.map(\.id))
        let laidMelds = laid.compactMap { action -> Meld? in if case .meld(let meld) = action { return meld }; return nil }
        var sets: [LingeringSet] = []
        // The engine appends each completed meld's cards together (four for a set, fourteen for an Ace-to-Ace run).
        var start = 0
        while start < added.count {
            let first = added[start]
            // Completed by Ta7shi: the meld that left the table (a Joker may have been taken from it in the same move).
            if let index = previous.table.firstIndex(where: { !stillOnTable.contains($0.id) && $0.cards.contains { $0.id == first.id } }) {
                let meld = previous.table[index]
                let size = meld.kind == .set ? 4 : 14
                let cards = Array(added[start..<min(added.count, start + size)])
                let extra = cards.filter { card in !meld.cards.contains { $0.id == card.id } }
                let whole = (try? MeldValidator.extending(meld, with: extra)).map { Meld(id: meld.id, kind: $0.kind, slots: $0.slots, ownerIndex: meld.ownerIndex, runStart: $0.runStart) }
                    ?? Meld(id: meld.id, kind: meld.kind, slots: cards.map { card in
                        MeldSlot(card: card, face: meld.slots.first { $0.card.id == card.id }?.face ?? card.face ?? meld.slots.first { $0.card.isJoker }?.face ?? meld.slots[0].face)
                    }, ownerIndex: meld.ownerIndex, runStart: meld.runStart)
                sets.append(LingeringSet(meld: whole, index: index))
                start += cards.count
                continue
            }
            // Laid complete at once: the meld from the move itself (its chosen Joker faces), owned by whoever laid it.
            if var meld = laidMelds.first(where: { $0.cards.contains { $0.id == first.id } }) {
                meld.ownerIndex = playerIndex
                sets.append(LingeringSet(meld: meld, index: current.table.count + sets.count))
                start += meld.cards.count
                continue
            }
            start += 1
        }
        return sets
    }
    /// Staging, undo and hints move cards between your hand, the table and the discard pile.
    /// A set you complete shows whole for a moment, then its cards fly into the pile.
    private func withLocalMotion<T>(_ change: () throws -> T) rethrows -> T {
        guard let index = localPlayerIndex, !isEliminated else { return try change() }
        let result = try withMotion(for: index, change)
        if !lingeringSets.isEmpty {
            let wait = Self.landing(lastMotionCount) + 450
            lingerTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(wait)) } catch { return }
                guard let self, !Task.isCancelled, !self.lingeringSets.isEmpty else { return }
                self.withMotion(for: index) {}
            }
        }
        return result
    }
    /// A pause long enough to watch one step land (a flight lasts about half a second).
    private static let stepPause = 1_050
    private enum BotStepKind { case swap, meld, add }
    private static func kind(of action: TurnAction) -> BotStepKind {
        switch action { case .swap: .swap; case .meld: .meld; case .add: .add }
    }
    /// A computer's actions as visible steps: Joker swaps, then all new melds together,
    /// then each addition (Ta7shi) on its own.
    private static func steps(of actions: [TurnAction]) -> [[TurnAction]] {
        var steps: [[TurnAction]] = []
        for action in actions {
            if let last = steps.last?.last, kind(of: last) == kind(of: action), kind(of: action) != .add {
                steps[steps.count - 1].append(action)
            } else {
                steps.append([action])
            }
        }
        return steps
    }
    private func runComputers() {
        guard state.phase != .finished, state.currentPlayerIndex != localPlayerIndex else { return }
        isThinking = true
        aiTask = Task { @MainActor [weak self] in
            guard let self else { return }
            /// Pauses scale with Settings → Computer speed.
            @MainActor func pause(_ milliseconds: Int) async -> Bool {
                do { try await Task.sleep(for: .milliseconds(Int(Double(milliseconds) * self.paceFactor))) } catch { return false }
                return !Task.isCancelled
            }
            /// Long enough to watch a step, and never before its cards have landed.
            @MainActor func stepWait() -> Int { max(Self.stepPause, Self.landing(self.lastMotionCount) + 350) }
            while !Task.isCancelled && self.state.currentPlayerIndex != self.localPlayerIndex && self.state.phase != .finished {
                let playerIndex = self.state.currentPlayerIndex
                let name = self.state.players[playerIndex].name
                self.botStep = "\(name) is thinking…"
                // Let the previous throw land before the computer reaches for a pile.
                guard await pause(650) else { return }
                do {
                    // The declaration uses only the bot's own visible-to-it hand, before drawing.
                    if self.roundRules.canDeclareKonkan(seat: playerIndex), !self.state.currentPlayer.contract.requiresKonkan,
                       !self.state.currentPlayer.hasLaidCards, !self.state.currentPlayer.isOpen {
                        let snapshot=self.game, extra=self.roundRules.kind == .extraKonkan, gap=self.roundRules.gaps[playerIndex]
                        let declared = await Task.detached(priority: .userInitiated) {
                            var trial=snapshot
                            if extra || gap >= 60 {
                                let covered=MeldFinder.analyze(snapshot.state.currentPlayer.hand).melds.reduce(0) { $0 + $1.cards.count }
                                if covered >= 10 { try? trial.declareKonkan(playerID: playerIndex, maxDiscardPickups: extra ? 3 : nil) }
                            }
                            return trial
                        }.value
                        guard !Task.isCancelled else { return }
                        self.game=declared
                    }
                    var plan: TurnPlan?
                    // Step 1: draw.
                    if self.state.phase == .draw {
                        // The level decides whether the computer takes the top discard, and how it plays the turn.
                        // The thinking runs off the main thread, so the table keeps animating meanwhile.
                        let snapshot = self.game, level = self.difficulty
                        let pickup: (game: Game, plan: TurnPlan)? = await Task.detached(priority: .userInitiated) {
                            guard GameAdvisor.drawsDiscard(in: snapshot, difficulty: level) else { return nil }
                            var trial = snapshot
                            guard (try? trial.draw(.discard)) != nil, let candidate = GameAdvisor.plan(for: trial, difficulty: level) else { return nil }
                            return (trial, candidate)
                        }.value
                        guard !Task.isCancelled else { return }
                        if let pickup {
                            self.game = pickup.game; plan = pickup.plan
                            if let card = self.state.players[playerIndex].hand.last {
                                // The top discard is public: it leaves face up, then joins the hidden hand.
                                self.emitMotion(card, from: .discard, to: .player(playerIndex), startsFaceDown: false, endsFaceDown: true)
                                self.botStep = "\(name) takes \(card.label)"
                                self.notice = "\(name) took \(card.label) from the discard pile."
                                self.sound(.takeDiscard)
                            }
                        } else if !self.state.stock.isEmpty || self.state.discard.count > 1 {
                            try self.game.draw(.stock)
                            if let card = self.state.players[playerIndex].hand.last {
                                self.emitMotion(card, from: .stock, to: .player(playerIndex), faceDown: true)
                            }
                            self.botStep = "\(name) draws"
                            self.notice = "\(name) drew from the stock."
                            self.sound(.draw)
                        } else {
                            self.error = "There are no stock cards or spare discards to recycle, and this player cannot use the top discard."
                            self.botStep = nil; self.isThinking = false; return
                        }
                        guard await pause(stepWait()) else { return }
                    }
                    if plan == nil {
                        let snapshot = self.game, level = self.difficulty
                        plan = await Task.detached(priority: .userInitiated) { GameAdvisor.plan(for: snapshot, difficulty: level) }.value
                        guard !Task.isCancelled else { return }
                    }
                    guard let turn = plan else {
                        self.error = "No legal computer turn is available. Start a new round."
                        self.botStep = nil; self.isThinking = false; return
                    }
                    let finalDraft = try self.game.preview(actions: turn.actions)
                    guard let discarded = finalDraft.players[playerIndex].hand.first(where: { $0.id == turn.discardCardID }) else { throw GameError.cardNotInHand }
                    // A computer's whole turn is one move: going out with it may be a Hand (Konkan).
                    let goesOut = finalDraft.players[playerIndex].hand.count == 1
                    let turnPlan = TurnPlan(actions: turn.actions, discardCardID: turn.discardCardID, declaresHand: goesOut)
                    // Steps 2–3: melds, then Ta7shi one addition at a time; a completed set goes to the pile.
                    for step in Self.steps(of: turn.actions) {
                        switch Self.kind(of: step[0]) {
                        case .swap:
                            self.botStep = "\(name) takes a Joker"
                            self.notice = "\(name) took a Joker by laying its exact card."
                        case .meld:
                            self.botStep = "\(name) melds"
                            self.notice = step.count == 1 ? "\(name) laid down a meld." : "\(name) laid down \(step.count) melds."
                        case .add:
                            self.botStep = "\(name) adds (Ta7shi)"
                            self.notice = "\(name) added to a meld on the table."
                        }
                        self.withMotion(for: playerIndex) { self.botActions.append(contentsOf: step) }
                        self.sound(Self.cue(for: step))
                        guard await pause(stepWait()) else { return }
                        if !self.lingeringSets.isEmpty {
                            // The set is complete: all four cards go into the discard pile.
                            let run = self.lingeringSets.contains { $0.meld.kind == .run }
                            self.botStep = run ? "\(name) completes the run A to A" : "\(name) completes a set"
                            self.notice = run ? "\(name) completed a run from Ace to Ace: all 14 cards go into the discard pile."
                                : "\(name) completed a set: all four cards go into the discard pile."
                            self.withMotion(for: playerIndex) {}
                            guard await pause(stepWait()) else { return }
                        }
                    }
                    // Step 4: throw.
                    try self.game.submit(turnPlan)
                    self.botActions = []
                    // The discard leaves the hidden hand face down and lands face up.
                    self.emitMotion(discarded, from: .player(playerIndex), to: .discard, startsFaceDown: true, endsFaceDown: false)
                    self.sound(.discard)
                    self.botStep = "\(name) throws \(discarded.label)"
                    let next = self.state.currentPlayerIndex
                    self.notice = next == self.localPlayerIndex ? "\(name) threw \(discarded.label). Draw a card to begin your turn."
                        : "\(name) threw \(discarded.label). \(self.state.players[next].name) plays next."
                    if self.state.phase == .finished { self.holdResult() }
                    // Let the throw be seen before the next player moves.
                    else if next != self.localPlayerIndex { guard await pause(450) else { return } }
                } catch { self.error = error.localizedDescription; self.botActions = []; self.lingeringSets = []; break }
            }
            self.botStep = nil
            self.isThinking = false
            if self.isHumanTurn { self.sound(.yourTurn) }
        }
    }
}
