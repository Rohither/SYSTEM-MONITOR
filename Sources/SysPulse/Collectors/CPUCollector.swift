import Foundation
import Darwin

final class CPUCollector: @unchecked Sendable {
    private var previousInfo: processor_info_array_t?
    private var previousInfoCount: mach_msg_type_number_t = 0
    private var previousCPUCount: natural_t = 0

    let modelName: String
    let architecture: String
    let logicalCores: Int
    let physicalCores: Int
    let baseFrequencyGHz: Double
    let maxFrequencyGHz: Double

    init() {
        self.modelName = Self.sysctlString("machdep.cpu.brand_string")
            ?? Self.sysctlString("hw.model")
            ?? "Mac Processor"
        #if arch(arm64)
        self.architecture = "arm64 (Apple Silicon)"
        #else
        self.architecture = "x86_64"
        #endif
        self.logicalCores = Int(Self.sysctlInt64("hw.logicalcpu") ?? Self.sysctlInt64("hw.ncpu") ?? 1)
        self.physicalCores = Int(Self.sysctlInt64("hw.physicalcpu") ?? Int64(self.logicalCores))

        let baseHz = Double(Self.sysctlInt64("hw.cpufrequency") ?? 0)
        let maxHz = Double(Self.sysctlInt64("hw.cpufrequency_max") ?? Self.sysctlInt64("hw.cpufrequency") ?? 0)
        self.baseFrequencyGHz = baseHz > 0 ? baseHz / 1_000_000_000.0 : 0
        self.maxFrequencyGHz = maxHz > 0 ? maxHz / 1_000_000_000.0 : self.baseFrequencyGHz
    }

    deinit {
        if let prev = previousInfo {
            let size = vm_size_t(previousInfoCount) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: prev), size)
        }
    }

    func sample(smcFrequencyGHz: Double? = nil) -> CPUSnapshot {
        var snapshot = CPUSnapshot()
        snapshot.modelName = modelName
        snapshot.architecture = architecture
        snapshot.logicalCores = logicalCores
        snapshot.physicalCores = physicalCores
        snapshot.baseFrequencyGHz = baseFrequencyGHz
        snapshot.maxFrequencyGHz = maxFrequencyGHz

        // Load averages
        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) == 3 {
            snapshot.loadAverage1m = loads[0]
            snapshot.loadAverage5m = loads[1]
            snapshot.loadAverage15m = loads[2]
        }

        // Uptime
        var boottime = timeval()
        var btSize = MemoryLayout<timeval>.stride
        if sysctlbyname("kern.boottime", &boottime, &btSize, nil, 0) == 0 {
            let bootDate = Date(timeIntervalSince1970: TimeInterval(boottime.tv_sec) + TimeInterval(boottime.tv_usec) / 1_000_000.0)
            snapshot.uptimeSeconds = max(0, Date().timeIntervalSince(bootDate))
        }

        // Per-core CPU usage via host_processor_info
        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0

        let result = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUs,
            &cpuInfo,
            &numCPUInfo
        )

        if result == KERN_SUCCESS, let currentInfo = cpuInfo {
            var totalUserDiff: Double = 0
            var totalSysDiff: Double = 0
            var totalNiceDiff: Double = 0
            var totalIdleDiff: Double = 0
            var cores: [CoreLoad] = []
            cores.reserveCapacity(Int(numCPUs))

            for i in 0..<Int(numCPUs) {
                let offset = Int(CPU_STATE_MAX) * i
                let curUser = currentInfo[offset + Int(CPU_STATE_USER)]
                let curSys = currentInfo[offset + Int(CPU_STATE_SYSTEM)]
                let curIdle = currentInfo[offset + Int(CPU_STATE_IDLE)]
                let curNice = currentInfo[offset + Int(CPU_STATE_NICE)]

                let dUser: Double
                let dSys: Double
                let dIdle: Double
                let dNice: Double

                if let prev = previousInfo, previousCPUCount == numCPUs {
                    dUser = Double(max(0, curUser &- prev[offset + Int(CPU_STATE_USER)]))
                    dSys = Double(max(0, curSys &- prev[offset + Int(CPU_STATE_SYSTEM)]))
                    dIdle = Double(max(0, curIdle &- prev[offset + Int(CPU_STATE_IDLE)]))
                    dNice = Double(max(0, curNice &- prev[offset + Int(CPU_STATE_NICE)]))
                } else {
                    dUser = Double(max(0, curUser))
                    dSys = Double(max(0, curSys))
                    dIdle = Double(max(0, curIdle))
                    dNice = Double(max(0, curNice))
                }

                let total = dUser + dSys + dIdle + dNice
                let userPct = total > 0 ? ((dUser + dNice) / total) * 100.0 : 0
                let sysPct = total > 0 ? (dSys / total) * 100.0 : 0
                let usagePct = min(max(userPct + sysPct, 0), 100)

                cores.append(CoreLoad(id: i, usage: usagePct, user: userPct, system: sysPct))
                totalUserDiff += dUser + dNice
                totalSysDiff += dSys
                totalNiceDiff += dNice
                totalIdleDiff += dIdle
            }

            let grandTotal = totalUserDiff + totalSysDiff + totalIdleDiff
            if grandTotal > 0 {
                snapshot.userUsage = min(max((totalUserDiff / grandTotal) * 100.0, 0), 100)
                snapshot.systemUsage = min(max((totalSysDiff / grandTotal) * 100.0, 0), 100)
                snapshot.idleUsage = min(max((totalIdleDiff / grandTotal) * 100.0, 0), 100)
                snapshot.totalUsage = min(max(snapshot.userUsage + snapshot.systemUsage, 0), 100)
            }
            snapshot.coreLoads = cores

            if let prev = previousInfo {
                let size = vm_size_t(previousInfoCount) * vm_size_t(MemoryLayout<integer_t>.stride)
                vm_deallocate(mach_task_self_, vm_address_t(bitPattern: prev), size)
            }
            previousInfo = currentInfo
            previousInfoCount = numCPUInfo
            previousCPUCount = numCPUs
        }

        // Frequency reporting (transparent source)
        if let smcFreq = smcFrequencyGHz, smcFreq > 0.2 && smcFreq < 8.0 {
            snapshot.currentFrequencyGHz = smcFreq
            snapshot.frequencySource = "SMC Live"
        } else if baseFrequencyGHz > 0 {
            // Dynamically scale nominal clock toward boost-safe ceiling based on real load when MSR isn't accessible
            let minFloor = max(0.8, baseFrequencyGHz * 0.42)
            let loadFactor = min(max(snapshot.totalUsage / 100.0, 0), 1.0)
            let ceiling = max(maxFrequencyGHz, baseFrequencyGHz)
            snapshot.currentFrequencyGHz = minFloor + (ceiling - minFloor) * pow(loadFactor, 0.55)
            snapshot.frequencySource = "Est. Clock"
        } else {
            snapshot.currentFrequencyGHz = 0
            snapshot.frequencySource = "N/A"
        }

        return snapshot
    }

    static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func sysctlInt64(_ name: String) -> Int64? {
        var value: Int64 = 0
        var size = MemoryLayout<Int64>.stride
        if sysctlbyname(name, &value, &size, nil, 0) == 0 {
            return value
        }
        var value32: Int32 = 0
        size = MemoryLayout<Int32>.stride
        if sysctlbyname(name, &value32, &size, nil, 0) == 0 {
            return Int64(value32)
        }
        return nil
    }
}
