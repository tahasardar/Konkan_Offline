import SwiftUI
import CoreText
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Exact card indices and pips over the approved illustrated deck artwork.
/// Pack identity remains independent of a card's suit and face design.
struct ClassicCardView: View {
    var rank: String = "A"
    var suit: String = "♠"
    var isRed: Bool = false
    var isJoker: Bool = false
    var faceDown: Bool = false
    var width: CGFloat = 72
    var selected: Bool = false
    var redDeck: Bool = false
    /// Settings previews can show a style without changing the table's preference.
    var faceStyle: CardFaceStyle? = nil

    private var theme: CardBackTheme { AppSettings.shared.cardBacks }
    private var deckInk: Color { theme.ink(redDeck: redDeck) }

    var body: some View {
        let style = faceStyle ?? AppSettings.shared.cardFaces
        ZStack {
            Color.white
            if faceDown {
                if theme.usesPrintedBacks {
                    Image(redDeck ? "card_back_red" : "card_back_blue")
                        .resizable().interpolation(.high).scaledToFill()
                        .frame(width: width, height: width * 1.42).clipped()
                } else {
                    CardBackPattern(ink: deckInk, trim: theme.trim(redDeck: redDeck), width: width, theme: theme, redDeck: redDeck)
                }
            } else {
                if style == .classic {
                    PrintedClassicFace(rank: rank, suit: suit, isJoker: isJoker, redDeck: redDeck)
                } else {
                    ApprovedCardFace(rank: rank, suit: suit, isJoker: isJoker, redDeck: redDeck, style: style)
                }
            }
            if selected {
                RoundedRectangle(cornerRadius: width * 0.065)
                    .strokeBorder(Color(red: 0.91, green: 0.73, blue: 0.38), lineWidth: max(1.2, width * 0.008))
            }
        }
        .frame(width: width, height: width * 1.42)
        .clipShape(RoundedRectangle(cornerRadius: width * 0.065))
        .shadow(color: .black.opacity(0.30), radius: 2.5, x: 0, y: 1.5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibleLabel)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var accessibleLabel: String {
        let rankName = ["A": "Ace", "J": "Jack", "Q": "Queen", "K": "King"][rank] ?? rank
        let suitName = ["♠": "spades", "♥": "hearts", "♦": "diamonds", "♣": "clubs"][suit] ?? suit
        let card = faceDown ? "Face-down card" : isJoker ? "Joker" : "\(rankName) of \(suitName)"
        return "\(card), \(redDeck ? "red" : "blue") deck"
    }
}

/// A sheet is kept intact in the asset catalog. Cropping is presentation-only: the source
/// illustrations are never resized or repeatedly recompressed into a new set of textures.
private struct ApprovedCardFace: View {
    let rank: String
    let suit: String
    let isJoker: Bool
    let redDeck: Bool
    let style: CardFaceStyle
    @Environment(\.cardFaceMagnification) private var magnification

    private var whitePaper: Bool { style == .kurdish || style == .arab }
    private var ink: Color { suit == "♥" || suit == "♦" ? Color(red: 0.76, green: 0.015, blue: 0.035) : Color(red: 0.035, green: 0.045, blue: 0.04) }
    private var paper: Color { whitePaper ? Color(red: 0.986, green: 0.989, blue: 0.983) : Color(red: 0.982, green: 0.951, blue: 0.916) }

    var body: some View {
        Canvas { context, size in
            let bounds = CGRect(origin: .zero, size: size)
            context.fill(Path(bounds), with: .color(paper))
            if let art = artwork {
                draw(art, in: bounds, context: &context)
                if !isJoker { eraseIndices(art, in: size, context: &context) }
            } else if rank == "A" {
                drawPip(at: CGPoint(x: 0.5, y: 0.51), scale: 0.56, size: size, context: &context)
            } else if let value = Int(rank), (2...10).contains(value) {
                for point in CardPipLayout.positions(for: value) {
                    drawPip(at: point, scale: CardFaceMetrics.pipHeight, size: size, context: &context)
                }
            }
            if !isJoker { drawIndices(size: size, context: &context) }
        }
    }

    private var artwork: DeckArtRegion? { DeckArtwork.region(style: style, rank: rank, suit: suit, joker: isJoker, redDeck: redDeck) }

    private func draw(_ art: DeckArtRegion, in bounds: CGRect, context: inout GraphicsContext) {
        let image = context.resolve(Image(art.asset))
        let sx = bounds.width / art.rect.width, sy = bounds.height / art.rect.height
        var crop = context
        crop.clip(to: Path(bounds))
        crop.draw(image, in: CGRect(x: -art.rect.minX * sx, y: -art.rect.minY * sy,
                                   width: image.size.width * sx, height: image.size.height * sy))
    }

    private func eraseIndices(_ art: DeckArtRegion, in size: CGSize, context: inout GraphicsContext) {
        let masks = art.indexMasks ?? [CGRect(x: art.rect.minX + art.rect.width * 0.018, y: art.rect.minY + art.rect.height * 0.012, width: art.rect.width * 0.205, height: art.rect.height * 0.275),
                                      CGRect(x: art.rect.minX + art.rect.width * 0.775, y: art.rect.minY + art.rect.height * 0.71, width: art.rect.width * 0.21, height: art.rect.height * 0.28)]
        for mask in masks {
            let destination = CGRect(x: (mask.minX - art.rect.minX) / art.rect.width * size.width,
                                     y: (mask.minY - art.rect.minY) / art.rect.height * size.height,
                                     width: mask.width / art.rect.width * size.width,
                                     height: mask.height / art.rect.height * size.height)
            let color = whitePaper ? Color(red: 0.987, green: 0.989, blue: 0.985) : paper
            var feather = context
            feather.addFilter(.blur(radius: max(0.35, size.width * 0.003)))
            feather.fill(Path(destination.insetBy(dx: -0.5, dy: -0.5)), with: .color(color))
            context.fill(Path(destination), with: .color(color))
        }
    }

    private func drawIndices(size: CGSize, context: inout GraphicsContext) {
        let metrics = CardFaceMetrics.corner(for: size.width, magnification: magnification)
        let inset = metrics.inset
        let rankHeight = metrics.rankHeight
        let gap = metrics.gap
        // Shape at one canonical font size, then scale the outline uniformly for this card.
        // The small fixed rank/suit vocabulary is cached across every card and animation frame.
        let rankPath = indexInkPath(rank, font: indexRankFont(size: 100), height: rankHeight)
        let suitFont = CTFontCreateUIFontForLanguage(.system, 100, nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, 100, nil)
        let suitPath = indexInkPath(suit + "\u{FE0E}", font: suitFont, height: metrics.suitHeight)
        let suitOffset = (rankPath.boundingBoxOfPath.width - suitPath.boundingBoxOfPath.width) / 2
        var upright = context
        upright.translateBy(x: inset, y: inset)
        upright.fill(Path(rankPath), with: .color(ink))
        upright.translateBy(x: suitOffset, y: rankHeight + gap)
        upright.fill(Path(suitPath), with: .color(ink))
        var inverted = context
        inverted.translateBy(x: size.width, y: size.height)
        inverted.rotate(by: .degrees(180))
        inverted.translateBy(x: inset, y: inset)
        inverted.fill(Path(rankPath), with: .color(ink))
        inverted.translateBy(x: suitOffset, y: rankHeight + gap)
        inverted.fill(Path(suitPath), with: .color(ink))
    }

    private func indexRankFont(size: CGFloat) -> CTFont {
        if style == .celebrities || style == .illustratedClassic {
            return CTFontCreateWithName("TimesNewRomanPS-BoldMT" as CFString, size, nil)
        }
        #if canImport(UIKit)
        let system = UIFont.systemFont(ofSize: size, weight: .semibold)
        let descriptor = system.fontDescriptor.withDesign(.rounded) ?? system.fontDescriptor
        return UIFont(descriptor: descriptor, size: size) as CTFont
        #else
        let system = NSFont.systemFont(ofSize: size, weight: .semibold)
        let descriptor = system.fontDescriptor.withDesign(.rounded) ?? system.fontDescriptor
        return (NSFont(descriptor: descriptor, size: size) ?? system) as CTFont
        #endif
    }

    /// Text layout boxes include uneven side bearings, ascenders and descenders. Draw the
    /// actual glyph ink instead: one uniform scale fixes its height without stretching its
    /// proportions, so every number and letter uses the same visible height.
    private func indexInkPath(_ text: String, font: CTFont, height: CGFloat) -> CGPath {
        let key = "\(CTFontCopyPostScriptName(font)):\(text)"
        let unitPath = CardIndexGlyphCache.shared.path(for: key) { makeIndexInkPath(text, font: font) }
        var scale = CGAffineTransform(scaleX: height, y: height)
        return unitPath.copy(using: &scale) ?? unitPath
    }

    private func makeIndexInkPath(_ text: String, font: CTFont) -> CGPath {
        let text = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let line = CTLineCreateWithAttributedString(text)
        let path = CGMutablePath()
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let runFont = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
            for index in 0..<count {
                guard let glyph = CTFontCreatePathForGlyph(runFont, glyphs[index], nil) else { continue }
                path.addPath(glyph, transform: CGAffineTransform(translationX: positions[index].x, y: positions[index].y))
            }
        }
        let bounds = path.boundingBoxOfPath
        guard !bounds.isEmpty, bounds.height > 0 else { return path }
        let scale = 1 / bounds.height
        // CoreText's y axis points upwards; Canvas's points downwards. The visible ink begins
        // at (0,0), giving every rank the same top/left inset and an exact mirrored corner.
        var transform = CGAffineTransform(a: scale, b: 0, c: 0, d: -scale,
                                         tx: -bounds.minX * scale, ty: bounds.maxY * scale)
        return path.copy(using: &transform) ?? path
    }

    private func drawPip(at point: CGPoint, scale: CGFloat, size: CGSize, context: inout GraphicsContext) {
        let font = CTFontCreateUIFontForLanguage(.system, 100, nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, 100, nil)
        let path = indexInkPath(suit + "\u{FE0E}", font: font, height: size.width * scale)
        let bounds = path.boundingBoxOfPath
        var pip = context
        pip.translateBy(x: point.x * size.width, y: point.y * size.height)
        if point.y > 0.5 { pip.rotate(by: .degrees(180)) }
        pip.translateBy(x: -bounds.midX, y: -bounds.midY)
        pip.fill(Path(path), with: .color(ink))
    }
}

/// Only canonical unit-height outlines are cached, never card sizes. Locking keeps Canvas
/// rendering safe if a future caller draws on a background thread; glyphs are immutable.
private final class CardIndexGlyphCache: @unchecked Sendable {
    static let shared = CardIndexGlyphCache()
    private let lock = NSLock()
    private var paths: [String: CGPath] = [:]

    func path(for key: String, make: () -> CGPath) -> CGPath {
        lock.lock()
        defer { lock.unlock() }
        if let existing = paths[key] { return existing }
        let path = make()
        paths[key] = path
        return path
    }
}

/// Canonical, symmetric layouts: a printed number always has exactly that many central pips.
enum CardPipLayout {
    static func positions(for value: Int) -> [CGPoint] {
        let center: CGFloat = 0.5, left: CGFloat = 0.33, right: CGFloat = 0.67
        func rows(_ ys: [CGFloat]) -> [CGPoint] { ys.flatMap { [CGPoint(x: left, y: $0), CGPoint(x: right, y: $0)] } }
        switch value {
        case 2: return [CGPoint(x: center, y: 0.27), CGPoint(x: center, y: 0.73)]
        case 3: return positions(for: 2) + [CGPoint(x: center, y: center)]
        case 4: return rows([0.27, 0.73])
        case 5: return positions(for: 4) + [CGPoint(x: center, y: center)]
        case 6: return rows([0.25, 0.5, 0.75])
        case 7: return rows([0.25, 0.75]) + [CGPoint(x: 0.24, y: center), CGPoint(x: center, y: center), CGPoint(x: 0.76, y: center)]
        case 8: return rows([0.23, 0.41, 0.59, 0.77])
        case 9: return rows([0.23, 0.41, 0.59, 0.77]) + [CGPoint(x: center, y: center)]
        case 10: return rows([0.23, 0.41, 0.59, 0.77]) + [CGPoint(x: center, y: 0.32), CGPoint(x: center, y: 0.68)]
        default: return []
        }
    }
}

private struct DeckArtRegion {
    let asset: String
    let rect: CGRect
    var indexMasks: [CGRect]? = nil
}

private enum DeckArtwork {
    static func region(style: CardFaceStyle, rank: String, suit: String, joker: Bool, redDeck: Bool) -> DeckArtRegion? {
        if style == .arab {
            let asset = "deck_arab_art"
            if joker { return DeckArtRegion(asset: asset, rect: redDeck ? CGRect(x: 1149, y: 19, width: 327, height: 452) : CGRect(x: 1150, y: 498, width: 327, height: 480)) }
            switch rank {
            case "J": return DeckArtRegion(asset: asset, rect: CGRect(x: 61, y: 498, width: 322, height: 481), indexMasks: [CGRect(x: 80, y: 509, width: 43, height: 53), CGRect(x: 80, y: 577, width: 43, height: 49), CGRect(x: 327, y: 907, width: 38, height: 55), CGRect(x: 319, y: 846, width: 45, height: 44)])
            case "Q": return DeckArtRegion(asset: asset, rect: CGRect(x: 414, y: 498, width: 339, height: 481), indexMasks: [CGRect(x: 433, y: 509, width: 56, height: 59), CGRect(x: 433, y: 577, width: 41, height: 44), CGRect(x: 681, y: 902, width: 56, height: 59), CGRect(x: 693, y: 850, width: 40, height: 40)])
            case "K": return DeckArtRegion(asset: asset, rect: CGRect(x: 781, y: 498, width: 336, height: 481), indexMasks: [CGRect(x: 805, y: 510, width: 47, height: 53), CGRect(x: 805, y: 577, width: 44, height: 45), CGRect(x: 1053, y: 905, width: 48, height: 55), CGRect(x: 1056, y: 846, width: 40, height: 44)])
            case "A" where suit == "♠": return DeckArtRegion(asset: asset, rect: CGRect(x: 62, y: 19, width: 319, height: 452), indexMasks: aceIndexMasks(in: CGRect(x: 62, y: 19, width: 319, height: 452)))
            default: return nil
            }
        }
        if style == .kurdish {
            let asset = "deck_kurdish_art"
            if joker { return DeckArtRegion(asset: asset, rect: redDeck ? CGRect(x: 1149, y: 19, width: 327, height: 452) : CGRect(x: 1150, y: 498, width: 327, height: 480)) }
            switch rank {
            case "J": return DeckArtRegion(asset: asset, rect: CGRect(x: 61, y: 498, width: 322, height: 481), indexMasks: [CGRect(x: 80,y: 509,width: 35,height: 53),CGRect(x: 80,y: 578,width: 43,height: 45),CGRect(x: 327,y: 907,width: 35,height: 55),CGRect(x: 319,y: 846,width: 43,height: 44)])
            case "Q": return DeckArtRegion(asset: asset, rect: CGRect(x: 414, y: 498, width: 339, height: 481), indexMasks: [CGRect(x: 433,y: 509,width: 53,height: 59),CGRect(x: 433,y: 577,width: 41,height: 41),CGRect(x: 681,y: 902,width: 55,height: 59),CGRect(x: 693,y: 850,width: 40,height: 40)])
            case "K": return DeckArtRegion(asset: asset, rect: CGRect(x: 781, y: 498, width: 336, height: 481), indexMasks: [CGRect(x: 805,y: 510,width: 43,height: 53),CGRect(x: 805,y: 577,width: 40,height: 45),CGRect(x: 1053,y: 905,width: 44,height: 55),CGRect(x: 1056,y: 846,width: 40,height: 44)])
            case "A" where suit == "♠": return DeckArtRegion(asset: asset, rect: CGRect(x: 62, y: 19, width: 319, height: 452), indexMasks: aceIndexMasks(in: CGRect(x: 62, y: 19, width: 319, height: 452)))
            default: return nil
            }
        }
        if style == .football || style == .celebrities {
            let asset = style == .football ? "deck_football_art" : "deck_celebrities_art"
            if joker { return DeckArtRegion(asset: asset, rect: CGRect(x: 1019, y: 515, width: 368, height: 486)) }
            switch rank {
            case "J": return DeckArtRegion(asset: asset, rect: CGRect(x: 1018, y: 21, width: 369, height: 466))
            case "Q": return DeckArtRegion(asset: asset, rect: CGRect(x: 151, y: 515, width: 367, height: 486))
            case "K": return DeckArtRegion(asset: asset, rect: CGRect(x: 583, y: 515, width: 368, height: 486))
            case "A" where suit == "♠": return DeckArtRegion(asset: asset, rect: CGRect(x: 150, y: 21, width: 367, height: 466), indexMasks: aceIndexMasks(in: CGRect(x: 150, y: 21, width: 367, height: 466)))
            default: return nil
            }
        }
        let asset = "deck_classic_art"
        if joker {
            return redDeck ? DeckArtRegion(asset: asset, rect: CGRect(x: 1018, y: 514, width: 369, height: 487))
                : DeckArtRegion(asset: "deck_classic_extra", rect: CGRect(x: 794, y: 29, width: 617, height: 958))
        }
        switch rank {
        // The matching supplemental Jack and blue Joker are bundled alongside this approved sheet.
        case "J": return DeckArtRegion(asset: "deck_classic_extra", rect: CGRect(x: 124, y: 29, width: 611, height: 958), indexMasks: [])
        case "Q": return DeckArtRegion(asset: asset, rect: CGRect(x: 151, y: 515, width: 366, height: 486))
        case "K": return DeckArtRegion(asset: asset, rect: CGRect(x: 583, y: 515, width: 368, height: 486))
        case "A" where suit == "♠": return DeckArtRegion(asset: asset, rect: CGRect(x: 149, y: 20, width: 369, height: 467), indexMasks: aceIndexMasks(in: CGRect(x: 149, y: 20, width: 369, height: 467)))
        default: return nil
        }
    }

    private static func aceIndexMasks(in rect: CGRect) -> [CGRect] {
        [CGRect(x: rect.minX + rect.width * 0.018, y: rect.minY + rect.height * 0.012,
                width: rect.width * 0.205, height: rect.height * 0.33),
         CGRect(x: rect.minX + rect.width * 0.775, y: rect.minY + rect.height * 0.658,
                width: rect.width * 0.21, height: rect.height * 0.33)]
    }

}
