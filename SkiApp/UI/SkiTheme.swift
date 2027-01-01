import SwiftUI

/// Glacier-inspired semantic colors. Named assets adapt automatically to the app's
/// selected appearance, including system appearance and the in-app override.
enum SkiTheme {
    static let accent = Color("AccentColor")
    static let canvas = Color("SkiCanvas")
    static let surface = Color("SkiSurface")
    static let heroTop = Color("SkiHeroTop")
    static let heroBottom = Color("SkiHeroBottom")
    static let action = Color("SkiAction")
    static let altitude = Color("SkiAltitude")
    // Red is intentionally reserved for stopping, deletion and errors, not decoration.
    static let danger = Color(red: 0.77, green: 0.12, blue: 0.16)
}

/// Shared by the plan, satellite overlay and measured relief. The dark
/// edge separates snow from the light canvas and from bright imagery.
enum PisteSnow {
    static let rim = Color(red: 0.32, green: 0.37, blue: 0.42)
    static let shadow = Color(red: 0.72, green: 0.76, blue: 0.80)
    static let gradient = Gradient(colors: [
        .white, Color(red: 0.89, green: 0.91, blue: 0.93), .white,
        Color(red: 0.82, green: 0.85, blue: 0.88)
    ])
}

extension View {
    func skiListBackground() -> some View {
        scrollContentBackground(.hidden)
            .background(SkiTheme.canvas.ignoresSafeArea())
    }

    func skiRowBackground() -> some View {
        listRowBackground(SkiTheme.surface)
    }
}
