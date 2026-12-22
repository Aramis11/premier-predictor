import Foundation

// Espejo de model/output/predictions.json

struct PredictionsFile: Codable {
    let generatedAt: Date
    let league: String
    let season: String
    let model: ModelInfo
    let teams: [String: TeamInfo]?
    let oddsSources: OddsSources?
    let upcoming: [Fixture]
    let standings: [StandingRow]
    let ratings: [TeamRating]
    let recent: [RecentResult]
    let tracking: Tracking
}

struct TeamInfo: Codable, Hashable {
    let short: String
    let crest: URL
}

struct OddsSources: Codable {
    let footballData: Bool
    let oddsApi: Bool
    let oddsApiRemaining: String?
}

/// Cuotas de una selección en todas las casas disponibles.
struct OddsSummary: Codable, Hashable {
    struct Book: Codable, Hashable {
        let name: String
        let price: Double
        let exchange: Bool
    }
    let best: Double
    let bestBook: String
    let avg: Double
    let books: [Book]
}

struct ModelInfo: Codable {
    let name: String
    let xi: Double
    let xgWeight: Double
    let matchesUsed: Int
    let matchesWithXg: Int
    let firstSeason: String
    let halfLifeDays: Int
    let homeAdvantage: Double
    let rho: Double
}

struct Probs: Codable, Hashable {
    let home: Double
    let draw: Double
    let away: Double
}

struct ScoreProb: Codable, Hashable {
    let home: Int
    let away: Int
    let p: Double
}

struct Prediction: Codable, Hashable {
    let home: Double
    let draw: Double
    let away: Double
    let xgHome: Double
    let xgAway: Double
    let over25: Double
    let btts: Double
    let topScores: [ScoreProb]
    let markets: [String: Double]
    let suggested: SuggestedBet?

    var probs: Probs { Probs(home: home, draw: draw, away: away) }
}

/// Combinación del mismo partido con cuota justa ≈ 2 (paga el doble).
struct SuggestedBet: Codable, Hashable {
    let legs: [String]
    let p: Double
    let odds: Double
    let legP: [String: Double]
}

/// Bajas y dudas de la próxima jornada (Fantasy PL) y su efecto en el ataque.
struct Absences: Codable, Hashable {
    struct Player: Codable, Hashable, Identifiable {
        var id: String { name }
        let name: String
        let position: String
        let status: String     // lesionado / sancionado / duda
        let chance: Int        // % de jugar
        let xg: Double
        let news: String
    }
    struct Team: Codable, Hashable {
        let multiplier: Double
        let xgShareMissing: Double
        let players: [Player]
    }
    let home: Team
    let away: Team
}

struct EloInfo: Codable, Hashable {
    let home: Int
    let away: Int
    let homeWinExpectancy: Double
}

struct Fixture: Codable, Identifiable, Hashable {
    let id: String
    let round: Int?
    let kickoff: Date
    let home: String
    let away: String
    let prediction: Prediction
    let market: Probs?
    let odds: [String: OddsSummary]?
    let absences: Absences?
    let elo: EloInfo

    enum Outcome: String, CaseIterable { case home, draw, away }

    /// Diferencia modelo − mercado del resultado con mayor ventaja (para detectar "valor").
    var bestEdge: (outcome: Outcome, edge: Double)? {
        guard let m = market else { return nil }
        let p = prediction
        let edges: [(Outcome, Double)] = [(.home, p.home - m.home), (.draw, p.draw - m.draw), (.away, p.away - m.away)]
        return edges.max { $0.1 < $1.1 }.map { ($0.0, $0.1) }
    }

    var favourite: Outcome {
        let p = prediction
        if p.home >= p.draw && p.home >= p.away { return .home }
        return p.away >= p.draw ? .away : .draw
    }
}

struct StandingRow: Codable, Identifiable, Hashable {
    var id: String { team }
    let position: Int
    let team: String
    let played: Int
    let won: Int
    let drawn: Int
    let lost: Int
    let gf: Int
    let ga: Int
    let gd: Int
    let points: Int
    let form: String
}

struct TeamRating: Codable, Identifiable, Hashable {
    var id: String { team }
    let team: String
    let position: Int
    let elo: Int
    let eloHistory: [Int]      // Elo tras cada partido de la temporada
    let eloRank: Int
    let goalsFor: Double       // goles que marcaría vs. un rival promedio (campo neutral)
    let goalsAgainst: Double   // goles que recibiría vs. un rival promedio
    let attackRank: Int
    let defenceRank: Int
    let winVsAverage: Double
    let drawVsAverage: Double
    let xgFor: Double?
    let xgAgainst: Double?
}

struct RecentResult: Codable, Identifiable, Hashable {
    var id: String { "\(date.timeIntervalSince1970)-\(home)-\(away)" }
    let date: Date
    let home: String
    let away: String
    let homeGoals: Int
    let awayGoals: Int
    let xgHome: Double?
    let xgAway: Double?
}

struct Tracking: Codable {
    struct Metrics: Codable, Hashable {
        let matches: Int
        let hits: Int
        let accuracy: Double
        let logLoss: Double
    }
    struct Band: Codable, Hashable, Identifiable {
        var id: String { label }
        let label: String
        let from: Double
        let to: Double
        let matches: Int
        let accuracy: Double
        let expected: Double

        func contains(_ p: Double) -> Bool { p >= from && (p < to || to >= 1) }
    }
    struct CalibrationBin: Codable, Hashable, Identifiable {
        var id: Double { from }
        let from: Double
        let to: Double
        let selections: Int
        let hitRate: Double

        func contains(_ p: Double) -> Bool { p >= from && (p < to || to >= 1) }
    }
    struct MarketStat: Codable, Hashable, Identifiable {
        var id: String { market }
        let market: String
        let matches: Int
        let accuracy: Double
    }
    struct Round: Codable, Hashable, Identifiable {
        var id: Int { round }
        let round: Int
        let model: Metrics?
        let market: Metrics?
    }
    struct Snapshot: Codable, Hashable {
        let home: Double
        let draw: Double
        let away: Double
        let xgHome: Double
        let xgAway: Double
        let over25: Double
        let btts: Double
        let topScore: ScoreProb

        var probs: Probs { Probs(home: home, draw: draw, away: away) }
    }
    struct Score: Codable, Hashable {
        let homeGoals: Int
        let awayGoals: Int
    }
    struct TrackedMatch: Codable, Hashable, Identifiable {
        let id: String
        let round: Int?
        let kickoff: Date
        let home: String
        let away: String
        let source: String          // "live" = registrada antes del partido; "backfill" = reconstruida
        let prediction: Snapshot
        let market: Probs?
        let result: Score
        let outcome: Fixture.Outcome
        let pick: Fixture.Outcome
        let hit: Bool
    }

    let model: Metrics?
    let modelSameMatches: Metrics?
    let market: Metrics?
    let over25Accuracy: Double
    let bttsAccuracy: Double
    let exactScoreHits: Int
    let liveMatches: Int
    let pending: Int
    let confidence: [Band]
    let calibration: [CalibrationBin]
    let marketStats: [MarketStat]
    let suggestedStats: SuggestedStats?

    struct SuggestedStats: Codable, Hashable {
        let matches: Int
        let hits: Int
        let accuracy: Double
        let avgOdds: Double
    }
    let rounds: [Round]
    let matches: [TrackedMatch]
}

extension Fixture.Outcome: Codable {}

extension JSONDecoder {
    static let predictions: JSONDecoder = {
        let d = JSONDecoder()
        let iso = ISO8601DateFormatter()
        let london = DateFormatter()
        london.locale = Locale(identifier: "en_US_POSIX")
        london.timeZone = TimeZone(identifier: "Europe/London")
        london.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        d.dateDecodingStrategy = .custom { decoder in
            let s = try decoder.singleValueContainer().decode(String.self)
            if let date = iso.date(from: s) ?? london.date(from: s) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Fecha inválida: \(s)"))
        }
        return d
    }()
}
