import Foundation

public enum MatchRoundKind: String, Codable, Sendable {
    case regular, extraKonkan, finalKonkan, singleKonkan
}

public enum MatchRole: String, Codable, Sendable {
    case standard, extraOptional, guaranteed, pointsOptional, forcedKonkan
}

public struct MatchRoundOutcome: Equatable, Sendable {
    public let penalties: [Int]
    public let sidePenalties: [Int]
    public let winnerSide: Int?
    public let pointsChallengeSucceeded: Bool?
}

/// The match uses stable seats throughout; opposite partners share a side and its total.
public struct MatchRound: Sendable {
    public let configuration: MatchConfiguration
    public let number: Int
    public let kind: MatchRoundKind
    public let roles: [MatchRole]
    public let initialContracts: [RoundContract]
    public let guaranteedSide: Int?
    public let gaps: [Int]
    public var dealBatchSize: Int { kind == .finalKonkan || kind == .singleKonkan ? 2 : 3 }

    public init(configuration: MatchConfiguration, number: Int, seatScores: [Int]) throws {
        try configuration.validatePlayerCount(seatScores.count)
        guard (1...configuration.effectiveRoundCount).contains(number), seatScores.allSatisfy({ $0 >= 0 }) else {
            throw GameError.invalidSetup("Invalid match round or penalty total.")
        }
        self.configuration = configuration
        self.number = number
        let sides = try configuration.sidePenalties(seatScores)
        // Equal leaders use the first stable side as the guaranteed player/partnership.
        let leader = sides.indices.min(by: { sides[$0] < sides[$1] })!
        gaps = try seatScores.indices.map { sides[try configuration.sideID(for: $0)] - sides[leader] }
        let resolvedKind: MatchRoundKind
        if configuration.mode == .singleKonkan { resolvedKind = .singleKonkan }
        else if configuration.effectiveRoundCount == 1 { resolvedKind = .regular }
        else if number == configuration.effectiveRoundCount { resolvedKind = .finalKonkan }
        else if number == configuration.effectiveRoundCount - 1 { resolvedKind = .extraKonkan }
        else { resolvedKind = .regular }
        kind = resolvedKind
        guaranteedSide = resolvedKind == .finalKonkan ? leader : nil
        let resolvedRoles: [MatchRole] = try seatScores.indices.map { seat in
            let side = try configuration.sideID(for: seat)
            switch resolvedKind {
            case .regular: return .standard
            case .singleKonkan: return .forcedKonkan
            case .extraKonkan: return sides[side] > sides[leader] ? .extraOptional : .standard
            case .finalKonkan:
                if side == leader { return .guaranteed }
                return sides[side] - sides[leader] > 100 ? .forcedKonkan : .pointsOptional
            }
        }
        roles = resolvedRoles
        initialContracts = resolvedRoles.map { $0 == .forcedKonkan ? .konkan() : .standard }
    }

    public func canDeclareKonkan(seat: Int) -> Bool {
        roles.indices.contains(seat) && (roles[seat] == .extraOptional || roles[seat] == .pointsOptional)
    }

    /// A round finisher and a match winner can differ: a points challenger must cover the gap.
    public func resolve(result: RoundResult, players: [Player]) throws -> MatchRoundOutcome {
        guard players.count == roles.count, result.penalties.count == roles.count,
              players.indices.contains(result.winnerIndex) else {
            throw GameError.invalidSetup("Round results must contain every match seat.")
        }
        let finisher = result.winnerIndex
        let finishingSide = try configuration.sideID(for: finisher)
        var penalties = result.penalties
        if configuration.teams == .oppositePairs {
            for side in 0..<2 {
                let seats = try players.indices.filter { try configuration.sideID(for: $0) == side }
                let total = side == finishingSide ? 0 : seats.allSatisfy({ !players[$0].isOpen }) ? (result.isPerfect ? 200 : 100) : seats.reduce(0) { $0 + result.penalties[$1] }
                // One team ledger entry, carried by its first stable seat; never charge it twice.
                for seat in seats { penalties[seat] = 0 }
                penalties[seats[0]] = total
            }
        }
        var winner: Int?
        var challenge: Bool?
        switch kind {
        case .regular:
            if number == configuration.effectiveRoundCount { winner = finishingSide }
        case .extraKonkan: break
        case .singleKonkan: winner = finishingSide
        case .finalKonkan:
            guard let guarantee = guaranteedSide else { throw GameError.invalidSetup("The final round needs a guaranteed side.") }
            if result.isKonkan || finishingSide == guarantee { winner = finishingSide }
            else {
                let remaining = try players.indices.filter { try configuration.sideID(for: $0) == guarantee }.reduce(0) { $0 + players[$1].penalty }
                let succeeded = remaining >= gaps[finisher]
                challenge = succeeded
                winner = succeeded ? finishingSide : guarantee
            }
        }
        return MatchRoundOutcome(penalties: penalties, sidePenalties: try configuration.sidePenalties(penalties), winnerSide: winner, pointsChallengeSucceeded: challenge)
    }
}
