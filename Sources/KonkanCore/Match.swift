import Foundation

/// A one-round points match and a one-round Konkan game are distinct modes.
public enum MatchMode: String, CaseIterable, Codable, Sendable {
    case fixedRounds
    case singleKonkan
}

public enum MatchTeams: String, CaseIterable, Codable, Sendable {
    case individuals
    case oppositePairs
}

/// Confirmed match setup only. Special-round eligibility and victory policies are separate rules.
public struct MatchConfiguration: Hashable, Codable, Sendable {
    public let mode: MatchMode
    /// The selected points-match length is retained when switching to the single-Konkan mode.
    public let roundCount: Int
    public let teams: MatchTeams

    public static let standard = try! MatchConfiguration()

    public init(mode: MatchMode = .fixedRounds, roundCount: Int = 8, teams: MatchTeams = .individuals) throws {
        guard (1...8).contains(roundCount) else {
            throw GameError.invalidSetup("Choose between 1 and 8 rounds.")
        }
        self.mode = mode
        self.roundCount = roundCount
        self.teams = teams
    }

    public var effectiveRoundCount: Int { mode == .singleKonkan ? 1 : roundCount }

    public func validatePlayerCount(_ playerCount: Int) throws {
        guard (2...4).contains(playerCount) else {
            throw GameError.invalidSetup("Konkan requires two to four players.")
        }
        guard teams != .oppositePairs || playerCount == 4 else {
            throw GameError.invalidSetup("Opposite partnerships require exactly four players.")
        }
    }

    /// Stable seats identify sides independently of a view's display order.
    /// Opposite partners are seats 0 + 2 on side 0, and 1 + 3 on side 1.
    public func sideID(for seatID: Int) throws -> Int {
        guard (0...3).contains(seatID) else {
            throw GameError.invalidSetup("A player seat must be between 0 and 3.")
        }
        return teams == .oppositePairs ? seatID % 2 : seatID
    }

    /// Input is indexed by stable seat ID (0..<playerCount), not a rotated table display.
    /// Individual scores remain in that order; partnership scores are [seat0 + seat2, seat1 + seat3].
    /// This helper adds scores only; it does not resolve a winner or a tie.
    public func sidePenalties(_ seatPenalties: [Int]) throws -> [Int] {
        try validatePlayerCount(seatPenalties.count)
        guard teams == .oppositePairs else { return seatPenalties }
        let even = seatPenalties[0].addingReportingOverflow(seatPenalties[2])
        let odd = seatPenalties[1].addingReportingOverflow(seatPenalties[3])
        guard !even.overflow, !odd.overflow else {
            throw GameError.invalidSetup("Side penalties exceed the supported integer range.")
        }
        return [even.partialValue, odd.partialValue]
    }

    private enum CodingKeys: String, CodingKey { case mode, roundCount, teams }

    /// Persisted configurations pass the same validation as new match setup.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(mode: container.decode(MatchMode.self, forKey: .mode),
                      roundCount: container.decode(Int.self, forKey: .roundCount),
                      teams: container.decode(MatchTeams.self, forKey: .teams))
    }
}
