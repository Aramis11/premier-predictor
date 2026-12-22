import SwiftUI

struct MatchesView: View {
    @Environment(DataStore.self) private var store
    @State private var teamFilter: String?
    @State private var showSettings = false
    @State private var path: [Fixture] = []
    @AppStorage("showConfidenceHelp") private var showConfidenceHelp = true

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "es")
        f.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        return f
    }()

    private var filtered: [Fixture] {
        (store.data?.upcoming ?? []).filter { f in
            (teamFilter == nil || f.home == teamFilter || f.away == teamFilter)
        }
    }

    private var groups: [(day: Date, fixtures: [Fixture])] {
        let cal = Calendar.current
        let dict = Dictionary(grouping: filtered) { cal.startOfDay(for: $0.kickoff) }
        return dict.keys.sorted().map { ($0, dict[$0]!) }
    }

    private func sectionTitle(_ group: (day: Date, fixtures: [Fixture])) -> String {
        let day = Self.dayFormat.string(from: group.day)
        let title = day.prefix(1).uppercased() + day.dropFirst()
        guard let round = group.fixtures.first?.round else { return title }
        return "Jornada \(round) · \(title)"
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if store.data == nil {
                    EmptyDataView()
                } else if filtered.isEmpty {
                    ContentUnavailableView("Sin partidos", systemImage: "calendar.badge.exclamationmark",
                                           description: Text("No hay partidos con este filtro."))
                } else {
                    List {
                        if showConfidenceHelp {
                            Section {
                                ConfidenceHelpCard(onClose: { showConfidenceHelp = false })
                            }
                        }
                        // una tarjeta por partido; el título del día va sobre la primera
                        ForEach(groups, id: \.day) { group in
                            ForEach(Array(group.fixtures.enumerated()), id: \.element.id) { i, f in
                                Section {
                                    NavigationLink(value: f) { FixtureRow(fixture: f) }
                                } header: {
                                    if i == 0 {
                                        Text(sectionTitle(group))
                                            .padding(.top, 8)
                                    }
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .listSectionSpacing(12)
                }
            }
            .navigationTitle("Próximos partidos")
            .navigationDestination(for: Fixture.self) { MatchDetailView(fixture: $0) }
            .refreshable { await store.refresh() }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .onAppear {
                // `-openSettings YES` abre Ajustes (útil para pruebas)
                if UserDefaults.standard.bool(forKey: "openSettings") { showSettings = true }
                // `-openFirstFixture YES` abre el primer partido (útil para pruebas)
                if UserDefaults.standard.bool(forKey: "openFirstFixture"), path.isEmpty,
                   let first = store.data?.upcoming.first {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { path = [first] }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Ajustes")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Equipo", selection: $teamFilter) {
                            Text("Todos").tag(String?.none)
                            ForEach(store.data?.standings.map(\.team).sorted() ?? [], id: \.self) {
                                Text($0).tag(String?.some($0))
                            }
                        }
                    } label: {
                        Image(systemName: teamFilter == nil
                              ? "line.3.horizontal.decrease.circle"
                              : "line.3.horizontal.decrease.circle.fill")
                    }
                    .accessibilityLabel("Filtrar")
                }
            }
        }
    }
}

struct FixtureRow: View {
    @Environment(DataStore.self) private var store
    let fixture: Fixture

    var body: some View {
        VStack(alignment: .center, spacing: 10) {
            MatchupHeader(fixture: fixture, compact: true)
            ConfidenceChip(confidence: fixture.confidence, hitRate: nil)
            if fixture.confidence != .high, let alt = fixture.saferAlternative {
                Text("Más seguro: **\(alt.label)** · \(alt.p.pct)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// Porcentaje en una pastilla; la del resultado más probable va rellena en azul.
struct ProbabilityPill: View {
    let p: Double
    let isFavourite: Bool

    var body: some View {
        Text(p.pct)
            .font(.caption.monospacedDigit().weight(.bold))
            .foregroundStyle(isFavourite ? .white : .secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(isFavourite ? Palette.highlight : Color.gray.opacity(0.15), in: Capsule())
    }
}

/// Explica una sola vez qué significan los niveles de confianza.
struct ConfidenceHelpCard: View {
    @Environment(DataStore.self) private var store
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Cómo leer los partidos").font(.subheadline.bold())
                Spacer()
                Button("Cerrar", systemImage: "xmark.circle.fill", action: onClose)
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
            }
            Text("Indica qué tan claro está el favorito. Se basa en la probabilidad que el modelo le da, y el porcentaje es cuántas veces acertó el modelo esta temporada en partidos así (de cualquier equipo):")
                .font(.footnote)
                .foregroundStyle(.secondary)
            ForEach(levels, id: \.0.label) { level, band in
                HStack {
                    ConfidenceChip(confidence: level, hitRate: nil)
                    Text(band.map { "favorito \($0.label.lowercased()) → acierta \($0.accuracy.pct)" } ?? "")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            Divider()
            Text("Las probabilidades").font(.subheadline.bold())
            Text("Cada partido muestra al local a la izquierda, al visitante a la derecha y el empate en el centro, cada uno con su probabilidad. La pastilla **azul** es el resultado más probable.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Divider()
            Text("En la Premier hay mucha paridad y ~25 % de empates, así que es normal que la mayoría de partidos tengan confianza baja o media. En esos casos, mira la opción **Más seguro**.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private var levels: [(Confidence, Tracking.Band?)] {
        [(.high, store.confidenceBand(for: 0.65)), (.medium, store.confidenceBand(for: 0.5)), (.low, store.confidenceBand(for: 0.4))]
    }
}
