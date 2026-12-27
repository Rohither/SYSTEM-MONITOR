import SwiftUI
import Charts

struct LiveDualAreaChart: View {
    let samples: [TimeSeriesSample]
    let primaryLabel: String
    let secondaryLabel: String
    let primaryColor: Color
    let secondaryColor: Color
    var height: CGFloat = 110
    var maxYOverride: Double? = nil
    var showSecondary: Bool = true
    var showLegend: Bool = true

    private var computedMaxY: Double {
        if let maxYOverride { return maxYOverride }
        let maxVal = samples.reduce(0.0) { acc, pt in
            max(acc, pt.primary, showSecondary ? pt.secondary : 0)
        }
        return max(maxVal * 1.18, 1.0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showLegend {
                HStack(spacing: 12) {
                    legendItem(color: primaryColor, title: primaryLabel)
                    if showSecondary {
                        legendItem(color: secondaryColor, title: secondaryLabel)
                    }
                    Spacer()
                }
            }

            Chart {
                ForEach(Array(samples.enumerated()), id: \.element.id) { idx, point in
                    AreaMark(
                        x: .value("T", idx),
                        y: .value(primaryLabel, point.primary),
                        series: .value("Series", primaryLabel)
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [primaryColor.opacity(0.38), primaryColor.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    LineMark(
                        x: .value("T", idx),
                        y: .value(primaryLabel, point.primary),
                        series: .value("Series", primaryLabel)
                    )
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 2.0, lineCap: .round))
                    .foregroundStyle(primaryColor)

                    if showSecondary {
                        AreaMark(
                            x: .value("T", idx),
                            y: .value(secondaryLabel, point.secondary),
                            series: .value("Series", secondaryLabel)
                        )
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(
                            LinearGradient(
                                colors: [secondaryColor.opacity(0.28), secondaryColor.opacity(0.01)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                        LineMark(
                            x: .value("T", idx),
                            y: .value(secondaryLabel, point.secondary),
                            series: .value("Series", secondaryLabel)
                        )
                        .interpolationMethod(.catmullRom)
                        .lineStyle(StrokeStyle(lineWidth: 1.75, lineCap: .round))
                        .foregroundStyle(secondaryColor)
                    }
                }
            }
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 4]))
                        .foregroundStyle(Color.primary.opacity(0.09))
                }
            }
            .chartYScale(domain: 0...computedMaxY)
            .chartXScale(domain: 0...max(samples.count - 1, 1))
            .chartLegend(.hidden)
            .frame(height: height)
        }
    }

    private func legendItem(color: Color, title: String) -> some View {
        HStack(spacing: 5) {
            Capsule()
                .fill(color)
                .frame(width: 10, height: 3.5)
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }
}

struct MiniSparkline: View {
    let values: [Double]
    let color: Color
    var height: CGFloat = 28

    var body: some View {
        let maxV = max(values.max() ?? 1, 1)
        Chart {
            ForEach(Array(values.enumerated()), id: \.offset) { idx, val in
                AreaMark(x: .value("i", idx), y: .value("v", val))
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [color.opacity(0.35), color.opacity(0.0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                LineMark(x: .value("i", idx), y: .value("v", val))
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    .foregroundStyle(color)
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartYScale(domain: 0...(maxV * 1.15))
        .frame(height: height)
    }
}

struct MetricMiniRow: View {
    let label: String
    let value: String
    var valueColor: Color = .primary

    var body: some View {
        HStack {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(valueColor)
                .lineLimit(1)
        }
    }
}

struct CoreHeatGrid: View {
    let cores: [CoreLoad]
    var columns: Int = 8
    var compact: Bool = false

    var body: some View {
        let gridCols = Array(repeating: GridItem(.flexible(), spacing: compact ? 4 : 6), count: min(max(columns, 1), max(cores.count, 1)))
        LazyVGrid(columns: gridCols, spacing: compact ? 4 : 6) {
            ForEach(cores) { core in
                VStack(spacing: compact ? 2 : 3) {
                    GeometryReader { geo in
                        let pct = min(max(core.usage / 100.0, 0), 1)
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: compact ? 3 : 5, style: .continuous)
                                .fill(Color.primary.opacity(0.08))
                            RoundedRectangle(cornerRadius: compact ? 3 : 5, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [heatColor(core.usage).opacity(0.7), heatColor(core.usage)],
                                        startPoint: .bottom,
                                        endPoint: .top
                                    )
                                )
                                .frame(height: max(2, geo.size.height * pct))
                                .animation(.smooth(duration: 0.35), value: pct)
                        }
                    }
                    .frame(height: compact ? 24 : 38)

                    if !compact {
                        Text("C\(core.id)")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.tertiary)
                            .monospacedDigit()
                    }
                }
            }
        }
    }

    private func heatColor(_ usage: Double) -> Color {
        if usage >= 80 { return SysPalette.critical }
        if usage >= 55 { return SysPalette.warning }
        return SysPalette.cpu
    }
}

struct SegmentedMemoryBar: View {
    let memory: MemorySnapshot

    var body: some View {
        let total = Double(max(1, memory.totalBytes))
        let appF = Double(memory.appBytes) / total
        let wiredF = Double(memory.wiredBytes) / total
        let compF = Double(memory.compressedBytes) / total
        let cacheF = Double(memory.cachedBytes) / total

        GeometryReader { geo in
            let w = geo.size.width
            HStack(spacing: 1.5) {
                if appF > 0.005 {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(SysPalette.memory)
                        .frame(width: max(3, w * appF))
                }
                if wiredF > 0.005 {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(SysPalette.memoryWired)
                        .frame(width: max(3, w * wiredF))
                }
                if compF > 0.005 {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(SysPalette.memoryCompressed)
                        .frame(width: max(3, w * compF))
                }
                if cacheF > 0.005 {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(SysPalette.memoryCached.opacity(0.65))
                        .frame(width: max(3, w * cacheF))
                }
                Spacer(minLength: 0)
            }
            .animation(.smooth(duration: 0.45), value: memory.usedBytes)
        }
        .frame(height: 10)
        .padding(2)
        .background(Color.primary.opacity(0.08), in: Capsule())
    }
}

// MARK: - Network Speedometer Gauge (240° arc + animated needle + live upload inner arc)

struct NetworkSpeedometer: View {
    let downloadBytesPerSec: Double
    let uploadBytesPerSec: Double
    let unit: SpeedUnit
    let primaryColor: Color
    var uploadColor: Color = SysPalette.upload
    var size: CGFloat = 152

    private var downDisplayValue: Double {
        let safe = max(0, downloadBytesPerSec)
        switch unit {
        case .mbps: return safe * 8.0 / 1_000_000.0
        case .mbs: return safe / 1_048_576.0
        case .auto: return safe * 8.0 / 1_000_000.0 // dial uses Mbps scale for intuitive speedometer ticks
        }
    }

    private var upDisplayValue: Double {
        let safe = max(0, uploadBytesPerSec)
        switch unit {
        case .mbps: return safe * 8.0 / 1_000_000.0
        case .mbs: return safe / 1_048_576.0
        case .auto: return safe * 8.0 / 1_000_000.0
        }
    }

    private var dialUnitSuffix: String {
        unit == .mbs ? "MB/s" : "Mbps"
    }

    private var scaleMax: Double {
        let peak = max(downDisplayValue, upDisplayValue)
        let steps: [Double] = unit == .mbs
            ? [1, 5, 10, 25, 50, 100, 250, 500, 1000]
            : [10, 25, 50, 100, 250, 500, 1000, 2500, 10000]
        return steps.first { peak <= $0 * 0.92 } ?? steps.last!
    }

    private var downFraction: Double {
        min(max(downDisplayValue / scaleMax, 0), 1)
    }

    private var upFraction: Double {
        min(max(upDisplayValue / scaleMax, 0), 1)
    }

    // Arc sweeps 240° from 150° (bottom-left) clockwise to 390° (bottom-right)
    private let startAngleDeg: Double = 150
    private let sweepDeg: Double = 240

    private var needleAngleDeg: Double {
        // Needle view points UP (0° = 12 o'clock).
        // 150° on SwiftUI Circle (where 0° = 3 o'clock) corresponds to -120° from 12 o'clock.
        -120 + downFraction * sweepDeg
    }

    var body: some View {
        let lineW: CGFloat = 11
        let innerRadiusOffset: CGFloat = 15
        let scaleLabel = scaleMax >= 1000 && unit != .mbs
            ? String(format: "%.0fG", scaleMax / 1000)
            : String(format: "%.0f", scaleMax)

        ZStack {
            // Subtle radial dial backdrop glow
            Circle()
                .fill(
                    RadialGradient(
                        colors: [primaryColor.opacity(0.14), primaryColor.opacity(0.02), .clear],
                        center: .center,
                        startRadius: 8,
                        endRadius: size * 0.50
                    )
                )

            // Outer tick marks (13 ticks across 240°)
            ForEach(0..<13, id: \.self) { i in
                let isMajor = (i % 3 == 0)
                let angle = -120.0 + (Double(i) / 12.0) * sweepDeg
                Capsule()
                    .fill(isMajor ? Color.primary.opacity(0.45) : Color.primary.opacity(0.18))
                    .frame(width: isMajor ? 2.2 : 1.2, height: isMajor ? 8 : 5)
                    .offset(y: -(size * 0.455))
                    .rotationEffect(.degrees(angle))
            }

            // Outer download track
            Circle()
                .trim(from: 0, to: sweepDeg / 360.0)
                .stroke(Color.primary.opacity(0.10), style: StrokeStyle(lineWidth: lineW, lineCap: .round))
                .rotationEffect(.degrees(startAngleDeg))
                .padding(size * 0.10)

            // Outer download active arc
            Circle()
                .trim(from: 0, to: (sweepDeg / 360.0) * downFraction)
                .stroke(
                    AngularGradient(
                        colors: [primaryColor.opacity(0.55), primaryColor, uploadColor.opacity(0.85)],
                        center: .center,
                        startAngle: .degrees(0),
                        endAngle: .degrees(sweepDeg)
                    ),
                    style: StrokeStyle(lineWidth: lineW, lineCap: .round)
                )
                .rotationEffect(.degrees(startAngleDeg))
                .padding(size * 0.10)
                .shadow(color: primaryColor.opacity(0.50), radius: 6)
                .animation(.spring(response: 0.48, dampingFraction: 0.80), value: downFraction)

            // Inner upload track
            Circle()
                .trim(from: 0, to: sweepDeg / 360.0)
                .stroke(Color.primary.opacity(0.06), style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                .rotationEffect(.degrees(startAngleDeg))
                .padding(size * 0.10 + innerRadiusOffset)

            // Inner upload active arc
            Circle()
                .trim(from: 0, to: (sweepDeg / 360.0) * upFraction)
                .stroke(uploadColor, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                .rotationEffect(.degrees(startAngleDeg))
                .padding(size * 0.10 + innerRadiusOffset)
                .shadow(color: uploadColor.opacity(0.45), radius: 4)
                .animation(.spring(response: 0.48, dampingFraction: 0.82), value: upFraction)

            // Scale labels (0 and Max)
            Text("0")
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundStyle(.tertiary)
                .offset(x: -size * 0.25, y: size * 0.24)
            Text(scaleLabel)
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundStyle(.tertiary)
                .offset(x: size * 0.25, y: size * 0.24)

            // Animated needle
            ZStack(alignment: .bottom) {
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [Color.white, primaryColor],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 2.8, height: size * 0.29)
                    .shadow(color: primaryColor.opacity(0.75), radius: 4)
            }
            .offset(y: -size * 0.145)
            .rotationEffect(.degrees(needleAngleDeg))
            .animation(.spring(response: 0.42, dampingFraction: 0.72), value: needleAngleDeg)

            // Center pivot cap
            Circle()
                .fill(
                    RadialGradient(
                        colors: [.white, primaryColor],
                        center: .topLeading,
                        startRadius: 1,
                        endRadius: 9
                    )
                )
                .frame(width: 11, height: 11)
                .shadow(color: .black.opacity(0.35), radius: 3)

            // Unit & live dial scale readout inside bottom opening
            Text(dialUnitSuffix)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .offset(y: size * 0.19)
        }
        .frame(width: size, height: size * 0.82)
    }
}
