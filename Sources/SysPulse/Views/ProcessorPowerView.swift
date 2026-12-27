import SwiftUI

struct ProcessorPowerView: View {
    @Bindable var store: TelemetryStore

    var body: some View {
        let cpu = store.snapshot.cpu
        let p = store.snapshot.power
        let gpu = store.snapshot.gpu

        ScrollView {
            VStack(spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Processor & Power")
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                        Text("\(cpu.modelName) • \(cpu.architecture) • \(cpu.physicalCores) physical / \(cpu.logicalCores) logical cores")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    StatusPill(text: "Load: \(String(format: "%.2f / %.2f / %.2f", cpu.loadAverage1m, cpu.loadAverage5m, cpu.loadAverage15m))", color: SysPalette.cpu)
                }

                // CPU Hero + Live Chart
                GlassCard(tint: SysPalette.cpu) {
                    VStack(alignment: .leading, spacing: 14) {
                        CardHeader(
                            title: "CPU Speed & Utilization",
                            subtitle: cpu.baseFrequencyGHz > 0 ? String(format: "Base %.2f GHz • Max %.2f GHz (%@)", cpu.baseFrequencyGHz, cpu.maxFrequencyGHz, cpu.frequencySource) : cpu.frequencySource,
                            symbol: "cpu.fill",
                            accent: SysPalette.cpu,
                            badge: cpu.currentFrequencyGHz > 0 ? String(format: "%.2f GHz", cpu.currentFrequencyGHz) : nil
                        )

                        HStack(spacing: 20) {
                            GlassRingGauge(
                                fraction: cpu.totalUsage / 100.0,
                                color: SysPalette.cpu,
                                secondaryColor: SysPalette.wifi,
                                lineWidth: 11,
                                primaryText: String(format: "%.1f%%", cpu.totalUsage),
                                secondaryText: "CPU Load"
                            )
                            .frame(width: 116, height: 116)

                            LiveDualAreaChart(
                                samples: store.cpuHistory,
                                primaryLabel: "Total %",
                                secondaryLabel: "System %",
                                primaryColor: SysPalette.cpu,
                                secondaryColor: SysPalette.cpuSystem,
                                height: 116,
                                maxYOverride: 100
                            )
                        }

                        HStack(spacing: 24) {
                            MetricMiniRow(label: "User Space", value: String(format: "%.1f%%", cpu.userUsage), valueColor: SysPalette.cpu)
                            MetricMiniRow(label: "Kernel / System", value: String(format: "%.1f%%", cpu.systemUsage), valueColor: SysPalette.cpuSystem)
                            MetricMiniRow(label: "Idle Capacity", value: String(format: "%.1f%%", cpu.idleUsage), valueColor: .secondary)
                            MetricMiniRow(label: "Uptime", value: ByteFormatter.uptime(cpu.uptimeSeconds))
                        }
                    }
                }

                // Per-Core Grid
                GlassCard {
                    VStack(alignment: .leading, spacing: 12) {
                        CardHeader(
                            title: "Per-Core Activity",
                            subtitle: "\(cpu.coreLoads.count) logical threads live",
                            symbol: "square.grid.3x3.fill",
                            accent: SysPalette.wifi
                        )
                        CoreHeatGrid(cores: cpu.coreLoads, columns: min(8, max(4, cpu.coreLoads.count)), compact: false)
                    }
                }

                // Total System Power + Breakdown
                HStack(alignment: .top, spacing: 14) {
                    GlassCard(tint: SysPalette.power) {
                        VStack(alignment: .leading, spacing: 14) {
                            CardHeader(
                                title: "Total System Power",
                                subtitle: p.isEstimated ? "Derived load power model (SMC power keys unavailable)" : "Direct hardware rail telemetry",
                                symbol: "bolt.fill",
                                accent: SysPalette.power,
                                badge: p.sourceLabel
                            )

                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(String(format: "%.1f", p.totalWatts))
                                    .font(.system(size: 42, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                Text("Watts")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(SysPalette.power)
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text("Peak: \(String(format: "%.1f W", p.peakWatts))")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .monospacedDigit()
                                    Text("Session: \(String(format: "%.3f Wh", p.sessionEnergyWh))")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                            }

                            LiveDualAreaChart(
                                samples: store.powerHistory,
                                primaryLabel: "Total W",
                                secondaryLabel: "CPU W",
                                primaryColor: SysPalette.power,
                                secondaryColor: SysPalette.cpuSystem,
                                height: 110
                            )

                            VStack(spacing: 6) {
                                powerBarRow("CPU Package", p.cpuPackageWatts, total: p.totalWatts, color: SysPalette.cpu)
                                powerBarRow("GPU", p.gpuWatts, total: p.totalWatts, color: SysPalette.gpu)
                                powerBarRow("Memory", p.memoryWatts, total: p.totalWatts, color: SysPalette.memory)
                                powerBarRow("System / Other", p.systemOtherWatts, total: p.totalWatts, color: SysPalette.power)
                            }

                            Divider().opacity(0.28)

                            // Persistent Uptime & Monthly Energy Ledger
                            let usage = p.usageSummary
                            let accent = store.backdropTheme.primaryAccent
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text("Uptime & Monthly Energy Usage")
                                            .font(.system(size: 12.5, weight: .semibold))
                                        Text("Cycle: \(usage.cycleStartDate.formatted(.dateTime.month(.abbreviated).day())) – \(usage.cycleEndDate.formatted(.dateTime.month(.abbreviated).day())) • Recorded across restarts")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Picker("Start Day", selection: $store.billingStartDay) {
                                        ForEach(1...28, id: \.self) { day in
                                            Text("Day \(day)").tag(day)
                                        }
                                    }
                                    .frame(width: 112)
                                }

                                HStack(spacing: 12) {
                                    energyLedgerBox(
                                        title: "THIS BOOT (UPTIME)",
                                        value: formatEnergy(usage.currentBootEnergyWh),
                                        subtitle: "Uptime \(ByteFormatter.uptime(usage.currentBootUptimeSeconds)) • Avg \(String(format: "%.1f W", usage.currentBootAvgWatts))",
                                        color: SysPalette.power
                                    )
                                    energyLedgerBox(
                                        title: "MONTH TOTAL",
                                        value: formatEnergy(usage.monthlyEnergyWh),
                                        subtitle: "\(usage.monthlySessionCount) boot session\(usage.monthlySessionCount == 1 ? "" : "s") • Day \(usage.billingStartDay) cycle",
                                        color: accent
                                    )
                                }

                                if !usage.recentSessions.isEmpty {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Recorded Boot Sessions")
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                        ForEach(usage.recentSessions.prefix(5)) { session in
                                            HStack(spacing: 10) {
                                                Text(session.bootDate.formatted(.dateTime.month(.abbreviated).day().hour().minute()))
                                                    .font(.system(size: 10.5))
                                                    .foregroundStyle(.secondary)
                                                    .monospacedDigit()
                                                    .frame(width: 120, alignment: .leading)
                                                Text("Up \(ByteFormatter.uptime(session.uptimeSeconds))")
                                                    .font(.system(size: 10.5))
                                                    .foregroundStyle(.tertiary)
                                                    .monospacedDigit()
                                                Spacer()
                                                Text(String(format: "Avg %.1f W", session.averageWatts))
                                                    .font(.system(size: 10.5))
                                                    .foregroundStyle(.secondary)
                                                    .monospacedDigit()
                                                Text(formatEnergy(session.energyWh))
                                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                                    .monospacedDigit()
                                                    .foregroundStyle(SysPalette.power)
                                                    .frame(width: 72, alignment: .trailing)
                                            }
                                            .padding(.vertical, 3.5)
                                            .padding(.horizontal, 8)
                                            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Battery / Thermals / Fans
                    VStack(spacing: 14) {
                        if p.battery.isPresent {
                            GlassCard(tint: SysPalette.healthy) {
                                VStack(alignment: .leading, spacing: 10) {
                                    CardHeader(
                                        title: "Battery & Adapter",
                                        subtitle: p.battery.isCharging ? "Charging" : (p.battery.isPluggedIn ? "AC Power" : "Discharging"),
                                        symbol: p.battery.isCharging ? "battery.100percent.bolt" : "battery.75percent",
                                        accent: SysPalette.healthy,
                                        badge: String(format: "%.0f%%", p.battery.chargePercent)
                                    )
                                    MetricMiniRow(label: "Battery Health", value: String(format: "%.1f%%", p.battery.healthPercent))
                                    MetricMiniRow(label: "Cycle Count", value: "\(p.battery.cycleCount)")
                                    MetricMiniRow(label: "Live Draw", value: String(format: "%.2f W (%.2f V)", p.battery.powerWatts, p.battery.voltageVolts))
                                    if let adapter = p.battery.adapterWatts {
                                        MetricMiniRow(label: "Adapter Rating", value: "\(adapter) W")
                                    }
                                    if let mins = p.battery.timeRemainingMinutes {
                                        MetricMiniRow(label: "Est. Remaining", value: "\(mins / 60)h \(mins % 60)m")
                                    }
                                }
                            }
                        }

                        GlassCard(tint: SysPalette.gpu) {
                            VStack(alignment: .leading, spacing: 10) {
                                CardHeader(
                                    title: "Thermals, Fans & GPU",
                                    subtitle: gpu.name,
                                    symbol: "thermometer.medium",
                                    accent: SysPalette.gpu
                                )
                                if let util = gpu.utilizationPercent {
                                    MetricMiniRow(label: "GPU Utilization", value: String(format: "%.1f%%", util), valueColor: SysPalette.gpu)
                                }
                                if let used = gpu.vramUsedBytes, let tot = gpu.vramTotalBytes, tot > 0 {
                                    MetricMiniRow(label: "GPU Memory", value: "\(ByteFormatter.bytes(used)) / \(ByteFormatter.bytes(tot))")
                                }
                                Divider().opacity(0.25)
                                if p.temperatures.isEmpty {
                                    Text("No thermal sensors exposed via AppleSMC.")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                } else {
                                    ForEach(p.temperatures) { t in
                                        MetricMiniRow(
                                            label: t.label,
                                            value: String(format: "%.1f °C", t.valueCelsius),
                                            valueColor: t.valueCelsius >= 80 ? SysPalette.critical : (t.valueCelsius >= 65 ? SysPalette.warning : .primary)
                                        )
                                    }
                                }
                                if !p.fans.isEmpty {
                                    Divider().opacity(0.25)
                                    ForEach(p.fans) { f in
                                        VStack(alignment: .leading, spacing: 3) {
                                            MetricMiniRow(label: f.label, value: "\(f.rpm) RPM", valueColor: SysPalette.wifi)
                                            ProgressView(value: f.fraction)
                                                .tint(SysPalette.wifi)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .frame(width: 310)
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 26)
            .padding(.top, 8)
        }
    }

    private func formatEnergy(_ wh: Double) -> String {
        if wh >= 1000 {
            return String(format: "%.2f kWh", wh / 1000.0)
        }
        return String(format: "%.1f Wh", wh)
    }

    private func energyLedgerBox(title: String, value: String, subtitle: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
            Text(subtitle)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .monospacedDigit()
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(color.opacity(0.28), lineWidth: 0.7))
    }

    private func powerBarRow(_ label: String, _ watts: Double?, total: Double, color: Color) -> some View {
        let w = watts ?? 0
        let frac = total > 0 ? min(max(w / total, 0), 1) : 0
        return HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .frame(width: 105, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(color).frame(width: max(3, geo.size.width * frac))
                        .animation(.smooth(duration: 0.4), value: frac)
                }
            }
            .frame(height: 6)
            Text(watts != nil ? String(format: "%.1f W", w) : "—")
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .frame(width: 58, alignment: .trailing)
        }
    }
}
