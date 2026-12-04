import SwiftUI
import KonkanCore

// MARK: - How to play

/// "How to play Konkan": every table rule in plain, friendly words, with worked examples drawn
/// from real cards. Shown as a sheet or a full-screen page from Settings, the start menu and the
/// table's "?" button. `onClose` dismisses it; Escape does the same.
struct RulesHelpView: View {
    var onClose: () -> Void

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Sections whose heading has risen past the reading line. The last of them is the one being read.
    @State private var passed: Set<GuideSection> = [.goal]
    @State private var viewportHeight: CGFloat = 0
    /// Height of the last section and the closing panel, so its heading can still reach the top.
    @State private var closingHeight: CGFloat = 0

    private var current: GuideSection { passed.max() ?? .goal }

    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 820
            ZStack {
                FeltBackground()
                VStack(spacing: 0) {
                    header(compact: !wide)
                    ScrollViewReader { pages in
                        HStack(spacing: 0) {
                            if wide {
                                sidebar(pages)
                                Rectangle().fill(TableStyle.gold.opacity(0.16)).frame(width: 1)
                            }
                            VStack(spacing: 0) {
                                if !wide { chipBar(pages) }
                                guide(pages, compact: !wide)
                            }
                        }
                    }
                }
            }
            .foregroundStyle(TableStyle.cream)
            .environment(\.guideCardWidth, wide ? 42 : 36)
        }
        .frame(idealWidth: 920, idealHeight: 740)
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 540)
        #endif
    }

    // MARK: Chrome

    private func header(compact: Bool) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text("How to play Konkan")
                    .font(GuideFont.title)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 8) {
                    Text("♣ ♦ ♠ ♥").font(GuideFont.small).tracking(2)
                        .foregroundStyle(TableStyle.gold.opacity(0.8))
                        .accessibilityHidden(true)
                    Text("Iraqi Konkan · your table’s rules").font(GuideFont.small).foregroundStyle(TableStyle.dim)
                }
            }
            Spacer(minLength: 8)
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(TableStyle.dim)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Close")
            .help("Close the guide (Esc)")
        }
        .padding(.leading, compact ? 16 : 28)
        .padding(.trailing, compact ? 8 : 18)
        .padding(.vertical, compact ? 10 : 16)
        .background(Color.black.opacity(0.15))
        .overlay(alignment: .bottom) { Rectangle().fill(TableStyle.gold.opacity(0.2)).frame(height: 1) }
    }

    /// Phones and narrow windows: a strip of section chips under the title.
    private func chipBar(_ pages: ScrollViewProxy) -> some View {
        ScrollViewReader { chips in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(GuideSection.allCases) { section in
                        let active = section == current
                        Button { go(to: section, pages) } label: {
                            HStack(spacing: 6) {
                                Text(section.number)
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(active ? GuideColor.ink : TableStyle.gold)
                                Text(section.shortTitle).font(GuideFont.chip)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .foregroundStyle(active ? GuideColor.ink : TableStyle.cream)
                            .background(active ? TableStyle.gold : Color.white.opacity(0.07), in: Capsule())
                            .overlay(Capsule().stroke(TableStyle.gold.opacity(active ? 0 : 0.24)))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .id(Self.chipID(section))
                        .accessibilityLabel("Section \(section.rawValue): \(section.title)")
                        .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
            .onChange(of: current) { _, section in
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
                    chips.scrollTo(Self.chipID(section), anchor: .center)
                }
            }
        }
        .background(Color.black.opacity(0.1))
        .overlay(alignment: .bottom) { Rectangle().fill(TableStyle.gold.opacity(0.12)).frame(height: 1) }
    }

    /// Wide windows: a contents list down the left side.
    private func sidebar(_ pages: ScrollViewProxy) -> some View {
        ScrollViewReader { side in
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    Text("CONTENTS").font(GuideFont.label).tracking(2).foregroundStyle(TableStyle.gold)
                        .padding(.horizontal, 10).padding(.bottom, 8)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(GuideSection.allCases) { section in
                        let active = section == current
                        Button { go(to: section, pages) } label: {
                            HStack(spacing: 10) {
                                Text(section.number)
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(active ? TableStyle.gold : TableStyle.dim.opacity(0.8))
                                Text(section.title).font(GuideFont.chip)
                                    .foregroundStyle(active ? TableStyle.cream : TableStyle.cream.opacity(0.75))
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(active ? TableStyle.gold.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(alignment: .leading) {
                                Capsule().fill(TableStyle.gold).frame(width: 3, height: 16).opacity(active ? 1 : 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(Self.sideID(section))
                        .help(section.title)
                        .accessibilityLabel("Section \(section.rawValue): \(section.title)")
                        .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 20)
            }
            .onChange(of: current) { _, section in
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { side.scrollTo(Self.sideID(section)) }
            }
        }
        .frame(width: 240)
        .background(Color.black.opacity(0.1))
    }

    private static func chipID(_ section: GuideSection) -> String { "chip-\(section.rawValue)" }
    private static func sideID(_ section: GuideSection) -> String { "side-\(section.rawValue)" }

    private func go(to section: GuideSection, _ pages: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.45)) {
            pages.scrollTo(section, anchor: .top)
        }
    }

    // MARK: Pages

    private func guide(_ pages: ScrollViewProxy, compact: Bool) -> some View {
        let spacing: CGFloat = compact ? 44 : 56
        let bottomPadding: CGFloat = 28
        // Scrolled to the very end, the last heading sits this far below the reading line (12 points
        // of margin included). A spacer makes up the difference, so its index entry can light up too.
        let shortfall = viewportHeight - bottomPadding - closingHeight - (guideReadingLine - 12)
        return ScrollView {
            VStack(alignment: .leading, spacing: spacing) {
                ForEach(GuideSection.allCases.dropLast()) { section in
                    sectionBlock(section)
                }
                VStack(alignment: .leading, spacing: spacing) {
                    sectionBlock(.controls)
                    footer(pages)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { closingHeight = $0 }
                if shortfall > 0 {
                    // The stack's spacing above the spacer counts toward the room it makes.
                    Color.clear.frame(height: max(0, shortfall - spacing)).accessibilityHidden(true)
                }
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(.horizontal, compact ? 16 : 34)
            .padding(.top, compact ? 20 : 30)
            .padding(.bottom, bottomPadding)
            .frame(maxWidth: .infinity)
        }
        .coordinateSpace(.named(guideScrollSpace))
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewportHeight = $0 }
    }

    private func sectionBlock(_ section: GuideSection) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            SectionHeading(section: section)
            sectionContent(section)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .id(section)
        .onGeometryChange(for: Bool.self) { geometry in
            geometry.frame(in: .named(guideScrollSpace)).minY <= guideReadingLine
        } action: { isPast in
            if isPast { passed.insert(section) } else if section != .goal { passed.remove(section) }
        }
    }

    @ViewBuilder
    private func sectionContent(_ section: GuideSection) -> some View {
        switch section {
        case .goal: GoalSection()
        case .deal: DealSection()
        case .turn: TurnSection()
        case .melds: MeldsSection()
        case .points: PointsSection()
        case .hand: HoldingSection()
        case .opening: OpeningSection()
        case .ta7shi: Ta7shiSection()
        case .joker: JokerSection()
        case .discard: DiscardSection()
        case .finishing: FinishingSection()
        case .scoring: ScoringSection()
        case .match: MatchSection()
        case .levels: LevelsSection()
        case .controls: ControlsSection()
        }
    }

    private func footer(_ pages: ScrollViewProxy) -> some View {
        VStack(spacing: 14) {
            CardFan(specs: ["A♠", "A♥", "A♣", "A♦"], width: 40, spread: 9)
            Text("That’s the whole game. Good luck at the table!")
                .font(GuideFont.lead)
                .multilineTextAlignment(.center)
            Text("Lowest score wins · open with 51 · watch out for a Hand")
                .font(GuideFont.small).foregroundStyle(TableStyle.dim)
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button { go(to: .goal, pages) } label: { Label("Back to top", systemImage: "arrow.up") }
                    .buttonStyle(TableButtonStyle())
                Button(action: onClose) { Text("Close guide").fontWeight(.semibold) }
                    .buttonStyle(TableButtonStyle(prominent: true))
            }
            .padding(.top, 4)
        }
        .padding(.vertical, 28).padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(TableStyle.gold.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [4, 7])))
    }
}

// MARK: - Sections

private enum GuideSection: Int, CaseIterable, Identifiable, Comparable {
    case goal = 1, deal, turn, melds, points, hand, opening, ta7shi, joker, discard, finishing, scoring, match, levels, controls

    var id: Int { rawValue }
    var number: String { rawValue < 10 ? "0\(rawValue)" : "\(rawValue)" }

    var title: String {
        switch self {
        case .goal: "The goal"
        case .deal: "Cards and the deal"
        case .turn: "Your turn"
        case .melds: "Runs and sets"
        case .points: "Card points"
        case .hand: "Holding your hand"
        case .opening: "Opening with 51"
        case .ta7shi: "Ta7shi: adding to the table"
        case .joker: "The Joker"
        case .discard: "Taking the discard"
        case .finishing: "Finishing: Win or Hand"
        case .scoring: "Scoring"
        case .match: "Rounds and teams"
        case .levels: "Computer levels"
        case .controls: "Controls and shortcuts"
        }
    }

    var shortTitle: String {
        switch self {
        case .goal: "Goal"
        case .deal: "Cards"
        case .turn: "Your turn"
        case .melds: "Runs & sets"
        case .points: "Points"
        case .hand: "Your hand"
        case .opening: "Open with 51"
        case .ta7shi: "Ta7shi"
        case .joker: "Joker"
        case .discard: "Discard pile"
        case .finishing: "Finishing"
        case .scoring: "Scoring"
        case .match: "Match"
        case .levels: "Levels"
        case .controls: "Controls"
        }
    }

    static func < (lhs: GuideSection, rhs: GuideSection) -> Bool { lhs.rawValue < rhs.rawValue }
}

private struct GoalSection: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HeroPanel()
            Para("Konkan is the rummy game of Iraqi and Kurdish card tables. Collect your cards into **runs** and **sets**, lay them on the table, and be the first to **empty your hand**. Everyone else collects penalty points. A lower total gives you the strongest position going into the final round.")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
                FactTile(value: "2–4", label: "Players", spoken: "2 to 4 players")
                FactTile(value: "106", label: "Cards", spoken: "106 cards")
                FactTile(value: "14", label: "Cards each", spoken: "14 cards each")
                FactTile(value: "51", label: "To open", spoken: "51 points to open")
                FactTile(value: "8", label: "Default rounds", spoken: "Eight rounds by default; choose one to eight")
            }
        }
    }
}

private struct DealSection: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Worded for every card-back theme: only the classic backs are red and blue.
            Para("Konkan is played with **two full packs and two Jokers: 106 cards**. The two packs have different backs (red and blue on the classic cards), so every card exists twice: there are two K♥ and two 7♣. The two packs remain identifiable by their card backs.")
            Showcase(pieces: [
                .cards(["BK", "BK"], label: "Two packs"),
                .cards(["K♥", "K♥"], label: "Every card twice"),
                .cards(["JK", "JK"], label: "Two Jokers"),
            ], spoken: "The backs of the two packs; two Kings of hearts, one from each pack; and the two Jokers.")
            VStack(alignment: .leading, spacing: 10) {
                Bullet("**2 to 4 players**: you and one to three computer opponents.")
                Bullet("Everyone gets **14 cards**. The player who starts the round gets **15** and begins by throwing one onto the discard pile: no drawing and no melding on that first move.")
                Bullet("The deck is shuffled and dealt like at a real table: **three cards at a time**, or **two at a time in Final Konkan and one-round Konkan**, until everyone has 14; the starter takes a 15th.")
                Bullet("The rest of the cards wait face down in the middle: the **stock**.")
                Bullet("Play passes to the **right**: the next player sits on your right.")
                Bullet("The **winner** of a round starts the next one, with 15 cards.")
                Bullet("When the stock runs out, the discard pile, all but its top card, is shuffled into a new stock.")
            }
        }
    }
}

private struct TurnSection: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Para("Players take turns, and every turn has the same three steps:")
            StepStrip()
            Callout(symbol: "timer", title: "Your player timer",
                    text: "Choose **15 seconds, 30 seconds or 1 minute** when creating a game. Each player gets that time to draw, then a fresh timer to meld and discard. If time runs out, the game draws from the stock or discards one legal card for you. Incomplete staged moves return to your hand; an unusable discard pickup is put back and replaced from the stock. The timer starts after the deal.")
            Callout(symbol: "flag.checkered", title: "The starter’s first move",
                    text: "With 15 cards, the starter skips drawing and melding: just throw one card onto the discard pile, and play moves on.")
        }
    }
}

private struct MeldsSection: View {
    private var runs: [Example] {
        [
            .ok(["A♣", "2♣", "3♣"], "Ace low: A-2-3", points: 15),
            .ok(["Q♥", "K♥", "A♥"], "Ace high: Q-K-A", points: 30),
            .no(["K♥", "A♥", "2♥"], "Never K-A-2: a run can’t turn the corner"),
            .ok(["9♦", "10♦", "J♦", "Q♦", "K♦"], "As long as you like", points: 49),
            .no(["5♠", "6♥", "7♠"], "Mixed suits"),
            .no(["9♥", "10♥", "Q♥"], "A gap: the J♥ is missing"),
            .ok(["A♠", "2♠", "3♠", "4♠", "5♠", "6♠", "7♠", "8♠", "9♠", "10♠", "J♠", "Q♠", "K♠", "A♠"], "Ace to Ace: the longest run, 14 cards", points: 104),
        ]
    }
    private var sets: [Example] {
        [
            .ok(["7♦", "7♣", "7♠"], "Three of a kind, three suits", points: 21),
            .ok(["K♠", "K♥", "K♦", "K♣"], "All four suits: a complete set", points: 40),
            .no(["7♦", "7♦", "7♣"], "Same suit twice, even from two packs"),
            .no(["J♥", "J♦"], "Only two cards"),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Para("A **meld** is a group of three or more cards that belong together. There are two kinds.")
            SubHeading("Runs")
            Para("Three or more cards of **one suit, in order**. The Ace can go low (A-2-3) or high (Q-K-A), but never in the middle: a run can’t turn the corner from King to Two. The longest run goes from Ace to Ace: 14 cards.")
            ExampleList(examples: runs)
            SubHeading("Sets")
            Para("Three or four cards of **the same rank**, each in a **different suit**. With two packs you can hold two identical cards, but never in the same set.")
            ExampleList(examples: sets)
            Callout(symbol: "star.fill", title: "Up to two Jokers",
                    text: "A Joker can fill any place in a run or a set, with at most **two Jokers in one meld**. More about Jokers in section 9.")
        }
    }
}

private struct PointsSection: View {
    private var sums: [Example] {
        [
            .ok(["A♣", "2♣", "3♣"], "10 + 2 + 3: the Ace is 10, even when low", points: 15),
            .ok(["Q♠", "K♠", "A♠"], "10 + 10 + 10", points: 30),
            .ok(["5♦", "JK=6♦", "7♦"], "5 + 6 + 7: the Joker counts as the 6♦", points: 18),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Para("Card points are used in two ways: to reach **51** when you open, and as **penalties** for the cards still in your hand when someone else finishes.")
            PointsTable()
            ExampleList(examples: sums)
        }
    }
}

private struct HoldingSection: View {
    private var basics: [Example] {
        [
            Example(.valid, [.cards(["A♣", "2♣", "3♣"], style: .ready, points: 15)], "Side by side, in order: it counts", points: 15),
            Example(.valid, [.cards(["3♣", "2♣", "A♣"], style: .ready, points: 15)], "High to low counts too", points: 15),
            Example(.invalid, [.cards(["2♣", "A♣", "3♣"])], "Held like this, it doesn’t: not in order"),
            Example(.valid, [.cards(["Q♣", "Q♠", "Q♥"], style: .ready, points: 30)], "A set’s cards can be in any order", points: 30),
            Example(.invalid, [.cards(["7♦", "7♣", "5♥", "7♠"])], "The 5♥ splits the 7s: no meld"),
        ]
    }
    private var jokers: [Example] {
        [
            Example(.valid, [.cards(["8♦", "8♠", "JK"], style: .ready, points: 24), .cards(["9♣", "9♥"])],
                    "The Joker joins the 8s on its left", points: 24),
            Example(.valid, [.cards(["8♦", "8♠"]), .cards(["9♣", "9♥", "JK"], style: .ready, points: 27)],
                    "Put it after the 9s to give it to them", points: 27),
        ]
    }
    private var groups: [Example] {
        [
            Example(.valid, [.cards(["7♠", "8♠", "9♠", "10♠", "J♠*"], style: .ready, points: 44)],
                    "J♠ beside your grouped 7♠–10♠ extends it", points: 44),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Para("The game reads your hand **from left to right**, just as you hold real cards. A meld only counts when its cards **sit right next to each other**: then it gets a **green box** with its points. Drag cards side by side to build your melds.")
            ExampleList(examples: basics)
            SubHeading("A Joker between two groups")
            Para("A Joker held between two groups it could complete **joins the group before it**, on its left. Move it to the other side to give it to the other group.")
            ExampleList(examples: jokers)
            SubHeading("Your own groups")
            Para("When the cards you gather with **Group & front** make a meld, they stay together: the game never splits them up to make a different meld. But the **next card in sequence**, placed right beside a grouped run, still joins it.")
            ExampleList(examples: groups)
            Note("Pairs and loose cards are fine to keep in your hand. They just don’t count yet. Konkan contracts keep all new melds private until the full finish; see the match section.")
        }
    }
}

private struct OpeningSection: View {
    private var examples: [Example] {
        [
            Example(.valid, [.cards(["Q♥", "K♥", "A♥"], points: 30), .cards(["7♦", "7♣", "7♠"], points: 21, lead: "plus"), .total("51")],
                    "30 + 21 = 51: you’re open!"),
            Example(.valid, [.cards(["5♠", "6♠", "JK=7♠", "8♠"], points: 26), .cards(["J♦", "J♣", "J♥"], points: 30, lead: "plus"), .total("56")],
                    "The Joker counts as the 7♠: 56, open"),
            Example(.invalid, [.cards(["A♣", "2♣", "3♣"], points: 15), .cards(["9♦", "9♣", "9♠"], points: 27, lead: "plus"), .total("42")],
                    "Only 42: not enough to open yet"),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Para("Your first lay-down is called **opening**. In that one turn, the **new melds you lay must add up to at least 51 points**. Lay as many melds as you need: their points add together.")
            ExampleList(examples: examples)
            VStack(alignment: .leading, spacing: 10) {
                Bullet("Until you open, you can’t add cards to melds on the table or take a Joker.")
                Bullet("Once you’re open, any new meld is fine, however small, and you can add to every meld on the table.")
                Bullet("Melds you lay wait on the table until you discard, and ↩ takes them back. The turn can’t end below 51.")
                Bullet("The points shown beside your hand are only a guide: nothing goes down until you tap **Meld** or **Meld all**.")
            }
        }
    }
}

private struct Ta7shiSection: View {
    private var adding: [Example] {
        [
            Example(.valid, [.cards(["5♠", "6♠", "7♠"], style: .table, label: "On the table"), .cards(["8♠*"], label: "Yours", lead: "plus")],
                    "8♠ joins the end of the run"),
            Example(.valid, [.cards(["4♠*"], label: "Yours"), .cards(["5♠", "6♠", "7♠"], style: .table, label: "On the table", lead: "plus")],
                    "…or 4♠ joins the front"),
            Example(.invalid, [.cards(["Q♥", "K♥", "A♥"], style: .table, label: "On the table"), .cards(["2♥*"], label: "Yours", lead: "plus")],
                    "Nothing can follow a high Ace"),
            Example(.invalid, [.cards(["9♠", "9♥", "9♦"], style: .table, label: "On the table"), .cards(["9♦*"], label: "Yours", lead: "plus")],
                    "A set can’t take the same suit twice"),
        ]
    }
    private var completing: [Example] {
        [
            Example(.valid, [.cards(["9♠", "9♥", "9♦"], style: .table, label: "On the table"), .cards(["9♣*"], label: "Yours", lead: "plus"),
                             .cards(["9♠", "9♥", "9♦", "9♣"], style: .pile, label: "Discard pile", lead: "arrow.right")],
                    "The fourth 9 completes it: all four go to the discard pile"),
            Example(.valid, [.cards(["K♠", "K♥", "K♦", "K♣"], label: "Laid at once"),
                             .cards(["K♠", "K♥", "K♦", "K♣"], style: .pile, label: "Discard pile", lead: "arrow.right")],
                    "Four at once go straight to the pile, and still count 40 toward your 51", points: 40),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Para("Once you have opened, on your turn you may add cards from your hand to **any meld on the table**, yours or an opponent’s. This is called **Ta7shi**. A run grows at either end; a set grows to four cards.")
            ExampleList(examples: adding)
            Callout(symbol: "tray.and.arrow.down", title: "A complete set leaves the table",
                    text: "When a set gets its **fourth card**, by Ta7shi or because you lay all four at once, the whole set, a Joker too, goes into the **discard pile**. A run keeps growing until it goes **from Ace to Ace** (A 2 … K A, 14 cards): then nothing more fits, and all 14 cards go into the discard pile too.")
            ExampleList(examples: completing)
            Note("A Konkan contract’s finishing melds stay face up on the table, including complete four-card sets; only the final spare card is discarded.")
            Bullet("Ta7shi in your finishing turn makes the finish a **Win**, never a **Hand** (section 11).")
        }
    }
}

private struct JokerSection: View {
    private var basics: [Example] {
        [
            .ok(["5♦", "JK=6♦", "7♦"], "In a run it fills the gap: here the 6♦", points: 18),
            .ok(["8♣", "8♥", "JK=8♠"], "In a set you choose its suit: here the 8♠", points: 24),
            .ok(["JK=5♣", "6♣", "JK=7♣"], "Two Jokers: the most one meld can hold", points: 18),
        ]
    }
    private var taking: [Example] {
        [
            Example(.valid, [.cards(["8♣", "8♥", "JK=8♠"], style: .table, label: "On the table"), .cards(["8♠*"], label: "The exact card", lead: "plus"),
                             .cards(["JK"], label: "Now yours", lead: "arrow.right")],
                    "Lay the exact 8♠ and take the Joker"),
            Example(.valid, [.cards(["Q♣", "K♣", "JK=A♣"], style: .table, label: "New meld")],
                    "Play it in a new meld if you want", points: 30),
            Example(.valid, [.cards(["JK"], label: "Kept in hand")],
                    "Or keep the taken Joker for a later turn"),
            Example(.valid, [.cards(["8♣", "8♥", "JK=8♠"], style: .table, label: "On the table"), .cards(["8♦*"], label: "Another suit", lead: "plus"),
                             .cards(["8♣", "8♥", "JK", "8♦"], style: .pile, label: "Discard pile", lead: "arrow.right")],
                    "Any other suit completes the set: all four, the Joker too, go to the pile"),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Para("A Joker can stand in for **any card** in a run or a set, with at most **two Jokers in one meld**. In a meld it’s worth the card it stands for. Caught in your hand when someone finishes, it costs only **2**.")
            ExampleList(examples: basics)
            SubHeading("Choosing a set Joker’s suit")
            Para("When you lay a set with a Joker, the game asks which card your Joker stands for. Choose with care: that exact card is the one that can take the Joker later.")
            SubHeading("Taking a Joker")
            Para("Whoever lays **the exact card a Joker stands for** on its meld takes the Joker into their hand. Once open, **you may keep the Joker for later or play it now**; you do not have to meld it again that turn. You need to be open to take it. It works in runs too: the Joker in 5♦ Joker 7♦ goes to whoever lays the 6♦.")
            ExampleList(examples: taking)
        }
    }
}

private struct DiscardSection: View {
    private var examples: [Example] {
        [
            Example(.valid, [.cards(["Q♥"], style: .pile, label: "Discard pile"), .cards(["4♣", "9♦", "Q♥*"], label: "Your hand", lead: "arrow.right")],
                    "Take it and keep it for later"),
            Example(.invalid, [.cards(["Q♥*"], label: "Just taken"), .cards(["Q♥"], style: .pile, label: "Discard pile", lead: "arrow.uturn.left")],
                    "Throwing that same card straight back"),
            Example(.valid, [.cards(["Q♥*", "K♥", "A♥"], points: 30), .cards(["7♦", "7♣", "7♠"], points: 21, lead: "plus"), .total("51")],
                    "Not open yet? Then open this same turn"),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Para("Instead of drawing from the stock, you may take the **top card of the discard pile**. It’s yours to **keep in your hand**: you don’t have to meld it straight away.")
            ExampleList(examples: examples)
            VStack(alignment: .leading, spacing: 10) {
                Bullet("You can’t throw the card you just took straight back in the same turn.")
                Bullet("**Not open yet?** Taking the discard means you must open (51 points) that same turn, with the card you took or with other cards.")
                Bullet("A card drawn from the face-down stock can’t be put back.")
            }
            Callout(symbol: "arrow.uturn.left.square", title: "Put back",
                    text: "Took the discard but can’t open? Tap **Put back** (key **B**): the card goes back on the pile, anything you laid returns to your hand, and you draw from the stock instead.")
        }
    }
}

private struct FinishingSection: View {
    private var examples: [Example] {
        [
            Example(.valid, [
                .cards(["A♣", "2♣", "3♣", "4♣"], style: .table), .cards(["7♦", "7♣", "7♠"], style: .table),
                .cards(["Q♥", "K♥", "A♥"], style: .table), .cards(["9♠", "10♠", "J♠", "Q♠"], style: .table),
                .cards(["5♥"], label: "Last card", lead: "arrow.right"),
            ], "A Hand: all 14 in one move, no meld before, no Ta7shi", tag: "Hand", verdictWords: "A Hand"),
            Example(.invalid, [
                .cards(["A♣", "2♣", "3♣", "4♣"], style: .table), .cards(["7♦", "7♣", "7♠"], style: .table),
                .cards(["Q♥", "K♥", "A♥"], style: .table), .cards(["9♠", "10♠", "J♠"], style: .table),
                .cards(["5♠", "6♠", "7♠", "8♠*"], style: .table, label: "Ta7shi"),
                .cards(["5♥"], label: "Last card", lead: "arrow.right"),
            ], "Not a Hand: one card went onto a table meld (Ta7shi), so it’s a Win", tag: "Win", verdictWords: "Not a Hand"),
            Example(.invalid, [.cards(["Q♥", "K♥", "A♥"], label: "Your last cards")],
                    "Melding all of them leaves nothing to throw"),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Para("To finish, lay down your cards until **one is left**, then throw that last card onto the discard pile. Your hand is empty: you win the round! You always need that final discard, so you can’t meld your very last card.")
            FinishKinds()
            Callout(symbol: "hand.raised.fill", title: "A Hand never uses Ta7shi",
                    text: "Adding even one card to a meld, or taking a Joker with its card, makes the finish a normal **Win**. Only a Hand doubles what unopened players pay: **200** instead of 100.")
            ExampleList(examples: examples)
            Para("For a normal win, **play your own melds and Ta7shi**, then discard your last card. There is no Win shortcut or finish hint. A **Hand** button appears only for a true Konkan: all 14 cards are in new green-boxed melds, one card is left to discard, and you have not laid any cards earlier in the round or turn. It plays that all-at-once Hand step by step.")
        }
    }
}

private struct ScoringSection: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Para("Konkan counts **penalty points**: the lower your total, the better. When a round ends, each player pays:")
            ScoreRules()
            SubHeading("Worked example: after a Hand")
            Para("You finish with a **Hand**. Narin had opened and still holds three cards; Dara never opened.")
            ScoreExample()
            Note("After a normal Win, Dara would pay 100 instead, and Narin still 16.")
        }
    }
}

private struct MatchSection: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Para("A round match lasts **8 rounds by default**; choose **1 to 8** before dealing. Everyone stays at the table for the entire match. Penalty totals carry forward. The winner of each round starts the next.")
            SubHeading("The last two rounds")
            Para("The special rounds follow the chosen length: with five rounds, **round 4 is Extra Konkan and round 5 is Final Konkan**. With eight, they are rounds 7 and 8. A one-round points match is a **normal round**, dealt **three at a time**, and its winner wins the match.")
            Callout(symbol: "hand.raised.fill", title: "Extra Konkan",
                    text: "Players or teams above the lowest total may **declare Konkan before drawing**, while still unopened and before laying any cards. Declaring is binding and permits at most **3 discard pickups across that round**. The leading side keeps playing points.")
            Callout(symbol: "crown.fill", title: "Final Konkan",
                    text: "The lowest-scoring player or team is **guaranteed** and may play normally. A side up to **100 points behind** may play points or declare Konkan with no pickup limit. A side **more than 100 behind must play Konkan**. Any Konkan finish wins the match outright. If the guaranteed side finishes, it wins too.")
            MatchBoard()
            Para("When another side finishes on points, compare the guaranteed side’s **actual remaining card points** with the challenger’s gap **at the start of the final round**. If the remaining points are **at least the gap**, the challenger wins; otherwise the guaranteed side wins. This comparison uses real card values, even if the guaranteed player never opened, rather than a flat 100-point penalty.")
            Note("If lowest totals tie, the first side in seating order is the guaranteed side.")
            SubHeading("Playing Konkan")
            Para("Keep new melds in your hand until the **complete Konkan finish**. Arrange **10 cards in valid new melds, plus a separate 4-card meld**, then discard the last card. You may use **one early Ta7shi card** on an existing table meld; after that, the finish is **10 plus a separate 3-card meld**, then discard. A Joker swap cannot be that early Ta7shi. Your new melds must still reach 51.")
            Note("The Hand / Finish Konkan button reads only adjacent green-boxed groups. A continuous run can split at an end to make the required separate three- or four-card meld.")
            SubHeading("Separate one-round Konkan")
            Para("Choose **One-round Konkan** for a separate one-round game where **everyone must finish Konkan**. It is not a one-round points match and has no guaranteed points player.")
            SubHeading("Opposite-seat teams")
            Para("Choose **2v2 teams** for four players: **You + Dara** against **Narin + Roj**, partners opposite each other. Partners keep separate private hands and share a match score. Either partner finishing wins the round for both; the partner’s remaining cards contribute **zero** to that round’s penalties. Final-round roles and gaps use the shared side totals, and the guaranteed side’s remaining cards are counted across both partners.")
            Bullet("When both losing partners are closed, their team pays **100 total** after a normal win, or **200 total** after a Hand — never that amount twice.")
            Bullet("When only one losing partner is open, add the opened player’s remaining card points to the closed partner’s penalty. For example, **20 + 100 = 120** team points after a normal win.")
        }
    }
}

private struct LevelsSection: View {
    private var speeds: String {
        let titles = ComputerSpeed.allCases.map(\.title)
        guard let last = titles.last, titles.count > 1 else { return titles.joined() }
        return titles.dropLast().joined(separator: ", ") + " or " + last
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Para("Choose how strongly your computer opponents play. Every level follows exactly the same rules as you: only the skill changes.")
            LevelsList()
            Para("**Computer speed** (\(speeds)) sets how long the computer pauses between its moves, so you can follow every step.")
        }
    }
}

private struct ControlsSection: View {
    private var pointer: [ControlItem] {
        [
            ControlItem(symbol: "rectangle.portrait.on.rectangle.portrait", title: "Tap or click the stock or the discard pile",
                        text: "Draws its top card to start your turn."),
            ControlItem(symbol: "hand.tap", title: "Tap or click a card", text: "Selects it; tap again to deselect. Select several cards to meld them together."),
            ControlItem(symbol: "hand.draw", title: "Drag within your hand", text: "Moves a card to any place, even between turns. Select several first to move them together."),
            ControlItem(symbol: "rectangle.stack.badge.plus", title: "Drag onto a table meld", text: "Adds the card to that meld (Ta7shi)."),
            ControlItem(symbol: "tray.and.arrow.down", title: "Drag onto the discard pile", text: "Discards it. A double-click or double-tap on the card does the same."),
        ]
    }
    private var buttons: [ControlItem] {
        [
            ControlItem(symbol: "rectangle.stack.badge.plus", title: "Meld", text: "Lays the selected cards on the table."),
            ControlItem(symbol: "square.stack.3d.up.fill", title: "Meld all", text: "Lays every green-boxed group at once. Each group’s chip also has its own Meld button."),
            ControlItem(symbol: "tray.and.arrow.down", title: "Discard", text: "Throws the one selected card onto the discard pile and ends your turn."),
            ControlItem(symbol: "rectangle.3.group", title: "Group & front", text: "Moves the selected cards to the front of your hand, in the order you picked them."),
            ControlItem(symbol: "arrow.left.arrow.right", title: "Switch", text: "Swaps the places of the two selected cards, then clears selection. Successful card actions and reordering also clear selection."),
            ControlItem(symbol: "xmark.circle", title: "Clear", text: "Deselects every card."),
            ControlItem(symbol: "arrow.uturn.left.square", title: "Put back", text: "Returns the card you took from the discard pile; once it lands, a card is drawn from the stock for you (the same card can’t be taken again)."),
            ControlItem(symbol: "arrow.uturn.backward", title: "↩ Undo", text: "Takes back the cards you laid this turn, until you discard."),
            ControlItem(symbol: "hand.tap", title: "Tap a table meld", text: "Adds your selected cards to it (Ta7shi). A meld that can take them lights up gold. Its exact card takes a Joker."),
            ControlItem(symbol: "hand.draw", title: "Drag a card", text: "The card itself follows your finger: let go in your hand to move it, on a meld to add it, or on the discard pile to throw it."),
            ControlItem(symbol: "crown.fill", title: "Hand / Konkan", text: "Only for an all-at-once Konkan: 14 cards in new boxed melds and one final discard, before you have laid any cards. Normal wins require playing the cards yourself."),
        ]
    }
    private var keys: [KeyItem] {
        [
            KeyItem(key: "D", text: "Draw from the stock"),
            KeyItem(key: "F", text: "Take the top card of the discard pile"),
            KeyItem(key: "S", text: "Switch the two selected cards"),
            KeyItem(key: "G", text: "Group the selected cards at the front, in the order you picked them"),
            KeyItem(key: "M", text: "Meld the selected cards, or every ready group"),
            KeyItem(key: "B", text: "Put back the card you took from the discard pile"),
            KeyItem(key: "esc", text: "Close this guide"),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SubHeading("Touch and mouse")
            RowsPanel(items: pointer) { ControlRow(item: $0) }
            SubHeading("Buttons")
            RowsPanel(items: buttons) { ControlRow(item: $0) }
            SubHeading("Keyboard")
            RowsPanel(items: keys) { KeyRow(item: $0) }
            Note("Letter keys work on their own, with no modifier. A key does nothing when its move isn’t available.")
        }
    }
}

// MARK: - Section furniture

private struct SectionHeading: View {
    let section: GuideSection
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Text(section.number)
                    .font(.system(size: 13, weight: .semibold, design: .serif)).monospacedDigit()
                    .foregroundStyle(TableStyle.gold)
                    .frame(width: 34, height: 34)
                    .overlay(Circle().stroke(TableStyle.gold.opacity(0.55), lineWidth: 1))
                Text(section.title)
                    .font(GuideFont.heading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Rectangle()
                .fill(LinearGradient(colors: [TableStyle.gold.opacity(0.4), TableStyle.gold.opacity(0)], startPoint: .leading, endPoint: .trailing))
                .frame(height: 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Section \(section.rawValue): \(section.title)")
        .accessibilityAddTraits(.isHeader)
    }
}

private struct SubHeading: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(GuideFont.label).tracking(2)
            .foregroundStyle(TableStyle.gold)
            .padding(.top, 6)
            // Spoken in normal case: VoiceOver can spell out short capitalised words.
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A paragraph of guide prose; **bold** marks the words that matter.
private struct Para: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }
    var body: some View {
        Text(text)
            .font(GuideFont.body)
            .foregroundStyle(TableStyle.cream.opacity(0.92))
            .lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A quieter aside.
private struct Note: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }
    var body: some View {
        Text(text)
            .font(GuideFont.small)
            .foregroundStyle(TableStyle.dim)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Bullet: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("♦").font(GuideFont.small).foregroundStyle(TableStyle.gold).accessibilityHidden(true)
            Text(text)
                .font(GuideFont.body)
                .foregroundStyle(TableStyle.cream.opacity(0.92))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A highlighted rule worth remembering.
private struct Callout: View {
    let symbol: String
    let title: String
    let text: LocalizedStringKey
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(TableStyle.gold)
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(GuideFont.subheading).foregroundStyle(TableStyle.gold)
                Text(text)
                    .font(GuideFont.caption)
                    .foregroundStyle(TableStyle.cream.opacity(0.9))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(TableStyle.gold.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
        .overlay(alignment: .leading) {
            UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 12).fill(TableStyle.gold.opacity(0.7)).frame(width: 3)
        }
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(TableStyle.gold.opacity(0.2)))
        .accessibilityElement(children: .combine)
    }
}

/// A dark rounded panel on the felt.
private struct Panel<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.black.opacity(0.16), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(TableStyle.gold.opacity(0.13)))
    }
}

/// A panel of rows separated by fine gold rules.
private struct RowsPanel<Item, Row: View>: View {
    let items: [Item]
    @ViewBuilder let row: (Item) -> Row
    var body: some View {
        Panel {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                if index > 0 { GuideDivider() }
                row(item)
            }
        }
    }
}

private struct GuideDivider: View {
    var body: some View { Divider().overlay(TableStyle.gold.opacity(0.1)) }
}

private struct HeroPanel: View {
    @Environment(\.guideCardWidth) private var width
    var body: some View {
        VStack(spacing: 16) {
            CardFan(specs: ["5♠", "6♠", "7♠", "JK", "K♥", "K♣", "K♦"], width: width + 8)
            VStack(spacing: 6) {
                Text("Make runs and sets. Empty your hand first.")
                    .font(GuideFont.lead)
                    .multilineTextAlignment(.center)
                Text("A rummy game for 2 to 4 players")
                    .font(GuideFont.small).foregroundStyle(TableStyle.dim)
            }
        }
        .padding(.vertical, 22).padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .background(RadialGradient(colors: [TableStyle.gold.opacity(0.13), .clear], center: .top, startRadius: 0, endRadius: 280),
                    in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(TableStyle.gold.opacity(0.16)))
        .accessibilityElement(children: .combine)
    }
}

private struct FactTile: View {
    let value: String
    let label: String
    /// The tile in words, e.g. "2 to 4 players".
    let spoken: String
    var body: some View {
        VStack(spacing: 4) {
            Text(value).font(GuideFont.number).foregroundStyle(TableStyle.gold).monospacedDigit()
            Text(label.uppercased()).font(GuideFont.tag).tracking(1.4).foregroundStyle(TableStyle.dim)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 8).padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.16), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(TableStyle.gold.opacity(0.14)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }
}

private struct StepStrip: View {
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) { steps }
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 10) { steps }
        }
    }

    @ViewBuilder private var steps: some View {
        StepCard(number: "01", title: "Draw", symbol: "rectangle.portrait.on.rectangle.portrait",
                 text: "Take one card: the top of the face-down stock, or the top card of the discard pile.")
        StepCard(number: "02", title: "Meld", symbol: "square.stack.3d.up.fill",
                 text: "Optional. Lay new runs or sets, or, once you have opened, add cards to melds on the table (Ta7shi).")
        StepCard(number: "03", title: "Discard", symbol: "tray.and.arrow.down",
                 text: "Throw one card onto the discard pile. That ends your turn.")
    }
}

private struct StepCard: View {
    let number: String
    let title: String
    let symbol: String
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(number).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(TableStyle.gold)
                Text(title.uppercased()).font(GuideFont.label).tracking(2)
                Spacer(minLength: 0)
                Image(systemName: symbol).foregroundStyle(TableStyle.gold.opacity(0.8)).accessibilityHidden(true)
            }
            Text(text)
                .font(GuideFont.caption)
                .foregroundStyle(TableStyle.dim)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(idealWidth: 180, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.black.opacity(0.16), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(TableStyle.gold.opacity(0.14)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(Int(number) ?? 0): \(title). \(text)")
    }
}

private struct FinishKinds: View {
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) { kinds }
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 10) { kinds }
        }
    }

    @ViewBuilder private var kinds: some View {
        FinishKind(symbol: "crown.fill", title: "Win",
                   text: "Any normal finish: you had laid cards in an earlier turn, or you used Ta7shi on the way out.")
        FinishKind(symbol: "hand.raised.fill", title: "Hand (Konkan)",
                   text: "You had never laid a card, not even earlier this turn. Now all 14 go down in one move as new melds, with no Ta7shi at all, and you throw your 15th card.")
    }
}

private struct FinishKind: View {
    let symbol: String
    let title: String
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(GuideColor.ink)
                .frame(width: 34, height: 34)
                .background(TableStyle.ready, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(GuideFont.subheading)
                Text(text)
                    .font(GuideFont.caption)
                    .foregroundStyle(TableStyle.dim)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(idealWidth: 260, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.black.opacity(0.16), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(TableStyle.gold.opacity(0.14)))
        .accessibilityElement(children: .combine)
    }
}

private struct PointsTable: View {
    private struct Row {
        let cards: [String]
        let title: String
        let detail: String
        let value: String
    }
    private var rows: [Row] {
        [
            Row(cards: ["2♦", "7♣", "10♥"], title: "Number cards", detail: "Their face value", value: "2–10"),
            Row(cards: ["J♠", "Q♥", "K♣"], title: "Jack, Queen, King", detail: "Ten each", value: "10"),
            Row(cards: ["A♦"], title: "Ace", detail: "Ten everywhere: low (A-2-3), high (Q-K-A), in a set or left in hand", value: "10"),
            Row(cards: ["JK"], title: "Joker", detail: "In a meld, the card it stands for. Left in your hand, only 2", value: "2"),
        ]
    }

    var body: some View {
        RowsPanel(items: rows) { row in
            PointsRow(cards: row.cards, title: row.title, detail: row.detail, value: row.value)
        }
    }
}

private struct PointsRow: View {
    let cards: [String]
    let title: String
    let detail: String
    let value: String
    @Environment(\.guideCardWidth) private var width

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 14) {
                MiniCards(specs: cards).fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: width * 3.4, alignment: .leading)
                words(ideal: 230)
                valueText
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center) {
                    MiniCards(specs: cards)
                    Spacer(minLength: 8)
                    valueText
                }
                words(ideal: nil)
            }
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(detail). \(value) points.")
    }

    private func words(ideal: CGFloat?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(GuideFont.subheading)
            Text(detail)
                .font(GuideFont.small)
                .foregroundStyle(TableStyle.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minWidth: 120, idealWidth: ideal, maxWidth: .infinity, alignment: .leading)
    }

    private var valueText: some View {
        Text(value).font(GuideFont.number).foregroundStyle(TableStyle.gold).monospacedDigit().fixedSize()
    }
}

private struct ScoreRules: View {
    private struct Rule {
        let who: String
        let detail: String
        let value: String
    }
    private var rules: [Rule] {
        [
            Rule(who: "The winner", detail: "Empty hand: nothing to pay", value: "0"),
            Rule(who: "Opened, with cards left", detail: "The points of those cards: face value for numbers, 10 for an Ace, J, Q or K, 2 for a Joker", value: "Cards"),
            Rule(who: "Never opened", detail: "Never laid down 51 this round", value: "100"),
            Rule(who: "Never opened, after a Hand", detail: "A Konkan doubles it", value: "200"),
            Rule(who: "Opened, after a Hand", detail: "Still just the points of their cards: no doubling", value: "Cards"),
        ]
    }

    var body: some View {
        RowsPanel(items: rules) { rule in
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(rule.who).font(GuideFont.caption.weight(.semibold))
                    Text(rule.detail)
                        .font(GuideFont.small)
                        .foregroundStyle(TableStyle.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if Int(rule.value) != nil {
                    Text(rule.value).font(GuideFont.number).foregroundStyle(TableStyle.gold).monospacedDigit()
                } else {
                    Text(rule.value.uppercased()).font(GuideFont.tag).tracking(1.2).foregroundStyle(TableStyle.gold)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .overlay(Capsule().stroke(TableStyle.gold.opacity(0.4)))
                }
            }
            .padding(.vertical, 11)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(rule.who): \(rule.detail). \(Int(rule.value) != nil ? rule.value + " points" : "pays the points of their cards").")
        }
    }
}

private struct ScoreExample: View {
    var body: some View {
        Panel {
            ScoreLine(name: "You", status: "Hand! Every card went down at once", penalty: 0, winner: true)
            GuideDivider()
            ScoreLine(name: "Narin", status: "Had opened, still holds", cards: ["K♣", "4♦", "JK"], sum: "10 + 4 + 2", penalty: 16)
            GuideDivider()
            ScoreLine(name: "Dara", status: "Never opened", sum: "Doubled by the Hand", penalty: 200)
        }
    }
}

private struct ScoreLine: View {
    let name: String
    let status: String
    var cards: [String] = []
    var sum: String? = nil
    let penalty: Int
    var winner = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(String(name.prefix(1)))
                .font(GuideFont.subheading)
                .foregroundStyle(TableStyle.gold)
                .frame(width: 36, height: 36)
                .background(Color.black.opacity(0.2), in: Circle())
                .overlay(Circle().stroke(TableStyle.gold.opacity(winner ? 0.7 : 0.15)))
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(name).font(GuideFont.subheading)
                    if winner {
                        Image(systemName: "hand.raised.fill").font(.system(size: 12)).foregroundStyle(TableStyle.ready)
                    }
                }
                Text(status).font(GuideFont.small).foregroundStyle(TableStyle.dim)
                if !cards.isEmpty { MiniCards(specs: cards) }
                if let sum { Text(sum).font(GuideFont.small).foregroundStyle(TableStyle.dim) }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 0) {
                Text("\(penalty)").font(GuideFont.number).monospacedDigit()
                    .foregroundStyle(winner ? TableStyle.ready : TableStyle.gold)
                Text("POINTS").font(GuideFont.tag).tracking(1.2).foregroundStyle(TableStyle.dim)
            }
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var spoken: String {
        var parts = [name, status]
        if !cards.isEmpty { parts.append(CardSpec.spoken(cards)) }
        if let sum { parts.append(sum) }
        parts.append("pays \(penalty) points")
        return parts.joined(separator: ", ")
    }
}

private struct MatchBoard: View {
    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 12) {
                Text("FINAL ROUND · ROUND-START TOTALS").font(GuideFont.tag).tracking(1.5).foregroundStyle(TableStyle.gold)
                ForEach(Array([("A",200,"Guaranteed"),("B",250,"Points or Konkan · gap 50"),("C",320,"Konkan required"),("D",400,"Konkan required")].enumerated()), id: \.offset) { _, row in
                    HStack { Text(row.0).font(GuideFont.subheading); Text(row.2).font(GuideFont.small).foregroundStyle(TableStyle.dim); Spacer(); Text("\(row.1)").font(GuideFont.number).foregroundStyle(TableStyle.gold).monospacedDigit() }
                }
                GuideDivider()
                Text("B finishes on points: A holding 50 points means B wins; A holding 49 means A wins.")
                    .font(GuideFont.caption).foregroundStyle(TableStyle.dim)
            }.padding(.vertical, 14)
        }
    }
}

private struct LevelsList: View {
    var body: some View {
        let chosen = AppSettings.shared.difficulty
        let levels = Difficulty.allCases
        Panel {
            ForEach(Array(levels.enumerated()), id: \.offset) { index, level in
                if index > 0 { GuideDivider() }
                HStack(alignment: .top, spacing: 14) {
                    LevelMeter(filled: index + 1, count: levels.count)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(level.title).font(GuideFont.subheading)
                            if level == chosen {
                                Text("YOUR LEVEL").font(GuideFont.tag).tracking(1.2).foregroundStyle(GuideColor.ink)
                                    .padding(.horizontal, 7).padding(.vertical, 3)
                                    .background(TableStyle.gold, in: Capsule())
                            }
                        }
                        Text(level.summary)
                            .font(GuideFont.caption)
                            .foregroundStyle(TableStyle.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 12)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(level.title)\(level == chosen ? ", your level" : ""): \(level.summary)")
            }
        }
    }
}

private struct LevelMeter: View {
    let filled: Int
    let count: Int
    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(0..<count, id: \.self) { step in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(step < filled ? TableStyle.gold : Color.white.opacity(0.15))
                    .frame(width: 5, height: 8 + CGFloat(step) * 5)
            }
        }
        .frame(width: 30, height: 22, alignment: .bottomLeading)
        .accessibilityHidden(true)
    }
}

private struct ControlItem {
    let symbol: String
    let title: String
    let text: String
}

private struct ControlRow: View {
    let item: ControlItem
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.symbol)
                .font(.system(size: 15))
                .foregroundStyle(TableStyle.gold)
                .frame(width: 26, height: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(GuideFont.caption.weight(.semibold))
                Text(item.text)
                    .font(GuideFont.small)
                    .foregroundStyle(TableStyle.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

private struct KeyItem {
    let key: String
    let text: String
}

private struct KeyRow: View {
    let item: KeyItem
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Text(item.key.uppercased())
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(TableStyle.cream)
                .padding(.horizontal, 6)
                .frame(minWidth: 34, minHeight: 28)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.1)))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(TableStyle.gold.opacity(0.35)))
                .shadow(color: .black.opacity(0.35), radius: 0, x: 0, y: 2)
            Text(item.text)
                .font(GuideFont.caption)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Key \(item.key == "esc" ? "Escape" : item.key): \(item.text)")
    }
}

// MARK: - Worked examples

/// One card in an example, written the way players say it: "A♣", "10♥", "JK" (a Joker), "JK=6♦"
/// (a Joker standing for the 6♦), "BK" (a card face down). A trailing "*" marks the card being played.
private struct CardSpec {
    var rank = "A"
    var suit = "♠"
    var isJoker = false
    var faceDown = false
    var highlighted = false
    /// For a Joker: the card it stands for, e.g. "6♦".
    var standsFor: String?

    init(_ spec: String) {
        var text = spec.replacingOccurrences(of: "\u{FE0F}", with: "")
        if text.hasSuffix("*") {
            highlighted = true
            text.removeLast()
        }
        if text == "BK" {
            faceDown = true
        } else if text.hasPrefix("JK") {
            isJoker = true
            if let equals = text.firstIndex(of: "=") { standsFor = String(text[text.index(after: equals)...]) }
        } else if let last = text.last {
            suit = String(last)
            rank = String(text.dropLast())
        }
    }

    var isRed: Bool { suit == "♥" || suit == "♦" }

    var name: String {
        let ranks = ["A": "Ace", "J": "Jack", "Q": "Queen", "K": "King"]
        let suits = ["♠": "spades", "♥": "hearts", "♦": "diamonds", "♣": "clubs"]
        return "\(ranks[rank] ?? rank) of \(suits[suit] ?? suit)"
    }

    func spoken(markPlayed: Bool) -> String {
        if faceDown { return "a face-down card" }
        let card = isJoker ? standsFor.map { "Joker as the " + CardSpec($0).name } ?? "Joker" : name
        return highlighted && markPlayed ? "your " + card : card
    }

    /// The cards in words, for VoiceOver.
    static func spoken(_ specs: [String], markPlayed: Bool = true) -> String {
        specs.map { CardSpec($0).spoken(markPlayed: markPlayed) }.joined(separator: ", ")
    }

    /// Spells out card names inside a caption, so VoiceOver says "Jack of hearts", not "J black heart suit".
    static func spokenCards(in text: String) -> String {
        var result = text
        let suits = [("♠", "spades"), ("♥", "hearts"), ("♦", "diamonds"), ("♣", "clubs")]
        let ranks = [("A", "Ace"), ("J", "Jack"), ("Q", "Queen"), ("K", "King")]
        for (symbol, suit) in suits {
            for (letter, rank) in ranks {
                result = result.replacingOccurrences(of: letter + symbol, with: rank + " of " + suit)
            }
            result = result.replacingOccurrences(of: symbol, with: " of " + suit)
        }
        return result
    }
}

/// Joins parts into sentences: each starts with a capital and ends with a full stop if it has none.
private func spokenSentences(_ parts: [String]) -> String {
    parts.compactMap { part -> String? in
        let trimmed = part.trimmingCharacters(in: .whitespaces)
        guard let last = trimmed.last else { return nil }
        let sentence = trimmed.prefix(1).uppercased() + trimmed.dropFirst()
        return ".!?".contains(last) ? sentence : sentence + "."
    }
    .joined(separator: " ")
}

private enum GroupStyle {
    /// Cards as they lie, with nothing around them.
    case loose
    /// A ready meld in your hand: the green box with its points.
    case ready
    /// A meld lying on the table.
    case table
    /// Cards dropped onto the discard pile.
    case pile
}

/// One part of an example row.
private enum Piece {
    /// A group of cards. `lead` is an SF Symbol drawn before it, such as plus or an arrow.
    case cards([String], style: GroupStyle = .loose, label: String? = nil, points: Int? = nil, lead: String? = nil)
    /// A big total after an equals sign, such as 51.
    case total(String)

    func spoken(withPoints: Bool) -> String {
        switch self {
        case .cards(let specs, let style, let label, let points, let lead):
            // A label on a single card already says whose it is ("Yours"), so "your" is left out there.
            var text = CardSpec.spoken(specs, markPlayed: label == nil || specs.count > 1)
            if let label {
                text = label.lowercased() + ": " + text
            } else {
                switch style {
                case .loose: break
                case .ready: text = "green box: " + text
                case .table: text = "laid: " + text
                case .pile: text = "discard pile: " + text
                }
            }
            if withPoints, let points { text += ", \(points) points" }
            if let lead { text = Piece.word(forLead: lead) + text }
            return text
        case .total(let value):
            return "total \(value)"
        }
    }

    static func word(forLead symbol: String) -> String {
        switch symbol {
        case "plus": "plus "
        case "arrow.right": "then "
        case "arrow.uturn.left": "thrown back, "
        default: ""
        }
    }

    /// The points written on this piece's green box, if it is one.
    var boxPoints: Int? {
        if case .cards(_, .ready, _, let points, _) = self { return points }
        return nil
    }

    /// True when a Joker here shows the card it stands for on a line under the cards.
    var namesJokerCard: Bool {
        if case .cards(let specs, _, _, _, _) = self { return specs.contains { $0.hasPrefix("JK=") } }
        return false
    }
}

/// A worked example: real cards, a ✓ or ✗ verdict, a one-line caption and its points.
private struct Example {
    enum Verdict { case valid, invalid }

    let verdict: Verdict
    let pieces: [Piece]
    let caption: String
    var points: Int?
    /// A word shown in the points pill instead of a number, such as "Hand".
    var tag: String?
    /// What the badge means when it isn't simply allowed or not, such as "Not a Hand".
    var verdictWords: String?

    init(_ verdict: Verdict, _ pieces: [Piece], _ caption: String, points: Int? = nil, tag: String? = nil, verdictWords: String? = nil) {
        self.verdict = verdict
        self.pieces = pieces
        self.caption = caption
        self.points = points
        self.tag = tag
        self.verdictWords = verdictWords
    }

    static func ok(_ cards: [String], _ caption: String, points: Int? = nil) -> Example {
        Example(.valid, [.cards(cards)], caption, points: points)
    }

    static func no(_ cards: [String], _ caption: String) -> Example {
        Example(.invalid, [.cards(cards)], caption)
    }

    /// True when a green box in the row already shows what the row is worth.
    private var boxShowsPoints: Bool {
        points != nil && pieces.contains { $0.boxPoints == points }
    }

    /// The points pill beside the caption. Left out when a green box already shows the same points.
    var pill: String? { boxShowsPoints ? tag : (points.map { "\($0) pts" } ?? tag) }

    /// The whole row in words, for VoiceOver.
    var spokenDescription: String {
        let speakPoints = pieces.count > 1
        var parts = [verdictWords ?? (verdict == .valid ? "Allowed" : "Not allowed"),
                     pieces.map { $0.spoken(withPoints: speakPoints) }.joined(separator: "; "),
                     CardSpec.spokenCards(in: caption)]
        // Said once: in a longer row, the green box has already said it.
        if let points, !(speakPoints && boxShowsPoints) { parts.append("\(points) points") }
        return spokenSentences(parts)
    }
}

private struct ExampleList: View {
    let examples: [Example]
    var body: some View {
        RowsPanel(items: examples) { ExampleRow(example: $0) }
    }
}

/// Cards on the left and the verdict beside them when there is room; otherwise the verdict sits
/// under the cards.
private struct ExampleRow: View {
    let example: Example
    @Environment(\.guideCardWidth) private var width

    var body: some View {
        // A layout rather than ViewThatFits, which would build (and measure) both arrangements,
        // and so every card of every example twice. A column wide enough for a five-card run
        // keeps the verdicts of a list in line.
        ExampleRowLayout(cardsColumn: width * 5.45) {
            cards
            verdict
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 13)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(example.spokenDescription)
    }

    private var cards: some View {
        FlowLayout(spacing: 12, lineSpacing: 14) {
            ForEach(Array(example.pieces.enumerated()), id: \.offset) { _, piece in
                PieceView(piece: piece)
            }
        }
        // When one group names a Joker's card under it, every group keeps room for that line,
        // so the labels and points under the groups stay level.
        .environment(\.guideTagLine, example.pieces.contains(where: \.namesJokerCard))
    }

    private var verdict: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VerdictBadge(valid: example.verdict == .valid)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            // The ideal width only decides whether the verdict fits beside the cards; placed,
            // the caption takes whatever width the row gives it.
            Text(example.caption)
                .font(GuideFont.caption)
                .foregroundStyle(TableStyle.cream)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 120, idealWidth: 180, maxWidth: .infinity, alignment: .leading)
            if let pill = example.pill {
                PointsPill(text: pill, muted: example.verdict == .invalid)
            }
        }
    }
}

private struct VerdictBadge: View {
    let valid: Bool
    var body: some View {
        let tint = valid ? TableStyle.ready : GuideColor.invalid
        Image(systemName: valid ? "checkmark" : "xmark")
            .font(.system(size: 11, weight: .black))
            .foregroundStyle(tint)
            .frame(width: 24, height: 24)
            .background(tint.opacity(0.15), in: Circle())
            .overlay(Circle().stroke(tint.opacity(0.6), lineWidth: 1.2))
            .accessibilityHidden(true)
    }
}

private struct PointsPill: View {
    let text: String
    let muted: Bool
    var body: some View {
        Text(text)
            .font(GuideFont.pill).monospacedDigit()
            .foregroundStyle(muted ? TableStyle.dim : TableStyle.gold)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(TableStyle.gold.opacity(muted ? 0.04 : 0.12), in: Capsule())
            .overlay(Capsule().stroke(TableStyle.gold.opacity(muted ? 0.15 : 0.38)))
            .fixedSize()
    }
}

/// Cards shown for their own sake, without a verdict.
private struct Showcase: View {
    let pieces: [Piece]
    let spoken: String
    var body: some View {
        FlowLayout(spacing: 26, lineSpacing: 16) {
            ForEach(Array(pieces.enumerated()), id: \.offset) { _, piece in
                PieceView(piece: piece)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(Color.black.opacity(0.16), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(TableStyle.gold.opacity(0.13)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }
}

private struct PieceView: View {
    let piece: Piece
    var body: some View {
        switch piece {
        case .cards(let specs, let style, let label, let points, let lead):
            HStack(alignment: .cardMiddle, spacing: 8) {
                if let lead { LeadSymbol(name: lead) }
                CardGroup(specs: specs, style: style, label: label, points: points)
            }
        case .total(let value):
            HStack(spacing: 8) {
                LeadSymbol(name: "equal")
                Text(value)
                    .font(GuideFont.total).monospacedDigit()
                    .foregroundStyle(TableStyle.gold)
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(TableStyle.gold.opacity(0.12), in: Capsule())
                    .overlay(Capsule().stroke(TableStyle.gold.opacity(0.45)))
            }
        }
    }
}

private struct LeadSymbol: View {
    let name: String
    var body: some View {
        Image(systemName: name)
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(TableStyle.gold.opacity(0.85))
            .frame(width: 18)
            .accessibilityHidden(true)
    }
}

/// A group of cards with its frame (ready box, table felt or discard pile), points and label.
private struct CardGroup: View {
    let specs: [String]
    let style: GroupStyle
    let label: String?
    let points: Int?
    @Environment(\.guideCardWidth) private var width

    var body: some View {
        VStack(spacing: 6) {
            framed
            if let points, style != .ready {
                Text("\(points)").font(GuideFont.pill).monospacedDigit().foregroundStyle(TableStyle.gold)
            }
            if let label {
                Text(label.uppercased())
                    .font(GuideFont.tag).tracking(1.2)
                    .foregroundStyle(TableStyle.dim)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }

    @ViewBuilder private var framed: some View {
        switch style {
        case .loose:
            // A labelled group gets the same inset as table felt, so labels in a row line up.
            MiniCards(specs: specs)
                .padding(.vertical, label == nil ? 0 : 7)
        case .ready:
            MiniCards(specs: specs)
                .padding(5)
                .overlay(RoundedRectangle(cornerRadius: width * 0.16).stroke(TableStyle.ready, lineWidth: 2))
                .overlay(alignment: .bottom) {
                    if let points {
                        Text("\(points) pts")
                            .font(GuideFont.tag).monospacedDigit()
                            .foregroundStyle(GuideColor.ink)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(TableStyle.ready, in: Capsule())
                            .fixedSize()
                            .offset(y: 8)
                    }
                }
                .padding(.bottom, points == nil ? 0 : 9)
        case .table:
            MiniCards(specs: specs)
                .padding(7)
                .background(Color.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(TableStyle.gold.opacity(0.2)))
        case .pile:
            CardPile(specs: specs)
        }
    }
}

/// The helper behind every example: draws card specs such as ["A♣", "2♣", "3♣", "JK"] as real
/// mini cards in a row. Neighbouring cards alternate between the red and the blue pack, a Joker
/// standing for a card shows that card under it, and a "*" card is lifted and outlined.
private struct MiniCards: View {
    let specs: [String]
    @Environment(\.guideCardWidth) private var width
    /// Keep the line under the cards even without a Joker, to match a neighbouring group.
    @Environment(\.guideTagLine) private var tagLine

    /// The font of the card a Joker stands for, written under it.
    static func tagFont(_ width: CGFloat) -> Font { .system(size: max(9, width * 0.26), weight: .bold) }

    var body: some View {
        let cards = specs.map(CardSpec.init)
        let tagged = tagLine || cards.contains { $0.standsFor != nil }
        let middle = width * 0.71
        CardRowLayout(gap: max(3, width * 0.09)) {
            ForEach(Array(cards.enumerated()), id: \.offset) { index, card in
                VStack(spacing: 3) {
                    ClassicCardView(rank: card.rank, suit: card.suit, isRed: card.isRed, isJoker: card.isJoker, faceDown: card.faceDown,
                                    width: width, selected: card.highlighted, redDeck: index % 2 == 0)
                        .offset(y: card.highlighted ? -4 : 0)
                    if tagged {
                        Text(card.standsFor ?? " ")
                            .font(Self.tagFont(width))
                            .foregroundStyle(TableStyle.gold)
                            .lineLimit(1)
                            .fixedSize()
                            .opacity(card.standsFor == nil ? 0 : 1)
                    }
                }
            }
        }
        // Rows, arrows and totals line up on the middle of the cards, not of their captions.
        .alignmentGuide(.cardMiddle) { _ in middle }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(CardSpec.spoken(specs))
    }
}

/// Cards thrown onto the discard pile, a little untidy, as at a real table.
private struct CardPile: View {
    let specs: [String]
    @Environment(\.guideCardWidth) private var width
    @Environment(\.guideTagLine) private var tagLine

    var body: some View {
        let cards = specs.map(CardSpec.init)
        let middle = Double(cards.count - 1) / 2
        let step = width * 0.22
        let height = width * 1.42 + 14
        VStack(spacing: 3) {
            ZStack {
                ForEach(Array(cards.enumerated()), id: \.offset) { index, card in
                    let turn = Double(index) - middle
                    ClassicCardView(rank: card.rank, suit: card.suit, isRed: card.isRed, isJoker: card.isJoker, faceDown: card.faceDown,
                                    width: width, selected: card.highlighted, redDeck: index % 2 == 0)
                        .rotationEffect(.degrees(turn * 7))
                        .offset(x: CGFloat(turn) * step, y: CGFloat(abs(turn)) * 1.5)
                }
            }
            .frame(width: width + step * CGFloat(max(0, cards.count - 1)) + width * 0.3, height: height)
            if tagLine {
                // As tall as the line naming a Joker's card under a neighbouring group.
                Text(" ").font(MiniCards.tagFont(width)).hidden()
            }
        }
        // Line up with the middle of the cards in the other groups of a row (table felt and
        // labelled cards have the same 7-point inset), not with the middle of pile and label.
        .alignmentGuide(.cardMiddle) { _ in height / 2 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Discard pile: " + CardSpec.spoken(specs))
    }
}

/// A decorative fanned hand.
private struct CardFan: View {
    let specs: [String]
    let width: CGFloat
    var spread: Double = 8

    var body: some View {
        let cards = specs.map(CardSpec.init)
        let height = Double(width) * 1.42
        let half = Double(width) / 2
        // The fan turns about a point below the cards.
        let pivot = 2.2
        let radius = (pivot - 0.5) * height
        let widest = spread * Double(max(0, cards.count - 1)) / 2 * Double.pi / 180
        let side = max(0, radius * sin(widest) + half * cos(widest) + height / 2 * sin(widest) - half)
        let drop = max(0, radius * (1 - cos(widest)) + half * sin(widest) + height / 2 * cos(widest) - height / 2)
        ZStack {
            ForEach(Array(cards.enumerated()), id: \.offset) { index, card in
                ClassicCardView(rank: card.rank, suit: card.suit, isRed: card.isRed, isJoker: card.isJoker, faceDown: card.faceDown,
                                width: width, selected: false, redDeck: index % 2 == 0)
                    .rotationEffect(.degrees(spread * (Double(index) - Double(cards.count - 1) / 2)), anchor: UnitPoint(x: 0.5, y: pivot))
            }
        }
        .frame(width: width, height: CGFloat(height))
        .padding(.horizontal, CGFloat(side))
        .padding(.bottom, CGFloat(drop))
        .accessibilityHidden(true)
    }
}

// MARK: - Layout

/// Cards side by side with a small gap. When the row is short of room they overlap evenly
/// instead of running off the edge.
private struct CardRowLayout: Layout {
    var gap: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let first = subviews.first else { return .zero }
        let card = first.sizeThatFits(.unspecified)
        let height = subviews.reduce(CGFloat(0)) { max($0, $1.sizeThatFits(.unspecified).height) }
        let natural = CGFloat(subviews.count) * card.width + CGFloat(subviews.count - 1) * gap
        guard let limit = proposal.width, limit < natural else { return CGSize(width: natural, height: height) }
        return CGSize(width: max(card.width, limit), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let first = subviews.first else { return }
        let card = first.sizeThatFits(.unspecified)
        let step = subviews.count > 1
            ? min(card.width + gap, max(0, bounds.width - card.width) / CGFloat(subviews.count - 1))
            : 0
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: bounds.minX + CGFloat(index) * step, y: bounds.minY), anchor: .topLeading, proposal: .unspecified)
        }
    }
}

/// An example row's two parts, the cards and the verdict. Side by side, centred on each other,
/// when both fit at their natural widths: the cards then stay on one line, in a column at least
/// `cardsColumn` wide, and the verdict takes the rest. Otherwise the verdict goes under the cards,
/// and both get the full width (the cards may wrap).
private struct ExampleRowLayout: Layout {
    var cardsColumn: CGFloat
    var spacing: CGFloat = 16
    var stackSpacing: CGFloat = 12

    /// The cards column's width when the parts go side by side within `width`, or nil to stack them.
    private func sideBySideColumn(_ subviews: Subviews, within width: CGFloat?) -> CGFloat? {
        let column = max(cardsColumn, subviews[0].sizeThatFits(.unspecified).width)
        guard let width else { return column }
        let verdict = subviews[1].sizeThatFits(.unspecified).width
        return column + spacing + verdict <= width + 0.5 ? column : nil
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        if let column = sideBySideColumn(subviews, within: proposal.width) {
            let cards = subviews[0].sizeThatFits(.unspecified)
            let verdict = subviews[1].sizeThatFits(ProposedViewSize(width: proposal.width.map { $0 - column - spacing }, height: nil))
            return CGSize(width: column + spacing + verdict.width, height: max(cards.height, verdict.height))
        }
        let offer = ProposedViewSize(width: proposal.width, height: nil)
        let cards = subviews[0].sizeThatFits(offer)
        let verdict = subviews[1].sizeThatFits(offer)
        return CGSize(width: max(cards.width, verdict.width), height: cards.height + stackSpacing + verdict.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        // Decide from the proposal, exactly as `sizeThatFits` did.
        if let column = sideBySideColumn(subviews, within: proposal.width) {
            let verdict = ProposedViewSize(width: max(0, bounds.width - column - spacing), height: nil)
            subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: .unspecified)
            subviews[1].place(at: CGPoint(x: bounds.minX + column + spacing, y: bounds.midY), anchor: .leading, proposal: verdict)
            return
        }
        let offer = ProposedViewSize(width: proposal.width ?? bounds.width, height: nil)
        let cards = subviews[0].sizeThatFits(offer)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.minY), anchor: .topLeading, proposal: offer)
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + cards.height + stackSpacing), anchor: .topLeading, proposal: offer)
    }
}

/// Lays pieces left to right and wraps onto a new line when a line runs out of room. Pieces in
/// a line share the middle of their cards.
private struct FlowLayout: Layout {
    var spacing: CGFloat = 12
    var lineSpacing: CGFloat = 12

    private struct Item {
        let index: Int
        let size: CGSize
        let middle: CGFloat
    }

    private struct Line {
        var items: [Item] = []
        var width: CGFloat = 0
        var above: CGFloat = 0
        var below: CGFloat = 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = arrange(subviews, width: proposal.width)
        let width = lines.reduce(CGFloat(0)) { max($0, $1.width) }
        let height = lines.reduce(CGFloat(0)) { $0 + $1.above + $1.below } + CGFloat(max(0, lines.count - 1)) * lineSpacing
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        // Break lines exactly as `sizeThatFits` did. Re-measuring against `bounds.width` (the
        // width it returned, possibly rounded) could wrap a piece onto a line it never measured.
        for line in arrange(subviews, width: proposal.width) {
            var x = bounds.minX
            for item in line.items {
                subviews[item.index].place(at: CGPoint(x: x, y: y + line.above - item.middle), anchor: .topLeading,
                                           proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += line.above + line.below + lineSpacing
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat?) -> [Line] {
        let limit = width ?? .infinity
        let offer = ProposedViewSize(width: width, height: nil)
        var lines: [Line] = []
        var line = Line()
        for index in subviews.indices {
            let dimensions = subviews[index].dimensions(in: offer)
            let size = CGSize(width: min(dimensions.width, limit), height: dimensions.height)
            let middle = dimensions[VerticalAlignment.cardMiddle]
            if !line.items.isEmpty && line.width + spacing + size.width > limit + 0.5 {
                lines.append(line)
                line = Line()
            }
            line.width += (line.items.isEmpty ? 0 : spacing) + size.width
            line.above = max(line.above, middle)
            line.below = max(line.below, size.height - middle)
            line.items.append(Item(index: index, size: size, middle: middle))
        }
        if !line.items.isEmpty { lines.append(line) }
        return lines
    }
}

private extension VerticalAlignment {
    /// The middle of a row of cards, so arrows, totals and card groups line up on it.
    enum CardMiddle: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[VerticalAlignment.center] }
    }
    static var cardMiddle: VerticalAlignment { VerticalAlignment(CardMiddle.self) }
}

// MARK: - Style

/// The guide's scroll view, for tracking which section is being read.
private let guideScrollSpace = "rulesHelpGuide"
/// A section becomes the current one once its heading rises above this line (points from the top).
private let guideReadingLine: CGFloat = 110

private struct GuideCardWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat = 40
}

private struct GuideTagLineKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Width of the mini cards in the guide's examples.
    fileprivate var guideCardWidth: CGFloat {
        get { self[GuideCardWidthKey.self] }
        set { self[GuideCardWidthKey.self] = newValue }
    }
    /// True in an example row where a Joker names its card under it: every group keeps that line.
    fileprivate var guideTagLine: Bool {
        get { self[GuideTagLineKey.self] }
        set { self[GuideTagLineKey.self] = newValue }
    }
}

private enum GuideColor {
    /// Soft red for examples that break a rule.
    static var invalid: Color { Color(red: 0.96, green: 0.5, blue: 0.47) }
    /// Dark text on gold or green.
    static var ink: Color { Color(red: 0.1, green: 0.18, blue: 0.14) }
}

/// Text styles follow Dynamic Type on iPhone and iPad; the Mac gets comfortable fixed sizes.
private enum GuideFont {
    #if os(macOS)
    static var title: Font { .system(size: 30, design: .serif) }
    static var heading: Font { .system(size: 23, design: .serif) }
    static var subheading: Font { .system(size: 16, weight: .semibold, design: .serif) }
    static var lead: Font { .system(size: 19, design: .serif) }
    static var number: Font { .system(size: 24, design: .serif) }
    static var total: Font { .system(size: 24, weight: .semibold, design: .serif) }
    static var body: Font { .system(size: 14) }
    static var caption: Font { .system(size: 13) }
    static var small: Font { .system(size: 12) }
    static var chip: Font { .system(size: 12, weight: .medium) }
    static var label: Font { .system(size: 10, weight: .semibold) }
    static var tag: Font { .system(size: 9, weight: .semibold) }
    static var pill: Font { .system(size: 11, weight: .bold) }
    #else
    static var title: Font { .system(.title, design: .serif) }
    static var heading: Font { .system(.title2, design: .serif) }
    static var subheading: Font { .system(.headline, design: .serif) }
    static var lead: Font { .system(.title3, design: .serif) }
    static var number: Font { .system(.title2, design: .serif) }
    static var total: Font { .system(.title2, design: .serif).weight(.semibold) }
    static var body: Font { .callout }
    static var caption: Font { .subheadline }
    static var small: Font { .footnote }
    static var chip: Font { .footnote.weight(.medium) }
    static var label: Font { .caption.weight(.semibold) }
    static var tag: Font { .caption2.weight(.semibold) }
    static var pill: Font { .caption.weight(.bold) }
    #endif
}
