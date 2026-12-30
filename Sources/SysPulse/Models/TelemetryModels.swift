import Foundation
import AppKit

// MARK: - Navigation

enum NavigationSection: String, CaseIterable, Identifiable, Sendable {
    case overview = "Overview"
    case network = "Network"
    case internetApps = "Internet Apps"
    case processorPower = "CPU & Power"
    case memoryStorage = "Memory & Disk"
    case devices = "Devices"
    case settings = "Settings"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .overview: return "sparkles.rectangle.stack"
        case .network: return "network"
        case .internetApps: return "antenna.radiowaves.left.and.right"
        case .processorPower: return "cpu.fill"
        case .memoryStorage: return "internaldrive.fill"
        case .devices: return "rectangle.connected.to.line.below"
        case .settings: return "slider.horizontal.3"
        }
    }

    var shortTitle: String {
        switch self {
        case .overview: return "Overview"
        case .network: return "Network"
        case .internetApps: return "Apps Net"
        case .processorPower: return "CPU & Power"
        case .memoryStorage: return "RAM & Disk"
        case .devices: return "Devices"
        case .settings: return "Settings"
        }
    }
}

// MARK: - Time Series Point

struct TimeSeriesSample: Identifiable, Sendable {
    let id = UUID()
    let timestamp: Date
    let primary: Double
    let secondary: Double
    let tertiary: Double

    init(timestamp: Date = .now, primary: Double, secondary: Double = 0, tertiary: Double = 0) {
        self.timestamp = timestamp
        self.primary = primary
        self.secondary = secondary
        self.tertiary = tertiary
    }
}

// MARK: - Network Telemetry

enum NetworkInterfaceKind: String, Sendable, CaseIterable {
    case wifi = "Wi-Fi"
    case ethernet = "Ethernet"
    case other = "Other"

    var symbol: String {
        switch self {
        case .wifi: return "wifi"
        case .ethernet: return "cable.connector"
        case .other: return "globe"
        }
    }
}

struct WiFiDetails: Sendable {
    var ssid: String?
    var bssid: String?
    var rssi: Int = 0
    var noise: Int = 0
    var transmitRateMbps: Double = 0
    var channelNumber: Int = 0
    var band: String = "—"
    var security: String = "—"
    var isConnected: Bool = false

    var signalQuality: Double {
        // RSSI typically ranges -90 dBm (poor) to -30 dBm (excellent)
        let clamped = min(max(Double(rssi), -95.0), -30.0)
        return (clamped + 95.0) / 65.0
    }

    var signalLabel: String {
        if !isConnected { return "Disconnected" }
        if rssi >= -50 { return "Excellent" }
        if rssi >= -65 { return "Good" }
        if rssi >= -75 { return "Fair" }
        return "Weak"
    }
}

struct NetworkInterfaceStats: Identifiable, Sendable {
    let id: String // BSD name, e.g. en0
    let displayName: String
    let kind: NetworkInterfaceKind
    var isUp: Bool = false
    var isRunning: Bool = false
    var ipv4Address: String?
    var ipv6Address: String?
    var macAddress: String?

    var downloadBytesPerSec: Double = 0
    var uploadBytesPerSec: Double = 0
    var peakDownloadBytesPerSec: Double = 0
    var peakUploadBytesPerSec: Double = 0
    var sessionBytesIn: UInt64 = 0
    var sessionBytesOut: UInt64 = 0
    var totalBytesIn: UInt64 = 0
    var totalBytesOut: UInt64 = 0
    var linkSpeedMbps: Double?
}

struct NetworkSnapshot: Sendable {
    var wifi: NetworkInterfaceStats?
    var ethernet: NetworkInterfaceStats?
    var otherInterfaces: [NetworkInterfaceStats] = []
    var wifiDetails: WiFiDetails = WiFiDetails()
    var combinedDownloadBps: Double = 0
    var combinedUploadBps: Double = 0
    var sessionTotalIn: UInt64 = 0
    var sessionTotalOut: UInt64 = 0
    var peakDownloadBps: Double = 0
    var peakUploadBps: Double = 0
    var primaryKind: NetworkInterfaceKind = .other
}

// MARK: - CPU Telemetry

struct CoreLoad: Identifiable, Sendable {
    let id: Int
    var usage: Double // 0..100
    var user: Double
    var system: Double
}

struct CPUSnapshot: Sendable {
    var modelName: String = "Processor"
    var architecture: String = "x86_64"
    var logicalCores: Int = 1
    var physicalCores: Int = 1
    var totalUsage: Double = 0
    var userUsage: Double = 0
    var systemUsage: Double = 0
    var idleUsage: Double = 100
    var coreLoads: [CoreLoad] = []
    var baseFrequencyGHz: Double = 0
    var maxFrequencyGHz: Double = 0
    var currentFrequencyGHz: Double = 0
    var frequencySource: String = "Nominal"
    var loadAverage1m: Double = 0
    var loadAverage5m: Double = 0
    var loadAverage15m: Double = 0
    var uptimeSeconds: TimeInterval = 0
}

// MARK: - Power & Thermal Telemetry

struct ThermalReading: Identifiable, Sendable {
    let id: String
    let label: String
    let valueCelsius: Double
    let category: String
}

struct FanReading: Identifiable, Sendable {
    let id: String
    let label: String
    let rpm: Int
    let maxRPM: Int
    var fraction: Double {
        maxRPM > 0 ? min(max(Double(rpm) / Double(maxRPM), 0), 1) : 0
    }
}

struct BatterySnapshot: Sendable {
    var isPresent: Bool = false
    var isCharging: Bool = false
    var isPluggedIn: Bool = true
    var chargePercent: Double = 0
    var healthPercent: Double = 100
    var cycleCount: Int = 0
    var voltageVolts: Double = 0
    var amperageAmps: Double = 0
    var powerWatts: Double = 0
    var timeRemainingMinutes: Int?
    var adapterWatts: Int?
    var temperatureCelsius: Double?
}

struct PowerSnapshot: Sendable {
    var totalWatts: Double = 0
    var cpuPackageWatts: Double?
    var gpuWatts: Double?
    var memoryWatts: Double?
    var systemOtherWatts: Double?
    var peakWatts: Double = 0
    var sessionEnergyWh: Double = 0
    var sourceLabel: String = "SMC"
    var isEstimated: Bool = false
    var battery: BatterySnapshot = BatterySnapshot()
    var temperatures: [ThermalReading] = []
    var fans: [FanReading] = []
    var usageSummary: PowerUsageSummary = PowerUsageSummary()
}

// MARK: - GPU Telemetry

struct GPUSnapshot: Sendable {
    var name: String = "Integrated / Discrete GPU"
    var utilizationPercent: Double?
    var vramUsedBytes: UInt64?
    var vramTotalBytes: UInt64?
    var temperatureCelsius: Double?
    var powerWatts: Double?
    var isAvailable: Bool = false
}

// MARK: - Memory Telemetry

enum MemoryPressureLevel: String, Sendable {
    case normal = "Normal"
    case warning = "Warning"
    case critical = "Critical"
}

struct MemorySnapshot: Sendable {
    var totalBytes: UInt64 = 0
    var appBytes: UInt64 = 0
    var wiredBytes: UInt64 = 0
    var compressedBytes: UInt64 = 0
    var cachedBytes: UInt64 = 0
    var freeBytes: UInt64 = 0
    var swapUsedBytes: UInt64 = 0
    var swapTotalBytes: UInt64 = 0
    var pressure: MemoryPressureLevel = .normal

    var usedBytes: UInt64 {
        appBytes + wiredBytes + compressedBytes
    }

    var usedFraction: Double {
        totalBytes > 0 ? min(max(Double(usedBytes) / Double(totalBytes), 0), 1) : 0
    }
}

// MARK: - Storage Telemetry

enum DiskHealthState: String, Sendable {
    case healthy = "Healthy"
    case warning = "Warning"
    case critical = "Critical"
    case unknown = "Unknown"
}

enum DiskThermalState: String, Sendable {
    case cool = "Cool"
    case normal = "Normal"
    case warm = "Warm"
    case hot = "Hot"
    case critical = "Critical"
    case unavailable = "N/A"
}

struct DiskIssue: Identifiable, Sendable, Hashable {
    let id: String
    let severity: DiskHealthState
    let title: String
    let detail: String
    let recommendation: String
}

struct PhysicalDiskInfo: Identifiable, Sendable {
    let id: String // BSD whole-disk name, e.g. "disk0"
    var name: String
    var model: String
    var protocolName: String // NVMe, SATA, USB, Thunderbolt, Virtual
    var mediumType: String   // SSD, HDD, Virtual
    var isSolidState: Bool?
    var isInternal: Bool = true
    var isVirtual: Bool = false
    var totalBytes: UInt64 = 0

    // Live throughput
    var readBytesPerSec: Double = 0
    var writeBytesPerSec: Double = 0
    var peakReadBytesPerSec: Double = 0
    var peakWriteBytesPerSec: Double = 0
    var readIOPS: Double = 0
    var writeIOPS: Double = 0
    var avgReadLatencyMs: Double = 0
    var avgWriteLatencyMs: Double = 0
    var sessionBytesRead: UInt64 = 0
    var sessionBytesWritten: UInt64 = 0

    // Error / reliability counters from IOBlockStorageDriver
    var readErrors: UInt64 = 0
    var writeErrors: UInt64 = 0
    var readRetries: UInt64 = 0
    var writeRetries: UInt64 = 0

    // SMART & Condition
    var smartStatus: String = "Checking…"
    var smartDetail: String?
    var powerOnHours: Int?
    var wearPercentage: Int?
    var badSectorCount: Int?
    var temperatureCelsius: Double?
    var thermalSource: String?

    var thermalState: DiskThermalState {
        guard let t = temperatureCelsius else { return .unavailable }
        if t >= 75 { return .critical }
        if t >= 65 { return .hot }
        if t >= 55 { return .warm }
        if t >= 45 { return .normal }
        return .cool
    }

    var issues: [DiskIssue] = []

    var healthState: DiskHealthState {
        if issues.contains(where: { $0.severity == .critical }) { return .critical }
        if issues.contains(where: { $0.severity == .warning }) { return .warning }
        if smartStatus.localizedCaseInsensitiveContains("fail") { return .critical }
        if smartStatus.localizedCaseInsensitiveContains("verified") || smartStatus.localizedCaseInsensitiveContains("ok") {
            return .healthy
        }
        return issues.isEmpty ? .healthy : .warning
    }
}

struct VolumeInfo: Identifiable, Sendable {
    let id: String // mount path
    let name: String
    let path: String
    let fileSystem: String
    let totalBytes: UInt64
    let availableBytes: UInt64
    let isRemovable: Bool
    let isSolidState: Bool?
    var diskID: String? // Backing physical BSD disk, e.g. "disk0"
    var isReadOnly: Bool = false

    var usedBytes: UInt64 {
        totalBytes > availableBytes ? totalBytes - availableBytes : 0
    }

    var usedFraction: Double {
        totalBytes > 0 ? min(max(Double(usedBytes) / Double(totalBytes), 0), 1) : 0
    }
}

struct DiskSnapshot: Sendable {
    var readBytesPerSec: Double = 0
    var writeBytesPerSec: Double = 0
    var peakReadBytesPerSec: Double = 0
    var peakWriteBytesPerSec: Double = 0
    var readIOPS: Double = 0
    var writeIOPS: Double = 0
    var sessionBytesRead: UInt64 = 0
    var sessionBytesWritten: UInt64 = 0
    var volumes: [VolumeInfo] = []
    var disks: [PhysicalDiskInfo] = []
    var activeDeviceCount: Int = 0

    var totalIssueCount: Int {
        disks.reduce(0) { $0 + $1.issues.count }
    }

    var worstHealthState: DiskHealthState {
        if disks.contains(where: { $0.healthState == .critical }) { return .critical }
        if disks.contains(where: { $0.healthState == .warning }) { return .warning }
        return .healthy
    }
}

// MARK: - Processes & Network App Monitoring

struct NetworkConnectionDetail: Identifiable, Sendable, Hashable {
    let id: String
    let proto: String
    let localEndpoint: String
    let remoteEndpoint: String
    let state: String
}

struct NetworkAppEntry: Identifiable, Sendable {
    let id: String // process key (e.g. "1234" or name)
    let pid: Int32
    let name: String
    let bundleIdentifier: String?
    let executablePath: String?
    let interfaceName: String
    let isBackground: Bool
    let isSystemDaemon: Bool

    var downloadBytesPerSec: Double = 0
    var uploadBytesPerSec: Double = 0
    var sessionBytesIn: UInt64 = 0
    var sessionBytesOut: UInt64 = 0
    var totalBytesIn: UInt64 = 0
    var totalBytesOut: UInt64 = 0
    var connectionCount: Int = 0
    var connections: [NetworkConnectionDetail] = []

    var totalSpeedBps: Double { downloadBytesPerSec + uploadBytesPerSec }
    var totalSessionBytes: UInt64 { sessionBytesIn + sessionBytesOut }
}

struct ProcessEntry: Identifiable, Sendable {
    let id: Int32
    let pid: Int32
    let name: String
    let memoryBytes: UInt64
    let cpuPercent: Double
    let isBackground: Bool
    let bundleIdentifier: String?
}

// MARK: - Connected Devices Telemetry

enum DeviceCategory: String, CaseIterable, Identifiable, Sendable {
    case bluetooth = "Bluetooth"
    case usb = "USB"
    case thunderbolt = "Thunderbolt"
    case display = "Displays"
    case audio = "Audio"
    case storage = "External Drives"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .bluetooth: return "wave.3.right"
        case .usb: return "cable.connector"
        case .thunderbolt: return "bolt.horizontal.fill"
        case .display: return "display"
        case .audio: return "speaker.wave.2.fill"
        case .storage: return "externaldrive.fill"
        }
    }
}

struct DeviceMetricPair: Identifiable, Sendable, Hashable {
    var id: String { label }
    let label: String
    let value: String
}

struct ConnectedDevice: Identifiable, Sendable {
    let id: String
    let name: String
    let category: DeviceCategory
    var subtitle: String
    var symbol: String
    var isConnected: Bool = true
    var isInternalOrHub: Bool = false

    // Common telemetry fields (populated when genuinely available from hardware/OS)
    var vendor: String?
    var connectionLabel: String?   // e.g. "USB 3.1 (10 Gbps)", "Thunderbolt 4 (40 Gbps)", "Bluetooth", "HDMI"
    var linkSpeedText: String?     // e.g. "10 Gbps", "40 Gb/s", "480 Mbps"
    var batteryPercent: Int?       // 0..100
    var batteryLeftPercent: Int?   // AirPods / earbuds left
    var batteryRightPercent: Int?  // AirPods / earbuds right
    var batteryCasePercent: Int?   // AirPods charging case
    var rssiDbm: Int?              // Bluetooth RSSI signal
    var powerDrawText: String?     // e.g. "500 mA (2.5 W)"
    var temperatureCelsius: Double?
    var serialNumber: String?
    var macAddress: String?
    var firmwareVersion: String?
    var vendorProductID: String?   // e.g. "05ac:024f"
    var linkedDiskID: String?      // maps external drive to DiskSnapshot.disks

    // Display-specific
    var resolutionText: String?
    var refreshRateHz: Double?

    // Audio-specific
    var sampleRateHz: Double?
    var inputChannels: Int?
    var outputChannels: Int?
    var volumePercent: Int?
    var isMuted: Bool?

    var extraDetails: [DeviceMetricPair] = []
}

struct DevicesSnapshot: Sendable {
    var devices: [ConnectedDevice] = []
    var lastDeepScan: Date?
    var isScanning: Bool = false

    var visibleDevices: [ConnectedDevice] {
        devices.filter { !$0.isInternalOrHub }
    }

    var bluetoothCount: Int { visibleDevices.filter { $0.category == .bluetooth }.count }
    var usbCount: Int { visibleDevices.filter { $0.category == .usb }.count }
    var thunderboltCount: Int { visibleDevices.filter { $0.category == .thunderbolt }.count }
    var displayCount: Int { visibleDevices.filter { $0.category == .display }.count }
    var audioCount: Int { visibleDevices.filter { $0.category == .audio }.count }
    var storageCount: Int { visibleDevices.filter { $0.category == .storage }.count }
    var lowBatteryDevices: [ConnectedDevice] {
        visibleDevices.filter {
            let main = $0.batteryPercent ?? 100
            let left = $0.batteryLeftPercent ?? 100
            let right = $0.batteryRightPercent ?? 100
            let c = $0.batteryCasePercent ?? 100
            return min(main, left, right, c) <= 20
        }
    }
}

// MARK: - Sensor Diagnostics

struct SensorStatus: Identifiable, Sendable {
    let id: String
    let name: String
    let detail: String
    let isHealthy: Bool
}

// MARK: - Root Snapshot

struct TelemetrySnapshot: Sendable {
    var timestamp: Date = .now
    var network: NetworkSnapshot = NetworkSnapshot()
    var cpu: CPUSnapshot = CPUSnapshot()
    var power: PowerSnapshot = PowerSnapshot()
    var gpu: GPUSnapshot = GPUSnapshot()
    var memory: MemorySnapshot = MemorySnapshot()
    var disk: DiskSnapshot = DiskSnapshot()
    var networkApps: [NetworkAppEntry] = []
    var networkAppsSource: String = "nettop"
    var networkAppsMessage: String?
    var topMemoryProcesses: [ProcessEntry] = []
    var devices: DevicesSnapshot = DevicesSnapshot()
    var sensorStatuses: [SensorStatus] = []
}
