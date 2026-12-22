import SwiftUI

struct StandingsView: View {
    @Environment(DataStore.self) private var store

    var body: some View {
        NavigationStack {
            Group {
                if let data = store.data {
                    List {
                        Section {
                            ForEach(data.standings) { row in
                                StandingRowView(row: row)
                                    .listRowBackground(zoneColor(row.position))
                            }
                        } header: {
                            HStack {
                                Text("#").frame(width: 22, alignment: .leading)
                                Text("Equipo")
                                Spacer()
                                Group {
                                    Text("PJ").frame(width: 26)
                                    Text("DG").frame(width: 32)
                                    Text("Pts").frame(width: 30)
                                }
                                .font(.caption2)
                            }
                        } footer: {
                            Text("Verde: Champions (top 4). Rojo: descenso (18–20).")
                        }
                    }
                } else {
                    EmptyDataView()
                }
            }
            .navigationTitle(store.data.map { "Premier \($0.season)" } ?? "Tabla")
            .refreshable { await store.refresh() }
        }
    }

    private func zoneColor(_ pos: Int) -> Color? {
        if pos <= 4 { return Color.green.opacity(0.08) }
        if pos >= 18 { return Color.red.opacity(0.08) }
        return nil
    }
}

struct StandingRowView: View {
    let row: StandingRow

    var body: some View {
        HStack {
            Text("\(row.position)").font(.subheadline.monospacedDigit()).frame(width: 22, alignment: .leading)
            TeamBadge(team: row.team, size: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.team).font(.subheadline).lineLimit(1)
                FormView(form: row.form)
            }
            Spacer()
            Group {
                Text("\(row.played)").frame(width: 26)
                Text(row.gd > 0 ? "+\(row.gd)" : "\(row.gd)").frame(width: 32)
                Text("\(row.points)").bold().frame(width: 30)
            }
            .font(.subheadline.monospacedDigit())
        }
        .accessibilityElement(children: .combine)
    }
}
