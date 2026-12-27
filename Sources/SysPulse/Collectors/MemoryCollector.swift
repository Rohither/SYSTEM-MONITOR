import Foundation
import Darwin
import AppKit

final class MemoryCollector: @unchecked Sendable {
    private let totalPhysicalBytes: UInt64
    private let pageSize: UInt64
    private var previousCPUTime: [Int32: UInt64] = [:]
    private var previousSampleDate: Date?

    init() {
        var memSize: UInt64 = 0
        var size = MemoryLayout<UInt64>.stride
        if sysctlbyname("hw.memsize", &memSize, &size, nil, 0) == 0 {
            totalPhysicalBytes = memSize
        } else {
            totalPhysicalBytes = ProcessInfo.processInfo.physicalMemory
        }
        var pSize: vm_size_t = 4096
        host_page_size(mach_host_self(), &pSize)
        pageSize = UInt64(pSize)
    }

    func sample(includeProcesses: Bool = true) -> (MemorySnapshot, [ProcessEntry]) {
        var snap = MemorySnapshot()
        snap.totalBytes = totalPhysicalBytes

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }

        if kr == KERN_SUCCESS {
            let internalPages = UInt64(stats.internal_page_count)
            let purgeablePages = UInt64(stats.purgeable_count)
            let appPages = internalPages > purgeablePages ? internalPages - purgeablePages : internalPages
            let wiredPages = UInt64(stats.wire_count)
            let compressedPages = UInt64(stats.compressor_page_count)
            let externalPages = UInt64(stats.external_page_count)
            let freePages = UInt64(stats.free_count)

            snap.appBytes = appPages * pageSize
            snap.wiredBytes = wiredPages * pageSize
            snap.compressedBytes = compressedPages * pageSize
            snap.cachedBytes = (externalPages + purgeablePages) * pageSize
            snap.freeBytes = freePages * pageSize
        }

        // Swap usage
        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.stride
        if sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 {
            snap.swapTotalBytes = swap.xsu_total
            snap.swapUsedBytes = swap.xsu_used
        }

        // Pressure level
        var pressureRaw: Int32 = 1
        var pSize = MemoryLayout<Int32>.stride
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &pressureRaw, &pSize, nil, 0) == 0 {
            switch pressureRaw {
            case 2: snap.pressure = .warning
            case 4: snap.pressure = .critical
            default: snap.pressure = .normal
            }
        } else {
            let frac = snap.usedFraction
            if frac > 0.90 { snap.pressure = .critical }
            else if frac > 0.78 { snap.pressure = .warning }
            else { snap.pressure = .normal }
        }

        let procs = includeProcesses ? collectTopProcesses(limit: 14) : []
        return (snap, procs)
    }

    private func collectTopProcesses(limit: Int) -> [ProcessEntry] {
        let now = Date()
        let elapsedNs: Double
        if let prev = previousSampleDate {
            elapsedNs = max(0.2, now.timeIntervalSince(prev)) * 1_000_000_000.0
        } else {
            elapsedNs = 1_000_000_000.0
        }

        let pidCountGuess = proc_listallpids(nil, 0)
        guard pidCountGuess > 0 else { return [] }
        let capacity = Int(pidCountGuess) + 128
        var pids = [pid_t](repeating: 0, count: capacity)
        let bytesReturned = proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.stride))
        let count = Int(bytesReturned) / MemoryLayout<pid_t>.stride
        guard count > 0 else { return [] }

        let runningAppsByPID: [Int32: NSRunningApplication] = Dictionary(
            uniqueKeysWithValues: NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0) }
        )

        var newTimes: [Int32: UInt64] = [:]
        newTimes.reserveCapacity(count)
        var entries: [ProcessEntry] = []
        entries.reserveCapacity(min(count, 256))

        for i in 0..<count {
            let pid = pids[i]
            if pid <= 0 { continue }

            var taskInfo = proc_taskinfo()
            let taskSize = Int32(MemoryLayout<proc_taskinfo>.stride)
            let res = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &taskInfo, taskSize)
            guard res == taskSize else { continue }

            let memBytes = taskInfo.pti_resident_size
            let totalCpuTime = taskInfo.pti_total_user &+ taskInfo.pti_total_system
            newTimes[pid] = totalCpuTime

            var cpuPct: Double = 0
            if let prevTime = previousCPUTime[pid], totalCpuTime >= prevTime, previousSampleDate != nil {
                cpuPct = Double(totalCpuTime - prevTime) / elapsedNs * 100.0
            }

            let app = runningAppsByPID[pid]
            let procName: String
            if let localized = app?.localizedName, !localized.isEmpty {
                procName = localized
            } else {
                var pathBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN))
                if proc_name(pid, &pathBuf, UInt32(MAXPATHLEN)) > 0 {
                    procName = String(decoding: pathBuf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                } else {
                    procName = "PID \(pid)"
                }
            }

            let isBackground = (app == nil) || (app?.activationPolicy != .regular)
            entries.append(ProcessEntry(
                id: pid,
                pid: pid,
                name: procName,
                memoryBytes: memBytes,
                cpuPercent: min(max(cpuPct, 0), Double(ProcessInfo.processInfo.processorCount) * 100.0),
                isBackground: isBackground,
                bundleIdentifier: app?.bundleIdentifier
            ))
        }

        previousCPUTime = newTimes
        previousSampleDate = now

        return Array(entries.sorted { $0.memoryBytes > $1.memoryBytes }.prefix(limit))
    }
}
