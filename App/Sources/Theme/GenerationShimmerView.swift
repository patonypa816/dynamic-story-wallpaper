import SwiftUI

/// Subtle Apple Intelligence-inspired iridescent glow used locally on frames currently being generated,
/// replacing intrusive full-screen blocking spinners.
struct GenerationShimmerView: View {
    var compact: Bool = false
    var title: String? = nil
    var subtitle: String? = nil
    var cancelLabel: String? = nil
    var onCancel: (() -> Void)? = nil

    @State private var phase: CGFloat = -1.0

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color.indigo.opacity(0.28),
                    Color.blue.opacity(0.22),
                    Color.purple.opacity(0.26),
                    Color.orange.opacity(0.18),
                ],
                startPoint: UnitPoint(x: phase, y: 0.0),
                endPoint: UnitPoint(x: phase + 1.4, y: 1.0)
            )
            .background(Color.black.opacity(0.65))

            if compact {
                Image(systemName: "sparkles")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .symbolEffect(.pulse, isActive: true)
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 38))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [.white, Color.cyan.opacity(0.9), Color.purple.opacity(0.85)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .symbolEffect(.pulse, isActive: true)

                    if let title {
                        Text(title)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                    if let subtitle {
                        Text(subtitle)
                            .font(.callout)
                            .foregroundStyle(.white.opacity(0.75))
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 380)
                    }
                    if let onCancel {
                        Button(role: .cancel, action: onCancel) {
                            Label(cancelLabel ?? "Stop", systemImage: "stop.fill")
                        }
                        .studioSecondaryButton()
                        .controlSize(.small)
                        .padding(.top, 4)
                    }
                }
                .padding(28)
            }
        }
        .onAppear {
            withAnimation(.linear(duration: 2.2).repeatForever(autoreverses: true)) {
                phase = 0.6
            }
        }
    }
}
