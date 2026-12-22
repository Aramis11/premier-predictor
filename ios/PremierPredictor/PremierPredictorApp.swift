import SwiftUI

@main
struct PremierPredictorApp: App {
    @State private var store = DataStore()
    @State private var showSplash = true

    var body: some Scene {
        WindowGroup {
            ZStack {
                RootView()
                if showSplash {
                    SplashView()
                        .transition(.opacity)
                        .zIndex(1)
                }
            }
            .environment(store)
            .task {
                // la app carga detrás (datos locales + descarga); el splash se muestra un momento
                try? await Task.sleep(for: .seconds(1.6))
                withAnimation(.easeInOut(duration: 0.4)) { showSplash = false }
            }
        }
    }
}

struct RootView: View {
    @Environment(DataStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    // `-initialTab N` como argumento de lanzamiento abre directamente esa pestaña (útil para pruebas)
    @State private var tab = UserDefaults.standard.integer(forKey: "initialTab")

    var body: some View {
        TabView(selection: $tab) {
            MatchesView()
                .tabItem { Label("Partidos", systemImage: "sportscourt") }.tag(0)
            StandingsView()
                .tabItem { Label("Tabla", systemImage: "list.number") }.tag(1)
            RatingsView()
                .tabItem { Label("Equipos", systemImage: "chart.xyaxis.line") }.tag(2)
            TrackingView()
                .tabItem { Label("Aciertos", systemImage: "checkmark.seal") }.tag(3)
        }
        // datos frescos al abrir la app y al volver a ella
        .task { await store.refreshIfStale() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await store.refreshIfStale() } }
        }
    }
}
