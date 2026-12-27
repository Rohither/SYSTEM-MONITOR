import SwiftUI

struct OverviewView: View {
    @ObservedObject var store: TelemetryStore

    var body: some View {
        let snap = store.snapshot
        ScrollView {
            VStack(spacing: 14) {
                // Hero Status Banner
                heroHeader(snap)

                // Internet Speed Test Quick Card (full-width aligned)
                speedTestBanner(snap)

                // Perfectly aligned 3-column bento Grid across all rows (equal heights per row, exact vertical edges)
                Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 14) {
                    // Row 1: Wi-Fi Speedometer | Ethernet Speedometer | Total System Power
                    GridRow {
                        wifiCard(snap)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        ethernetCard(snap)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        powerCard(snap)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    }

                    // Row 2: Processor | Memory | Storage Speed
                    GridRow {
                        cpuCard(snap)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        memoryCard(snap)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        diskCard(snap)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    }

                    // Row 3: Live Internet Activity (2 cols) | GPU & Thermals (1 col)
                    GridRow {
                        topAppsCard(snap)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            .gridCellColumns(2)
                        gpuThermalCard(snap)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 26)
            .padding(.top, 8)
        }
    }

    // MARK: - Hero Header

    private func heroHeader(_ snap: TelemetrySnapshot) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("SYSTEM MONITOR")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                HStack(spacing: 8) {
                    Text(snap.cpu.modelName)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text("•")
                        .foregroundStyle(.tertiary)
                    Text("Uptime \(ByteFormatter.uptime(snap.cpu.uptimeSeconds))")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            Spacer()

            AdaptiveGlassContainer(spacing: 8) {
                HStack(spacing: 8) {
                    compactHeroBadge(
                        icon: "arrow.down.circle.fill",
                        label: "Total Down",
                        value: ByteFormatter.speed(snap.network.combinedDownloadBps, unit: store.speedUnit),
                        color: SysPalette.download
                    )
                    compactHeroBadge(
                        icon: "arrow.up.circle.fill",
                        label: "Total Up",
                        value: ByteFormatter.speed(snap.network.combinedUploadBps, unit: store.speedUnit),
                        color: SysPalette.upload
                    )
                    compactHeroBadge(
                        icon: "bolt.fill",
                        label: "System",
                        value: String(format: "%.1f W", snap.power.totalWatts),
                        color: SysPalette.power
                    )
                }
            }
        }
        .padding(.bottom, 2)
    }

    // MARK: - Internet Speed Test Quick Card

    private func speedTestBanner(_ snap: TelemetrySnapshot) -> some View {
        let st = store.speedTest
        let accent = store.backdropTheme.primaryAccent
        let hasResult = st.finalDownloadMbps > 0 || st.finalUploadMbps > 0 || st.isRunning
        let downVal = st.isRunning && st.phase == .download ? st.liveDownloadMbps : (st.finalDownloadMbps > 0 ? st.finalDownloadMbps : st.liveDownloadMbps)
        let upVal = st.isRunning && st.phase == .upload ? st.liveUploadMbps : (st.finalUploadMbps > 0 ? st.finalUploadMbps : st.liveUploadMbps)

        return GlassCard(padding: 14, tint: accent) {
            VStack(spacing: 10) {
                HStack(spacing: 14) {
                    HStack(spacing: 10) {
                        ZStack {
                            Circle()
                                .fill(accent.opacity(0.18))
                                .frame(width: 34, height: 34)
                            Image(systemName: "speedometer")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(accent)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 7) {
                                Text("Internet Speed Test")
                                    .font(.system(size: 13.5, weight: .semibold))
                                StatusPill(
                                    text: st.phase.rawValue,
                                    color: st.phase == .failed ? SysPalette.critical : (st.phase == .complete ? SysPalette.healthy : accent),
                                    pulsing: st.isRunning
                                )
                            }
                            Text(st.errorMessage ?? "Multi-stream accuracy test via \(st.serverLabel) • \(snap.network.primaryKind.rawValue)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(st.errorMessage != nil ? SysPalette.critical : .secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 10)

                    if hasResult {
                        HStack(spacing: 18) {
                            quickTestStat("Ping", st.pingMs > 0 ? String(format: "%.0f ms", st.pingMs) : "—", .primary)
                            quickTestStat("Jitter", st.jitterMs > 0 ? String(format: "%.1f ms", st.jitterMs) : "—", .secondary)
                            quickTestStat("Download", downVal > 0 ? String(format: "%.1f Mbps", downVal) : "—", SysPalette.download)
                            quickTestStat("Upload", upVal > 0 ? String(format: "%.1f Mbps", upVal) : "—", SysPalette.upload)
                        }
                    }

                    HStack(spacing: 8) {
                        if st.isRunning {
                            Button {
                                st.cancel()
                            } label: {
                                Label("Stop", systemImage: "stop.fill")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .adaptiveGlassButtonStyle()
                        } else {
                            Button {
                                st.start(interfaceLabel: snap.network.primaryKind.rawValue)
                            } label: {
                                Label(st.phase == .complete ? "Test Again" : "Start Speed Test", systemImage: "play.fill")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .adaptiveGlassProminentButtonStyle()
                        }

                        Button("Details") {
                            store.selectedSection = .network
                        }
                        .adaptiveGlassButtonStyle()
                    }
                }

                if st.isRunning {
                    ProgressView(value: st.progress)
                        .tint(accent)
                        .animation(.smooth(duration: 0.2), value: st.progress)
                }
            }
        }
    }

    private func quickTestStat(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(label)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
        }
    }

    private func compactHeroBadge(icon: String, label: String, value: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 0) {
                Text(label)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .adaptiveGlass(tint: color.opacity(0.10), in: Capsule())
    }

    // MARK: - Wi-Fi Card

    private func wifiCard(_ snap: TelemetrySnapshot) -> some View {
        let wifi = snap.network.wifi
        let details = snap.network.wifiDetails
        let isUp = (wifi?.isRunning ?? false) && (wifi?.ipv4Address != nil)
        return GlassCard(tint: SysPalette.wifi) {
            VStack(spacing: 10) {
                CardHeader(
                    title: "Wi-Fi",
                    subtitle: details.ssid ?? (wifi?.id ?? "Not connected"),
                    symbol: "wifi",
                    accent: SysPalette.wifi,
                    badge: isUp ? details.signalLabel : "Offline"
                )

                Spacer(minLength: 0)

                NetworkSpeedometer(
                    downloadBytesPerSec: wifi?.downloadBytesPerSec ?? 0,
                    uploadBytesPerSec: wifi?.uploadBytesPerSec ?? 0,
                    unit: store.speedUnit,
                    primaryColor: SysPalette.wifi,
                    uploadColor: SysPalette.upload,
                    size: 146
                )
                .frame(maxWidth: .infinity)

                HStack(spacing: 12) {
                    gaugeDigitReadout(
                        arrow: "arrow.down",
                        label: "Download",
                        value: ByteFormatter.speed(wifi?.downloadBytesPerSec ?? 0, unit: store.speedUnit),
                        color: SysPalette.wifi
                    )
                    Divider()
                        .frame(height: 28)
                        .opacity(0.28)
                    gaugeDigitReadout(
                        arrow: "arrow.up",
                        label: "Upload",
                        value: ByteFormatter.speed(wifi?.uploadBytesPerSec ?? 0, unit: store.speedUnit),
                        color: SysPalette.upload
                    )
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                HStack(spacing: 8) {
                    Text(details.isConnected ? "\(details.rssi) dBm • \(details.band)" : (wifi?.ipv4Address ?? "No IP"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer()
                    if details.transmitRateMbps > 0 {
                        Text(String(format: "%.0f Mbps Link", details.transmitRateMbps))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(SysPalette.wifi)
                            .monospacedDigit()
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .onTapGesture { store.selectedSection = .network }
    }

    // MARK: - Ethernet Card

    private func ethernetCard(_ snap: TelemetrySnapshot) -> some View {
        let eth = snap.network.ethernet
        let isUp = (eth?.isRunning ?? false) && (eth?.ipv4Address != nil)
        return GlassCard(tint: SysPalette.ethernet) {
            VStack(spacing: 10) {
                CardHeader(
                    title: "Ethernet",
                    subtitle: eth?.id ?? "No adapter",
                    symbol: "cable.connector",
                    accent: SysPalette.ethernet,
                    badge: isUp ? "Connected" : "Idle"
                )

                Spacer(minLength: 0)

                NetworkSpeedometer(
                    downloadBytesPerSec: eth?.downloadBytesPerSec ?? 0,
                    uploadBytesPerSec: eth?.uploadBytesPerSec ?? 0,
                    unit: store.speedUnit,
                    primaryColor: SysPalette.ethernet,
                    uploadColor: SysPalette.upload,
                    size: 146
                )
                .frame(maxWidth: .infinity)

                HStack(spacing: 12) {
                    gaugeDigitReadout(
                        arrow: "arrow.down",
                        label: "Download",
                        value: ByteFormatter.speed(eth?.downloadBytesPerSec ?? 0, unit: store.speedUnit),
                        color: SysPalette.ethernet
                    )
                    Divider()
                        .frame(height: 28)
                        .opacity(0.28)
                    gaugeDigitReadout(
                        arrow: "arrow.up",
                        label: "Upload",
                        value: ByteFormatter.speed(eth?.uploadBytesPerSec ?? 0, unit: store.speedUnit),
                        color: SysPalette.upload
                    )
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                HStack {
                    Text(eth?.ipv4Address ?? "No IPv4 assigned")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer()
                    if let link = eth?.linkSpeedMbps, link > 0 {
                        Text(link >= 1000 ? String(format: "%.1f Gbps", link / 1000) : String(format: "%.0f Mbps", link))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(SysPalette.ethernet)
                            .monospacedDigit()
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .onTapGesture { store.selectedSection = .network }
    }

    // MARK: - Power Card

    private func powerCard(_ snap: TelemetrySnapshot) -> some View {
        let p = snap.power
        return GlassCard(tint: SysPalette.power) {
            VStack(alignment: .leading, spacing: 10) {
                CardHeader(
                    title: "System Power",
                    subtitle: p.battery.isPresent ? (p.battery.isCharging ? "Charging" : (p.battery.isPluggedIn ? "AC Adapter" : "On Battery")) : "AC Wall Power",
                    symbol: "bolt.circle.fill",
                    accent: SysPalette.power,
                    badge: p.sourceLabel
                )

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(String(format: "%.1f", p.totalWatts))
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                    Text("W")
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .foregroundStyle(SysPalette.power)
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("Peak")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                        Text(String(format: "%.1f W", p.peakWatts))
                            .font(.system(size: 11.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                LiveDualAreaChart(
                    samples: store.powerHistory,
                    primaryLabel: "Total W",
                    secondaryLabel: "CPU W",
                    primaryColor: SysPalette.power,
                    secondaryColor: SysPalette.cpuSystem,
                    height: 82,
                    showLegend: false
                )

                Spacer(minLength: 0)

                // Uptime & Monthly Stored Energy Totals
                let usage = p.usageSummary
                VStack(spacing: 4) {
                    MetricMiniRow(
                        label: "Uptime Total",
                        value: formatEnergy(usage.currentBootEnergyWh),
                        valueColor: SysPalette.power
                    )
                    MetricMiniRow(
                        label: "Month Total (\(usage.monthlySessionCount) boot\(usage.monthlySessionCount == 1 ? "" : "s"))",
                        value: formatEnergy(usage.monthlyEnergyWh),
                        valueColor: store.backdropTheme.primaryAccent
                    )
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                HStack(spacing: 10) {
                    if let cpuW = p.cpuPackageWatts {
                        miniPill("CPU", String(format: "%.1fW", cpuW), SysPalette.cpu)
                    }
                    if let gpuW = p.gpuWatts {
                        miniPill("GPU", String(format: "%.1fW", gpuW), SysPalette.gpu)
                    }
                    Spacer()
                    Text("Day \(usage.billingStartDay)")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .onTapGesture { store.selectedSection = .processorPower }
    }

    // MARK: - CPU Card

    private func cpuCard(_ snap: TelemetrySnapshot) -> some View {
        let cpu = snap.cpu
        return GlassCard(tint: SysPalette.cpu) {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(
                    title: "Processor",
                    subtitle: "\(cpu.physicalCores)C / \(cpu.logicalCores)T • \(cpu.frequencySource)",
                    symbol: "cpu.fill",
                    accent: SysPalette.cpu,
                    badge: cpu.currentFrequencyGHz > 0 ? String(format: "%.2f GHz", cpu.currentFrequencyGHz) : nil
                )

                HStack(spacing: 14) {
                    GlassRingGauge(
                        fraction: cpu.totalUsage / 100.0,
                        color: SysPalette.cpu,
                        secondaryColor: SysPalette.wifi,
                        lineWidth: 9,
                        primaryText: String(format: "%.0f%%", cpu.totalUsage),
                        secondaryText: "Total"
                    )
                    .frame(width: 88, height: 88)

                    VStack(alignment: .leading, spacing: 6) {
                        MetricMiniRow(label: "User", value: String(format: "%.1f%%", cpu.userUsage), valueColor: SysPalette.cpu)
                        MetricMiniRow(label: "System", value: String(format: "%.1f%%", cpu.systemUsage), valueColor: SysPalette.cpuSystem)
                        MetricMiniRow(label: "Idle", value: String(format: "%.1f%%", cpu.idleUsage), valueColor: .secondary)
                        MetricMiniRow(label: "Load 1m", value: String(format: "%.2f", cpu.loadAverage1m))
                    }
                }

                Spacer(minLength: 0)

                CoreHeatGrid(cores: cpu.coreLoads, columns: min(8, max(4, cpu.coreLoads.count)), compact: true)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .onTapGesture { store.selectedSection = .processorPower }
    }

    // MARK: - Memory Card

    private func memoryCard(_ snap: TelemetrySnapshot) -> some View {
        let mem = snap.memory
        let pressureColor: Color = {
            switch mem.pressure {
            case .normal: return SysPalette.healthy
            case .warning: return SysPalette.warning
            case .critical: return SysPalette.critical
            }
        }()

        return GlassCard(tint: SysPalette.memory) {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(
                    title: "Memory",
                    subtitle: "\(ByteFormatter.bytes(mem.totalBytes)) Unified / RAM",
                    symbol: "memorychip.fill",
                    accent: SysPalette.memory,
                    badge: mem.pressure.rawValue
                )

                HStack(spacing: 14) {
                    GlassRingGauge(
                        fraction: mem.usedFraction,
                        color: SysPalette.memory,
                        secondaryColor: pressureColor,
                        lineWidth: 9,
                        primaryText: String(format: "%.0f%%", mem.usedFraction * 100),
                        secondaryText: ByteFormatter.bytes(mem.usedBytes)
                    )
                    .frame(width: 88, height: 88)

                    VStack(alignment: .leading, spacing: 6) {
                        MetricMiniRow(label: "App", value: ByteFormatter.bytes(mem.appBytes), valueColor: SysPalette.memory)
                        MetricMiniRow(label: "Wired", value: ByteFormatter.bytes(mem.wiredBytes), valueColor: SysPalette.memoryWired)
                        MetricMiniRow(label: "Compressed", value: ByteFormatter.bytes(mem.compressedBytes), valueColor: SysPalette.memoryCompressed)
                        MetricMiniRow(label: "Swap", value: ByteFormatter.bytes(mem.swapUsedBytes))
                    }
                }

                Spacer(minLength: 0)

                VStack(spacing: 6) {
                    SegmentedMemoryBar(memory: mem)
                    HStack {
                        Text("Cached \(ByteFormatter.bytes(mem.cachedBytes))")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        Spacer()
                        Text("Free \(ByteFormatter.bytes(mem.freeBytes))")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(SysPalette.memory)
                            .monospacedDigit()
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .onTapGesture { store.selectedSection = .memoryStorage }
    }

    // MARK: - Disk Card

    private func diskCard(_ snap: TelemetrySnapshot) -> some View {
        let disk = snap.disk
        let primaryVol = disk.volumes.first
        let worstHealth = disk.worstHealthState
        let issueCount = disk.totalIssueCount
        let badgeText = issueCount > 0 ? "\(issueCount) Issue\(issueCount == 1 ? "" : "s")" : String(format: "%.0f IOPS", disk.readIOPS + disk.writeIOPS)
        let cardAccent: Color = worstHealth == .critical ? SysPalette.critical : (worstHealth == .warning ? SysPalette.warning : SysPalette.diskRead)
        return GlassCard(tint: cardAccent) {
            VStack(alignment: .leading, spacing: 10) {
                CardHeader(
                    title: "Storage Speed",
                    subtitle: "\(disk.disks.count) drive\(disk.disks.count == 1 ? "" : "s") • \(primaryVol?.name ?? "System Drive")",
                    symbol: "internaldrive.fill",
                    accent: cardAccent,
                    badge: badgeText
                )

                HStack(spacing: 16) {
                    speedStat(
                        arrow: "arrow.down.doc",
                        label: "Read",
                        value: ByteFormatter.diskSpeed(disk.readBytesPerSec),
                        color: SysPalette.diskRead
                    )
                    speedStat(
                        arrow: "arrow.up.doc",
                        label: "Write",
                        value: ByteFormatter.diskSpeed(disk.writeBytesPerSec),
                        color: SysPalette.diskWrite
                    )
                }

                LiveDualAreaChart(
                    samples: store.diskHistory,
                    primaryLabel: "Read",
                    secondaryLabel: "Write",
                    primaryColor: SysPalette.diskRead,
                    secondaryColor: SysPalette.diskWrite,
                    height: 62,
                    showLegend: false
                )

                Spacer(minLength: 0)

                if let vol = primaryVol {
                    HStack {
                        Text("\(ByteFormatter.bytesDecimal(vol.availableBytes)) free of \(ByteFormatter.bytesDecimal(vol.totalBytes))")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        Spacer()
                        Text(String(format: "%.0f%%", vol.usedFraction * 100))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(cardAccent)
                            .monospacedDigit()
                    }
                }

                if let firstIssue = disk.disks.flatMap({ $0.issues }).first {
                    HStack(spacing: 5) {
                        Image(systemName: firstIssue.severity == .critical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                        Text(firstIssue.title)
                            .font(.system(size: 10.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(cardAccent)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .onTapGesture { store.selectedSection = .memoryStorage }
    }

    // MARK: - Top Background Internet Apps Card

    private func topAppsCard(_ snap: TelemetrySnapshot) -> some View {
        let topApps = Array(snap.networkApps.prefix(5))
        return GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    CardHeader(
                        title: "Live Internet Activity",
                        subtitle: "Foreground & background apps accessing network",
                        symbol: "antenna.radiowaves.left.and.right",
                        accent: SysPalette.download
                    )
                    Button("Inspect All") {
                        store.selectedSection = .internetApps
                    }
                    .adaptiveGlassButtonStyle()
                    .controlSize(.small)
                }

                if topApps.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "info.circle")
                            .foregroundStyle(.secondary)
                        Text(snap.networkAppsMessage ?? "Sampling per-app network sockets…")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 14)
                    Spacer(minLength: 0)
                } else {
                    VStack(spacing: 7) {
                        ForEach(topApps) { app in
                            HStack(spacing: 10) {
                                Image(nsImage: store.icon(for: app.pid, bundleID: app.bundleIdentifier))
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 24, height: 24)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                                VStack(alignment: .leading, spacing: 0) {
                                    HStack(spacing: 5) {
                                        Text(app.name)
                                            .font(.system(size: 12, weight: .semibold))
                                            .lineLimit(1)
                                        if app.isBackground {
                                            Text("BG")
                                                .font(.system(size: 8.5, weight: .bold))
                                                .padding(.horizontal, 4)
                                                .padding(.vertical, 1)
                                                .background(SysPalette.upload.opacity(0.20), in: Capsule())
                                                .foregroundStyle(SysPalette.upload)
                                        }
                                    }
                                    Text(app.interfaceName + (app.connectionCount > 0 ? " • \(app.connectionCount) sockets" : ""))
                                        .font(.system(size: 10))
                                        .foregroundStyle(.tertiary)
                                }

                                Spacer()

                                HStack(spacing: 12) {
                                    Label(ByteFormatter.speed(app.downloadBytesPerSec, unit: store.speedUnit), systemImage: "arrow.down")
                                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(SysPalette.download)
                                        .frame(width: 82, alignment: .trailing)

                                    Label(ByteFormatter.speed(app.uploadBytesPerSec, unit: store.speedUnit), systemImage: "arrow.up")
                                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(SysPalette.upload)
                                        .frame(width: 78, alignment: .trailing)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    // MARK: - GPU & Thermals Mini Card

    private func gpuThermalCard(_ snap: TelemetrySnapshot) -> some View {
        GlassCard(tint: SysPalette.gpu) {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(
                    title: "GPU & Thermals",
                    subtitle: snap.gpu.name,
                    symbol: "thermometer.medium",
                    accent: SysPalette.gpu
                )

                if let util = snap.gpu.utilizationPercent {
                    MetricMiniRow(label: "GPU Load", value: String(format: "%.0f%%", util), valueColor: SysPalette.gpu)
                }
                if let used = snap.gpu.vramUsedBytes, let total = snap.gpu.vramTotalBytes, total > 0 {
                    MetricMiniRow(label: "VRAM", value: "\(ByteFormatter.bytes(used)) / \(ByteFormatter.bytes(total))")
                }

                if snap.power.temperatures.isEmpty && snap.power.fans.isEmpty {
                    Text("No live SMC thermal keys exposed on this system.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                } else {
                    ForEach(snap.power.temperatures.prefix(5)) { t in
                        MetricMiniRow(
                            label: t.label,
                            value: String(format: "%.1f °C", t.valueCelsius),
                            valueColor: t.valueCelsius >= 80 ? SysPalette.critical : (t.valueCelsius >= 65 ? SysPalette.warning : .primary)
                        )
                    }
                    ForEach(snap.power.fans.prefix(2)) { f in
                        MetricMiniRow(label: f.label, value: "\(f.rpm) RPM", valueColor: SysPalette.wifi)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    // MARK: - Helpers

    private func gaugeDigitReadout(arrow: String, label: String, value: String, color: Color) -> some View {
        VStack(alignment: .center, spacing: 1) {
            HStack(spacing: 3) {
                Image(systemName: arrow)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(color)
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.system(size: 14.5, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        }
        .frame(maxWidth: .infinity)
    }

    private func speedStat(arrow: String, label: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: arrow)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(color)
                Text(label)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private func formatEnergy(_ wh: Double) -> String {
        if wh >= 1000 {
            return String(format: "%.2f kWh", wh / 1000.0)
        }
        return String(format: "%.1f Wh", wh)
    }

    private func miniPill(_ label: String, _ val: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(val)
                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(color.opacity(0.12), in: Capsule())
    }
}
