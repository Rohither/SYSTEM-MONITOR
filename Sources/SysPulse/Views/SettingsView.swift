import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: TelemetryStore
    @State private var showResetConfirm = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Settings & Diagnostics")
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                        Text("Customize refresh cadence, Liquid Glass appearance, menu bar readouts, and inspect live sensors")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                // Visual & Sampling
                GlassCard {
                    VStack(alignment: .leading, spacing: 16) {
                        CardHeader(title: "Appearance & Glass Theme", symbol: "sparkles", accent: SysPalette.wifi)

                        settingRow("Appearance Mode") {
                            Picker("", selection: $store.appearanceMode) {
                                ForEach(AppearanceMode.allCases) { mode in
                                    Text(mode.rawValue).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 240)
                        }

                        settingRow("Liquid Glass Backdrop") {
                            Picker("", selection: $store.backdropTheme) {
                                ForEach(BackdropTheme.allCases) { theme in
                                    Text(theme.rawValue).tag(theme)
                                }
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 320)
                        }

                        Divider().opacity(0.3)

                        settingRow("Refresh Interval") {
                            Picker("", selection: $store.refreshRate) {
                                ForEach(RefreshRate.allCases) { rate in
                                    Text(rate.label).tag(rate)
                                }
                            }
                            .frame(width: 200)
                        }

                        settingRow("Network Speed Unit") {
                            Picker("", selection: $store.speedUnit) {
                                ForEach(SpeedUnit.allCases) { unit in
                                    Text(unit.rawValue).tag(unit)
                                }
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 220)
                        }
                    }
                }

                // Monthly Power Billing Cycle
                GlassCard {
                    VStack(alignment: .leading, spacing: 12) {
                        CardHeader(
                            title: "Monthly Power Tracking",
                            subtitle: "Stored automatically across restarts in Application Support",
                            symbol: "bolt.badge.clock.fill",
                            accent: SysPalette.power
                        )
                        settingRow("Billing Cycle Start Day") {
                            Picker("", selection: $store.billingStartDay) {
                                ForEach(1...28, id: \.self) { day in
                                    Text("Day \(day) of month").tag(day)
                                }
                            }
                            .frame(width: 180)
                        }
                        let usage = store.snapshot.power.usageSummary
                        HStack {
                            Text("Current Cycle (\(usage.cycleStartDate.formatted(.dateTime.month(.abbreviated).day())) – \(usage.cycleEndDate.formatted(.dateTime.month(.abbreviated).day()))): \(usage.monthlyEnergyWh >= 1000 ? String(format: "%.2f kWh", usage.monthlyEnergyKWh) : String(format: "%.1f Wh", usage.monthlyEnergyWh))")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                            Spacer()
                            Button("Reset History", role: .destructive) {
                                showResetConfirm = true
                            }
                            .adaptiveGlassButtonStyle()
                            .controlSize(.small)
                        }
                    }
                }
                .confirmationDialog("Clear all recorded power sessions?", isPresented: $showResetConfirm, titleVisibility: .visible) {
                    Button("Clear Power History", role: .destructive) {
                        store.resetPowerHistory()
                    }
                    Button("Cancel", role: .cancel) {}
                }

                // Menu Bar
                GlassCard {
                    VStack(alignment: .leading, spacing: 12) {
                        CardHeader(title: "Menu Bar Live Ticker", symbol: "menubar.rectangle", accent: SysPalette.download)
                        Toggle("Show Internet Download / Upload Speed", isOn: $store.showSpeedInMenuBar)
                        Toggle("Show CPU Usage Percentage", isOn: $store.showCPUInMenuBar)
                        Toggle("Show Total System Power (Watts)", isOn: $store.showPowerInMenuBar)
                        Toggle("Show Memory Usage Percentage", isOn: $store.showRAMInMenuBar)
                    }
                    .toggleStyle(.switch)
                }

                // Sensor Diagnostics
                GlassCard {
                    VStack(alignment: .leading, spacing: 12) {
                        CardHeader(
                            title: "Live Telemetry Diagnostics",
                            subtitle: "Status of native macOS sensor backends",
                            symbol: "stethoscope",
                            accent: SysPalette.healthy
                        )

                        ForEach(store.snapshot.sensorStatuses) { status in
                            HStack(spacing: 12) {
                                Image(systemName: status.isHealthy ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                    .foregroundStyle(status.isHealthy ? SysPalette.healthy : SysPalette.warning)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(status.name)
                                        .font(.system(size: 12.5, weight: .semibold))
                                    Text(status.detail)
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                StatusPill(text: status.isHealthy ? "Active" : "Limited", color: status.isHealthy ? SysPalette.healthy : SysPalette.warning)
                            }
                            .padding(.vertical, 6)
                            .padding(.horizontal, 10)
                            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }

                // About & Credits
                GlassCard(tint: store.backdropTheme.primaryAccent) {
                    HStack(spacing: 14) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [store.backdropTheme.primaryAccent, store.backdropTheme.secondaryAccent],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 44, height: 44)
                            Image(systemName: "waveform.path.ecg")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(.white)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text("SYSTEM MONITOR")
                                    .font(.system(size: 14, weight: .bold, design: .rounded))
                                Text("v1.0.0")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.primary.opacity(0.08), in: Capsule())
                            }
                            Text("Concept, design and created by : Remesh Chanakya")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            Link("chanakyavisuals@gmail.com", destination: URL(string: "mailto:chanakyavisuals@gmail.com")!)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(store.backdropTheme.primaryAccent)
                        }
                        Spacer()
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 26)
            .padding(.top, 8)
        }
    }

    private func settingRow<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13, weight: .medium))
            Spacer()
            control()
        }
    }
}
