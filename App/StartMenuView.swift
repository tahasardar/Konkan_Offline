import SwiftUI
import KonkanCore

/// The table size, match format, level and phase timer for a new game.
struct GameSetup: Equatable, Sendable {
    var playerCount: Int
    var difficulty: Difficulty
    var turnDuration: Int = 30
    var configuration: MatchConfiguration = .standard
}

/// The main menu over the felt: the Konkan crest above a fanned hand, and large buttons:
/// Continue (only with a game in progress, and then the primary one), New game, How to play
/// and Settings. New game opens the deal panel in place: the table size, with a small seat
/// plan for each choice, and the computer's level; "Deal the cards" starts the game.
/// The choices are pre-selected from, and saved straight to, AppSettings.
/// Return triggers the primary action; Escape leaves the deal panel.
struct StartMenuView: View {
    var canContinue: Bool
    var onContinue: () -> Void
    var onNewGame: (GameSetup) -> Void
    var onHelp: () -> Void
    var onSettings: () -> Void
    var onAbout: () -> Void = {}
    /// Plays `.tap` on every button press.
    var playSound: (GameSound) -> Void = { _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var dynamicTypeScale: CGFloat = 1
    @State private var showingSetup = false
    @State private var appeared = false

    /// The computer opponents, in seating order round the table after you.
    private static let opponentNames = ["Narin", "Dara", "Roj"]

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            // Side by side on a Mac, an iPad in landscape and a phone in landscape.
            let wide = size.width >= 640 && size.width > size.height * 1.15
            ZStack {
                FeltBackground()
                MenuVignette()
                ScrollView {
                    page(size: size, wide: wide)
                        .frame(maxWidth: .infinity, minHeight: size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .foregroundStyle(TableStyle.cream)
        .onAppear { appeared = true }
    }

    // MARK: Layout

    @ViewBuilder
    private func page(size: CGSize, wide: Bool) -> some View {
        let short = size.height < 520
        if wide {
            // The crest on the left, the menu on the right.
            let roomy = size.width >= 900
            let gutter: CGFloat = roomy ? 40 : 24
            let gap: CGFloat = roomy ? 56 : 28
            let panelWidth = min(400, (size.width - gutter * 2) * 0.56)
            let cardWidth = min(92, max(50, size.height * 0.1))
            VStack(spacing: short ? 14 : 26) {
                HStack(alignment: .center, spacing: gap) {
                    fullHero(cardWidth: cardWidth, titleSize: min(60, max(34, size.height * 0.066)))
                        .frame(maxWidth: .infinity)
                    panel(short: short, compact: short, diagramSize: 70)
                        .frame(width: panelWidth)
                }
                .frame(maxWidth: 960)
                footer
            }
            .padding(.horizontal, gutter)
            .padding(.vertical, short ? 16 : 32)
        } else {
            let large = size.width >= 700
            let cardWidth = min(large ? 96 : 80, max(46, size.width * 0.15))
            let titleSize = min(large ? 64 : 54, max(34, size.width * 0.105))
            // While the deal panel is open on a phone, the crest folds into a small header,
            // and on a small phone it steps aside, so "Deal the cards" stays in view.
            let foldHero = showingSetup && size.height < 900
            let tight = showingSetup && size.height < 700
            VStack(spacing: foldHero ? (tight ? 12 : 18) : 26) {
                if !tight {
                    if foldHero {
                        compactHero.transition(heroTransition)
                    } else {
                        fullHero(cardWidth: cardWidth, titleSize: titleSize)
                            .transition(heroTransition)
                    }
                }
                panel(short: short, compact: tight, diagramSize: 62)
                    .frame(maxWidth: large ? 460 : 440)
                if !tight { footer }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, tight ? 12 : (foldHero ? 16 : 28))
        }
    }

    private func panel(short: Bool, compact: Bool, diagramSize: CGFloat) -> some View {
        ZStack {
            if showingSetup {
                setupPanel(compact: compact, diagramSize: diagramSize).transition(slide(from: .trailing))
            } else {
                menuButtons(short: short).transition(slide(from: .leading))
            }
        }
    }

    // MARK: Crest

    private func fullHero(cardWidth w: CGFloat, titleSize: CGFloat) -> some View {
        let shown = appeared || reduceMotion
        return VStack(spacing: 0) {
            MenuFan(cardWidth: w, spread: shown, animated: !reduceMotion)
                .frame(width: w * 3.1, height: w * 1.42)
            MenuMedallion(diameter: w * 0.64)
                .padding(.top, -w * 0.14)
            Text("KONKAN")
                .font(.system(size: titleSize, weight: .regular, design: .serif))
                .tracking(titleSize * 0.2)
                // Tracking also follows the last letter; the same space in front keeps it centred.
                .padding(.leading, titleSize * 0.2)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .shadow(color: .black.opacity(0.3), radius: 5, y: 2)
                .padding(.top, w * 0.16)
            subtitleLine(size: max(9.5, titleSize * 0.19), ruleWidth: titleSize * 0.6)
                .padding(.top, titleSize * 0.16)
        }
        .opacity(shown ? 1 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.5), value: appeared)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Konkan, the Iraqi card room")
        .accessibilityAddTraits(.isHeader)
    }

    private var compactHero: some View {
        HStack(spacing: 12) {
            MenuMedallion(diameter: 38)
            VStack(alignment: .leading, spacing: 3) {
                Text("KONKAN").font(.system(size: 24, design: .serif)).tracking(5)
                Text("THE IRAQI CARD ROOM").font(.system(size: 8, weight: .medium)).tracking(2.6)
                    .foregroundStyle(TableStyle.gold)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Konkan, the Iraqi card room")
        .accessibilityAddTraits(.isHeader)
    }

    private func subtitleLine(size: CGFloat, ruleWidth: CGFloat) -> some View {
        let tracking = size * 0.32
        return HStack(spacing: 10) {
            Rectangle().fill(TableStyle.gold.opacity(0.5)).frame(width: ruleWidth, height: 1)
            Text("THE IRAQI CARD ROOM")
                .font(.system(size: size, weight: .medium))
                .tracking(tracking)
                .padding(.leading, tracking)
                .foregroundStyle(TableStyle.gold)
                .lineLimit(1)
                .fixedSize()
            Rectangle().fill(TableStyle.gold.opacity(0.5)).frame(width: ruleWidth, height: 1)
        }
    }

    private var footer: some View {
        Text("IRAQI KONKAN  ·  106 CARDS  ·  OPEN WITH 51")
            .font(.system(size: 9, weight: .medium, design: .monospaced))
            .tracking(2)
            // Small text: keep at least 4.5:1 against the darkened felt on every table theme.
            .foregroundStyle(TableStyle.dim.opacity(0.85))
            .multilineTextAlignment(.center)
            .accessibilityLabel("Iraqi Konkan, 106 cards, open with 51")
    }

    // MARK: Menu

    private func menuButtons(short: Bool) -> some View {
        let first = canContinue ? 1 : 0
        return VStack(spacing: short ? 9 : 12) {
            if canContinue {
                menuButton("Continue", caption: "Back to your table", icon: "play.fill",
                           prominent: true, order: 0, short: short) {
                    onContinue()
                }
            }
            menuButton("New game", caption: "Choose the players, rounds, level and timer", icon: "suit.spade.fill",
                       prominent: !canContinue, order: first, short: short) {
                withAnimation(panelAnimation) { showingSetup = true }
            }
            menuButton("How to play", caption: "The rules, with examples", icon: "book.closed.fill",
                       prominent: false, order: first + 1, short: short) {
                onHelp()
            }
            menuButton("Settings", caption: "Table, cards, sound and more", icon: "slider.horizontal.3",
                       prominent: false, order: first + 2, short: short) {
                onSettings()
            }
            menuButton("About game", caption: "Konkan and its developer", icon: "info.circle",
                       prominent: false, order: first + 3, short: short) {
                onAbout()
            }
        }
    }

    private func menuButton(_ title: String, caption: String, icon: String, prominent: Bool, order: Int, short: Bool,
                            action: @escaping () -> Void) -> some View {
        let shown = appeared || reduceMotion
        return Button {
            playSound(.tap)
            action()
        } label: {
            MenuButtonLabel(title: title, caption: caption, icon: icon, prominent: prominent,
                            scale: textScale, minHeight: short ? 52 : 64)
        }
        .buttonStyle(MenuButtonStyle(prominent: prominent))
        .keyboardShortcut(prominent ? .defaultAction : nil)
        .accessibilityLabel(title)
        .accessibilityHint(caption)
        .opacity(shown ? 1 : 0)
        .offset(y: shown ? 0 : 18)
        .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.82).delay(0.14 + Double(order) * 0.06),
                   value: appeared)
    }

    // MARK: Deal panel

    private func setupPanel(compact: Bool, diagramSize: CGFloat) -> some View {
        let settings = AppSettings.shared
        return VStack(alignment: .leading, spacing: compact ? 13 : 16) {
            setupHeader
            sectionLabel("PLAYERS")
            HStack(spacing: 10) {
                ForEach(2...4, id: \.self) { count in
                    playerTile(count, selected: settings.playerCount == count, diagramSize: diagramSize)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            MatchSetupOptions(textScale: textScale, playSound: playSound)
            sectionLabel("LEVEL")
            VStack(spacing: compact ? 7 : 8) {
                ForEach(Difficulty.allCases) { level in
                    levelRow(level, selected: settings.difficulty == level)
                }
            }
            sectionLabel("PLAYER TIMER")
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(AppSettings.turnDurations, id: \.self) { seconds in
                        timerChoice(seconds, selected: settings.turnDuration == seconds)
                    }
                }
                Text("Time to draw, then a fresh timer to play and discard. When it runs out, a card is drawn or discarded for you.")
                    .font(.system(size: 11 * textScale))
                    .foregroundStyle(TableStyle.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            dealButton
            if canContinue {
                Label("Dealing ends the game in progress.", systemImage: "info.circle")
                    .font(.system(size: 11 * textScale))
                    .foregroundStyle(TableStyle.dim)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(compact ? 16 : 18)
        .background(.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(TableStyle.gold.opacity(0.18)))
    }

    private var setupHeader: some View {
        HStack(spacing: 12) {
            Button {
                playSound(.tap)
                withAnimation(panelAnimation) { showingSetup = false }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(TableStyle.gold)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(.white.opacity(0.07)))
                    .overlay(Circle().strokeBorder(TableStyle.gold.opacity(0.28)))
                    .contentShape(Circle())
            }
            .buttonStyle(MenuPressStyle())
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Back")
            .accessibilityHint("Returns to the menu")
            .help("Back to the menu · Esc")
            VStack(alignment: .leading, spacing: 2) {
                Text("New game").font(.system(size: 22 * textScale, design: .serif))
                Text("Choose the table, match, level and timer")
                    .font(.system(size: 11.5 * textScale))
                    .foregroundStyle(TableStyle.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .tracking(2)
            .foregroundStyle(TableStyle.gold)
            .accessibilityAddTraits(.isHeader)
    }

    private func playerTile(_ count: Int, selected: Bool, diagramSize: CGFloat) -> some View {
        let opponents = Array(Self.opponentNames.prefix(count - 1))
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button {
            playSound(.tap)
            withAnimation(selectionAnimation) { AppSettings.shared.playerCount = count }
        } label: {
            VStack(spacing: 7) {
                SeatDiagram(opponents: opponents, highlighted: selected,
                            teams: count == 4 && AppSettings.shared.teamMode == .oppositePairs)
                    .frame(width: diagramSize, height: diagramSize)
                Text("\(count) players")
                    .font(.system(size: 13 * textScale, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(opponents.joined(separator: " · "))
                    .font(.system(size: 10 * textScale))
                    .foregroundStyle(selected ? TableStyle.gold : TableStyle.dim)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.vertical, 11)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(.black.opacity(selected ? 0.28 : 0.12), in: shape)
            .overlay(shape.strokeBorder(selected ? TableStyle.gold : TableStyle.gold.opacity(0.14), lineWidth: selected ? 1.5 : 1))
            .contentShape(shape)
        }
        .buttonStyle(MenuPressStyle())
        .keyboardShortcut(KeyEquivalent(Character(String(count))), modifiers: [])
        .accessibilityLabel("\(count) players: you, \(ListFormatter.localizedString(byJoining: opponents))")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help("\(count) players · key \(count)")
    }

    private func levelRow(_ level: Difficulty, selected: Bool) -> some View {
        let strength = (Difficulty.allCases.firstIndex(of: level) ?? 0) + 1
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button {
            playSound(.tap)
            withAnimation(selectionAnimation) { AppSettings.shared.difficulty = level }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                MenuRadioMark(selected: selected)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(level.title).font(.system(size: 16 * textScale, design: .serif))
                        Spacer(minLength: 6)
                        StrengthPips(filled: strength, total: Difficulty.allCases.count)
                    }
                    Text(level.summary)
                        .font(.system(size: 11.5 * textScale))
                        .foregroundStyle(TableStyle.dim)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.black.opacity(selected ? 0.28 : 0.12), in: shape)
            .overlay(shape.strokeBorder(selected ? TableStyle.gold : TableStyle.gold.opacity(0.14), lineWidth: selected ? 1.5 : 1))
            .contentShape(shape)
        }
        .buttonStyle(MenuPressStyle())
        .accessibilityLabel("\(level.title). \(level.summary)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var dealButton: some View {
        let settings = AppSettings.shared
        let players = min(4, max(2, settings.playerCount))
        let level = settings.difficulty
        return Button {
            playSound(.tap)
            // Read the saved choices at the moment of the press.
            let chosen = AppSettings.shared
            onNewGame(GameSetup(playerCount: min(4, max(2, chosen.playerCount)), difficulty: chosen.difficulty,
                                turnDuration: chosen.turnDuration, configuration: chosen.matchConfiguration))
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "suit.spade.fill").font(.system(size: 16 * textScale, weight: .semibold))
                Text("Deal the cards").font(.system(size: 20 * textScale, weight: .semibold, design: .serif))
            }
            .foregroundStyle(TableStyle.panel)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 54)
        }
        .buttonStyle(MenuButtonStyle(prominent: true))
        .keyboardShortcut(.defaultAction)
        // Without it VoiceOver also reads the spade symbol's own name.
        .accessibilityLabel("Deal the cards")
        .accessibilityHint("Starts a game for \(players) players, \(settings.matchConfiguration.effectiveRoundCount) rounds, \(settings.teamMode == .oppositePairs ? "opposite-seat teams" : "individual scores"), \(level.title) level, \(settings.turnDuration) seconds to draw and to discard")
        .padding(.top, 4)
    }

    private func timerChoice(_ seconds: Int, selected: Bool) -> some View {
        let title = seconds == 60 ? "1 minute" : "\(seconds) seconds"
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button {
            playSound(.tap)
            withAnimation(selectionAnimation) { AppSettings.shared.turnDuration = seconds }
        } label: {
            Text(title)
                .font(.system(size: 13 * textScale, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(selected ? TableStyle.gold : TableStyle.cream)
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.horizontal, 4)
                .background(.black.opacity(selected ? 0.28 : 0.12), in: shape)
                .overlay(shape.strokeBorder(selected ? TableStyle.gold : TableStyle.gold.opacity(0.14),
                                            lineWidth: selected ? 1.5 : 1))
                .contentShape(shape)
        }
        .buttonStyle(MenuPressStyle())
        .accessibilityLabel("\(title) per draw and discard phase")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Motion

    /// Text grows with Dynamic Type, within reason, so the layout keeps its shape.
    private var textScale: CGFloat { min(max(dynamicTypeScale, 0.85), 1.5) }
    private var panelAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.46, dampingFraction: 0.86)
    }
    private var selectionAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)
    }
    private var heroTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94))
    }
    private func slide(from edge: HorizontalEdge) -> AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .offset(x: edge == .leading ? -32 : 32))
    }
}

// MARK: - Pieces

/// A hand that is ready to open: a diamond run, a Joker, then three queens.
private struct MenuFanCard: Identifiable, Sendable {
    let id: Int
    let rank: String
    let suit: String
    let isRed: Bool
    let isJoker: Bool
    let redDeck: Bool
    let angle: Double

    static let hand: [MenuFanCard] = [
        MenuFanCard(id: 0, rank: "9", suit: "♦", isRed: true, isJoker: false, redDeck: false, angle: -30),
        MenuFanCard(id: 1, rank: "10", suit: "♦", isRed: true, isJoker: false, redDeck: true, angle: -20),
        MenuFanCard(id: 2, rank: "J", suit: "♦", isRed: true, isJoker: false, redDeck: false, angle: -10),
        MenuFanCard(id: 3, rank: "★", suit: "★", isRed: false, isJoker: true, redDeck: true, angle: 0),
        MenuFanCard(id: 4, rank: "Q", suit: "♠", isRed: false, isJoker: false, redDeck: false, angle: 10),
        MenuFanCard(id: 5, rank: "Q", suit: "♥", isRed: true, isJoker: false, redDeck: true, angle: 20),
        MenuFanCard(id: 6, rank: "Q", suit: "♣", isRed: false, isJoker: false, redDeck: false, angle: 30)
    ]
}

/// The decorative hand: the cards open from a closed stack into a fan when the menu appears.
private struct MenuFan: View {
    let cardWidth: CGFloat
    let spread: Bool
    let animated: Bool

    var body: some View {
        ZStack {
            ForEach(MenuFanCard.hand) { card in
                ClassicCardView(rank: card.rank, suit: card.suit, isRed: card.isRed, isJoker: card.isJoker,
                                width: cardWidth, redDeck: card.redDeck)
                    .shadow(color: .black.opacity(0.28), radius: cardWidth * 0.06, y: cardWidth * 0.035)
                    .rotationEffect(.degrees(spread ? card.angle : card.angle * 0.12), anchor: UnitPoint(x: 0.5, y: 1.55))
                    .offset(y: spread ? 0 : cardWidth * 0.18)
                    .animation(animated ? .spring(response: 0.7, dampingFraction: 0.74).delay(0.05 + Double(card.id) * 0.035) : nil,
                               value: spread)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The gold spade seal.
private struct MenuMedallion: View {
    let diameter: CGFloat

    var body: some View {
        let gold = TableStyle.gold
        ZStack {
            Circle().fill(TableStyle.panel)
            Circle().fill(RadialGradient(colors: [gold.opacity(0.22), gold.opacity(0)], center: .center,
                                         startRadius: 0, endRadius: diameter * 0.5))
            Circle().strokeBorder(gold, lineWidth: max(1, diameter * 0.03))
            Circle().strokeBorder(gold.opacity(0.4), lineWidth: 0.75).padding(diameter * 0.085)
            Image(systemName: "suit.spade.fill")
                .font(.system(size: diameter * 0.44))
                .foregroundStyle(LinearGradient(colors: [gold, gold.opacity(0.78)], startPoint: .top, endPoint: .bottom))
        }
        .frame(width: diameter, height: diameter)
        .shadow(color: gold.opacity(0.35), radius: diameter * 0.22)
        .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
        .accessibilityHidden(true)
    }
}

/// The same saved match choices appear in New game and Settings. Only a new deal copies them
/// into a live match; switching to one-round Konkan preserves the normal round-count choice.
struct MatchSetupOptions: View {
    var textScale: CGFloat = 1
    var playSound: (GameSound) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let settings = AppSettings.shared
        VStack(alignment: .leading, spacing: 12) {
            heading("MATCH FORMAT")
            HStack(alignment: .top, spacing: 8) {
                option("Round match", detail: "Choose 1–8 rounds", selected: settings.matchMode == .fixedRounds) {
                    settings.matchMode = .fixedRounds
                }
                option("One-round Konkan", detail: "Separate one-round mode", selected: settings.matchMode == .singleKonkan) {
                    settings.matchMode = .singleKonkan
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if settings.matchMode == .fixedRounds {
                heading("ROUNDS").padding(.top, 2)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(1...8, id: \.self) { count in
                        roundChoice(count, selected: settings.roundCount == count)
                    }
                }
                Text(settings.roundCount == 1 ? "One normal round, dealt three at a time. The round winner wins the match." : "The last two rounds are Extra Konkan and Final Konkan.")
                    .font(.system(size: 11 * textScale)).foregroundStyle(TableStyle.dim)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Everyone plays Konkan for one round. Your round-match selection stays saved for later.")
                    .font(.system(size: 11 * textScale))
                    .foregroundStyle(TableStyle.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            heading("PLAY STYLE").padding(.top, 4)
            HStack(alignment: .top, spacing: 8) {
                option("Individual", detail: "Separate players", selected: settings.teamMode == .individuals) {
                    settings.teamMode = .individuals
                }
                option("2v2 teams", detail: "Four opposite seats", selected: settings.teamMode == .oppositePairs) {
                    settings.teamMode = .oppositePairs
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if settings.teamMode == .oppositePairs {
                Label("You + Dara  ·  Narin + Roj", systemImage: "person.2.fill")
                    .font(.system(size: 11 * textScale, weight: .medium))
                    .foregroundStyle(TableStyle.gold)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("You and Dara are partners on opposite seats. Narin and Roj are the other pair.")
            } else {
                Text("Choose 2v2 teams to set a four-player table. Choosing two or three players returns to individual play.")
                    .font(.system(size: 11 * textScale))
                    .foregroundStyle(TableStyle.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func heading(_ value: String) -> some View {
        Text(value).font(.system(size: 10, weight: .bold)).tracking(2)
            .foregroundStyle(TableStyle.gold).accessibilityAddTraits(.isHeader)
    }

    private func option(_ title: String, detail: String, selected: Bool, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button {
            playSound(.tap)
            withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.82)) { action() }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 8) {
                    MenuRadioMark(selected: selected).padding(.top, 1)
                    Text(title).font(.system(size: 15 * textScale, design: .serif))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                Text(detail).font(.system(size: 10.5 * textScale)).foregroundStyle(TableStyle.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(11).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .foregroundStyle(TableStyle.cream)
            .background(.black.opacity(selected ? 0.28 : 0.12), in: shape)
            .overlay(shape.strokeBorder(selected ? TableStyle.gold : TableStyle.gold.opacity(0.14), lineWidth: selected ? 1.5 : 1))
            .contentShape(shape)
        }
        .buttonStyle(MenuPressStyle())
        .accessibilityLabel("\(title). \(detail)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func roundChoice(_ count: Int, selected: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button {
            playSound(.tap)
            withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.82)) { AppSettings.shared.roundCount = count }
        } label: {
            Text("\(count)").font(.system(size: 18 * textScale, weight: .semibold, design: .serif)).monospacedDigit()
                .foregroundStyle(selected ? TableStyle.gold : TableStyle.cream)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(.black.opacity(selected ? 0.28 : 0.12), in: shape)
                .overlay(shape.strokeBorder(selected ? TableStyle.gold : TableStyle.gold.opacity(0.14), lineWidth: selected ? 1.5 : 1))
                .contentShape(shape)
        }
        .buttonStyle(MenuPressStyle())
        .accessibilityLabel("\(count) \(count == 1 ? "round" : "rounds")")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A round table seen from above: you (gold) at the bottom, then the opponents round to the
/// right, as they play: Narin, Dara, Roj.
private struct SeatDiagram: View {
    let opponents: [String]
    let highlighted: Bool
    var teams = false

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let seat = side * 0.27
            let orbit = (side - seat) / 2
            let seats = opponents.count + 1
            ZStack {
                tableTop(diameter: side * 0.52)
                ForEach(0..<seats, id: \.self) { index in
                    let angle = Double(index) / Double(seats) * 2 * Double.pi
                    seatView(index: index, diameter: seat)
                        .position(x: side / 2 + CGFloat(sin(angle)) * orbit, y: side / 2 + CGFloat(cos(angle)) * orbit)
                }
            }
            .frame(width: side, height: side)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func tableTop(diameter d: CGFloat) -> some View {
        let palette = TableStyle.palette
        return ZStack {
            Circle().fill(RadialGradient(colors: [palette.feltLight, palette.feltDark], center: UnitPoint(x: 0.5, y: 0.4),
                                         startRadius: 0, endRadius: d * 0.6))
            Circle().strokeBorder(palette.accent.opacity(highlighted ? 0.95 : 0.5), lineWidth: highlighted ? 1.6 : 1.1)
            // The stock and the discard pile.
            RoundedRectangle(cornerRadius: d * 0.035).fill(AppSettings.shared.cardBacks.ink(redDeck: true))
                .overlay(RoundedRectangle(cornerRadius: d * 0.035).strokeBorder(.white.opacity(0.8), lineWidth: 0.6))
                .frame(width: d * 0.2, height: d * 0.28)
                .rotationEffect(.degrees(-10))
                .offset(x: -d * 0.09)
            RoundedRectangle(cornerRadius: d * 0.035).fill(.white)
                .frame(width: d * 0.2, height: d * 0.28)
                .rotationEffect(.degrees(8))
                .offset(x: d * 0.09)
        }
        .frame(width: d, height: d)
    }

    @ViewBuilder
    private func seatView(index: Int, diameter d: CGFloat) -> some View {
        if index == 0 {
            ZStack {
                Circle().fill(TableStyle.gold)
                Image(systemName: "person.fill")
                    .font(.system(size: d * 0.5))
                    .foregroundStyle(TableStyle.panel)
            }
            .frame(width: d, height: d)
            .shadow(color: TableStyle.gold.opacity(highlighted ? 0.6 : 0), radius: 4)
        } else {
            let partner = teams && index == 2
            ZStack {
                Circle().fill(partner ? TableStyle.gold.opacity(0.18) : TableStyle.panel)
                Circle().strokeBorder(partner ? TableStyle.gold : TableStyle.cream.opacity(highlighted ? 0.85 : 0.45), lineWidth: 1)
                Text(String(opponents[index - 1].prefix(1)))
                    .font(.system(size: d * 0.52, weight: .semibold, design: .serif))
                    .foregroundStyle(partner ? TableStyle.gold : TableStyle.cream)
            }
            .frame(width: d, height: d)
        }
    }
}

private struct StrengthPips: View {
    let filled: Int
    let total: Int

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<total, id: \.self) { index in
                Image(systemName: "suit.spade.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(index < filled ? TableStyle.gold : TableStyle.gold.opacity(0.22))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct MenuRadioMark: View {
    let selected: Bool

    var body: some View {
        ZStack {
            Circle().strokeBorder(selected ? TableStyle.gold : TableStyle.dim.opacity(0.6), lineWidth: 1.5)
            if selected {
                Circle().fill(TableStyle.gold).padding(4)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }
}

private struct MenuButtonLabel: View {
    let title: String
    let caption: String
    let icon: String
    let prominent: Bool
    let scale: CGFloat
    let minHeight: CGFloat

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 16 * scale, weight: .semibold))
                .foregroundStyle(prominent ? TableStyle.panel : TableStyle.gold)
                .frame(width: 38, height: 38)
                .background(Circle().fill(prominent ? TableStyle.panel.opacity(0.12) : TableStyle.gold.opacity(0.12)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 19 * scale, weight: .medium, design: .serif))
                Text(caption)
                    .font(.system(size: 11.5 * scale))
                    .foregroundStyle(prominent ? TableStyle.panel.opacity(0.72) : TableStyle.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 6)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .bold))
                .opacity(0.55)
        }
        .foregroundStyle(prominent ? TableStyle.panel : TableStyle.cream)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
    }
}

/// Large menu buttons: gold for the primary action, dark glass with a gold edge for the rest.
private struct MenuButtonStyle: ButtonStyle {
    let prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        MenuButtonBody(label: configuration.label, pressed: configuration.isPressed, prominent: prominent)
    }
}

private struct MenuButtonBody: View {
    let label: ButtonStyleConfiguration.Label
    let pressed: Bool
    let prominent: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        label
            .background {
                if prominent {
                    shape.fill(TableStyle.gold)
                        .overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.24), .white.opacity(0)],
                                                           startPoint: .top, endPoint: .center)))
                        .shadow(color: TableStyle.gold.opacity(hovering ? 0.45 : 0.25), radius: hovering ? 14 : 9, y: 3)
                } else {
                    shape.fill(.black.opacity(hovering ? 0.27 : 0.18))
                }
            }
            .overlay(shape.strokeBorder(prominent ? .white.opacity(0.25) : TableStyle.gold.opacity(hovering ? 0.5 : 0.22),
                                        lineWidth: 1))
            .contentShape(shape)
            .scaleEffect(pressed && !reduceMotion ? 0.98 : 1)
            .brightness(pressed ? -0.06 : 0)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.14), value: pressed)
            .animation(.easeOut(duration: 0.2), value: hovering)
    }
}

/// Tiles and rows: a small press without changing their own look.
private struct MenuPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        MenuPressBody(label: configuration.label, pressed: configuration.isPressed)
    }
}

private struct MenuPressBody: View {
    let label: ButtonStyleConfiguration.Label
    let pressed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        label
            .scaleEffect(pressed && !reduceMotion ? 0.97 : 1)
            .opacity(isEnabled ? (pressed ? 0.85 : 1) : 0.4)
            .animation(.easeOut(duration: 0.12), value: pressed)
    }
}

/// Darkens the corners so the eye rests on the middle of the table.
private struct MenuVignette: View {
    var body: some View {
        GeometryReader { proxy in
            let short = min(proxy.size.width, proxy.size.height)
            let long = max(proxy.size.width, proxy.size.height)
            RadialGradient(colors: [.black.opacity(0), .black.opacity(0.32)], center: .center,
                           startRadius: short * 0.3, endRadius: long * 0.8)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

#Preview("Menu") {
    StartMenuView(canContinue: false, onContinue: {}, onNewGame: { _ in }, onHelp: {}, onSettings: {})
        .preferredColorScheme(.dark)
}

#Preview("Menu with a game in progress") {
    StartMenuView(canContinue: true, onContinue: {}, onNewGame: { _ in }, onHelp: {}, onSettings: {})
        .preferredColorScheme(.dark)
}
