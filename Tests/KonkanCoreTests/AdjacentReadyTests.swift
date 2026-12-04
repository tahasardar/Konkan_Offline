import XCTest
@testable import KonkanCore

/// Prepared points follow the player's arrangement: only cards sitting together count.
final class AdjacentReadyTests: XCTestCase {
    private func c(_ rank: Rank, _ suit: Suit, blue: Bool = false) -> Card {
        Card(id: (blue ? 52 : 0) + Suit.allCases.firstIndex(of: suit)! * 13 + rank.rawValue - 1, rank: rank, suit: suit)
    }
    private let redJoker = Card.joker(id: 104), blueJoker = Card.joker(id: 105)

    func testScatteredSetDoesNotCountButTheSameCardsTogetherDo() {
        let three = [c(.three, .clubs), c(.three, .diamonds), c(.three, .spades)]
        let scattered = [three[0], c(.seven, .hearts), three[1], c(.nine, .spades), three[2]]
        XCTAssertEqual(MeldFinder.analyzeAdjacent(scattered).points, 0)
        XCTAssertTrue(MeldFinder.analyzeAdjacent(scattered).blocks.isEmpty)
        let together = [c(.seven, .hearts), three[0], three[1], three[2], c(.nine, .spades)]
        let analysis = MeldFinder.analyzeAdjacent(together)
        XCTAssertEqual(analysis.points, 9)
        XCTAssertEqual(analysis.blocks.map(\.range), [1..<4])
    }

    func testFirstScreenshotHandCountsOnlyTheArrangedQueenKingJoker() {
        // Q♥ K♥ Joker 2♣ 7♣ 9♣ Q♠ 6♦ 8♦ 9♠ A♥ 3♠ 5♥ Joker: the old full-hand search reported 79.
        let hand = [c(.queen, .hearts), c(.king, .hearts), redJoker, c(.two, .clubs), c(.seven, .clubs),
                    c(.nine, .clubs), c(.queen, .spades), c(.six, .diamonds), c(.eight, .diamonds),
                    c(.nine, .spades), c(.ace, .hearts), c(.three, .spades), c(.five, .hearts), blueJoker]
        XCTAssertEqual(MeldFinder.analyze(hand).points, 78, "Order-free search (Ace = 10): 30 + 21 + 27")
        let analysis = MeldFinder.analyzeAdjacent(hand)
        XCTAssertEqual(analysis.blocks.map(\.range), [0..<3])
        XCTAssertEqual(analysis.points, 30, "Q♥ K♥ with the Joker as A♥ (an Ace counts 10)")
    }

    func testSecondScreenshotThreesInDifferentPlacesDoNotCount() {
        let hand = [c(.ace, .clubs), c(.three, .clubs), c(.ten, .clubs), c(.king, .clubs), c(.three, .diamonds),
                    c(.four, .diamonds), c(.six, .diamonds), c(.three, .spades), c(.ace, .hearts), c(.two, .hearts),
                    c(.eight, .hearts), c(.queen, .hearts), c(.king, .hearts), redJoker]
        let analysis = MeldFinder.analyzeAdjacent(hand)
        XCTAssertEqual(analysis.blocks.map(\.range), [11..<14])
        XCTAssertEqual(analysis.points, 30)
    }

    func testRunsCountOnlyWhenHeldInSequence() {
        // Reported: 2♣ A♣ 3♣ was boxed as a 6-point run. Order matters, and the Ace counts 10.
        XCTAssertEqual(MeldFinder.analyzeAdjacent([c(.two, .clubs), c(.ace, .clubs), c(.three, .clubs)]).points, 0)
        XCTAssertEqual(MeldFinder.analyzeAdjacent([c(.ace, .clubs), c(.two, .clubs), c(.three, .clubs)]).points, 15)
        XCTAssertEqual(MeldFinder.analyzeAdjacent([c(.three, .clubs), c(.two, .clubs), c(.ace, .clubs)]).points, 15, "High-to-low also counts")
        XCTAssertEqual(MeldFinder.analyzeAdjacent([c(.king, .hearts), c(.ace, .hearts), c(.queen, .hearts)]).points, 0)
        XCTAssertEqual(MeldFinder.analyzeAdjacent([c(.queen, .hearts), c(.king, .hearts), c(.ace, .hearts)]).points, 30)
        XCTAssertEqual(MeldFinder.analyzeAdjacent([c(.king, .hearts), c(.ace, .hearts), c(.two, .hearts)]).points, 0, "K–A–2 never wraps")
        // A Joker stands for the card whose place it holds.
        XCTAssertEqual(MeldFinder.analyzeAdjacent([c(.two, .hearts), c(.three, .hearts), redJoker]).points, 9, "Joker = 4♥")
        XCTAssertEqual(MeldFinder.analyzeAdjacent([c(.two, .hearts), redJoker, c(.four, .hearts)]).points, 9, "Joker = 3♥")
        XCTAssertEqual(MeldFinder.analyzeAdjacent([redJoker, c(.two, .hearts), c(.three, .hearts)]).points, 15, "Joker = low A♥ (10)")
        XCTAssertEqual(MeldFinder.analyzeAdjacent([c(.two, .hearts), c(.five, .clubs), redJoker, c(.three, .hearts)]).points, 0)
        // Sets may be held in any order.
        XCTAssertEqual(MeldFinder.analyzeAdjacent([c(.queen, .clubs), c(.queen, .hearts), c(.queen, .spades)]).points, 30)
    }

    func testJokerBetweenTwoGroupsJoinsTheGroupBeforeIt() {
        // Reported: 8♦ 8♠ 🃏 9♣ 9♥ — the Joker was given to the 9s (27) although it follows the 8s.
        let joker = redJoker
        let middle = [c(.eight, .diamonds), c(.eight, .spades), joker, c(.nine, .clubs), c(.nine, .hearts)]
        let analysis = MeldFinder.analyzeAdjacent(middle)
        XCTAssertEqual(analysis.blocks.map(\.range), [0..<3])
        XCTAssertEqual(analysis.points, 24, "Three 8s")
        // Placed after the 9s instead, it completes the 9s.
        let after = [c(.eight, .diamonds), c(.eight, .spades), c(.nine, .clubs), c(.nine, .hearts), joker]
        XCTAssertEqual(MeldFinder.analyzeAdjacent(after).blocks.map(\.range), [2..<5])
        // With nothing to complete on its left, a Joker still opens the group after it.
        let leading = [c(.two, .clubs), joker, c(.nine, .clubs), c(.nine, .hearts)]
        XCTAssertEqual(MeldFinder.analyzeAdjacent(leading).blocks.map(\.range), [1..<4])
        // A Joker inside one long run is not split off: 5♥ 6♥ 🃏 8♥ 9♥ stays one run.
        let run = [c(.five, .hearts), c(.six, .hearts), joker, c(.eight, .hearts), c(.nine, .hearts)]
        XCTAssertEqual(MeldFinder.analyzeAdjacent(run).blocks.map(\.range), [0..<5])
        // A group the player locked (a legal meld they grouped) is respected.
        XCTAssertEqual(MeldFinder.analyzeAdjacent(middle, locked: [2..<5]).blocks.map(\.range), [2..<5])
    }

    func testBestSplitScoresMostOpeningPoints() {
        let hand = [c(.five, .hearts), c(.six, .hearts), c(.seven, .hearts), c(.eight, .hearts), c(.eight, .clubs), c(.eight, .spades)]
        let analysis = MeldFinder.analyzeAdjacent(hand)
        XCTAssertEqual(analysis.blocks.map(\.range), [0..<3, 3..<6])
        XCTAssertEqual(analysis.points, 18 + 24)
        let overlap = [c(.seven, .hearts), c(.eight, .hearts), c(.nine, .hearts), c(.nine, .clubs), c(.nine, .spades)]
        XCTAssertEqual(MeldFinder.analyzeAdjacent(overlap).points, 27, "The 27-point set beats the 24-point run sharing 9♥")
        // The Ace joins the richer block: Q♥ K♥ A♥ (30) + 2♥ 3♥ 4♥ (9) beats A♥ 2♥ 3♥ 4♥ (19).
        let ace = [c(.queen, .hearts), c(.king, .hearts), c(.ace, .hearts), c(.two, .hearts), c(.three, .hearts), c(.four, .hearts)]
        XCTAssertEqual(MeldFinder.analyzeAdjacent(ace).points, 30 + 9, "Q♥ K♥ A♥ (30) plus 2♥ 3♥ 4♥ (9)")
    }

    func testLockedGroupStaysOneBlock() {
        let hand = [c(.seven, .hearts), c(.eight, .hearts), c(.nine, .hearts), c(.nine, .clubs), c(.nine, .spades)]
        let grouped = MeldFinder.analyzeAdjacent(hand, locked: [0..<3])
        XCTAssertEqual(grouped.blocks.map(\.range), [0..<3])
        XCTAssertEqual(grouped.points, 24, "The grouped run keeps its 9♥")
        let six = [c(.five, .hearts), c(.six, .hearts), c(.seven, .hearts), c(.eight, .hearts), c(.nine, .hearts), c(.ten, .hearts)]
        XCTAssertEqual(MeldFinder.analyzeAdjacent(six, locked: [0..<6]).blocks.map(\.range), [0..<6], "A locked group is never split")
    }

    func testGroupedRunGrowsWithTheNextCardInSequence() {
        // Reported: 7♠ 8♠ 9♠ 10♠ (Group 2) J♠ 🃏 K♦ K♣ (Group 1) — the J♠ beside the run was left out.
        let hand = [c(.seven, .spades), c(.eight, .spades), c(.nine, .spades), c(.ten, .spades), c(.jack, .spades),
                    redJoker, c(.king, .diamonds), c(.king, .clubs)]
        let analysis = MeldFinder.analyzeAdjacent(hand, locked: [0..<4, 5..<8])
        XCTAssertEqual(analysis.blocks.map(\.range), [0..<5, 5..<8])
        XCTAssertEqual(analysis.points, 44 + 30, "7♠–J♠ is 44; the grouped 🃏 K♦ K♣ is 30")
        // A group is never cut, and one block never joins two groups.
        let twoRuns = [c(.five, .hearts), c(.six, .hearts), c(.seven, .hearts), c(.eight, .hearts), c(.nine, .hearts), c(.ten, .hearts)]
        XCTAssertEqual(MeldFinder.analyzeAdjacent(twoRuns, locked: [0..<3, 3..<6]).blocks.map(\.range), [0..<3, 3..<6])
        XCTAssertEqual(MeldFinder.analyzeAdjacent(twoRuns, locked: [1..<4]).blocks.map(\.range), [0..<6], "A group may grow on both sides")
    }

    func testThreeAdjacentJacksCountEvenWhenTwoOfThemWereGrouped() {
        // Reported: J♦ J♣ (a two-card manual group) J♥ 10♣ 5♦ 6♦ 7♦ — the Jacks were not boxed.
        let hand = [c(.jack, .diamonds), c(.jack, .clubs), c(.jack, .hearts), c(.ten, .clubs),
                    c(.five, .diamonds), c(.six, .diamonds), c(.seven, .diamonds)]
        let analysis = MeldFinder.analyzeAdjacent(hand)
        XCTAssertEqual(analysis.blocks.map(\.range), [0..<3, 4..<7])
        XCTAssertEqual(analysis.points, 30 + 18)
    }

    func testTwoBlocksBackToBackAndLongRuns() {
        let hand = [c(.queen, .hearts), c(.king, .hearts), c(.ace, .hearts), c(.nine, .clubs), c(.nine, .spades), c(.nine, .diamonds)]
        XCTAssertEqual(MeldFinder.analyzeAdjacent(hand).points, 57)
        let run = Rank.allCases.map { c($0, .spades) }
        XCTAssertEqual(MeldFinder.analyzeAdjacent(run).blocks.map(\.range), [0..<13])
        XCTAssertEqual(MeldFinder.analyzeAdjacent([]).points, 0)
    }
}
