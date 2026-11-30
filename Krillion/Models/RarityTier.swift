import SwiftUI

/// How rare a correct answer is. Rarer answers score more points and dive deeper.
/// The scale runs from 10 (very common) to 100 (one in a krillion), like the web game.
/// Rarity is always measured against the other answers to the same prompt.
enum RarityTier: Int, CaseIterable, Codable, Comparable {
    case plankton = 10
    case shrimp = 25
    case squid = 40
    case shark = 60
    case whale = 80
    case oneInAKrillion = 100

    var points: Int { rawValue }

    var name: String {
        switch self {
        case .plankton: "Plankton"
        case .shrimp: "Shrimp"
        case .squid: "Squid"
        case .shark: "Shark"
        case .whale: "Whale"
        case .oneInAKrillion: "One in a Krillion"
        }
    }

    var emoji: String {
        switch self {
        case .plankton: "🦠"
        case .shrimp: "🦐"
        case .squid: "🦑"
        case .shark: "🦈"
        case .whale: "🐋"
        case .oneInAKrillion: "✨"
        }
    }

    var color: Color {
        switch self {
        case .plankton: .gray
        case .shrimp: .mint
        // Bright enough to read on the dark ocean screens (Squid used to be the
        // same teal as the background).
        case .squid: .teal
        case .shark: .blue
        case .whale: .purple
        case .oneInAKrillion: .yellow
        }
    }

    /// Text colour that stays readable on a solid `color` badge.
    var badgeTextColor: Color {
        switch self {
        case .shrimp, .squid, .oneInAKrillion: .black
        case .plankton, .shark, .whale: .white
        }
    }

    /// Short label for tight spaces, e.g. "Krillion +100".
    var shortName: String { self == .oneInAKrillion ? "Krillion" : name }

    /// Maps an answer's position among its question's answers (0 = most common,
    /// approaching 1 = rarest) to a tier. Most answers land in the middle tiers;
    /// only the rarest tenth of a question's answers are a Krillion.
    static func from(percentile p: Double) -> RarityTier {
        switch p {
        case ..<0.2: .plankton
        case ..<0.4: .shrimp
        case ..<0.6: .squid
        case ..<0.75: .shark
        case ..<0.9: .whale
        default: .oneInAKrillion
        }
    }

    /// Maps a Wikidata popularity rank within one question (1 = best known) to a
    /// tier. Players' guesses bunch up on the famous few, so the cutoffs are
    /// absolute ranks: the top 5 are Plankton, anything past 50th is a Krillion.
    static func from(popularityRank rank: Int) -> RarityTier {
        switch rank {
        case ...5: .plankton
        case 6...12: .shrimp
        case 13...22: .squid
        case 23...35: .shark
        case 36...50: .whale
        default: .oneInAKrillion
        }
    }

    static func < (lhs: RarityTier, rhs: RarityTier) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// A valid answer and how rare it is. Shown after a prompt as
/// "rarer treasure ye missed" so players learn new answers.
struct RareAnswer: Identifiable, Hashable {
    var id: String { answer }
    let answer: String
    let tier: RarityTier
}
