import SwiftUI

/// Historial: qué predijo el modelo antes de cada partido y qué pasó realmente.
struct TrackingView: View {
    @Environment(DataStore.self) private var store

    var body: some View {
        NavigationStack {
            Group {
                if let t = store.data?.tracking, let model = t.model {
                    List {
                        Section {
                            summaryCard(t, model)
                        } footer: {
                            Text("Acierto = el resultado (1, X o 2) al que el modelo le dio más probabilidad fue el que ocurrió. Elegir al azar acertaría ~33 %.")
                        }

                        if !t.confidence.isEmpty {
                            Section {
                                ForEach(t.confidence) { b in confidenceRow(b) }
                            } header: {
                                Text("¿Cuánto fiarse?")
                            } footer: {
                                Text("Según la probabilidad que el modelo le da al favorito. Si el acierto real se parece a la probabilidad prometida, el modelo está bien calibrado.")
                            }
                        }

                        Section {
                            ForEach(t.rounds) { r in
                                NavigationLink(value: r.round) { roundRow(r) }
                            }
                        } header: {
                            Text("Por jornada")
                        } footer: {
                            Text(sourceNote(t))
                        }

                        Section {
                            ForEach(t.marketStats.sorted { $0.accuracy > $1.accuracy }) { m in
                                HStack {
                                    Text(Markets.statLabel(m.market))
                                    Spacer()
                                    Text(m.accuracy.pct).monospacedDigit().bold()
                                        .foregroundStyle(m.accuracy >= 0.7 ? Color.green : m.accuracy >= 0.55 ? .primary : .secondary)
                                }
                            }
                            stat("Marcador exacto", "\(t.exactScoreHits) de \(model.matches)")
                        } header: {
                            Text("Acierto por tipo de apuesta")
                        } footer: {
                            Text("Si en cada partido hubieras elegido la opción más probable de ese mercado. Los mercados con más acierto suelen pagar cuotas más bajas.")
                        }
                    }
                    .navigationDestination(for: Int.self) { round in
                        RoundDetailView(round: round, matches: t.matches.filter { ($0.round ?? 0) == round })
                    }
                } else if store.data == nil {
                    EmptyDataView()
                } else {
                    ContentUnavailableView("Aún sin historial", systemImage: "clock.badge.questionmark",
                                           description: Text("Las predicciones se evalúan cuando terminan los partidos."))
                }
            }
            .navigationTitle("Aciertos")
            .refreshable { await store.refresh() }
        }
    }

    private func summaryCard(_ t: Tracking, _ m: Tracking.Metrics) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(m.accuracy.pct).font(.system(size: 44, weight: .bold, design: .rounded))
                Text("de acierto").foregroundStyle(.secondary)
                Spacer()
            }
            Text("Acertó **\(m.hits) de \(m.matches)** partidos esta temporada.")
                .font(.subheadline)
            if let mk = t.market, let same = t.modelSameMatches {
                Divider()
                HStack {
                    compare("Modelo", same.accuracy, highlight: same.accuracy >= mk.accuracy)
                    compare("Casas de apuestas", mk.accuracy, highlight: mk.accuracy > same.accuracy)
                }
                Label(same.logLoss < mk.logLoss
                      ? "Sus probabilidades han sido más precisas que las de las casas de apuestas."
                      : "Las casas de apuestas siguen siendo más precisas que el modelo.",
                      systemImage: same.logLoss < mk.logLoss ? "checkmark.seal.fill" : "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(same.logLoss < mk.logLoss ? .green : .orange)
            }
            if t.pending > 0 {
                Label("\(t.pending) predicciones guardadas esperando resultado", systemImage: "hourglass")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
    }

    private func compare(_ label: String, _ v: Double, highlight: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(v.pct).font(.title3.monospacedDigit().bold()).foregroundStyle(highlight ? Color.green : .primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func confidenceRow(_ b: Tracking.Band) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Favorito con \(b.label.lowercased())").font(.subheadline)
                Spacer()
                Text("\(b.matches) partidos").font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Gauge(value: b.accuracy) { EmptyView() }
                    .gaugeStyle(.linearCapacity)
                    .tint(b.accuracy >= 0.6 ? .green : b.accuracy >= 0.45 ? .orange : .red)
                Text("acertó \(b.accuracy.pct)").font(.caption.monospacedDigit().weight(.semibold))
                    .frame(width: 86, alignment: .trailing)
            }
        }
        .padding(.vertical, 2)
    }

    private func roundRow(_ r: Tracking.Round) -> some View {
        HStack {
            Text(r.round > 0 ? "Jornada \(r.round)" : "Sin jornada")
            Spacer()
            if let m = r.model {
                Text("\(m.hits)/\(m.matches)").font(.body.monospacedDigit().bold())
                    .foregroundStyle(m.accuracy >= 0.5 ? Color.green : m.accuracy >= 0.35 ? .primary : .red)
            }
            if let mk = r.market {
                Text("casas \(mk.hits)/\(mk.matches)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .frame(width: 70, alignment: .trailing)
            }
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private func sourceNote(_ t: Tracking) -> String {
        let base = "Desde ahora, cada predicción se guarda antes del partido y no se modifica después."
        if t.liveMatches == 0 {
            return "Las jornadas jugadas hasta hoy son reconstruidas: para cada semana el modelo se entrenó solo con datos anteriores. " + base
        }
        return base + " \(t.liveMatches) partidos ya se evaluaron con predicciones guardadas en vivo."
    }
}

struct RoundDetailView: View {
    let round: Int
    let matches: [Tracking.TrackedMatch]

    var body: some View {
        List {
            Section {
                ForEach(matches.sorted { $0.kickoff < $1.kickoff }) { m in TrackedRow(match: m) }
            } footer: {
                Text("Probabilidades 1 · X · 2 que dio el modelo antes del partido; en azul, su pronóstico.")
            }
        }
        .navigationTitle(round > 0 ? "Jornada \(round)" : "Partidos")
    }
}

struct TrackedRow: View {
    let match: Tracking.TrackedMatch

    private var pOutcome: Double {
        switch match.outcome {
        case .home: match.prediction.home
        case .draw: match.prediction.draw
        case .away: match.prediction.away
        }
    }

    private var pickLabel: String {
        switch match.pick {
        case .home: "Local"
        case .draw: "Empate"
        case .away: "Visitante"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: match.hit ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(match.hit ? .green : .red)
                    .font(.title3)
                    .accessibilityLabel(match.hit ? "Acierto" : "Fallo")
                Text(match.home).lineLimit(1).frame(maxWidth: .infinity, alignment: .trailing)
                Text("\(match.result.homeGoals) – \(match.result.awayGoals)")
                    .font(.body.monospacedDigit().bold())
                    .frame(width: 56)
                Text(match.away).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.subheadline)
            HStack(spacing: 14) {
                ForEach([("1", match.prediction.home, Fixture.Outcome.home),
                         ("X", match.prediction.draw, .draw),
                         ("2", match.prediction.away, .away)], id: \.0) { label, p, outcome in
                    HStack(spacing: 4) {
                        Text(label).font(.caption2.bold()).foregroundStyle(.secondary)
                        ProbabilityPill(p: p, isFavourite: match.pick == outcome)
                    }
                }
            }
            HStack {
                Text("Pronóstico: \(pickLabel)")
                Spacer()
                Text("Le daba \(pOutcome.pct) al resultado final")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}
