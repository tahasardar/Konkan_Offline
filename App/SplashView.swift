import SwiftUI

/// The opening title card.
///
/// Five real cards fly in and fan out behind a gold spade, the name settles in with widening
/// letter spacing, a soft light sweeps across it and everything fades away; then `onFinish`
/// runs, exactly once, after about 2.4 s. A tap, a click or any key skips straight to the end.
/// With Reduce Motion the finished picture simply fades in and out (about 0.8 s).
/// The felt stays put at the end, so the next screen can appear on the same table.
struct SplashView: View {
    var playSound: (GameSound) -> Void = { _ in }
    var onFinish: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var hasKeyFocus: Bool
    @State private var cardsLanded = false
    @State private var cardsFanned = false
    @State private var emblemShown = false
    @State private var titleShown = false
    @State private var subtitleShown = false
    @State private var shimmer: CGFloat = 0
    /// Reduce Motion: the finished picture fades in as a whole.
    @State private var stillShown = false
    @State private var leaving = false
    @State private var finished = false

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let cardWidth = min(108, max(50, min(size.width * 0.22, size.height * 0.15)))
            let titleSize = min(72, max(34, min(size.width * 0.12, size.height * 0.085)))
            ZStack {
                FeltBackground()
                SplashVignette()
                composition(cardWidth: cardWidth, titleSize: titleSize)
                    .scaleEffect(leaving && !reduceMotion ? 1.04 : 1)
                    .opacity(contentOpacity)
                    .frame(width: size.width, height: size.height)
                    .offset(y: -size.height * 0.025)
            }
        }
        .foregroundStyle(TableStyle.cream)
        .contentShape(Rectangle())
        .onTapGesture { finish() }
        .focusable()
        .focused($hasKeyFocus)
        .focusEffectDisabled()
        .onKeyPress(phases: .down) { press in
            // Command shortcuts (Quit, Close, …) keep working; any other key skips.
            guard !press.modifiers.contains(.command) else { return .ignored }
            finish()
            return .handled
        }
        .background { skipShortcuts }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Konkan, the Iraqi card room")
        // Hints name the result, not the gesture (VoiceOver activates differently on iPhone and Mac).
        .accessibilityHint("Skips the intro.")
        .accessibilityAction { finish() }
        .task { await playIntro() }
    }

    private var contentOpacity: Double {
        if leaving { return 0 }
        if reduceMotion { return stillShown ? 1 : 0 }
        return 1
    }

    // MARK: Picture

    private func composition(cardWidth w: CGFloat, titleSize: CGFloat) -> some View {
        // With Reduce Motion everything stands in its final place from the first frame.
        let still = reduceMotion
        let titleIn = still || titleShown
        return VStack(spacing: 0) {
            ZStack {
                ForEach(SplashCard.hand) { card in
                    fanCard(card, width: w, still: still)
                }
                emblem(diameter: w * 0.74, shown: still || emblemShown)
                    .offset(y: w * 0.82)
            }
            .frame(width: w * 3, height: w * 1.42)
            .background { glow(width: w, shown: still || emblemShown) }
            .padding(.bottom, w * 0.56)
            SplashTitle(tracking: titleIn ? titleSize * 0.2 : titleSize * 0.03, shimmer: shimmer, size: titleSize)
                .opacity(titleIn ? 1 : 0)
                .offset(y: titleIn ? 0 : titleSize * 0.2)
                .padding(.top, w * 0.14)
            subtitle(titleSize: titleSize, shown: still || subtitleShown)
        }
    }

    /// One card: thrown in from below the table, stacked with a slight tilt, then fanned
    /// about a point below the hand, like cards held in a hand.
    private func fanCard(_ card: SplashCard, width w: CGFloat, still: Bool) -> some View {
        let landed = still || cardsLanded
        let fanned = still || cardsFanned
        let tilt = fanned ? 0 : (landed ? card.stackTilt : card.launchTilt)
        return ClassicCardView(rank: card.rank, suit: card.suit, isRed: card.isRed, isJoker: card.isJoker,
                               width: w, redDeck: card.redDeck)
            .shadow(color: .black.opacity(0.3), radius: w * 0.07, y: w * 0.04)
            .scaleEffect(landed ? 1 : 0.84)
            .rotationEffect(.degrees(tilt))
            .rotationEffect(.degrees(fanned ? card.fanAngle : 0), anchor: UnitPoint(x: 0.5, y: 1.35))
            .offset(x: landed ? 0 : card.launch.width * w, y: landed ? 0 : card.launch.height * w)
            .opacity(landed ? 1 : 0)
            .animation(still ? nil : .spring(response: 0.56, dampingFraction: 0.76).delay(Double(card.id) * 0.075), value: cardsLanded)
            .animation(still ? nil : .spring(response: 0.6, dampingFraction: 0.66).delay(Double(card.id) * 0.03), value: cardsFanned)
    }

    /// The gold spade seal at the foot of the fan.
    private func emblem(diameter d: CGFloat, shown: Bool) -> some View {
        let gold = TableStyle.gold
        return ZStack {
            Circle().fill(TableStyle.panel)
            Circle().fill(RadialGradient(colors: [gold.opacity(0.26), gold.opacity(0)], center: .center,
                                         startRadius: 0, endRadius: d * 0.5))
            Circle().strokeBorder(gold, lineWidth: max(1.2, d * 0.028))
            Circle().strokeBorder(gold.opacity(0.4), lineWidth: 0.8).padding(d * 0.085)
            Image(systemName: "suit.spade.fill")
                .font(.system(size: d * 0.44))
                .foregroundStyle(LinearGradient(colors: [gold, gold.opacity(0.78)], startPoint: .top, endPoint: .bottom))
                .shadow(color: gold.opacity(0.55), radius: d * 0.07)
        }
        .frame(width: d, height: d)
        .shadow(color: gold.opacity(shown ? 0.5 : 0), radius: shown ? d * 0.34 : 0)
        .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
        .scaleEffect(shown ? 1 : 0.3)
        .opacity(shown ? 1 : 0)
    }

    /// A soft pool of gold light behind the hand.
    private func glow(width w: CGFloat, shown: Bool) -> some View {
        Circle()
            .fill(RadialGradient(colors: [TableStyle.gold.opacity(0.2), TableStyle.gold.opacity(0)], center: .center,
                                 startRadius: 0, endRadius: w * 1.8))
            .frame(width: w * 3.6, height: w * 3.6)
            .offset(y: w * 0.3)
            .scaleEffect(shown ? 1 : 0.6)
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(false)
    }

    private func subtitle(titleSize: CGFloat, shown: Bool) -> some View {
        let size = max(10, titleSize * 0.2)
        let tracking = size * 0.34
        return HStack(spacing: 12) {
            Rectangle().fill(TableStyle.gold.opacity(0.55)).frame(width: titleSize * 0.7, height: 1)
                .scaleEffect(x: shown ? 1 : 0, anchor: .trailing)
            Text("THE IRAQI CARD ROOM")
                .font(.system(size: size, weight: .medium))
                .tracking(tracking)
                // Tracking also follows the last letter; the same space in front keeps it centred.
                .padding(.leading, tracking)
                .foregroundStyle(TableStyle.gold)
                .lineLimit(1)
                .fixedSize()
            Rectangle().fill(TableStyle.gold.opacity(0.55)).frame(width: titleSize * 0.7, height: 1)
                .scaleEffect(x: shown ? 1 : 0, anchor: .leading)
        }
        .opacity(shown ? 1 : 0)
        .offset(y: shown ? 0 : 8)
        .padding(.top, titleSize * 0.26)
    }

    /// Return, Escape and Space skip even before the picture has key focus.
    private var skipShortcuts: some View {
        ZStack {
            Button("Skip intro") { finish() }.keyboardShortcut(.defaultAction)
            Button("Skip intro") { finish() }.keyboardShortcut(.cancelAction)
            Button("Skip intro") { finish() }.keyboardShortcut(.space, modifiers: [])
        }
        .frame(width: 0, height: 0)
        .clipped()
        .opacity(0)
        .accessibilityHidden(true)
    }

    // MARK: Timeline

    private func playIntro() async {
        // Every step is timed from one start instant, so late wake-ups never add up
        // and the intro always ends on time.
        let start = ContinuousClock.now
        hasKeyFocus = true
        if reduceMotion {
            // A still picture: fade in, hold, fade out. About 0.8 s in all.
            withAnimation(.easeOut(duration: 0.22)) { stillShown = true }
            guard await pause(until: start + .seconds(0.06)) else { return }
            playSound(.yourTurn)
            hasKeyFocus = true                      // again, once the window is ready for keys
            guard await pause(until: start + .seconds(0.5)) else { return }
            withAnimation(.easeIn(duration: 0.3)) { leaving = true }
            guard await pause(until: start + .seconds(0.8)) else { return }
            finish()
            return
        }
        guard await pause(until: start + .seconds(0.06)) else { return }
        playSound(.shuffleRiffle)
        hasKeyFocus = true                          // again, once the window is ready for keys
        cardsLanded = true                          // each card springs in with its own small delay
        guard await pause(until: start + .seconds(0.68)) else { return }
        cardsFanned = true
        guard await pause(until: start + .seconds(0.8)) else { return }
        withAnimation(.spring(response: 0.5, dampingFraction: 0.6)) { emblemShown = true }
        playSound(.yourTurn)
        guard await pause(until: start + .seconds(0.94)) else { return }
        withAnimation(.easeOut(duration: 1.0)) { titleShown = true }
        guard await pause(until: start + .seconds(1.14)) else { return }
        withAnimation(.easeOut(duration: 0.55)) { subtitleShown = true }
        guard await pause(until: start + .seconds(1.3)) else { return }
        withAnimation(.easeInOut(duration: 0.7)) { shimmer = 1 }
        guard await pause(until: start + .seconds(1.98)) else { return }
        withAnimation(.easeIn(duration: 0.4)) { leaving = true }
        guard await pause(until: start + .seconds(2.4)) else { return }
        finish()
    }

    /// Waits for a point of the timeline, then says whether the intro should go on
    /// (not skipped, not torn down).
    private func pause(until deadline: ContinuousClock.Instant) async -> Bool {
        do {
            try await Task.sleep(until: deadline, tolerance: .milliseconds(10), clock: .continuous)
        } catch {
            return false
        }
        return !finished
    }

    /// The only way out: whichever comes first (the end, a tap, a key) calls `onFinish`, once.
    private func finish() {
        guard !finished else { return }
        finished = true
        onFinish()
    }
}

// MARK: - Pieces

/// One of the five intro cards and its path.
private struct SplashCard: Identifiable, Sendable {
    let id: Int
    let rank: String
    let suit: String
    let isRed: Bool
    let isJoker: Bool
    let redDeck: Bool
    /// Final angle in the fan, turning about a point below the hand.
    let fanAngle: Double
    /// A slight tilt while the cards lie stacked, before they fan out.
    let stackTilt: Double
    /// Where the card is thrown from, in card widths from its place, and its tilt there.
    let launch: CGSize
    let launchTilt: Double

    static let hand: [SplashCard] = [
        SplashCard(id: 0, rank: "A", suit: "♠", isRed: false, isJoker: false, redDeck: false,
                   fanAngle: -28, stackTilt: -4, launch: CGSize(width: -3.1, height: 4.4), launchTilt: -38),
        SplashCard(id: 1, rank: "K", suit: "♥", isRed: true, isJoker: false, redDeck: true,
                   fanAngle: -14, stackTilt: 3, launch: CGSize(width: -1.5, height: 5.0), launchTilt: -20),
        SplashCard(id: 2, rank: "Q", suit: "♦", isRed: true, isJoker: false, redDeck: false,
                   fanAngle: 0, stackTilt: -2, launch: CGSize(width: 0.3, height: 5.4), launchTilt: 14),
        SplashCard(id: 3, rank: "J", suit: "♣", isRed: false, isJoker: false, redDeck: true,
                   fanAngle: 14, stackTilt: 4, launch: CGSize(width: 1.8, height: 5.0), launchTilt: 28),
        SplashCard(id: 4, rank: "★", suit: "★", isRed: false, isJoker: true, redDeck: true,
                   fanAngle: 28, stackTilt: -3, launch: CGSize(width: 3.3, height: 4.4), launchTilt: 42)
    ]
}

/// "KONKAN" in a large serif. Its letter spacing and the light sweeping across it animate
/// frame by frame, and the light is clipped to the letters.
private struct SplashTitle: View, Animatable {
    nonisolated var tracking: CGFloat
    /// 0 = the light waits left of the word, 1 = it has passed off the right.
    nonisolated var shimmer: CGFloat
    let size: CGFloat

    nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(tracking, shimmer) }
        set {
            tracking = newValue.first
            shimmer = newValue.second
        }
    }

    var body: some View {
        let word = Text("KONKAN").font(.system(size: size, weight: .regular, design: .serif)).tracking(tracking)
        word
            .foregroundStyle(TableStyle.cream)
            .overlay {
                GeometryReader { proxy in
                    let band = max(36, proxy.size.width * 0.3)
                    LinearGradient(colors: [.white.opacity(0), .white.opacity(0.85), .white.opacity(0)],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: band, height: proxy.size.height * 1.8)
                        .rotationEffect(.degrees(16))
                        .offset(x: -band * 1.3 + (proxy.size.width + band * 2.6) * shimmer, y: -proxy.size.height * 0.4)
                }
                .mask(word)
                .allowsHitTesting(false)
            }
            // Tracking also follows the last letter; the same space in front keeps the word centred.
            .padding(.leading, tracking)
            .lineLimit(1)
            .fixedSize()
            .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
    }
}

/// Darkens the corners so the eye rests on the middle of the table.
private struct SplashVignette: View {
    var body: some View {
        GeometryReader { proxy in
            let short = min(proxy.size.width, proxy.size.height)
            let long = max(proxy.size.width, proxy.size.height)
            RadialGradient(colors: [.black.opacity(0), .black.opacity(0.38)], center: .center,
                           startRadius: short * 0.28, endRadius: long * 0.78)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

#Preview("Splash") {
    SplashView(onFinish: {})
        .preferredColorScheme(.dark)
}
