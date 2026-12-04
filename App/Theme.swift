import SwiftUI
import KonkanCore

// MARK: - Settings

/// The player's preferences, kept between launches. Views read it directly, so a change shows at once.
@MainActor @Observable
final class AppSettings {
    static let shared = AppSettings()

    @ObservationIgnored private let defaults: UserDefaults

    var tableTheme: TableTheme { didSet { defaults.set(tableTheme.rawValue, forKey: Key.tableTheme) } }
    var cardBacks: CardBackTheme { didSet { defaults.set(cardBacks.rawValue, forKey: Key.cardBacks) } }
    var cardFaces: CardFaceStyle { didSet { defaults.set(cardFaces.rawValue, forKey: Key.cardFaces) } }
    var soundEnabled: Bool { didSet { defaults.set(soundEnabled, forKey: Key.soundEnabled) } }
    /// Effect volume, 0…1.
    var soundVolume: Double { didSet { defaults.set(soundVolume, forKey: Key.soundVolume) } }
    var computerSpeed: ComputerSpeed { didSet { defaults.set(computerSpeed.rawValue, forKey: Key.computerSpeed) } }
    /// The level offered for the next new game.
    var difficulty: Difficulty { didSet { defaults.set(difficulty.rawValue, forKey: Key.difficulty) } }
    /// The table size offered for the next new game (2…4).
    var playerCount: Int {
        didSet {
            if !(2...4).contains(playerCount) { playerCount = 2 }
            if playerCount != 4 && teamMode != .individuals { teamMode = .individuals }
            defaults.set(playerCount, forKey: Key.playerCount)
        }
    }
    /// Match defaults are copied into the table when a new match is dealt.
    var matchMode: MatchMode { didSet { defaults.set(matchMode.rawValue, forKey: Key.matchMode) } }
    var roundCount: Int {
        didSet {
            if !(1...8).contains(roundCount) { roundCount = 8 }
            defaults.set(roundCount, forKey: Key.roundCount)
        }
    }
    var teamMode: MatchTeams {
        didSet {
            if teamMode == .oppositePairs && playerCount != 4 { playerCount = 4 }
            defaults.set(teamMode.rawValue, forKey: Key.teamMode)
        }
    }
    var matchConfiguration: MatchConfiguration {
        (try? MatchConfiguration(mode: matchMode, roundCount: roundCount, teams: teamMode)) ?? .standard
    }
    /// Seconds allowed for each player's draw, then a fresh allowance to play and discard.
    static let turnDurations = [15, 30, 60]
    var turnDuration: Int {
        didSet {
            if !Self.turnDurations.contains(turnDuration) { turnDuration = 30 }
            defaults.set(turnDuration, forKey: Key.turnDuration)
        }
    }
    /// Shows the value of every card in your hand beside the card count.
    var showHandPoints: Bool { didSet { defaults.set(showHandPoints, forKey: Key.showHandPoints) } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        tableTheme = TableTheme(rawValue: defaults.string(forKey: Key.tableTheme) ?? "") ?? .emerald
        let savedBacks = defaults.string(forKey: Key.cardBacks) ?? ""
        switch savedBacks {
        case "realMadrid", "barcelona": cardBacks = .madridBarcelona
        case "zakho", "duhok": cardBacks = .duhokZakho
        default: cardBacks = CardBackTheme(rawValue: savedBacks) ?? .classic
        }
        if defaults.integer(forKey: Key.cardArtworkVersion) < 2 {
            // Restore the original deck as requested once, including the earlier Kurdish default.
            // Later launches preserve whichever face style the player explicitly chooses.
            cardFaces = .classic
            defaults.set(CardFaceStyle.classic.rawValue, forKey: Key.cardFaces)
            defaults.set(2, forKey: Key.cardArtworkVersion)
        } else {
            let savedFaces = defaults.string(forKey: Key.cardFaces) ?? ""
            cardFaces = savedFaces == "largeIndex" ? .classic : (CardFaceStyle(rawValue: savedFaces) ?? .classic)
        }
        soundEnabled = defaults.object(forKey: Key.soundEnabled) as? Bool ?? true
        soundVolume = min(1, max(0, defaults.object(forKey: Key.soundVolume) as? Double ?? 0.8))
        computerSpeed = ComputerSpeed(rawValue: defaults.string(forKey: Key.computerSpeed) ?? "") ?? .normal
        difficulty = Difficulty(rawValue: defaults.string(forKey: Key.difficulty) ?? "") ?? .hard
        let savedPlayers = defaults.object(forKey: Key.playerCount) as? Int ?? 2
        let players = (2...4).contains(savedPlayers) ? savedPlayers : 2
        playerCount = players
        matchMode = MatchMode(rawValue: defaults.string(forKey: Key.matchMode) ?? "") ?? .fixedRounds
        let rounds = defaults.object(forKey: Key.roundCount) as? Int ?? 8
        roundCount = (1...8).contains(rounds) ? rounds : 8
        let teams = MatchTeams(rawValue: defaults.string(forKey: Key.teamMode) ?? "") ?? .individuals
        teamMode = players == 4 ? teams : .individuals
        let savedDuration = defaults.integer(forKey: Key.turnDuration)
        turnDuration = Self.turnDurations.contains(savedDuration) ? savedDuration : 30
        showHandPoints = defaults.object(forKey: Key.showHandPoints) as? Bool ?? true
        defaults.set(cardBacks.rawValue, forKey: Key.cardBacks)
        defaults.set(cardFaces.rawValue, forKey: Key.cardFaces)
        defaults.set(playerCount, forKey: Key.playerCount)
        defaults.set(matchMode.rawValue, forKey: Key.matchMode)
        defaults.set(roundCount, forKey: Key.roundCount)
        defaults.set(teamMode.rawValue, forKey: Key.teamMode)
    }

    private enum Key {
        static let tableTheme = "settings.tableTheme"
        static let cardBacks = "settings.cardBacks"
        static let cardFaces = "settings.cardFaces"
        static let cardArtworkVersion = "settings.cardArtworkVersion"
        static let soundEnabled = "settings.soundEnabled"
        static let soundVolume = "settings.soundVolume"
        static let computerSpeed = "settings.computerSpeed"
        static let difficulty = "settings.difficulty"
        static let playerCount = "settings.playerCount"
        static let matchMode = "settings.matchMode"
        static let roundCount = "settings.roundCount"
        static let teamMode = "settings.teamMode"
        static let turnDuration = "settings.turnDuration"
        static let showHandPoints = "settings.showHandPoints"
    }
}

/// How long the computer pauses between its visible steps.
enum ComputerSpeed: String, CaseIterable, Identifiable, Sendable {
    case relaxed, normal, fast
    var id: String { rawValue }
    var title: String {
        switch self {
        case .relaxed: "Relaxed"
        case .normal: "Normal"
        case .fast: "Fast"
        }
    }
    /// Multiplies every pause of a computer turn.
    var factor: Double {
        switch self {
        case .relaxed: 1.45
        case .normal: 1
        case .fast: 0.55
        }
    }
}

// MARK: - Table themes

struct TablePalette: Sendable {
    /// Felt: flat base, the lit centre and the darker rim of the radial light.
    let feltBase: Color
    let feltLight: Color
    let feltDark: Color
    /// Gold trim: titles, active states, primary buttons.
    let accent: Color
    /// Main text.
    let cream: Color
    /// Secondary text.
    let dim: Color
    /// Ready-meld highlight.
    let ready: Color
    /// Solid panels such as the pinned hand.
    let panel: Color
}

enum TableTheme: String, CaseIterable, Identifiable, Sendable {
    case emerald, royalBlue, burgundy, midnight, walnut
    var id: String { rawValue }
    var title: String {
        switch self {
        case .emerald: "Emerald felt"
        case .royalBlue: "Royal blue"
        case .burgundy: "Burgundy"
        case .midnight: "Midnight"
        case .walnut: "Walnut"
        }
    }
    var palette: TablePalette {
        switch self {
        case .emerald:
            TablePalette(feltBase: Color(red: 0.055, green: 0.18, blue: 0.145), feltLight: Color(red: 0.14, green: 0.34, blue: 0.26),
                         feltDark: Color(red: 0.055, green: 0.19, blue: 0.15), accent: Color(red: 0.86, green: 0.73, blue: 0.46),
                         cream: Color(red: 0.96, green: 0.94, blue: 0.86), dim: Color(red: 0.64, green: 0.74, blue: 0.69),
                         ready: Color(red: 0.48, green: 0.91, blue: 0.68), panel: Color(red: 0.045, green: 0.15, blue: 0.12))
        case .royalBlue:
            TablePalette(feltBase: Color(red: 0.05, green: 0.1, blue: 0.21), feltLight: Color(red: 0.13, green: 0.24, blue: 0.43),
                         feltDark: Color(red: 0.045, green: 0.09, blue: 0.19), accent: Color(red: 0.88, green: 0.76, blue: 0.48),
                         cream: Color(red: 0.95, green: 0.95, blue: 0.97), dim: Color(red: 0.63, green: 0.7, blue: 0.81),
                         ready: Color(red: 0.5, green: 0.88, blue: 0.95), panel: Color(red: 0.035, green: 0.075, blue: 0.16))
        case .burgundy:
            TablePalette(feltBase: Color(red: 0.2, green: 0.05, blue: 0.08), feltLight: Color(red: 0.39, green: 0.11, blue: 0.16),
                         feltDark: Color(red: 0.17, green: 0.04, blue: 0.07), accent: Color(red: 0.91, green: 0.77, blue: 0.5),
                         cream: Color(red: 0.97, green: 0.93, blue: 0.9), dim: Color(red: 0.8, green: 0.66, blue: 0.68),
                         ready: Color(red: 0.55, green: 0.9, blue: 0.7), panel: Color(red: 0.15, green: 0.035, blue: 0.06))
        case .midnight:
            TablePalette(feltBase: Color(red: 0.07, green: 0.075, blue: 0.09), feltLight: Color(red: 0.18, green: 0.19, blue: 0.22),
                         feltDark: Color(red: 0.05, green: 0.055, blue: 0.07), accent: Color(red: 0.85, green: 0.74, blue: 0.5),
                         cream: Color(red: 0.94, green: 0.94, blue: 0.95), dim: Color(red: 0.62, green: 0.64, blue: 0.69),
                         ready: Color(red: 0.5, green: 0.89, blue: 0.7), panel: Color(red: 0.05, green: 0.05, blue: 0.065))
        case .walnut:
            TablePalette(feltBase: Color(red: 0.17, green: 0.11, blue: 0.07), feltLight: Color(red: 0.34, green: 0.22, blue: 0.13),
                         feltDark: Color(red: 0.13, green: 0.08, blue: 0.05), accent: Color(red: 0.93, green: 0.79, blue: 0.5),
                         cream: Color(red: 0.97, green: 0.94, blue: 0.88), dim: Color(red: 0.78, green: 0.7, blue: 0.62),
                         ready: Color(red: 0.6, green: 0.9, blue: 0.62), panel: Color(red: 0.12, green: 0.08, blue: 0.05))

        }
    }
}

/// The current table colours. Reading them inside a view body tracks the theme setting.
@MainActor
enum TableStyle {
    static var palette: TablePalette { AppSettings.shared.tableTheme.palette }
    static var gold: Color { palette.accent }
    static var cream: Color { palette.cream }
    static var dim: Color { palette.dim }
    static var ready: Color { palette.ready }
    static var panel: Color { palette.panel }

}

// MARK: - Card themes

/// Card backs. Each theme keeps two clearly different colours for the two physical packs
/// (the "red" and the "blue" deck), so duplicate cards stay distinguishable.
enum CardBackTheme: String, CaseIterable, Identifiable, Sendable {
    case classic, emerald, onyx, royal, madridBarcelona, duhokZakho
    var id: String { rawValue }
    var title: String {
        switch self {
        case .classic: "Classic red & blue"
        case .emerald: "Emerald & gold"
        case .onyx: "Onyx & silver"
        case .royal: "Royal purple & teal"
        case .madridBarcelona: "Real Madrid & Barcelona"
        case .duhokZakho: "Zakho & Duhok"
        }
    }
    /// The paired club option gives the physical packs different crests, not recoloured copies.
    func clubLogoAsset(redDeck: Bool) -> String? {
        switch self {
        case .madridBarcelona: redDeck ? "club_madrid" : "club_barcelona"
        case .duhokZakho: redDeck ? "club_zakho" : "club_duhok"
        default: nil
        }
    }
    /// The printed red/blue backs ship as images; the other themes are drawn.
    var usesPrintedBacks: Bool { self == .classic }
    /// The physical pack's back colour and pattern accent.
    func ink(redDeck: Bool) -> Color {
        switch self {
        case .classic: redDeck ? Color(red: 0.72, green: 0.12, blue: 0.17) : Color(red: 0.12, green: 0.24, blue: 0.55)
        case .emerald: redDeck ? Color(red: 0.74, green: 0.56, blue: 0.2) : Color(red: 0.05, green: 0.42, blue: 0.3)
        case .onyx: redDeck ? Color(red: 0.16, green: 0.16, blue: 0.19) : Color(red: 0.55, green: 0.58, blue: 0.63)
        case .royal: redDeck ? Color(red: 0.42, green: 0.19, blue: 0.6) : Color(red: 0.04, green: 0.47, blue: 0.52)
        case .madridBarcelona: redDeck ? Color(red: 0.64, green: 0.47, blue: 0.19) : Color(red: 0.055, green: 0.19, blue: 0.48)
        case .duhokZakho: redDeck ? Color(red: 0.80, green: 0.075, blue: 0.16) : Color(red: 0.025, green: 0.19, blue: 0.57)
        }
    }
    /// Pattern colour drawn over the back.
    func trim(redDeck: Bool) -> Color {
        switch self {
        case .classic: .white
        case .emerald: redDeck ? Color(red: 1, green: 0.93, blue: 0.7) : Color(red: 0.75, green: 0.95, blue: 0.82)
        case .onyx: redDeck ? Color(red: 0.78, green: 0.66, blue: 0.4) : .white
        case .royal: redDeck ? Color(red: 0.95, green: 0.84, blue: 1) : Color(red: 0.8, green: 1, blue: 0.98)
        case .madridBarcelona: redDeck ? Color(red: 0.055, green: 0.13, blue: 0.29) : Color(red: 0.56, green: 0.055, blue: 0.19)
        case .duhokZakho: redDeck ? Color(red: 0.12, green: 0.54, blue: 0.77) : Color(red: 0.97, green: 0.76, blue: 0.08)
        }
    }
}

enum CardFaceStyle: String, CaseIterable, Identifiable, Sendable {
    /// The original bundled printed deck.
    case classic
    /// The approved illustrated royals on the traditional layout.
    case illustratedClassic
    /// Kurdish-inspired court artwork and ornament.
    case kurdish
    /// Arab court artwork and ornament from the approved sheet.
    case arab
    /// The player's supplied football artwork on the traditional card layout.
    case football
    /// The supplied celebrity portraits on the traditional card layout.
    case celebrities
    var id: String { rawValue }
    var title: String {
        switch self {
        case .classic: "Classic"
        case .illustratedClassic: "Illustrated Classic"
        case .kurdish: "Kurdish"
        case .arab: "Arab"
        case .football: "Football"
        case .celebrities: "Celebrities"
        }
    }
}

/// A drawn card back: lattice, inner frame and a spade medallion, in the pack's colours.
struct CardBackPattern: View {
    let ink: Color
    let trim: Color
    let width: CGFloat
    /// Optional kit design; nil preserves the established lattice rendering for existing calls.
    var theme: CardBackTheme? = nil
    var redDeck: Bool = false
    var body: some View {
        Canvas { context, size in
            if theme == .duhokZakho {
                clubBack(context: &context, size: size, striped: !redDeck)
                return
            }
            if theme == .madridBarcelona {
                if redDeck { madridBack(context: &context, size: size) }
                else { barcelonaBack(context: &context, size: size) }
                return
            }
            let rect = CGRect(origin: .zero, size: size)
            context.fill(Path(rect), with: .color(ink))
            let inset = size.width * 0.075
            let frame = rect.insetBy(dx: inset, dy: inset)
            let lattice = Path { path in
                let step = max(4, size.width * 0.11)
                var x = frame.minX - frame.height
                while x < frame.maxX {
                    path.move(to: CGPoint(x: x, y: frame.minY)); path.addLine(to: CGPoint(x: x + frame.height, y: frame.maxY))
                    path.move(to: CGPoint(x: x + frame.height, y: frame.minY)); path.addLine(to: CGPoint(x: x, y: frame.maxY))
                    x += step
                }
            }
            context.drawLayer { layer in
                layer.clip(to: Path(roundedRect: frame, cornerRadius: size.width * 0.04))
                layer.stroke(lattice, with: .color(trim.opacity(0.28)), lineWidth: max(0.5, size.width * 0.012))
            }
            context.stroke(Path(roundedRect: frame, cornerRadius: size.width * 0.04), with: .color(trim.opacity(0.85)), lineWidth: max(0.75, size.width * 0.02))
            let medallion = CGRect(x: size.width * 0.3, y: size.height / 2 - size.width * 0.2, width: size.width * 0.4, height: size.width * 0.4)
            context.fill(Path(ellipseIn: medallion), with: .color(ink))
            context.stroke(Path(ellipseIn: medallion), with: .color(trim.opacity(0.9)), lineWidth: max(0.75, size.width * 0.018))
            context.draw(Text("♠").font(.system(size: size.width * 0.24)).foregroundStyle(trim), at: CGPoint(x: size.width / 2, y: size.height / 2))
        }
        .frame(width: width, height: width * 1.42)
        .overlay {
            if let asset = theme?.clubLogoAsset(redDeck: redDeck) {
                if asset == "club_duhok" {
                    // The supplied transparent PNG has generous empty margins. Crop only
                    // its presentation so the badge has the same visual weight as its pair.
                    Canvas { context, size in
                        let image = context.resolve(Image(asset))
                        let crest = CGRect(x: 265, y: 86, width: 969, height: 1328)
                        let scale = min(size.width / crest.width, size.height / crest.height)
                        context.draw(image, in: CGRect(
                            x: (size.width - crest.width * scale) / 2 - crest.minX * scale,
                            y: (size.height - crest.height * scale) / 2 - crest.minY * scale,
                            width: image.size.width * scale, height: image.size.height * scale))
                    }
                    .frame(width: width * 0.60, height: width * 0.72)
                    .clipped()
                } else {
                    Image(asset)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: width * 0.60, height: width * 0.72)
                }
            }
        }
    }
    /// Zakho and Duhok get their own supplied crest and kit on the two physical packs.
    private func clubBack(context: inout GraphicsContext, size: CGSize, striped: Bool) {
        let bounds = CGRect(origin: .zero, size: size)
        let frame = bounds.insetBy(dx: size.width * 0.065, dy: size.width * 0.065)
        context.fill(Path(bounds), with: .color(ink))
        context.drawLayer { cloth in
            cloth.clip(to: Path(roundedRect: frame, cornerRadius: size.width * 0.04))
            if striped {
                cloth.fill(Path(frame), with: .color(ink))
                let stripeWidth = frame.width / 5
                for column in [1, 3] {
                    let stripe = CGRect(x: frame.minX + CGFloat(column) * stripeWidth, y: frame.minY, width: stripeWidth, height: frame.height)
                    cloth.fill(Path(stripe), with: .color(trim))
                }
            } else {
                cloth.fill(Path(frame), with: .color(.white))
                for side in [CGFloat(0), 1] {
                    let x = side == 0 ? frame.minX : frame.maxX - frame.width * 0.16
                    cloth.fill(Path(CGRect(x: x, y: frame.minY, width: frame.width * 0.16, height: frame.height)), with: .color(ink))
                    let trimX = side == 0 ? x + frame.width * 0.18 : x - frame.width * 0.06
                    cloth.fill(Path(CGRect(x: trimX, y: frame.minY, width: frame.width * 0.04, height: frame.height)), with: .color(trim))
                }
            }
            let step = max(2.5, size.width * 0.045)
            for row in 0...max(0, Int(size.height / step)) {
                let y = CGFloat(row) * step
                var seam = Path()
                seam.move(to: CGPoint(x: frame.minX, y: y)); seam.addLine(to: CGPoint(x: frame.maxX, y: y))
                cloth.stroke(seam, with: .color((striped ? Color.white : ink).opacity(0.07)), lineWidth: 0.45)
            }
        }
        context.stroke(Path(roundedRect: frame, cornerRadius: size.width * 0.04), with: .color(.white.opacity(0.92)), lineWidth: max(0.75, size.width * 0.015))
        let inner = frame.insetBy(dx: size.width * 0.025, dy: size.width * 0.025)
        context.stroke(Path(roundedRect: inner, cornerRadius: size.width * 0.03), with: .color(trim.opacity(0.85)), lineWidth: max(0.45, size.width * 0.008))
        // A small V-neck detail makes the stripe pattern read as a football kit.
        var collar = Path()
        collar.move(to: CGPoint(x: size.width * 0.39, y: size.height * 0.12))
        collar.addLine(to: CGPoint(x: size.width * 0.50, y: size.height * 0.18))
        collar.addLine(to: CGPoint(x: size.width * 0.61, y: size.height * 0.12))
        context.stroke(collar, with: .color(striped ? .white : ink), style: StrokeStyle(lineWidth: max(0.8, size.width * 0.018), lineCap: .round, lineJoin: .round))
    }

    /// White kit cloth with the physical pack's navy or gold selvedges.
    private func madridBack(context: inout GraphicsContext, size: CGSize) {
        let bounds = CGRect(origin: .zero, size: size)
        let paper = Color(red: 0.99, green: 0.98, blue: 0.945)
        context.fill(Path(bounds), with: .color(paper))
        let inset = size.width * 0.065
        let frame = bounds.insetBy(dx: inset, dy: inset)
        let lineWidth = max(0.75, size.width * 0.018)
        context.stroke(Path(roundedRect: frame, cornerRadius: size.width * 0.045), with: .color(ink), lineWidth: lineWidth)
        context.stroke(Path(roundedRect: frame.insetBy(dx: size.width * 0.035, dy: size.width * 0.035), cornerRadius: size.width * 0.03),
                       with: .color(trim.opacity(0.7)), lineWidth: max(0.5, size.width * 0.006))
        context.drawLayer { cloth in
            cloth.clip(to: Path(roundedRect: frame, cornerRadius: size.width * 0.04))
            let step = max(3, size.width * 0.065)
            for row in 0...max(0, Int(size.height / step)) {
                let y = CGFloat(row) * step
                var weave = Path()
                weave.move(to: CGPoint(x: frame.minX, y: y))
                weave.addLine(to: CGPoint(x: frame.maxX, y: y + size.width * 0.16))
                cloth.stroke(weave, with: .color(ink.opacity(0.055)), lineWidth: max(0.4, size.width * 0.003))
            }
        }
        // Three slim rails echo the white football shirt around its separately rendered crest.
        for side in [CGFloat(0.19), 0.81] {
            for shift in [-1, 0, 1] {
                let x = size.width * (side + CGFloat(shift) * 0.035)
                var stripe = Path()
                stripe.move(to: CGPoint(x: x, y: size.height * 0.14))
                stripe.addLine(to: CGPoint(x: x, y: size.height * 0.86))
                context.stroke(stripe, with: .color(ink.opacity(0.84)), lineWidth: max(0.65, size.width * 0.012))
            }
        }

    }

    /// The Barcelona pack keeps blue and burgundy kit stripes beside the white Madrid pack.
    private func barcelonaBack(context: inout GraphicsContext, size: CGSize) {
        let bounds = CGRect(origin: .zero, size: size)
        let gold = Color(red: 0.96, green: 0.76, blue: 0.22)
        context.fill(Path(bounds), with: .color(ink))
        let inset = size.width * 0.065
        let frame = bounds.insetBy(dx: inset, dy: inset)
        context.drawLayer { cloth in
            cloth.clip(to: Path(roundedRect: frame, cornerRadius: size.width * 0.04))
            let stripeWidth = frame.width / 5
            for column in [1, 3] {
                let stripe = CGRect(x: frame.minX + CGFloat(column) * stripeWidth, y: frame.minY, width: stripeWidth, height: frame.height)
                cloth.fill(Path(stripe), with: .color(trim))
            }
            let step = max(2, size.width * 0.04)
            for row in 0...max(0, Int(size.height / step)) {
                let y = CGFloat(row) * step
                var weave = Path()
                weave.move(to: CGPoint(x: frame.minX, y: y)); weave.addLine(to: CGPoint(x: frame.maxX, y: y))
                cloth.stroke(weave, with: .color(.white.opacity(0.06)), lineWidth: 0.4)
            }
        }
        context.stroke(Path(roundedRect: frame, cornerRadius: size.width * 0.045), with: .color(gold), lineWidth: max(0.8, size.width * 0.018))
        let innerFrame = frame.insetBy(dx: size.width * 0.035, dy: size.width * 0.035)
        context.stroke(Path(roundedRect: innerFrame, cornerRadius: size.width * 0.03), with: .color(gold.opacity(0.55)), lineWidth: max(0.45, size.width * 0.005))

    }
}

// MARK: - Shared table furniture

/// The felt, lit from above the middle, with a fine woven texture.
struct FeltBackground: View {
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let palette = TableStyle.palette
        GeometryReader { geometry in
            ZStack {
                palette.feltBase
                RadialGradient(colors: [palette.feltLight, palette.feltDark], center: .init(x: 0.5, y: 0.38), startRadius: 0,
                               endRadius: max(geometry.size.width, geometry.size.height) * 0.72)
                if let grain = FeltGrainTile.image(displayScale: displayScale) {
                    Rectangle().fill(ImagePaint(image: grain, scale: 1))
                        .allowsHitTesting(false)
                }
            }
        }
        .ignoresSafeArea()
    }
}

/// Every component of the existing weave repeats after 30 four-point grid steps:
/// the five-step inclusion rule, three-step offsets and alternating light/dark ink.
/// Keeping that exact 120-point period avoids rebuilding thousands of tiny rectangles.
@MainActor
private enum FeltGrainTile {
    private static let side: CGFloat = 120
    private static var images: [CGFloat: Image] = [:]
    private static var recentScales: [CGFloat] = []

    static func image(displayScale: CGFloat) -> Image? {
        let requestedScale = displayScale.isFinite && displayScale > 0 ? min(4, displayScale) : 1
        // Integral tile pixels keep its logical repeat period exactly 120 points.
        let scale = max(1, (side * requestedScale).rounded(.up)) / side
        if let image = images[scale] { return image }
        let pattern = Canvas { context, _ in
            var light = Path(), dark = Path()
            for row in 0..<30 {
                for col in 0..<30 where (row * 17 + col * 13) % 5 == 0 {
                    let x = CGFloat(col) * 4 + CGFloat((row * 7 + col) % 3)
                    let y = CGFloat(row) * 4 + CGFloat((col * 3 + row) % 3)
                    let rect = CGRect(x: x, y: y, width: 0.65, height: 1.25)
                    if (row + col) % 2 == 0 { light.addRect(rect) } else { dark.addRect(rect) }
                }
            }
            context.fill(light, with: .color(.white.opacity(0.035)))
            context.fill(dark, with: .color(.black.opacity(0.075)))
        }
        .frame(width: side, height: side)
        let renderer = ImageRenderer(content: pattern)
        renderer.scale = scale
        renderer.proposedSize = ProposedViewSize(width: side, height: side)
        guard let bitmap = renderer.cgImage else { return nil }
        let image = Image(decorative: bitmap, scale: scale)
        // Four display densities cover normal screen changes while bounding texture memory.
        if recentScales.count == 4 { images.removeValue(forKey: recentScales.removeFirst()) }
        images[scale] = image
        recentScales.append(scale)
        return image
    }
}

struct TableButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 13).padding(.vertical, 11)
            .foregroundStyle(prominent ? Color(red: 0.1, green: 0.18, blue: 0.14) : TableStyle.cream)
            .background(prominent ? TableStyle.gold : .white.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(TableStyle.gold.opacity(prominent ? 0 : 0.24)))
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.35)
    }
}

/// A sheet on felt: serif title, subtitle, close button and scrolling content.
struct SheetFrame<Content: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var content: () -> Content
    let close: () -> Void
    var body: some View {
        ZStack {
            FeltBackground()
            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(title).font(.system(size: 27, design: .serif))
                        Text(subtitle).font(.system(size: 12)).foregroundStyle(TableStyle.dim)
                    }
                    Spacer()
                    Button(action: close) { Image(systemName: "xmark.circle.fill").font(.system(size: 24)).foregroundStyle(TableStyle.dim) }.buttonStyle(.plain).accessibilityLabel("Close")
                        .keyboardShortcut(.cancelAction)
                }.padding(24)
                Divider().overlay(TableStyle.gold.opacity(0.2))
                ScrollView { content().frame(maxWidth: .infinity, alignment: .leading).padding(24) }
            }
        }.foregroundStyle(TableStyle.cream).frame(idealWidth: 550, idealHeight: 700)
        #if os(macOS)
        .frame(minWidth: 470, minHeight: 500)
        #endif
    }
}
