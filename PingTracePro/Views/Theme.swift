import SwiftUI

enum TelemetryTheme {
    // Brand cyan-to-emerald palette matching the app icon
    static let cyan = Color(red: 0.10, green: 0.80, blue: 0.94)
    static let emerald = Color(red: 0.14, green: 0.86, blue: 0.62)
    static let amber = Color(red: 0.98, green: 0.68, blue: 0.18)
    static let coral = Color(red: 0.98, green: 0.34, blue: 0.38)

    static let brandGradient = LinearGradient(
        colors: [cyan, emerald],
        startPoint: .leading,
        endPoint: .trailing
    )

    static func canvasBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.065, green: 0.082, blue: 0.115)
            : Color(red: 0.945, green: 0.960, blue: 0.980)
    }

    static func cardFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.105, green: 0.128, blue: 0.172)
            : Color.white
    }

    static func cardElevatedFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.13, green: 0.16, blue: 0.215)
            : Color(red: 0.98, green: 0.988, blue: 0.996)
    }

    static func cardBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.09)
            : Color.black.opacity(0.07)
    }

    static func subtleDivider(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.06)
            : Color.black.opacity(0.06)
    }

    static func latencyColor(_ ms: Double?, threshold: Double = 100) -> Color {
        guard let ms else { return .secondary }
        if ms > threshold { return coral }
        if ms > threshold * 0.6 { return amber }
        return emerald
    }

    static func healthLabel(currentMs: Double?, lossPct: Double, threshold: Double) -> (String, Color) {
        if lossPct >= 10 { return ("DEGRADED", coral) }
        if lossPct > 0 { return ("UNSTABLE", amber) }
        guard let ms = currentMs else { return ("IDLE", .secondary) }
        if ms > threshold { return ("HIGH LATENCY", coral) }
        if ms > threshold * 0.6 { return ("ELEVATED", amber) }
        if ms < 30 { return ("EXCELLENT", emerald) }
        return ("GOOD", cyan)
    }
}

struct TelemetryCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    var cornerRadius: CGFloat = 12
    var padding: CGFloat = 14
    var accentBorder: Color? = nil

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(TelemetryTheme.cardFill(colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        accentBorder ?? TelemetryTheme.cardBorder(colorScheme),
                        lineWidth: 1
                    )
            )
            .shadow(
                color: colorScheme == .dark ? Color.black.opacity(0.28) : Color.black.opacity(0.05),
                radius: colorScheme == .dark ? 8 : 6,
                x: 0,
                y: 2
            )
    }
}

extension View {
    func telemetryCard(cornerRadius: CGFloat = 12, padding: CGFloat = 14, accentBorder: Color? = nil) -> some View {
        modifier(TelemetryCardModifier(cornerRadius: cornerRadius, padding: padding, accentBorder: accentBorder))
    }
}

struct PulseDot: View {
    let color: Color
    let isActive: Bool
    @State private var pulsing = false

    var body: some View {
        ZStack {
            if isActive {
                Circle()
                    .fill(color.opacity(0.35))
                    .frame(width: 16, height: 16)
                    .scaleEffect(pulsing ? 1.35 : 0.75)
                    .opacity(pulsing ? 0.0 : 0.85)
                    .animation(.easeOut(duration: 1.5).repeatForever(autoreverses: false), value: pulsing)
            }

            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .shadow(color: isActive ? color.opacity(0.65) : .clear, radius: 4)
        }
        .frame(width: 16, height: 16)
        .onAppear {
            pulsing = true
        }
    }
}

struct MiniSparkline: View {
    let values: [Double]
    let color: Color

    var body: some View {
        GeometryReader { geo in
            if values.count >= 2 {
                let minVal = (values.min() ?? 0) * 0.9
                let maxVal = max((values.max() ?? 1) * 1.1, minVal + 1)
                let range = maxVal - minVal

                Path { path in
                    for (idx, val) in values.enumerated() {
                        let x = geo.size.width * CGFloat(idx) / CGFloat(values.count - 1)
                        let normalized = CGFloat((val - minVal) / range)
                        let y = geo.size.height * (1.0 - normalized)
                        if idx == 0 {
                            path.move(to: CGPoint(x: x, y: y))
                        } else {
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                }
                .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            } else {
                Path { path in
                    path.move(to: CGPoint(x: 0, y: geo.size.height / 2))
                    path.addLine(to: CGPoint(x: geo.size.width, y: geo.size.height / 2))
                }
                .stroke(Color.secondary.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
            }
        }
    }
}
