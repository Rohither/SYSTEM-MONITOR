import SwiftUI

struct MemoryStorageView: View {
    @ObservedObject var store: TelemetryStore
    @State private var selectedDiskID: String? = nil // nil = All Drives aggregate
    @Environment(\.colorScheme) private var colorScheme

    private var selectedDisk: PhysicalDiskInfo? {
        guard let id = selectedDiskID else { return nil }
        return store.snapshot.disk.disks.first { $0.id == id }
    }

    var body: some View {
        let mem = store.snapshot.memory
        let disk = store.snapshot.disk
        let pressureColor: Color = {
            switch mem.pressure {
            case .normal: return SysPalette.healthy
            case .warning: return SysPalette.warning
            case .critical: return SysPalette.critical
            }
        }()

        ScrollView {
            VStack(spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Memory & Storage")
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                        Text("Live RAM breakdown, per-disk R/W speed, thermal status, and SMART health diagnostics")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    StatusPill(text: "Pressure: \(mem.pressure.rawValue)", color: pressureColor)
                }

                // Memory Hero
                HStack(alignment: .top, spacing: 14) {
                    GlassCard(tint: SysPalette.memory) {
                        VStack(alignment: .leading, spacing: 14) {
                            CardHeader(
                                title: "Physical Memory",
                                subtitle: "\(ByteFormatter.bytes(mem.totalBytes)) Total Installed",
                                symbol: "memorychip.fill",
                                accent: SysPalette.memory,
                                badge: String(format: "%.1f%% Used", mem.usedFraction * 100)
                            )

                            HStack(spacing: 18) {
                                GlassRingGauge(
                                    fraction: mem.usedFraction,
                                    color: SysPalette.memory,
                                    secondaryColor: pressureColor,
                                    lineWidth: 11,
                                    primaryText: ByteFormatter.bytes(mem.usedBytes),
                                    secondaryText: "Used RAM"
                                )
                                .frame(width: 112, height: 112)

                                LiveDualAreaChart(
                                    samples: store.memoryHistory,
                                    primaryLabel: "Used %",
                                    secondaryLabel: "Compressed %",
                                    primaryColor: SysPalette.memory,
                                    secondaryColor: SysPalette.memoryCompressed,
                                    height: 112,
                                    maxYOverride: 100
                                )
                            }

                            SegmentedMemoryBar(memory: mem)

                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                                memLegend("App Memory", mem.appBytes, SysPalette.memory)
                                memLegend("Wired Memory", mem.wiredBytes, SysPalette.memoryWired)
                                memLegend("Compressed", mem.compressedBytes, SysPalette.memoryCompressed)
                                memLegend("Cached Files", mem.cachedBytes, SysPalette.memoryCached)
                                memLegend("Free RAM", mem.freeBytes, .secondary)
                                memLegend("Swap Used", mem.swapUsedBytes, SysPalette.warning)
                            }
                        }
                    }

                    // Top Memory Processes
                    GlassCard {
                        VStack(alignment: .leading, spacing: 10) {
                            CardHeader(
                                title: "Top Memory Consumers",
                                subtitle: "Live resident set size (RSS)",
                                symbol: "list.bullet.rectangle.portrait",
                                accent: SysPalette.memory
                            )
                            ScrollView {
                                VStack(spacing: 5) {
                                    ForEach(store.snapshot.topMemoryProcesses.prefix(10)) { proc in
                                        HStack(spacing: 8) {
                                            Image(nsImage: store.icon(for: proc.pid, bundleID: proc.bundleIdentifier))
                                                .resizable()
                                                .aspectRatio(contentMode: .fit)
                                                .frame(width: 20, height: 20)
                                                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                                            VStack(alignment: .leading, spacing: 0) {
                                                Text(proc.name)
                                                    .font(.system(size: 11.5, weight: .semibold))
                                                    .lineLimit(1)
                                                Text("PID \(proc.pid) • \(String(format: "%.1f%% CPU", proc.cpuPercent))")
                                                    .font(.system(size: 9.5))
                                                    .foregroundStyle(.tertiary)
                                                    .monospacedDigit()
                                            }
                                            Spacer()
                                            Text(ByteFormatter.bytes(proc.memoryBytes))
                                                .font(.system(size: 11.5, weight: .bold, design: .rounded))
                                                .monospacedDigit()
                                                .foregroundStyle(SysPalette.memory)
                                        }
                                        .padding(.vertical, 4)
                                        .padding(.horizontal, 8)
                                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    }
                                }
                            }
                            .frame(maxHeight: 240)
                        }
                    }
                    .frame(width: 315)
                }

                // Alert Banner if ANY disk has a detected problem
                let allIssues = disk.disks.flatMap { d in d.issues.map { (disk: d, issue: $0) } }
                if !allIssues.isEmpty {
                    let hasCritical = allIssues.contains { $0.issue.severity == .critical }
                    let alertColor = hasCritical ? SysPalette.critical : SysPalette.warning
                    GlassCard(padding: 14, tint: alertColor) {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: hasCritical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(alertColor)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(allIssues.count) Disk Issue\(allIssues.count == 1 ? "" : "s") Detected")
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundStyle(alertColor)
                                ForEach(allIssues.prefix(3), id: \.issue.id) { item in
                                    Button {
                                        withAnimation(.smooth(duration: 0.25)) {
                                            selectedDiskID = item.disk.id
                                        }
                                    } label: {
                                        Text("• \(item.disk.id) (\(item.disk.model)): \(item.issue.title) — \(item.issue.detail)")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.primary)
                                            .multilineTextAlignment(.leading)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            Spacer()
                        }
                    }
                }

                // Interactive Disk Selector Bar
                diskSelectorBar(disk)

                // Per-Disk / Aggregate Live Throughput + Thermal & Condition Panel
                HStack(alignment: .top, spacing: 14) {
                    diskThroughputCard(disk)
                        .frame(maxWidth: .infinity)
                    diskHealthThermalCard(disk)
                        .frame(width: 340)
                }

                // Mounted Volumes (click any volume to select its physical disk!)
                GlassCard {
                    VStack(alignment: .leading, spacing: 12) {
                        CardHeader(
                            title: "Mounted Volumes",
                            subtitle: "Click any volume to inspect its backing drive's live speed & health",
                            symbol: "externaldrive.connected.to.line.below",
                            accent: store.backdropTheme.primaryAccent
                        )

                        LazyVGrid(columns: [GridItem(.flexible(minimum: 260), spacing: 12), GridItem(.flexible(minimum: 260), spacing: 12)], spacing: 12) {
                            ForEach(disk.volumes) { vol in
                                let isMappedSelected = (vol.diskID != nil && vol.diskID == selectedDiskID)
                                let accent = store.backdropTheme.primaryAccent
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Image(systemName: vol.isRemovable ? "externaldrive.fill" : "internaldrive.fill")
                                            .foregroundStyle(vol.isReadOnly ? SysPalette.warning : (vol.usedFraction > 0.9 ? SysPalette.critical : SysPalette.diskRead))
                                        VStack(alignment: .leading, spacing: 1) {
                                            HStack(spacing: 6) {
                                                Text(vol.name)
                                                    .font(.system(size: 13, weight: .semibold))
                                                if let dID = vol.diskID {
                                                    Text(dID)
                                                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                                        .padding(.horizontal, 5)
                                                        .padding(.vertical, 1)
                                                        .background(accent.opacity(0.16), in: Capsule())
                                                        .foregroundStyle(accent)
                                                }
                                                if vol.isReadOnly {
                                                    Text("READ-ONLY")
                                                        .font(.system(size: 8.5, weight: .bold))
                                                        .padding(.horizontal, 5)
                                                        .padding(.vertical, 1)
                                                        .background(SysPalette.warning.opacity(0.20), in: Capsule())
                                                        .foregroundStyle(SysPalette.warning)
                                                }
                                            }
                                            Text("\(vol.fileSystem) • \(vol.path)")
                                                .font(.system(size: 10))
                                                .foregroundStyle(.tertiary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        Text(String(format: "%.0f%%", vol.usedFraction * 100))
                                            .font(.system(size: 13, weight: .bold, design: .rounded))
                                            .monospacedDigit()
                                    }

                                    GeometryReader { geo in
                                        ZStack(alignment: .leading) {
                                            Capsule().fill(Color.primary.opacity(0.08))
                                            Capsule()
                                                .fill(vol.usedFraction > 0.9 ? SysPalette.critical : (vol.usedFraction > 0.78 ? SysPalette.warning : SysPalette.diskRead))
                                                .frame(width: max(4, geo.size.width * vol.usedFraction))
                                        }
                                    }
                                    .frame(height: 7)

                                    HStack {
                                        Text("\(ByteFormatter.bytesDecimal(vol.usedBytes)) used")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.secondary)
                                            .monospacedDigit()
                                        Spacer()
                                        Text("\(ByteFormatter.bytesDecimal(vol.availableBytes)) free of \(ByteFormatter.bytesDecimal(vol.totalBytes))")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.secondary)
                                            .monospacedDigit()
                                    }
                                }
                                .padding(12)
                                .background(
                                    isMappedSelected
                                        ? AnyShapeStyle(store.backdropTheme.highlightGradient(isDark: colorScheme == .dark))
                                        : AnyShapeStyle(Color.primary.opacity(0.04)),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(isMappedSelected ? accent.opacity(0.68) : Color.clear, lineWidth: 1)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .onTapGesture {
                                    if let dID = vol.diskID {
                                        withAnimation(.smooth(duration: 0.25)) {
                                            selectedDiskID = dID
                                        }
                                    }
                                }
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

    // MARK: - Interactive Disk Selector

    private func diskSelectorBar(_ disk: DiskSnapshot) -> some View {
        let isDark = colorScheme == .dark
        let theme = store.backdropTheme
        let accent = theme.primaryAccent
        let allIDs: [String] = ["__ALL__"] + disk.disks.map(\.id)

        return ScrollViewReader { proxy in
            HStack(spacing: 8) {
                // Left scroll button for mouse users
                Button {
                    let currentKey = selectedDiskID ?? "__ALL__"
                    let idx = allIDs.firstIndex(of: currentKey) ?? 0
                    let targetIdx = max(0, idx - 1)
                    let target = allIDs[targetIdx]
                    withAnimation(.smooth(duration: 0.25)) {
                        selectedDiskID = (target == "__ALL__") ? nil : target
                        proxy.scrollTo(target, anchor: .center)
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .bold))
                        .frame(width: 24, height: 64)
                }
                .adaptiveGlassButtonStyle()
                .controlSize(.small)
                .help("Previous disk")

                // Horizontally scrollable disk labels strip
                ScrollView(.horizontal, showsIndicators: true) {
                    HStack(spacing: 10) {
                        selectorCard(
                            isSelected: selectedDiskID == nil,
                            title: "All Drives",
                            subtitle: "\(disk.disks.count) detected • Combined",
                            badgeText: disk.worstHealthState.rawValue,
                            badgeColor: healthColor(disk.worstHealthState),
                            readBps: disk.readBytesPerSec,
                            writeBps: disk.writeBytesPerSec,
                            tempText: nil,
                            symbol: "square.stack.3d.up.fill",
                            accent: accent,
                            theme: theme,
                            isDark: isDark
                        ) {
                            withAnimation(.smooth(duration: 0.25)) { selectedDiskID = nil }
                        }
                        .id("__ALL__")

                        ForEach(disk.disks) { d in
                            selectorCard(
                                isSelected: selectedDiskID == d.id,
                                title: "\(d.model)",
                                subtitle: "\(d.id) • \(d.protocolName) \(d.mediumType)" + (d.totalBytes > 0 ? " • \(ByteFormatter.bytesDecimal(d.totalBytes))" : ""),
                                badgeText: d.issues.isEmpty ? d.healthState.rawValue : "\(d.issues.count) issue\(d.issues.count == 1 ? "" : "s")",
                                badgeColor: healthColor(d.healthState),
                                readBps: d.readBytesPerSec,
                                writeBps: d.writeBytesPerSec,
                                tempText: d.temperatureCelsius.map { String(format: "%.0f°C", $0) },
                                symbol: d.isVirtual ? "doc.zipper" : (d.isInternal ? "internaldrive.fill" : "externaldrive.fill"),
                                accent: accent,
                                theme: theme,
                                isDark: isDark
                            ) {
                                withAnimation(.smooth(duration: 0.25)) {
                                    selectedDiskID = d.id
                                    proxy.scrollTo(d.id, anchor: .center)
                                }
                            }
                            .id(d.id)
                        }
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.vertical, 4)
                    .padding(.bottom, 6)
                }

                // Right scroll button for mouse users
                Button {
                    let currentKey = selectedDiskID ?? "__ALL__"
                    let idx = allIDs.firstIndex(of: currentKey) ?? 0
                    let targetIdx = min(allIDs.count - 1, idx + 1)
                    let target = allIDs[targetIdx]
                    withAnimation(.smooth(duration: 0.25)) {
                        selectedDiskID = (target == "__ALL__") ? nil : target
                        proxy.scrollTo(target, anchor: .center)
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .frame(width: 24, height: 64)
                }
                .adaptiveGlassButtonStyle()
                .controlSize(.small)
                .help("Next disk")
            }
        }
    }

    private func selectorCard(
        isSelected: Bool,
        title: String,
        subtitle: String,
        badgeText: String,
        badgeColor: Color,
        readBps: Double,
        writeBps: Double,
        tempText: String?,
        symbol: String,
        accent: Color,
        theme: BackdropTheme,
        isDark: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isSelected ? (isDark ? .white : accent) : accent)
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    if let tempText {
                        Text(tempText)
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Circle()
                        .fill(badgeColor)
                        .frame(width: 7, height: 7)
                }

                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack(spacing: 12) {
                    Text("R \(ByteFormatter.diskSpeed(readBps))")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(SysPalette.diskRead)
                    Text("W \(ByteFormatter.diskSpeed(writeBps))")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(SysPalette.diskWrite)
                    Spacer(minLength: 4)
                    Text(badgeText)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(badgeColor)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .frame(width: 248, alignment: .leading)
            .background(
                isSelected
                    ? AnyShapeStyle(theme.highlightGradient(isDark: isDark))
                    : AnyShapeStyle(Color.primary.opacity(isDark ? 0.06 : 0.05)),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isSelected ? accent.opacity(0.75) : Color.primary.opacity(0.10),
                        lineWidth: isSelected ? 1.15 : 0.6
                    )
            )
            .shadow(color: isSelected ? accent.opacity(0.22) : .clear, radius: 8, y: 2)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Throughput Card (Selected Disk or All Drives)

    private func diskThroughputCard(_ disk: DiskSnapshot) -> some View {
        let sel = selectedDisk
        let title = sel.map { "\($0.model) (\($0.id))" } ?? "All Drives Throughput"
        let subtitle = sel.map { "\($0.protocolName) • \($0.mediumType)" + ($0.isInternal ? " • Internal" : " • External") } ?? "\(disk.activeDeviceCount) block storage drivers active"
        let readBps = sel?.readBytesPerSec ?? disk.readBytesPerSec
        let writeBps = sel?.writeBytesPerSec ?? disk.writeBytesPerSec
        let peakR = sel?.peakReadBytesPerSec ?? disk.peakReadBytesPerSec
        let peakW = sel?.peakWriteBytesPerSec ?? disk.peakWriteBytesPerSec
        let rIOPS = sel?.readIOPS ?? disk.readIOPS
        let wIOPS = sel?.writeIOPS ?? disk.writeIOPS
        let sessR = sel?.sessionBytesRead ?? disk.sessionBytesRead
        let sessW = sel?.sessionBytesWritten ?? disk.sessionBytesWritten
        let history = sel.flatMap { store.diskHistoryByID[$0.id] } ?? store.diskHistory

        return GlassCard(tint: SysPalette.diskRead) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    CardHeader(
                        title: title,
                        subtitle: subtitle,
                        symbol: "internaldrive.fill",
                        accent: SysPalette.diskRead,
                        badge: String(format: "%.0f R / %.0f W IOPS", rIOPS, wIOPS)
                    )
                    if sel != nil {
                        Button("All Drives") {
                            withAnimation(.smooth(duration: 0.2)) { selectedDiskID = nil }
                        }
                        .adaptiveGlassButtonStyle()
                        .controlSize(.small)
                    }
                }

                HStack(spacing: 28) {
                    diskBigStat("Read Speed", ByteFormatter.diskSpeed(readBps), "Peak: \(ByteFormatter.diskSpeed(peakR))", SysPalette.diskRead)
                    diskBigStat("Write Speed", ByteFormatter.diskSpeed(writeBps), "Peak: \(ByteFormatter.diskSpeed(peakW))", SysPalette.diskWrite)
                    if let sel {
                        diskBigStat("Read Latency", String(format: "%.2f ms", sel.avgReadLatencyMs), "Avg op time", sel.avgReadLatencyMs >= 45 ? SysPalette.warning : .primary)
                        diskBigStat("Write Latency", String(format: "%.2f ms", sel.avgWriteLatencyMs), "Avg op time", sel.avgWriteLatencyMs >= 45 ? SysPalette.warning : .primary)
                    }
                    Spacer()
                }

                LiveDualAreaChart(
                    samples: history,
                    primaryLabel: "Read",
                    secondaryLabel: "Write",
                    primaryColor: SysPalette.diskRead,
                    secondaryColor: SysPalette.diskWrite,
                    height: 155
                )

                HStack(spacing: 24) {
                    MetricMiniRow(label: "Session Total Read", value: ByteFormatter.bytes(sessR), valueColor: SysPalette.diskRead)
                    MetricMiniRow(label: "Session Total Written", value: ByteFormatter.bytes(sessW), valueColor: SysPalette.diskWrite)
                }
            }
        }
    }

    // MARK: - Thermal Status & Disk Condition Card

    private func diskHealthThermalCard(_ disk: DiskSnapshot) -> some View {
        let targetDisk = selectedDisk ?? disk.disks.first
        let overallState = targetDisk?.healthState ?? .unknown
        let tColor = targetDisk.map { thermalColor($0.thermalState) } ?? .secondary

        return GlassCard(tint: overallState == .healthy ? SysPalette.healthy : healthColor(overallState)) {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(
                    title: "Thermal & Condition",
                    subtitle: targetDisk.map { "\($0.id) • \($0.model)" } ?? "Select a drive",
                    symbol: overallState == .healthy ? "checkmark.shield.fill" : "exclamationmark.shield.fill",
                    accent: healthColor(overallState),
                    badge: overallState.rawValue
                )

                if let d = targetDisk {
                    // Thermal Status Box
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Label("Thermal Status", systemImage: "thermometer.medium")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            StatusPill(text: d.thermalState.rawValue, color: tColor)
                        }

                        if let temp = d.temperatureCelsius {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(String(format: "%.1f °C", temp))
                                    .font(.system(size: 22, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(tColor)
                                if let src = d.thermalSource {
                                    Text("via \(src)")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            GeometryReader { geo in
                                let frac = min(max((temp - 20.0) / 65.0, 0), 1)
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.08))
                                    Capsule()
                                        .fill(LinearGradient(colors: [SysPalette.healthy, SysPalette.warning, SysPalette.critical], startPoint: .leading, endPoint: .trailing))
                                        .frame(width: max(6, geo.size.width * frac))
                                }
                            }
                            .frame(height: 6)
                        } else {
                            Text("No live thermal sensor exposed for \(d.id) without smartctl / SMC key.")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                    // Reliability / SMART Stats
                    VStack(spacing: 5) {
                        MetricMiniRow(label: "SMART Status", value: d.smartStatus, valueColor: smartColor(d.smartStatus))
                        MetricMiniRow(label: "Read / Write Errors", value: "\(d.readErrors) / \(d.writeErrors)", valueColor: (d.readErrors + d.writeErrors) > 0 ? SysPalette.critical : SysPalette.healthy)
                        MetricMiniRow(label: "Read / Write Retries", value: "\(d.readRetries) / \(d.writeRetries)", valueColor: (d.readRetries + d.writeRetries) >= 5 ? SysPalette.warning : .primary)
                        if let wear = d.wearPercentage {
                            MetricMiniRow(label: "SSD Wear Used", value: "\(wear)%", valueColor: wear >= 85 ? SysPalette.warning : SysPalette.healthy)
                        }
                        if let bad = d.badSectorCount {
                            MetricMiniRow(label: "Media / Bad Sectors", value: "\(bad)", valueColor: bad > 0 ? SysPalette.critical : SysPalette.healthy)
                        }
                        if let poh = d.powerOnHours {
                            MetricMiniRow(label: "Power-On Hours", value: "\(poh) h")
                        }
                    }

                    Divider().opacity(0.28)

                    // Specific Problems List
                    if d.issues.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(SysPalette.healthy)
                            Text("No problems detected — drive condition is healthy.")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(SysPalette.healthy)
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(SysPalette.healthy.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else {
                        VStack(alignment: .leading, spacing: 7) {
                            Text("Detected Problems (\(d.issues.count))")
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(healthColor(d.healthState))
                            ForEach(d.issues) { issue in
                                let c = healthColor(issue.severity)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 5) {
                                        Image(systemName: issue.severity == .critical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(c)
                                        Text(issue.title)
                                            .font(.system(size: 11.5, weight: .bold))
                                            .foregroundStyle(c)
                                    }
                                    Text(issue.detail)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.primary)
                                    Text("Action: \(issue.recommendation)")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(9)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(c.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(c.opacity(0.32), lineWidth: 0.7))
                            }
                        }
                    }
                } else {
                    Text("No storage drives reported by IOKit.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Helpers

    private func memLegend(_ title: String, _ bytes: UInt64, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Text(ByteFormatter.bytes(bytes))
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func diskBigStat(_ label: String, _ value: String, _ sub: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
            Text(sub)
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
                .monospacedDigit()
        }
    }

    private func healthColor(_ state: DiskHealthState) -> Color {
        switch state {
        case .healthy: return SysPalette.healthy
        case .warning: return SysPalette.warning
        case .critical: return SysPalette.critical
        case .unknown: return .secondary
        }
    }

    private func thermalColor(_ state: DiskThermalState) -> Color {
        switch state {
        case .cool, .normal: return SysPalette.healthy
        case .warm: return SysPalette.power
        case .hot: return SysPalette.warning
        case .critical: return SysPalette.critical
        case .unavailable: return .secondary
        }
    }

    private func smartColor(_ status: String) -> Color {
        let lower = status.lowercased()
        if lower.contains("fail") || lower.contains("error") { return SysPalette.critical }
        if lower.contains("warn") { return SysPalette.warning }
        if lower.contains("verified") || lower.contains("ok") { return SysPalette.healthy }
        return .secondary
    }
}
