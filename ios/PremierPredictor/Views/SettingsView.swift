import SwiftUI

struct SettingsView: View {
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            Form {
                Section {
                    TextField("URL de predictions.json", text: $store.dataURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.footnote.monospaced())
                    Button {
                        Task { await store.refresh() }
                    } label: {
                        HStack {
                            Text("Actualizar ahora")
                            if store.isLoading { Spacer(); ProgressView() }
                        }
                    }
                    if let err = store.errorMessage {
                        Text(err).font(.footnote).foregroundStyle(.red)
                    }
                } header: {
                    Text("Fuente de datos")
                } footer: {
                    Text("Los datos se publican cada hora en GitHub Pages y la app se actualiza sola al abrirla. Para desarrollo local puedes usar http://localhost:8000/predictions.json.")
                }
                if let src = store.data?.oddsSources {
                    Section {
                        LabeledContent("football-data.co.uk", value: src.footballData ? "Activa" : "—")
                        LabeledContent("The Odds API", value: src.oddsApi ? "Activa" : "Sin clave")
                        if let left = src.oddsApiRemaining {
                            LabeledContent("Créditos restantes este mes", value: left)
                        }
                    } header: {
                        Text("Fuentes de cuotas")
                    } footer: {
                        Text("football-data solo publica la jornada en curso (2–3 días antes). Para tener cuotas de más partidos, crea una clave gratis en the-odds-api.com y guárdala en model/.odds_api_key.")
                    }
                }
                if let d = store.data {
                    Section("Datos actuales") {
                        LabeledContent("Generados", value: d.generatedAt.formatted(date: .abbreviated, time: .shortened))
                        LabeledContent("Temporada", value: d.season)
                        LabeledContent("Modelo", value: d.model.name)
                    }
                }
            }
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } }
            }
        }
    }
}
