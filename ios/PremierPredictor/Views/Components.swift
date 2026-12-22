import SwiftUI

/// Colores estándar de toda la app.
enum Palette {
    // Barra 1X2: el favorito resaltado, el resto en gris. Los nombres van debajo de la barra.
    static let highlight = Color(red: 0.18, green: 0.44, blue: 0.93)
    static let muted = Color.gray.opacity(0.3)
    // Se mantienen por compatibilidad con vistas que distinguen local/visitante
    static let home = highlight
    static let draw = Color.gray
    static let away = Color(red: 0.93, green: 0.33, blue: 0.27)

    // Nivel de una probabilidad
    static func level(_ p: Double) -> Color {
        p >= 0.60 ? .green : p >= 0.45 ? .orange : .gray
    }
}

extension Double {
    var pct: String { "\(Int((self * 100).rounded()))%" }
    var signedPct: String { (self >= 0 ? "+" : "") + String(format: "%.1f", self * 100) + " pp" }
}

/// Escudo del equipo (descargado y cacheado); mientras carga o si falla, iniciales sobre un color.
struct TeamBadge: View {
    @Environment(DataStore.self) private var store
    let team: String
    var size: CGFloat = 28
    @State private var image: UIImage?

    private var crestURL: URL? { store.data?.teams?[team]?.crest }

    static func initials(for team: String) -> String {
        let words = team.replacingOccurrences(of: "'", with: "").split(separator: " ")
        if words.count >= 2 { return String(words[0].prefix(1) + words[1].prefix(1)).uppercased() }
        return String(team.prefix(3)).uppercased()
    }

    private var color: Color {
        let h = team.unicodeScalars.reduce(5381) { ($0 &* 33) &+ Int($1.value) }
        return Color(hue: Double(abs(h) % 360) / 360, saturation: 0.55, brightness: 0.75)
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Text(store.data?.teams?[team]?.short ?? Self.initials(for: team))
                    .font(.system(size: size * 0.32, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(color, in: Circle())
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: crestURL) {
            guard let url = crestURL else { return }
            if let img = CrestCache.shared.cached(url) {
                image = img
            } else {
                image = await CrestCache.shared.load(url)
            }
        }
    }
}

struct FormView: View {
    let form: String

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(form.enumerated()), id: \.offset) { _, c in
                Text(c == "W" ? "G" : c == "D" ? "E" : "P")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 15, height: 15)
                    .background(c == "W" ? Color.green : c == "D" ? Color.gray : Color.red,
                                in: RoundedRectangle(cornerRadius: 3))
            }
        }
        .accessibilityLabel("Forma: \(form)")
    }
}

struct EmptyDataView: View {
    @Environment(DataStore.self) private var store
    var body: some View {
        ContentUnavailableView {
            Label("Sin datos", systemImage: "tray")
        } description: {
            Text(store.errorMessage ?? "Cargando…")
        } actions: {
            Button("Reintentar") { Task { await store.refresh() } }
        }
    }
}

/// Encabezado de un partido en rejilla de 3 columnas (local · empate · visitante), alineada por filas:
/// escudos/hora, nombres/“Empate”, (posición), porcentajes. `compact` = versión de la lista.
struct MatchupHeader: View {
    @Environment(DataStore.self) private var store
    let fixture: Fixture
    var compact = false

    private var p: Prediction { fixture.prediction }

    var body: some View {
        Grid(horizontalSpacing: 8, verticalSpacing: compact ? 4 : 6) {
            GridRow {
                TeamBadge(team: fixture.home, size: compact ? 38 : 52).cell()
                timeBlock.cell()
                TeamBadge(team: fixture.away, size: compact ? 38 : 52).cell()
            }
            GridRow {
                name(fixture.home)
                Text("Empate")
                    .font((compact ? Font.footnote : .subheadline))
                    .foregroundStyle(.secondary)
                    .cell()
                name(fixture.away)
            }
            if !compact {
                GridRow {
                    standing(fixture.home)
                    Color.clear.frame(height: 1).cell()
                    standing(fixture.away)
                }
            }
            GridRow {
                pill(p.home, fixture.favourite == .home)
                pill(p.draw, fixture.favourite == .draw)
                pill(p.away, fixture.favourite == .away)
            }
            .padding(.top, 2)
        }
        .accessibilityElement(children: .combine)
    }

    private var timeBlock: some View {
        VStack(spacing: compact ? 2 : 4) {
            if !compact, let r = fixture.round {
                Text("Jornada \(r)").font(.caption2.weight(.semibold))
            }
            if !compact {
                Text(fixture.kickoff, format: .dateTime.weekday(.abbreviated).day().month()).font(.caption)
            }
            Text(fixture.kickoff, format: .dateTime.hour().minute())
                .font((compact ? Font.subheadline : .title3).monospacedDigit().weight(.semibold))
        }
        .foregroundStyle(.secondary)
    }

    private func name(_ team: String) -> some View {
        Text(team)
            .font((compact ? Font.footnote : .subheadline).weight(.semibold))
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .cell()
    }

    private func standing(_ team: String) -> some View {
        Text(store.standing(for: team).map { "\($0.position).º · \($0.points) pts" } ?? "")
            .font(.caption)
            .foregroundStyle(.secondary)
            .cell()
    }

    private func pill(_ prob: Double, _ fav: Bool) -> some View {
        Text(prob.pct)
            .font((compact ? Font.headline : .title2).monospacedDigit().bold())
            .foregroundStyle(fav ? .white : .primary)
            .padding(.horizontal, compact ? 10 : 14)
            .padding(.vertical, compact ? 2 : 4)
            .background(fav ? Palette.highlight : Color.gray.opacity(0.12), in: Capsule())
            .cell()
    }
}

private extension View {
    /// Celda de ancho igual en la rejilla, contenido centrado.
    func cell() -> some View { frame(maxWidth: .infinity) }
}
