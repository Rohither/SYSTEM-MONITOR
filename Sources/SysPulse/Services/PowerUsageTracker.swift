import Foundation
import Darwin

struct BootEnergySession: Identifiable, Codable, Sendable {
    let id: String              // Derived from boot timestamp (minute precision)
    let bootDate: Date
    var lastUpdated: Date
    var uptimeSeconds: TimeInterval
    var energyWh: Double
    var peakWatts: Double
    var sampleCount: Int
    var sampleWattsSum: Double

    var averageWatts: Double {
        if uptimeSeconds > 10 && energyWh > 0 {
            return energyWh / (uptimeSeconds / 3600.0)
        }
        return sampleCount > 0 ? sampleWattsSum / Double(sampleCount) : 0
    }
}

struct PowerUsageSummary: Sendable {
    var billingStartDay: Int = 1
    var cycleStartDate: Date = .now
    var cycleEndDate: Date = .now
    var currentBootUptimeSeconds: TimeInterval = 0
    var currentBootEnergyWh: Double = 0
    var currentBootAvgWatts: Double = 0
    var monthlyEnergyWh: Double = 0
    var monthlySessionCount: Int = 0
    var recentSessions: [BootEnergySession] = []

    var currentBootEnergyKWh: Double { currentBootEnergyWh / 1000.0 }
    var monthlyEnergyKWh: Double { monthlyEnergyWh / 1000.0 }
}

private struct PowerUsageArchive: Codable {
    var billingStartDay: Int
    var sessions: [BootEnergySession]
}

final class PowerUsageTracker: @unchecked Sendable {
    private let lock = NSLock()
    private let storageURL: URL

    private var archive: PowerUsageArchive
    private let currentBootDate: Date
    private let currentBootID: String
    private var lastTickDate: Date?
    private var lastSaveDate: Date = .distantPast
    private var seededInitialUptime: Bool = false

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let folder = appSupport.appendingPathComponent("SYSTEM MONITOR", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        self.storageURL = folder.appendingPathComponent("power_usage.json")

        let bootDate = Self.readSystemBootDate()
        self.currentBootDate = bootDate
        let bootKey = Int64((bootDate.timeIntervalSince1970 / 60.0).rounded())
        self.currentBootID = "boot-\(bootKey)"

        if let data = try? Data(contentsOf: storageURL),
           let decoded = try? JSONDecoder().decode(PowerUsageArchive.self, from: data) {
            self.archive = PowerUsageArchive(
                billingStartDay: min(max(decoded.billingStartDay, 1), 28),
                sessions: decoded.sessions
            )
        } else {
            self.archive = PowerUsageArchive(billingStartDay: 1, sessions: [])
        }
    }

    var billingStartDay: Int {
        lock.lock()
        defer { lock.unlock() }
        return archive.billingStartDay
    }

    func setBillingStartDay(_ day: Int) {
        let clamped = min(max(day, 1), 28)
        lock.lock()
        archive.billingStartDay = clamped
        saveLocked()
        lock.unlock()
    }

    func resetHistory() {
        lock.lock()
        archive.sessions.removeAll()
        seededInitialUptime = false
        lastTickDate = nil
        saveLocked()
        lock.unlock()
    }

    func record(liveWatts: Double, uptimeSeconds: TimeInterval) -> PowerUsageSummary {
        let now = Date()
        let safeWatts = max(0, liveWatts.isFinite ? liveWatts : 0)
        let safeUptime = max(uptimeSeconds, now.timeIntervalSince(currentBootDate))

        lock.lock()
        defer { lock.unlock() }

        let idx: Int
        if let existingIdx = archive.sessions.firstIndex(where: { $0.id == currentBootID }) {
            idx = existingIdx
        } else {
            let newSession = BootEnergySession(
                id: currentBootID,
                bootDate: currentBootDate,
                lastUpdated: now,
                uptimeSeconds: safeUptime,
                energyWh: 0,
                peakWatts: safeWatts,
                sampleCount: 0,
                sampleWattsSum: 0
            )
            archive.sessions.append(newSession)
            idx = archive.sessions.count - 1
        }

        var session = archive.sessions[idx]

        // If the Mac has been running before the app was opened (or after sleeping), backfill missing uptime energy
        if !seededInitialUptime {
            seededInitialUptime = true
            let missingSeconds = max(0, safeUptime - session.uptimeSeconds)
            if missingSeconds > 5 {
                let refWatts = session.sampleCount > 0 ? session.averageWatts : safeWatts
                session.energyWh += refWatts * (missingSeconds / 3600.0)
            }
        } else if let prev = lastTickDate {
            let dtSeconds = max(0, now.timeIntervalSince(prev))
            // Use live watts for active interval (even if Mac slept, cap absurd spikes to missing uptime delta)
            let dtHours = dtSeconds / 3600.0
            session.energyWh += safeWatts * dtHours
        }

        lastTickDate = now
        session.lastUpdated = now
        session.uptimeSeconds = max(session.uptimeSeconds, safeUptime)
        session.peakWatts = max(session.peakWatts, safeWatts)
        session.sampleCount += 1
        session.sampleWattsSum += safeWatts

        archive.sessions[idx] = session

        // Prune sessions older than 400 days to keep storage compact
        let cutoff = now.addingTimeInterval(-400 * 86_400)
        if archive.sessions.count > 1000 {
            archive.sessions.removeAll { $0.id != currentBootID && $0.lastUpdated < cutoff }
        }

        // Persist every 10 seconds
        if now.timeIntervalSince(lastSaveDate) >= 10.0 {
            saveLocked()
            lastSaveDate = now
        }

        return buildSummaryLocked(now: now, currentSession: session)
    }

    func flush() {
        lock.lock()
        saveLocked()
        lock.unlock()
    }

    private func saveLocked() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(archive) {
            try? data.write(to: storageURL, options: .atomic)
        }
    }

    private func buildSummaryLocked(now: Date, currentSession: BootEnergySession) -> PowerUsageSummary {
        let (cycleStart, cycleEnd) = Self.cycleBounds(for: now, startDay: archive.billingStartDay)

        let cycleSessions = archive.sessions.filter { s in
            s.bootDate >= cycleStart || s.lastUpdated >= cycleStart
        }
        let monthlyWh = cycleSessions.reduce(0.0) { $0 + $1.energyWh }
        let sortedRecent = archive.sessions.sorted { $0.bootDate > $1.bootDate }

        return PowerUsageSummary(
            billingStartDay: archive.billingStartDay,
            cycleStartDate: cycleStart,
            cycleEndDate: cycleEnd,
            currentBootUptimeSeconds: currentSession.uptimeSeconds,
            currentBootEnergyWh: currentSession.energyWh,
            currentBootAvgWatts: currentSession.averageWatts,
            monthlyEnergyWh: monthlyWh,
            monthlySessionCount: cycleSessions.count,
            recentSessions: Array(sortedRecent.prefix(12))
        )
    }

    static func cycleBounds(for date: Date, startDay: Int) -> (start: Date, end: Date) {
        let cal = Calendar.current
        let clampedDay = min(max(startDay, 1), 28)
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        let year = comps.year ?? 2026
        let month = comps.month ?? 1
        let day = comps.day ?? 1

        var startComps = DateComponents()
        startComps.year = year
        startComps.month = month
        startComps.day = clampedDay
        startComps.hour = 0
        startComps.minute = 0
        startComps.second = 0

        let start: Date
        if day >= clampedDay {
            start = cal.date(from: startComps) ?? date
        } else {
            let thisStart = cal.date(from: startComps) ?? date
            start = cal.date(byAdding: .month, value: -1, to: thisStart) ?? date
        }

        let nextStart = cal.date(byAdding: .month, value: 1, to: start) ?? date
        let end = cal.date(byAdding: .day, value: -1, to: nextStart) ?? date
        return (start, end)
    }

    private static func readSystemBootDate() -> Date {
        var bt = timeval()
        var size = MemoryLayout<timeval>.stride
        if sysctlbyname("kern.boottime", &bt, &size, nil, 0) == 0 {
            return Date(timeIntervalSince1970: TimeInterval(bt.tv_sec) + TimeInterval(bt.tv_usec) / 1_000_000.0)
        }
        return Date().addingTimeInterval(-ProcessInfo.processInfo.systemUptime)
    }
}
