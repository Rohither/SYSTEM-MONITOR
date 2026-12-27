import Foundation
import IOKit
import Darwin

final class DiskCollector: @unchecked Sendable {
    private struct DiskCounters {
        var readBytes: UInt64
        var writeBytes: UInt64
        var readOps: UInt64
        var writeOps: UInt64
        var readTimeNs: UInt64
        var writeTimeNs: UInt64
        var readErrors: UInt64
        var writeErrors: UInt64
        var readRetries: UInt64
        var writeRetries: UInt64
    }

    private struct DiskEnrichment {
        var smartStatus: String = "Not Supported"
        var smartDetail: String?
        var model: String?
        var protocolName: String?
        var mediumType: String?
        var isSolidState: Bool?
        var isInternal: Bool?
        var temperatureCelsius: Double?
        var thermalSource: String?
        var powerOnHours: Int?
        var wearPercentage: Int?
        var badSectorCount: Int?
    }

    private struct DiskMeta {
        let id: String
        let model: String
        let protocolName: String
        let mediumType: String
        let isSolidState: Bool?
        let isInternal: Bool
        let isVirtual: Bool
        let totalBytes: UInt64
    }

    private let lock = NSLock()
    private let metadataQueue = DispatchQueue(label: "com.syspulse.diskmeta", qos: .utility)

    private var prevDiskCounters: [String: DiskCounters] = [:]
    private var sessionDiskRead: [String: UInt64] = [:]
    private var sessionDiskWrite: [String: UInt64] = [:]
    private var peakDiskRead: [String: Double] = [:]
    private var peakDiskWrite: [String: Double] = [:]
    private var globalPeakRead: Double = 0
    private var globalPeakWrite: Double = 0

    private var lastSampleDate: Date?
    private var hasBaseline: Bool = false

    private var enrichmentByDisk: [String: DiskEnrichment] = [:]
    private var volumeToPhysicalDisk: [String: String] = [:]
    private var lastEnrichmentDate: Date = .distantPast
    private var enrichmentInFlight = false

    private var cachedVolumes: [VolumeInfo] = []

    func sample(includeVolumes: Bool = true, smc: AppleSMCClient? = nil) -> DiskSnapshot {
        var snap = DiskSnapshot()
        let now = Date()

        var rawDisks: [(meta: DiskMeta, counters: DiskCounters, smartProp: String?)] = []

        var iterator: io_iterator_t = 0
        let kr = IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IOBlockStorageDriver"),
            &iterator
        )
        if kr == KERN_SUCCESS {
            defer { IOObjectRelease(iterator) }
            var fallbackIndex = 0
            while case let service = IOIteratorNext(iterator), service != 0 {
                defer { IOObjectRelease(service) }
                var propsRef: Unmanaged<CFMutableDictionary>?
                guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                      let dict = propsRef?.takeRetainedValue() as? [String: Any],
                      let stats = dict["Statistics"] as? [String: Any] else { continue }

                let counters = DiskCounters(
                    readBytes: (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0,
                    writeBytes: (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0,
                    readOps: (stats["Operations (Read)"] as? NSNumber)?.uint64Value ?? 0,
                    writeOps: (stats["Operations (Write)"] as? NSNumber)?.uint64Value ?? 0,
                    readTimeNs: (stats["Total Time (Read)"] as? NSNumber)?.uint64Value ?? 0,
                    writeTimeNs: (stats["Total Time (Write)"] as? NSNumber)?.uint64Value ?? 0,
                    readErrors: (stats["Errors (Read)"] as? NSNumber)?.uint64Value ?? 0,
                    writeErrors: (stats["Errors (Write)"] as? NSNumber)?.uint64Value ?? 0,
                    readRetries: (stats["Retries (Read)"] as? NSNumber)?.uint64Value ?? 0,
                    writeRetries: (stats["Retries (Write)"] as? NSNumber)?.uint64Value ?? 0
                )

                let (meta, smartProp) = inspectDriver(service: service, fallbackIndex: fallbackIndex)
                fallbackIndex += 1
                rawDisks.append((meta, counters, smartProp))
            }
        }

        let diskIDs = rawDisks.map { $0.meta.id }
        if !enrichmentInFlight && now.timeIntervalSince(lastEnrichmentDate) >= 15.0 && !diskIDs.isEmpty {
            enrichmentInFlight = true
            lastEnrichmentDate = now
            metadataQueue.async { [weak self] in
                self?.refreshEnrichment(diskIDs: diskIDs)
            }
        }

        let smcStorageTemp = smc?.readFirstValid(
            keys: ["TH0x", "TH0P", "TH0A", "TH0B", "TH0F", "TH0a", "TH0b", "TH1P", "TS0P", "TH0H"],
            validRange: 10.0...115.0
        )

        if includeVolumes || cachedVolumes.isEmpty {
            cachedVolumes = readMountedVolumes()
        }

        lock.lock()
        let enrichMap = enrichmentByDisk
        let volMap = volumeToPhysicalDisk
        lock.unlock()

        let mappedVolumes = cachedVolumes.map { vol -> VolumeInfo in
            var v = vol
            if let mapped = volMap[vol.path] {
                v.diskID = mapped
            } else if let rawDev = mountDeviceBSD(for: vol.path) {
                v.diskID = baseWholeDisk(from: rawDev)
            }
            return v
        }

        let dt = lastSampleDate.map { max(0.1, now.timeIntervalSince($0)) } ?? 1.0
        var totalReadBps: Double = 0
        var totalWriteBps: Double = 0
        var totalReadIOPS: Double = 0
        var totalWriteIOPS: Double = 0
        var totalSessRead: UInt64 = 0
        var totalSessWrite: UInt64 = 0

        var disks: [PhysicalDiskInfo] = []
        var seenIDs = Set<String>()

        for entry in rawDisks {
            var diskID = entry.meta.id
            if seenIDs.contains(diskID) {
                diskID = "\(diskID)-\(seenIDs.count)"
            }
            seenIDs.insert(diskID)

            let cur = entry.counters
            var rBps: Double = 0
            var wBps: Double = 0
            var rIOPS: Double = 0
            var wIOPS: Double = 0
            var rLatMs: Double = 0
            var wLatMs: Double = 0

            if hasBaseline, let prev = prevDiskCounters[diskID] {
                let dRead = cur.readBytes >= prev.readBytes ? cur.readBytes - prev.readBytes : 0
                let dWrite = cur.writeBytes >= prev.writeBytes ? cur.writeBytes - prev.writeBytes : 0
                let dReadOps = cur.readOps >= prev.readOps ? cur.readOps - prev.readOps : 0
                let dWriteOps = cur.writeOps >= prev.writeOps ? cur.writeOps - prev.writeOps : 0
                let dReadTime = cur.readTimeNs >= prev.readTimeNs ? cur.readTimeNs - prev.readTimeNs : 0
                let dWriteTime = cur.writeTimeNs >= prev.writeTimeNs ? cur.writeTimeNs - prev.writeTimeNs : 0

                rBps = Double(dRead) / dt
                wBps = Double(dWrite) / dt
                rIOPS = Double(dReadOps) / dt
                wIOPS = Double(dWriteOps) / dt

                if dReadOps > 0 { rLatMs = (Double(dReadTime) / Double(dReadOps)) / 1_000_000.0 }
                if dWriteOps > 0 { wLatMs = (Double(dWriteTime) / Double(dWriteOps)) / 1_000_000.0 }

                sessionDiskRead[diskID] = (sessionDiskRead[diskID] ?? 0) &+ dRead
                sessionDiskWrite[diskID] = (sessionDiskWrite[diskID] ?? 0) &+ dWrite
                peakDiskRead[diskID] = max(peakDiskRead[diskID] ?? 0, rBps)
                peakDiskWrite[diskID] = max(peakDiskWrite[diskID] ?? 0, wBps)
            }

            prevDiskCounters[diskID] = cur

            let enrich = enrichMap[entry.meta.id]
            let isSSD = enrich?.isSolidState ?? entry.meta.isSolidState
            let proto = enrich?.protocolName ?? entry.meta.protocolName
            let medium = enrich?.mediumType ?? entry.meta.mediumType
            let modelName = (enrich?.model?.isEmpty == false ? enrich!.model! : entry.meta.model)

            var temp = enrich?.temperatureCelsius
            var tempSource = enrich?.thermalSource
            if temp == nil && entry.meta.isInternal && !entry.meta.isVirtual, let smcStorageTemp {
                temp = smcStorageTemp
                tempSource = "AppleSMC"
            }

            let smartStatus: String = {
                if let s = enrich?.smartStatus, s != "Checking…" && s != "Not Supported" { return s }
                if let prop = entry.smartProp, !prop.isEmpty { return prop }
                return enrich?.smartStatus ?? (entry.meta.isVirtual ? "Virtual" : "Not Supported")
            }()

            let sRead = sessionDiskRead[diskID] ?? 0
            let sWrite = sessionDiskWrite[diskID] ?? 0

            var info = PhysicalDiskInfo(
                id: diskID,
                name: modelName,
                model: modelName,
                protocolName: proto,
                mediumType: medium,
                isSolidState: isSSD,
                isInternal: enrich?.isInternal ?? entry.meta.isInternal,
                isVirtual: entry.meta.isVirtual,
                totalBytes: entry.meta.totalBytes,
                readBytesPerSec: rBps,
                writeBytesPerSec: wBps,
                peakReadBytesPerSec: peakDiskRead[diskID] ?? 0,
                peakWriteBytesPerSec: peakDiskWrite[diskID] ?? 0,
                readIOPS: rIOPS,
                writeIOPS: wIOPS,
                avgReadLatencyMs: rLatMs,
                avgWriteLatencyMs: wLatMs,
                sessionBytesRead: sRead,
                sessionBytesWritten: sWrite,
                readErrors: cur.readErrors,
                writeErrors: cur.writeErrors,
                readRetries: cur.readRetries,
                writeRetries: cur.writeRetries,
                smartStatus: smartStatus,
                smartDetail: enrich?.smartDetail,
                powerOnHours: enrich?.powerOnHours,
                wearPercentage: enrich?.wearPercentage,
                badSectorCount: enrich?.badSectorCount,
                temperatureCelsius: temp,
                thermalSource: tempSource
            )

            let diskVolumes = mappedVolumes.filter { $0.diskID == info.id }
            info.issues = diagnoseIssues(for: info, volumes: diskVolumes)

            disks.append(info)

            totalReadBps += rBps
            totalWriteBps += wBps
            totalReadIOPS += rIOPS
            totalWriteIOPS += wIOPS
            totalSessRead &+= sRead
            totalSessWrite &+= sWrite
        }

        disks.sort { a, b in
            if a.isVirtual != b.isVirtual { return !a.isVirtual }
            if a.isInternal != b.isInternal { return a.isInternal }
            return a.id.localizedStandardCompare(b.id) == .orderedAscending
        }

        globalPeakRead = max(globalPeakRead, totalReadBps)
        globalPeakWrite = max(globalPeakWrite, totalWriteBps)

        hasBaseline = true
        lastSampleDate = now

        snap.readBytesPerSec = totalReadBps
        snap.writeBytesPerSec = totalWriteBps
        snap.peakReadBytesPerSec = globalPeakRead
        snap.peakWriteBytesPerSec = globalPeakWrite
        snap.readIOPS = totalReadIOPS
        snap.writeIOPS = totalWriteIOPS
        snap.sessionBytesRead = totalSessRead
        snap.sessionBytesWritten = totalSessWrite
        snap.volumes = mappedVolumes
        snap.disks = disks
        snap.activeDeviceCount = rawDisks.count

        return snap
    }

    // MARK: - Specific Issue Diagnostics Engine

    private func diagnoseIssues(for disk: PhysicalDiskInfo, volumes: [VolumeInfo]) -> [DiskIssue] {
        var issues: [DiskIssue] = []

        // 1. SMART Health Status
        let smartLower = disk.smartStatus.lowercased()
        if smartLower.contains("fail") || smartLower.contains("error") || smartLower.contains("critical") {
            issues.append(DiskIssue(
                id: "\(disk.id)-smart-fail",
                severity: .critical,
                title: "SMART Health Failure",
                detail: disk.smartDetail ?? "macOS / SMART reports '\(disk.smartStatus)' on \(disk.id) (\(disk.model)).",
                recommendation: "Back up all important data immediately and plan to replace this drive."
            ))
        } else if smartLower.contains("about to fail") || smartLower.contains("warning") {
            issues.append(DiskIssue(
                id: "\(disk.id)-smart-warn",
                severity: .warning,
                title: "SMART Pre-Failure Warning",
                detail: disk.smartDetail ?? "Drive reports warning status: '\(disk.smartStatus)'.",
                recommendation: "Verify backups and run Disk Utility First Aid / smartctl diagnostics."
            ))
        }

        // 2. Read / Write I/O Errors
        if disk.readErrors > 0 || disk.writeErrors > 0 {
            let totalErr = disk.readErrors + disk.writeErrors
            issues.append(DiskIssue(
                id: "\(disk.id)-io-errors",
                severity: totalErr >= 10 ? .critical : .warning,
                title: "Storage I/O Errors Detected",
                detail: "Driver reported \(disk.readErrors) read error(s) and \(disk.writeErrors) write error(s) on \(disk.id).",
                recommendation: "Check SATA/USB/Thunderbolt cable connections and back up data right away."
            ))
        }

        // 3. I/O Retries
        if disk.readRetries >= 5 || disk.writeRetries >= 5 {
            issues.append(DiskIssue(
                id: "\(disk.id)-io-retries",
                severity: .warning,
                title: "Repeated I/O Retries",
                detail: "\(disk.readRetries) read retries and \(disk.writeRetries) write retries recorded by the storage driver.",
                recommendation: "May indicate a degraded cable, enclosure, or failing flash blocks/sectors."
            ))
        }

        // 4. SSD Wear / Bad Sectors
        if let wear = disk.wearPercentage, wear >= 85 {
            issues.append(DiskIssue(
                id: "\(disk.id)-wear",
                severity: wear >= 95 ? .critical : .warning,
                title: "High SSD Wear Level (\(wear)%)",
                detail: "Drive has consumed \(wear)% of its rated write endurance.",
                recommendation: "Monitor closely and keep current backups; plan replacement soon."
            ))
        }
        if let bad = disk.badSectorCount, bad > 0 {
            issues.append(DiskIssue(
                id: "\(disk.id)-bad-sectors",
                severity: bad >= 10 ? .critical : .warning,
                title: "Reallocated / Media Errors (\(bad))",
                detail: "SMART reports \(bad) media/data integrity or reallocated sector error(s).",
                recommendation: "Run a full backup and consider replacing the drive if the count increases."
            ))
        }

        // 5. Thermal Status
        if let temp = disk.temperatureCelsius {
            if temp >= 75 {
                issues.append(DiskIssue(
                    id: "\(disk.id)-temp-crit",
                    severity: .critical,
                    title: String(format: "Critical Drive Temperature (%.0f °C)", temp),
                    detail: "Drive temperature has reached a critical level and may throttle or suffer accelerated wear.",
                    recommendation: "Reduce heavy disk writes and improve system cooling/airflow immediately."
                ))
            } else if temp >= 65 {
                issues.append(DiskIssue(
                    id: "\(disk.id)-temp-warn",
                    severity: .warning,
                    title: String(format: "Elevated Drive Temperature (%.0f °C)", temp),
                    detail: "Operating hotter than recommended range (40–60 °C). Thermal throttling may occur.",
                    recommendation: "Check cooling fans, vents, or heatsink contact on this drive."
                ))
            }
        }

        // 6. High I/O Latency
        let worstLat = max(disk.avgReadLatencyMs, disk.avgWriteLatencyMs)
        if worstLat >= 45 && (disk.readIOPS + disk.writeIOPS) >= 2 {
            let kind = disk.avgReadLatencyMs >= disk.avgWriteLatencyMs ? "read" : "write"
            issues.append(DiskIssue(
                id: "\(disk.id)-latency",
                severity: .warning,
                title: String(format: "High %@ Latency (%.1f ms)", kind.capitalized, worstLat),
                detail: "Average \(kind) operation time is unusually slow, indicating saturation or a struggling drive.",
                recommendation: "Check if a backup/indexing job is saturating the disk or inspect drive health."
            ))
        }

        // 7. Volume Free Space & Read-Only Checks
        for vol in volumes {
            if vol.isReadOnly {
                issues.append(DiskIssue(
                    id: "\(disk.id)-ro-\(vol.path)",
                    severity: .warning,
                    title: "Volume Mounted Read-Only",
                    detail: "'\(vol.name)' (\(vol.path)) is mounted read-only; writes cannot be saved.",
                    recommendation: "Run First Aid in Disk Utility to check for filesystem corruption."
                ))
            }
            if vol.usedFraction >= 0.94 && !vol.isRemovable {
                issues.append(DiskIssue(
                    id: "\(disk.id)-space-crit-\(vol.path)",
                    severity: .critical,
                    title: "Critically Low Disk Space",
                    detail: "'\(vol.name)' is \(Int((vol.usedFraction * 100).rounded()))% full (\(ByteFormatter.bytesDecimal(vol.availableBytes)) free).",
                    recommendation: "Free up at least 10–15% space to prevent macOS slowdown and SSD wear amplification."
                ))
            } else if vol.usedFraction >= 0.88 && !vol.isRemovable {
                issues.append(DiskIssue(
                    id: "\(disk.id)-space-warn-\(vol.path)",
                    severity: .warning,
                    title: "Low Disk Space Warning",
                    detail: "'\(vol.name)' is \(Int((vol.usedFraction * 100).rounded()))% full (\(ByteFormatter.bytesDecimal(vol.availableBytes)) free).",
                    recommendation: "Consider clearing caches or large unused files soon."
                ))
            }
        }

        return issues
    }

    // MARK: - IORegistry Walker

    private func inspectDriver(service: io_registry_entry_t, fallbackIndex: Int) -> (DiskMeta, String?) {
        var bsdName: String?
        var totalBytes: UInt64 = 0

        var childIter: io_iterator_t = 0
        if IORegistryEntryGetChildIterator(service, kIOServicePlane, &childIter) == KERN_SUCCESS {
            defer { IOObjectRelease(childIter) }
            while case let child = IOIteratorNext(childIter), child != 0 {
                defer { IOObjectRelease(child) }
                if IOObjectConformsTo(child, "IOMedia") != 0 {
                    var cProps: Unmanaged<CFMutableDictionary>?
                    if IORegistryEntryCreateCFProperties(child, &cProps, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                       let d = cProps?.takeRetainedValue() as? [String: Any] {
                        if let name = d["BSD Name"] as? String { bsdName = name }
                        if let size = (d["Size"] as? NSNumber)?.uint64Value { totalBytes = max(totalBytes, size) }
                    }
                    break
                }
            }
        }

        var model: String?
        var proto: String?
        var mediumType: String?
        var isSolidState: Bool?
        var isInternal = true
        var isVirtual = false
        var smartProp: String?

        var current: io_registry_entry_t = service
        var shouldReleaseCurrent = false

        for _ in 0..<6 {
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent) == KERN_SUCCESS, parent != 0 else {
                break
            }
            if shouldReleaseCurrent { IOObjectRelease(current) }
            current = parent
            shouldReleaseCurrent = true

            var pProps: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(parent, &pProps, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let d = pProps?.takeRetainedValue() as? [String: Any] {
                if let devChars = d["Device Characteristics"] as? [String: Any] {
                    if model == nil, let prod = (devChars["Product Name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !prod.isEmpty {
                        model = prod
                    }
                    if let med = devChars["Medium Type"] as? String {
                        if med.localizedCaseInsensitiveContains("solid") {
                            isSolidState = true
                            mediumType = "SSD"
                        } else if med.localizedCaseInsensitiveContains("rotat") {
                            isSolidState = false
                            mediumType = "HDD"
                        }
                    }
                }
                if let protoChars = d["Protocol Characteristics"] as? [String: Any] {
                    if proto == nil, let p = protoChars["Physical Interconnect"] as? String, !p.isEmpty {
                        proto = p
                    }
                    if let loc = protoChars["Physical Interconnect Location"] as? String,
                       loc.localizedCaseInsensitiveContains("external") {
                        isInternal = false
                    }
                }
                if smartProp == nil, let s = d["SMART Status"] as? String {
                    smartProp = s
                }
                if model == nil, let nm = (d["Model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !nm.isEmpty {
                    model = nm
                }
                let cls = registryName(of: parent)
                if cls.contains("DiskImage") || cls.contains("Virtual") {
                    isVirtual = true
                }
            }
        }
        if shouldReleaseCurrent { IOObjectRelease(current) }

        if proto?.localizedCaseInsensitiveContains("disk image") == true {
            isVirtual = true
        }
        let resolvedID = bsdName ?? "disk\(fallbackIndex)"
        let resolvedProto = proto ?? (isVirtual ? "Virtual" : "Storage")
        let resolvedMedium = mediumType ?? (isVirtual ? "Virtual" : (isSolidState == true ? "SSD" : (isSolidState == false ? "HDD" : "Drive")))
        let resolvedModel = model ?? (isVirtual ? "Disk Image (\(resolvedID))" : "Storage Drive (\(resolvedID))")

        return (DiskMeta(
            id: resolvedID,
            model: resolvedModel,
            protocolName: resolvedProto,
            mediumType: resolvedMedium,
            isSolidState: isSolidState,
            isInternal: isInternal,
            isVirtual: isVirtual,
            totalBytes: totalBytes
        ), smartProp)
    }

    private func registryName(of entry: io_registry_entry_t) -> String {
        var name = [CChar](repeating: 0, count: 128)
        IORegistryEntryGetName(entry, &name)
        return String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    // MARK: - Background Enrichment (diskutil + optional smartctl)

    private func refreshEnrichment(diskIDs: [String]) {
        defer {
            lock.lock()
            enrichmentInFlight = false
            lock.unlock()
        }

        let smartctlPath = ["/opt/homebrew/bin/smartctl", "/usr/local/bin/smartctl"].first {
            FileManager.default.isExecutableFile(atPath: $0)
        }

        var updated: [String: DiskEnrichment] = [:]
        var newVolMap: [String: String] = [:]

        for diskID in diskIDs {
            var e = DiskEnrichment()
            if let plist = runDiskutilInfoPlist(target: diskID) {
                if let s = plist["SMARTStatus"] as? String { e.smartStatus = s }
                if let m = (plist["MediaName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !m.isEmpty { e.model = m }
                if let p = plist["BusProtocol"] as? String, !p.isEmpty { e.protocolName = p }
                if let ssd = plist["SolidState"] as? Bool {
                    e.isSolidState = ssd
                    e.mediumType = ssd ? "SSD" : "HDD"
                }
                if let internalFlag = plist["Internal"] as? Bool { e.isInternal = internalFlag }
            }

            if let smartctlPath, let json = runSmartctlJSON(smartctlPath: smartctlPath, diskID: diskID) {
                if let smart = json["smart_status"] as? [String: Any], let passed = smart["passed"] as? Bool {
                    e.smartStatus = passed ? "Verified" : "Failing"
                    if !passed { e.smartDetail = "smartctl reported SMART overall health FAILED." }
                }
                if let tempDict = json["temperature"] as? [String: Any], let current = tempDict["current"] as? Double {
                    e.temperatureCelsius = current
                    e.thermalSource = "SMART"
                }
                if let poh = json["power_on_time"] as? [String: Any], let hours = poh["hours"] as? Int {
                    e.powerOnHours = hours
                }
                if let nvme = json["nvme_smart_health_information_log"] as? [String: Any] {
                    if let pct = nvme["percentage_used"] as? Int { e.wearPercentage = pct }
                    if let mediaErr = nvme["media_errors"] as? Int { e.badSectorCount = mediaErr }
                    if let warn = nvme["critical_warning"] as? Int, warn != 0 {
                        e.smartStatus = "Warning"
                        e.smartDetail = "NVMe critical warning bitmask: 0x\(String(warn, radix: 16))"
                    }
                }
            }

            updated[diskID] = e
        }

        for vol in cachedVolumes {
            if let plist = runDiskutilInfoPlist(target: vol.path) {
                if let physStore = plist["APFSPhysicalStores"] as? [[String: Any]],
                   let firstID = physStore.first?["APFSPhysicalStore"] as? String {
                    newVolMap[vol.path] = baseWholeDisk(from: firstID)
                } else if let parent = plist["ParentWholeDisk"] as? String {
                    newVolMap[vol.path] = parent
                } else if let devId = plist["DeviceIdentifier"] as? String {
                    newVolMap[vol.path] = baseWholeDisk(from: devId)
                }
            }
        }

        lock.lock()
        enrichmentByDisk = updated
        for (k, v) in newVolMap { volumeToPhysicalDisk[k] = v }
        lock.unlock()
    }

    private func runDiskutilInfoPlist(target: String) -> [String: Any]? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
        proc.arguments = ["info", "-plist", target]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0, !data.isEmpty else { return nil }
            return try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        } catch {
            return nil
        }
    }

    private func runSmartctlJSON(smartctlPath: String, diskID: String) -> [String: Any]? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: smartctlPath)
        proc.arguments = ["-j", "-H", "-A", "/dev/\(diskID)"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard !data.isEmpty else { return nil }
            return try JSONSerialization.jsonObject(with: data) as? [String: Any]
        } catch {
            return nil
        }
    }

    private func mountDeviceBSD(for path: String) -> String? {
        var fs = statfs()
        guard statfs(path, &fs) == 0 else { return nil }
        let dev = withUnsafeBytes(of: &fs.f_mntfromname) { raw -> String in
            let bytes = raw.bindMemory(to: UInt8.self).prefix { $0 != 0 }
            return String(decoding: bytes, as: UTF8.self)
        }
        return dev.replacingOccurrences(of: "/dev/", with: "")
    }

    private func baseWholeDisk(from bsd: String) -> String {
        let trimmed = bsd.replacingOccurrences(of: "/dev/", with: "")
        guard trimmed.hasPrefix("disk") else { return trimmed }
        let afterDisk = trimmed.dropFirst(4)
        let digits = afterDisk.prefix { $0.isNumber }
        return digits.isEmpty ? trimmed : "disk\(digits)"
    }

    private func readMountedVolumes() -> [VolumeInfo] {
        let keys: [URLResourceKey] = [
            .volumeNameKey,
            .volumeLocalizedFormatDescriptionKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeIsRemovableKey,
            .volumeIsBrowsableKey,
            .volumeIsInternalKey,
            .volumeIsReadOnlyKey
        ]
        guard let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) else {
            return []
        }

        var result: [VolumeInfo] = []
        var seenIDs = Set<String>()

        for url in urls {
            guard let vals = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            guard let total = vals.volumeTotalCapacity, total > 0 else { continue }
            let path = url.path
            if path.hasPrefix("/System/Volumes/") && path != "/System/Volumes/Data" { continue }
            if seenIDs.contains(path) { continue }
            seenIDs.insert(path)

            let availImportant = vals.volumeAvailableCapacityForImportantUsage
            let availBasic = vals.volumeAvailableCapacity.map { Int64($0) }
            let available = UInt64(max(0, availImportant ?? availBasic ?? 0))

            let name = vals.volumeName ?? url.lastPathComponent
            let fs = vals.volumeLocalizedFormatDescription ?? "APFS"
            let removable = vals.volumeIsRemovable ?? false
            let readOnly = vals.volumeIsReadOnly ?? false
            let diskID = mountDeviceBSD(for: path).map { baseWholeDisk(from: $0) }

            result.append(VolumeInfo(
                id: path,
                name: name.isEmpty ? "Macintosh HD" : name,
                path: path,
                fileSystem: fs,
                totalBytes: UInt64(total),
                availableBytes: available,
                isRemovable: removable,
                isSolidState: (vals.volumeIsInternal ?? false) ? true : nil,
                diskID: diskID,
                isReadOnly: readOnly
            ))
        }

        return result.sorted { a, b in
            if a.path == "/" { return true }
            if b.path == "/" { return false }
            return a.totalBytes > b.totalBytes
        }
    }
}
