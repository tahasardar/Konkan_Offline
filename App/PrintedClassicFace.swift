import SwiftUI

/// Visible-ink dimensions shared by every face style, in the card's drawing coordinates.
enum CardFaceMetrics {
    static let pipHeight: CGFloat = 0.15

    struct Corner {
        let inset: CGFloat
        let rankHeight: CGFloat
        let suitHeight: CGFloat
        let gap: CGFloat
    }

    static func corner(for width: CGFloat, magnification: CGFloat = 1) -> Corner {
        let zoom = max(0.01, magnification)
        let visibleWidth = max(0, width) * zoom
        // Compact cards retain readable indices. Above that, the lettering grows more
        // slowly than the artwork, keeping large hand cards and hover previews balanced.
        let rank = min(visibleWidth * 0.15,
                       max(4.5, min(visibleWidth * 0.14, 4.5 + visibleWidth * 0.09)))
        // Measure the gap from the actual ink height, rather than a font's line box.
        let gap = min(5, rank * 0.28)
        return Corner(inset: visibleWidth * 0.07 / zoom,
                      rankHeight: rank / zoom, suitHeight: rank * 0.5 / zoom, gap: gap / zoom)
    }
}

private struct CardFaceMagnificationKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    var cardFaceMagnification: CGFloat {
        get { self[CardFaceMagnificationKey.self] }
        set { self[CardFaceMagnificationKey.self] = newValue }
    }
}

/// Recompose the original printed deck without changing its lettering, suits or court art.
/// The bundled 450 × 630 sources stay intact; all crops happen only while drawing the face.
struct PrintedClassicFace: View {
    let rank: String
    let suit: String
    let isJoker: Bool
    let redDeck: Bool
    @Environment(\.cardFaceMagnification) private var magnification

    var body: some View {
        Canvas { context, size in
            let bounds = CGRect(origin: .zero, size: size)
            context.fill(Path(bounds), with: .color(.white))
            let image = context.resolve(Image(assetName).interpolation(.high))
            if isJoker {
                // Keep both original Jokers, including their own lettering, with breathing room.
                let destination = fit(CGSize(width: 450, height: 630),
                                      in: bounds.insetBy(dx: size.width * 0.04, dy: size.height * 0.04))
                draw(image, crop: CGRect(x: 0, y: 0, width: 450, height: 630), in: destination, context: &context)
                return
            }

            let value = rank.uppercased()
            if ["J", "Q", "K"].contains(value) {
                // Only the central framed portrait is reused. The old corner lettering is
                // outside this crop, so the box can sit well clear of the new small indices.
                let source = CGRect(x: 64, y: 56, width: 322, height: 518)
                let destination = fit(source.size, in: CGRect(x: size.width * 0.20, y: size.height * 0.16,
                                                             width: size.width * 0.60, height: size.height * 0.68))
                draw(image, crop: source, in: destination, context: &context)
            } else if value == "A", suit == "♠" {
                let ornament = CGRect(x: 119, y: 180, width: 212, height: 270)
                let destination = fit(ornament.size, in: CGRect(x: size.width * 0.24, y: size.height * 0.22,
                                                               width: size.width * 0.52, height: size.height * 0.56))
                draw(image, crop: ornament.insetBy(dx: -0.5, dy: -0.5), in: destination, context: &context)
            } else if value == "A" {
                drawPip(image, at: CGPoint(x: 0.5, y: 0.5), height: size.width * 0.48,
                        size: size, context: &context)
            } else if let number = Int(value), (2...10).contains(number) {
                // Every numbered face uses the same small pip ink height; the layout alone
                // changes with its value. The source corner suit supplies the original shape.
                for point in CardPipLayout.positions(for: number) {
                    drawPip(image, at: point, height: size.width * CardFaceMetrics.pipHeight, size: size, context: &context)
                }
            }
            drawIndices(image, size: size, context: &context)
        }
    }

    private var assetName: String {
        if isJoker { return redDeck ? "card_joker_red" : "card_joker_blue" }
        let suitName = ["♠": "spades", "♥": "hearts", "♦": "diamonds", "♣": "clubs"][suit] ?? "spades"
        return "card_\(suitName)_\(rank.uppercased())"
    }

    /// Pixel-analysis metadata for the original corner's visible ink (alpha > 200,
    /// darkest RGB channel < 128). Font proportions are preserved with uniform scaling.
    private var rankInk: CGRect {
        switch rank.uppercased() {
        case "A": CGRect(x: 18, y: 18, width: 40, height: 63)
        case "5", "6", "8", "9": CGRect(x: 20, y: 18, width: 37, height: 63)
        case "7" where suit == "♥" || suit == "♦": CGRect(x: 18, y: 18, width: 40, height: 63)
        default: CGRect(x: 18, y: 18, width: 41, height: 63)
        }
    }

    private var suitInk: CGRect {
        switch suit {
        case "♥": CGRect(x: 19, y: 90, width: 39, height: 44)
        case "♦": CGRect(x: 23, y: 91, width: 31, height: 42)
        case "♣": CGRect(x: 18, y: 90, width: 41, height: 44)
        default: CGRect(x: 21, y: 90, width: 35, height: 44)
        }
    }

    private func drawIndices(_ image: GraphicsContext.ResolvedImage, size: CGSize, context: inout GraphicsContext) {
        let metrics = CardFaceMetrics.corner(for: size.width, magnification: magnification)
        let inset = metrics.inset
        let rankHeight = metrics.rankHeight
        let suitHeight = metrics.suitHeight
        let gap = metrics.gap
        let rankWidth = rankHeight * rankInk.width / rankInk.height
        let suitWidth = suitHeight * suitInk.width / suitInk.height
        let suitX = inset + (rankWidth - suitWidth) / 2
        func corner(_ context: inout GraphicsContext) {
            drawInk(image, ink: rankInk, height: rankHeight, at: CGPoint(x: inset, y: inset), context: &context)
            drawInk(image, ink: suitInk, height: suitHeight,
                    at: CGPoint(x: suitX, y: inset + rankHeight + gap), context: &context)
        }
        corner(&context)
        var inverted = context
        inverted.translateBy(x: size.width, y: size.height)
        inverted.rotate(by: .degrees(180))
        corner(&inverted)
    }

    private func drawPip(_ image: GraphicsContext.ResolvedImage, at point: CGPoint, height: CGFloat,
                         size: CGSize, context: inout GraphicsContext) {
        var pip = context
        pip.translateBy(x: point.x * size.width, y: point.y * size.height)
        if point.y > 0.5 { pip.rotate(by: .degrees(180)) }
        let width = height * suitInk.width / suitInk.height
        drawInk(image, ink: suitInk, height: height, at: CGPoint(x: -width / 2, y: -height / 2), context: &pip)
    }

    /// The tiny extra crop preserves the source's antialiased edges without changing where
    /// the measured ink begins. It never regenerates, stretches or writes image pixels.
    private func drawInk(_ image: GraphicsContext.ResolvedImage, ink: CGRect, height: CGFloat,
                         at origin: CGPoint, context: inout GraphicsContext) {
        let fringe: CGFloat = 0.75
        let scale = height / ink.height
        let crop = ink.insetBy(dx: -fringe, dy: -fringe)
        let destination = CGRect(x: origin.x - fringe * scale, y: origin.y - fringe * scale,
                                 width: crop.width * scale, height: crop.height * scale)
        draw(image, crop: crop, in: destination, context: &context)
    }

    private func draw(_ image: GraphicsContext.ResolvedImage, crop: CGRect, in destination: CGRect,
                      context: inout GraphicsContext) {
        let scale = destination.width / crop.width
        var clipped = context
        clipped.clip(to: Path(destination))
        clipped.draw(image, in: CGRect(x: destination.minX - crop.minX * scale,
                                      y: destination.minY - crop.minY * scale,
                                      width: image.size.width * scale, height: image.size.height * scale))
    }

    private func fit(_ source: CGSize, in bounds: CGRect) -> CGRect {
        let scale = min(bounds.width / source.width, bounds.height / source.height)
        let size = CGSize(width: source.width * scale, height: source.height * scale)
        return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                      width: size.width, height: size.height)
    }
}
