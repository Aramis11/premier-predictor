import Charts
import SwiftUI

struct TeamDetailView: View {
    @Environment(DataStore.self) private var store
    let rating: TeamRating

    private var standing: StandingRow? { store.standing(for: rating.team) }
    private var teamCount: Int { store.data?.ratings.count ?? 20 }

    private var nextFixtures: [Fixture] {
        (store.data?.upcoming ?? []).filter { $0.home == rating.team || $0.away == rating.team }.prefix(5).map { $0 }
    }

    private var trackRecord: (hits: Int, total: Int) {
        let ms = (store.data?.tracking.matches ?? []).filter { $0.home == rating.team || $0.away == rating.team }
        return (ms.filter(\.hit).count, ms.count)
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    TeamBadge(team: rating.team, size: 56)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(rating.team).font(.title2.bold())
                        if let s = standing {
                            Text("\(s.position).º · \(s.points) pts · \(s.won)G \(s.drawn)E \(s.lost)P")
                                .font(.subheadline).foregroundStyle(.secondary)
                            FormView(form: s.form)
                        }
                    }
                }
                .padding(.vertical, 6)
            }

            Section {
                HStack {
                    rankTile("Fuerza", "\(rating.elo)", rank: rating.eloRank, color: .purple)
                    rankTile("Ataque", rating.goalsFor.formatted(.number.precision(.fractionLength(2))), rank: rating.attackRank, color: Palette.home)
                    rankTile("Defensa", rating.goalsAgainst.formatted(.number.precision(.fractionLength(2))), rank: rating.defenceRank, color: Palette.away)
                }
                .padding(.vertical, 4)
            } footer: {
                Text("Ataque = goles que marcaría por partido; Defensa = goles que recibiría (menos es mejor). Ambos contra un rival promedio en campo neutral.")
            }

            Section {
                HStack {
                    legend("Gana", vsAverage.home, Palette.home)
                    Spacer()
                    legend("Empata", vsAverage.draw, .gray)
                    Spacer()
                    legend("Pierde", vsAverage.away, Palette.away)
                }
            } header: {
                Text("Contra un equipo promedio")
            } footer: {
                Text("Probabilidades estimadas por el modelo si jugara contra un rival de nivel medio en campo neutral.")
            }

            if rating.eloHistory.count > 1 {
                Section {
                    EloChart(values: rating.eloHistory)
                        .frame(height: 180)
                        .padding(.vertical, 6)
                } header: {
                    Text("Evolución de la fuerza esta temporada")
                } footer: {
                    let delta = (rating.eloHistory.last ?? 0) - (rating.eloHistory.first ?? 0)
                    Text("\(delta >= 0 ? "+" : "")\(delta) puntos Elo desde el inicio de temporada. La línea punteada (1500) es el nivel de un equipo promedio.")
                }
            }

            if let xgF = rating.xgFor, let xgA = rating.xgAgainst, let s = standing, s.played > 0 {
                let gf = Double(s.gf) / Double(s.played)
                let ga = Double(s.ga) / Double(s.played)
                Section {
                    xgRow("A favor", goals: gf, xg: xgF, higherIsGood: true)
                    xgRow("En contra", goals: ga, xg: xgA, higherIsGood: false)
                } header: {
                    Text("Goles reales vs. esperados (por partido)")
                } footer: {
                    Text(xgComment(gf: gf, xgF: xgF, ga: ga, xgA: xgA))
                }
            }

            if !nextFixtures.isEmpty {
                Section("Próximos partidos") {
                    ForEach(nextFixtures) { f in
                        NavigationLink(value: f) { nextRow(f) }
                    }
                }
            }

            if trackRecord.total > 0 {
                Section {
                    HStack {
                        Text("Aciertos del modelo en sus partidos")
                        Spacer()
                        Text("\(trackRecord.hits) de \(trackRecord.total)").monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle(rating.team)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var vsAverage: Probs {
        Probs(home: rating.winVsAverage, draw: rating.drawVsAverage,
              away: max(0, 1 - rating.winVsAverage - rating.drawVsAverage))
    }

    private func rankTile(_ title: String, _ value: String, rank: Int, color: Color) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.monospacedDigit().bold()).foregroundStyle(color)
            Text("\(rank).º de \(teamCount)").font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func legend(_ label: String, _ p: Double, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text(p.pct).font(.headline.monospacedDigit()).foregroundStyle(color)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func xgRow(_ label: String, goals: Double, xg: Double, higherIsGood: Bool) -> some View {
        let diff = goals - xg
        let good = higherIsGood ? diff > 0 : diff < 0
        return HStack {
            Text(label)
            Spacer()
            Text("Goles \(goals.formatted(.number.precision(.fractionLength(2))))").monospacedDigit()
            Text("xG \(xg.formatted(.number.precision(.fractionLength(2))))").monospacedDigit().foregroundStyle(.secondary)
            Image(systemName: diff >= 0 ? "arrow.up" : "arrow.down")
                .font(.caption.bold())
                .foregroundStyle(abs(diff) < 0.15 ? .secondary : good ? Color.green : Color.red)
        }
        .font(.subheadline)
    }

    private func xgComment(gf: Double, xgF: Double, ga: Double, xgA: Double) -> String {
        var parts: [String] = []
        if gf - xgF > 0.25 { parts.append("Marca más de lo que sus ocasiones indican: buena definición o algo de suerte que podría no durar.") }
        else if xgF - gf > 0.25 { parts.append("Marca menos de lo que generan sus ocasiones: si sigue creando así, los goles deberían llegar.") }
        if ga - xgA > 0.25 { parts.append("Recibe más goles de lo esperado: posible mala racha del portero o de suerte.") }
        else if xgA - ga > 0.25 { parts.append("Recibe menos goles de lo esperado: buen portero o suerte; ojo si se normaliza.") }
        return parts.isEmpty ? "Sus resultados están en línea con la calidad de las ocasiones que genera y concede." : parts.joined(separator: " ")
    }

    private func nextRow(_ f: Fixture) -> some View {
        let isHome = f.home == rating.team
        let rival = isHome ? f.away : f.home
        let win = isHome ? f.prediction.home : f.prediction.away
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(isHome ? "vs" : "@") \(rival)").font(.subheadline)
                Text(f.kickoff, format: .dateTime.weekday(.abbreviated).day().month().hour().minute())
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 0) {
                Text(win.pct).font(.subheadline.monospacedDigit().bold())
                Text("ganar").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

struct EloChart: View {
    let values: [Int]

    var body: some View {
        Chart {
            RuleMark(y: .value("Promedio", 1500))
                .foregroundStyle(.gray.opacity(0.5))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                LineMark(x: .value("Partido", i + 1), y: .value("Elo", v))
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(.purple)
                PointMark(x: .value("Partido", i + 1), y: .value("Elo", v))
                    .symbolSize(14)
                    .foregroundStyle(.purple)
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxisLabel("Partido de la temporada")
    }
}
