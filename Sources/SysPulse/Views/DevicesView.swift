import SwiftUI
import AppKit

private enum DeviceFilterOption: String, CaseIterable, Identifiable {
    case all = "All"
    case bluetooth = "Bluetooth"
    case usb = "USB"
    case thunderbolt = "Thunderbolt"
    case display = "Displays"
    case audio = "Audio"
    case storage = "Drives"

    var id: String { rawValue }

    func matches(_ category: DeviceCategory) -> Bool {
        switch self {
        case .all: return true
        case .bluetooth: return category == .bluetooth
        case .usb: return category == .usb
        case .thunderbolt: return category == .thunderbolt
        case .display: return category == .display
        case .audio: return category == .audio
        case .storage: return category == .storage
        }
    }
}

struct DevicesView: View {
    @ObservedObject var store: TelemetryStore
    @State private var searchText = ""
    @State private var filter: DeviceFilterOption = .all
    @State private var showHubsAndInternal = false
    @State private var selectedDeviceID: String?
    @Environment(\.colorScheme) private var colorScheme

    private var filteredDevices: [ConnectedDevice] {
        store.snapshot.devices.devices.filter { dev in
            if !showHubsAndInternal && dev.isInternalOrHub { return false }
            if !filter.matches(dev.category) { return false }
            if !searchText.isEmpty {
                let q = searchText.lowercased()
                return dev.name.lowercased().contains(q)
                    || (dev.vendor?.lowercased().contains(q) ?? false)
                    || (dev.serialNumber?.lowercased().contains(q) ?? false)
                    || (dev.vendorProductID?.lowercased().contains(q) ?? false)
                    || (dev.connectionLabel?.lowercased().contains(q) ?? false)
                    || dev.category.rawValue.lowercased().contains(q)
            }
            return true
        }
    }

    private var selectedDevice: ConnectedDevice? {
        guard let id = selectedDeviceID else { return nil }
        return store.snapshot.devices.devices.first { $0.id == id }
    }

    var body: some View {
        let snap = store.snapshot.devices
        let devices = filteredDevices
        let accent = store.backdropTheme.primaryAccent

        HStack(spacing: 14) {
            VStack(spacing: 14) {
                // Header
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Connected Devices")
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                        Text("Live telemetry for USB, Bluetooth, Thunderbolt, Displays, Audio, and external storage")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if snap.isScanning {
                        StatusPill(text: "Scanning…", color: accent, pulsing: true)
                    } else if let scan = snap.lastDeepScan {
                        Text("Updated \(scan, style: .relative) ago")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                    }
                    Button {
                        store.refreshDevices()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .adaptiveGlassButtonStyle()
                }

                // Summary Bento Row (equal height)
                Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 12) {
                    GridRow {
                        summaryCard(
                            title: "Total Connected",
                            value: "\(snap.visibleDevices.count)",
                            subtitle: "\(snap.usbCount) USB • \(snap.bluetoothCount) BT • \(snap.thunderboltCount) TB",
                            symbol: "rectangle.connected.to.line.below",
                            color: accent
                        )
                        summaryCard(
                            title: "Wireless & Batteries",
                            value: snap.lowBatteryDevices.isEmpty ? "\(snap.bluetoothCount)" : "\(snap.lowBatteryDevices.count) Low",
                            subtitle: snap.lowBatteryDevices.isEmpty ? "Bluetooth peripherals healthy" : snap.lowBatteryDevices.map(\.name).prefix(2).joined(separator: ", "),
                            symbol: snap.lowBatteryDevices.isEmpty ? "battery.100" : "battery.25",
                            color: snap.lowBatteryDevices.isEmpty ? SysPalette.healthy : SysPalette.warning
                        )
                        summaryCard(
                            title: "Displays & Audio",
                            value: "\(snap.displayCount) / \(snap.audioCount)",
                            subtitle: "\(snap.displayCount) display\(snap.displayCount == 1 ? "" : "s") • \(snap.audioCount) audio",
                            symbol: "display",
                            color: SysPalette.gpu
                        )
                        summaryCard(
                            title: "External Drives",
                            value: "\(snap.storageCount)",
                            subtitle: snap.storageCount > 0 ? "Live R/W & SMART linked" : "No external disks attached",
                            symbol: "externaldrive.fill",
                            color: SysPalette.diskRead
                        )
                    }
                }

                // Search, Category Filter & Hubs Toggle
                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("Search device, vendor, serial, VID:PID…", text: $searchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                        if !searchText.isEmpty {
                            Button { searchText = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .adaptiveGlass(in: Capsule())

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(DeviceFilterOption.allCases) { opt in
                                let active = (filter == opt)
                                Button {
                                    withAnimation(.smooth(duration: 0.2)) { filter = opt }
                                } label: {
                                    Text(opt.rawValue)
                                        .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                                        .foregroundStyle(active ? (colorScheme == .dark ? .white : .primary) : .secondary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5.5)
                                        .background(
                                            active
                                                ? AnyShapeStyle(store.backdropTheme.highlightGradient(isDark: colorScheme == .dark))
                                                : AnyShapeStyle(Color.primary.opacity(0.05)),
                                            in: Capsule()
                                        )
                                        .overlay(
                                            Capsule().strokeBorder(active ? accent.opacity(0.7) : Color.clear, lineWidth: 0.9)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    Toggle("Hubs / Virtual", isOn: $showHubsAndInternal)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }

                // Devices Grid List
                GlassCard(padding: 12) {
                    if devices.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "cable.connector.horizontal")
                                .font(.system(size: 32))
                                .foregroundStyle(.tertiary)
                            Text("No matching connected devices")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text("Plug in a USB, Thunderbolt, Bluetooth, display, or audio device and click Refresh.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.vertical, 60)
                    } else {
                        ScrollView {
                            LazyVGrid(
                                columns: [GridItem(.adaptive(minimum: 270, maximum: 420), spacing: 11)],
                                spacing: 11
                            ) {
                                ForEach(devices) { dev in
                                    deviceCard(dev, isSelected: selectedDeviceID == dev.id)
                                        .onTapGesture {
                                            withAnimation(.smooth(duration: 0.22)) {
                                                selectedDeviceID = (selectedDeviceID == dev.id) ? nil : dev.id
                                            }
                                        }
                                }
                            }
                            .padding(4)
                        }
                    }
                }
            }
            .padding(.leading, 22)
            .padding(.trailing, selectedDevice == nil ? 22 : 0)
            .padding(.bottom, 22)
            .padding(.top, 8)

            // Slide-over Device Inspector
            if let dev = selectedDevice {
                inspectorPane(dev)
                    .frame(width: 310)
                    .padding(.trailing, 20)
                    .padding(.bottom, 22)
                    .padding(.top, 8)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
    }

    // MARK: - Summary Card

    private func summaryCard(title: String, value: String, subtitle: String, symbol: String, color: Color) -> some View {
        GlassCard(padding: 13, tint: color) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Image(systemName: symbol)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(color)
                    Text(title)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(value)
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    // MARK: - Device Card

    private func deviceCard(_ dev: ConnectedDevice, isSelected: Bool) -> some View {
        let catColor = categoryColor(dev.category)
        let accent = store.backdropTheme.primaryAccent
        let isDark = colorScheme == .dark

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(catColor.opacity(0.18))
                        .frame(width: 36, height: 36)
                    Image(systemName: dev.symbol)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(catColor)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(dev.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(dev.subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(dev.category.rawValue)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(catColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(catColor.opacity(0.14), in: Capsule())
            }

            // Live Telemetry Badges
            HStack(spacing: 8) {
                if let bat = dev.batteryPercent {
                    batteryPill(label: nil, percent: bat)
                }
                if let left = dev.batteryLeftPercent {
                    batteryPill(label: "L", percent: left)
                }
                if let right = dev.batteryRightPercent {
                    batteryPill(label: "R", percent: right)
                }
                if let c = dev.batteryCasePercent {
                    batteryPill(label: "Case", percent: c)
                }
                if let rssi = dev.rssiDbm {
                    telemetryChip(icon: "wave.3.right", text: "\(rssi) dBm", color: rssi >= -65 ? SysPalette.healthy : SysPalette.warning)
                }
                if let power = dev.powerDrawText, dev.batteryPercent == nil {
                    telemetryChip(icon: "bolt.fill", text: power, color: SysPalette.power)
                }
                if let vol = dev.volumePercent {
                    telemetryChip(icon: dev.isMuted == true ? "speaker.slash.fill" : "speaker.wave.2.fill", text: dev.isMuted == true ? "Muted" : "\(vol)%", color: SysPalette.wifi)
                }
                if let temp = dev.temperatureCelsius {
                    telemetryChip(icon: "thermometer.medium", text: String(format: "%.0f°C", temp), color: temp >= 65 ? SysPalette.warning : SysPalette.healthy)
                }
                Spacer(minLength: 0)
            }

            if let res = dev.resolutionText, let hz = dev.refreshRateHz {
                HStack {
                    Text(res)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(String(format: "%.0f Hz", hz))
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .foregroundStyle(catColor)
                        .monospacedDigit()
                }
            } else if let speed = dev.linkSpeedText, dev.category != .bluetooth && dev.category != .audio {
                HStack {
                    Text(dev.connectionLabel ?? dev.category.rawValue)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                    Spacer()
                    Text(speed)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(catColor)
                        .monospacedDigit()
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isSelected
                ? AnyShapeStyle(store.backdropTheme.highlightGradient(isDark: isDark))
                : AnyShapeStyle(Color.primary.opacity(isDark ? 0.045 : 0.04)),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isSelected ? accent.opacity(0.72) : Color.primary.opacity(0.08),
                    lineWidth: isSelected ? 1.15 : 0.6
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Slide-Over Inspector

    private func inspectorPane(_ dev: ConnectedDevice) -> some View {
        let catColor = categoryColor(dev.category)
        return GlassCard(padding: 16, tint: catColor) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(catColor.opacity(0.18))
                            .frame(width: 42, height: 42)
                        Image(systemName: dev.symbol)
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(catColor)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(dev.name)
                            .font(.system(size: 14.5, weight: .bold))
                            .lineLimit(2)
                        Text(dev.category.rawValue + (dev.isInternalOrHub ? " • Hub / Virtual" : ""))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        withAnimation(.smooth(duration: 0.2)) { selectedDeviceID = nil }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .adaptiveGlassButtonStyle()
                    .controlSize(.mini)
                }

                // Battery Section
                if dev.batteryPercent != nil || dev.batteryLeftPercent != nil || dev.batteryRightPercent != nil || dev.batteryCasePercent != nil {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Battery Telemetry")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        if let b = dev.batteryPercent { batteryBar(label: "Main", percent: b) }
                        if let l = dev.batteryLeftPercent { batteryBar(label: "Left", percent: l) }
                        if let r = dev.batteryRightPercent { batteryBar(label: "Right", percent: r) }
                        if let c = dev.batteryCasePercent { batteryBar(label: "Case", percent: c) }
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }

                // Action for external storage drives: jump straight to Disk diagnostics
                if dev.linkedDiskID != nil {
                    Button {
                        store.selectedSection = .memoryStorage
                    } label: {
                        Label("Inspect Drive Speed & Health", systemImage: "internaldrive.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .adaptiveGlassProminentButtonStyle()
                    .controlSize(.small)
                }

                ScrollView {
                    VStack(spacing: 6) {
                        if let v = dev.vendor { MetricMiniRow(label: "Vendor", value: v) }
                        if let c = dev.connectionLabel { MetricMiniRow(label: "Connection", value: c, valueColor: catColor) }
                        if let sp = dev.linkSpeedText { MetricMiniRow(label: "Link / Rate", value: sp) }
                        if let p = dev.powerDrawText { MetricMiniRow(label: "Bus Power", value: p, valueColor: SysPalette.power) }
                        if let temp = dev.temperatureCelsius {
                            MetricMiniRow(label: "Temperature", value: String(format: "%.1f °C", temp), valueColor: temp >= 65 ? SysPalette.warning : SysPalette.healthy)
                        }
                        if let vp = dev.vendorProductID { MetricMiniRow(label: "VID:PID", value: vp) }
                        if let mac = dev.macAddress { MetricMiniRow(label: "MAC Address", value: mac) }
                        if let sn = dev.serialNumber { MetricMiniRow(label: "Serial / UUID", value: sn) }
                        if let fw = dev.firmwareVersion { MetricMiniRow(label: "Firmware", value: fw) }
                        if !dev.extraDetails.isEmpty {
                            Divider().opacity(0.25).padding(.vertical, 2)
                            ForEach(dev.extraDetails) { pair in
                                MetricMiniRow(label: pair.label, value: pair.value)
                            }
                        }
                    }
                }

                HStack(spacing: 8) {
                    if let sn = dev.serialNumber {
                        Button("Copy Serial") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(sn, forType: .string)
                        }
                        .adaptiveGlassButtonStyle()
                        .controlSize(.small)
                    } else if let mac = dev.macAddress {
                        Button("Copy MAC") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(mac, forType: .string)
                        }
                        .adaptiveGlassButtonStyle()
                        .controlSize(.small)
                    }
                    Spacer()
                    Button("Copy Info") {
                        var lines = ["\(dev.name) (\(dev.category.rawValue))"]
                        if let v = dev.vendor { lines.append("Vendor: \(v)") }
                        if let c = dev.connectionLabel { lines.append("Connection: \(c)") }
                        if let b = dev.batteryPercent { lines.append("Battery: \(b)%") }
                        if let sn = dev.serialNumber { lines.append("Serial: \(sn)") }
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
                    }
                    .adaptiveGlassButtonStyle()
                    .controlSize(.small)
                }
            }
        }
    }

    // MARK: - Helpers

    private func batteryColor(_ percent: Int) -> Color {
        if percent <= 20 { return SysPalette.critical }
        if percent <= 40 { return SysPalette.warning }
        return SysPalette.healthy
    }

    private func batteryPill(label: String?, percent: Int) -> some View {
        let c = batteryColor(percent)
        return HStack(spacing: 3) {
            Image(systemName: percent <= 20 ? "battery.25" : (percent <= 60 ? "battery.50" : "battery.100"))
                .font(.system(size: 9.5))
            if let label {
                Text("\(label) \(percent)%")
            } else {
                Text("\(percent)%")
            }
        }
        .font(.system(size: 10, weight: .semibold, design: .rounded))
        .monospacedDigit()
        .foregroundStyle(c)
        .padding(.horizontal, 6.5)
        .padding(.vertical, 2.5)
        .background(c.opacity(0.14), in: Capsule())
    }

    private func batteryBar(label: String, percent: Int) -> some View {
        let c = batteryColor(percent)
        return VStack(spacing: 3) {
            MetricMiniRow(label: label, value: "\(percent)%", valueColor: c)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(c).frame(width: max(4, geo.size.width * CGFloat(percent) / 100.0))
                }
            }
            .frame(height: 5)
        }
    }

    private func telemetryChip(icon: String, text: String, color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 9))
            Text(text)
        }
        .font(.system(size: 10, weight: .semibold, design: .rounded))
        .monospacedDigit()
        .foregroundStyle(color)
        .padding(.horizontal, 6.5)
        .padding(.vertical, 2.5)
        .background(color.opacity(0.14), in: Capsule())
    }

    private func categoryColor(_ category: DeviceCategory) -> Color {
        switch category {
        case .bluetooth: return SysPalette.wifi
        case .usb: return SysPalette.ethernet
        case .thunderbolt: return SysPalette.power
        case .display: return SysPalette.gpu
        case .audio: return SysPalette.upload
        case .storage: return SysPalette.diskRead
        }
    }
}
