import SwiftUI

enum SysPalette {
    static let wifi = Color(red: 0.22, green: 0.78, blue: 1.0)       // Electric Cyan
    static let ethernet = Color(red: 0.42, green: 0.56, blue: 1.0)   // Indigo Blue
    static let upload = Color(red: 0.73, green: 0.45, blue: 1.0)     // Luminous Violet
    static let download = Color(red: 0.18, green: 0.86, blue: 0.75)  // Aqua Mint
    static let cpu = Color(red: 0.36, green: 0.67, blue: 1.0)        // Sky Cobalt
    static let cpuSystem = Color(red: 1.0, green: 0.42, blue: 0.48)  // Coral Rose
    static let power = Color(red: 1.0, green: 0.72, blue: 0.22)      // Solar Amber
    static let memory = Color(red: 0.68, green: 0.48, blue: 1.0)     // Orchid Purple
    static let memoryWired = Color(red: 1.0, green: 0.50, blue: 0.36)
    static let memoryCompressed = Color(red: 0.98, green: 0.78, blue: 0.26)
    static let memoryCached = Color(red: 0.25, green: 0.82, blue: 0.88)
    static let diskRead = Color(red: 0.20, green: 0.85, blue: 0.58)  // Emerald
    static let diskWrite = Color(red: 1.0, green: 0.56, blue: 0.28)  // Tangerine
    static let gpu = Color(red: 0.94, green: 0.42, blue: 0.78)       // Magenta
    static let healthy = Color(red: 0.22, green: 0.88, blue: 0.55)
    static let warning = Color(red: 1.0, green: 0.72, blue: 0.20)
    static let critical = Color(red: 1.0, green: 0.36, blue: 0.38)
}

extension BackdropTheme {
    var primaryAccent: Color {
        switch self {
        case .aurora: return Color(red: 0.26, green: 0.76, blue: 1.0)
        case .ocean: return Color(red: 0.14, green: 0.84, blue: 0.82)
        case .solar: return Color(red: 1.0, green: 0.60, blue: 0.26)
        case .graphite: return Color(red: 0.62, green: 0.74, blue: 0.90)
        }
    }

    var secondaryAccent: Color {
        switch self {
        case .aurora: return Color(red: 0.64, green: 0.40, blue: 1.0)
        case .ocean: return Color(red: 0.24, green: 0.54, blue: 1.0)
        case .solar: return Color(red: 0.96, green: 0.34, blue: 0.52)
        case .graphite: return Color(red: 0.46, green: 0.58, blue: 0.74)
        }
    }

    func highlightGradient(isDark: Bool) -> LinearGradient {
        LinearGradient(
            colors: [
                primaryAccent.opacity(isDark ? 0.34 : 0.26),
                secondaryAccent.opacity(isDark ? 0.26 : 0.18)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

// MARK: - Ambient Liquid Glass Backdrop

struct AmbientGlassBackdrop: View {
    let theme: BackdropTheme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        ZStack {
            // Base rich tinted surface so desktop/window has crisp contrast
            baseColor(isDark: isDark)

            // Soft layered radial aurora orbs that refract beautifully through macOS 26 Liquid Glass
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                ZStack {
                    Circle()
                        .fill(orbColors.0.opacity(isDark ? 0.34 : 0.28))
                        .frame(width: max(w, h) * 0.62)
                        .blur(radius: 120)
                        .position(x: w * 0.14, y: h * 0.12)

                    Circle()
                        .fill(orbColors.1.opacity(isDark ? 0.28 : 0.22))
                        .frame(width: max(w, h) * 0.58)
                        .blur(radius: 130)
                        .position(x: w * 0.86, y: h * 0.18)

                    Circle()
                        .fill(orbColors.2.opacity(isDark ? 0.24 : 0.18))
                        .frame(width: max(w, h) * 0.55)
                        .blur(radius: 135)
                        .position(x: w * 0.56, y: h * 0.88)

                    Circle()
                        .fill(orbColors.3.opacity(isDark ? 0.20 : 0.14))
                        .frame(width: max(w, h) * 0.42)
                        .blur(radius: 110)
                        .position(x: w * 0.20, y: h * 0.78)
                }
            }
            .allowsHitTesting(false)
        }
        .ignoresSafeArea()
    }

    private func baseColor(isDark: Bool) -> Color {
        switch (theme, isDark) {
        case (.aurora, true): return Color(red: 0.05, green: 0.06, blue: 0.11)
        case (.ocean, true): return Color(red: 0.03, green: 0.07, blue: 0.12)
        case (.solar, true): return Color(red: 0.09, green: 0.06, blue: 0.07)
        case (.graphite, true): return Color(red: 0.07, green: 0.075, blue: 0.09)
        case (.aurora, false): return Color(red: 0.92, green: 0.94, blue: 0.98)
        case (.ocean, false): return Color(red: 0.90, green: 0.95, blue: 0.98)
        case (.solar, false): return Color(red: 0.97, green: 0.94, blue: 0.91)
        case (.graphite, false): return Color(red: 0.93, green: 0.935, blue: 0.95)
        }
    }

    private var orbColors: (Color, Color, Color, Color) {
        switch theme {
        case .aurora:
            return (
                Color(red: 0.16, green: 0.52, blue: 1.0),
                Color(red: 0.56, green: 0.26, blue: 0.98),
                Color(red: 0.08, green: 0.78, blue: 0.74),
                Color(red: 0.95, green: 0.36, blue: 0.66)
            )
        case .ocean:
            return (
                Color(red: 0.06, green: 0.62, blue: 0.98),
                Color(red: 0.04, green: 0.80, blue: 0.72),
                Color(red: 0.22, green: 0.40, blue: 0.95),
                Color(red: 0.18, green: 0.88, blue: 0.95)
            )
        case .solar:
            return (
                Color(red: 1.0, green: 0.52, blue: 0.20),
                Color(red: 0.95, green: 0.28, blue: 0.48),
                Color(red: 1.0, green: 0.76, blue: 0.26),
                Color(red: 0.68, green: 0.32, blue: 0.92)
            )
        case .graphite:
            return (
                Color(red: 0.38, green: 0.48, blue: 0.66),
                Color(red: 0.32, green: 0.36, blue: 0.48),
                Color(red: 0.28, green: 0.55, blue: 0.62),
                Color(red: 0.48, green: 0.44, blue: 0.56)
            )
        }
    }
}

// MARK: - macOS 13+ / 26+ Adaptive Liquid Glass Compatibility

struct AdaptiveGlassContainer<Content: View>: View {
    var spacing: CGFloat? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

extension View {
    @ViewBuilder
    func adaptiveGlass<S: Shape>(
        tint: Color? = nil,
        interactive: Bool = false,
        in shape: S
    ) -> some View {
        if #available(macOS 26.0, *) {
            let glass: Glass = {
                var base = Glass.regular
                if let tint { base = base.tint(tint) }
                if interactive { base = base.interactive() }
                return base
            }()
            self.glassEffect(glass, in: shape)
        } else {
            self
                .background(shape.fill(.ultraThinMaterial))
                .background {
                    if let tint {
                        shape.fill(tint)
                    }
                }
        }
    }

    @ViewBuilder
    func adaptiveGlassButtonStyle() -> some View {
        if #available(macOS 26.0, *) {
            self.buttonStyle(.glass)
        } else {
            self.buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    func adaptiveGlassProminentButtonStyle() -> some View {
        if #available(macOS 26.0, *) {
            self.buttonStyle(.glassProminent)
        } else {
            self.buttonStyle(.borderedProminent)
        }
    }
}

// MARK: - Liquid Glass Card Surface

struct GlassCard<Content: View>: View {
    var cornerRadius: CGFloat = 22
    var padding: CGFloat = 18
    var tint: Color? = nil
    var interactive: Bool = false
    @ViewBuilder let content: () -> Content

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let resolvedTint = tint?.opacity(colorScheme == .dark ? 0.18 : 0.14)

        content()
            .padding(padding)
            .adaptiveGlass(tint: resolvedTint, interactive: interactive, in: shape)
            .overlay(
                shape
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.24 : 0.72),
                                Color.white.opacity(colorScheme == .dark ? 0.05 : 0.18),
                                Color.white.opacity(colorScheme == .dark ? 0.10 : 0.35)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.75
                    )
                    .allowsHitTesting(false)
            )
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.08),
                radius: 18,
                x: 0,
                y: 8
            )
    }
}

// MARK: - Section Header & Pill Components

struct CardHeader: View {
    let title: String
    var subtitle: String? = nil
    let symbol: String
    let accent: Color
    var badge: String? = nil

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(accent.opacity(0.18))
                    .frame(width: 30, height: 30)
                Image(systemName: symbol)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(accent)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if let badge {
                StatusPill(text: badge, color: accent)
            }
        }
    }
}

struct StatusPill: View {
    let text: String
    let color: Color
    var pulsing: Bool = false

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
                .shadow(color: color.opacity(0.8), radius: pulsing ? 4 : 0)
            Text(text)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(color)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(color.opacity(0.14), in: Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.28), lineWidth: 0.6))
    }
}

// MARK: - Ring Gauge

struct GlassRingGauge: View {
    let fraction: Double
    let color: Color
    var secondaryColor: Color? = nil
    var lineWidth: CGFloat = 10
    var primaryText: String
    var secondaryText: String

    var body: some View {
        let clamped = min(max(fraction, 0), 1)
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.08), lineWidth: lineWidth)

            Circle()
                .trim(from: 0, to: clamped)
                .stroke(
                    AngularGradient(
                        colors: [color.opacity(0.75), secondaryColor ?? color, color],
                        center: .center,
                        startAngle: .degrees(0),
                        endAngle: .degrees(360)
                    ),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .shadow(color: color.opacity(0.45), radius: 6)
                .animation(.smooth(duration: 0.45), value: clamped)

            VStack(spacing: 1) {
                Text(primaryText)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                Text(secondaryText)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}
