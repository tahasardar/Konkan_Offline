import XCTest
@testable import KonkanCore

/// Match choices confirmed by the table's rules: bounded round count and opposite-seat teams.
final class MatchConfigurationTests: XCTestCase {
    private let modes: [MatchMode] = [.fixedRounds, .singleKonkan]

    func testDefaultStartsAnEightRoundIndividualMatch() throws {
        let configuration = try MatchConfiguration()
        XCTAssertEqual(configuration, .standard)
        XCTAssertEqual(configuration.mode, .fixedRounds)
        XCTAssertEqual(configuration.teams, .individuals)
        XCTAssertEqual(configuration.roundCount, 8)
        XCTAssertEqual(configuration.effectiveRoundCount, 8)
        XCTAssertNoThrow(try configuration.validatePlayerCount(2))
    }

    func testEverySelectableFixedLengthEndsAtTheSelectedRound() throws {
        for rounds in 1...8 {
            let configuration = try MatchConfiguration(roundCount: rounds)
            XCTAssertEqual(configuration.roundCount, rounds)
            XCTAssertEqual(configuration.effectiveRoundCount, rounds)
        }
    }

    func testRoundCountsOutsideOneThroughEightAreRejected() {
        for mode in modes {
            for rounds in [Int.min, 0, 9, Int.max] {
                XCTAssertThrowsError(try MatchConfiguration(mode: mode, roundCount: rounds))
            }
        }
    }

    func testStandaloneKonkanAlwaysHasExactlyOneEffectiveRound() throws {
        for rounds in 1...8 {
            let configuration = try MatchConfiguration(mode: .singleKonkan, roundCount: rounds)
            XCTAssertEqual(configuration.effectiveRoundCount, 1)
        }
    }

    func testBothModesSupportTwoThreeAndFourIndividualPlayers() throws {
        for mode in modes {
            let configuration = try MatchConfiguration(mode: mode)
            for count in 2...4 { XCTAssertNoThrow(try configuration.validatePlayerCount(count)) }
            for count in [0, 1, 5] { XCTAssertThrowsError(try configuration.validatePlayerCount(count)) }
        }
    }

    func testOppositePartnersRequireExactlyFourPlayersInEitherMode() throws {
        for mode in modes {
            let configuration = try MatchConfiguration(mode: mode, teams: .oppositePairs)
            XCTAssertNoThrow(try configuration.validatePlayerCount(4))
            for count in [0, 1, 2, 3, 5] { XCTAssertThrowsError(try configuration.validatePlayerCount(count)) }
        }
    }

    func testPartnersAreOppositeSeatsRatherThanNeighbors() throws {
        let configuration = try MatchConfiguration(teams: .oppositePairs)
        XCTAssertEqual(try [0, 1, 2, 3].map { try configuration.sideID(for: $0) }, [0, 1, 0, 1])
        let standalone = try MatchConfiguration(mode: .singleKonkan, teams: .oppositePairs)
        XCTAssertEqual(try standalone.sideID(for: 0), try configuration.sideID(for: 2))
        XCTAssertEqual(try standalone.sideID(for: 1), try configuration.sideID(for: 3))
        XCTAssertNotEqual(try configuration.sideID(for: 0), try configuration.sideID(for: 1))
    }

    func testIndividualSeatsKeepSeparateScoringIdentities() throws {
        let configuration = try MatchConfiguration()
        XCTAssertEqual(try [0, 1, 2, 3].map { try configuration.sideID(for: $0) }, [0, 1, 2, 3])
    }

    func testUnknownSeatsCannotBecomeScoringSides() throws {
        for teams in [MatchTeams.individuals, .oppositePairs] {
            let configuration = try MatchConfiguration(teams: teams)
            for seat in [Int.min, -1, 4, Int.max] { XCTAssertThrowsError(try configuration.sideID(for: seat)) }
        }
    }

    func testIndividualPenaltiesStayInStableSeatOrder() throws {
        let configuration = try MatchConfiguration()
        XCTAssertEqual(try configuration.sidePenalties([0, 200]), [0, 200])
        XCTAssertEqual(try configuration.sidePenalties([3, 100, 18]), [3, 100, 18])
        XCTAssertEqual(try configuration.sidePenalties([3, 100, 18, 9]), [3, 100, 18, 9])
    }

    func testTeamPenaltiesCombineOppositePartnersExactlyOnce() throws {
        for mode in modes {
            let configuration = try MatchConfiguration(mode: mode, teams: .oppositePairs)
            XCTAssertEqual(try configuration.sidePenalties([3, 100, 18, 9]), [21, 109])
            XCTAssertEqual(try configuration.sidePenalties([0, 200, 18, 100]), [18, 300])
            XCTAssertEqual(try configuration.sidePenalties([0, 0, 0, 0]), [0, 0])
        }
    }

    func testScoreListsMustDescribeALegalTable() throws {
        let individual = try MatchConfiguration()
        let pairs = try MatchConfiguration(teams: .oppositePairs)
        for penalties in [[], [100], [1, 2, 3, 4, 5]] {
            XCTAssertThrowsError(try individual.sidePenalties(penalties))
            XCTAssertThrowsError(try pairs.sidePenalties(penalties))
        }
        XCTAssertThrowsError(try pairs.sidePenalties([0, 100]))
        XCTAssertThrowsError(try pairs.sidePenalties([0, 100, 18]))
    }

    func testSavedConfigurationPreservesModeLengthAndPartners() throws {
        for mode in modes {
            for teams in [MatchTeams.individuals, .oppositePairs] {
                let original = try MatchConfiguration(mode: mode, roundCount: 6, teams: teams)
                let restored = try JSONDecoder().decode(MatchConfiguration.self, from: JSONEncoder().encode(original))
                XCTAssertEqual(restored, original)
                XCTAssertEqual(restored.effectiveRoundCount, mode == .singleKonkan ? 1 : 6)
            }
        }
    }

    func testSavedConfigurationCannotBypassRoundLimitValidation() throws {
        let encoded = try JSONEncoder().encode(MatchConfiguration.standard)
        for rounds in [0, 9] {
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            object["roundCount"] = rounds
            let invalid = try JSONSerialization.data(withJSONObject: object)
            XCTAssertThrowsError(try JSONDecoder().decode(MatchConfiguration.self, from: invalid))
        }
    }
}
