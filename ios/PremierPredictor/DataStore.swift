import Foundation
import Observation

/// Carga predictions.json: caché local → bundle; `refresh()` lo descarga de la URL configurada.
@MainActor
@Observable
final class DataStore {
    /// Publicado cada hora por GitHub Actions (ver .github/workflows/update.yml).
    static let defaultURL = "https://GITHUB_USER.github.io/premier-predictor/predictions.json"
    private static let legacyLocalURL = "http://localhost:8000/predictions.json"

    private(set) var data: PredictionsFile?
    private(set) var isLoading = false
    var errorMessage: String?

    var dataURL: String {
        didSet { UserDefaults.standard.set(dataURL, forKey: "dataURL") }
    }

    private var cacheFile: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("predictions.json")
    }

    init() {
        let saved = UserDefaults.standard.string(forKey: "dataURL")
        // migración: quien tenía la URL local de desarrollo pasa a la publicada
        dataURL = (saved == nil || saved == Self.legacyLocalURL) ? Self.defaultURL : saved!
        loadLocal()
    }

    func loadLocal() {
        let candidates = [cacheFile, Bundle.main.url(forResource: "predictions", withExtension: "json")].compactMap { $0 }
        for url in candidates {
            if let raw = try? Data(contentsOf: url), let file = try? JSONDecoder.predictions.decode(PredictionsFile.self, from: raw) {
                // usa el más reciente entre caché y bundle
                if data == nil || file.generatedAt > data!.generatedAt { data = file }
            }
        }
        if data == nil { errorMessage = "No hay datos. Genera predictions.json con el modelo." }
    }

    /// Actualiza al abrir la app o al volver a ella, si los datos tienen más de `maxAge`.
    func refreshIfStale(maxAge: TimeInterval = 30 * 60) async {
        if let d = data, Date().timeIntervalSince(lastFetch ?? d.generatedAt) < maxAge { return }
        await refresh()
    }

    private var lastFetch: Date?

    func refresh() async {
        guard let url = URL(string: dataURL) else {
            errorMessage = "URL inválida"
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            var req = URLRequest(url: url)
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.timeoutInterval = 15
            let (raw, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
                throw URLError(.badServerResponse)
            }
            let file = try JSONDecoder.predictions.decode(PredictionsFile.self, from: raw)
            try? raw.write(to: cacheFile, options: .atomic)
            data = file
            lastFetch = Date()
            errorMessage = nil
        } catch {
            errorMessage = "No se pudo actualizar: \(error.localizedDescription)"
        }
    }

    func rating(for team: String) -> TeamRating? { data?.ratings.first { $0.team == team } }
    func standing(for team: String) -> StandingRow? { data?.standings.first { $0.team == team } }
}
