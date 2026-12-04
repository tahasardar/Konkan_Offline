import Foundation

/// An injected player objective. Match roles and special-round scoring are resolved elsewhere.
public enum RoundContract: Hashable, Codable, Sendable {
    case standard
    case konkan(maxDiscardPickups: Int? = nil, ta7shiAllowance: Int = 1)

    public var requiresKonkan: Bool { if case .konkan = self { true } else { false } }
    public var maxDiscardPickups: Int? {
        if case .konkan(let maximum, _) = self { maximum } else { nil }
    }
    public var ta7shiAllowance: Int {
        if case .konkan(_, let allowance) = self { allowance } else { 0 }
    }
    public func validate() throws {
        if let maximum = maxDiscardPickups, maximum < 0 {
            throw GameError.invalidRoundContract("A discard pickup limit cannot be negative.")
        }
        guard (0...1).contains(ta7shiAllowance) else {
            throw GameError.invalidRoundContract("A Konkan contract permits at most one pre-opening Ta7shi card.")
        }
    }
}

public struct RoundProgress: Hashable, Codable, Sendable {
    public var discardPickups: Int
    public var usedPreOpeningTa7shi: Int
    public init(discardPickups: Int = 0, usedPreOpeningTa7shi: Int = 0) {
        self.discardPickups = discardPickups
        self.usedPreOpeningTa7shi = usedPreOpeningTa7shi
    }
    func validate(for contract: RoundContract) throws {
        try contract.validate()
        guard discardPickups >= 0, (0...1).contains(usedPreOpeningTa7shi),
              !contract.requiresKonkan || usedPreOpeningTa7shi <= contract.ta7shiAllowance else {
            throw GameError.invalidRoundContract("The round's pickup or Ta7shi progress is invalid.")
        }
    }
}

/// Structural finish only; Game separately enforces the 51-point opening and final discard.
public enum KonkanLayout {
    public static func isValid(melds: [Meld], usedPreOpeningTa7shi: Int = 0) -> Bool {
        guard (0...1).contains(usedPreOpeningTa7shi) else { return false }
        let finalSize = usedPreOpeningTa7shi == 0 ? 4 : 3
        let cards = melds.flatMap(\.cards)
        guard cards.count == 10 + finalSize, Set(cards.map(\.id)).count == cards.count,
              melds.contains(where: { $0.cards.count == finalSize }) else { return false }
        return melds.allSatisfy { (try? MeldValidator.validate($0)) != nil }
    }
}
