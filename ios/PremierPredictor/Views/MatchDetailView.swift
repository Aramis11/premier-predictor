import SwiftUI

struct MatchDetailView: View {
    @Environment(DataStore.self) private var store
    let fixture: Fixture

    private var p: Prediction { fixture.prediction }

    var body: some View {
        ScrollViewReader { proxy in
        List {
            Section {
                header
            }

            Section {
                verdict
            } header: {
                Text("Pronóstico")
            }

            if let sg = p.suggested {
                Section {
                    SuggestedBetCard(bet: sg, fixture: fixture, stats: store.data?.tracking.suggestedStats)
                        .id("suggested")
                } header: {
                    Text("Apuesta sugerida · paga el doble")
                }
            }

            if let ab = fixture.absences, !(ab.home.players.isEmpty && ab.away.players.isEmpty) {
                Section {
                    AbsencesTeamView(team: fixture.home, info: ab.home)
                    AbsencesTeamView(team: fixture.away, info: ab.away)
                        .id("absences")
                } header: {
                    Text("Bajas y dudas")
                } footer: {
                    Text("Según Fantasy Premier League. El ataque baja según los goles esperados (xG) que generan los que no juegan; ya está incluido en las probabilidades.")
                }
            }

            let likely = Markets.mostLikely(fixture)
            if !likely.isEmpty {
                Section {
                    ForEach(likely) { MarketRow(selection: $0, odds: fixture.odds?[$0.key]) }
                } header: {
                    Text("Opciones más probables")
                } footer: {
                    Text("Selecciones de cualquier mercado con al menos 60 % de probabilidad. Más probable = más seguro, pero la cuota suele ser baja.")
                }
            }

            Section {
                ForEach(["1", "X", "2"], id: \.self) { key in
                    if let s = Markets.selection(key, in: fixture) {
                        MarketRow(selection: s, odds: fixture.odds?[key], marketP: marketP(key))
                    }
                }
            } header: {
                Text("Resultado final (1X2)")
            } footer: {
                if fixture.market != nil {
                    Text("“Casas” = probabilidad implícita en las cuotas medias del mercado, sin el margen de la casa.")
                }
            }


            marketSection("Doble oportunidad", keys: ["1X", "X2", "12"],
                          footer: "Ganas si ocurre cualquiera de los dos resultados. Más seguro, cuota más baja.")
            marketSection("Empate no apuesta", keys: ["dnb1", "dnb2"],
                          footer: "Si el partido termina empatado, te devuelven el dinero.")

            Section {
                OverUnderRow(line: "1,5", over: p.markets["o15"] ?? 0, overOdds: fixture.odds?["o15"], underOdds: fixture.odds?["u15"])
                OverUnderRow(line: "2,5", over: p.markets["o25"] ?? 0, overOdds: fixture.odds?["o25"], underOdds: fixture.odds?["u25"])
                OverUnderRow(line: "3,5", over: p.markets["o35"] ?? 0, overOdds: fixture.odds?["o35"], underOdds: fixture.odds?["u35"])
            } header: {
                Text("Total de goles")
            } footer: {
                Text("Goles esperados: \(fixture.home) \(p.xgHome.formatted(.number.precision(.fractionLength(2)))) – \(p.xgAway.formatted(.number.precision(.fractionLength(2)))) \(fixture.away) (total \((p.xgHome + p.xgAway).formatted(.number.precision(.fractionLength(1))))).")
            }

            marketSection("Goles por equipo", keys: ["bttsY", "bttsN", "homeScores", "awayScores"], footer: nil)

            Section {
                ForEach(p.topScores.prefix(4), id: \.self) { s in
                    HStack {
                        Text("\(s.home) – \(s.away)").font(.body.monospacedDigit().bold())
                        Spacer()
                        Text(s.p.pct).monospacedDigit()
                        Text("cuota justa \((1 / s.p).odds)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 104, alignment: .trailing)
                    }
                }
            } header: {
                Text("Marcador exacto")
            } footer: {
                Text("Incluso el marcador más probable rara vez supera el 13 %: es un mercado de mucho riesgo.")
            }

            Section("Contexto") {
                if let a = store.standing(for: fixture.home), let b = store.standing(for: fixture.away) {
                    contextRow("Posición", "\(a.position).º", "\(b.position).º")
                    contextRow("Puntos", "\(a.points)", "\(b.points)")
                    HStack {
                        Text("Forma").foregroundStyle(.secondary)
                        Spacer()
                        FormView(form: a.form)
                        Text("·").foregroundStyle(.secondary)
                        FormView(form: b.form)
                    }
                    .font(.subheadline)
                }
                contextRow("Fuerza (Elo)", String(fixture.elo.home), String(fixture.elo.away))
                if let ra = store.rating(for: fixture.home), let rb = store.rating(for: fixture.away) {
                    contextRow("Ataque (goles/partido)", ra.goalsFor.formatted(.number.precision(.fractionLength(2))),
                               rb.goalsFor.formatted(.number.precision(.fractionLength(2))))
                    contextRow("Defensa (recibe/partido)", ra.goalsAgainst.formatted(.number.precision(.fractionLength(2))),
                               rb.goalsAgainst.formatted(.number.precision(.fractionLength(2))))
                }
            }

        }
        .onAppear {
            // `-detailScrollTo value|compare` desplaza a esa sección (útil para pruebas)
            if let target = UserDefaults.standard.string(forKey: "detailScrollTo") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { proxy.scrollTo(target, anchor: .center) }
            }
        }
        }
        .navigationTitle("\(fixture.home) – \(fixture.away)")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Secciones

    private var verdict: some View {
        let band = store.confidenceBand(for: fixture.favouriteProbability)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(fixture.favouriteLabel).font(.title3.bold())
                Spacer()
                Text(fixture.favouriteProbability.pct).font(.title3.monospacedDigit().bold())
            }
            ConfidenceChip(confidence: fixture.confidence, hitRate: band?.accuracy)
            if fixture.confidence != .high, let alt = fixture.saferAlternative {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text("Alternativa más segura")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    MarketRow(selection: alt, odds: fixture.odds?[alt.key])
                }
            }
            if let edge = fixture.bestEdge, edge.edge >= 0.05 {
                Divider()
                Label("El modelo ve más probable “\(Markets.label(edgeKey(edge.outcome), home: fixture.home, away: fixture.away))” que las casas (\(edge.edge.signedPct)). Podría haber valor, o el mercado sabe algo que el modelo no.",
                      systemImage: "sparkles")
                    .font(.footnote)
                    .foregroundStyle(.green)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func marketSection(_ title: String, keys: [String], footer: String?) -> some View {
        Section {
            ForEach(keys, id: \.self) { key in
                if let s = Markets.selection(key, in: fixture) { MarketRow(selection: s, odds: fixture.odds?[key]) }
            }
        } header: {
            Text(title)
        } footer: {
            if let footer { Text(footer) }
        }
    }

    private func marketP(_ key: String) -> Double? {
        guard let m = fixture.market else { return nil }
        switch key {
        case "1": return m.home
        case "X": return m.draw
        case "2": return m.away
        default: return nil
        }
    }

    private func edgeKey(_ o: Fixture.Outcome) -> String {
        switch o {
        case .home: "1"
        case .draw: "X"
        case .away: "2"
        }
    }

    private var header: some View {
        MatchupHeader(fixture: fixture).padding(.vertical, 8)
    }

    private func contextRow(_ label: String, _ home: String, _ away: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(home).monospacedDigit().frame(width: 52, alignment: .trailing)
            Text(away).monospacedDigit().frame(width: 52, alignment: .trailing)
        }
        .font(.subheadline)
    }
}

// MARK: - Filas de mercado

struct MarketRow: View {
    @Environment(DataStore.self) private var store
    let selection: Selection
    var odds: OddsSummary? = nil
    var marketP: Double? = nil

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(selection.label).font(.subheadline)
                Text(caption)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            Spacer()
            if let m = marketP {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(m.pct).font(.caption.monospacedDigit())
                    Text("casas").font(.caption2)
                }
                .foregroundStyle(.secondary)
            }
            Text(selection.p.pct)
                .font(.body.monospacedDigit().bold())
                .foregroundStyle(color(selection.p))
                .frame(width: 48, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }

    /// Un solo texto para que haga salto de línea de forma natural.
    private var caption: AttributedString {
        var parts: [String] = []
        if let odds {
            parts.append("mejor cuota **\(odds.best.odds)** en \(odds.bestBook)")
        } else {
            parts.append("cuota justa \(selection.fairOdds.odds)")
        }
        if let h = store.historicalHitRate(for: selection.p) {
            parts.append("acierto histórico \(h.hitRate.pct)")
        }
        return (try? AttributedString(markdown: parts.joined(separator: " · "))) ?? AttributedString(parts.joined(separator: " · "))
    }

    private func color(_ p: Double) -> Color {
        p >= 0.7 ? .green : p >= 0.5 ? .primary : .secondary
    }
}

struct OverUnderRow: View {
    let line: String
    let over: Double
    var overOdds: OddsSummary? = nil
    var underOdds: OddsSummary? = nil

    var body: some View {
        let under = 1 - over
        HStack(spacing: 0) {
            side("Más de \(line)", over, overOdds, highlight: over >= under)
            Divider().frame(height: 50)
            side("Menos de \(line)", under, underOdds, highlight: under > over)
        }
        .accessibilityElement(children: .combine)
    }

    private func side(_ label: String, _ p: Double, _ odds: OddsSummary?, highlight: Bool) -> some View {
        let fair = 1 / max(p, 0.001)
        return VStack(spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(p.pct).font(.body.monospacedDigit().bold()).foregroundStyle(highlight ? Color.primary : .secondary)
            if let odds {
                Text("mejor cuota \(odds.best.odds)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                Text(odds.bestBook).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            } else {
                Text("cuota justa \(fair.odds)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Combinación más probable del partido que paga ~2 veces lo apostado.
struct SuggestedBetCard: View {
    let bet: SuggestedBet
    let fixture: Fixture
    let stats: Tracking.SuggestedStats?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(bet.legs, id: \.self) { key in
                    HStack {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.highlight)
                        Text(Markets.label(key, home: fixture.home, away: fixture.away)).font(.subheadline)
                        Spacer()
                        if let lp = bet.legP[key] {
                            Text(lp.pct).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Divider()

            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Probabilidad").font(.caption).foregroundStyle(.secondary)
                    Text(bet.p.pct).font(.title3.monospacedDigit().bold())
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Cuota estimada").font(.caption).foregroundStyle(.secondary)
                    Text(bet.odds.odds).font(.title3.monospacedDigit().bold()).foregroundStyle(Palette.highlight)
                }
            }

            if let st = stats {
                Text("Esta temporada, la apuesta sugerida acertó **\(st.hits) de \(st.matches)** partidos (\(st.accuracy.pct)).")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

struct AbsencesTeamView: View {
    let team: String
    let info: Absences.Team

    private var impact: Int { Int(((1 - info.multiplier) * 100).rounded()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TeamBadge(team: team, size: 22)
                Text(team).font(.subheadline.weight(.semibold))
                Spacer()
                if impact > 0 {
                    Text("ataque −\(impact)%")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(impact >= 10 ? .red : .orange)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background((impact >= 10 ? Color.red : .orange).opacity(0.12), in: Capsule())
                } else {
                    Text(info.players.isEmpty ? "sin bajas" : "sin impacto en ataque")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            ForEach(info.players.prefix(5)) { p in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(p.position).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).frame(width: 30, alignment: .leading)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.name).font(.subheadline)
                        if !p.news.isEmpty {
                            Text(p.news).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    Spacer()
                    Text(p.status == "duda" ? "duda · \(p.chance)%" : p.status)
                        .font(.caption)
                        .foregroundStyle(p.status == "duda" ? .orange : .red)
                }
            }
            if info.players.count > 5 {
                Text("y \(info.players.count - 5) más").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}
