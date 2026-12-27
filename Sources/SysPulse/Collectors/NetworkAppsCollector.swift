import Foundation
import AppKit

/// Tracks live per-app network bandwidth using `/usr/bin/nettop` (non-root streaming)
/// enriched with `/usr/sbin/lsof -i -n -P` socket endpoints & remote hosts.
final class NetworkAppsCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var stdoutPipe: Pipe?
    private var buffer = Data()
    private var isStopping = false

    private struct RawAppStats {
        var pid: Int32
        var name: String
        var iface: String
        var bytesIn: UInt64
        var bytesOut: UInt64
    }

    private var prevBytes: [String: (in: UInt64, out: UInt64)] = [:]
    private var sessionBytes: [String: (in: UInt64, out: UInt64)] = [:]
    private var latestApps: [NetworkAppEntry] = []
    private var connectionsByPID: [Int32: [NetworkConnectionDetail]] = [:]
    private var lastNettopSampleTime: Date?
    private var lastLsofRun: Date = .distantPast
    private var lsofInFlight = false
    private let lsofQueue = DispatchQueue(label: "com.syspulse.lsof", qos: .utility)

    private(set) var sourceName: String = "nettop"
    private(set) var statusMessage: String?

    init() {
        startNettopStream()
    }

    deinit {
        stop()
    }

    func stop() {
        lock.lock()
        isStopping = true
        let proc = process
        process = nil
        stdoutPipe?.fileHandleForReading.readabilityHandler = nil
        stdoutPipe = nil
        lock.unlock()

        if let proc, proc.isRunning {
            proc.terminate()
        }
    }

    func snapshot() -> (apps: [NetworkAppEntry], source: String, message: String?) {
        // Trigger periodic lsof socket enrichment every 4 seconds
        let now = Date()
        if !lsofInFlight && now.timeIntervalSince(lastLsofRun) >= 4.0 {
            lsofInFlight = true
            lastLsofRun = now
            lsofQueue.async { [weak self] in
                self?.refreshLsofConnections()
            }
        }

        lock.lock()
        defer { lock.unlock() }

        // If nettop has no rows (e.g. restricted sandbox), synthesize entries from lsof connections
        if latestApps.isEmpty && !connectionsByPID.isEmpty {
            let running = Dictionary(
                uniqueKeysWithValues: NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0) }
            )
            let fallback: [NetworkAppEntry] = connectionsByPID.map { pid, conns in
                let app = running[pid]
                let name = app?.localizedName ?? Self.processName(for: pid)
                let isBg = (app == nil) || (app?.activationPolicy != .regular)
                return NetworkAppEntry(
                    id: "\(pid)",
                    pid: pid,
                    name: name,
                    bundleIdentifier: app?.bundleIdentifier,
                    executablePath: app?.executableURL?.path,
                    interfaceName: "Active",
                    isBackground: isBg,
                    isSystemDaemon: app == nil,
                    connectionCount: conns.count,
                    connections: conns
                )
            }
            .sorted { $0.connectionCount > $1.connectionCount }
            return (fallback, "lsof", statusMessage)
        }

        let merged = latestApps.map { entry -> NetworkAppEntry in
            var copy = entry
            if let conns = connectionsByPID[entry.pid] {
                copy.connections = conns
                copy.connectionCount = conns.count
            }
            return copy
        }
        return (merged, sourceName, statusMessage)
    }

    private func startNettopStream() {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        // -P collapse to process level, -L 0 stream continuously, -x raw bytes, -s 1 interval, -J exact columns
        proc.arguments = [
            "-P",
            "-L", "0",
            "-s", "1",
            "-x",
            "-J", "bytes_in,bytes_out,interface"
        ]

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            self?.consumeNettopChunk(chunk)
        }

        proc.terminationHandler = { [weak self] p in
            guard let self else { return }
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            self.lock.lock()
            let stopping = self.isStopping
            if !stopping && p.terminationStatus != 0 {
                self.sourceName = "lsof"
                if !errText.isEmpty {
                    self.statusMessage = "nettop unavailable (\(errText)). Falling back to lsof socket inspection."
                } else {
                    self.statusMessage = "Live byte stream restricted; showing active socket connections via lsof."
                }
            }
            self.lock.unlock()
        }

        do {
            try proc.run()
            lock.lock()
            self.process = proc
            self.stdoutPipe = outPipe
            self.sourceName = "nettop"
            self.statusMessage = nil
            lock.unlock()
        } catch {
            lock.lock()
            self.sourceName = "lsof"
            self.statusMessage = "Could not start nettop: \(error.localizedDescription)"
            lock.unlock()
        }
    }

    private func consumeNettopChunk(_ chunk: Data) {
        var batches: [[RawAppStats]] = []

        lock.lock()
        buffer.append(chunk)
        // nettop outputs a header line ("time,,interface,bytes_in,bytes_out,") for each snapshot batch
        if let text = String(data: buffer, encoding: .utf8) {
            let lines = text.components(separatedBy: "\n")
            // Keep incomplete trailing line in buffer
            let completeCount = text.hasSuffix("\n") ? lines.count : max(0, lines.count - 1)
            let remainder = text.hasSuffix("\n") ? "" : (lines.last ?? "")

            var currentBatch: [RawAppStats] = []
            var sawHeader = false

            for i in 0..<completeCount {
                let line = lines[i].trimmingCharacters(in: .whitespacesAndNewlines)
                if line.isEmpty { continue }
                if line.hasPrefix("time,") || line.hasPrefix(",interface") {
                    if sawHeader && !currentBatch.isEmpty {
                        batches.append(currentBatch)
                        currentBatch = []
                    }
                    sawHeader = true
                    continue
                }
                if let parsed = parseNettopRow(line) {
                    currentBatch.append(parsed)
                }
            }

            if !currentBatch.isEmpty && sawHeader {
                batches.append(currentBatch)
                buffer = Data(remainder.utf8)
            } else if completeCount > 100 {
                // Keep buffer bounded if output format differs
                buffer = Data(remainder.utf8)
            }
        }
        lock.unlock()

        if let latest = batches.last {
            processBatch(latest)
        }
    }

    private func parseNettopRow(_ line: String) -> RawAppStats? {
        // Typical format: "Safari.1234,en0,123456,7890," or "com.apple.WebKit.Networking.456,,1234,567,"
        let parts = line.split(separator: ",", omittingEmptySubsequences: false).map { String($0).trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 4 else { return nil }
        let procField = parts[0]
        guard !procField.isEmpty else { return nil }

        // Parse name and PID from last '.'
        let pid: Int32
        let rawName: String
        if let dotIdx = procField.lastIndex(of: "."),
           let parsedPID = Int32(procField[procField.index(after: dotIdx)...]) {
            pid = parsedPID
            rawName = String(procField[..<dotIdx])
        } else {
            pid = 0
            rawName = procField
        }

        // Columns can be [proc, interface, bytes_in, bytes_out] or [proc, bytes_in, bytes_out, interface]
        let iface: String
        let bytesIn: UInt64
        let bytesOut: UInt64

        if let bIn = UInt64(parts[2]), let bOut = UInt64(parts[3]) {
            iface = parts[1]
            bytesIn = bIn
            bytesOut = bOut
        } else if let bIn = UInt64(parts[1]), let bOut = UInt64(parts[2]) {
            bytesIn = bIn
            bytesOut = bOut
            iface = parts[3]
        } else {
            return nil
        }

        return RawAppStats(pid: pid, name: rawName, iface: iface, bytesIn: bytesIn, bytesOut: bytesOut)
    }

    private func processBatch(_ rows: [RawAppStats]) {
        let now = Date()
        let runningApps = Dictionary(
            uniqueKeysWithValues: NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0) }
        )

        lock.lock()
        let dt = lastNettopSampleTime.map { max(0.35, now.timeIntervalSince($0)) } ?? 1.0
        let hasPrev = lastNettopSampleTime != nil
        lastNettopSampleTime = now

        // Merge rows with same PID/name
        var combinedRows: [String: RawAppStats] = [:]
        for row in rows {
            let key = row.pid > 0 ? "\(row.pid)" : row.name
            if var existing = combinedRows[key] {
                existing.bytesIn &+= row.bytesIn
                existing.bytesOut &+= row.bytesOut
                if existing.iface.isEmpty && !row.iface.isEmpty {
                    existing.iface = row.iface
                }
                combinedRows[key] = existing
            } else {
                combinedRows[key] = row
            }
        }

        var entries: [NetworkAppEntry] = []
        entries.reserveCapacity(combinedRows.count)

        for (key, row) in combinedRows {
            let prev = prevBytes[key]
            var sess = sessionBytes[key] ?? (in: 0, out: 0)

            var downRate: Double = 0
            var upRate: Double = 0

            if hasPrev, let prev {
                let dIn = row.bytesIn >= prev.in ? row.bytesIn - prev.in : 0
                let dOut = row.bytesOut >= prev.out ? row.bytesOut - prev.out : 0
                downRate = Double(dIn) / dt
                upRate = Double(dOut) / dt
                sess.in &+= dIn
                sess.out &+= dOut
            }

            prevBytes[key] = (in: row.bytesIn, out: row.bytesOut)
            sessionBytes[key] = sess

            let runningApp = row.pid > 0 ? runningApps[row.pid] : nil
            let displayName = runningApp?.localizedName?.isEmpty == false ? runningApp!.localizedName! : row.name
            let isBackground = (runningApp == nil) || (runningApp?.activationPolicy != .regular)
            let isSystemDaemon = (runningApp == nil)

            entries.append(NetworkAppEntry(
                id: key,
                pid: row.pid,
                name: displayName,
                bundleIdentifier: runningApp?.bundleIdentifier,
                executablePath: runningApp?.executableURL?.path,
                interfaceName: row.iface.isEmpty ? "Any" : row.iface,
                isBackground: isBackground,
                isSystemDaemon: isSystemDaemon,
                downloadBytesPerSec: downRate,
                uploadBytesPerSec: upRate,
                sessionBytesIn: sess.in,
                sessionBytesOut: sess.out,
                totalBytesIn: row.bytesIn,
                totalBytesOut: row.bytesOut
            ))
        }

        // Keep active & recently active entries sorted by live speed, then total bytes
        latestApps = entries.sorted { a, b in
            if a.totalSpeedBps != b.totalSpeedBps {
                return a.totalSpeedBps > b.totalSpeedBps
            }
            return (a.totalBytesIn + a.totalBytesOut) > (b.totalBytesIn + b.totalBytesOut)
        }
        lock.unlock()
    }

    private func refreshLsofConnections() {
        defer {
            lock.lock()
            lsofInFlight = false
            lock.unlock()
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        proc.arguments = ["-i", "-n", "-P", "-F", "pnPT"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard let text = String(data: data, encoding: .utf8) else { return }

            var map: [Int32: [NetworkConnectionDetail]] = [:]
            var currentPID: Int32 = 0
            var currentProto = "TCP"
            var currentState = ""
            var currentName = ""

            func flush() {
                guard currentPID > 0, !currentName.isEmpty else { return }
                let endpoints = currentName.components(separatedBy: "->")
                let local = endpoints.first ?? currentName
                let remote = endpoints.count > 1 ? endpoints[1] : (currentState == "LISTEN" ? "*:*" : "—")
                let detail = NetworkConnectionDetail(
                    id: "\(currentPID)-\(currentProto)-\(currentName)-\(currentState)",
                    proto: currentProto,
                    localEndpoint: local,
                    remoteEndpoint: remote,
                    state: currentState.isEmpty ? "ACTIVE" : currentState
                )
                var list = map[currentPID] ?? []
                if list.count < 40 && !list.contains(where: { $0.id == detail.id }) {
                    list.append(detail)
                    map[currentPID] = list
                }
                currentName = ""
                currentState = ""
            }

            for line in text.split(separator: "\n") {
                guard let prefix = line.first else { continue }
                let value = String(line.dropFirst())
                switch prefix {
                case "p":
                    flush()
                    currentPID = Int32(value) ?? 0
                case "P":
                    flush()
                    currentProto = value
                case "T":
                    if value.hasPrefix("ST=") {
                        currentState = String(value.dropFirst(3))
                    }
                case "n":
                    if !currentName.isEmpty { flush() }
                    currentName = value
                default:
                    break
                }
            }
            flush()

            lock.lock()
            connectionsByPID = map
            lock.unlock()
        } catch {
            // Silently ignore lsof errors
        }
    }

    private static func processName(for pid: Int32) -> String {
        var pathBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        if proc_name(pid, &pathBuf, UInt32(MAXPATHLEN)) > 0 {
            let s = String(decoding: pathBuf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if !s.isEmpty { return s }
        }
        return "PID \(pid)"
    }
}
