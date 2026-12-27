import Foundation
import Combine

enum SpeedTestPhase: String, Sendable {
    case idle = "Ready"
    case ping = "Measuring Ping…"
    case download = "Testing Download…"
    case upload = "Testing Upload…"
    case complete = "Complete"
    case cancelled = "Cancelled"
    case failed = "Failed"
}

struct SpeedTestResult: Identifiable, Sendable {
    let id = UUID()
    let timestamp: Date
    let pingMs: Double
    let jitterMs: Double
    let downloadMbps: Double
    let uploadMbps: Double
    let peakDownloadMbps: Double
    let peakUploadMbps: Double
    let interfaceLabel: String
    let serverLabel: String

    var qualityLabel: String {
        if downloadMbps >= 300 { return "Ultra Fast" }
        if downloadMbps >= 100 { return "Fast" }
        if downloadMbps >= 40 { return "Good" }
        if downloadMbps >= 15 { return "Moderate" }
        return "Slow"
    }
}

private final class ByteCounterBox: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes: Int64 = 0

    func add(_ delta: Int64) {
        lock.lock()
        bytes += delta
        lock.unlock()
    }

    func value() -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        return bytes
    }
}

private final class SpeedStreamDelegate: NSObject, URLSessionDataDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    let counter: ByteCounterBox

    init(counter: ByteCounterBox) {
        self.counter = counter
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        counter.add(Int64(data.count))
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        counter.add(bytesSent)
    }
}

@MainActor
final class SpeedTestService: ObservableObject {
    @Published var phase: SpeedTestPhase = .idle
    @Published var isRunning: Bool = false
    @Published var progress: Double = 0 // 0..1 across full test

    @Published var pingMs: Double = 0
    @Published var jitterMs: Double = 0
    @Published var liveDownloadMbps: Double = 0
    @Published var liveUploadMbps: Double = 0
    @Published var finalDownloadMbps: Double = 0
    @Published var finalUploadMbps: Double = 0
    @Published var peakDownloadMbps: Double = 0
    @Published var peakUploadMbps: Double = 0
    @Published var serverLabel: String = "Cloudflare Edge"
    @Published var errorMessage: String?
    @Published var history: [SpeedTestResult] = []
    @Published var liveHistorySamples: [TimeSeriesSample] = []

    private var activeTask: Task<Void, Never>?
    private var activeSessions: [URLSession] = []

    var activeSpeedBytesPerSec: Double {
        switch phase {
        case .download: return liveDownloadMbps * 1_000_000.0 / 8.0
        case .upload: return liveUploadMbps * 1_000_000.0 / 8.0
        default: return finalDownloadMbps * 1_000_000.0 / 8.0
        }
    }

    func start(interfaceLabel: String) {
        cancel()
        phase = .ping
        isRunning = true
        progress = 0.04
        pingMs = 0
        jitterMs = 0
        liveDownloadMbps = 0
        liveUploadMbps = 0
        finalDownloadMbps = 0
        finalUploadMbps = 0
        peakDownloadMbps = 0
        peakUploadMbps = 0
        errorMessage = nil
        liveHistorySamples = []

        activeTask = Task { [weak self] in
            guard let self else { return }
            await self.runSequence(interfaceLabel: interfaceLabel)
        }
    }

    func cancel() {
        activeTask?.cancel()
        activeTask = nil
        for s in activeSessions {
            s.invalidateAndCancel()
        }
        activeSessions.removeAll()
        if isRunning {
            isRunning = false
            phase = .cancelled
            progress = 0
        }
    }

    private func makeSession(delegate: SpeedStreamDelegate? = nil) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 25
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.urlCache = nil
        config.httpMaximumConnectionsPerHost = 6
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        activeSessions.append(session)
        return session
    }

    private func cleanupSessions() {
        for s in activeSessions {
            s.invalidateAndCancel()
        }
        activeSessions.removeAll()
    }

    private func runSequence(interfaceLabel: String) async {
        defer {
            cleanupSessions()
            isRunning = false
        }

        // 1. Ping & Jitter
        guard !Task.isCancelled else { return }
        phase = .ping
        do {
            let (avgPing, jitter) = try await measurePing()
            pingMs = avgPing
            jitterMs = jitter
            progress = 0.14
        } catch {
            if Task.isCancelled { return }
            phase = .failed
            errorMessage = "Could not reach speed test server (\(error.localizedDescription)). Check your internet connection."
            return
        }

        // 2. Download Throughput (multi-stream, discards initial TCP slow-start)
        guard !Task.isCancelled else { return }
        phase = .download
        let downResult = await measureDownload()
        guard !Task.isCancelled else { return }
        finalDownloadMbps = downResult.sustained
        liveDownloadMbps = downResult.sustained
        peakDownloadMbps = downResult.peak
        progress = 0.58

        // 3. Upload Throughput (multi-stream POST)
        guard !Task.isCancelled else { return }
        phase = .upload
        let upResult = await measureUpload()
        guard !Task.isCancelled else { return }
        finalUploadMbps = upResult.sustained
        liveUploadMbps = upResult.sustained
        peakUploadMbps = upResult.peak
        progress = 1.0

        phase = .complete
        let result = SpeedTestResult(
            timestamp: .now,
            pingMs: pingMs,
            jitterMs: jitterMs,
            downloadMbps: finalDownloadMbps,
            uploadMbps: finalUploadMbps,
            peakDownloadMbps: peakDownloadMbps,
            peakUploadMbps: peakUploadMbps,
            interfaceLabel: interfaceLabel,
            serverLabel: serverLabel
        )
        history.insert(result, at: 0)
        if history.count > 10 { history.removeLast() }
    }

    private func measurePing() async throws -> (Double, Double) {
        let session = makeSession()
        let url = URL(string: "https://speed.cloudflare.com/__down?bytes=1")!
        var rtts: [Double] = []

        // 1 warm-up probe (DNS + TLS handshake) + 6 measured probes
        for idx in 0..<7 {
            try Task.checkCancellation()
            var req = URLRequest(url: url)
            req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            let start = CFAbsoluteTimeGetCurrent()
            let (_, resp) = try await session.data(for: req)
            let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
            if let http = resp as? HTTPURLResponse, (200...399).contains(http.statusCode), idx > 0 {
                rtts.append(elapsedMs)
            }
            progress = 0.04 + (Double(idx + 1) / 7.0) * 0.10
        }

        guard !rtts.isEmpty else {
            throw URLError(.cannotConnectToHost)
        }
        let sorted = rtts.sorted()
        let median = sorted[sorted.count / 2]
        // Jitter = mean absolute deviation between consecutive RTTs
        var diffs: [Double] = []
        if rtts.count > 1 {
            for i in 1..<rtts.count {
                diffs.append(abs(rtts[i] - rtts[i - 1]))
            }
        }
        let jitter = diffs.isEmpty ? 0 : diffs.reduce(0, +) / Double(diffs.count)
        return (median, jitter)
    }

    private func measureDownload() async -> (sustained: Double, peak: Double) {
        let counter = ByteCounterBox()
        let delegate = SpeedStreamDelegate(counter: counter)
        let session = makeSession(delegate: delegate)

        let streamCount = 4
        let bytesPerStream = 50_000_000 // 50 MB each -> up to 200 MB burst capacity
        var tasks: [URLSessionDataTask] = []

        for i in 0..<streamCount {
            let url = URL(string: "https://speed.cloudflare.com/__down?bytes=\(bytesPerStream)&r=\(UUID().uuidString)-\(i)")!
            var req = URLRequest(url: url)
            req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            let t = session.dataTask(with: req)
            tasks.append(t)
            t.resume()
        }

        let totalDuration: Double = 8.0
        let warmupSeconds: Double = 1.0
        let tickSeconds: Double = 0.15

        let startTime = CFAbsoluteTimeGetCurrent()
        var warmupBytes: Int64 = 0
        var warmupCaptured = false
        var lastBytes: Int64 = 0
        var lastTime = startTime
        var peakMbps: Double = 0
        var sustainedSamples: [Double] = []

        while true {
            if Task.isCancelled {
                tasks.forEach { $0.cancel() }
                return (0, 0)
            }
            try? await Task.sleep(nanoseconds: UInt64(tickSeconds * 1_000_000_000))
            let now = CFAbsoluteTimeGetCurrent()
            let elapsed = now - startTime
            let currentBytes = counter.value()

            let dt = max(0.05, now - lastTime)
            let dBytes = max(0, currentBytes - lastBytes)
            let instantMbps = (Double(dBytes) * 8.0 / dt) / 1_000_000.0
            lastBytes = currentBytes
            lastTime = now

            if elapsed >= warmupSeconds && !warmupCaptured {
                warmupBytes = currentBytes
                warmupCaptured = true
            }

            // Smooth live display
            if elapsed >= 0.3 {
                liveDownloadMbps = liveDownloadMbps == 0 ? instantMbps : (liveDownloadMbps * 0.55 + instantMbps * 0.45)
                peakMbps = max(peakMbps, instantMbps)
                if warmupCaptured {
                    sustainedSamples.append(instantMbps)
                }
                liveHistorySamples.append(TimeSeriesSample(timestamp: .now, primary: liveDownloadMbps, secondary: liveUploadMbps))
                if liveHistorySamples.count > 80 { liveHistorySamples.removeFirst() }
            }

            progress = 0.14 + min(elapsed / totalDuration, 1.0) * 0.44

            let allDone = tasks.allSatisfy { $0.state == .completed || $0.state == .canceling }
            if elapsed >= totalDuration || (allDone && elapsed >= 2.0) {
                break
            }
        }

        tasks.forEach { $0.cancel() }

        let endTime = CFAbsoluteTimeGetCurrent()
        let finalBytes = counter.value()
        let measuredTime = max(0.5, endTime - startTime - (warmupCaptured ? warmupSeconds : 0))
        let measuredBytes = max(0, finalBytes - (warmupCaptured ? warmupBytes : 0))
        let overallMbps = (Double(measuredBytes) * 8.0 / measuredTime) / 1_000_000.0

        // Blend trimmed sustained average with overall bytes/time for accuracy
        let sustained: Double
        if sustainedSamples.count >= 6 {
            let trimmed = sustainedSamples.sorted().dropFirst(max(1, sustainedSamples.count / 10))
            let avg = trimmed.reduce(0, +) / Double(trimmed.count)
            sustained = max(overallMbps, avg * 0.92)
        } else {
            sustained = overallMbps
        }

        return (sustained, max(peakMbps, sustained))
    }

    private func measureUpload() async -> (sustained: Double, peak: Double) {
        let counter = ByteCounterBox()
        let delegate = SpeedStreamDelegate(counter: counter)
        let session = makeSession(delegate: delegate)

        let streamCount = 3
        let payloadSize = 12_000_000 // 12 MB per stream
        let payload = Data(repeating: 0x5A, count: payloadSize)
        var tasks: [URLSessionUploadTask] = []

        for _ in 0..<streamCount {
            let url = URL(string: "https://speed.cloudflare.com/__up")!
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            let t = session.uploadTask(with: req, from: payload)
            tasks.append(t)
            t.resume()
        }

        let totalDuration: Double = 7.5
        let warmupSeconds: Double = 0.9
        let tickSeconds: Double = 0.15

        let startTime = CFAbsoluteTimeGetCurrent()
        var warmupBytes: Int64 = 0
        var warmupCaptured = false
        var lastBytes: Int64 = 0
        var lastTime = startTime
        var peakMbps: Double = 0
        var sustainedSamples: [Double] = []

        while true {
            if Task.isCancelled {
                tasks.forEach { $0.cancel() }
                return (0, 0)
            }
            try? await Task.sleep(nanoseconds: UInt64(tickSeconds * 1_000_000_000))
            let now = CFAbsoluteTimeGetCurrent()
            let elapsed = now - startTime
            let currentBytes = counter.value()

            let dt = max(0.05, now - lastTime)
            let dBytes = max(0, currentBytes - lastBytes)
            let instantMbps = (Double(dBytes) * 8.0 / dt) / 1_000_000.0
            lastBytes = currentBytes
            lastTime = now

            if elapsed >= warmupSeconds && !warmupCaptured {
                warmupBytes = currentBytes
                warmupCaptured = true
            }

            if elapsed >= 0.3 {
                liveUploadMbps = liveUploadMbps == 0 ? instantMbps : (liveUploadMbps * 0.55 + instantMbps * 0.45)
                peakMbps = max(peakMbps, instantMbps)
                if warmupCaptured && instantMbps > 0.05 {
                    sustainedSamples.append(instantMbps)
                }
                liveHistorySamples.append(TimeSeriesSample(timestamp: .now, primary: finalDownloadMbps, secondary: liveUploadMbps))
                if liveHistorySamples.count > 80 { liveHistorySamples.removeFirst() }
            }

            progress = 0.58 + min(elapsed / totalDuration, 1.0) * 0.42

            let allDone = tasks.allSatisfy { $0.state == .completed || $0.state == .canceling }
            if elapsed >= totalDuration || (allDone && elapsed >= 1.5) {
                break
            }
        }

        tasks.forEach { $0.cancel() }

        let endTime = CFAbsoluteTimeGetCurrent()
        let finalBytes = counter.value()
        let measuredTime = max(0.5, endTime - startTime - (warmupCaptured ? warmupSeconds : 0))
        let measuredBytes = max(0, finalBytes - (warmupCaptured ? warmupBytes : 0))
        let overallMbps = (Double(measuredBytes) * 8.0 / measuredTime) / 1_000_000.0

        let sustained: Double
        if sustainedSamples.count >= 5 {
            let trimmed = sustainedSamples.sorted().dropFirst(max(1, sustainedSamples.count / 10))
            let avg = trimmed.reduce(0, +) / Double(trimmed.count)
            sustained = max(overallMbps, avg * 0.90)
        } else {
            sustained = overallMbps
        }

        return (sustained, max(peakMbps, sustained))
    }
}
