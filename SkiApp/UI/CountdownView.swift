import SwiftUI

struct CountdownView: View {
    let seconds: Int
    let cancel: () -> Void
    @Environment(\.verticalSizeClass) private var height

    var body: some View {
        VStack(spacing: 16) {
            ScrollView {
                VStack(spacing: 20) {
                    Text("Aufnahme startet in").font(.title2.bold())
                    Text("\(seconds)")
                        .font(.system(size: height == .compact ? 82 : 156, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .accessibilityLabel(seconds == 1 ? "1 Sekunde" : "\(seconds) Sekunden")
                        .accessibilityIdentifier("countdown")
                    Label("GPS wird vorbereitet", systemImage: "location.fill")
                        .font(.headline)
                    Text("Bis zum Start geöffnet lassen. Sperren oder App-Wechsel kann den Start abbrechen.")
                        .font(.body)
                        .accessibilityIdentifier("countdownHint")
                }
                .frame(maxWidth: .infinity)
                .padding(.top, height == .compact ? 0 : 44)
                .multilineTextAlignment(.center)
            }
            .scrollBounceBehavior(.basedOnSize)
            Button(action: cancel) {
                Label("Abbrechen", systemImage: "xmark")
                    .font(.title2.bold())
                    .frame(maxWidth: .infinity, minHeight: 58)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .tint(.white).foregroundStyle(SkiTheme.heroBottom)
            .accessibilityIdentifier("cancelStart")
        }
        .foregroundStyle(.white)
        .padding(24)
        .background(
            LinearGradient(colors: [SkiTheme.heroTop, SkiTheme.heroBottom],
                           startPoint: .topTrailing, endPoint: .bottomLeading).ignoresSafeArea())
        .accessibilityAction(.escape, cancel)
    }
}
