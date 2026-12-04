import XCTest
@testable import KonkanCore

final class MatchRulesTests: XCTestCase {
    private func players(leaderPoints: Int, count: Int = 4) -> [Player] {
        // Closed leader's actual cards differ from the100-point unopened penalty.
        let ranks = leaderPoints == 50 ? [10, 11, 12, 13, 1] : [9, 11, 12, 13, 1]
        let leader = ranks.enumerated().map { Card(id: 200 + $0.offset, rank: Rank(rawValue: $0.element)!, suit: .hearts) }
        return (0..<count).map { Player(id: $0, name: "Seat \($0)", hand: $0 == 0 ? leader : []) }
    }

    func testDefaultEightRoundsReserveTheFinalTwoForSpecialRules() throws {
        for round in 1...6 {
            let policy = try MatchRound(configuration: .standard, number: round, seatScores: [200, 250, 320, 400])
            XCTAssertEqual(policy.kind, .regular)
            XCTAssertEqual(policy.roles, Array(repeating: .standard, count: 4))
            XCTAssertEqual(policy.dealBatchSize, 3)
            XCTAssertNil(policy.guaranteedSide)
        }
        let extra = try MatchRound(configuration: .standard, number: 7, seatScores: [200, 250, 320, 400])
        XCTAssertEqual(extra.kind, .extraKonkan)
        XCTAssertEqual(extra.roles, [.standard, .extraOptional, .extraOptional, .extraOptional])
        XCTAssertEqual(extra.initialContracts, Array(repeating: .standard, count: 4))
        XCTAssertFalse(extra.canDeclareKonkan(seat: 0)); XCTAssertTrue(extra.canDeclareKonkan(seat: 3))
        XCTAssertEqual(extra.dealBatchSize, 3)
        XCTAssertEqual(try MatchRound(configuration: .standard, number: 8, seatScores: [200, 250, 320, 400]).kind, .finalKonkan)
    }

    func testFiveRoundSelectionMovesSpecialRoundsToFourAndFive() throws {
        let configuration = try MatchConfiguration(roundCount: 5)
        XCTAssertEqual(try MatchRound(configuration: configuration, number: 3, seatScores: [0, 100]).kind, .regular)
        XCTAssertEqual(try MatchRound(configuration: configuration, number: 4, seatScores: [0, 100]).kind, .extraKonkan)
        XCTAssertEqual(try MatchRound(configuration: configuration, number: 5, seatScores: [0, 100]).kind, .finalKonkan)
    }

    func testOneRoundPointsMatchAndStandaloneKonkanHaveDifferentContracts() throws {
        let points = try MatchRound(configuration: MatchConfiguration(roundCount: 1), number: 1, seatScores: [0, 0])
        XCTAssertEqual(points.kind, .regular)
        XCTAssertEqual(points.roles, [.standard, .standard])
        XCTAssertEqual(points.initialContracts, [.standard, .standard])
        XCTAssertNil(points.guaranteedSide)
        XCTAssertFalse(points.canDeclareKonkan(seat: 0)); XCTAssertFalse(points.canDeclareKonkan(seat: 1))
        let standalone = try MatchRound(configuration: MatchConfiguration(mode: .singleKonkan), number: 1, seatScores: [0, 0, 0])
        XCTAssertEqual(standalone.kind, .singleKonkan)
        XCTAssertEqual(standalone.roles, [.forcedKonkan, .forcedKonkan, .forcedKonkan])
        XCTAssertTrue(standalone.initialContracts.allSatisfy(\.requiresKonkan))
        XCTAssertNil(standalone.guaranteedSide)
        XCTAssertEqual(points.dealBatchSize, 3); XCTAssertEqual(standalone.dealBatchSize, 2)
        XCTAssertFalse(standalone.canDeclareKonkan(seat: 1), "An already-forced contract is not an optional declaration")
        let players = (0..<2).map { Player(id: $0, name: "Seat \($0)", hand: []) }
        for finisher in 0..<2 {
            let penalties = (0..<2).map { $0 == finisher ? 0 : 100 }
            let outcome = try points.resolve(result: RoundResult(winnerIndex: finisher, isPerfect: false, penalties: penalties), players: players)
            XCTAssertEqual(outcome.winnerSide, finisher)
            XCTAssertEqual(outcome.penalties, penalties)
            XCTAssertNil(outcome.pointsChallengeSucceeded)
        }
    }

    func testFinalRolesUseInclusiveHundredPointGapBoundary() throws {
        let policy = try MatchRound(configuration: .standard, number: 8, seatScores: [200, 300, 301, 400])
        XCTAssertEqual(policy.guaranteedSide, 0)
        XCTAssertEqual(policy.gaps, [0, 100, 101, 200])
        XCTAssertEqual(policy.roles, [.guaranteed, .pointsOptional, .forcedKonkan, .forcedKonkan])
        XCTAssertEqual(policy.initialContracts.map(\.requiresKonkan), [false, false, true, true])
        XCTAssertTrue(policy.canDeclareKonkan(seat: 1))
        XCTAssertFalse(policy.canDeclareKonkan(seat: 0)); XCTAssertFalse(policy.canDeclareKonkan(seat: 2))
        XCTAssertFalse(policy.canDeclareKonkan(seat: -1)); XCTAssertFalse(policy.canDeclareKonkan(seat: 4))
    }

    func testFiftyPointChallengeSucceedsExactlyAtFiftyAndFailsAtFortyNine() throws {
        let policy = try MatchRound(configuration: .standard, number: 8, seatScores: [200, 250, 320, 400])
        let result = RoundResult(winnerIndex: 1, isPerfect: false, penalties: [100, 0, 100, 100])
        for points in [49, 50] {
            let outcome = try policy.resolve(result: result, players: players(leaderPoints: points))
            XCTAssertEqual(outcome.winnerSide, points == 50 ? 1 : 0)
            XCTAssertEqual(outcome.pointsChallengeSucceeded, points == 50)
            XCTAssertEqual(outcome.penalties, [100, 0, 100, 100], "Eligibility uses actual remaining cards, not the closed player's100-point result")
        }
    }

    func testKonkanWinsOutrightAndGuaranteeWinsWhenItFinishes() throws {
        let policy = try MatchRound(configuration: .standard, number: 8, seatScores: [200, 250, 320, 400])
        let konkan = try policy.resolve(result: RoundResult(winnerIndex: 2, isPerfect: false, penalties: [100, 100, 0, 100], isKonkan: true), players: players(leaderPoints: 49))
        XCTAssertEqual(konkan.winnerSide, 2); XCTAssertNil(konkan.pointsChallengeSucceeded)
        let guaranteed = try policy.resolve(result: RoundResult(winnerIndex: 0, isPerfect: false, penalties: [0, 100, 100, 100]), players: players(leaderPoints: 49))
        XCTAssertEqual(guaranteed.winnerSide, 0); XCTAssertNil(guaranteed.pointsChallengeSucceeded)
    }

    func testRegularAndExtraRoundsDoNotEndTheWholeMatch() throws {
        for number in [1, 7] {
            let policy = try MatchRound(configuration: .standard, number: number, seatScores: [200, 250])
            let outcome = try policy.resolve(result: RoundResult(winnerIndex: 1, isPerfect: true, penalties: [200, 0], isKonkan: true), players: players(leaderPoints: 49, count: 2))
            XCTAssertNil(outcome.winnerSide); XCTAssertNil(outcome.pointsChallengeSucceeded)
            XCTAssertEqual(outcome.penalties, [200, 0])
        }
    }

    func testOppositeTeamsDetermineRolesFromTheirCombinedScores() throws {
        let configuration = try MatchConfiguration(roundCount: 5, teams: .oppositePairs)
        let extra = try MatchRound(configuration: configuration, number: 4, seatScores: [60, 110, 140, 140])
        XCTAssertEqual(extra.roles, [.standard, .extraOptional, .standard, .extraOptional])
        let final = try MatchRound(configuration: configuration, number: 5, seatScores: [60, 110, 140, 140])
        XCTAssertEqual(final.guaranteedSide, 0)
        XCTAssertEqual(final.gaps, [0, 50, 0, 50])
        XCTAssertEqual(final.roles, [.guaranteed, .pointsOptional, .guaranteed, .pointsOptional])
        let forced = try MatchRound(configuration: configuration, number: 5, seatScores: [60, 160, 140, 141])
        XCTAssertEqual(forced.roles, [.guaranteed, .forcedKonkan, .guaranteed, .forcedKonkan])
    }

    func testEitherPartnerFinishingZerosBothPartnersAndWinsTheStandaloneGame() throws {
        let configuration = try MatchConfiguration(mode: .singleKonkan, teams: .oppositePairs)
        let policy = try MatchRound(configuration: configuration, number: 1, seatScores: [0, 0, 0, 0])
        for finisher in 0...3 {
            let result = RoundResult(winnerIndex: finisher, isPerfect: false, penalties: [40, 100, 18, 9], isKonkan: true)
            let outcome = try policy.resolve(result: result, players: players(leaderPoints: 49))
            XCTAssertEqual(outcome.winnerSide, finisher % 2)
            XCTAssertEqual(outcome.penalties, finisher % 2 == 0 ? [0, 100, 0, 0] : [100, 0, 0, 0])
            XCTAssertEqual(outcome.sidePenalties, finisher % 2 == 0 ? [0, 100] : [100, 0])
        }
    }

    func testTeamPointsChallengeAddsBothGuaranteedPartnersRemainingCards() throws {
        let configuration = try MatchConfiguration(teams: .oppositePairs)
        let policy = try MatchRound(configuration: configuration, number: 8, seatScores: [60, 110, 140, 140])
        for total in [49, 50] {
            // Side0 has25 +24/25 actual points, although both players have100 penalties as unopened losers.
            var seats = players(leaderPoints: 49)
            seats[0].hand = [Card(id: 300, rank: .king, suit: .hearts), Card(id: 301, rank: .ten, suit: .hearts), Card(id: 302, rank: .five, suit: .hearts)]
            seats[2].hand = [Card(id: 303, rank: .king, suit: .clubs), Card(id: 304, rank: .ten, suit: .clubs), Card(id: 305, rank: total == 50 ? .five : .four, suit: .clubs)]
            let outcome = try policy.resolve(result: RoundResult(winnerIndex: 3, isPerfect: false, penalties: [100, 18, 100, 0]), players: seats)
            XCTAssertEqual(outcome.winnerSide, total == 50 ? 1 : 0)
            XCTAssertEqual(outcome.pointsChallengeSucceeded, total == 50)
            XCTAssertEqual(outcome.penalties, [100, 0, 0, 0])
            XCTAssertEqual(outcome.sidePenalties, [100, 0])
        }
    }

    func testTiedLeadersUseTheFirstStableSideWithoutInventingForcedGaps() throws {
        let extra = try MatchRound(configuration: .standard, number: 7, seatScores: [200, 200, 200, 200])
        XCTAssertEqual(extra.roles, Array(repeating: .standard, count: 4))
        let final = try MatchRound(configuration: .standard, number: 8, seatScores: [200, 200, 200, 200])
        XCTAssertEqual(final.guaranteedSide, 0)
        XCTAssertEqual(final.gaps, [0, 0, 0, 0])
        XCTAssertEqual(final.roles, [.guaranteed, .pointsOptional, .pointsOptional, .pointsOptional])
        let teams = try MatchRound(configuration: MatchConfiguration(teams: .oppositePairs), number: 8, seatScores: [60, 110, 140, 90])
        XCTAssertEqual(teams.guaranteedSide, 0)
        XCTAssertEqual(teams.roles, [.guaranteed, .pointsOptional, .guaranteed, .pointsOptional])
    }

    func testInvalidRoundNumberScoresOrResultShapeAreRejected() throws {
        for number in [0, 9] { XCTAssertThrowsError(try MatchRound(configuration: .standard, number: number, seatScores: [0, 0])) }
        XCTAssertThrowsError(try MatchRound(configuration: .standard, number: 1, seatScores: [-1, 0]))
        let policy = try MatchRound(configuration: .standard, number: 8, seatScores: [0, 100])
        XCTAssertThrowsError(try policy.resolve(result: RoundResult(winnerIndex: 2, isPerfect: false, penalties: [0, 100]), players: players(leaderPoints: 49, count: 2)))
        XCTAssertThrowsError(try policy.resolve(result: RoundResult(winnerIndex: 0, isPerfect: false, penalties: [0]), players: players(leaderPoints: 49, count: 2)))
    }
    func testTwoClosedOpponentsPayOneTeamPenaltyForNormalWinOrTrueHand() throws {
        let policy = try MatchRound(configuration: MatchConfiguration(teams: .oppositePairs), number: 1, seatScores: [0, 0, 0, 0])
        for hand in [false, true] {
            let outcome = try policy.resolve(result: RoundResult(winnerIndex: 1, isPerfect: hand, penalties: [hand ? 200 : 100, 0, hand ? 200 : 100, 100]), players: players(leaderPoints: 49))
            XCTAssertEqual(outcome.sidePenalties, [hand ? 200 : 100, 0])
            XCTAssertEqual(outcome.penalties.reduce(0, +), hand ? 200 : 100)
            XCTAssertEqual(outcome.penalties[1], 0); XCTAssertEqual(outcome.penalties[3], 0)
        }
    }

    func testMixedLosingTeamPaysOpenedCardsPlusTheSingleClosedPenalty() throws {
        let policy = try MatchRound(configuration: MatchConfiguration(teams: .oppositePairs), number: 1, seatScores: [0, 0, 0, 0])
        var seats = players(leaderPoints: 49)
        seats[2] = Player(id: 2, name: "Opened", hand: [Card(id: 401, rank: .king, suit: .clubs), Card(id: 402, rank: .ten, suit: .clubs)], isOpen: true, hasLaidCards: true)
        let outcome = try policy.resolve(result: RoundResult(winnerIndex: 1, isPerfect: false, penalties: [100, 0, 20, 100]), players: seats)
        XCTAssertEqual(outcome.sidePenalties, [120, 0])
        XCTAssertEqual(outcome.penalties, [120, 0, 0, 0])
    }

}
