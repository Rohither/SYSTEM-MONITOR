import Foundation
import IOKit
import IOKit.ps

final class PowerAndGPUCollector: @unchecked Sendable {
    private let smc: AppleSMCClient
    private var peakWatts: Double = 0
    private var sessionEnergyWh: Double = 0
    private var lastSampleDate: Date?

    init(smc: AppleSMCClient) {
        self.smc = smc
    }

    func sample(cpuUsage: Double, gpuUsageHint: Double?) -> (PowerSnapshot, GPUSnapshot) {
        let now = Date()
        let dtHours = lastSampleDate.map { max(0, now.timeIntervalSince($0)) / 3600.0 } ?? 0
        lastSampleDate = now

        var power = PowerSnapshot()
        let gpu = sampleGPU()

        // 1. Try reading SMC real power rails (Intel Mac + supported Apple Silicon keys)
        let smcTotal = smc.readFirstValid(keys: ["PSTR", "PDTR", "PSYS", "PPBR"], validRange: 1.0...900.0)
        let smcCPU = smc.readFirstValid(keys: ["PCPC", "PC0R", "PC0C", "PCPT", "PCPR"], validRange: 0.2...450.0)
        let smcGPU = smc.readFirstValid(keys: ["PCPG", "PG0R", "PG0C", "PGTR"], validRange: 0.2...450.0)
        let smcRAM = smc.readFirstValid(keys: ["PM0R", "PMTR", "PC0M"], validRange: 0.1...120.0)

        // 2. Battery / Power Adapter via IOKit
        let battery = sampleBattery()
        power.battery = battery

        // 3. Determine best Total System Power reading
        if let smcTotal {
            power.totalWatts = smcTotal
            power.cpuPackageWatts = smcCPU
            power.gpuWatts = smcGPU
            power.memoryWatts = smcRAM
            let subtotal = (smcCPU ?? 0) + (smcGPU ?? 0) + (smcRAM ?? 0)
            power.systemOtherWatts = subtotal > 0 ? max(0, smcTotal - subtotal) : nil
            power.sourceLabel = "SMC Live"
            power.isEstimated = false
        } else if battery.isPresent && !battery.isPluggedIn && battery.powerWatts > 0.5 {
            power.totalWatts = battery.powerWatts
            power.cpuPackageWatts = smcCPU
            power.gpuWatts = smcGPU
            power.memoryWatts = smcRAM
            power.sourceLabel = "Battery Live"
            power.isEstimated = false
        } else if let cpuW = smcCPU {
            let gpuW = smcGPU ?? (gpu.utilizationPercent.map { 6.0 + ($0 / 100.0) * 38.0 } ?? 8.0)
            let memW = smcRAM ?? 5.5
            let boardW = 14.0
            power.totalWatts = cpuW + gpuW + memW + boardW
            power.cpuPackageWatts = cpuW
            power.gpuWatts = smcGPU ?? gpuW
            power.memoryWatts = memW
            power.systemOtherWatts = boardW
            power.sourceLabel = "SMC + Est."
            power.isEstimated = true
        } else {
            // Transparent load-based power estimate (e.g., when SMC power keys are unavailable on VM/desktop)
            let load = min(max(cpuUsage / 100.0, 0), 1)
            let gpuLoad = min(max((gpu.utilizationPercent ?? gpuUsageHint ?? 8) / 100.0, 0), 1)
            let cpuW = 11.0 + pow(load, 0.85) * 92.0
            let gpuW = 7.0 + gpuLoad * 42.0
            let memW = 6.2
            let otherW = battery.isPresent ? 7.5 : 16.0
            power.cpuPackageWatts = cpuW
            power.gpuWatts = gpuW
            power.memoryWatts = memW
            power.systemOtherWatts = otherW
            power.totalWatts = cpuW + gpuW + memW + otherW
            power.sourceLabel = "Est. Model"
            power.isEstimated = true
        }

        peakWatts = max(peakWatts, power.totalWatts)
        power.peakWatts = peakWatts
        sessionEnergyWh += power.totalWatts * dtHours
        power.sessionEnergyWh = sessionEnergyWh

        // 4. Thermal Sensors via SMC
        power.temperatures = sampleTemperatures()

        // 5. Fan RPMs via SMC
        power.fans = sampleFans()

        var updatedGPU = gpu
        if updatedGPU.powerWatts == nil {
            updatedGPU.powerWatts = power.gpuWatts
        }
        if updatedGPU.temperatureCelsius == nil {
            updatedGPU.temperatureCelsius = power.temperatures.first { $0.category == "GPU" }?.valueCelsius
        }

        return (power, updatedGPU)
    }

    private func sampleBattery() -> BatterySnapshot {
        var b = BatterySnapshot()
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else {
            b.isPresent = false
            b.isPluggedIn = true
            return b
        }
        defer { IOObjectRelease(service) }

        var propsRef: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = propsRef?.takeRetainedValue() as? [String: Any] else {
            return b
        }

        let installed = (dict["BatteryInstalled"] as? Bool) ?? true
        b.isPresent = installed
        guard installed else {
            b.isPluggedIn = true
            return b
        }

        b.isPluggedIn = (dict["ExternalConnected"] as? Bool) ?? false
        b.isCharging = (dict["IsCharging"] as? Bool) ?? false
        b.cycleCount = (dict["CycleCount"] as? Int) ?? 0

        let currentCap = (dict["CurrentCapacity"] as? Double) ?? 0
        let maxCap = (dict["MaxCapacity"] as? Double) ?? 100
        let designCap = (dict["DesignCapacity"] as? Double) ?? maxCap
        b.chargePercent = maxCap > 0 ? min(max((currentCap / maxCap) * 100.0, 0), 100) : 0
        b.healthPercent = designCap > 0 ? min(max((maxCap / designCap) * 100.0, 0), 120) : 100

        let voltageMv = (dict["Voltage"] as? Double) ?? 0
        let amperageMa = (dict["InstantAmperage"] as? NSNumber)?.doubleValue
            ?? (dict["Amperage"] as? NSNumber)?.doubleValue
            ?? 0
        b.voltageVolts = voltageMv / 1000.0
        b.amperageAmps = amperageMa / 1000.0
        b.powerWatts = abs(b.voltageVolts * b.amperageAmps)

        if let tempRaw = dict["Temperature"] as? Double, tempRaw > 0 {
            b.temperatureCelsius = tempRaw / 100.0
        }
        if let adapter = dict["AdapterDetails"] as? [String: Any],
           let watts = adapter["Watts"] as? Int {
            b.adapterWatts = watts
        }
        if let timeRem = dict["TimeRemaining"] as? Int, timeRem > 0, timeRem < 6000 {
            b.timeRemainingMinutes = timeRem
        }
        return b
    }

    private func sampleTemperatures() -> [ThermalReading] {
        let candidates: [(key: String, label: String, category: String)] = [
            ("TC0P", "CPU Proximity", "CPU"),
            ("TC0D", "CPU Die", "CPU"),
            ("TC0F", "CPU Core Peak", "CPU"),
            ("TCXC", "CPU Package", "CPU"),
            ("Tp09", "CPU P-Core", "CPU"),
            ("TG0P", "GPU Proximity", "GPU"),
            ("TG0D", "GPU Die", "GPU"),
            ("Tm0P", "Memory", "Memory"),
            ("TH0x", "NVMe / SSD", "Storage"),
            ("TH0P", "Storage Bay", "Storage"),
            ("TA0P", "Ambient Air", "System"),
            ("TW0P", "Wi-Fi Module", "System")
        ]
        var readings: [ThermalReading] = []
        var seenLabels = Set<String>()
        for c in candidates {
            if let value = smc.readDouble(key: c.key), value >= 10.0 && value <= 125.0 {
                if !seenLabels.contains(c.label) {
                    seenLabels.insert(c.label)
                    readings.append(ThermalReading(id: c.key, label: c.label, valueCelsius: value, category: c.category))
                }
            }
        }
        return readings
    }

    private func sampleFans() -> [FanReading] {
        guard let countVal = smc.readDouble(key: "FNum") else { return [] }
        let count = min(max(Int(countVal.rounded()), 0), 6)
        var fans: [FanReading] = []
        for i in 0..<count {
            let acKey = "F\(i)Ac"
            let mxKey = "F\(i)Mx"
            if let rpm = smc.readDouble(key: acKey), rpm >= 0 && rpm < 12_000 {
                let maxRPM = Int(smc.readDouble(key: mxKey) ?? 5500)
                fans.append(FanReading(
                    id: acKey,
                    label: count == 1 ? "System Fan" : "Fan \(i + 1)",
                    rpm: Int(rpm.rounded()),
                    maxRPM: max(maxRPM, 1000)
                ))
            }
        }
        return fans
    }

    private func sampleGPU() -> GPUSnapshot {
        var gpu = GPUSnapshot()
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else {
            return gpu
        }
        defer { IOObjectRelease(iterator) }

        var bestUtil: Double?
        var bestVRAMUsed: UInt64?
        var bestVRAMTotal: UInt64?
        var bestName: String?

        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var propsRef: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dict = propsRef?.takeRetainedValue() as? [String: Any] else { continue }

            let model = (dict["model"] as? String)
                ?? (dict["MetalPluginName"] as? String)
                ?? (dict["IOClass"] as? String)

            if let perf = dict["PerformanceStatistics"] as? [String: Any] {
                let util = (perf["Device Utilization %"] as? NSNumber)?.doubleValue
                    ?? (perf["GPU Activity(%)"] as? NSNumber)?.doubleValue
                    ?? (perf["Renderer Utilization %"] as? NSNumber)?.doubleValue
                let used = (perf["vramUsedBytes"] as? NSNumber)?.uint64Value
                    ?? (perf["In use system memory"] as? NSNumber)?.uint64Value
                let total = (perf["vramTotalBytes"] as? NSNumber)?.uint64Value
                    ?? (perf["Alloc system memory"] as? NSNumber)?.uint64Value

                if util != nil || used != nil {
                    bestUtil = max(bestUtil ?? 0, util ?? 0)
                    if let used, used > (bestVRAMUsed ?? 0) {
                        bestVRAMUsed = used
                        bestVRAMTotal = total
                    }
                    if let model, !model.isEmpty {
                        bestName = model
                    }
                }
            }
        }

        if let bestUtil {
            gpu.utilizationPercent = min(max(bestUtil, 0), 100)
            gpu.isAvailable = true
        }
        gpu.vramUsedBytes = bestVRAMUsed
        gpu.vramTotalBytes = bestVRAMTotal
        if let bestName {
            gpu.name = bestName
        } else if let fallback = findPCIGPUName() {
            gpu.name = fallback
        }
        return gpu
    }

    private func findPCIGPUName() -> String? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOPCIDevice"), &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var propsRef: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dict = propsRef?.takeRetainedValue() as? [String: Any],
                  let classCode = dict["class-code"] as? Data, classCode.count >= 3,
                  classCode[2] == 0x03 else { continue }
            if let modelData = dict["model"] as? Data {
                let s = String(decoding: modelData.prefix { $0 != 0 }, as: UTF8.self)
                if !s.isEmpty { return s }
            }
        }
        return nil
    }
}
