import SwiftUI

/// One physical deck throughout the shuffle, deal, and move to the stock pile.
struct DealerDeckView: View {
    let stage: TableModel.DealStage
    let remainingCards: Int
    let dealerFrame: CGRect
    let stockFrame: CGRect
    let topRed: Bool
    @State private var shuffleStarted = Date()
    @State private var collectionProgress: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let textures = DealerBackTextures.images(theme: AppSettings.shared.cardBacks, scale: displayScale)
        return TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: reduceMotion || stage != .shuffling)) { timeline in
            let shuffle = reduceMotion ? 1 : min(1, max(0, timeline.date.timeIntervalSince(shuffleStarted) / 2.4))
            DealerDeckCanvas(stage: stage, remainingCards: remainingCards, dealerFrame: dealerFrame,
                             stockFrame: stockFrame, topRed: topRed, textures: textures, shuffle: shuffle,
                             collection: reduceMotion && stage == .collecting ? 1 : collectionProgress)
        }
        .onChange(of: stage) { _, next in
            if next == .collecting { collect() }
            if next == .shuffling { shuffleStarted = Date(); collectionProgress = 0 }
        }
        .onAppear { if stage == .collecting { collect() } }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
    private func collect() {
        // The deal pauses TimelineView for several seconds. Collection has its own explicit
        // progress rather than resuming that schedule's predicted dates halfway through a slide.
        if reduceMotion { collectionProgress = 1 }
        else { withAnimation(.linear(duration: 0.48)) { collectionProgress = 1 } }
    }
}

/// A retained bitmap mesh. SwiftUI interpolates collection independently of TimelineView's clock.
private struct DealerDeckCanvas: View, Animatable {
    let stage: TableModel.DealStage
    let remainingCards: Int
    let dealerFrame: CGRect
    let stockFrame: CGRect
    let topRed: Bool
    let textures: DealerBackTextures.Pair
    let shuffle: Double
    nonisolated var collection: CGFloat
    nonisolated var animatableData: CGFloat {
        get { collection }
        set { collection = newValue }
    }
    private static let textureWidth: CGFloat = 160
    // Sub-pixel strips cost more than they contribute to the displayed bend.
    private static let curvedStrips = 12
    private static let flatStrips = 8

    var body: some View {
        let collection = stage == .collecting ? Self.ease(Double(self.collection)) : 0
        // Async work is useful during the dense riffle; the cheap collection slide stays
        // synchronous so resuming a paused TimelineView cannot leave stale deck frames.
        Canvas(rendersAsynchronously: stage == .shuffling) { context, _ in
            let center = CGPoint(x: dealerFrame.midX + (stockFrame.midX - dealerFrame.midX) * collection,
                                 y: dealerFrame.midY + (stockFrame.midY - dealerFrame.midY) * collection)
            let width = dealerFrame.width + (stockFrame.width - dealerFrame.width) * collection
            let count = max(2, min(20, Int(ceil(Double(max(1, remainingCards)) / 5.3))))
            let projection = Projection(center: center, width: width,
                                        tilt: (1 - collection) * 55 * .pi / 180,
                                        turn: (1 - collection) * -22 * .pi / 180)
            // Resolve each flat, retained bitmap once, not a nested SwiftUI card/shadow per strip.
            let red = context.resolve(textures.red)
            let blue = context.resolve(textures.blue)
            var shadow = context
            shadow.addFilter(.blur(radius: width * 0.065))
            let spread = stage == .shuffling ? sin(shuffle * .pi) * 0.6 : 0
            shadow.fill(Path(ellipseIn: CGRect(x: center.x - width * (0.65 + spread), y: center.y - width * 0.18,
                                               width: width * (1.3 + spread * 2), height: width * 0.95)),
                        with: .color(.black.opacity(0.26)))
            for index in 0..<count {
                let pose = Self.pose(index: index, count: count, width: width,
                                     shuffle: stage == .shuffling ? shuffle : 1,
                                     dealing: stage != .shuffling, collection: collection)
                let isRed = index == count - 1 ? topRed : (index.isMultiple(of: 2) != topRed)
                drawCard(in: context, symbol: isRed ? red : blue, pose: pose, projection: projection)
            }
        }
    }

    private struct Pose {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var z: CGFloat = 0
        var curl: CGFloat = 0
        var bridge: CGFloat = 0
        var turn: CGFloat = 0
        var left = false
    }

    private struct Projection {
        let center: CGPoint
        let width: CGFloat
        let cosTilt: CGFloat
        let sinTilt: CGFloat
        let cosTurn: CGFloat
        let sinTurn: CGFloat

        init(center: CGPoint, width: CGFloat, tilt: CGFloat, turn: CGFloat) {
            self.center = center; self.width = width
            cosTilt = cos(tilt); sinTilt = sin(tilt)
            cosTurn = cos(turn); sinTurn = sin(turn)
        }
        func card(_ pose: Pose) -> CardProjection {
            CardProjection(projection: self, pose: pose, cosPose: cos(pose.turn), sinPose: sin(pose.turn))
        }
    }
    /// Rotation constants are shared by all vertices of this card for this frame.
    private struct CardProjection {
        let projection: Projection
        let pose: Pose
        let cosPose: CGFloat
        let sinPose: CGFloat

        func point(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
            let width = projection.width
            var x = (u - 0.5) * width
            var y = (v - 0.5) * width * 1.42
            var z = pose.z
            if pose.curl > 0.001 {
                let distance = pose.left ? u : 1 - u
                let arc = distance * pose.curl
                x = (pose.left ? -1 : 1) * width * 0.5
                    + (pose.left ? 1 : -1) * width * sin(arc) / pose.curl
                z += width * (1 - cos(arc)) / pose.curl
            }
            z += sin(u * .pi) * width * 0.24 * pose.bridge
            x *= 1 - 0.08 * pose.bridge
            let cardX = x * cosPose - y * sinPose
            y = x * sinPose + y * cosPose + pose.y
            x = cardX + pose.x
            let tiltedY = y * projection.cosTilt - z * projection.sinTilt
            let depth = y * projection.sinTilt + z * projection.cosTilt
            let perspective = width * 7 / max(width * 4, width * 7 - depth)
            return CGPoint(x: projection.center.x + (x * projection.cosTurn - tiltedY * projection.sinTurn) * perspective,
                           y: projection.center.y + (x * projection.sinTurn + tiltedY * projection.cosTurn) * perspective)
        }
    }

    private static func pose(index: Int, count: Int, width: CGFloat, shuffle t: Double,
                             dealing: Bool, collection: CGFloat) -> Pose {
        let depth = CGFloat(count - 1 - index)
        var pose = Pose(z: -depth * width * 0.0035, left: index.isMultiple(of: 2))
        let side: CGFloat = pose.left ? -1 : 1
        let position = Double(index) / Double(max(1, count - 1))
        if t < 0.28 {
            let split = ease((t - 0.07) / 0.21)
            pose.x = side * width * 0.58 * split
            pose.y = -width * 0.02 * split
            pose.curl = 0.62 * split
            pose.turn = side * 0.10 * split
        } else if t < 0.61 {
            // Every other paper layer belongs to the opposite packet: the riffle interleaves them.
            let released = ease((t - (0.28 + position * 0.24)) / 0.085)
            let held = 1 - released
            pose.x = side * width * 0.58 * held
            pose.y = -width * 0.02 * held
            pose.curl = 0.62 * held
            pose.turn = side * 0.10 * held
        } else if t < 0.97 {
            let rise = ease((t - 0.61) / 0.13)
            let fall = ease((t - (0.79 + position * 0.06)) / 0.10)
            pose.bridge = rise * (1 - fall)
        }
        if dealing {
            // A small ready packet fans from the top while individual cards leave the deck.
            let topDistance = count - 1 - index
            if topDistance < 3 {
                let fan = CGFloat(topDistance) * (1 - collection)
                pose.x -= width * 0.075 * fan
                pose.turn -= 0.045 * fan
            }
            // The final two visible edges match the small stack at the stock destination.
            let under = min(1, depth)
            pose.x -= 3 * under * collection
            pose.y += under * collection
            pose.turn -= 0.087 * under * collection
        }
        return pose
    }

    private func drawCard(in context: GraphicsContext, symbol: GraphicsContext.ResolvedImage,
                          pose: Pose, projection: Projection) {
        let sourceWidth = Self.textureWidth
        let sourceHeight = sourceWidth * 1.42
        // Project the actual rounded card perimeter, including curved edges. Filling a rectangular
        // outline underneath a rounded texture makes its transparent corners look like sharp paper.
        let cardProjection = projection.card(pose)
        let outline = roundedOutline(projection: cardProjection)
        context.fill(outline, with: .color(Color(white: 0.91)))
        var curved = context
        curved.clip(to: outline)
        let strips = pose.curl > 0.005 || pose.bridge > 0.005 ? Self.curvedStrips : Self.flatStrips
        for strip in 0..<strips {
            // A small overlap eliminates bright antialias seams between textured strips.
            let u0 = max(0, CGFloat(strip) / CGFloat(strips) - 0.002)
            let u1 = min(1, CGFloat(strip + 1) / CGFloat(strips) + 0.002)
            let topLeft = cardProjection.point(u0, 0)
            let topRight = cardProjection.point(u1, 0)
            let bottomLeft = cardProjection.point(u0, 1)
            let bottomRight = cardProjection.point(u1, 1)
            var clip = Path()
            clip.move(to: topLeft); clip.addLine(to: topRight)
            clip.addLine(to: bottomRight); clip.addLine(to: bottomLeft); clip.closeSubpath()
            let sliceWidth = sourceWidth * (u1 - u0)
            let a = (topRight.x - topLeft.x) / sliceWidth
            let b = (topRight.y - topLeft.y) / sliceWidth
            let c = (bottomLeft.x - topLeft.x) / sourceHeight
            let d = (bottomLeft.y - topLeft.y) / sourceHeight
            var slice = curved
            slice.clip(to: clip)
            slice.concatenate(CGAffineTransform(a: a, b: b, c: c, d: d,
                                                tx: topLeft.x - a * sourceWidth * u0,
                                                ty: topLeft.y - b * sourceWidth * u0))
            slice.scaleBy(x: sourceWidth / max(1, symbol.size.width), y: sourceHeight / max(1, symbol.size.height))
            slice.draw(symbol, at: .zero, anchor: .topLeading)
        }
        // Soft grey paper edges give the stack depth without a bright wireframe around each layer.
        context.stroke(outline, with: .color(.black.opacity(0.12)), lineWidth: 0.3)
    }

    private static let outlinePoints: [CGPoint] = {
        let radiusU: CGFloat = 0.065
        let radiusV = radiusU / 1.42
        var points: [CGPoint] = []
        func edge(_ from: CGPoint, _ to: CGPoint, steps: Int) {
            for step in 0...steps {
                let t = CGFloat(step) / CGFloat(steps)
                points.append(CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t))
            }
        }
        func corner(_ center: CGPoint, _ start: CGFloat) {
            for step in 0...8 {
                let angle = start + CGFloat(step) / 8 * .pi / 2
                points.append(CGPoint(x: center.x + cos(angle) * radiusU, y: center.y + sin(angle) * radiusV))
            }
        }
        edge(CGPoint(x: radiusU, y: 0), CGPoint(x: 1 - radiusU, y: 0), steps: Self.curvedStrips)
        corner(CGPoint(x: 1 - radiusU, y: radiusV), -.pi / 2)
        edge(CGPoint(x: 1, y: radiusV), CGPoint(x: 1, y: 1 - radiusV), steps: 4)
        corner(CGPoint(x: 1 - radiusU, y: 1 - radiusV), 0)
        edge(CGPoint(x: 1 - radiusU, y: 1), CGPoint(x: radiusU, y: 1), steps: Self.curvedStrips)
        corner(CGPoint(x: radiusU, y: 1 - radiusV), .pi / 2)
        edge(CGPoint(x: 0, y: 1 - radiusV), CGPoint(x: 0, y: radiusV), steps: 4)
        corner(CGPoint(x: radiusU, y: radiusV), .pi)
        return points
    }()

    private func roundedOutline(projection: CardProjection) -> Path {
        var path = Path()
        for (index, point) in Self.outlinePoints.enumerated() {
            let projected = projection.point(point.x, point.y)
            if index == 0 { path.move(to: projected) } else { path.addLine(to: projected) }
        }
        path.closeSubpath()
        return path
    }

    private static func ease(_ value: Double) -> CGFloat {
        let t = min(1, max(0, value))
        return CGFloat(t * t * (3 - 2 * t))
    }
}

/// Only the two card backs used by the shuffle are rasterized. The live card UI is unchanged.
/// Keys include theme and screen density, so changing either never reuses the wrong artwork.
@MainActor
private enum DealerBackTextures {
    struct Pair { let red: Image; let blue: Image }
    private struct Key: Hashable { let theme: String; let scale: CGFloat }
    private static var cache: [Key: Pair] = [:]
    private static var order: [Key] = []

    static func images(theme: CardBackTheme, scale requestedScale: CGFloat) -> Pair {
        let scale = requestedScale.isFinite ? min(3, max(1, requestedScale)) : 2
        let key = Key(theme: theme.rawValue, scale: scale)
        if let known = cache[key] { return known }
        let width: CGFloat = 160
        func texture(red: Bool) -> Image {
            let card = ClassicCardView(faceDown: true, width: width, redDeck: red)
            let renderer = ImageRenderer(content: card)
            renderer.scale = scale
            renderer.proposedSize = ProposedViewSize(width: width, height: width * 1.42)
            if let bitmap = renderer.cgImage { return Image(decorative: bitmap, scale: scale) }
            return Image(red ? "card_back_red" : "card_back_blue")
        }
        let pair = Pair(red: texture(red: true), blue: texture(red: false))
        if order.count == 6 { cache.removeValue(forKey: order.removeFirst()) }
        cache[key] = pair; order.append(key)
        return pair
    }
}
