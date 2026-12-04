import SwiftUI
import KonkanCore

/// One flight lasts this long; the destination card stays hidden until it lands.
private let flightDuration: Double = 0.53
private let handSettleDuration: Double = 0.30

struct GameTableView: View {
    private struct BoardReference {
        let window: CGSize
        let board: CGSize
    }

    @Bindable var model: TableModel
    /// Back to the start menu; Continue returns to the same game and its running timer.
    var onMenu: () -> Void = {}
    /// The rules with examples.
    var onHelp: () -> Void = {}
    /// Themes, sound, computer speed and match options.
    var onSettings: () -> Void = {}
    /// The game, its developer and public contact links.
    var onAbout: () -> Void = {}
    @State private var cardDropTarget: Int?
    @State private var meldDropTarget: UUID?
    @State private var lastCardTap: CardTap?
    @State private var activeFlights: [CardMotion] = []
    @State private var seenMotions: Set<UUID> = []
    @State private var lastFrames: [CardLocation: CGRect] = [:]
    /// Last frame of each card per area (hand, tray, a table meld, finished, discard). A card's old
    /// area keeps its frame after the card moves, so a flight starts where the card really was.
    @State private var cardFramesByArea: [CardLocation: [Int: CGRect]] = [:]
    @State private var flightStartFrames: [UUID: CGRect] = [:]
    @State private var flightEndFrames: [UUID: CGRect] = [:]
    @State private var flightOccluders: [UUID: [CGRect]] = [:]
    @State private var flightDelays: [UUID: Double] = [:]
    /// Flights queued behind another flight of the same card stay invisible until they start.
    @State private var queuedFlights: Set<UUID> = []
    @State private var cardBusyUntil: [Int: Date] = [:]
    /// A card dropped onto a meld starts its settle flight where it was released.
    @State private var dropOrigins: [Int: CGRect] = [:]
    /// A card dropped onto the discard pile is already there: it needs no flight.
    @State private var droppedWithoutFlight: Set<Int> = []
    @State private var discardDropTargeted = false
    @State private var boardReference: BoardReference?
    @State private var pinnedMeld: UUID?
    /// The real card(s) you are dragging from your hand: they follow the pointer; their slots stay empty.
    @State private var handDrag: HandDrag?
    @State private var handLayout: HandLayoutGeometry?
    @GestureState private var handGestureActive = false
    /// The table meld under the pointer, shown magnified.
    @State private var zoomedMeld: UUID?
    @State private var meldPage = 0
    @State private var meldPageCount = 1
    @State private var unplacedMeldIDs: [UUID] = []
    @State private var showingTableMelds = false
    /// Gold bursts on a meld slot while a Joker is swapped out of it.
    @State private var sparkles: [SwapSparkle] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: TableModel, onMenu: @escaping () -> Void = {}, onHelp: @escaping () -> Void = {}, onSettings: @escaping () -> Void = {}, onAbout: @escaping () -> Void = {}) {
        self.model = model
        self.onMenu = onMenu
        self.onHelp = onHelp
        self.onSettings = onSettings
        self.onAbout = onAbout
        // A recreated table starts from the current board, not the model's historical flight log.
        _seenMotions = State(initialValue: Set(model.cardMotions.map(\.id)))
    }

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 700
            #if os(macOS)
            let sideSeatsInHeader = false
            #else
            let sideSeatsInHeader = geometry.size.width > geometry.size.height * 1.15 && geometry.size.height < 600
            #endif
            // Your hand is held at the bottom edge of the screen, except once the round is over (the result
            // and "Play next round" take the stage) or while you only watch.
            let pinHand = !model.showsResult && !model.isEliminated
            ZStack {
                FeltBackground()
                VStack(spacing: 0) {
                    // The table fills the room between the players and your hand; melds scroll inside it.
                    VStack(spacing: compact ? 10 : 14) {
                        opponents(compact: compact, sideSeatsInHeader: sideSeatsInHeader)
                        table(compact: compact, sideSeatsInHeader: sideSeatsInHeader, windowSize: geometry.size)
                        if model.isEliminated { spectatorPanel }
                    }
                    .padding(.horizontal, compact ? 10 : 18).padding(.top, compact ? 10 : 14).padding(.bottom, compact ? 8 : 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    // Your hand stays pinned at the bottom: cards, Meld and Discard are always in view.
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if pinHand {
                            hand(compact: compact, windowWidth: geometry.size.width, windowHeight: geometry.size.height)
                                .frame(maxWidth: .infinity)
                                .background {
                                    Rectangle().fill(TableStyle.panel)
                                        .overlay(alignment: .top) { Rectangle().fill(TableStyle.gold.opacity(0.22)).frame(height: 1) }
                                        .shadow(color: .black.opacity(0.35), radius: 10, y: -3)
                                        .ignoresSafeArea(edges: .bottom)
                                }
                        }
                    }
                    // The board and every flight share one coordinate space, including the reclaimed top area.
                    .coordinateSpace(name: "table")
                    .overlayPreferenceValue(CardAnchorKey.self) { anchors in
                        GeometryReader { proxy in
                            let frames = anchors.mapValues { proxy[$0] }
                            ZStack {
                                if let stage = model.dealStage, let dealer = frames[.dealer] ?? lastFrames[.dealer] {
                                    DealerDeckView(stage: stage, remainingCards: model.stockCount,
                                                   dealerFrame: dealer, stockFrame: frames[.stock] ?? lastFrames[.stock] ?? dealer,
                                                   topRed: (model.dealerTopCard ?? model.state.stock.last)?.deckColor == .red)
                                        .transition(.identity)
                                }
                                ForEach(sparkles) { sparkle in
                                    SparkleBurst(center: sparkle.center, delay: sparkle.delay) { sparkles.removeAll { $0.id == sparkle.id } }
                                }
                                ForEach(activeFlights) { motion in
                                    CardFlight(motion: motion,
                                               start: flightStart(motion, frames: frames, fallback: proxy.size),
                                               end: flightEnd(motion, frames: frames, fallback: proxy.size),
                                               delay: flightDelays[motion.id] ?? 0,
                                               hiddenUntilStart: queuedFlights.contains(motion.id) || (motion.source == .dealer && (flightDelays[motion.id] ?? 0) > 0),
                                               selected: motion.source == motion.destination && model.selected.contains(motion.card.id),
                                               occluders: flightOccluders[motion.id] ?? []) {
                                        finishFlight(motion)
                                    }
                                    .transition(.identity)
                                    // The first card peeled remains above the next one until they separate.
                                    .zIndex(motion.source == .dealer ? 10_000 - Double(model.cardMotions.firstIndex(where: { $0.id == motion.id }) ?? 0) : 0)
                                }
                                if let drag = handDrag { draggedCards(drag) }
                            }
                            .onChange(of: frames) { _, values in recordFrames(values) }
                            .onAppear { recordFrames(frames) }
                        }
                        .clipped()
                        .allowsHitTesting(false)
                    }
                }
            }
            .overlay(alignment: .topTrailing) {
                tableMenu(compact: compact)
                    .padding(.top, compact ? 10 : 14)
                    .padding(.trailing, compact ? 10 : 18)
            }
            .foregroundStyle(TableStyle.cream)
        }
        .background(keyboardShortcuts)
        .onAppear {
            resetFlights()
            seenMotions = Set(model.cardMotions.map(\.id))
            handDrag = nil; dropOrigins = [:]; meldDropTarget = nil; discardDropTargeted = false
            zoomedMeld = nil; pinnedMeld = nil; lastCardTap = nil
        }
        .onChange(of: model.cardMotions.last?.id) { _, _ in receiveMotions() }
        .onChange(of: model.roundNumber) { _, _ in meldPage = 0; meldPageCount = 1; unplacedMeldIDs = []; resetFlights(); lastFrames = [:]; cardFramesByArea = [:]; handDrag = nil; zoomedMeld = nil; pinnedMeld = nil }
        .onChange(of: model.selected) { _, selection in
            if !selection.isEmpty { zoomedMeld = nil; pinnedMeld = nil }
        }
        .onChange(of: model.hand.map(\.id)) { _, _ in
            // A timer, a draw or a finished move may change the hand while a gesture is active.
            if handDrag != nil { cancelHandDrag() }
        }
        .onChange(of: handGestureActive) { _, active in
            if !active, handDrag != nil { cancelHandDrag() }
        }
        .onDisappear {
            resetFlights()
            seenMotions = Set(model.cardMotions.map(\.id))
            handDrag = nil; dropOrigins = [:]; meldDropTarget = nil; discardDropTargeted = false
            zoomedMeld = nil; pinnedMeld = nil; lastCardTap = nil
        }
        .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.84), value: model.hand.map(\.id))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: model.selected)
        .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86), value: model.handGroups)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: model.actions)
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.85), value: model.visibleTable)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: model.state.turnNumber)
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.85), value: model.visibleFinishedMelds)
        .sheet(isPresented: $model.showingMeldChoice) { meldChoices }
        .sheet(isPresented: $showingTableMelds) { tableMeldBrowser }
    }

    /// D draw · S switch · G group · M meld · B put back — plain letter keys, no modifiers.
    private var keyboardShortcuts: some View {
        ZStack {
            ForEach(TableModel.Shortcut.allCases, id: \.self) { shortcut in
                Button(shortcut.title) {
                    // Arranging is always instant; a move waits until the cards in the air have landed.
                    // D draws from the stock, F takes the top discard.
                    if shortcut == .switchCards || shortcut == .group || activeFlights.isEmpty { model.perform(shortcut) }
                }
                .keyboardShortcut(KeyEquivalent(Character(shortcut.rawValue)), modifiers: [])
            }
        }
        .frame(width: 0, height: 0).clipped().opacity(0).accessibilityHidden(true)
    }
    private func recordFrames(_ frames: [CardLocation: CGRect]) {
        lastFrames.merge(frames) { _, new in new }
        func store(_ cards: [Card], in area: CardLocation) {
            for card in cards {
                if let frame = frames[.card(card.id)] { cardFramesByArea[area, default: [:]][card.id] = frame }
            }
        }
        if let local = model.localPlayerIndex { store(model.hand, in: .player(local)) }
        for meld in model.visibleTable { store(meld.cards, in: .table(meld.id)) }
        store(model.visibleFinishedMelds.flatMap(\.cards), in: .finished)
        if let top = model.visibleDiscard.last { store([top], in: .discard) }
    }
    private func resetFlights() {
        activeFlights = []; seenMotions = []; flightStartFrames = [:]; flightEndFrames = [:]; flightOccluders = [:]; flightDelays = [:]
        queuedFlights = []; cardBusyUntil = [:]; droppedWithoutFlight = []; sparkles = []
    }
    private func receiveMotions() {
        guard !model.cardMotions.isEmpty else { resetFlights(); return }
        let fresh = model.cardMotions.filter { !seenMotions.contains($0.id) }
        seenMotions.formUnion(fresh.map(\.id))
        // A card dropped on the pile while a completed set is still on its way keeps its place until its own throw arrives.
        guard !reduceMotion, !fresh.isEmpty else { dropOrigins = [:]; if !model.isFinishing { droppedWithoutFlight = [] }; return }
        let now = Date()
        var launched: [CardMotion] = []
        for motion in fresh {
            if droppedWithoutFlight.remove(motion.card.id) != nil { continue }
            let offset = launched.count
            launched.append(motion)
            flightStartFrames[motion.id] = dropOrigins.removeValue(forKey: motion.card.id)
                ?? cardFramesByArea[motion.source]?[motion.card.id] ?? lastFrames[motion.source]
            // Stagger a batch; a card still flying (e.g. your discard picked up at once) waits its turn.
            var delay = min(Double(offset) * 0.035, 0.28)
            if motion.style == .jokerSwap {
                if motion.card.isJoker, let slot = flightStartFrames[motion.id] {
                    // The Joker lifts out of its slot in a burst of gold; another greets the card that takes its place.
                    sparkles.append(SwapSparkle(center: CGPoint(x: slot.midX, y: slot.midY), delay: 0))
                    sparkles.append(SwapSparkle(center: CGPoint(x: slot.midX, y: slot.midY), delay: 0.64))
                } else {
                    delay = max(delay, 0.14)
                }
            }
            if let busy = cardBusyUntil[motion.card.id], busy > now {
                delay = max(delay, busy.timeIntervalSince(now))
                queuedFlights.insert(motion.id)
            }
            flightDelays[motion.id] = delay
            cardBusyUntil[motion.card.id] = now.addingTimeInterval(delay + flightDuration)
        }
        dropOrigins = [:]
        if !model.isFinishing { droppedWithoutFlight = [] }
        activeFlights.append(contentsOf: launched)
    }
    /// Cards that are flying, or about to. A move the model has just announced is hidden from its
    /// very first frame (before receiveMotions registers the flight), so the destination never
    /// flashes the card, then the old one, then the card again.
    private var hiddenCardIDs: Set<Int> {
        var ids = Set(activeFlights.map(\.card.id))
        // A card dropped on the pile whose throw waits for a completed set stays out of the hand meanwhile.
        if model.isFinishing { ids.formUnion(droppedWithoutFlight) }
        guard !reduceMotion else { return ids }
        for motion in model.cardMotions where !seenMotions.contains(motion.id) && !droppedWithoutFlight.contains(motion.card.id) {
            ids.insert(motion.card.id)
        }
        return ids
    }
    /// Remembers where dragged cards were released over an area, in the flight layer's coordinates.
    private func noteDrop(_ payloads: [String], at location: CGPoint, over area: CGRect?, width: CGFloat) {
        guard let area else { return }
        let ids = payloads.flatMap { $0.hasPrefix("konkan:") ? $0.dropFirst(7).split(separator: ",").compactMap { Int($0) } : [] }
        for (index, id) in ids.enumerated() {
            let center = CGPoint(x: area.minX + location.x + CGFloat(index) * 6, y: area.minY + location.y)
            dropOrigins[id] = CGRect(x: center.x - width / 2, y: center.y - width * 0.71, width: width, height: width * 1.42)
        }
    }
    /// The release frames and destination slots are fixed before the hand changes. A short settle
    /// never chases an animating anchor or restarts from the old position.
    private func glideIntoHand(_ drag: HandDrag) {
        guard !reduceMotion, let local = model.localPlayerIndex else { return }
        for id in drag.ids {
            guard let card = model.hand.first(where: { $0.id == id }),
                  let position = model.hand.firstIndex(where: { $0.id == id }),
                  drag.slots.indices.contains(position), let start = drag.frames[id] else { continue }
            let motion = CardMotion(card: card, source: .player(local), destination: .player(local), faceDown: false)
            seenMotions.insert(motion.id)
            flightStartFrames[motion.id] = start.offsetBy(dx: drag.translation.width, dy: drag.translation.height)
            flightEndFrames[motion.id] = drag.slots[position].offsetBy(dx: 0, dy: model.selected.contains(id) ? -drag.lift : 0)
            // At rest the cards to the right cover this card. Blend that occlusion in as it
            // enters its slot, so the topmost drag copy never suddenly drops behind a neighbour.
            flightOccluders[motion.id] = model.hand.enumerated().compactMap { index, card in
                guard index > position, !drag.ids.contains(card.id), drag.slots.indices.contains(index) else { return nil }
                return drag.slots[index].offsetBy(dx: 0, dy: model.selected.contains(card.id) ? -drag.lift : 0)
            }
            flightDelays[motion.id] = 0
            cardBusyUntil[id] = Date().addingTimeInterval(handSettleDuration)
            activeFlights.append(motion)
        }
    }
    private func finishFlight(_ motion: CardMotion) {
        activeFlights.removeAll { $0.id == motion.id }
        flightStartFrames[motion.id] = nil; flightEndFrames[motion.id] = nil; flightOccluders[motion.id] = nil; flightDelays[motion.id] = nil; queuedFlights.remove(motion.id)
        if !activeFlights.contains(where: { $0.card.id == motion.card.id }) { cardBusyUntil[motion.card.id] = nil }
    }
    /// Area anchors (an opponent's mini cards, a whole panel) become one card-sized rect.
    private func cardRect(in rect: CGRect, width preferred: CGFloat = 56) -> CGRect {
        let ratio = rect.height / max(rect.width, 1)
        if (1.25...1.6).contains(ratio) { return rect }
        let width = max(20, min(preferred, rect.width, rect.height / 1.42))
        return CGRect(x: rect.midX - width / 2, y: rect.midY - width * 0.71, width: width, height: width * 1.42)
    }
    private func flightStart(_ motion: CardMotion, frames: [CardLocation: CGRect], fallback: CGSize) -> CGRect {
        if let known = flightStartFrames[motion.id] { return cardRect(in: known) }
        if let area = frames[motion.source] ?? lastFrames[motion.source] { return cardRect(in: area) }
        return CGRect(x: fallback.width / 2 - 32, y: fallback.height * 0.25, width: 64, height: 91)
    }
    private func flightEnd(_ motion: CardMotion, frames: [CardLocation: CGRect], fallback: CGSize) -> CGRect {
        if let fixed = flightEndFrames[motion.id] { return fixed }
        let landsOnVisibleCard: Bool
        switch motion.destination {
        case .table, .finished: landsOnVisibleCard = true
        case .player(let index): landsOnVisibleCard = index == model.localPlayerIndex && !motion.endsFaceDown
        default: landsOnVisibleCard = false
        }
        if landsOnVisibleCard, let card = frames[.card(motion.card.id)] { return card }
        if let area = frames[motion.destination] ?? lastFrames[motion.destination] { return cardRect(in: area) }
        return CGRect(x: fallback.width / 2 - 32, y: fallback.height * 0.45, width: 64, height: 91)
    }
    /// Single taps select at once; a second tap on the same card within the system
    /// double-click interval discards it (on your turn), without delaying every selection.
    private func cardTapped(_ card: Card) {
        let now = Date()
        if let last = lastCardTap, last.cardID == card.id, now.timeIntervalSince(last.time) < doubleTapInterval,
           model.canAct, activeFlights.isEmpty {
            lastCardTap = nil
            model.discardCard(card)
        } else {
            lastCardTap = CardTap(cardID: card.id, time: now)
            model.select(card)
        }
    }
    /// Only a quick double tap discards: two taps a second apart are two separate selections,
    /// whatever the system's (possibly slow) double-click setting is.
    private var doubleTapInterval: TimeInterval { 0.3 }
    private func tableMenu(compact: Bool) -> some View {
        Menu {
            Section("\(model.roundTitle) · \(model.roundKindTitle)") {
                Button(action: onMenu) { Label("Main menu", systemImage: "house") }
                Button(action: onHelp) { Label("How to play", systemImage: "questionmark.circle") }
                Button(action: onSettings) { Label("Settings", systemImage: "slider.horizontal.3") }
                Button(action: onAbout) { Label("About Konkan", systemImage: "info.circle") }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(TableStyle.gold)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .frame(width: 44, height: 44)
        .background { Circle().fill(TableStyle.panel.opacity(0.96)).frame(width: compact ? 30 : 32, height: compact ? 30 : 32) }
        .overlay { Circle().stroke(TableStyle.gold.opacity(0.35)).frame(width: compact ? 30 : 32, height: compact ? 30 : 32) }
        .contentShape(Circle())
        .accessibilityLabel("Table menu")
        .accessibilityHint("Main menu, how to play, settings and About Konkan. \(model.roundTitle), \(model.roundKindTitle).")
        .help("Main menu, rules, settings and About Konkan")
    }

    private enum Seat { case left, top, right }

    /// Play passes to your right; in a four-player game your partner sits across from you.
    private func seated(_ seat: Seat) -> Player? {
        guard let local = model.localPlayerIndex else { return nil }
        let players = model.draft.players
        return players.first { player in
            guard player.id != local else { return false }
            switch (players.count, (player.id - local + players.count) % players.count, seat) {
            case (2, 1, .top), (3, 1, .right), (3, 2, .left),
                 (4, 1, .right), (4, 2, .top), (4, 3, .left): return true
            default: return false
            }
        }
    }

    /// One across-table count and two small edge counts leave the whole board available for play.
    private func opponents(compact: Bool, sideSeatsInHeader: Bool) -> some View {
        ZStack {
            if let top = seated(.top) { playerChip(top, edge: false, compact: compact) }
            if sideSeatsInHeader {
                HStack {
                    if let left = seated(.left) { playerChip(left, edge: true, compact: compact) }
                    Spacer(minLength: 0)
                    if let right = seated(.right) { playerChip(right, edge: true, compact: compact).padding(.trailing, 54) }
                }
            }
            if !model.showsResult && (meldPageCount > 1 || !unplacedMeldIDs.isEmpty) {
                let offset: CGFloat = sideSeatsInHeader && seated(.left) != nil ? (compact ? 68 : 104) : 0
                Group {
                    if unplacedMeldIDs.isEmpty {
                        meldPageControls(page: min(meldPage, meldPageCount - 1), count: meldPageCount)
                    } else {
                        Button { showingTableMelds = true } label: {
                            Label("Melds", systemImage: "rectangle.stack")
                                .font(.system(size: 10, weight: .semibold)).frame(width: 76, height: 28)
                                .background(TableStyle.panel, in: Capsule())
                        }
                        .buttonStyle(.plain).accessibilityLabel("Browse all table melds")
                        .transformAnchorPreference(key: CardAnchorKey.self, value: .bounds) { value, anchor in
                            for id in unplacedMeldIDs { value[.table(id)] = anchor }
                        }
                    }
                }
                .frame(width: 88, height: 28)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, offset)
            }
        }
        .frame(maxWidth: .infinity).frame(height: 44)
    }

    private func playerChip(_ player: Player, edge: Bool, compact: Bool, edgeLength: CGFloat? = nil) -> some View {
        let active = model.state.currentPlayerIndex == player.id && model.state.phase != .finished
        let name = Text(player.name).font(.system(size: edge ? 11 : 12, weight: .semibold))
            .lineLimit(1).minimumScaleFactor(0.8)
        let count = Text("\(model.heldCount(player)) cards")
            .font(.system(size: edge ? 9 : 10, design: .monospaced))
            .foregroundStyle(TableStyle.dim).lineLimit(1).minimumScaleFactor(0.8)
            .contentTransition(.numericText())
        return Group {
            if edge {
                VStack(spacing: 2) { name; count }
                    .frame(width: edgeLength ?? (compact ? 60 : 96), height: 36)
            } else {
                HStack(spacing: 6) { name; count }
                    .padding(.horizontal, 10).frame(width: 110, height: 34)
            }
        }
        .background(TableStyle.panel.opacity(active ? 0.96 : 0.86), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(TableStyle.gold.opacity(active ? 0.5 : 0.16)))
        // Area anchors become one card-sized flight rectangle, with no visible mini deck.
        .transformAnchorPreference(key: CardAnchorKey.self, value: .bounds) { value, anchor in
            value[.player(player.id)] = anchor
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(player.name), \(model.heldCount(player)) cards\(active ? ", playing now" : "")")
    }

    #if os(macOS)
    private func sidePlayerFrame(in size: CGSize, left: Bool, compact: Bool) -> CGRect {
        let inset: CGFloat = compact ? 6 : 12
        let length = min(compact ? 64 : 96, max(36, size.height - 16))
        return CGRect(x: left ? inset : size.width - inset - 36,
                      y: (size.height - length) / 2, width: 36, height: length)
    }

    private func verticalPlayerChip(_ player: Player, rect: CGRect, left: Bool, compact: Bool) -> some View {
        playerChip(player, edge: true, compact: compact, edgeLength: rect.height)
            .rotationEffect(.degrees(left ? -90 : 90))
            .frame(width: rect.width, height: rect.height)
            .transformAnchorPreference(key: CardAnchorKey.self, value: .bounds) { value, anchor in
                value[.player(player.id)] = anchor
            }
            .accessibilityIdentifier(left ? "table-player-left" : "table-player-right")
            .position(x: rect.midX, y: rect.midY)
    }
    #endif

    private var boardMelds: [Meld] {
        var seen = Set<UUID>()
        return (model.visibleTable + model.visibleFinishedMelds).filter { seen.insert($0.id).inserted }
    }

    private func table(compact: Bool, sideSeatsInHeader: Bool, windowSize: CGSize) -> some View {
        GeometryReader { area in
            if let result = model.state.result, model.showsResult {
                ScrollView { resultView(result).frame(maxWidth: .infinity).padding(compact ? 14 : 22) }
            } else {
                centeredBoard(size: area.size, compact: compact, sideSeatsInHeader: sideSeatsInHeader, windowSize: windowSize)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.09), in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(TableStyle.gold.opacity(0.17)))
        #if os(macOS)
        .overlay {
            GeometryReader { area in
                if !model.showsResult {
                    if let left = seated(.left) {
                        verticalPlayerChip(left, rect: sidePlayerFrame(in: area.size, left: true, compact: compact), left: true, compact: compact)
                    }
                    if let right = seated(.right) {
                        verticalPlayerChip(right, rect: sidePlayerFrame(in: area.size, left: false, compact: compact), left: false, compact: compact)
                    }
                }
            }
        }
        #else
        .overlay(alignment: .topLeading) {
            if !model.showsResult && !sideSeatsInHeader, let left = seated(.left) {
                playerChip(left, edge: true, compact: compact).padding(.leading, compact ? 6 : 12).padding(.top, 10)
            }
        }
        .overlay(alignment: .topTrailing) {
            if !model.showsResult && !sideSeatsInHeader, let right = seated(.right) {
                playerChip(right, edge: true, compact: compact).padding(.trailing, compact ? 6 : 12).padding(.top, 10)
            }
        }
        #endif
        .overlay {
            if model.isDealing {
                Color.clear.contentShape(Rectangle()).onTapGesture { model.skipDeal() }
                    .accessibilityAddTraits(.isButton).accessibilityLabel("Shuffling and dealing. Activate to skip.")
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Card table")
        .accessibilityIdentifier("game-table")
        .accessibilityValue(model.phaseLabel + ". " + model.notice)
    }

    private func centeredBoard(size: CGSize, compact: Bool, sideSeatsInHeader: Bool, windowSize: CGSize) -> some View {
        let board = CGRect(origin: .zero, size: size)
        let piles = CenteredTableGeometry.piles(in: board, preferredWidth: compact ? 44 : 60, showTimer: model.timerIsRunning)
        let edge: CGFloat = compact ? 8 : 12
        let bounds = board.insetBy(dx: edge, dy: edge)
        #if os(macOS)
        let exclusions = [
            seated(.left).map { _ in sidePlayerFrame(in: size, left: true, compact: compact) },
            seated(.right).map { _ in sidePlayerFrame(in: size, left: false, compact: compact) }
        ].compactMap { $0 }
        let referenceSize = boardReference.flatMap { $0.window == windowSize ? $0.board : nil } ?? size
        let referenceBoard = CGRect(origin: .zero, size: referenceSize)
        let referencePiles = CenteredTableGeometry.piles(in: referenceBoard, preferredWidth: compact ? 44 : 60, showTimer: true)
        let referenceExclusions = [
            seated(.left).map { _ in sidePlayerFrame(in: referenceSize, left: true, compact: compact) },
            seated(.right).map { _ in sidePlayerFrame(in: referenceSize, left: false, compact: compact) }
        ].compactMap { $0 }
        #else
        let chipWidth: CGFloat = compact ? 60 : 96
        let chipInset: CGFloat = compact ? 6 : 12
        let exclusions: [CGRect] = sideSeatsInHeader ? [] : [
            seated(.left).map { _ in CGRect(x: chipInset, y: 10, width: chipWidth, height: 36) },
            seated(.right).map { _ in CGRect(x: size.width - chipInset - chipWidth, y: 10, width: chipWidth, height: 36) }
        ].compactMap { $0 }
        #endif
        let melds = boardMelds
        #if os(macOS)
        let flow = CenteredTableGeometry.singleScreenLayout(cardCounts: melds.map { $0.cards.count },
            referenceBounds: referenceBoard.insetBy(dx: edge, dy: edge), referenceCenter: referencePiles.blocked,
            referenceExclusions: referenceExclusions, liveBounds: bounds, liveCenter: piles.blocked,
            liveExclusions: exclusions)
        #else
        let flow = CenteredTableGeometry.layout(cardCounts: melds.map { $0.cards.count }, bounds: bounds, center: piles.blocked, exclusions: exclusions)
        #endif
        let currentPage = min(meldPage, max(0, flow.pageCount - 1))
        return ZStack(alignment: .topLeading) {
            ForEach(flow.placements) { placement in
                let meld = melds[placement.index]
                if placement.page == currentPage {
                    positionedMeld(meld, placement: placement, bounds: bounds, center: piles.blocked, exclusions: exclusions)
                } else {
                    // Off-page groups keep legal flight targets; they never fall back to a pile.
                    Color.clear.frame(width: placement.rect.width, height: placement.rect.height)
                        .transformAnchorPreference(key: CardAnchorKey.self, value: .bounds) { value, anchor in
                            value[.table(meld.id)] = anchor
                            if model.visibleFinishedMelds.contains(where: { $0.id == meld.id }) { value[.finished] = anchor }
                        }
                        .position(x: placement.rect.midX, y: placement.rect.midY).allowsHitTesting(false)
                }
            }
            stockPile(in: piles.stock)
            discardPile(in: piles.discard)
            if piles.showsLabels {
                pileLabel(model.stockCount == 0 && model.state.discard.count > 1 ? "RECYCLE" : "STOCK · \(model.stockCount)", at: piles.stock)
                pileLabel("DISCARD", at: piles.discard)
            }
            if let timer = piles.timer {
                turnClock(height: timer.height).frame(width: timer.width, height: timer.height)
                    .position(x: timer.midX, y: timer.midY)
            }
            let dealerWidth: CGFloat = compact ? 88 : 116
            Color.clear.frame(width: dealerWidth, height: dealerWidth * 1.42)
                .transformAnchorPreference(key: CardAnchorKey.self, value: .bounds) { value, anchor in value[.dealer] = anchor }
                .position(x: size.width / 2, y: size.height / 2).allowsHitTesting(false)
            #if os(macOS)
            if let id = zoomedMeld, handDrag == nil, model.selected.isEmpty,
               let meld = melds.first(where: { $0.id == id }) {
                centeredMeldInspection(meld, in: bounds,
                    sourceWidth: flow.placements.first(where: { melds[$0.index].id == id })?.cardWidth ?? 40)
                    .position(x: bounds.midX, y: bounds.midY)
                    .zIndex(100)
            }
            #endif
        }
        #if os(macOS)
        .onChange(of: windowSize, initial: true) { _, value in
            boardReference = BoardReference(window: value, board: size)
        }
        #endif
        .onChange(of: flow.unplaced.map { melds[$0].id }, initial: true) { _, ids in unplacedMeldIDs = ids }
        .onChange(of: flow.pageCount, initial: true) { _, count in meldPageCount = count }
        .onChange(of: melds.map(\.id)) { old, new in
            if let pinned = pinnedMeld, !new.contains(pinned) { pinnedMeld = nil; zoomedMeld = nil }
            if let newest = new.last(where: { !old.contains($0) }), let index = melds.firstIndex(where: { $0.id == newest }), let page = flow.page(for: index) { meldPage = page }
            else if meldPage >= flow.pageCount { meldPage = max(0, flow.pageCount - 1) }
        }
        .onChange(of: model.cardMotions.last?.id) { _, _ in
            if let motion = model.cardMotions.last, case .table(let id) = motion.destination,
               let index = melds.firstIndex(where: { $0.id == id }), let page = flow.page(for: index) { meldPage = page }
        }
    }

    private func stockPile(in rect: CGRect) -> some View {
        let available = model.isHumanTurn && model.state.phase == .draw && !(model.state.stock.isEmpty && model.state.discard.count <= 1)
        return Button { if activeFlights.isEmpty { model.draw(.stock) } } label: {
            Group {
                if model.state.stock.isEmpty && model.state.discard.count <= 1 {
                    RoundedRectangle(cornerRadius: 5).stroke(.white.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: [3]))
                } else {
                    ZStack {
                        ClassicCardView(faceDown: true, width: rect.width, redDeck: model.state.stock.dropLast().last?.deckColor == .red).rotationEffect(.degrees(-5)).offset(x: -3, y: 1)
                        ClassicCardView(faceDown: true, width: rect.width, redDeck: model.state.stock.last?.deckColor == .red)
                    }
                }
            }.frame(width: rect.width, height: rect.height)
        }
        .buttonStyle(PileButtonStyle(available: available)).disabled(!available)
        .help("Draw from the stock · key D").accessibilityLabel("Draw from stock, \(model.stockCount) cards remaining")
        .transformAnchorPreference(key: CardAnchorKey.self, value: .bounds) { value, anchor in value[.stock] = anchor }
        .frame(width: max(44, rect.width), height: max(44, rect.height))
        .position(x: rect.midX, y: rect.midY).opacity(model.isDealing ? 0 : 1)
    }

    private func discardPile(in rect: CGRect) -> some View {
        Button { if activeFlights.isEmpty { model.draw(.discard) } } label: {
            Group {
                if let card = visibleDiscardTop { cardView(card, width: rect.width).transition(.identity) }
                else { RoundedRectangle(cornerRadius: 5).stroke(.white.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: [3])).frame(width: rect.width, height: rect.height) }
            }
        }
        .buttonStyle(PileButtonStyle(available: model.canDrawDiscard)).disabled(!model.canDrawDiscard)
        .accessibilityLabel("Take the top discard. It cannot be thrown straight back; before opening you must open with 51 this turn.")
        .transformAnchorPreference(key: CardAnchorKey.self, value: .bounds) { value, anchor in value[.discard] = anchor }
        .overlay { RoundedRectangle(cornerRadius: 8).stroke(TableStyle.gold, lineWidth: 3).padding(-5).opacity(discardDropTargeted ? 1 : 0).allowsHitTesting(false) }
        .frame(width: max(44, rect.width), height: max(44, rect.height))
        .position(x: rect.midX, y: rect.midY)
    }

    private func pileLabel(_ text: String, at rect: CGRect) -> some View {
        Text(text).font(.system(size: 8, weight: .semibold)).tracking(0.6).foregroundStyle(TableStyle.dim)
            .lineLimit(1).minimumScaleFactor(0.75).frame(width: max(44, rect.width + 8), height: 14)
            .position(x: rect.midX, y: rect.maxY + 7).contentTransition(.numericText())
    }

    private func meldPageControls(page: Int, count: Int) -> some View {
        HStack(spacing: 4) {
            Button { zoomedMeld = nil; pinnedMeld = nil; meldPage = max(0, page - 1) } label: { Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold)).frame(width: 23, height: 28) }
                .disabled(page == 0 || !activeFlights.isEmpty).accessibilityLabel("Previous meld page")
            Text("\(page + 1) / \(count)").font(.system(size: 10, weight: .semibold, design: .monospaced)).monospacedDigit()
                .accessibilityLabel("Table meld page \(page + 1) of \(count)")
            Button { zoomedMeld = nil; pinnedMeld = nil; meldPage = min(count - 1, page + 1) } label: { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).frame(width: 23, height: 28) }
                .disabled(page == count - 1 || !activeFlights.isEmpty).accessibilityLabel("Next meld page")
        }
        .buttonStyle(.plain).foregroundStyle(TableStyle.gold).background(TableStyle.panel.opacity(0.9), in: Capsule())
    }

    private func positionedMeld(_ meld: Meld, placement: TableMeldPlacement, bounds: CGRect, center: CGRect, exclusions: [CGRect]) -> some View {
        #if os(macOS)
        let completed = model.isLingering(meld.id) || model.visibleFinishedMelds.contains { $0.id == meld.id }
        return meldViewport(meld, completed: completed, placement: placement)
            .contentShape(Rectangle())
            .onHover { inside in
                guard pinnedMeld == nil else { return }
                let adding = handDrag != nil || !model.selected.isEmpty
                withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.82)) {
                    if inside && !adding { zoomedMeld = meld.id }
                    else if zoomedMeld == meld.id { zoomedMeld = nil }
                }
            }
            .accessibilityIdentifier("table-meld-\(meld.id.uuidString)")
            .position(x: placement.rect.midX, y: placement.rect.midY)
            .transition(.identity)
        #else
        let zoomed = zoomedMeld == meld.id && handDrag == nil && model.selected.isEmpty
        let zoom = zoomed ? CenteredTableGeometry.layout(cardCounts: [meld.cards.count], bounds: bounds, center: center, exclusions: exclusions, preferredWidth: 120).placements.first : nil
        let enlarged = zoomed && (zoom?.cardWidth ?? 0) > placement.cardWidth + 1
        let completed = model.isLingering(meld.id) || model.visibleFinishedMelds.contains { $0.id == meld.id }
        return ZStack(alignment: .topLeading) {
            meldViewport(meld, completed: completed, placement: placement).opacity(enlarged ? 0 : 1)
            if enlarged, let zoom {
                meldViewport(meld, completed: completed, placement: zoom)
                    .modifier(CardFaceZoomEnvironment(scale: zoom.cardWidth / placement.cardWidth))
                    .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
                    .offset(x: zoom.rect.minX - placement.rect.minX, y: zoom.rect.minY - placement.rect.minY)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .frame(width: placement.rect.width, height: placement.rect.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .onHover { inside in
            let adding = handDrag != nil || !model.selected.isEmpty
            withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.82)) {
                if inside && !adding { zoomedMeld = meld.id } else if zoomedMeld == meld.id { zoomedMeld = nil }
            }
        }
        .position(x: placement.rect.midX, y: placement.rect.midY).zIndex(enlarged ? 1 : 0)
        .transition(.identity)
        #endif
    }

    #if os(macOS)
    private func toggleMeldInspection(_ id: UUID) {
        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.82)) {
            if pinnedMeld == id { pinnedMeld = nil; zoomedMeld = nil }
            else { pinnedMeld = id; zoomedMeld = id }
        }
    }

    private func centeredMeldInspection(_ meld: Meld, in bounds: CGRect, sourceWidth: CGFloat) -> some View {
        let width = max(26, min(120, (bounds.height - 32) / 1.9))
        let contentWidth = CenteredTableGeometry.contentWidth(meld.cards.count, width)
        let rect = CGRect(x: 0, y: 0, width: min(contentWidth, max(44, bounds.width - 32)),
                          height: CenteredTableGeometry.meldHeight(width))
        let placement = TableMeldPlacement(index: 0, rect: rect, cardWidth: width,
            contentWidth: contentWidth, side: .top, page: 0)
        let completed = model.isLingering(meld.id) || model.visibleFinishedMelds.contains { $0.id == meld.id }
        return meldViewport(meld, completed: completed, placement: placement)
            .modifier(CardFaceZoomEnvironment(scale: width / max(1, sourceWidth)))
            .background(TableStyle.panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(TableStyle.gold.opacity(0.45)))
            .overlay(alignment: .topTrailing) {
                if pinnedMeld == meld.id {
                    Button { toggleMeldInspection(meld.id) } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 22))
                            .foregroundStyle(TableStyle.cream, TableStyle.panel)
                    }
                    .buttonStyle(.plain).accessibilityLabel("Close enlarged meld")
                    .offset(x: 8, y: -8)
                }
            }
            .shadow(color: .black.opacity(0.5), radius: 20, y: 8)
            .transformPreference(CardAnchorKey.self) { $0 = [:] }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Enlarged table meld")
            .accessibilityIdentifier("table-meld-inspection")
            .allowsHitTesting(pinnedMeld == meld.id)
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }
    #endif

    private func meldViewport(_ meld: Meld, completed: Bool, placement: TableMeldPlacement) -> some View {
        Group {
            if placement.maximumPan > 0.1 {
                ScrollView(.horizontal) {
                    meldView(meld, completed: completed, cardWidth: placement.cardWidth)
                        .frame(width: placement.contentWidth, height: placement.rect.height)
                }.scrollIndicators(.hidden)
            } else {
                meldView(meld, completed: completed, cardWidth: placement.cardWidth)
                    .frame(width: placement.rect.width, height: placement.rect.height)
            }
        }
        .frame(width: placement.rect.width, height: placement.rect.height).clipped()
        .transformPreference(CardAnchorKey.self) { value in
            // A card outside its scrolled viewport must not pull a flight across the center island.
            if placement.maximumPan > 0.1 { for card in meld.cards { value[.card(card.id)] = nil } }
        }
        .transformAnchorPreference(key: CardAnchorKey.self, value: .bounds) { value, anchor in
            value[.table(meld.id)] = anchor
            if model.visibleFinishedMelds.contains(where: { $0.id == meld.id }) { value[.finished] = anchor }
        }
    }

    private var tableMeldBrowser: some View {
        SheetFrame(title: "Table melds", subtitle: "All table groups") {
            VStack(spacing: 18) {
                ForEach(boardMelds) { meld in
                    ScrollView(.horizontal) {
                        meldView(meld, completed: model.isLingering(meld.id), cardWidth: 72)
                            .frame(width: CenteredTableGeometry.contentWidth(meld.cards.count, 72), height: CenteredTableGeometry.meldHeight(72))
                    }
                }
            }
        } close: { showingTableMelds = false }
    }

    private func meldView(_ meld: Meld, completed: Bool = false, cardWidth: CGFloat = 40) -> some View {
        // Select cards in your hand, then tap anywhere on a meld to add them (Ta7shi).
        let canTake = !completed && model.accepts(meld)
        #if os(macOS)
        let textScale = min(1, cardWidth / 26)
        #else
        let textScale: CGFloat = 1
        #endif
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4 * textScale) {
                Text(model.draft.players[meld.ownerIndex].name)
                    .font(.system(size: max(7, cardWidth * 0.14) * textScale)).foregroundStyle(TableStyle.dim)
                    .lineLimit(1).minimumScaleFactor(0.6).layoutPriority(-1)
                suitIcons(meld, size: max(6, cardWidth * 0.12) * textScale)
                Spacer(minLength: 0)
                if completed { Image(systemName: "checkmark.seal.fill").foregroundStyle(TableStyle.gold).font(.system(size: 8 * textScale)) }
            }
            .frame(height: CenteredTableGeometry.headerHeight(cardWidth), alignment: .top).clipped()
            HStack(alignment: .top, spacing: -cardWidth * 0.38) {
                ForEach(meld.slots, id: \.card.id) { slot in
                    cardView(slot.card, width: cardWidth)
                        .accessibilityValue(slot.card.isJoker ? "Represents \(slot.face.label)" : "")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(CenteredTableGeometry.padding(cardWidth))
        .background(.black.opacity(0.13), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(TableStyle.gold.opacity(meldDropTarget == meld.id ? 0.9 : 0), lineWidth: 2))
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .onTapGesture {
            guard activeFlights.isEmpty else { return }
            if canTake { model.add(to: meld); return }
            #if os(macOS)
            if model.selected.isEmpty && handDrag == nil { toggleMeldInspection(meld.id) }
            #else
            if model.selected.isEmpty && handDrag == nil {
                withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.82)) {
                    zoomedMeld = zoomedMeld == meld.id ? nil : meld.id
                }
            }
            #endif
        }
        #if os(iOS)
        .help(canTake ? "Tap to add your selected cards to this meld (Ta7shi)" : "Tap to enlarge; select cards in your hand, then tap a meld to add them")
        #else
        .help(canTake ? "Click to add your selected cards to this meld (Ta7shi)" : "Hover to enlarge; select cards in your hand, then click a meld to add them")
        #endif
        .accessibilityAddTraits(canTake ? .isButton : [])
        .accessibilityAction(named: Text("Add the selected cards")) { if canTake { model.add(to: meld) } }
        .transformAnchorPreference(key: CardAnchorKey.self, value: .bounds) { value, anchor in value[.table(meld.id)] = anchor }
    }
    /// A meld's suits as small coloured card corners: a run's one suit, a set's suits in card order
    /// (a Joker's suit is drawn with a gold edge).
    private func suitIcons(_ meld: Meld, size: CGFloat) -> some View {
        let shown: [(suit: Suit, joker: Bool)] = meld.kind == .run
            ? meld.slots.first.map { [($0.face.suit, false)] } ?? []
            : meld.slots.map { ($0.face.suit, $0.card.isJoker) }
        return HStack(spacing: 3) {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, item in
                Text(item.suit.symbol)
                    .font(.system(size: size, weight: .bold))
                    .foregroundStyle(item.suit.isRed ? Color(red: 0.8, green: 0.1, blue: 0.14) : Color(red: 0.08, green: 0.08, blue: 0.1))
                    .frame(width: size * 1.35, height: size * 1.35)
                    .background(.white, in: RoundedRectangle(cornerRadius: size * 0.28))
                    .overlay(RoundedRectangle(cornerRadius: size * 0.28).stroke(TableStyle.gold, lineWidth: item.joker ? 1.5 : 0))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(meld.kind == .run ? "Run of \(shown.first.map { $0.suit.rawValue } ?? "")" : "Set of " + shown.map(\.suit.rawValue).joined(separator: ", "))
    }
    @ViewBuilder
    private func turnClock(height: CGFloat) -> some View {
        if model.timerIsRunning {
            let urgent = model.turnTimeRemaining <= 5
            let tint: Color = urgent ? Color(red: 1, green: 0.55, blue: 0.42) : TableStyle.gold
            let diameter = max(12, height - 8)
            HStack(spacing: 6) {
                ZStack {
                    Circle().stroke(tint.opacity(0.2), lineWidth: 2)
                    Circle().trim(from: 0, to: CGFloat(model.turnTimeRemaining) / CGFloat(max(1, model.turnDuration)))
                        .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: "timer").font(.system(size: max(8, diameter * 0.45), weight: .semibold))
                }.frame(width: diameter, height: diameter)
                Text("\(model.turnTimeRemaining)s")
                    .font(.system(size: height < 26 ? 12 : 14, weight: .semibold, design: .monospaced)).monospacedDigit()
            }
            .foregroundStyle(tint).padding(.horizontal, 8).frame(height: height)
            .background(tint.opacity(0.09), in: Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(model.state.players[model.state.currentPlayerIndex].name), \(model.turnTimeRemaining) seconds to \(model.state.phase == .draw ? "draw" : "discard")")
        }
    }

    /// The fan makes room during the drag. This is only a presentation order; the model changes
    /// once on release, to this same order, so the neighbouring cards do not start moving then.
    private var displayedHand: [Card] {
        let cards = model.hand
        guard let drag = handDrag, let boundary = handBoundary(at: drag.location, drag: drag),
              !discardDropTargeted, meldDropTarget == nil else { return cards }
        let ids = HandReorderGeometry.reorderedIDs(cards.map(\.id), moving: Set(drag.ids), boundary: boundary)
        let byID = Dictionary(uniqueKeysWithValues: cards.map { ($0.id, $0) })
        return ids.compactMap { byID[$0] }
    }

    /// Your hand, held at the bottom edge of the screen: big cards fanned across the full width with their top
    /// halves showing (the rank and suit in the corner), the rest below the edge. Selected cards lift.
    /// Your controls sit above the cards.
    private func hand(compact: Bool, windowWidth: CGFloat, windowHeight: CGFloat) -> some View {
        let cards = displayedHand
        let rowWidth = max(160, windowWidth - (compact ? 12 : 24))
        let count = CGFloat(max(1, cards.count))
        // Big cards, but every card keeps at least about a fifth of its width in view.
        let width = max(54, min(compact ? 96 : 150, windowHeight * (compact ? 0.115 : 0.165), rowWidth / (1 + 0.21 * (count - 1))))
        let step = count > 1 ? min(width * 0.62, (rowWidth - width) / (count - 1)) : width
        return VStack(spacing: compact ? 4 : 5) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("YOUR HAND").font(.system(size: 11, weight: .semibold)).tracking(2)
                    Text(model.selected.count > 0 ? "\(model.selected.count) selected · \(model.selectedPoints) of \(model.handPoints) pts in hand" : (AppSettings.shared.showHandPoints ? "\(model.hand.count) cards · \(model.handPoints) pts in hand · Match \(model.scoreLabel(for: model.localPlayerIndex ?? 0))" : "\(model.hand.count) cards · Match \(model.scoreLabel(for: model.localPlayerIndex ?? 0))")).font(.system(size: 10)).foregroundStyle(model.selected.count > 1 ? TableStyle.gold : TableStyle.dim)
                        .contentTransition(.identity)
                        .help("Points of every card in your hand, grouped or not (Ace 10, J/Q/K 10, Joker 2)")
                }
                Spacer(minLength: 8)
                if !model.human.isOpen && !model.human.contract.requiresKonkan {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("PREPARED  \(pointText(model.preparedPoints)) / 51").font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundStyle(TableStyle.gold)
                            .contentTransition(.numericText())
                            .help("Only melds whose cards sit next to each other in your hand are counted")
                        ProgressView(value: Double(min(model.preparedPoints.upperBound, 51)), total: 51).tint(TableStyle.gold).frame(width: compact ? 80 : 100)
                    }
                }
            }
            if hasHandActions { handActions(compact: compact) }
            // Anything that comes and goes sits above the cards, so the cards never move under the pointer.
            handFeedback
            handRow(cards, width: width, step: step, rowWidth: rowWidth)
        }
        .padding(.horizontal, compact ? 6 : 12).padding(.top, compact ? 8 : 10)
        // Merge with the card anchors inside: a plain anchorPreference would replace them all,
        // and every flight would start or end in the middle of the panel instead of at its card.
        .transformAnchorPreference(key: CardAnchorKey.self, value: .bounds) { value, anchor in
            if let index = model.localPlayerIndex { value[.player(index)] = anchor }
        }
    }
    private var hasHandActions: Bool {
        !model.actions.isEmpty || (model.state.drawnDiscardID != nil && model.canAct) || model.canMeldAll ||
            model.canMeldSelection || model.canDiscardSelection || !model.selected.isEmpty ||
            model.canDeclareKonkan || model.canFinishHand && model.finishIsKonkan
    }

    /// Undo, Put back, Meld and Discard.
    private func handActions(compact: Bool) -> some View {
        MeldFlow(spacing: 8) {
            if !model.actions.isEmpty {
                Button { if activeFlights.isEmpty { model.clearDraft() } } label: { Image(systemName: "arrow.uturn.backward").frame(width: 23, height: 22) }
                    .disabled(!model.canAct)
                    .buttonStyle(TableButtonStyle()).help("Undo staged moves").accessibilityLabel("Undo staged moves")
            }
            // A picked-up discard you cannot use goes back on the pile; then draw from the stock.
            if model.state.drawnDiscardID != nil && model.canAct {
                Button { if activeFlights.isEmpty { model.undoDraw() } } label: { Label("Put back", systemImage: "arrow.uturn.left.square").frame(minHeight: 22) }
                    .buttonStyle(TableButtonStyle())
                    .help("Return the picked-up card to the discard pile (and any staged cards to your hand), then draw from the stock · key B")
                    .accessibilityLabel("Put the picked-up card back on the discard pile")
            }
            if model.canDeclareKonkan {
                Button { if activeFlights.isEmpty { model.declareKonkan() } } label: {
                    Label("Declare Konkan", systemImage: "hand.raised.fill").frame(minHeight: 22)
                }
                .buttonStyle(TableButtonStyle())
                .help(model.roundRules.kind == .extraKonkan ? "Binding choice before drawing · at most 3 discard pickups this round" : "Binding choice before drawing · no discard pickup limit")
            }
            if model.canFinishHand && model.finishIsKonkan {
                Button { if activeFlights.isEmpty { model.finishHand() } } label: {
                    Label(model.human.contract.requiresKonkan ? "Finish Konkan" : "Hand", systemImage: "hand.raised.fill")
                        .frame(minHeight: 22)
                }
                .buttonStyle(TableButtonStyle(prominent: true))
                .help(model.human.contract.requiresKonkan ? "Lay the complete 10 + \(model.human.roundProgress.usedPreOpeningTa7shi == 0 ? 4 : 3), then discard" : "Lay all your cards at once and throw the last")
                .accessibilityLabel("Hand: lay every card at once and discard the last card")
            }
            if model.canMeldAll {
                Button { if activeFlights.isEmpty { model.meldAll() } } label: {
                    Label("Meld all · \(model.readyMelds.reduce(0) { $0 + $1.points })", systemImage: "square.stack.3d.up.fill")
                        .fixedSize(horizontal: true, vertical: false).frame(minHeight: 22, alignment: .center)
                }
                .buttonStyle(TableButtonStyle(prominent: true))
                .help("Lay every green-boxed group on the table · key M")
            }
            if model.canMeldSelection {
                Button { if activeFlights.isEmpty { model.stageSelection() } } label: { Label("Meld", systemImage: "rectangle.stack.badge.plus").frame(minHeight: 22) }
                    .buttonStyle(TableButtonStyle()).help("Meld the selected cards · key M")
            }
            if model.canDiscardSelection {
                Button { if activeFlights.isEmpty { model.discard() } } label: { Text("Discard").fontWeight(.semibold).frame(minWidth: compact ? 54 : 90, minHeight: 22) }
                    .buttonStyle(TableButtonStyle(prominent: true))
            }
            groupingControls
        }
    }
    @ViewBuilder
    private var handFeedback: some View {
        if let error = model.error {
            Text(error).font(.system(size: 12)).foregroundStyle(Color(red: 1, green: 0.73, blue: 0.65)).lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading).padding(10).background(.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityAddTraits(.updatesFrequently)
        }
    }
    /// The fanned cards: they overlap so each shows its corner, and the lower part of every card runs off
    /// the bottom edge of the screen. A selected card rises.
    private func handRow(_ cards: [Card], width: CGFloat, step: CGFloat, rowWidth: CGFloat) -> some View {
        let lift = (width * 0.11).rounded()
        let showing = (width * 1.42 * 0.5).rounded()
        // Reserve room only for things actually visible above the cards. An idle hand has
        // no empty selection/badge band, leaving that space for the playing table.
        let hasBadges = !readyMarkers(rowRange: 0..<cards.count).isEmpty && handDrag == nil
        let topInset = max(model.selected.isEmpty ? 3 : lift + 3, hasBadges ? 15 : 3)
        return HStack(spacing: step - width) {
            ForEach(cards) { card in
                // The slot stays still while the visible card follows the pointer in the table overlay.
                // Its anchor therefore remains a reliable insertion target throughout the gesture.
                interactiveCard(card, width: width, visibleWidth: min(width, step))
                    .offset(y: model.selected.contains(card.id) ? -lift : 0)
                    .opacity(handDrag?.ids.contains(card.id) == true ? 0 : 1)
                    .transition(.identity)
            }
        }
        .overlay(alignment: .topLeading) {
            if handDrag == nil {
                rowMarkers(rowRange: 0..<cards.count, width: width, step: step)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .topLeading) {
            if handDrag == nil { rowBadges(rowRange: 0..<cards.count, width: width, step: step) }
        }
        // Preview movement and the eventual commit share a short, non-bouncy timing curve.
        .animation(reduceMotion ? nil : .easeOut(duration: handSettleDuration), value: cards.map(\.id))
        // Room above for a lifted card and the points badges; below, the edge of the screen.
        .padding(.top, topInset)
        .frame(width: rowWidth, height: topInset + showing, alignment: .top)
        .background {
            GeometryReader { row in
                Color.clear.preference(key: HandLayoutKey.self,
                    value: HandLayoutGeometry(frame: row.frame(in: .named("table")), width: width, step: step, count: cards.count, lift: lift, topInset: topInset))
            }
        }
        .onPreferenceChange(HandLayoutKey.self) { handLayout = $0 }
        .contentShape(Rectangle())
    }
    /// The ready blocks of adjacent cards in the row (manual groups are not outlined).
    private func readyMarkers(rowRange: Range<Int>) -> [RowMarker] {
        let readyRanges = model.readyRanges
        let readyMelds = model.readyMelds
        let hand = model.hand
        // A box waits for its cards: while any of them is still flying in, the slots are empty.
        let flying = hiddenCardIDs
        var markers: [RowMarker] = []
        for (index, range) in readyRanges.enumerated() where readyMelds.indices.contains(index) {
            let part = range.clamped(to: rowRange)
            guard !part.isEmpty, !hand[range].contains(where: { flying.contains($0.id) || handDrag?.ids.contains($0.id) == true }) else { continue }
            // Keyed by the block's own cards: when the hand shifts, the box slides with them.
            let cardKey = hand[part].map { String($0.id) }.joined(separator: "-")
            markers.append(RowMarker(id: "ready-\(cardKey)", local: (part.lowerBound - rowRange.lowerBound)..<(part.upperBound - rowRange.lowerBound),
                                     ready: true, badge: part.lowerBound == range.lowerBound ? "\(readyMelds[index].points)" : nil, meldIndex: index))
        }
        return markers
    }
    /// A box's left edge and width. The next card covers the right edge of a block's last card, so the box
    /// ends where that next card begins and never reaches over a card outside the meld.
    private func markerSpan(_ marker: RowMarker, rowCount: Int, width: CGFloat, step: CGFloat) -> (left: CGFloat, width: CGFloat) {
        let left = CGFloat(marker.local.lowerBound) * step - 2
        let right = marker.local.upperBound < rowCount ? CGFloat(marker.local.upperBound) * step - 1.5
                                                       : CGFloat(marker.local.upperBound - 1) * step + width + 2
        return (left, right - left)
    }
    /// One green outline around each ready block (its bottom edge is below the screen edge).
    private func rowMarkers(rowRange: Range<Int>, width: CGFloat, step: CGFloat) -> some View {
        let height = width * 1.42
        return ZStack(alignment: .topLeading) {
            ForEach(readyMarkers(rowRange: rowRange)) { marker in
                let span = markerSpan(marker, rowCount: rowRange.count, width: width, step: step)
                RoundedRectangle(cornerRadius: width * 0.1)
                    .fill(TableStyle.ready.opacity(0.035))
                    .overlay {
                        RoundedRectangle(cornerRadius: width * 0.1)
                            .strokeBorder(TableStyle.ready.opacity(0.85), lineWidth: 3)
                            .blur(radius: 5)
                    }
                    .shadow(color: TableStyle.ready.opacity(0.35), radius: 12)
                    .frame(width: span.width, height: height + 6)
                    .offset(x: span.left, y: -3)
                    .transition(.opacity)
            }
        }
    }
    /// Each box's points badge sits on its top edge. It lays that group when you can meld,
    /// and otherwise selects its cards.
    private func rowBadges(rowRange: Range<Int>, width: CGFloat, step: CGFloat) -> some View {
        return ZStack(alignment: .topLeading) {
            ForEach(readyMarkers(rowRange: rowRange).filter { $0.badge != nil }) { marker in
                let canMeld = model.canMeldReady(at: marker.meldIndex)
                let span = markerSpan(marker, rowCount: rowRange.count, width: width, step: step)
                Button {
                    guard activeFlights.isEmpty, model.readyMelds.indices.contains(marker.meldIndex) else { return }
                    if canMeld { model.meldReady(at: marker.meldIndex) }
                    else { model.selected = Set(model.readyMelds[marker.meldIndex].cards.map(\.id)) }
                } label: {
                    HStack(spacing: 4) {
                        if canMeld { Image(systemName: "plus.circle.fill") }
                        Text(canMeld ? "Meld · \(marker.badge ?? "")" : "\(marker.badge ?? "") pts")
                    }
                    .font(.system(size: 10, weight: .bold)).monospacedDigit()
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .foregroundStyle(Color(red: 0.06, green: 0.17, blue: 0.13))
                    .background(TableStyle.ready, in: Capsule())
                    .fixedSize()
                }
                .buttonStyle(.plain)
                .help(canMeld ? "Lay this group on the table" : "Select these cards")
                .accessibilityLabel(canMeld ? "Meld this group, \(marker.badge ?? "") points" : "Select this group, \(marker.badge ?? "") points")
                .frame(width: span.width)
                .offset(x: span.left, y: -12)
                .transition(.opacity)
            }
        }
    }
    /// The exact cards of a meld in the order you hold them; a Joker shows the face it stands
    /// for, e.g. "Q♥ K♥ ★A♥".
    private func faces(of meld: Meld, as held: [Card]) -> String {
        held.map { card in
            guard let slot = meld.slots.first(where: { $0.card.id == card.id }) else { return card.label }
            return card.isJoker ? "★\(slot.face.label)" : slot.face.label
        }.joined(separator: " ")
    }
    private func pointText(_ range: ClosedRange<Int>) -> String {
        range.lowerBound == range.upperBound ? String(range.lowerBound) : "\(range.lowerBound)–\(range.upperBound)"
    }
    private func groupColor(_ index: Int) -> Color {
        [TableStyle.gold, Color(red: 0.47, green: 0.82, blue: 0.73), Color(red: 0.53, green: 0.72, blue: 0.98), Color(red: 0.85, green: 0.65, blue: 0.88)][index % 4]
    }
    private var groupingControls: some View {
        Group {
            if model.selected.count >= 2 {
                Button { model.groupSelectedAtFront() } label: {
                    Label("Group & front", systemImage: "rectangle.3.group")
                        .fixedSize(horizontal: true, vertical: false).frame(minHeight: 22)
                }
                .buttonStyle(TableButtonStyle()).disabled(!model.canArrange)
                .help("Group the selected cards in the order you picked them and move them to the beginning of your hand · key G")
            }
            if model.selected.count == 2 {
                Button { model.switchSelected() } label: {
                    Label("Switch", systemImage: "arrow.left.arrow.right")
                        .fixedSize(horizontal: true, vertical: false).frame(minHeight: 22)
                }
                .buttonStyle(TableButtonStyle()).disabled(!model.canArrange)
                .help("Swap the positions of the two selected cards · key S")
            }
            if !model.selected.isEmpty {
                Button { model.clearSelection() } label: {
                    Text("Clear").frame(minHeight: 22)
                }
                .buttonStyle(TableButtonStyle())
            }
        }
    }
    private func handDragGesture(_ card: Card, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("table"))
            .updating($handGestureActive) { _, active, _ in active = true }
            .onChanged { value in
                guard model.canArrange, !model.isFinishing else { return }
                if handDrag == nil {
                    // A fresh gesture takes control immediately, even during a previous release settle.
                    for flight in activeFlights.filter({ $0.source == $0.destination }) { finishFlight(flight) }
                    guard !hiddenCardIDs.contains(card.id) else { return }
                    let cards = model.hand
                    let ids = model.selected.contains(card.id) ? cards.filter { model.selected.contains($0.id) }.map(\.id) : [card.id]
                    guard ids.allSatisfy({ !hiddenCardIDs.contains($0) }),
                          let index = model.localPlayerIndex, let panel = lastFrames[.player(index)] else { return }
                    guard let layout = handLayout, layout.count == cards.count else { return }
                    let slots = layout.slots
                    let lift = layout.lift
                    // Canonical slots come from the row container, never from a neighbour midway
                    // through an animation. Keep only pickup artwork at its current visual frame.
                    let frames = Dictionary(uniqueKeysWithValues: cards.enumerated().map { position, card in
                        let resting = slots[position].offsetBy(dx: 0, dy: model.selected.contains(card.id) ? -lift : 0)
                        return (card.id, local(card.id) ?? resting)
                    })
                    lastCardTap = nil
                    zoomedMeld = nil; pinnedMeld = nil
                    handDrag = HandDrag(ids: ids, originalOrder: cards.map(\.id), frames: frames, slots: slots, panel: panel, lift: lift,
                                        translation: value.translation, location: value.location)
                } else {
                    handDrag?.translation = value.translation
                    handDrag?.location = value.location
                }
                highlightDragTarget(at: value.location)
            }
            .onEnded { value in
                handDrag?.translation = value.translation
                handDrag?.location = value.location
                finishHandDrag(at: value.location)
            }
    }
    /// A single visible copy, drawn above the table. Frozen slot frames keep dragging independent
    /// of hit testing, preference updates and animations elsewhere in the hand.
    private func draggedCards(_ drag: HandDrag) -> some View {
        ZStack {
            if let boundary = handBoundary(at: drag.location, drag: drag),
               !discardDropTargeted, meldDropTarget == nil {
                let target = HandReorderGeometry.insertionIndex(in: drag.originalOrder, moving: Set(drag.ids), boundary: boundary)
                let x = HandReorderGeometry.indicatorX(at: target, slots: drag.slots)
                RoundedRectangle(cornerRadius: 2).fill(TableStyle.gold)
                    .frame(width: 3, height: min(92, drag.slots.first?.height ?? 92))
                    .shadow(color: TableStyle.gold.opacity(0.5), radius: 5)
                    .position(x: x, y: (drag.slots.first?.minY ?? drag.panel.minY) + 35)
            }
            ForEach(drag.ids, id: \.self) { id in
                if let card = model.hand.first(where: { $0.id == id }), let frame = drag.frames[id] {
                    ClassicCardView(rank: card.rank?.label ?? "★", suit: card.suit?.symbol ?? "★",
                                    isRed: card.suit?.isRed ?? false, isJoker: card.isJoker,
                                    width: frame.width, selected: model.selected.contains(id), redDeck: card.deckColor == .red)
                        .shadow(color: .black.opacity(0.3), radius: 9, y: 7)
                        .position(x: frame.midX + drag.translation.width, y: frame.midY + drag.translation.height)
                }
            }
        }
        .transaction { $0.animation = nil }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
    /// The pile or meld under a dragged card lights up when it can take it.
    private func highlightDragTarget(at point: CGPoint) {
        let single = handDrag?.ids.count == 1
        let overPile = single && model.canAct && (lastFrames[.discard]?.insetBy(dx: -24, dy: -24).contains(point) ?? false)
        if discardDropTargeted != overPile { discardDropTargeted = overPile }
        let meld = overPile ? nil : model.visibleTable.first { lastFrames[.table($0.id)]?.contains(point) == true }
        let target = meld.flatMap { model.canAdd(to: $0) && !model.isLingering($0.id) ? $0.id : nil }
        if meldDropTarget != target { meldDropTarget = target }
    }
    private func finishHandDrag(at point: CGPoint) {
        guard let drag = handDrag else { return }
        meldDropTarget = nil; discardDropTargeted = false
        let payload = ["konkan:" + drag.ids.map(String.init).joined(separator: ",")]
        if drag.ids.count == 1, activeFlights.isEmpty,
           lastFrames[.discard]?.insetBy(dx: -24, dy: -24).contains(point) == true,
           let frame = drag.frames[drag.ids[0]] {
            dropOrigins[drag.ids[0]] = frame.offsetBy(dx: drag.translation.width, dy: drag.translation.height)
            if model.dropDiscard(payload) { handDrag = nil; return }
            dropOrigins = [:]
        }
        if activeFlights.isEmpty, let meld = model.visibleTable.first(where: { lastFrames[.table($0.id)]?.contains(point) == true }), !model.isLingering(meld.id) {
            for id in drag.ids {
                if let frame = drag.frames[id] { dropOrigins[id] = frame.offsetBy(dx: drag.translation.width, dy: drag.translation.height) }
            }
            if model.dropCards(payload, meld: meld) { handDrag = nil; return }
            dropOrigins = [:]
        }
        // Clear the gesture before changing the hand; the hand-change observer only cancels external changes.
        handDrag = nil
        withAnimation(reduceMotion ? nil : .easeOut(duration: handSettleDuration)) {
            if let boundary = handBoundary(at: point, drag: drag) { _ = model.moveCards(payload, to: boundary) }
        }
        glideIntoHand(drag)
    }
    private func cancelHandDrag() {
        guard let drag = handDrag else { return }
        handDrag = nil; meldDropTarget = nil; discardDropTargeted = false
        // Only settle to frozen slots if the hand is still the one we grabbed.
        if model.hand.count == drag.slots.count { glideIntoHand(drag) }
    }
    /// The end zones extend past both ends of the fan and a little above it, so dropping just
    /// beyond the first or last card is still a reliable front/end insertion.
    private func handBoundary(at point: CGPoint, drag: HandDrag) -> Int? {
        guard let first = drag.slots.first,
              point.y >= first.minY - max(56, first.width * 0.6), point.y <= drag.panel.maxY + 80 else { return nil }
        return HandReorderGeometry.boundary(at: point.x, slots: drag.slots)
    }
    /// Where one of your cards sits in flight coordinates.
    private func local(_ cardID: Int) -> CGRect? {
        model.localPlayerIndex.flatMap { cardFramesByArea[.player($0)]?[cardID] }
    }
    private func interactiveCard(_ card: Card, width: CGFloat, visibleWidth: CGFloat) -> some View {
        cardView(card, width: width, selected: model.selected.contains(card.id))
            .contentShape(Rectangle())
            .onTapGesture { cardTapped(card) }
            // You drag the card itself (no ghost copy): it follows the pointer and, where you let go, settles
            // into a new place in your hand, onto a meld (Ta7shi) or onto the discard pile.
            .gesture(handDragGesture(card, width: width))
            .disabled(!model.canArrange)
            .accessibilityLabel("\(card.label), \(card.deckColor.rawValue) deck, \(model.selected.contains(card.id) ? "selected" : "not selected")")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.select(card) }
            .accessibilityAction(named: Text("Discard card")) { model.discardCard(card) }
            .accessibilityAction(named: Text("Move to front")) { _ = model.moveCards([model.dragPayload(for: card)], to: 0) }
            .accessibilityAction(named: Text("Move to end")) { _ = model.moveCards([model.dragPayload(for: card)], to: model.hand.count) }
            .help("Click to select multiple · Drag to any position · A green box means those cards sit together as a ready meld · Double-click to discard")
    }
    /// Every card that changes place is drawn by its flight, so the resting copy hides until it lands.
    private func cardView(_ card: Card, width: CGFloat, selected: Bool = false) -> some View {
        ClassicCardView(rank: card.rank?.label ?? "★", suit: card.suit?.symbol ?? "★", isRed: card.suit == .hearts || card.suit == .diamonds, isJoker: card.isJoker, width: width, selected: selected, redDeck: card.deckColor == .red)
            .transformAnchorPreference(key: CardAnchorKey.self, value: .bounds) { value, anchor in value[.card(card.id)] = anchor }
            .opacity(hiddenCardIDs.contains(card.id) ? 0 : 1)
    }
    /// The top discard that is not still flying onto the pile.
    private var visibleDiscardTop: Card? {
        let hidden = hiddenCardIDs
        return model.visibleDiscard.last { !hidden.contains($0.id) }
    }
    /// The end of a round, big: who won, their melds and last card, what everyone pays (with the cards
    /// they were left holding), and the match so far.
    private func resultView(_ result: RoundResult) -> some View {
        let players = model.state.players
        let youWon = model.localPlayerIndex.map { model.isRoundWinner($0) } ?? false
        return VStack(spacing: 20) {
            VStack(spacing: 10) {
                Image(systemName: "crown.fill").font(.system(size: 46)).foregroundStyle(TableStyle.gold)
                    .shadow(color: TableStyle.gold.opacity(0.45), radius: 14)
                Text(youWon ? (model.configuration.teams == .oppositePairs ? "Your team wins the round!" : "You win the round!") : "\(players[result.winnerIndex].name) finishes the round")
                    .font(.system(size: 36, design: .serif)).multilineTextAlignment(.center)
                Text("\(model.roundTitle) · \(model.roundKindTitle)").font(.system(size: 12)).foregroundStyle(TableStyle.dim)
                if result.isKonkan {
                    Text("KONKAN FINISH").font(.system(size: 13, weight: .bold)).tracking(2).foregroundStyle(TableStyle.gold)
                } else if result.isPerfect {
                    Text("HAND (KONKAN) · UNOPENED OPPONENTS PAY DOUBLE").font(.system(size: 13, weight: .bold)).tracking(2).foregroundStyle(TableStyle.gold)
                }
                if let winner = model.matchWinnerName {
                    Text("\(winner) wins the match").font(.system(size: 26, design: .serif)).foregroundStyle(TableStyle.gold)
                    if let succeeded = model.pointsChallengeSucceeded {
                        Text(succeeded ? "The guaranteed side's actual remaining card points cover the round-start gap." : "The guaranteed side's actual remaining card points are below the round-start gap.")
                            .font(.system(size: 12)).foregroundStyle(TableStyle.dim).multilineTextAlignment(.center)
                    }
                }
                // Always in view, right under the title.
                Button { model.newGame(keepScores: true) } label: {
                    Text(model.matchWinnerName == nil ? "Play next round" : "Start a new match")
                        .font(.system(size: 19, weight: .semibold)).padding(.horizontal, 30).padding(.vertical, 6)
                }
                .buttonStyle(TableButtonStyle(prominent: true))
                .padding(.top, 4)
            }
            HStack(alignment: .bottom, spacing: 30) {
                winningMelds(result.winnerIndex)
                if let discarded = model.state.discard.last {
                    VStack(spacing: 8) {
                        cardView(discarded, width: 70)
                            .transformAnchorPreference(key: CardAnchorKey.self, value: .bounds) { value, anchor in value[.discard] = anchor }
                        Text("FINAL DISCARD").font(.system(size: 10, weight: .semibold)).tracking(1.2).foregroundStyle(TableStyle.dim)
                    }
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 22) { roundScores(result); matchPanel }
                VStack(spacing: 18) { roundScores(result); matchPanel }
            }
            .frame(maxWidth: 980)
        }
        .padding(.vertical, 24).padding(.horizontal, 12).frame(maxWidth: .infinity)
    }
    /// This round: each player, how they finished, the cards they were left with, and what they pay.
    private func roundScores(_ result: RoundResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("THIS ROUND").font(.system(size: 11, weight: .bold)).tracking(2).foregroundStyle(TableStyle.gold)
            if model.configuration.teams == .oppositePairs {
                ForEach(0...1, id: \.self) { side in
                    teamRoundScore(side, result: result)
                }
            } else {
                ForEach(model.state.players) { player in
                    RoundScoreRow(player: player, won: model.isRoundWinner(player.id), isPerfect: result.isPerfect,
                                  points: model.roundPenalties.indices.contains(player.id) ? model.roundPenalties[player.id] : 0)
                }
            }
        }.padding(18).frame(minWidth: 380, maxWidth: 560)
            .background(.black.opacity(0.14), in: RoundedRectangle(cornerRadius: 18))
    }
    private func teamRoundScore(_ side: Int, result: RoundResult) -> some View {
        let partners = model.state.players.filter { model.sideID(for: $0.id) == side }
        let won = model.sideID(for: result.winnerIndex) == side
        let points = model.roundSidePenalties.indices.contains(side) ? model.roundSidePenalties[side] : 0
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text(partners.map { String($0.name.prefix(1)) }.joined())
                    .font(.system(size: 15, weight: .semibold, design: .serif)).foregroundStyle(TableStyle.gold)
                    .frame(width: 40, height: 40).background(.black.opacity(0.2), in: Circle())
                    .overlay(Circle().stroke(TableStyle.gold.opacity(won ? 0.8 : 0.25)))
                VStack(alignment: .leading, spacing: 3) {
                    Text(partners.map(\.name).joined(separator: " + ")).font(.system(size: 17, weight: .semibold))
                    Text(won ? "Winning team" : "Team penalty").font(.system(size: 11)).foregroundStyle(TableStyle.dim)
                }
                Spacer(minLength: 8)
                Text("\(points)").font(.system(size: 28, weight: .semibold, design: .serif)).monospacedDigit().foregroundStyle(TableStyle.gold)
                Text("pts").font(.system(size: 12)).foregroundStyle(TableStyle.dim)
            }
            ForEach(partners) { player in
                Divider().overlay(TableStyle.gold.opacity(0.15))
                RoundScoreRow(player: player, won: won, isPerfect: result.isPerfect, points: nil)
            }
        }.padding(14).background(.black.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
    }
    /// Match totals are individual or shared by opposite partners; nobody is eliminated.
    private var matchPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("MATCH · \(model.roundTitle.uppercased())").font(.system(size: 11, weight: .bold)).tracking(2).foregroundStyle(TableStyle.gold)
            ForEach(model.sideStandings) { side in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(side.name).font(.system(size: 17, weight: .medium))
                        if model.roundRules.guaranteedSide == side.id { Text("GUARANTEED AT ROUND START").font(.system(size: 8, weight: .semibold)).foregroundStyle(TableStyle.gold) }
                    }
                    Spacer()
                    if model.matchWinnerSide == side.id { Image(systemName: "crown.fill").foregroundStyle(TableStyle.gold) }
                    Text("\(side.score)").font(.system(size: 20, weight: .semibold, design: .serif)).monospacedDigit()
                }
            }
            Text(model.configuration.teams == .oppositePairs ? "Opposite partners share a score. Both partners pay zero when either finishes." : "Every player keeps their cumulative penalties through all rounds.")
                .font(.system(size: 11)).foregroundStyle(TableStyle.dim).fixedSize(horizontal: false, vertical: true)
        }.padding(18).frame(minWidth: 280, maxWidth: 380)
            .background(.black.opacity(0.14), in: RoundedRectangle(cornerRadius: 18))
    }
    private func winningMelds(_ winner: Int) -> some View {
        let melds = (model.state.table + model.state.finishedMelds).filter { $0.ownerIndex == winner }
        return MeldFlow(spacing: 16) {
            ForEach(melds) { meld in
                HStack(spacing: -24) { ForEach(meld.cards) { card in cardView(card, width: 60) } }
                    .transformAnchorPreference(key: CardAnchorKey.self, value: .bounds) { value, anchor in value[.table(meld.id)] = anchor }
            }
        }
        .frame(maxWidth: 760)
    }
    private var spectatorPanel: some View {
        VStack(spacing: 13) {
            Label("Watching the table", systemImage: "eye").font(.system(size: 18, design: .serif))
            matchPanel
        }.padding(22).frame(maxWidth: .infinity)
    }
    private var meldChoices: some View {
        let jokerSets = !model.options.isEmpty && model.options.allSatisfy { $0.kind == .set }
        return SheetFrame(title: jokerSets ? "Which card is your Joker?" : "Choose your meld",
                          subtitle: jokerSets ? "Tap the card your Joker stands for. Whoever later lays that exact card takes the Joker; any other suit completes the set, and all four cards go into the discard pile."
                                              : "Tap the way you want to lay these cards.") {
            if jokerSets {
                // The cards the Joker could be, as real cards.
                VStack(alignment: .leading, spacing: 16) {
                    if let natural = model.options.first?.slots.filter({ !$0.card.isJoker }) {
                        HStack(spacing: 8) {
                            Text("Your set").font(.system(size: 11, weight: .semibold)).tracking(1).foregroundStyle(TableStyle.dim)
                            HStack(spacing: -10) {
                                ForEach(natural, id: \.card.id) { slot in faceCard(slot.face, deckRed: slot.card.deckColor == .red, width: 46) }
                                faceCard(nil, deckRed: true, width: 46)
                            }
                        }
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 116), spacing: 14)], spacing: 14) {
                        ForEach(Array(model.options.enumerated()), id: \.offset) { _, meld in
                            let faces = meld.slots.filter(\.card.isJoker).map(\.face)
                            Button { model.stage(meld) } label: {
                                VStack(spacing: 8) {
                                    HStack(spacing: -24) { ForEach(Array(faces.enumerated()), id: \.offset) { _, face in faceCard(face, deckRed: false, width: 96) } }
                                    Text(faces.map(\.label).joined(separator: " + ")).font(.system(size: 14, weight: .semibold, design: .serif))
                                    Text("\(meld.points) points").font(.system(size: 11)).foregroundStyle(TableStyle.gold)
                                }
                                .padding(12).frame(maxWidth: .infinity)
                                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                                .overlay(RoundedRectangle(cornerRadius: 14).stroke(TableStyle.gold.opacity(0.3)))
                                .contentShape(RoundedRectangle(cornerRadius: 14))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Joker stands for \(faces.map(\.label).joined(separator: " and ")), \(meld.points) points")
                        }
                    }
                }
            } else {
                VStack(spacing: 12) {
                    ForEach(Array(model.options.enumerated()), id: \.offset) { _, meld in
                        Button { model.stage(meld) } label: {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: -12) {
                                    ForEach(meld.slots, id: \.card.id) { slot in faceCard(slot.face, deckRed: slot.card.deckColor == .red, width: 54, joker: slot.card.isJoker) }
                                }
                                Text("\(meld.points) points").font(.system(size: 12)).foregroundStyle(TableStyle.gold)
                            }
                            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                            .contentShape(RoundedRectangle(cornerRadius: 12))
                        }.buttonStyle(.plain)
                    }
                }
            }
        } close: { model.showingMeldChoice = false }
    }
    /// A real card for a face (nil: the Joker's open place); a Joker's chosen face carries a gold star.
    private func faceCard(_ face: CardFace?, deckRed: Bool, width: CGFloat, joker: Bool = false) -> some View {
        Group {
            if let face {
                ClassicCardView(rank: face.rank.label, suit: face.suit.symbol, isRed: face.suit.isRed, width: width, redDeck: deckRed)
                    .overlay(alignment: .topTrailing) {
                        if joker { Image(systemName: "star.fill").font(.system(size: width * 0.18)).foregroundStyle(TableStyle.gold).padding(width * 0.06) }
                    }
            } else {
                RoundedRectangle(cornerRadius: width * 0.065).strokeBorder(TableStyle.gold.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .frame(width: width, height: width * 1.42)
                    .overlay(Text("?").font(.system(size: width * 0.4, design: .serif)).foregroundStyle(TableStyle.gold))
            }
        }
    }
    private func jokerFaces(_ meld: Meld) -> String {
        "Joker = " + meld.slots.filter(\.card.isJoker).map(\.face.label).joined(separator: ", ")
    }
}

/// Give the face renderer the current animated magnification, so its smaller responsive
/// indices are calculated for the visible card size throughout a meld's hover transition.
private struct CardFaceZoomEnvironment: AnimatableModifier {
    nonisolated var scale: CGFloat

    nonisolated var animatableData: CGFloat {
        get { scale }
        set { scale = newValue }
    }

    func body(content: Content) -> some View {
        content.environment(\.cardFaceMagnification, max(0.01, scale))
    }
}

/// A result hand is public. Its original row remains a stable hover target while the readable
/// cards expand below; tapping pins the inspection open for touch and keyboard users.
private struct RoundScoreRow: View {
    let player: Player
    let won: Bool
    let isPerfect: Bool
    let points: Int?
    @State private var hovering = false
    @State private var pinned = false
    @State private var dismissedWhileHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var expanded: Bool { !player.hand.isEmpty && (pinned || (hovering && !dismissedWhileHovering)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        if won && points != nil { Image(systemName: "crown.fill").foregroundStyle(TableStyle.gold) }
                        Text(player.name).font(.system(size: 19, weight: .semibold))
                    }
                    if points != nil {
                        Text(won ? "Winner" : player.isOpen ? "Opened · pays the cards left" : "Never opened · pays \(isPerfect ? 200 : 100)")
                            .font(.system(size: 11)).foregroundStyle(TableStyle.dim)
                    }
                }
                .frame(minWidth: 150, alignment: .leading)
                if !player.hand.isEmpty {
                    Button {
                        pinned = true
                        dismissedWhileHovering = false
                    } label: {
                        HStack(spacing: -16) {
                            ForEach(player.hand.prefix(14)) { card in printedCard(card, width: 30) }
                        }
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .layoutPriority(-1)
                    .accessibilityLabel("Inspect \(player.name)’s \(player.hand.count) remaining cards")
                    .help("Hover to enlarge · click to keep the cards open")
                }
                Spacer(minLength: 8)
                if let points {
                    Text("\(points)").font(.system(size: 28, weight: .semibold, design: .serif)).monospacedDigit()
                        .foregroundStyle(won ? TableStyle.gold : TableStyle.cream).lineLimit(1).fixedSize()
                    Text("pts").font(.system(size: 12)).foregroundStyle(TableStyle.dim).fixedSize()
                }
            }
            if expanded {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Label("\(player.hand.count) remaining cards", systemImage: "rectangle.on.rectangle")
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(TableStyle.gold)
                        Spacer(minLength: 4)
                        Button {
                            pinned = false
                            dismissedWhileHovering = true
                        } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 17))
                        }
                        .buttonStyle(.plain).foregroundStyle(TableStyle.dim)
                        .accessibilityLabel("Close \(player.name)’s card inspection")
                    }
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 10) {
                            ForEach(player.hand) { card in
                                VStack(spacing: 6) {
                                    printedCard(card, width: 76)
                                    Text(card.label).font(.system(size: 11, weight: .medium)).foregroundStyle(TableStyle.cream)
                                }
                            }
                        }.padding(.horizontal, 4).padding(.top, 4).padding(.bottom, 8)
                    }
                    .frame(height: 154)
                    .accessibilityLabel("\(player.name)’s remaining cards")
                }
                .padding(10)
                .background(.black.opacity(0.16), in: RoundedRectangle(cornerRadius: 10))
                .transition(.opacity)
            }
        }
        .padding(.vertical, 8).padding(.horizontal, 12)
        .background(.black.opacity(won ? 0.22 : 0.12), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(TableStyle.gold.opacity(won ? 0.5 : 0.1)))
        .contentShape(Rectangle())
        .onHover { inside in
            hovering = inside
            if !inside { dismissedWhileHovering = false }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: expanded)
    }

    private func printedCard(_ card: Card, width: CGFloat) -> some View {
        ClassicCardView(rank: card.rank?.label ?? "★", suit: card.suit?.symbol ?? "★",
                        isRed: card.suit?.isRed ?? false, isJoker: card.isJoker,
                        width: width, redDeck: card.deckColor == .red)
    }
}

private struct CardAnchorKey: PreferenceKey {
    static let defaultValue: [CardLocation: Anchor<CGRect>] = [:]
    static func reduce(value: inout [CardLocation: Anchor<CGRect>], nextValue: () -> [CardLocation: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

private struct CardTap {
    let cardID: Int
    let time: Date
}

private struct RowMarker: Identifiable {
    let id: String
    /// Card positions inside the row.
    let local: Range<Int>
    let ready: Bool
    let badge: String?
    /// Index into the model's ready melds.
    var meldIndex = 0
}

/// Stock and discard keep their true colours when they cannot be taken (no grey wash);
/// a soft gold glow shows when a pile is yours to draw from.
private struct PileButtonStyle: ButtonStyle {
    let available: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .shadow(color: TableStyle.gold.opacity(available ? 0.55 : 0), radius: available ? 9 : 0)
            .animation(.easeInOut(duration: 0.2), value: available)
    }
}

/// Presentation-only flight. The authoritative game transition has already validated.
private struct CardFlight: View {
    let motion: CardMotion
    let start: CGRect
    let end: CGRect
    let delay: Double
    /// A flight queued behind another flight of the same card must not show a second copy.
    let hiddenUntilStart: Bool
    var selected = false
    var occluders: [CGRect] = []
    let completion: () -> Void
    @State private var progress: Double = 0
    @State private var started = false
    var body: some View {
        FlyingCardArtwork(motion: motion, start: start, end: end, selected: selected, occluders: occluders, progress: progress)
            .opacity(started || !hiddenUntilStart ? 1 : 0)
            .task(id: motion.id) {
                if delay > 0 {
                    do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                }
                started = true
                let settlesInHand = motion.source == motion.destination
                withAnimation(settlesInHand ? .easeOut(duration: handSettleDuration) : .easeInOut(duration: 0.46)) { progress = 1 }
                do { try await Task.sleep(for: .seconds(settlesInHand ? handSettleDuration : flightDuration)) } catch { return }
                completion()
            }
    }
}

private struct FlyingCardArtwork: View, Animatable {
    let motion: CardMotion
    let start: CGRect
    let end: CGRect
    let selected: Bool
    let occluders: [CGRect]
    nonisolated var progress: Double
    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }
    var body: some View {
        let t = min(1, max(0, progress))
        let fromDealer = motion.source == .dealer
        // Peel the top card clear of the paper stack before sending it sideways. The first
        // part keeps the deck's exact tilt, size and centre; travel/turnover begin only after lift.
        let pickup = fromDealer ? min(1, t / 0.16) : 0
        let travel = fromDealer ? max(0, (t - 0.16) / 0.84) : t
        let peelHeight = fromDealer ? 18 * pickup * (1 - travel) : 0
        // A flight keeps the real size of the card at both ends (your hand's cards are big), so nothing pops.
        let startWidth = min(240, max(20, start.width))
        let endWidth = min(240, max(20, end.width))
        let width = startWidth + (endWidth - startWidth) * travel
        // Turn over halfway when the card changes from hidden to public (or back).
        let flips = motion.startsFaceDown != motion.endsFaceDown
        let back = travel < 0.5 ? motion.startsFaceDown : motion.endsFaceDown
        let flip = flips ? (travel < 0.5 ? travel * 180 : (travel - 1) * 180) : 0
        let lift = sin(travel * .pi)
        let shadowLift = fromDealer ? max(lift, pickup * (1 - travel)) : lift
        // A Joker swap: the Joker spins up out of its slot with a gold glow while the exact card arcs in to take it.
        let swap = motion.style == .jokerSwap
        let spin = swap && motion.card.isJoker ? 360 * t : lift * (motion.destination == .discard ? 12 : -5)
        ClassicCardView(rank: motion.card.rank?.label ?? "★", suit: motion.card.suit?.symbol ?? "★",
                        isRed: motion.card.suit?.isRed ?? false, isJoker: motion.card.isJoker,
                        faceDown: back, width: width, selected: selected, redDeck: motion.card.deckColor == .red)
            .rotation3DEffect(.degrees(flip), axis: (x: 0, y: 1, z: 0))
            .rotation3DEffect(.degrees(fromDealer ? 55 * (1 - travel) : 0), axis: (x: 1, y: 0, z: 0), perspective: 0.20)
            .rotationEffect(.degrees(spin + (fromDealer ? -22 * (1 - travel) : 0)))
            .scaleEffect(swap ? 1 + 0.2 * lift : 1)
            .shadow(color: swap ? TableStyle.gold.opacity(0.95 * lift) : .clear, radius: 18 * lift)
            // The lift shadow grows mid-air and is gone at both ends, so take-off and landing match
            // the resting card exactly (no pop when the flight hands over to the real card).
            .shadow(color: .black.opacity(0.35 * shadowLift), radius: 9 * shadowLift, y: 6 * shadowLift)
            .position(x: start.midX + (end.midX - start.midX) * travel,
                      y: start.midY + (end.midY - start.midY) * travel - peelHeight - lift * (swap ? 72 : motion.source == motion.destination ? 10 : 36))
            .mask {
                Canvas { context, size in
                    context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
                    // Ease from a lifted, fully visible card to its normal position in the fan.
                    // The final flight and resting card have the same occlusion, avoiding a z-order pop.
                    let amount = min(1, max(0, (t - 0.15) / 0.65))
                    let coverage = amount * amount * (3 - 2 * amount)
                    context.blendMode = .destinationOut
                    for rect in occluders {
                        context.fill(Path(roundedRect: rect, cornerRadius: rect.width * 0.065),
                                     with: .color(.white.opacity(coverage)))
                    }
                }
            }
            .accessibilityHidden(true)
    }
}

/// A burst of gold on a meld slot: a ring and a scatter of sparkles, for a Joker swap.
private struct SwapSparkle: Identifiable {
    let id = UUID()
    let center: CGPoint
    let delay: Double
}

private struct SparkleBurst: View {
    let center: CGPoint
    let delay: Double
    let done: () -> Void
    @State private var progress: Double = 0
    var body: some View {
        SparkleBurstArtwork(progress: progress)
            .position(center)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task {
                if delay > 0 { do { try await Task.sleep(for: .seconds(delay)) } catch { return } }
                withAnimation(.easeOut(duration: 0.85)) { progress = 1 }
                do { try await Task.sleep(for: .seconds(0.9)) } catch { return }
                done()
            }
    }
}

private struct SparkleBurstArtwork: View, Animatable {
    nonisolated var progress: Double
    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }
    var body: some View {
        let t = min(1, max(0, progress))
        let fade = t < 0.15 ? t / 0.15 : max(0, 1 - (t - 0.15) / 0.85)
        ZStack {
            Circle()
                .stroke(TableStyle.gold.opacity(0.9 * fade), lineWidth: 1 + 3 * (1 - t))
                .frame(width: 18 + 96 * t, height: 18 + 96 * t)
            Circle()
                .fill(RadialGradient(colors: [Color.white.opacity(0.75 * fade), TableStyle.gold.opacity(0.35 * fade), .clear],
                                     center: .center, startRadius: 0, endRadius: 30 + 20 * t))
                .frame(width: 60 + 40 * t, height: 60 + 40 * t)
            ForEach(0..<10, id: \.self) { index in
                let angle = Double(index) / 10 * 2 * .pi + 0.3
                let distance = 12 + 60 * t * (index % 2 == 0 ? 1 : 0.75)
                Image(systemName: index % 2 == 0 ? "sparkle" : "star.fill")
                    .font(.system(size: index % 2 == 0 ? 14 : 7))
                    .foregroundStyle(index % 3 == 0 ? Color.white : TableStyle.gold)
                    .rotationEffect(.degrees(120 * t))
                    .offset(x: cos(angle) * distance, y: sin(angle) * distance)
                    .opacity(fade)
            }
        }
    }
}

/// Lays the table's melds out in rows, left to right, wrapping when a row is full.
private struct MeldFlow: Layout {
    var spacing: CGFloat = 12
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let limit = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > limit { y += row + spacing; x = 0; row = 0 }
            x += size.width + spacing; row = max(row, size.height); widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + row)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { y += row + spacing; x = bounds.minX; row = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing; row = max(row, size.height)
        }
    }
}

/// A uniform grid derived from the stable row container, independent of card animations.
private struct HandLayoutGeometry: Equatable {
    let frame: CGRect
    let width: CGFloat
    let step: CGFloat
    let count: Int
    let lift: CGFloat
    var topInset: CGFloat = 0
    var slots: [CGRect] {
        let span = CGFloat(max(0, count - 1)) * step + width
        return (0..<count).map { index in
            CGRect(x: frame.midX - span / 2 + CGFloat(index) * step,
                   y: frame.minY + topInset, width: width, height: width * 1.42)
        }
    }
}
private struct HandLayoutKey: PreferenceKey {
    static let defaultValue: HandLayoutGeometry? = nil
    static func reduce(value: inout HandLayoutGeometry?, nextValue: () -> HandLayoutGeometry?) {
        if let next = nextValue() { value = next }
    }
}

/// Immutable drag-start geometry. Moving artwork never participates in insertion hit testing.
private struct HandDrag: Equatable {
    let ids: [Int]
    let originalOrder: [Int]
    let frames: [Int: CGRect]
    /// Hand slots without the selected-card lift, in the original hand order.
    let slots: [CGRect]
    let panel: CGRect
    let lift: CGFloat
    var translation: CGSize
    var location: CGPoint
}

/// Pure geometry shared by the insertion indicator and drop validation.
enum HandReorderGeometry {
    static func insertionIndex(in order: [Int], moving: Set<Int>, boundary: Int) -> Int {
        order.prefix(max(0, min(boundary, order.count))).filter { !moving.contains($0) }.count
    }
    static func reorderedIDs(_ order: [Int], moving: Set<Int>, boundary: Int) -> [Int] {
        let packet = order.filter { moving.contains($0) }
        var rest = order.filter { !moving.contains($0) }
        rest.insert(contentsOf: packet, at: insertionIndex(in: order, moving: moving, boundary: boundary))
        return rest
    }
    static func boundary(at x: CGFloat, slots: [CGRect]) -> Int {
        for (index, frame) in slots.enumerated() {
            let visibleEnd = index + 1 < slots.count ? min(slots[index + 1].minX, frame.maxX) : frame.maxX
            if x <= (frame.minX + visibleEnd) / 2 { return index }
        }
        return slots.count
    }
    static func indicatorX(at boundary: Int, slots: [CGRect]) -> CGFloat {
        guard let first = slots.first, let last = slots.last else { return 0 }
        if boundary <= 0 { return first.minX - 3 }
        if boundary >= slots.count { return last.maxX + 3 }
        return slots[boundary].minX - 2
    }
}


// Pure geometry shared in policy with Android's TableLayoutGeometry.
private enum TableMeldSide: Int, CaseIterable { case top, bottom, left, right }
private struct TableMeldRegion { let rect: CGRect; let side: TableMeldSide }
private struct TableMeldPlacement: Identifiable, Equatable {
    let index: Int
    let rect: CGRect
    let cardWidth: CGFloat
    let contentWidth: CGFloat
    let side: TableMeldSide
    let page: Int
    var id: Int { index }
    var maximumPan: CGFloat { max(0, contentWidth - rect.width) }
}
private struct TableMeldFlow {
    let placements: [TableMeldPlacement]
    let pageCount: Int
    let unplaced: [Int]
    func page(for index: Int) -> Int? { placements.first { $0.index == index }?.page }
}
private struct CenteredPileGeometry {
    let stock: CGRect
    let discard: CGRect
    let timer: CGRect?
    let blocked: CGRect
    let showsLabels: Bool
}
private enum CenteredTableGeometry {
    static func padding(_ width: CGFloat) -> CGFloat {
        #if os(macOS)
        if width < 26 { return 6 * width / 26 }
        #endif
        return max(6, width * 0.12)
    }
    static func headerHeight(_ width: CGFloat) -> CGFloat {
        #if os(macOS)
        if width < 26 { return 16 * width / 26 }
        #endif
        return max(16, width * 0.18 + 4)
    }
    static func meldHeight(_ width: CGFloat) -> CGFloat { padding(width) * 2 + headerHeight(width) + width * 1.42 }
    static func contentWidth(_ count: Int, _ width: CGFloat) -> CGFloat { padding(width) * 2 + width * (1 + CGFloat(max(0, count - 1)) * 0.62) }

    static func piles(in table: CGRect, preferredWidth: CGFloat, showTimer: Bool) -> CenteredPileGeometry {
        let labels = table.height >= 180
        let labelHeight: CGFloat = labels ? 14 : 0
        let timerHeight: CGFloat = table.height >= 180 ? 28 : table.height >= 110 ? 22 : 20
        let timerGap: CGFloat = labels ? 6 : 4
        let edge: CGFloat = table.height < 160 ? 4 : 8
        let below = labelHeight + (showTimer ? timerGap + timerHeight : 0)
        let cardWidth = max(22, min(preferredWidth, (table.height - edge * 2 - below * 2) / 1.42))
        let cardHeight = cardWidth * 1.42
        let stockX = table.midX - (cardWidth + 22) / 2
        let discardX = table.midX + (cardWidth + 22) / 2
        let stock = CGRect(x: stockX - cardWidth / 2, y: table.midY - cardHeight / 2, width: cardWidth, height: cardHeight)
        let discard = CGRect(x: discardX - cardWidth / 2, y: stock.minY, width: cardWidth, height: cardHeight)
        let timer: CGRect? = showTimer ? CGRect(x: table.midX - (timerHeight >= 28 ? 40 : 34), y: stock.maxY + labelHeight + timerGap, width: timerHeight >= 28 ? 80 : 68, height: timerHeight) : nil
        let hitWidth = max(cardWidth, 44), hitHeight = max(cardHeight, 44)
        let left = min(stockX - hitWidth / 2, timer?.minX ?? .greatestFiniteMagnitude)
        let right = max(discardX + hitWidth / 2, timer?.maxX ?? -.greatestFiniteMagnitude)
        let bottom = max(table.midY + hitHeight / 2 + labelHeight, timer?.maxY ?? -.greatestFiniteMagnitude)
        let blocked = CGRect(x: left, y: table.midY - hitHeight / 2, width: right - left, height: bottom - (table.midY - hitHeight / 2))
        return CenteredPileGeometry(stock: stock, discard: discard, timer: timer, blocked: blocked, showsLabels: labels)
    }

    static func regions(in bounds: CGRect, center: CGRect, exclusions: [CGRect], gap: CGFloat = 6) -> [TableMeldRegion] {
        let island = center.insetBy(dx: -gap, dy: -gap).intersection(bounds)
        guard !island.isNull, !island.isEmpty else { return [TableMeldRegion(rect: bounds, side: .top)] }
        var result = [
            TableMeldRegion(rect: CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: island.minY - bounds.minY), side: .top),
            TableMeldRegion(rect: CGRect(x: bounds.minX, y: island.maxY, width: bounds.width, height: bounds.maxY - island.maxY), side: .bottom),
            TableMeldRegion(rect: CGRect(x: bounds.minX, y: island.minY, width: island.minX - bounds.minX, height: island.height), side: .left),
            TableMeldRegion(rect: CGRect(x: island.maxX, y: island.minY, width: bounds.maxX - island.maxX, height: island.height), side: .right)
        ].filter { $0.rect.width > 0.01 && $0.rect.height > 0.01 }
        for obstacle in exclusions {
            result = result.flatMap { region in subtract(region.rect, obstacle.insetBy(dx: -gap, dy: -gap)).map { TableMeldRegion(rect: $0, side: region.side) } }
        }
        return result
    }

    private struct ScreenGrid {
        let side: TableMeldSide
        let columns: Int
        let rows: Int
    }
    private struct ScreenSlot {
        let index: Int
        let grid: Int
        let row: Int
        let column: Int
    }

    /// Reference slots keep their side and order while the live board changes height.
    static func singleScreenLayout(cardCounts: [Int], referenceBounds: CGRect, referenceCenter: CGRect,
                                   referenceExclusions: [CGRect], liveBounds: CGRect, liveCenter: CGRect,
                                   liveExclusions: [CGRect], preferredWidth: CGFloat = 96) -> TableMeldFlow {
        guard cardCounts.allSatisfy({ (3...14).contains($0) }), preferredWidth.isFinite, preferredWidth > 0 else {
            return TableMeldFlow(placements: [], pageCount: 1, unplaced: Array(cardCounts.indices))
        }
        guard !cardCounts.isEmpty else { return TableMeldFlow(placements: [], pageCount: 1, unplaced: []) }
        let count = cardCounts.count
        let visibleCards = cardCounts.max() ?? 3
        let reference = screenRegions(in: referenceBounds, center: referenceCenter, exclusions: referenceExclusions,
                                      minimumBottomHeight: meldHeight(26))
        let live = screenRegions(in: liveBounds, center: liveCenter, exclusions: liveExclusions)
        let minimumBandWidth = contentWidth(visibleCards, 26)
        let minimumBandHeight = meldHeight(26)
        let balanceTopAndBottom = count >= 2 && reference.prefix(2).allSatisfy {
            $0.rect.width >= minimumBandWidth && $0.rect.height >= minimumBandHeight
        }
        func dimensions(_ region: TableMeldRegion, _ width: CGFloat) -> ScreenGrid {
            let gap = screenGap(width)
            let columns = max(0, min(count, Int((region.rect.width + gap) / (contentWidth(visibleCards, width) + gap))))
            let rows = max(0, min(count, Int((region.rect.height + gap) / (meldHeight(width) + gap))))
            return ScreenGrid(side: region.side, columns: columns, rows: rows)
        }
        let referenceWidth = largestScreenWidth(preferred: preferredWidth) { width in
            let capacity = reference.reduce(0) { capacity, region in
                let grid = dimensions(region, width)
                return capacity + min(count, grid.columns * grid.rows)
            }
            let balanced = !balanceTopAndBottom || reference.prefix(2).allSatisfy {
                let grid = dimensions($0, width)
                return grid.columns > 0 && grid.rows > 0
            }
            return capacity >= count && balanced
        }
        guard referenceWidth > 0 else {
            return TableMeldFlow(placements: [], pageCount: 1, unplaced: Array(cardCounts.indices))
        }
        let grids = reference.map { dimensions($0, referenceWidth) }
        var used = Array(repeating: 0, count: grids.count)
        var slots: [ScreenSlot] = []
        while slots.count < count {
            for (gridIndex, grid) in grids.enumerated() {
                guard used[gridIndex] < grid.columns * grid.rows else { continue }
                let position = used[gridIndex]
                used[gridIndex] += 1
                slots.append(ScreenSlot(index: slots.count, grid: gridIndex,
                                        row: position / grid.columns, column: position % grid.columns))
                if slots.count == count { break }
            }
        }
        let occupiedGrids = grids.enumerated().map { gridIndex, grid in
            let assigned = slots.filter { $0.grid == gridIndex }
            return ScreenGrid(side: grid.side, columns: assigned.map { $0.column + 1 }.max() ?? 0,
                              rows: assigned.map { $0.row + 1 }.max() ?? 0)
        }
        let cardWidth = largestScreenWidth(preferred: preferredWidth) { width in
            let gap = screenGap(width)
            return occupiedGrids.enumerated().allSatisfy { index, grid in
                grid.columns == 0 ||
                    live[index].rect.width >= CGFloat(grid.columns) * contentWidth(visibleCards, width) + CGFloat(grid.columns - 1) * gap &&
                    live[index].rect.height >= CGFloat(grid.rows) * meldHeight(width) + CGFloat(grid.rows - 1) * gap
            }
        }
        guard cardWidth > 0 else {
            return TableMeldFlow(placements: [], pageCount: 1, unplaced: Array(cardCounts.indices))
        }
        let gap = screenGap(cardWidth)
        let cellHeight = meldHeight(cardWidth)
        let placements = slots.map { slot in
            let region = live[slot.grid]
            let grid = occupiedGrids[slot.grid]
            let boxWidth = (region.rect.width - CGFloat(grid.columns - 1) * gap) / CGFloat(grid.columns)
            let boxHeight = (region.rect.height - CGFloat(grid.rows - 1) * gap) / CGFloat(grid.rows)
            let x = region.rect.minX + CGFloat(slot.column) * (boxWidth + gap) + boxWidth / 2
            let y = region.rect.minY + CGFloat(slot.row) * (boxHeight + gap) + boxHeight / 2
            let naturalWidth = contentWidth(cardCounts[slot.index], cardWidth)
            let rect = CGRect(x: x - naturalWidth / 2, y: y - cellHeight / 2, width: naturalWidth, height: cellHeight)
            return TableMeldPlacement(index: slot.index, rect: rect, cardWidth: cardWidth,
                                      contentWidth: naturalWidth, side: region.side, page: 0)
        }
        return TableMeldFlow(placements: placements, pageCount: 1, unplaced: [])
    }

    private static func screenGap(_ width: CGFloat) -> CGFloat { 6 * min(1, width / 26) }

    private static func largestScreenWidth(preferred: CGFloat, fits: (CGFloat) -> Bool) -> CGFloat {
        var lower: CGFloat = 0
        var upper = preferred
        for _ in 0..<28 {
            let candidate = (lower + upper) / 2
            if fits(candidate) { lower = candidate } else { upper = candidate }
        }
        return lower
    }

    private static func screenRegions(in bounds: CGRect, center: CGRect, exclusions: [CGRect], minimumBottomHeight: CGFloat = 0) -> [TableMeldRegion] {
        let seats = exclusions.filter { $0.intersects(bounds) }
        let top = min(bounds.maxY, max(bounds.minY, min(center.minY, seats.map(\.minY).min() ?? center.minY) - 6))
        let bottom = min(bounds.maxY, max(top, max(center.maxY, seats.map(\.maxY).max() ?? center.maxY) + 6))
        let left = max(bounds.minX, seats.filter { $0.midX < bounds.midX }.map { $0.maxX + 6 }.max() ?? bounds.minX)
        let right = min(bounds.maxX, seats.filter { $0.midX > bounds.midX }.map { $0.minX - 6 }.min() ?? bounds.maxX)
        let leftEnd = min(bounds.maxX, max(bounds.minX, center.minX - 6))
        let rightStart = min(bounds.maxX, max(bounds.minX, center.maxX + 6))
        // Reference slots avoid strips that can disappear when hand controls become taller.
        let bottomStart = bounds.maxY - bottom < minimumBottomHeight ? bounds.maxY : bottom
        return [
            TableMeldRegion(rect: CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: top - bounds.minY), side: .top),
            TableMeldRegion(rect: CGRect(x: bounds.minX, y: bottomStart, width: bounds.width, height: bounds.maxY - bottomStart), side: .bottom),
            TableMeldRegion(rect: CGRect(x: min(left, leftEnd), y: top, width: leftEnd - min(left, leftEnd), height: bottom - top), side: .left),
            TableMeldRegion(rect: CGRect(x: rightStart, y: top, width: max(right, rightStart) - rightStart, height: bottom - top), side: .right)
        ]
    }

    static func layout(cardCounts: [Int], bounds: CGRect, center: CGRect, exclusions: [CGRect], preferredWidth: CGFloat = 96, minimumWidth: CGFloat = 26, gap: CGFloat = 6) -> TableMeldFlow {
        let original = regions(in: bounds, center: center, exclusions: exclusions, gap: gap)
        var placements: [TableMeldPlacement] = [], unplaced: [Int] = []
        var index = 0, page = 0
        while index < cardCounts.count {
            var free = original
            var onPage = 0
            while index < cardCounts.count {
                var chosen: (TableMeldRegion, CGFloat, CGRect)?
                // Complete fans take priority over a locally scrollable fan.
                for pan in [false, true] {
                    for region in free {
                        if let fit = fit(count: cardCounts[index], in: region.rect, preferred: preferredWidth, minimum: minimumWidth, allowPan: pan) {
                            chosen = (region, fit.0, fit.1); break
                        }
                    }
                    if chosen != nil { break }
                }
                guard let (region, width, rect) = chosen else { break }
                placements.append(TableMeldPlacement(index: index, rect: rect, cardWidth: width, contentWidth: contentWidth(cardCounts[index], width), side: region.side, page: page))
                free = free.flatMap { region in subtract(region.rect, rect.insetBy(dx: -gap, dy: -gap)).map { TableMeldRegion(rect: $0, side: region.side) } }
                index += 1; onPage += 1
            }
            if onPage == 0 { unplaced.append(index); index += 1 }
            else { page += 1 }
        }
        return TableMeldFlow(placements: placements, pageCount: max(1, page), unplaced: unplaced)
    }

    private static func fit(count: Int, in space: CGRect, preferred: CGFloat, minimum: CGFloat, allowPan: Bool) -> (CGFloat, CGRect)? {
        var width = preferred
        while width >= minimum - 0.01 {
            let height = meldHeight(width), content = contentWidth(count, width)
            let required = allowPan ? contentWidth(min(count, 3), width) : content
            if height <= space.height + 0.01 && required <= space.width + 0.01 {
                return (width, CGRect(x: space.minX, y: space.minY, width: min(content, space.width), height: height))
            }
            if width == minimum { break }
            width = max(minimum, width - 2)
        }
        return nil
    }

    private static func subtract(_ rect: CGRect, _ obstacle: CGRect) -> [CGRect] {
        let cut = rect.intersection(obstacle)
        guard !cut.isNull, !cut.isEmpty else { return [rect] }
        return [
            CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: cut.minY - rect.minY),
            CGRect(x: rect.minX, y: cut.minY, width: cut.minX - rect.minX, height: cut.height),
            CGRect(x: cut.maxX, y: cut.minY, width: rect.maxX - cut.maxX, height: cut.height),
            CGRect(x: rect.minX, y: cut.maxY, width: rect.width, height: rect.maxY - cut.maxY)
        ].filter { $0.width > 0.01 && $0.height > 0.01 }
    }
}
