import Foundation
import Darwin
import SystemConfiguration
import CoreWLAN

final class NetworkCollector: @unchecked Sendable {
    private struct InterfaceMeta {
        let bsdName: String
        let displayName: String
        let kind: NetworkInterfaceKind
    }

    private struct ByteCounter {
        var bytesIn: UInt64
        var bytesOut: UInt64
    }

    private let interfaceMeta: [String: InterfaceMeta]
    private var previousCounters: [String: ByteCounter] = [:]
    private var sessionCounters: [String: ByteCounter] = [:]
    private var peakDown: [String: Double] = [:]
    private var peakUp: [String: Double] = [:]
    private var lastSampleDate: Date?
    private var hasBaseline = false
    private let wifiClient = CWWiFiClient.shared()

    private var globalPeakDown: Double = 0
    private var globalPeakUp: Double = 0

    init() {
        var map: [String: InterfaceMeta] = [:]
        if let scInterfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] {
            for iface in scInterfaces {
                guard let bsd = SCNetworkInterfaceGetBSDName(iface) as String? else { continue }
                let type = SCNetworkInterfaceGetInterfaceType(iface) as String? ?? ""
                let localized = SCNetworkInterfaceGetLocalizedDisplayName(iface) as String? ?? bsd

                let kind: NetworkInterfaceKind
                if type == (kSCNetworkInterfaceTypeIEEE80211 as String) {
                    kind = .wifi
                } else if type == (kSCNetworkInterfaceTypeEthernet as String) {
                    kind = .ethernet
                } else if localized.localizedCaseInsensitiveContains("wi-fi") || localized.localizedCaseInsensitiveContains("airport") {
                    kind = .wifi
                } else if localized.localizedCaseInsensitiveContains("ethernet") || localized.localizedCaseInsensitiveContains("lan") {
                    kind = .ethernet
                } else {
                    kind = .other
                }
                map[bsd] = InterfaceMeta(bsdName: bsd, displayName: localized, kind: kind)
            }
        }
        self.interfaceMeta = map
    }

    func sample() -> NetworkSnapshot {
        var snap = NetworkSnapshot()
        let now = Date()
        let dt = lastSampleDate.map { max(0.1, now.timeIntervalSince($0)) } ?? 1.0

        // Query CoreWLAN for active Wi-Fi interface and live radio metrics
        let cwIface = wifiClient.interface()
        let wifiBSD = cwIface?.interfaceName
        var wifiDetails = WiFiDetails()
        if let cw = cwIface {
            let powered = cw.powerOn()
            let rssi = cw.rssiValue()
            let tx = cw.transmitRate()
            wifiDetails.isConnected = powered && (rssi < 0 || tx > 0)
            wifiDetails.ssid = cw.ssid()
            wifiDetails.bssid = cw.bssid()
            wifiDetails.rssi = rssi
            wifiDetails.noise = cw.noiseMeasurement()
            wifiDetails.transmitRateMbps = tx
            if let ch = cw.wlanChannel() {
                wifiDetails.channelNumber = ch.channelNumber
                switch ch.channelBand {
                case .band2GHz: wifiDetails.band = "2.4 GHz"
                case .band5GHz: wifiDetails.band = "5 GHz"
                case .band6GHz: wifiDetails.band = "6 GHz"
                default: wifiDetails.band = "—"
                }
            }
            wifiDetails.security = Self.securityLabel(cw.security())
        }
        snap.wifiDetails = wifiDetails

        // Read live interface stats & addresses via getifaddrs
        var statsByName: [String: NetworkInterfaceStats] = [:]
        var countersByName: [String: ByteCounter] = [:]

        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else {
            return snap
        }
        defer { freeifaddrs(first) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let ifa = current.pointee
            let name = String(cString: ifa.ifa_name)
            let flags = Int32(ifa.ifa_flags)

            // Skip loopback & irrelevant virtual tunnel noise unless active
            if (flags & IFF_LOOPBACK) != 0 {
                ptr = ifa.ifa_next
                continue
            }

            let meta = resolveMeta(for: name, wifiBSD: wifiBSD)
            var entry = statsByName[name] ?? NetworkInterfaceStats(
                id: name,
                displayName: meta.displayName,
                kind: meta.kind
            )
            entry.isUp = (flags & IFF_UP) != 0
            entry.isRunning = (flags & IFF_RUNNING) != 0

            if let addr = ifa.ifa_addr {
                let family = addr.pointee.sa_family
                if family == UInt8(AF_LINK) {
                    if let dataPtr = ifa.ifa_data {
                        let data = dataPtr.assumingMemoryBound(to: if_data.self).pointee
                        let bytesIn = UInt64(data.ifi_ibytes)
                        let bytesOut = UInt64(data.ifi_obytes)
                        countersByName[name] = ByteCounter(bytesIn: bytesIn, bytesOut: bytesOut)
                        entry.totalBytesIn = bytesIn
                        entry.totalBytesOut = bytesOut
                        if data.ifi_baudrate > 0 {
                            entry.linkSpeedMbps = Double(data.ifi_baudrate) / 1_000_000.0
                        }
                    }
                    // Extract MAC address
                    addr.withMemoryRebound(to: sockaddr_dl.self, capacity: 1) { sdlPtr in
                        let sdl = sdlPtr.pointee
                        if sdl.sdl_alen == 6 {
                            let start = Int(sdl.sdl_nlen)
                            withUnsafeBytes(of: sdl.sdl_data) { raw in
                                let bytes = (0..<6).map { raw[start + $0] }
                                let formatted = bytes.map { String(format: "%02x", $0) }.joined(separator: ":")
                                if formatted != "00:00:00:00:00:00" {
                                    entry.macAddress = formatted
                                }
                            }
                        }
                    }
                } else if family == UInt8(AF_INET) {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                        entry.ipv4Address = String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                    }
                } else if family == UInt8(AF_INET6) {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                        let ip6 = String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                        if !ip6.hasPrefix("fe80:") && entry.ipv6Address == nil {
                            entry.ipv6Address = ip6
                        }
                    }
                }
            }

            statsByName[name] = entry
            ptr = ifa.ifa_next
        }

        // Calculate rates & session totals
        for (name, counter) in countersByName {
            guard var entry = statsByName[name] else { continue }
            var session = sessionCounters[name] ?? ByteCounter(bytesIn: 0, bytesOut: 0)

            if hasBaseline, let prev = previousCounters[name] {
                let dIn = counter.bytesIn >= prev.bytesIn ? counter.bytesIn - prev.bytesIn : 0
                let dOut = counter.bytesOut >= prev.bytesOut ? counter.bytesOut - prev.bytesOut : 0

                let downRate = Double(dIn) / dt
                let upRate = Double(dOut) / dt
                entry.downloadBytesPerSec = downRate
                entry.uploadBytesPerSec = upRate

                session.bytesIn &+= dIn
                session.bytesOut &+= dOut
                peakDown[name] = max(peakDown[name] ?? 0, downRate)
                peakUp[name] = max(peakUp[name] ?? 0, upRate)
            }

            sessionCounters[name] = session
            entry.sessionBytesIn = session.bytesIn
            entry.sessionBytesOut = session.bytesOut
            entry.peakDownloadBytesPerSec = peakDown[name] ?? 0
            entry.peakUploadBytesPerSec = peakUp[name] ?? 0

            if entry.kind == .wifi && wifiDetails.transmitRateMbps > 0 {
                entry.linkSpeedMbps = wifiDetails.transmitRateMbps
            }

            statsByName[name] = entry
        }

        previousCounters = countersByName
        lastSampleDate = now
        hasBaseline = true

        // Pick best Wi-Fi and best Ethernet interfaces
        let wifiCandidates = statsByName.values.filter { $0.kind == .wifi }
        let ethernetCandidates = statsByName.values.filter { $0.kind == .ethernet }
        let others = statsByName.values
            .filter { $0.kind == .other && ($0.isRunning || $0.ipv4Address != nil || $0.sessionBytesIn > 0 || $0.sessionBytesOut > 0) }
            .sorted { ($0.downloadBytesPerSec + $0.uploadBytesPerSec) > ($1.downloadBytesPerSec + $1.uploadBytesPerSec) }

        snap.wifi = wifiCandidates.sorted { score($0) > score($1) }.first
        snap.ethernet = ethernetCandidates.sorted { score($0) > score($1) }.first
        snap.otherInterfaces = others

        // Combined across Wi-Fi + Ethernet (plus active VPN/bridge if needed — avoid double counting physical + utun)
        let primaryList = [snap.wifi, snap.ethernet].compactMap { $0 }
        let combinedDown = primaryList.reduce(0.0) { $0 + $1.downloadBytesPerSec }
        let combinedUp = primaryList.reduce(0.0) { $0 + $1.uploadBytesPerSec }
        snap.combinedDownloadBps = combinedDown
        snap.combinedUploadBps = combinedUp
        snap.sessionTotalIn = primaryList.reduce(0) { $0 &+ $1.sessionBytesIn }
        snap.sessionTotalOut = primaryList.reduce(0) { $0 &+ $1.sessionBytesOut }

        globalPeakDown = max(globalPeakDown, combinedDown)
        globalPeakUp = max(globalPeakUp, combinedUp)
        snap.peakDownloadBps = globalPeakDown
        snap.peakUploadBps = globalPeakUp

        if let eth = snap.ethernet, eth.isUp && eth.isRunning && eth.ipv4Address != nil {
            snap.primaryKind = .ethernet
        } else if let wifi = snap.wifi, wifi.isUp && wifi.isRunning && wifi.ipv4Address != nil {
            snap.primaryKind = .wifi
        } else if snap.ethernet != nil {
            snap.primaryKind = .ethernet
        } else if snap.wifi != nil {
            snap.primaryKind = .wifi
        }

        return snap
    }

    private func resolveMeta(for bsdName: String, wifiBSD: String?) -> InterfaceMeta {
        if let meta = interfaceMeta[bsdName] {
            return meta
        }
        if let wifiBSD, bsdName == wifiBSD {
            return InterfaceMeta(bsdName: bsdName, displayName: "Wi-Fi", kind: .wifi)
        }
        if bsdName == "en0" && wifiBSD == nil {
            // Heuristic when SCNetworkInterfaceCopyAll returns empty (e.g. restricted sandbox)
            return InterfaceMeta(bsdName: bsdName, displayName: "Ethernet / Primary", kind: .ethernet)
        }
        if bsdName == "en1" && wifiBSD == nil {
            return InterfaceMeta(bsdName: bsdName, displayName: "Wi-Fi (en1)", kind: .wifi)
        }
        if bsdName.hasPrefix("en") {
            return InterfaceMeta(bsdName: bsdName, displayName: "Ethernet (\(bsdName))", kind: .ethernet)
        }
        if bsdName.hasPrefix("utun") {
            return InterfaceMeta(bsdName: bsdName, displayName: "VPN / Tunnel (\(bsdName))", kind: .other)
        }
        if bsdName.hasPrefix("awdl") {
            return InterfaceMeta(bsdName: bsdName, displayName: "AirDrop Link (\(bsdName))", kind: .other)
        }
        return InterfaceMeta(bsdName: bsdName, displayName: bsdName, kind: .other)
    }

    private func score(_ stats: NetworkInterfaceStats) -> Int {
        var s = 0
        if stats.ipv4Address != nil { s += 100 }
        if stats.isRunning { s += 50 }
        if stats.isUp { s += 20 }
        if stats.downloadBytesPerSec + stats.uploadBytesPerSec > 0 { s += 30 }
        if stats.totalBytesIn + stats.totalBytesOut > 0 { s += 10 }
        if stats.id == "en0" || stats.id == "en1" { s += 5 }
        return s
    }

    private static func securityLabel(_ sec: CWSecurity) -> String {
        switch sec {
        case .none: return "Open"
        case .WEP: return "WEP"
        case .wpaPersonal, .wpaPersonalMixed: return "WPA"
        case .wpa2Personal: return "WPA2"
        case .personal: return "WPA2/3"
        case .wpa3Personal, .wpa3Transition: return "WPA3"
        case .wpaEnterprise, .wpa2Enterprise, .wpa3Enterprise, .enterprise: return "Enterprise"
        default: return "Encrypted"
        }
    }
}
