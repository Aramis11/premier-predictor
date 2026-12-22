import Charts
import SwiftUI

struct RatingsView: View {
    @Environment(DataStore.self) private var store
    @AppStorage("ratingsHelpExpanded") private var helpExpanded = true
    @State private var sort: Sort = .elo

    enum Sort: String, CaseIterable, Identifiable {
        case elo = "Fuerza (Elo)", attack = "Ataque", defence = "Defensa"
        var id: String { rawValue }
    }

    private func sorted(_ r: [TeamRating]) -> [TeamRating] {
        switch sort {
        case .elo: return r.sorted { $0.elo > $1.elo }
        case .attack: return r.sorted { $0.goalsFor > $1.goalsFor }
        case .defence: return r.sorted { $0.goalsAgainst < $1.goalsAgainst }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let data = store.data {
                    List {
                        Section {
                            DisclosureGroup("¿Cómo leer estos números?", isExpanded: $helpExpanded) {
                                RatingsHelp()
                            }
                        }

                        Section {
                            Picker("Ordenar por", selection: $sort) {
                                ForEach(Sort.allCases) { Text($0.rawValue).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .listRowSeparator(.hidden)

                            let range = goalRange(data.ratings)
                            ForEach(Array(sorted(data.ratings).enumerated()), id: \.element.id) { i, r in
                                NavigationLink(value: r) {
                                    RatingRow(rank: i + 1, rating: r, range: range)
                                }
                            }
                        } header: {
                            Text("Ranking")
                        }
                    }
                    .navigationDestination(for: TeamRating.self) { TeamDetailView(rating: $0) }
                    .navigationDestination(for: Fixture.self) { MatchDetailView(fixture: $0) }
                } else {
                    EmptyDataView()
                }
            }
            .navigationTitle("Equipos")
            .refreshable { await store.refresh() }
        }
    }

    private func goalRange(_ r: [TeamRating]) -> ClosedRange<Double> {
        let all = r.flatMap { [$0.goalsFor, $0.goalsAgainst] }
        return 0...(all.max() ?? 3)
    }
}

// MARK: - Explicación

struct RatingsHelp: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            item("chart.line.uptrend.xyaxis", .purple, "Fuerza (Elo)",
                 "Una puntuación general del equipo. **1500 es un equipo promedio.** Sube cuando gana y baja cuando pierde, y cambia más si el rival era fuerte o la diferencia de goles fue grande. Como referencia: 100 puntos más que el rival equivalen a ser claro favorito.")
            item("soccerball", Palette.home, "Ataque",
                 "**Goles que marcaría por partido** contra un rival promedio, en campo neutral. Se calcula con los goles reales y los goles esperados (xG), dando más peso a los partidos recientes. **Más es mejor.**")
            item("shield.lefthalf.filled", Palette.away, "Defensa",
                 "**Goles que recibiría por partido** contra un rival promedio, en campo neutral. **Menos es mejor.**")
            item("scope", .orange, "xG (goles esperados)",
                 "Mide la calidad de las ocasiones: un penal vale ~0,8 xG y un tiro lejano ~0,03. Si un equipo marca mucho más que su xG, puede estar teniendo suerte (y suele bajar).")
        }
        .padding(.vertical, 6)
    }

    private func item(_ icon: String, _ color: Color, _ title: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(text).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Fila del ranking

struct RatingRow: View {
    let rank: Int
    let rating: TeamRating
    let range: ClosedRange<Double>

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("\(rank)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).frame(width: 20)
                TeamBadge(team: rating.team, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(rating.team).font(.body.weight(.medium))
                    Text("\(rating.position).º en la tabla").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Sparkline(values: rating.eloHistory)
                    .frame(width: 50, height: 22)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(verbatim: String(rating.elo)).font(.headline.monospacedDigit()).lineLimit(1).fixedSize()
                    Text("Elo").font(.caption2).foregroundStyle(.secondary)
                }
                .frame(width: 48, alignment: .trailing)
            }
            HStack(spacing: 14) {
                GoalBar(icon: "soccerball", label: "marca", value: rating.goalsFor, range: range, color: Palette.home)
                GoalBar(icon: "shield.lefthalf.filled", label: "recibe", value: rating.goalsAgainst, range: range, color: Palette.away)
            }
            .padding(.leading, 30)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(rating.team), Elo \(rating.elo), marcaría \(rating.goalsFor.formatted(.number.precision(.fractionLength(1)))) y recibiría \(rating.goalsAgainst.formatted(.number.precision(.fractionLength(1)))) goles por partido")
    }
}

struct GoalBar: View {
    let icon: String
    let label: String
    let value: Double
    let range: ClosedRange<Double>
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.caption2).foregroundStyle(color)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(color.opacity(0.15))
                    Capsule().fill(color).frame(width: geo.size.width * value / range.upperBound)
                }
            }
            .frame(height: 6)
            Text(value.formatted(.number.precision(.fractionLength(2))))
                .font(.caption.monospacedDigit().weight(.semibold))
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

struct Sparkline: View {
    let values: [Int]

    var body: some View {
        if values.count > 1 {
            let up = (values.last ?? 0) >= (values.first ?? 0)
            Chart(Array(values.enumerated()), id: \.offset) { i, v in
                LineMark(x: .value("Partido", i), y: .value("Elo", v))
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(up ? Color.green : Color.red)
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartYScale(domain: .automatic(includesZero: false))
            .accessibilityHidden(true)
        }
    }
}
