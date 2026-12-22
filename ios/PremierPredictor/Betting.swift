import SwiftUI

/// Nivel de confianza de un pronóstico 1X2, según la probabilidad del favorito.
enum Confidence {
    case low, medium, high

    init(favouriteProbability p: Double) {
        self = p >= 0.60 ? .high : p >= 0.45 ? .medium : .low
    }

    var label: String {
        switch self {
        case .low: "Confianza baja"
        case .medium: "Confianza media"
        case .high: "Confianza alta"
        }
    }

    var color: Color {
        switch self {
        case .low: .red
        case .medium: .orange
        case .high: .green
        }
    }

    var icon: String {
        switch self {
        case .low: "gauge.with.dots.needle.0percent"
        case .medium: "gauge.with.dots.needle.50percent"
        case .high: "gauge.with.dots.needle.100percent"
        }
    }
}

/// Una selección concreta de un mercado (p. ej. "Más de 2,5 goles").
struct Selection: Identifiable, Hashable {
    let key: String
    let label: String
    let p: Double
    var id: String { key }

    /// Cuota a partir de la cual la apuesta tiene valor según el modelo.
    var fairOdds: Double { 1 / max(p, 0.001) }
}

enum Markets {
    static func label(_ key: String, home: String, away: String) -> String {
        switch key {
        case "1": "Gana \(home)"
        case "X": "Empate"
        case "2": "Gana \(away)"
        case "1X": "\(home) o empate"
        case "X2": "\(away) o empate"
        case "12": "Gana cualquiera (no empate)"
        case "dnb1": "\(home) (empate no apuesta)"
        case "dnb2": "\(away) (empate no apuesta)"
        case "o15": "Más de 1,5 goles"
        case "u15": "Menos de 1,5 goles"
        case "o25": "Más de 2,5 goles"
        case "u25": "Menos de 2,5 goles"
        case "o35": "Más de 3,5 goles"
        case "u35": "Menos de 3,5 goles"
        case "bttsY": "Ambos marcan: sí"
        case "bttsN": "Ambos marcan: no"
        case "homeScores": "\(home) marca"
        case "awayScores": "\(away) marca"
        default: key
        }
    }

    static func statLabel(_ market: String) -> String {
        switch market {
        case "1x2": "Resultado (1X2)"
        case "doubleChance": "Doble oportunidad"
        case "dnb": "Empate no apuesta"
        case "ou15": "Más/menos 1,5 goles"
        case "ou25": "Más/menos 2,5 goles"
        case "ou35": "Más/menos 3,5 goles"
        case "btts": "Ambos marcan"
        default: market
        }
    }

    static func selection(_ key: String, in f: Fixture) -> Selection? {
        guard let p = f.prediction.markets[key] else { return nil }
        return Selection(key: key, label: label(key, home: f.home, away: f.away), p: p)
    }

    /// Selecciones con probabilidad ≥ `min`, de mayor a menor, sin repetir mercados obvios.
    static func mostLikely(_ f: Fixture, min: Double = 0.6, limit: Int = 4) -> [Selection] {
        // excluimos "marca X equipo" y 1.5 cuando hay alternativas más útiles; se muestran abajo igual
        let keys = ["1", "X", "2", "1X", "X2", "12", "dnb1", "dnb2", "o15", "u15", "o25", "u25", "o35", "u35", "bttsY", "bttsN"]
        return keys.compactMap { selection($0, in: f) }
            .filter { $0.p >= min && $0.p < 0.97 }
            .sorted { $0.p > $1.p }
            .prefix(limit)
            .map { $0 }
    }
}

extension DataStore {
    func confidenceBand(for p: Double) -> Tracking.Band? {
        data?.tracking.confidence.first { $0.contains(p) }
    }

    /// Acierto histórico de todas las selecciones a las que el modelo dio una probabilidad parecida.
    func historicalHitRate(for p: Double) -> Tracking.CalibrationBin? {
        data?.tracking.calibration.first { $0.contains(p) }
    }
}

extension Fixture {
    var favouriteProbability: Double { max(prediction.home, prediction.draw, prediction.away) }
    var confidence: Confidence { Confidence(favouriteProbability: favouriteProbability) }

    var favouriteLabel: String {
        switch favourite {
        case .home: "Gana \(home)"
        case .draw: "Empate"
        case .away: "Gana \(away)"
        }
    }

    /// Doble oportunidad que cubre al favorito (alternativa más segura).
    var saferAlternative: Selection? {
        let key: String
        switch favourite {
        case .home: key = "1X"
        case .away: key = "X2"
        case .draw: key = prediction.home >= prediction.away ? "1X" : "X2"
        }
        return Markets.selection(key, in: self)
    }
}

extension Double {
    var odds: String { String(format: "%.2f", self) }
}

/// Chip de confianza para la lista y el detalle.
struct ConfidenceChip: View {
    let confidence: Confidence
    let hitRate: Double?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: confidence.icon)
            Text(confidence.label)
            if let hitRate {
                Text("· acierta \(hitRate.pct)").foregroundStyle(.secondary)
            }
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(confidence.color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(confidence.color.opacity(0.12), in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Cuotas y valor
// Desactivado en la interfaz por ahora (decisión del 22/12/2026). Se conserva para retomarlo más adelante.

extension Selection {
    /// Valor esperado por unidad apostada a la mejor cuota: p × cuota − 1 (positivo = a favor según el modelo).
    func value(_ odds: OddsSummary?) -> Double? {
        guard let odds else { return nil }
        return p * odds.best - 1
    }
}

extension Fixture {
    static let oddsKeys = ["1", "X", "2", "o15", "u15", "o25", "u25", "o35", "u35"]

    /// La selección con más valor (≥ 3 %) entre las que tienen cuotas.
    var bestValue: (selection: Selection, odds: OddsSummary, value: Double)? {
        guard let odds else { return nil }
        return Self.oddsKeys.compactMap { key -> (Selection, OddsSummary, Double)? in
            guard let o = odds[key], let s = Markets.selection(key, in: self), let v = s.value(o) else { return nil }
            return (s, o, v)
        }
        .filter { $0.2 >= 0.03 }
        .max { $0.2 < $1.2 }
        .map { (selection: $0.0, odds: $0.1, value: $0.2) }
    }
}

/// Cuánto paga la casa por encima (o por debajo) de la cuota justa del modelo.
/// p × cuota − 1 es exactamente cuota ÷ cuota justa − 1.
struct ValueChip: View {
    let value: Double

    var body: some View {
        let pct = Int((abs(value) * 100).rounded())
        Text(value > 0 ? "paga \(pct)% de más" : "paga \(pct)% de menos")
            .font(.caption2.weight(.bold).monospacedDigit())
            .foregroundStyle(value > 0 ? Color.green : .secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background((value > 0 ? Color.green : Color.gray).opacity(0.12), in: Capsule())
            .accessibilityLabel(value > 0
                ? "La casa paga un \(pct) por ciento más de lo justo"
                : "La casa paga un \(pct) por ciento menos de lo justo")
    }
}

/// Explicación completa de una apuesta con valor, con un ejemplo de 100 apostados.
struct ValueExplainerCard: View {
    let selection: Selection
    let odds: OddsSummary
    let value: Double

    private var stake: Double { 100 }
    private var payout: Double { stake * odds.best }
    private var profit: Double { payout - stake }
    private var pct: Int { Int((value * 100).rounded()) }

    private func money(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0))) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Cuota con valor", systemImage: "dollarsign.circle.fill")
                .font(.subheadline.bold())
                .foregroundStyle(.green)

            Text("**\(selection.label)** a **\(odds.best.odds)** en \(odds.bestBook)")
                .font(.body)

            // 1. justa vs. ofrecida
            VStack(alignment: .leading, spacing: 8) {
                oddsBar("Lo que debería pagar (cuota justa)", odds: selection.fairOdds, max: odds.best, color: .gray)
                oddsBar("Lo que paga \(odds.bestBook)", odds: odds.best, max: odds.best, color: .green)
                Text("Según el modelo esto pasa el **\(selection.p.pct)** de las veces, así que lo justo sería pagar \(selection.fairOdds.odds). La casa paga **un \(pct)% más** de lo que debería.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            // 2. ejemplo con 100
            VStack(alignment: .leading, spacing: 8) {
                Text("Si apuestas \(money(stake))").font(.subheadline.weight(.semibold))
                outcome(icon: "checkmark.circle.fill", color: .green,
                        title: "Se cumple (\(selection.p.pct) de las veces)",
                        detail: "Cobras \(money(payout)) → ganas \(money(profit))")
                outcome(icon: "xmark.circle.fill", color: .red,
                        title: "No se cumple (\((1 - selection.p).pct) de las veces)",
                        detail: "Pierdes \(money(stake))")
                outcome(icon: "chart.line.uptrend.xyaxis", color: .blue,
                        title: "A la larga, repitiendo apuestas así",
                        detail: "ganarías en promedio unos \(money(value * stake)) por cada \(money(stake)) apostados")
            }

            // 3. advertencias
            if selection.p < 0.5 {
                warning("Esta apuesta se pierde más veces de las que se gana. El valor solo se nota si repites muchas apuestas así.")
            }
            if value > 0.10 {
                warning("Una diferencia tan grande (más del 10%) es inusual: puede que el modelo no sepa algo (lesiones, rotaciones). Revisa las noticias antes de apostar.")
            }
        }
        .padding(.vertical, 4)
    }

    private func oddsBar(_ label: String, odds o: Double, max: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label).font(.caption)
                Spacer()
                Text(o.odds).font(.caption.monospacedDigit().bold())
            }
            GeometryReader { geo in
                Capsule().fill(color.opacity(0.8))
                    .frame(width: geo.size.width * min(o / max, 1))
            }
            .frame(height: 8)
        }
    }

    private func outcome(icon: String, color: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.footnote.weight(.medium))
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
    }
}
