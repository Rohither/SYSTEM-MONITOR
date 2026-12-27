import SwiftUI
import AppKit

struct MenuBarLabelView: View {
    @ObservedObject var store: TelemetryStore

    var body: some View {
        let snap = store.snapshot
        var segments: [String] = []
        if store.showSpeedInMenuBar {
            segments.append("↓\(ByteFormatter.compactSpeed(snap.network.combinedDownloadBps, unit: store.speedUnit)) ↑\(ByteFormatter.compactSpeed(snap.network.combinedUploadBps, unit: store.speedUnit))")
        }
        if store.showCPUInMenuBar {
            segments.append(String(format: "CPU %.0f%%", snap.cpu.totalUsage))
        }
        if store.showPowerInMenuBar {
            segments.append(String(format: "%.0fW", snap.power.totalWatts))
        }
        if store.showRAMInMenuBar {
            segments.append(String(format: "RAM %.0f%%", snap.memory.usedFraction * 100))
        }
        let text = segments.isEmpty ? "SYSTEM MONITOR" : segments.joined(separator: "  ")

        return HStack(spacing: 4) {
            Image(systemName: "waveform.path.ecg")
            Text(text)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .monospacedDigit()
        }
    }
}

struct MenuBarPopoverView: View {
    @ObservedObject var store: TelemetryStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let snap = store.snapshot
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack {
                HStack(spacing: 7) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(store.backdropTheme.primaryAccent)
                    Text("SYSTEM MONITOR")
                        .font(.system(size: 13.5, weight: .bold, design: .rounded))
                }
                Spacer()
                StatusPill(text: store.isPaused ? "Paused" : "Live", color: store.isPaused ? SysPalette.warning : SysPalette.healthy, pulsing: !store.isPaused)
            }

            // Wi-Fi & Ethernet Quick Readout
            HStack(spacing: 8) {
                quickNetBox(
                    title: "Wi-Fi",
                    symbol: "wifi",
                    down: snap.network.wifi?.downloadBytesPerSec ?? 0,
                    up: snap.network.wifi?.uploadBytesPerSec ?? 0,
                    color: SysPalette.wifi
                )
                quickNetBox(
                    title: "Ethernet",
                    symbol: "cable.connector",
                    down: snap.network.ethernet?.downloadBytesPerSec ?? 0,
                    up: snap.network.ethernet?.uploadBytesPerSec ?? 0,
                    color: SysPalette.ethernet
                )
            }

            // CPU, Power, Memory, Disk Grid
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                miniStat("CPU", String(format: "%.0f%%", snap.cpu.totalUsage), snap.cpu.currentFrequencyGHz > 0 ? String(format: "%.2f GHz", snap.cpu.currentFrequencyGHz) : "Active", SysPalette.cpu)
                miniStat("Power", String(format: "%.1f W", snap.power.totalWatts), snap.power.sourceLabel, SysPalette.power)
                miniStat("Memory", ByteFormatter.bytes(snap.memory.usedBytes), snap.memory.pressure.rawValue, SysPalette.memory)
                miniStat("Disk I/O", ByteFormatter.diskSpeed(snap.disk.readBytesPerSec), "W: \(ByteFormatter.diskSpeed(snap.disk.writeBytesPerSec))", SysPalette.diskRead)
            }

            // Top 3 Network Apps
            if !snap.networkApps.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Top Network Apps")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    ForEach(snap.networkApps.prefix(3)) { app in
                        HStack(spacing: 7) {
                            Image(nsImage: store.icon(for: app.pid, bundleID: app.bundleIdentifier))
                                .resizable()
                                .frame(width: 16, height: 16)
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                            Text(app.name)
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                            Spacer()
                            Text("↓\(ByteFormatter.compactSpeed(app.downloadBytesPerSec, unit: store.speedUnit))")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(SysPalette.download)
                                .monospacedDigit()
                            Text("↑\(ByteFormatter.compactSpeed(app.uploadBytesPerSec, unit: store.speedUnit))")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(SysPalette.upload)
                                .monospacedDigit()
                        }
                    }
                }
                .padding(10)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }

            HStack(spacing: 8) {
                Button {
                    openWindow(id: "dashboard")
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    Label("Open Dashboard", systemImage: "macwindow")
                        .frame(maxWidth: .infinity)
                }
                .adaptiveGlassProminentButtonStyle()

                Button {
                    store.togglePause()
                } label: {
                    Image(systemName: store.isPaused ? "play.fill" : "pause.fill")
                }
                .adaptiveGlassButtonStyle()

                Button {
                    store.shutdown()
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "power")
                }
                .adaptiveGlassButtonStyle()
            }
        }
        .padding(14)
        .frame(width: 318)
    }

    private func quickNetBox(title: String, symbol: String, down: Double, up: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(color)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
            }
            Text("↓ \(ByteFormatter.speed(down, unit: store.speedUnit))")
                .font(.system(size: 11.5, weight: .bold, design: .rounded))
                .foregroundStyle(SysPalette.download)
                .monospacedDigit()
            Text("↑ \(ByteFormatter.speed(up, unit: store.speedUnit))")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(SysPalette.upload)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func miniStat(_ label: String, _ value: String, _ sub: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                .foregroundStyle(color)
                .monospacedDigit()
                .lineLimit(1)
            Text(sub)
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
