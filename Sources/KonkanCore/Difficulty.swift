import Foundation

/// How strongly the computer opponents play. Every level only ever makes legal moves.
public enum Difficulty: String, CaseIterable, Codable, Sendable, Identifiable {
    case easy, hard, veryHard
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .easy: "Easy"
        case .hard: "Hard"
        case .veryHard: "Very hard"
        }
    }
    public var summary: String {
        switch self {
        case .easy: "Relaxed opponents: they miss chances and throw careless cards."
        case .hard: "Solid opponents: they meld, add and take Jokers whenever they can."
        case .veryHard: "Sharp opponents: they plan ahead and avoid feeding you useful cards."
        }
    }
}
