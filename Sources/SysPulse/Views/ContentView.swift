import SwiftUI

struct ContentView: View {
    @ObservedObject var store: TelemetryStore
    @Namespace private var navNamespace
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            AmbientGlassBackdrop(theme: store.backdropTheme)

            HStack(spacing: 0) {
                // Floating Liquid Glass Sidebar
                sidebar
                    .padding(.leading, 14)
                    .padding(.vertical, 14)
                    .padding(.top, 26) // space for native window traffic lights

                // Main Content Area
                ZStack {
                    switch store.selectedSection {
                    case .overview:
                        OverviewView(store: store)
                    case .network:
                        NetworkView(store: store)
                    case .internetApps:
                        InternetAppsView(store: store)
                    case .processorPower:
                        ProcessorPowerView(store: store)
                    case .memoryStorage:
                        MemoryStorageView(store: store)
                    case .devices:
                        DevicesView(store: store)
                    case .settings:
                        SettingsView(store: store)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, 26)
            }
        }
        .frame(minWidth: 1060, minHeight: 680)
        .preferredColorScheme(store.appearanceMode.colorScheme)
    }

    private var sidebar: some View {
        let theme = store.backdropTheme
        let isDark = colorScheme == .dark
        let accent = theme.primaryAccent
        let accent2 = theme.secondaryAccent

        return GlassCard(cornerRadius: 24, padding: 12) {
            VStack(alignment: .leading, spacing: 14) {
                // Brand Mark
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [accent, accent2],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 32, height: 32)
                            .shadow(color: accent.opacity(0.45), radius: 8, y: 2)
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("SYSTEM MONITOR")
                            .font(.system(size: 12.2, weight: .bold, design: .rounded))
                            .tracking(0.35)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Text("Live Telemetry")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.top, 2)

                // Navigation Pills — crisp theme-matched highlight drawn behind label (no nested glassEffect overlay)
                VStack(spacing: 5) {
                    ForEach(NavigationSection.allCases) { section in
                        let selected = store.selectedSection == section
                        Button {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                                store.selectedSection = section
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: section.symbol)
                                    .font(.system(size: 13.5, weight: selected ? .bold : .medium))
                                    .foregroundStyle(selected ? (isDark ? Color.white : accent) : .secondary)
                                    .frame(width: 20)
                                Text(section.rawValue)
                                    .font(.system(size: 12.8, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? (isDark ? Color.white : Color.primary) : .secondary)
                                Spacer()
                                if selected {
                                    Circle()
                                        .fill(accent)
                                        .frame(width: 5, height: 5)
                                        .shadow(color: accent.opacity(0.9), radius: 4)
                                }
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .background {
                                if selected {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(theme.highlightGradient(isDark: isDark))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .strokeBorder(
                                                    LinearGradient(
                                                        colors: [
                                                            accent.opacity(isDark ? 0.72 : 0.62),
                                                            accent2.opacity(isDark ? 0.42 : 0.35)
                                                        ],
                                                        startPoint: .topLeading,
                                                        endPoint: .bottomTrailing
                                                    ),
                                                    lineWidth: 1
                                                )
                                        )
                                        .shadow(color: accent.opacity(isDark ? 0.28 : 0.16), radius: 8, y: 2)
                                        .matchedGeometryEffect(id: "activeNav", in: navNamespace)
                                }
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Spacer()

                // Compact Live Status Footer
                VStack(alignment: .leading, spacing: 8) {
                    Divider().opacity(0.3)

                    HStack {
                        StatusPill(
                            text: store.isPaused ? "Paused" : "Live",
                            color: store.isPaused ? SysPalette.warning : SysPalette.healthy,
                            pulsing: !store.isPaused
                        )
                        Spacer()
                        Button {
                            store.togglePause()
                        } label: {
                            Image(systemName: store.isPaused ? "play.fill" : "pause.fill")
                                .font(.system(size: 11, weight: .bold))
                        }
                        .adaptiveGlassButtonStyle()
                        .controlSize(.small)
                    }

                    VStack(spacing: 4) {
                        MetricMiniRow(
                            label: "Wi-Fi",
                            value: ByteFormatter.compactSpeed(store.snapshot.network.wifi?.downloadBytesPerSec ?? 0, unit: store.speedUnit),
                            valueColor: SysPalette.wifi
                        )
                        MetricMiniRow(
                            label: "Eth",
                            value: ByteFormatter.compactSpeed(store.snapshot.network.ethernet?.downloadBytesPerSec ?? 0, unit: store.speedUnit),
                            valueColor: SysPalette.ethernet
                        )
                        MetricMiniRow(
                            label: "Power",
                            value: String(format: "%.1f W", store.snapshot.power.totalWatts),
                            valueColor: SysPalette.power
                        )
                    }
                    .padding(.horizontal, 4)
                }
            }
        }
        .frame(width: 214)
    }
}
