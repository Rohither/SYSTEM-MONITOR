import Foundation
import SwiftUI
import Combine

@MainActor
final class TelemetryStore: ObservableObject {
    // MARK: - Navigation & UI State
    @Published var selectedSection: NavigationSection = .overview
    @Published var speedUnit: SpeedUnit = .auto
    @Published var backdropTheme: BackdropTheme = .aurora
    @Published var appearanceMode: AppearanceMode = .dark
    @Published var refreshRate: RefreshRate = .normal {
        didSet { restartTimer() }
    }
    @Published var isPaused: Bool = false

    // Menu bar toggles
    @Published var showSpeedInMenuBar: Bool = true
    @Published var showCPUInMenuBar: Bool = true
    @Published var showPowerInMenuBar: Bool = true
    @Published var showRAMInMenuBar: Bool = false

    // MARK: - Live Snapshot & Rolling History
    @Published var snapshot: TelemetrySnapshot = TelemetrySnapshot()
    let speedTest = SpeedTestService()
    @Published var billingStartDay: Int = 1 {
        didSet {
            let clamped = min(max(billingStartDay, 1), 28)
            if clamped != billingStartDay {
                billingStartDay = clamped
                return
            }
            powerUsageTracker.setBillingStartDay(clamped)
            // Immediately refresh summary for instant UI update
            let summary = powerUsageTracker.record(
                liveWatts: snapshot.power.totalWatts,
                uptimeSeconds: snapshot.cpu.uptimeSeconds
            )
            snapshot.power.usageSummary = summary
        }
    }

    let maxHistoryPoints = 60
    @Published var wifiHistory: [TimeSeriesSample] = []       // primary: down B/s, secondary: up B/s
    @Published var ethernetHistory: [TimeSeriesSample] = []   // primary: down B/s, secondary: up B/s
    @Published var combinedNetHistory: [TimeSeriesSample] = [] // primary: down B/s, secondary: up B/s
    @Published var cpuHistory: [TimeSeriesSample] = []        // primary: total %, secondary: system %
    @Published var powerHistory: [TimeSeriesSample] = []      // primary: total W, secondary: cpu W
    @Published var diskHistory: [TimeSeriesSample] = []       // primary: read B/s, secondary: write B/s
    @Published var diskHistoryByID: [String: [TimeSeriesSample]] = [:] // per-disk read/write history
    @Published var memoryHistory: [TimeSeriesSample] = []     // primary: used %, secondary: compressed %

    // MARK: - Collectors (off-main-thread work)
    private let smc = AppleSMCClient()
    private let cpuCollector = CPUCollector()
    private let memoryCollector = MemoryCollector()
    private let diskCollector = DiskCollector()
    private let networkCollector = NetworkCollector()
    private let networkAppsCollector = NetworkAppsCollector()
    private let devicesCollector = DevicesCollector()
    private let powerUsageTracker = PowerUsageTracker()
    private let powerGPUCollector: PowerAndGPUCollector

    private let samplingQueue = DispatchQueue(label: "com.syspulse.sampling", qos: .userInteractive)
    private var timer: Timer?
    private var tickCount: Int = 0
    private var isSampling = false

    // App Icon cache (main actor)
    private var iconCache: [String: NSImage] = [:]
    private var cancellables = Set<AnyCancellable>()

    init() {
        self.powerGPUCollector = PowerAndGPUCollector(smc: smc)
        self.billingStartDay = powerUsageTracker.billingStartDay
        // Forward nested SpeedTestService updates so all SwiftUI views stay live on macOS 13+
        speedTest.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
        // Seed initial sample immediately so UI never opens blank
        performSample()
        restartTimer()
    }

    func resetPowerHistory() {
        powerUsageTracker.resetHistory()
        let summary = powerUsageTracker.record(
            liveWatts: snapshot.power.totalWatts,
            uptimeSeconds: snapshot.cpu.uptimeSeconds
        )
        snapshot.power.usageSummary = summary
    }

    func shutdown() {
        timer?.invalidate()
        timer = nil
        speedTest.cancel()
        powerUsageTracker.flush()
        networkAppsCollector.stop()
    }

    func togglePause() {
        isPaused.toggle()
    }

    func refreshDevices() {
        devicesCollector.requestDeepRefresh()
        performSample()
    }

    func restartTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: refreshRate.rawValue, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isPaused else { return }
                self.performSample()
            }
        }
        if let timer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    func icon(for pid: Int32, bundleID: String?) -> NSImage {
        let key = bundleID ?? "pid-\(pid)"
        if let cached = iconCache[key] {
            return cached
        }
        let img: NSImage
        if pid > 0, let running = NSRunningApplication(processIdentifier: pid), let icon = running.icon {
            img = icon
        } else if let bundleID,
                  let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            img = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            img = NSImage(systemSymbolName: "gearshape.2.fill", accessibilityDescription: nil) ?? NSImage()
        }
        iconCache[key] = img
        return img
    }

    private func performSample() {
        guard !isSampling else { return }
        isSampling = true
        tickCount += 1
        let includeSlow = (tickCount % 3 == 1) // refresh volumes & process list every 3 ticks

        let cpuCol = cpuCollector
        let memCol = memoryCollector
        let diskCol = diskCollector
        let netCol = networkCollector
        let netAppsCol = networkAppsCollector
        let devicesCol = devicesCollector
        let pwrGPUCol = powerGPUCollector
        let pwrTracker = powerUsageTracker
        let smcRef = smc
        let smcConnected = smc.isConnected
        let prevVolumes = snapshot.disk.volumes
        let prevProcs = snapshot.topMemoryProcesses

        samplingQueue.async { [weak self] in
            let netSnap = netCol.sample()
            let cpuSnap = cpuCol.sample(smcFrequencyGHz: nil)
            var (powerSnap, gpuSnap) = pwrGPUCol.sample(cpuUsage: cpuSnap.totalUsage, gpuUsageHint: nil)
            powerSnap.usageSummary = pwrTracker.record(
                liveWatts: powerSnap.totalWatts,
                uptimeSeconds: cpuSnap.uptimeSeconds
            )
            let (memSnap, procs) = memCol.sample(includeProcesses: includeSlow)
            var diskSnap = diskCol.sample(includeVolumes: includeSlow, smc: smcRef)
            if !includeSlow && !prevVolumes.isEmpty {
                diskSnap.volumes = prevVolumes
            }
            let (apps, appsSource, appsMsg) = netAppsCol.snapshot()
            let devicesSnap = devicesCol.sample(disks: diskSnap.disks)

            let statuses: [SensorStatus] = [
                SensorStatus(id: "net", name: "Interface Counters (getifaddrs)", detail: "Wi-Fi & Ethernet live RX/TX", isHealthy: netSnap.wifi != nil || netSnap.ethernet != nil),
                SensorStatus(id: "wifi", name: "CoreWLAN Radio Telemetry", detail: netSnap.wifiDetails.isConnected ? "Signal \(netSnap.wifiDetails.rssi) dBm • \(netSnap.wifiDetails.band)" : "No active Wi-Fi link", isHealthy: netSnap.wifiDetails.isConnected),
                SensorStatus(id: "cpu", name: "Mach Processor Info", detail: "\(cpuSnap.logicalCores) logical cores", isHealthy: !cpuSnap.coreLoads.isEmpty),
                SensorStatus(id: "smc", name: "AppleSMC Sensor Bus", detail: smcConnected ? "\(powerSnap.sourceLabel) • \(powerSnap.temperatures.count) temp, \(powerSnap.fans.count) fan" : "Unavailable (using model fallback)", isHealthy: smcConnected),
                SensorStatus(id: "gpu", name: "IOAccelerator GPU Metrics", detail: gpuSnap.isAvailable ? gpuSnap.name : "PCI GPU detected (no util counter)", isHealthy: gpuSnap.isAvailable),
                SensorStatus(id: "mem", name: "Mach VM Statistics", detail: ByteFormatter.bytes(memSnap.totalBytes) + " total RAM", isHealthy: memSnap.totalBytes > 0),
                SensorStatus(id: "disk", name: "IOBlockStorageDriver", detail: "\(diskSnap.activeDeviceCount) storage drivers", isHealthy: diskSnap.activeDeviceCount > 0),
                SensorStatus(id: "dev", name: "Connected Devices (IOKit / CoreAudio)", detail: "\(devicesSnap.visibleDevices.count) devices detected", isHealthy: true),
                SensorStatus(id: "apps", name: "Per-App Traffic (\(appsSource))", detail: appsMsg ?? "\(apps.count) processes tracked", isHealthy: appsSource == "nettop" || !apps.isEmpty)
            ]

            let full = TelemetrySnapshot(
                timestamp: .now,
                network: netSnap,
                cpu: cpuSnap,
                power: powerSnap,
                gpu: gpuSnap,
                memory: memSnap,
                disk: diskSnap,
                networkApps: apps,
                networkAppsSource: appsSource,
                networkAppsMessage: appsMsg,
                topMemoryProcesses: includeSlow ? procs : prevProcs,
                devices: devicesSnap,
                sensorStatuses: statuses
            )

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.snapshot = full
                self.appendHistory(full)
                self.isSampling = false
            }
        }
    }

    private func appendHistory(_ s: TelemetrySnapshot) {
        let t = s.timestamp
        append(&wifiHistory, TimeSeriesSample(
            timestamp: t,
            primary: s.network.wifi?.downloadBytesPerSec ?? 0,
            secondary: s.network.wifi?.uploadBytesPerSec ?? 0
        ))
        append(&ethernetHistory, TimeSeriesSample(
            timestamp: t,
            primary: s.network.ethernet?.downloadBytesPerSec ?? 0,
            secondary: s.network.ethernet?.uploadBytesPerSec ?? 0
        ))
        append(&combinedNetHistory, TimeSeriesSample(
            timestamp: t,
            primary: s.network.combinedDownloadBps,
            secondary: s.network.combinedUploadBps
        ))
        append(&cpuHistory, TimeSeriesSample(
            timestamp: t,
            primary: s.cpu.totalUsage,
            secondary: s.cpu.systemUsage
        ))
        append(&powerHistory, TimeSeriesSample(
            timestamp: t,
            primary: s.power.totalWatts,
            secondary: s.power.cpuPackageWatts ?? 0
        ))
        append(&diskHistory, TimeSeriesSample(
            timestamp: t,
            primary: s.disk.readBytesPerSec,
            secondary: s.disk.writeBytesPerSec
        ))
        for d in s.disk.disks {
            var arr = diskHistoryByID[d.id] ?? []
            append(&arr, TimeSeriesSample(
                timestamp: t,
                primary: d.readBytesPerSec,
                secondary: d.writeBytesPerSec
            ))
            diskHistoryByID[d.id] = arr
        }
        let memTotal = Double(max(1, s.memory.totalBytes))
        append(&memoryHistory, TimeSeriesSample(
            timestamp: t,
            primary: s.memory.usedFraction * 100.0,
            secondary: (Double(s.memory.compressedBytes) / memTotal) * 100.0
        ))
    }

    private func append(_ buffer: inout [TimeSeriesSample], _ sample: TimeSeriesSample) {
        buffer.append(sample)
        if buffer.count > maxHistoryPoints {
            buffer.removeFirst(buffer.count - maxHistoryPoints)
        }
    }
}
