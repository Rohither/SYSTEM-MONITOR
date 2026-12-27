import Foundation
import SwiftUI

enum SpeedUnit: String, CaseIterable, Identifiable {
    case auto = "Auto"
    case mbps = "Mbps"
    case mbs = "MB/s"

    var id: String { rawValue }
}

enum BackdropTheme: String, CaseIterable, Identifiable {
    case aurora = "Aurora"
    case ocean = "Ocean"
    case solar = "Solar"
    case graphite = "Graphite"

    var id: String { rawValue }
}

enum AppearanceMode: String, CaseIterable, Identifiable {
    case dark = "Dark"
    case light = "Light"
    case system = "System"

    var id: String { rawValue }

    var colorScheme: ColorScheme? {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }
}

enum RefreshRate: Double, CaseIterable, Identifiable {
    case fast = 0.5
    case normal = 1.0
    case balanced = 2.0
    case eco = 5.0

    var id: Double { rawValue }

    var label: String {
        switch self {
        case .fast: return "0.5s (Ultra Live)"
        case .normal: return "1.0s (Balanced)"
        case .balanced: return "2.0s (Calm)"
        case .eco: return "5.0s (Low Power)"
        }
    }
}

enum ByteFormatter {
    static func speed(_ bytesPerSec: Double, unit: SpeedUnit = .auto) -> String {
        let safe = max(0, bytesPerSec)
        switch unit {
        case .mbps:
            let mbps = safe * 8.0 / 1_000_000.0
            if mbps < 0.01 { return "0.0 Mbps" }
            if mbps < 10 { return String(format: "%.2f Mbps", mbps) }
            if mbps < 100 { return String(format: "%.1f Mbps", mbps) }
            return String(format: "%.0f Mbps", mbps)
        case .mbs:
            let mbs = safe / 1_048_576.0
            if mbs < 0.001 { return "0.00 MB/s" }
            if mbs < 10 { return String(format: "%.2f MB/s", mbs) }
            return String(format: "%.1f MB/s", mbs)
        case .auto:
            if safe < 1024 {
                return String(format: "%.0f B/s", safe)
            } else if safe < 1_048_576 {
                return String(format: "%.1f KB/s", safe / 1024.0)
            } else if safe < 1_073_741_824 {
                return String(format: "%.2f MB/s", safe / 1_048_576.0)
            } else {
                return String(format: "%.2f GB/s", safe / 1_073_741_824.0)
            }
        }
    }

    static func compactSpeed(_ bytesPerSec: Double, unit: SpeedUnit = .auto) -> String {
        let safe = max(0, bytesPerSec)
        switch unit {
        case .mbps:
            let mbps = safe * 8.0 / 1_000_000.0
            if mbps < 1 { return String(format: "%.1fMb", mbps) }
            return String(format: "%.0fMb", mbps)
        case .mbs:
            return String(format: "%.1fM", safe / 1_048_576.0)
        case .auto:
            if safe < 1024 { return String(format: "%.0fB", safe) }
            if safe < 1_048_576 { return String(format: "%.0fK", safe / 1024.0) }
            return String(format: "%.1fM", safe / 1_048_576.0)
        }
    }

    static func diskSpeed(_ bytesPerSec: Double) -> String {
        let safe = max(0, bytesPerSec)
        if safe < 1024 {
            return String(format: "%.0f B/s", safe)
        } else if safe < 1_048_576 {
            return String(format: "%.1f KB/s", safe / 1024.0)
        } else if safe < 1_073_741_824 {
            let mb = safe / 1_048_576.0
            return mb < 10 ? String(format: "%.2f MB/s", mb) : String(format: "%.1f MB/s", mb)
        } else {
            return String(format: "%.2f GB/s", safe / 1_073_741_824.0)
        }
    }

    static func bytes(_ value: UInt64) -> String {
        let d = Double(value)
        if d < 1024 { return "\(value) B" }
        if d < 1_048_576 { return String(format: "%.1f KB", d / 1024.0) }
        if d < 1_073_741_824 { return String(format: "%.1f MB", d / 1_048_576.0) }
        if d < 1_099_511_627_776 { return String(format: "%.2f GB", d / 1_073_741_824.0) }
        return String(format: "%.2f TB", d / 1_099_511_627_776.0)
    }

    static func bytesDecimal(_ value: UInt64) -> String {
        let d = Double(value)
        if d < 1_000 { return "\(value) B" }
        if d < 1_000_000 { return String(format: "%.1f KB", d / 1_000.0) }
        if d < 1_000_000_000 { return String(format: "%.1f MB", d / 1_000_000.0) }
        if d < 1_000_000_000_000 { return String(format: "%.1f GB", d / 1_000_000_000.0) }
        return String(format: "%.2f TB", d / 1_000_000_000_000.0)
    }

    static func uptime(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds))
        let days = total / 86_400
        let hours = (total % 86_400) / 3_600
        let mins = (total % 3_600) / 60
        if days > 0 { return "\(days)d \(hours)h \(mins)m" }
        if hours > 0 { return "\(hours)h \(mins)m" }
        return "\(mins)m"
    }
}
