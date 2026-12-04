import SwiftUI
import KonkanCore

/// Settings on felt, in the SheetFrame style. Each section sits under a small tracked gold header:
/// Table (felt colour), Cards (backs and faces), Sound, New match defaults, Computer (speed and level),
/// Display, Help, Game (only while a game is open) and About.
/// Every choice is saved at once in AppSettings, and the sheet recolours live with the table.
struct SettingsView: View {
    var onClose: () -> Void
    var onShowHelp: () -> Void
    /// Shown only while a game is open.
    var onNewMatch: (() -> Void)? = nil
    /// Shown only while a game is open.
    var onMainMenu: (() -> Void)? = nil
    var playSound: (GameSound) -> Void = { _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var dynamicTypeScale: CGFloat = 1
    @State private var confirmingNewMatch = false
    @State private var showingAbout = false
    @Namespace private var speedHighlight

    var body: some View {
        SheetFrame(title: "Settings", subtitle: "Your table, your cards, your pace.") {
            VStack(alignment: .leading, spacing: 34) {
                tableSection
                cardsSection
                soundSection
                matchDefaultsSection
                computerSection
                displaySection
                helpSection
                if onNewMatch != nil || onMainMenu != nil {
                    gameSection
                }
                aboutSection
            }
        } close: {
            playSound(.tap)
            onClose()
        }
        .onChange(of: AppSettings.shared.soundEnabled) { _, enabled in
            if enabled { playSound(.tap) }
        }
        .sheet(isPresented: $showingAbout) { AboutGameView { showingAbout = false } }
    }

    // MARK: Table

    private var tableSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("TABLE")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 10)], spacing: 10) {
                ForEach(TableTheme.allCases) { theme in
                    themeSwatch(theme, selected: AppSettings.shared.tableTheme == theme)
                }
            }
        }
    }

    /// A small piece of that table: its felt, lit from above, with its gold trim.
    private func themeSwatch(_ theme: TableTheme, selected: Bool) -> some View {
        let palette = theme.palette
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button {
            playSound(.tap)
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { AppSettings.shared.tableTheme = theme }
        } label: {
            ZStack {
                shape.fill(palette.feltBase)
                shape.fill(RadialGradient(colors: [palette.feltLight, palette.feltDark], center: UnitPoint(x: 0.5, y: 0.36),
                                          startRadius: 0, endRadius: 70))
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(palette.accent.opacity(0.65), lineWidth: 1)
                    .padding(5)
                VStack(spacing: 5) {
                    Image(systemName: "suit.spade.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(palette.accent)
                    Text(theme.title)
                        .font(.system(size: 11 * textScale, weight: selected ? .semibold : .medium))
                        .foregroundStyle(palette.cream)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
                .padding(.horizontal, 9)
            }
            .frame(height: 78)
            .overlay(shape.strokeBorder(selected ? TableStyle.gold : .white.opacity(0.1), lineWidth: selected ? 2.5 : 1))
            .overlay(alignment: .topTrailing) {
                if selected { SettingsCheckmark().padding(4) }
            }
            .shadow(color: .black.opacity(0.28), radius: 4, y: 2)
            .contentShape(shape)
        }
        .buttonStyle(SettingsPressStyle())
        .accessibilityLabel(theme.title)
        .accessibilityHint("Table colour")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Cards

    private var cardsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("CARDS")
            subheading("Card backs", detail: "Each pack keeps its own colour, so the two copies of a card stay easy to tell apart.")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 10)], spacing: 10) {
                ForEach(CardBackTheme.allCases) { theme in
                    backOption(theme, selected: AppSettings.shared.cardBacks == theme)
                }
            }
            subheading("Card faces", detail: nil)
                .padding(.top, 8)
            VStack(spacing: 8) {
                ForEach(CardFaceStyle.allCases) { style in
                    faceOption(style, selected: AppSettings.shared.cardFaces == style)
                }
            }
        }
    }

    /// Both packs' backs side by side: the red pack, then the blue pack.
    private func backOption(_ theme: CardBackTheme, selected: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button {
            playSound(.tap)
            withAnimation(selectionAnimation) { AppSettings.shared.cardBacks = theme }
        } label: {
            VStack(spacing: 10) {
                HStack(spacing: 6) {
                    PackBackPreview(theme: theme, redDeck: true, width: 38)
                    PackBackPreview(theme: theme, redDeck: false, width: 38)
                }
                Text(theme.title)
                    .font(.system(size: 11.5 * textScale, weight: selected ? .semibold : .regular))
                    .multilineTextAlignment(.center)
                    .lineLimit(2, reservesSpace: true)
                    .minimumScaleFactor(0.85)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .background(.black.opacity(selected ? 0.26 : 0.12), in: shape)
            .overlay(shape.strokeBorder(selected ? TableStyle.gold : TableStyle.gold.opacity(0.14), lineWidth: selected ? 2 : 1))
            .overlay(alignment: .topTrailing) {
                if selected { SettingsCheckmark().padding(5) }
            }
            .contentShape(shape)
        }
        .buttonStyle(SettingsPressStyle())
        .accessibilityLabel("\(theme.title) card backs")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func faceOption(_ style: CardFaceStyle, selected: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button {
            playSound(.tap)
            withAnimation(selectionAnimation) { AppSettings.shared.cardFaces = style }
        } label: {
            HStack(alignment: .center, spacing: 12) {
                SettingsRadioMark(selected: selected)
                VStack(alignment: .leading, spacing: 2) {
                    Text(style.title)
                        .font(.system(size: 14 * textScale, weight: .semibold))
                    Text(faceDetail(style))
                        .font(.system(size: 11.5 * textScale))
                        .foregroundStyle(TableStyle.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                ClassicCardView(rank: "K", suit: "♥", isRed: true, width: 52, redDeck: true, faceStyle: style)
                    .accessibilityHidden(true)
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.black.opacity(selected ? 0.26 : 0.12), in: shape)
            .overlay(shape.strokeBorder(selected ? TableStyle.gold : TableStyle.gold.opacity(0.14), lineWidth: selected ? 1.5 : 1))
            .contentShape(shape)
        }
        .buttonStyle(SettingsPressStyle())
        .accessibilityLabel("\(style.title). \(faceDetail(style))")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func faceDetail(_ style: CardFaceStyle) -> String {
        switch style {
        case .kurdish: "Kurdish court portraits and decorative detail."
        case .arab: "Arab court portraits and decorative detail."
        case .football: "Neymar, Ronaldo, Messi and Suárez as the court characters."
        case .celebrities: "Kevin Hart, Shakira, The Rock and Margot Robbie."
        case .classic: "The original printed deck and familiar suit patterns."
        case .illustratedClassic: "Illustrated royal portraits with the classic card layout."
        }
    }

    // MARK: Sound

    private var soundSection: some View {
        @Bindable var settings = AppSettings.shared
        return VStack(alignment: .leading, spacing: 14) {
            sectionHeader("SOUND")
            SettingsPanel {
                toggleRow("Sound effects", icon: "speaker.wave.2.fill", detail: "Dealing, melds, Jokers and your turn.",
                          isOn: $settings.soundEnabled)
                panelDivider
                HStack(spacing: 10) {
                    Image(systemName: "speaker.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(TableStyle.dim)
                        .accessibilityHidden(true)
                    Slider(value: $settings.soundVolume, in: 0...1) {
                        Text("Volume")
                    } onEditingChanged: { editing in
                        if !editing { playSound(.tap) }
                    }
                    .labelsHidden()
                    .tint(TableStyle.gold)
                    .accessibilityLabel("Volume")
                    // Spoken as the percentage shown beside it, on Mac as well as iPhone.
                    .accessibilityValue(Text(settings.soundVolume, format: .percent.precision(.fractionLength(0))))
                    Image(systemName: "speaker.wave.3.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(TableStyle.dim)
                        .accessibilityHidden(true)
                    Text(settings.soundVolume, format: .percent.precision(.fractionLength(0)))
                        .font(.system(size: 12 * textScale))
                        .monospacedDigit()
                        .foregroundStyle(TableStyle.dim)
                        .frame(minWidth: 40, alignment: .trailing)
                        .accessibilityHidden(true)
                }
                .disabled(!settings.soundEnabled)
                .opacity(settings.soundEnabled ? 1 : 0.45)
                .padding(.vertical, 12)
                panelDivider
                HStack(spacing: 12) {
                    Button {
                        playSound(.jokerSwap)
                    } label: {
                        Label("Play a sample", systemImage: "play.circle.fill")
                            .font(.system(size: 13 * textScale, weight: .semibold))
                            .foregroundStyle(TableStyle.gold)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(Capsule().fill(TableStyle.gold.opacity(0.1)))
                            .overlay(Capsule().strokeBorder(TableStyle.gold.opacity(0.45)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(SettingsPressStyle())
                    .disabled(!settings.soundEnabled)
                    .accessibilityHint("Plays the Joker swap sound at this volume")
                    Spacer(minLength: 0)
                    if !settings.soundEnabled {
                        Text("Sound is off")
                            .font(.system(size: 11.5 * textScale))
                            .foregroundStyle(TableStyle.dim)
                    }
                }
                .padding(.vertical, 12)
            }
        }
    }

    // MARK: Match defaults

    private var matchDefaultsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("NEW MATCH")
            Text("Defaults for the next match you deal. Your current match keeps its format.")
                .font(.system(size: 12 * textScale))
                .foregroundStyle(TableStyle.dim)
                .fixedSize(horizontal: false, vertical: true)
            MatchSetupOptions(textScale: textScale, playSound: playSound)
        }
    }

    // MARK: Computer

    private var computerSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("COMPUTER")
            subheading("Speed", detail: "How long the computer players pause between their moves.")
            HStack(spacing: 4) {
                ForEach(ComputerSpeed.allCases) { speed in
                    speedSegment(speed, selected: AppSettings.shared.computerSpeed == speed)
                }
            }
            .padding(4)
            .background(.black.opacity(0.22), in: Capsule())
            .overlay(Capsule().strokeBorder(TableStyle.gold.opacity(0.18)))
            subheading("Level for new games", detail: "Takes effect from the next game you deal.")
                .padding(.top, 8)
            VStack(spacing: 8) {
                ForEach(Difficulty.allCases) { level in
                    levelRow(level, selected: AppSettings.shared.difficulty == level)
                }
            }
        }
    }

    private func speedSegment(_ speed: ComputerSpeed, selected: Bool) -> some View {
        Button {
            playSound(.tap)
            withAnimation(selectionAnimation) { AppSettings.shared.computerSpeed = speed }
        } label: {
            Label(speed.title, systemImage: speedIcon(speed))
                .font(.system(size: 13 * textScale, weight: selected ? .semibold : .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(selected ? TableStyle.panel : TableStyle.cream)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background {
                    if selected {
                        Capsule()
                            .fill(TableStyle.gold)
                            .matchedGeometryEffect(id: "speed", in: speedHighlight)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(SettingsPressStyle())
        .accessibilityLabel("\(speed.title) speed")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func speedIcon(_ speed: ComputerSpeed) -> String {
        switch speed {
        case .relaxed: "tortoise.fill"
        case .normal: "figure.walk"
        case .fast: "hare.fill"
        }
    }

    private func levelRow(_ level: Difficulty, selected: Bool) -> some View {
        let strength = (Difficulty.allCases.firstIndex(of: level) ?? 0) + 1
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button {
            playSound(.tap)
            withAnimation(selectionAnimation) { AppSettings.shared.difficulty = level }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                SettingsRadioMark(selected: selected)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(level.title).font(.system(size: 16 * textScale, design: .serif))
                        Spacer(minLength: 6)
                        HStack(spacing: 2) {
                            ForEach(0..<Difficulty.allCases.count, id: \.self) { index in
                                Image(systemName: "suit.spade.fill")
                                    .font(.system(size: 9))
                                    .foregroundStyle(index < strength ? TableStyle.gold : TableStyle.gold.opacity(0.22))
                            }
                        }
                        .accessibilityHidden(true)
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
            .background(.black.opacity(selected ? 0.26 : 0.12), in: shape)
            .overlay(shape.strokeBorder(selected ? TableStyle.gold : TableStyle.gold.opacity(0.14), lineWidth: selected ? 1.5 : 1))
            .contentShape(shape)
        }
        .buttonStyle(SettingsPressStyle())
        .accessibilityLabel("\(level.title). \(level.summary)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Display

    private var displaySection: some View {
        @Bindable var settings = AppSettings.shared
        return VStack(alignment: .leading, spacing: 14) {
            sectionHeader("DISPLAY")
            SettingsPanel {
                toggleRow("Show hand points", icon: "number",
                          detail: "Shows the value of every card in your hand beside the card count.",
                          isOn: $settings.showHandPoints)
            }
        }
    }

    // MARK: Help

    private var helpSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("HELP")
            Button {
                playSound(.tap)
                onShowHelp()
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: "book.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(TableStyle.panel.opacity(0.12)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("How to play — rules with examples")
                            .font(.system(size: 16 * textScale, weight: .semibold, design: .serif))
                        Text("Drawing, opening with 51, Ta7shi, Jokers, Hand and scoring.")
                            .font(.system(size: 11.5 * textScale))
                            .opacity(0.75)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .opacity(0.6)
                }
                .foregroundStyle(TableStyle.panel)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(SettingsGoldStyle())
            .accessibilityLabel("How to play, rules with examples")
        }
    }

    // MARK: Game

    private var gameSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("GAME")
            SettingsPanel {
                if let onNewMatch {
                    actionRow("Start a new match", detail: "Deal again from the first round; every score goes back to 0.",
                              icon: "arrow.counterclockwise") {
                        confirmingNewMatch = true
                    }
                    // Anchored to its row, so on iPad the dialog's popover points at what was tapped.
                    .confirmationDialog("Start a new match?", isPresented: $confirmingNewMatch, titleVisibility: .visible) {
                        Button("Start a new match", role: .destructive) {
                            playSound(.tap)
                            onNewMatch()
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("The current round and all match scores will be reset.")
                    }
                }
                if onNewMatch != nil && onMainMenu != nil {
                    panelDivider
                }
                if let onMainMenu {
                    actionRow("Back to main menu", detail: "Leave this table for the start screen.", icon: "house.fill") {
                        onMainMenu()
                    }
                }
            }
        }
    }

    private func actionRow(_ title: String, detail: String, icon: String, action: @escaping () -> Void) -> some View {
        Button {
            playSound(.tap)
            action()
        } label: {
            HStack(spacing: 12) {
                rowTitle(title, icon: icon, detail: detail)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(TableStyle.dim)
            }
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsPressStyle())
        .accessibilityLabel(title)
        .accessibilityHint(detail)
    }

    // MARK: About

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("ABOUT")
            SettingsPanel {
                HStack(alignment: .center, spacing: 14) {
                    SettingsSeal(diameter: 46)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("Konkan")
                                .font(.system(size: 20 * textScale, design: .serif))
                                .foregroundStyle(TableStyle.cream)
                            if let version = Self.appVersion {
                                Text("Version \(version)")
                                    .font(.system(size: 10.5 * textScale))
                            }
                        }
                        Text("Iraqi Konkan · 106 cards · open with 51")
                        Text("Runs offline on iPhone, iPad and Mac")
                    }
                    .font(.system(size: 12 * textScale))
                    .foregroundStyle(TableStyle.dim)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 14)
                .accessibilityElement(children: .combine)
                panelDivider
                actionRow("About game", detail: "Meet Taha Sardar, the developer of Konkan.", icon: "info.circle") {
                    showingAbout = true
                }
            }
        }
    }

    private static var appVersion: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    // MARK: Shared pieces

    private func sectionHeader(_ title: String) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .tracking(2)
                .foregroundStyle(TableStyle.gold)
                .fixedSize()
            Rectangle()
                .fill(TableStyle.gold.opacity(0.2))
                .frame(height: 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title.capitalized)
        .accessibilityAddTraits(.isHeader)
    }

    private func subheading(_ title: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 16 * textScale, design: .serif))
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail)
                    .font(.system(size: 12 * textScale))
                    .foregroundStyle(TableStyle.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func rowTitle(_ title: String, icon: String, detail: String?) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(TableStyle.gold)
                .frame(width: 22)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14 * textScale, weight: .semibold))
                    .foregroundStyle(TableStyle.cream)
                if let detail {
                    Text(detail)
                        .font(.system(size: 11.5 * textScale))
                        .foregroundStyle(TableStyle.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.leading)
        }
    }

    /// A title on the left and the switch on the trailing edge, the same on iPhone, iPad and Mac.
    private func toggleRow(_ title: String, icon: String, detail: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 12) {
            rowTitle(title, icon: icon, detail: detail)
                .accessibilityHidden(true)
            Spacer(minLength: 8)
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(TableStyle.gold)
                .accessibilityHint(detail)
        }
        .padding(.vertical, 12)
    }

    private var panelDivider: some View {
        Rectangle()
            .fill(TableStyle.gold.opacity(0.12))
            .frame(height: 1)
    }

    /// Text grows with Dynamic Type, within reason, so the layout keeps its shape.
    private var textScale: CGFloat { min(max(dynamicTypeScale, 0.85), 1.5) }
    private var selectionAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)
    }
}

/// The game and its developer, using the same felt sheet as the rest of the card room.
struct AboutGameView: View {
    var onClose: () -> Void

    var body: some View {
        SheetFrame(title: "About game", subtitle: "Konkan · The Iraqi card room") {
            VStack(alignment: .leading, spacing: 30) {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 14) {
                        SettingsSeal(diameter: 54)
                        VStack(alignment: .leading, spacing: 5) {
                            Text("KONKAN").font(.system(size: 29, design: .serif)).tracking(3)
                            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                                Text("Version \(version)").font(.system(size: 11)).foregroundStyle(TableStyle.dim)
                            }
                        }
                    }
                    Text("Play Iraqi Konkan offline against computer opponents at a table for 2–4 players. Build runs and sets, arrange your hand freely, and open with 51 points.")
                        .font(.system(size: 14)).lineSpacing(5).fixedSize(horizontal: false, vertical: true)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 10)], spacing: 10) {
                        gameFact("person.2", "2–4 players")
                        gameFact("rectangle.stack", "1–8 rounds")
                        gameFact("suit.spade.fill", "Open with 51")
                    }
                    Text("Choose a fixed-round match, a one-round Konkan match, or opposite-seat teams of two. Available on iPhone, iPad and Mac.")
                        .font(.system(size: 12)).foregroundStyle(TableStyle.dim).lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 14) {
                    sectionTitle("THE DEVELOPER")
                    SettingsPanel {
                        VStack(alignment: .leading, spacing: 20) {
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 18) { portrait; developerHeading.fixedSize() }
                                VStack(spacing: 14) { portrait; developerHeading.multilineTextAlignment(.center) }
                                    .frame(maxWidth: .infinity)
                            }
                            Text("Hi! I'm Taha Sardar, a passionate software developer from Kurdistan Region, Iraq. I specialize in building beautiful, high-performance mobile and web applications. With expertise in Flutter, native mobile development, and modern web technologies, I bring ideas to life with clean code and intuitive designs.")
                                .font(.system(size: 13)).lineSpacing(5).fixedSize(horizontal: false, vertical: true)
                            Text("Have a project in mind? I'm available for freelance work and collaborations.")
                                .font(.system(size: 12)).foregroundStyle(TableStyle.gold).lineSpacing(4)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 20)
                    }
                }
                VStack(alignment: .leading, spacing: 14) {
                    sectionTitle("GET IN TOUCH")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 125), spacing: 10)], spacing: 10) {
                        contact("Email", icon: "envelope", address: "mailto:taha@tahasardar.com")
                        contact("Website", icon: "globe", address: "https://www.tahasardar.com")
                        contact("Instagram", icon: "camera", address: "https://www.instagram.com/taha._.sardar/")
                        contact("LinkedIn", icon: "person.crop.square", address: "https://www.linkedin.com/in/taha-sardar-5a70b1392")
                        contact("GitHub", icon: "chevron.left.forwardslash.chevron.right", address: "https://github.com/tahasardar")
                    }
                }
                Text("© 2019–2026 Taha Sardar")
                    .font(.system(size: 11)).foregroundStyle(TableStyle.dim)
                    .frame(maxWidth: .infinity).padding(.top, 3)
            }
            .frame(maxWidth: 640, alignment: .leading).frame(maxWidth: .infinity)
        } close: {
            SoundEffects.shared.play(.tap)
            onClose()
        }
    }

    private var portrait: some View {
        Image("DeveloperPortrait").resizable().scaledToFill()
            .frame(width: 96, height: 96).clipShape(Circle())
            .overlay(Circle().stroke(TableStyle.gold.opacity(0.65), lineWidth: 2))
            .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
            .accessibilityLabel("Taha Sardar, the developer")
    }

    private var developerHeading: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Taha Sardar").font(.system(size: 26, design: .serif))
            Text("Mobile & Web Developer").font(.system(size: 12, weight: .medium)).foregroundStyle(TableStyle.gold)
            Text("Kurdistan Region, Iraq").font(.system(size: 11)).foregroundStyle(TableStyle.dim)
        }
        .accessibilityElement(children: .combine)
    }

    private func sectionTitle(_ title: String) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: 10, weight: .bold)).tracking(2).foregroundStyle(TableStyle.gold)
                .fixedSize().accessibilityAddTraits(.isHeader)
            Rectangle().fill(TableStyle.gold.opacity(0.2)).frame(height: 1)
        }
    }

    private func gameFact(_ icon: String, _ title: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 17)).foregroundStyle(TableStyle.gold)
            Text(title).font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 14)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(TableStyle.gold.opacity(0.15)))
        .accessibilityElement(children: .combine)
    }

    private func contact(_ title: String, icon: String, address: String) -> some View {
        Link(destination: URL(string: address)!) {
            Label(title, systemImage: icon).frame(maxWidth: .infinity, minHeight: 22)
        }
        .buttonStyle(TableButtonStyle())
        .accessibilityHint(title == "Email" ? "Compose an email to Taha Sardar" : "Open Taha Sardar's \(title)")
    }
}

// MARK: - Pieces

/// A rounded dark panel with a faint gold edge, for rows of controls.
private struct SettingsPanel<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.black.opacity(0.16), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(TableStyle.gold.opacity(0.13)))
    }
}

/// One pack's back for any theme, drawn the way ClassicCardView draws the chosen one.
private struct PackBackPreview: View {
    let theme: CardBackTheme
    let redDeck: Bool
    let width: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: width * 0.065)
        ZStack {
            shape.fill(.white)
            back
                .padding(width * 0.018)
                .clipShape(shape)
            shape.strokeBorder(theme.ink(redDeck: redDeck), lineWidth: max(0.75, width * 0.016))
        }
        .frame(width: width, height: width * 1.42)
        .shadow(color: .black.opacity(0.25), radius: 2.5, x: 0, y: 2)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var back: some View {
        if theme.usesPrintedBacks {
            Image(redDeck ? "card_back_red" : "card_back_blue")
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
        } else {
            CardBackPattern(ink: theme.ink(redDeck: redDeck), trim: theme.trim(redDeck: redDeck), width: width, theme: theme, redDeck: redDeck)
        }
    }
}

private struct SettingsCheckmark: View {
    var body: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 17, weight: .semibold))
            .symbolRenderingMode(.palette)
            .foregroundStyle(TableStyle.panel, TableStyle.gold)
            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
            .transition(.scale.combined(with: .opacity))
            .accessibilityHidden(true)
    }
}

private struct SettingsRadioMark: View {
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

/// The gold spade seal.
private struct SettingsSeal: View {
    let diameter: CGFloat

    var body: some View {
        let gold = TableStyle.gold
        ZStack {
            Circle().fill(TableStyle.panel)
            Circle().strokeBorder(gold, lineWidth: max(1, diameter * 0.03))
            Circle().strokeBorder(gold.opacity(0.4), lineWidth: 0.75).padding(diameter * 0.085)
            Image(systemName: "suit.spade.fill")
                .font(.system(size: diameter * 0.44))
                .foregroundStyle(gold)
        }
        .frame(width: diameter, height: diameter)
        .shadow(color: gold.opacity(0.3), radius: diameter * 0.18)
        .accessibilityHidden(true)
    }
}

/// Tiles and rows: a small press without changing their own look.
private struct SettingsPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SettingsPressBody(label: configuration.label, pressed: configuration.isPressed)
    }
}

private struct SettingsPressBody: View {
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

/// The prominent gold button.
private struct SettingsGoldStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SettingsGoldBody(label: configuration.label, pressed: configuration.isPressed)
    }
}

private struct SettingsGoldBody: View {
    let label: ButtonStyleConfiguration.Label
    let pressed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        label
            .background {
                shape.fill(TableStyle.gold)
                    .overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.24), .white.opacity(0)],
                                                       startPoint: .top, endPoint: .center)))
                    .shadow(color: TableStyle.gold.opacity(hovering ? 0.45 : 0.25), radius: hovering ? 14 : 9, y: 3)
            }
            .overlay(shape.strokeBorder(.white.opacity(0.25), lineWidth: 1))
            .contentShape(shape)
            .scaleEffect(pressed && !reduceMotion ? 0.98 : 1)
            .brightness(pressed ? -0.06 : 0)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.14), value: pressed)
            .animation(.easeOut(duration: 0.2), value: hovering)
    }
}

#Preview("Settings") {
    SettingsView(onClose: {}, onShowHelp: {})
        .preferredColorScheme(.dark)
}

#Preview("Settings during a game") {
    SettingsView(onClose: {}, onShowHelp: {}, onNewMatch: {}, onMainMenu: {})
        .preferredColorScheme(.dark)
}
