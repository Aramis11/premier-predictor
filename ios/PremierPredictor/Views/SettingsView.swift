import SwiftUI

struct SettingsView: View {
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let d = store.data {
                        LabeledContent("Actualizado") {
                            Text(d.generatedAt, format: .relative(presentation: .named))
                        }
                    }
                    Button {
                        Task { await store.refresh() }
                    } label: {
                        HStack {
                            Text("Actualizar ahora")
                            if store.isLoading { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(store.isLoading)
                    if let err = store.errorMessage {
                        Text(err).font(.footnote).foregroundStyle(.red)
                    }
                } footer: {
                    Text("ET by Edwin Tunjano")
                        .frame(maxWidth: .infinity)
                        .padding(.top, 24)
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
