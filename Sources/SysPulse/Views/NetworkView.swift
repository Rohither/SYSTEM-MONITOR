import SwiftUI

struct NetworkView: View {
    @ObservedObject var store: TelemetryStore

    var body: some View {
        let net = store.snapshot.network
        ScrollView {
            VStack(spacing: 16) {
                // Header
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Network Monitor")
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                        Text("Real-time Wi-Fi and Ethernet throughput, signal diagnostics, and session totals")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("Unit", selection: $store.speedUnit) {
                        ForEach(SpeedUnit.allCases) { unit in
                            Text(unit.rawValue).tag(unit)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 210)
                }

                // Dedicated Accurate Internet Speed Test Panel
                speedTestCard(net)

                // Combined throughput chart
                GlassCard(tint: SysPalette.download) {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            CardHeader(
                                title: "Combined Throughput",
                                subtitle: "Aggregate Wi-Fi + Ethernet live traffic",
                                symbol: "waveform.path.ecg",
                                accent: SysPalette.download,
                                badge: "Primary: \(net.primaryKind.rawValue)"
                            )
                            HStack(spacing: 22) {
                                bigRate("Download", ByteFormatter.speed(net.combinedDownloadBps, unit: store.speedUnit), "Peak: \(ByteFormatter.speed(net.peakDownloadBps, unit: store.speedUnit))", SysPalette.download)
                                bigRate("Upload", ByteFormatter.speed(net.combinedUploadBps, unit: store.speedUnit), "Peak: \(ByteFormatter.speed(net.peakUploadBps, unit: store.speedUnit))", SysPalette.upload)
                            }
                        }

                        LiveDualAreaChart(
                            samples: store.combinedNetHistory,
                            primaryLabel: "Download",
                            secondaryLabel: "Upload",
                            primaryColor: SysPalette.download,
                            secondaryColor: SysPalette.upload,
                            height: 155
                        )

                        HStack(spacing: 24) {
                            MetricMiniRow(label: "Session Downloaded", value: ByteFormatter.bytes(net.sessionTotalIn), valueColor: SysPalette.download)
                            MetricMiniRow(label: "Session Uploaded", value: ByteFormatter.bytes(net.sessionTotalOut), valueColor: SysPalette.upload)
                        }
                    }
                }

                // Side-by-side Wi-Fi and Ethernet Deep Dives
                HStack(alignment: .top, spacing: 14) {
                    interfacePanel(
                        stats: net.wifi,
                        history: store.wifiHistory,
                        title: "Wi-Fi Interface",
                        symbol: "wifi",
                        accent: SysPalette.wifi,
                        wifiDetails: net.wifiDetails
                    )
                    interfacePanel(
                        stats: net.ethernet,
                        history: store.ethernetHistory,
                        title: "Ethernet Interface",
                        symbol: "cable.connector",
                        accent: SysPalette.ethernet,
                        wifiDetails: nil
                    )
                }

                // Other / VPN / Virtual Interfaces
                if !net.otherInterfaces.isEmpty {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 10) {
                            CardHeader(
                                title: "Other Active Interfaces",
                                subtitle: "VPN tunnels, bridges, and peer-to-peer links",
                                symbol: "globe.badge.chevron.backward",
                                accent: .secondary
                            )
                            ForEach(net.otherInterfaces.prefix(8)) { iface in
                                HStack {
                                    Text(iface.displayName)
                                        .font(.system(size: 12, weight: .semibold))
                                    Text(iface.id)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.tertiary)
                                    Spacer()
                                    Text(iface.ipv4Address ?? "—")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                    Text("↓ \(ByteFormatter.speed(iface.downloadBytesPerSec, unit: store.speedUnit))")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(SysPalette.download)
                                        .monospacedDigit()
                                        .frame(width: 96, alignment: .trailing)
                                    Text("↑ \(ByteFormatter.speed(iface.uploadBytesPerSec, unit: store.speedUnit))")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(SysPalette.upload)
                                        .monospacedDigit()
                                        .frame(width: 96, alignment: .trailing)
                                }
                                .padding(.vertical, 5)
                                .padding(.horizontal, 10)
                                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 26)
            .padding(.top, 8)
        }
    }

    private func interfacePanel(
        stats: NetworkInterfaceStats?,
        history: [TimeSeriesSample],
        title: String,
        symbol: String,
        accent: Color,
        wifiDetails: WiFiDetails?
    ) -> some View {
        let active = (stats?.isRunning ?? false) && (stats?.ipv4Address != nil)
        return GlassCard(tint: accent) {
            VStack(alignment: .leading, spacing: 14) {
                CardHeader(
                    title: title,
                    subtitle: wifiDetails?.ssid ?? stats?.displayName ?? "Unavailable",
                    symbol: symbol,
                    accent: accent,
                    badge: active ? "Live" : "Offline"
                )

                HStack(spacing: 18) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("DOWNLOAD")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.secondary)
                        Text(ByteFormatter.speed(stats?.downloadBytesPerSec ?? 0, unit: store.speedUnit))
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(accent)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("UPLOAD")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.secondary)
                        Text(ByteFormatter.speed(stats?.uploadBytesPerSec ?? 0, unit: store.speedUnit))
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(SysPalette.upload)
                    }
                }

                LiveDualAreaChart(
                    samples: history,
                    primaryLabel: "Down",
                    secondaryLabel: "Up",
                    primaryColor: accent,
                    secondaryColor: SysPalette.upload,
                    height: 118
                )

                Divider().opacity(0.3)

                VStack(spacing: 6) {
                    MetricMiniRow(label: "BSD Device", value: stats?.id ?? "—")
                    MetricMiniRow(label: "IPv4 Address", value: stats?.ipv4Address ?? "Not assigned")
                    if let ip6 = stats?.ipv6Address {
                        MetricMiniRow(label: "IPv6 Address", value: ip6)
                    }
                    MetricMiniRow(label: "MAC Address", value: stats?.macAddress ?? "—")
                    MetricMiniRow(label: "Peak Down / Up", value: "\(ByteFormatter.speed(stats?.peakDownloadBytesPerSec ?? 0, unit: store.speedUnit)) / \(ByteFormatter.speed(stats?.peakUploadBytesPerSec ?? 0, unit: store.speedUnit))")
                    MetricMiniRow(label: "Session In / Out", value: "\(ByteFormatter.bytes(stats?.sessionBytesIn ?? 0)) / \(ByteFormatter.bytes(stats?.sessionBytesOut ?? 0))")
                    if let link = stats?.linkSpeedMbps, link > 0 {
                        MetricMiniRow(label: "Link Speed", value: link >= 1000 ? String(format: "%.1f Gbps", link / 1000) : String(format: "%.0f Mbps", link), valueColor: accent)
                    }
                }

                if let w = wifiDetails, w.isConnected {
                    Divider().opacity(0.3)
                    VStack(spacing: 6) {
                        MetricMiniRow(label: "Signal (RSSI)", value: "\(w.rssi) dBm (\(w.signalLabel))", valueColor: accent)
                        MetricMiniRow(label: "Noise Floor", value: "\(w.noise) dBm")
                        MetricMiniRow(label: "Channel / Band", value: "Ch \(w.channelNumber) • \(w.band)")
                        MetricMiniRow(label: "Security", value: w.security)
                    }
                }
            }
        }
    }

    private func speedTestCard(_ net: NetworkSnapshot) -> some View {
        let st = store.speedTest
        let accent = store.backdropTheme.primaryAccent
        let activeDownMbps = st.isRunning && st.phase == .download ? st.liveDownloadMbps : (st.finalDownloadMbps > 0 ? st.finalDownloadMbps : st.liveDownloadMbps)
        let activeUpMbps = st.isRunning && st.phase == .upload ? st.liveUploadMbps : (st.finalUploadMbps > 0 ? st.finalUploadMbps : st.liveUploadMbps)
        let gaugeDownBps = activeDownMbps * 1_000_000.0 / 8.0
        let gaugeUpBps = activeUpMbps * 1_000_000.0 / 8.0

        return GlassCard(tint: accent) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    CardHeader(
                        title: "Accurate Internet Speed Test",
                        subtitle: "Multi-stream throughput via \(st.serverLabel) • Primary: \(net.primaryKind.rawValue)",
                        symbol: "speedometer",
                        accent: accent,
                        badge: st.phase.rawValue
                    )
                    if st.isRunning {
                        Button {
                            st.cancel()
                        } label: {
                            Label("Stop Test", systemImage: "stop.fill")
                        }
                        .adaptiveGlassButtonStyle()
                    } else {
                        Button {
                            st.start(interfaceLabel: net.primaryKind.rawValue)
                        } label: {
                            Label(st.phase == .complete ? "Run Again" : "Start Speed Test", systemImage: "play.fill")
                        }
                        .adaptiveGlassProminentButtonStyle()
                    }
                }

                if let err = st.errorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(SysPalette.critical)
                        Text(err)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.primary)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(SysPalette.critical.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                HStack(alignment: .center, spacing: 20) {
                    VStack(spacing: 6) {
                        NetworkSpeedometer(
                            downloadBytesPerSec: st.phase == .upload ? gaugeUpBps : gaugeDownBps,
                            uploadBytesPerSec: st.phase == .upload ? gaugeDownBps : gaugeUpBps,
                            unit: .mbps,
                            primaryColor: st.phase == .upload ? SysPalette.upload : accent,
                            uploadColor: st.phase == .upload ? SysPalette.download : SysPalette.upload,
                            size: 162
                        )
                        Text(st.phase == .upload ? "Testing Upload" : "Testing Download")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 22) {
                            testMetricTile("PING", st.pingMs > 0 ? String(format: "%.1f ms", st.pingMs) : "—", "Median RTT", .primary)
                            testMetricTile("JITTER", st.jitterMs > 0 ? String(format: "%.2f ms", st.jitterMs) : "—", "Variation", .secondary)
                            testMetricTile("DOWNLOAD", activeDownMbps > 0 ? String(format: "%.1f Mbps", activeDownMbps) : "—", st.peakDownloadMbps > 0 ? String(format: "Peak %.1f Mbps", st.peakDownloadMbps) : "Sustained", SysPalette.download)
                            testMetricTile("UPLOAD", activeUpMbps > 0 ? String(format: "%.1f Mbps", activeUpMbps) : "—", st.peakUploadMbps > 0 ? String(format: "Peak %.1f Mbps", st.peakUploadMbps) : "Sustained", SysPalette.upload)
                        }

                        if st.isRunning {
                            ProgressView(value: st.progress)
                                .tint(accent)
                                .animation(.smooth(duration: 0.2), value: st.progress)
                        }

                        if !st.liveHistorySamples.isEmpty {
                            LiveDualAreaChart(
                                samples: st.liveHistorySamples,
                                primaryLabel: "Download (Mbps)",
                                secondaryLabel: "Upload (Mbps)",
                                primaryColor: SysPalette.download,
                                secondaryColor: SysPalette.upload,
                                height: 78
                            )
                        }

                        if let latest = st.history.first, !st.isRunning {
                            HStack(spacing: 12) {
                                StatusPill(text: latest.qualityLabel, color: latest.downloadMbps >= 40 ? SysPalette.healthy : SysPalette.warning)
                                qualityChip("4K Stream", ok: latest.downloadMbps >= 25)
                                qualityChip("Video Calls", ok: latest.downloadMbps >= 10 && latest.uploadMbps >= 5)
                                qualityChip("Low-Lag Gaming", ok: latest.pingMs > 0 && latest.pingMs <= 45)
                                Spacer()
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if !st.history.isEmpty {
                    Divider().opacity(0.28)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Recent Tests")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        ForEach(st.history.prefix(4)) { r in
                            HStack(spacing: 12) {
                                Text(r.timestamp, style: .time)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.tertiary)
                                    .monospacedDigit()
                                    .frame(width: 72, alignment: .leading)
                                Text(r.interfaceLabel)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(accent)
                                    .frame(width: 60, alignment: .leading)
                                Text(String(format: "Ping %.0f ms", r.pingMs))
                                    .font(.system(size: 11))
                                    .monospacedDigit()
                                Text(String(format: "↓ %.1f Mbps", r.downloadMbps))
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(SysPalette.download)
                                    .monospacedDigit()
                                Text(String(format: "↑ %.1f Mbps", r.uploadMbps))
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(SysPalette.upload)
                                    .monospacedDigit()
                                Spacer()
                                Text(r.qualityLabel)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                            .padding(.horizontal, 8)
                            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
            }
        }
    }

    private func testMetricTile(_ title: String, _ value: String, _ sub: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
            Text(sub)
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
                .monospacedDigit()
        }
    }

    private func qualityChip(_ label: String, ok: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.system(size: 10))
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
        }
        .foregroundStyle(ok ? SysPalette.healthy : .secondary)
    }

    private func bigRate(_ title: String, _ value: String, _ sub: String, _ color: Color) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 19, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
            Text(sub)
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
                .monospacedDigit()
        }
    }
}
