import SwiftUI

/// Pantalla de carga con la marca: logo ET, nombre de la app y "by Edwin Tunjano".
struct SplashView: View {
    @State private var appear = false

    static let navy = Color("BrandNavy")
    static let blue = Color(red: 0.18, green: 0.44, blue: 0.93)
    static let green = Color(red: 0.20, green: 0.84, blue: 0.47)

    var body: some View {
        ZStack {
            Self.navy.ignoresSafeArea()
            // brillo azul detrás del logo
            RadialGradient(colors: [Self.blue.opacity(0.55), .clear], center: .center, startRadius: 10, endRadius: 320)
                .ignoresSafeArea()
                .opacity(appear ? 1 : 0)

            VStack(spacing: 22) {
                ETLogo(size: 116)
                    .scaleEffect(appear ? 1 : 0.85)
                VStack(spacing: 6) {
                    Text("ET Score")
                        .font(.system(size: 34, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                    Text("Pronósticos de la Premier League")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                }
                ProgressView()
                    .tint(.white)
                    .padding(.top, 8)
            }
            .opacity(appear ? 1 : 0)

            VStack {
                Spacer()
                HStack(spacing: 4) {
                    Text("ET").fontWeight(.heavy)
                    Text("by Edwin Tunjano")
                }
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.75))
                .padding(.bottom, 24)
                .opacity(appear ? 1 : 0)
            }
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.6)) { appear = true }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("ET Score, by Edwin Tunjano. Cargando")
    }
}

/// Logo ET (mismo diseño que el icono de la app), dibujado en vectorial.
struct ETLogo: View {
    var size: CGFloat = 96

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
                .fill(LinearGradient(colors: [SplashView.navy, SplashView.blue],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
                        .stroke(.white.opacity(0.15), lineWidth: 1)
                )
            VStack(spacing: size * 0.04) {
                Text("ET")
                    .font(.system(size: size * 0.46, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                Capsule()
                    .fill(SplashView.green)
                    .frame(width: size * 0.28, height: size * 0.035)
            }
            .offset(y: size * 0.02)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.3), radius: 16, y: 8)
        .accessibilityHidden(true)
    }
}

#Preview {
    SplashView()
}
