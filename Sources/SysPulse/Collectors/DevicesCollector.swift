import Foundation
import IOKit
import AppKit
import CoreGraphics
import CoreAudio

/// Detects connected peripherals & reads genuine live telemetry using zero-sudo macOS APIs:
/// - USB: IOKit `IOUSBHostDevice` (fast live polling: speed, bus power, VID:PID, serial, vendor)
/// - HID Batteries: IOKit `AppleDeviceManagementHIDEventService` (live battery % for Apple/BT peripherals)
/// - Displays: `CGGetActiveDisplayList` + `NSScreen` (resolution, refresh rate Hz, scale, Retina)
/// - Audio: `CoreAudio` `kAudioHardwarePropertyDevices` (sample rate, channels, transport, volume/mute)
/// - Bluetooth / Thunderbolt / Display Names: periodic background `system_profiler -json` enrichment
/// - External Drives: cross-linked directly from `DiskSnapshot` (live R/W speed, thermals, SMART)
final class DevicesCollector: @unchecked Sendable {
    private let lock = NSLock()
    private let scanQueue = DispatchQueue(label: "com.syspulse.devicescan", qos: .utility)

    private var cachedBluetooth: [ConnectedDevice] = []
    private var cachedThunderbolt: [ConnectedDevice] = []
    private var cachedDisplayMeta: [CGDirectDisplayID: DisplayMeta] = [:]
    private var lastDeepScan: Date = .distantPast
    private var deepScanInFlight = false
    private var forceNextDeepScan = false

    private struct DisplayMeta {
        var name: String
        var connectionType: String
        var vendorName: String?
    }

    func requestDeepRefresh() {
        lock.lock()
        forceNextDeepScan = true
        lastDeepScan = .distantPast
        lock.unlock()
    }

    func sample(disks: [PhysicalDiskInfo]) -> DevicesSnapshot {
        let now = Date()

        lock.lock()
        let shouldScan = !deepScanInFlight && (forceNextDeepScan || now.timeIntervalSince(lastDeepScan) >= 12.0)
        if shouldScan {
            deepScanInFlight = true
            forceNextDeepScan = false
            lastDeepScan = now
        }
        let btCached = cachedBluetooth
        let tbCached = cachedThunderbolt
        let dispMeta = cachedDisplayMeta
        let lastScan = lastDeepScan == .distantPast ? nil : lastDeepScan
        let scanning = deepScanInFlight
        lock.unlock()

        if shouldScan {
            scanQueue.async { [weak self] in
                self?.performDeepScan()
            }
        }

        // Fast live passes (run cleanly without root)
        let hidBatteries = readHIDBatteries()
        let usbDevices = readUSBDevices()
        let displayDevices = readDisplays(metaMap: dispMeta)
        let audioDevices = readAudioDevices()
        let externalDrives = mapExternalDrives(disks: disks)

        // Merge live HID battery % into matching Bluetooth devices
        let enrichedBT = btCached.map { bt -> ConnectedDevice in
            var copy = bt
            if copy.batteryPercent == nil {
                if let match = matchBattery(for: bt.name, mac: bt.macAddress, in: hidBatteries) {
                    copy.batteryPercent = match
                }
            }
            return copy
        }

        var all: [ConnectedDevice] = []
        all.append(contentsOf: enrichedBT)
        all.append(contentsOf: externalDrives)
        all.append(contentsOf: tbCached)
        all.append(contentsOf: usbDevices)
        all.append(contentsOf: displayDevices)
        all.append(contentsOf: audioDevices)

        // Deduplicate by id
        var seen = Set<String>()
        var unique: [ConnectedDevice] = []
        for dev in all {
            if seen.insert(dev.id).inserted {
                unique.append(dev)
            }
        }

        return DevicesSnapshot(
            devices: unique,
            lastDeepScan: lastScan,
            isScanning: scanning
        )
    }

    // MARK: - USB Devices (IOKit IOUSBHostDevice)

    private func readUSBDevices() -> [ConnectedDevice] {
        var result: [ConnectedDevice] = []
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IOUSBHostDevice"),
            &iterator
        ) == KERN_SUCCESS else {
            return result
        }
        defer { IOObjectRelease(iterator) }

        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var propsRef: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dict = propsRef?.takeRetainedValue() as? [String: Any] else { continue }

            let productName = cleanString(dict["USB Product Name"] as? String)
                ?? cleanString(dict["kUSBProductString"] as? String)
                ?? cleanString(dict["Product"] as? String)
                ?? "USB Device"
            let vendorName = cleanString(dict["USB Vendor Name"] as? String)
                ?? cleanString(dict["kUSBVendorString"] as? String)
            let serial = cleanString(dict["USB Serial Number"] as? String)
                ?? cleanString(dict["kUSBSerialNumberString"] as? String)
            let vendorID = (dict["idVendor"] as? NSNumber)?.intValue
            let productID = (dict["idProduct"] as? NSNumber)?.intValue
            let locationID = (dict["locationID"] as? NSNumber)?.uint64Value ?? 0
            let deviceClass = (dict["bDeviceClass"] as? NSNumber)?.intValue ?? 0
            let bcdDevice = (dict["bcdDevice"] as? NSNumber)?.intValue
            let busCurrentMa = (dict["kUSBMaAllocated"] as? NSNumber)?.intValue
                ?? (dict["RequestedPower"] as? NSNumber)?.intValue
                ?? ((dict["bMaxPower"] as? NSNumber)?.intValue).map { $0 * 2 }

            // Decode USB speed code (IOKit IOUSBDeviceSpeed)
            let speedRaw = (dict["Device Speed"] as? NSNumber)?.intValue ?? (dict["UsbDeviceSpeed"] as? NSNumber)?.intValue
            let speedTuple = decodeUSBSpeed(speedRaw)

            let isHubOrInternal = isLikelyInternalOrHub(name: productName, vendor: vendorName, deviceClass: deviceClass)
            let vidPid = (vendorID != nil && productID != nil)
                ? String(format: "%04x:%04x", vendorID!, productID!)
                : nil

            var extras: [DeviceMetricPair] = []
            if let vidPid { extras.append(DeviceMetricPair(label: "VID:PID", value: vidPid)) }
            if locationID > 0 { extras.append(DeviceMetricPair(label: "Location ID", value: String(format: "0x%llx", locationID))) }
            if let bcd = bcdDevice, bcd > 0 {
                let major = (bcd >> 8) & 0xFF
                let minor = (bcd >> 4) & 0x0F
                let patch = bcd & 0x0F
                extras.append(DeviceMetricPair(label: "BCD Version", value: "\(major).\(minor)\(patch)"))
            }
            extras.append(DeviceMetricPair(label: "Device Class", value: usbClassName(deviceClass)))

            let powerText: String? = {
                guard let ma = busCurrentMa, ma > 0 else { return nil }
                let watts = (Double(ma) / 1000.0) * 5.0
                return String(format: "%d mA (%.1f W)", ma, watts)
            }()

            let sym = usbSymbol(name: productName, deviceClass: deviceClass)
            let fw = bcdDevice.flatMap { $0 > 0 ? String(format: "%x.%02x", ($0 >> 8) & 0xFF, $0 & 0xFF) : nil }

            result.append(ConnectedDevice(
                id: "usb-\(locationID)-\(vidPid ?? productName)",
                name: productName,
                category: .usb,
                subtitle: [vendorName, speedTuple.short].compactMap { $0 }.joined(separator: " • "),
                symbol: sym,
                isConnected: true,
                isInternalOrHub: isHubOrInternal,
                vendor: vendorName,
                connectionLabel: speedTuple.full,
                linkSpeedText: speedTuple.short,
                powerDrawText: powerText,
                serialNumber: serial,
                firmwareVersion: fw,
                vendorProductID: vidPid,
                extraDetails: extras
            ))
        }

        return result.sorted { a, b in
            if a.isInternalOrHub != b.isInternalOrHub { return !a.isInternalOrHub }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    private func decodeUSBSpeed(_ raw: Int?) -> (short: String, full: String) {
        switch raw {
        case 0: return ("1.5 Mbps", "USB 1.0 Low Speed (1.5 Mbps)")
        case 1: return ("12 Mbps", "USB 1.1 Full Speed (12 Mbps)")
        case 2: return ("480 Mbps", "USB 2.0 High Speed (480 Mbps)")
        case 3: return ("5 Gbps", "USB 3.0 SuperSpeed (5 Gbps)")
        case 4: return ("10 Gbps", "USB 3.1 SuperSpeed+ (10 Gbps)")
        case 5: return ("20 Gbps", "USB 3.2 Gen 2x2 (20 Gbps)")
        default: return ("USB", "USB Connected")
        }
    }

    private func isLikelyInternalOrHub(name: String, vendor: String?, deviceClass: Int) -> Bool {
        let lower = name.lowercased()
        let vLower = (vendor ?? "").lowercased()
        if deviceClass == 9 { return true } // USB Hub
        if lower.contains("root hub") || lower.contains("usb hub") || lower.contains("xhci") || lower.contains("ehci") {
            return true
        }
        if lower.contains("touch bar") || lower.contains("ambient light") || lower.contains("apple t2") || lower.contains("ibridge") {
            return true
        }
        if vLower.contains("apple") && (lower.contains("internal") || lower.contains("bluetooth host") || lower.contains("headset")) {
            return true
        }
        return false
    }

    private func usbClassName(_ code: Int) -> String {
        switch code {
        case 0: return "Composite / Interface"
        case 1: return "Audio"
        case 2: return "Communications"
        case 3: return "HID (Input)"
        case 6: return "Imaging / Camera"
        case 7: return "Printer"
        case 8: return "Mass Storage"
        case 9: return "Hub"
        case 14: return "Video / Webcam"
        case 239: return "Miscellaneous"
        default: return "Class \(code)"
        }
    }

    private func usbSymbol(name: String, deviceClass: Int) -> String {
        let l = name.lowercased()
        if l.contains("iphone") || l.contains("ipad") { return "iphone" }
        if l.contains("android") || l.contains("pixel") || l.contains("galaxy") { return "smartphone" }
        if l.contains("keyboard") { return "keyboard" }
        if l.contains("mouse") { return "computermouse" }
        if l.contains("trackpad") { return "rectangle.and.hand.point.up.left" }
        if l.contains("cam") || deviceClass == 14 { return "web.camera" }
        if l.contains("mic") || l.contains("yeti") || l.contains("scarlett") { return "mic.fill" }
        if l.contains("headphone") || l.contains("audio") || l.contains("dac") || deviceClass == 1 { return "headphones" }
        if l.contains("ssd") || l.contains("hdd") || l.contains("flash") || l.contains("drive") || deviceClass == 8 { return "externaldrive.fill" }
        if l.contains("ethernet") || l.contains("lan") { return "network" }
        if l.contains("hub") || deviceClass == 9 { return "point.3.connected.trianglepath.dotted" }
        if l.contains("print") || deviceClass == 7 { return "printer.fill" }
        if l.contains("controller") || l.contains("gamepad") || l.contains("xbox") || l.contains("dualsense") { return "gamecontroller.fill" }
        return "cable.connector"
    }

    // MARK: - HID Peripheral Live Batteries

    private struct HIDBatteryInfo {
        var name: String
        var address: String?
        var percent: Int
    }

    private func readHIDBatteries() -> [HIDBatteryInfo] {
        var list: [HIDBatteryInfo] = []
        let classes = ["AppleDeviceManagementHIDEventService", "IOBluetoothHIDDriver", "BNBTrackpadDevice", "AppleHSBluetoothDevice"]
        for cls in classes {
            var iterator: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(cls), &iterator) == KERN_SUCCESS else {
                continue
            }
            defer { IOObjectRelease(iterator) }
            while case let service = IOIteratorNext(iterator), service != 0 {
                defer { IOObjectRelease(service) }
                var propsRef: Unmanaged<CFMutableDictionary>?
                guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                      let dict = propsRef?.takeRetainedValue() as? [String: Any] else { continue }
                guard let pct = (dict["BatteryPercent"] as? NSNumber)?.intValue, (0...100).contains(pct) else {
                    continue
                }
                let name = cleanString(dict["Product"] as? String)
                    ?? cleanString(dict["DeviceName"] as? String)
                    ?? cls
                let addr = cleanString(dict["DeviceAddress"] as? String)?.lowercased()
                list.append(HIDBatteryInfo(name: name, address: addr, percent: pct))
            }
        }
        return list
    }

    private func matchBattery(for name: String, mac: String?, in list: [HIDBatteryInfo]) -> Int? {
        if let mac = mac?.lowercased() {
            let normMac = mac.replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "")
            if let hit = list.first(where: {
                guard let a = $0.address else { return false }
                return a.replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "") == normMac
            }) {
                return hit.percent
            }
        }
        let target = name.lowercased()
        return list.first {
            let n = $0.name.lowercased()
            return n == target || n.contains(target) || target.contains(n)
        }?.percent
    }

    // MARK: - Displays (CoreGraphics + NSScreen)

    private func readDisplays(metaMap: [CGDirectDisplayID: DisplayMeta]) -> [ConnectedDevice] {
        var displayCount: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &displayCount) == .success, displayCount > 0 else {
            return []
        }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        guard CGGetActiveDisplayList(displayCount, &ids, &displayCount) == .success else {
            return []
        }

        let screensByID: [CGDirectDisplayID: NSScreen] = Dictionary(
            uniqueKeysWithValues: NSScreen.screens.compactMap { screen -> (CGDirectDisplayID, NSScreen)? in
                guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                    return nil
                }
                return (CGDirectDisplayID(num.uint32Value), screen)
            }
        )

        var result: [ConnectedDevice] = []
        for id in ids {
            let isBuiltIn = CGDisplayIsBuiltin(id) != 0
            let isMain = CGDisplayIsMain(id) != 0
            let mode = CGDisplayCopyDisplayMode(id)
            let pixelW = mode?.pixelWidth ?? Int(CGDisplayPixelsWide(id))
            let pixelH = mode?.pixelHeight ?? Int(CGDisplayPixelsHigh(id))
            let logicalW = mode?.width ?? pixelW
            let logicalH = mode?.height ?? pixelH
            let refreshHz = mode?.refreshRate ?? 0
            let scale = screensByID[id]?.backingScaleFactor ?? (pixelW > logicalW ? 2.0 : 1.0)
            let screenName = screensByID[id]?.localizedName
            let meta = metaMap[id]
            let displayName = meta?.name ?? screenName ?? (isBuiltIn ? "Built-In Display" : "External Display (\(id))")

            let vendorNum = CGDisplayVendorNumber(id)
            let modelNum = CGDisplayModelNumber(id)
            let serialNum = CGDisplaySerialNumber(id)

            let resText = "\(pixelW) × \(pixelH)"
            let hzText = refreshHz > 0 ? String(format: "%.0f Hz", refreshHz) : "Variable"
            let conn = meta?.connectionType ?? (isBuiltIn ? "Built-In" : "External")

            var extras: [DeviceMetricPair] = [
                DeviceMetricPair(label: "Native Pixels", value: resText),
                DeviceMetricPair(label: "Logical Scaled", value: "\(logicalW) × \(logicalH)"),
                DeviceMetricPair(label: "Scale Factor", value: scale >= 2 ? String(format: "%.0fx Retina", scale) : String(format: "%.1fx", scale)),
                DeviceMetricPair(label: "Role", value: isMain ? "Primary Display" : "Secondary Display"),
                DeviceMetricPair(label: "Vendor / Model", value: String(format: "0x%04x / 0x%04x", vendorNum, modelNum))
            ]
            if let screen = screensByID[id], #available(macOS 12.0, *) {
                let maxHz = screen.maximumFramesPerSecond
                if maxHz > 0 {
                    extras.append(DeviceMetricPair(label: "Max Refresh", value: "\(maxHz) Hz"))
                }
            }

            result.append(ConnectedDevice(
                id: "display-\(id)",
                name: displayName,
                category: .display,
                subtitle: "\(resText) • \(hzText) • \(conn)",
                symbol: isBuiltIn ? "laptopcomputer" : "display",
                isConnected: true,
                isInternalOrHub: false,
                vendor: meta?.vendorName ?? (isBuiltIn ? "Apple" : nil),
                connectionLabel: conn,
                linkSpeedText: hzText,
                serialNumber: serialNum > 0 ? String(serialNum) : nil,
                resolutionText: resText,
                refreshRateHz: refreshHz > 0 ? refreshHz : nil,
                extraDetails: extras
            ))
        }
        return result
    }

    // MARK: - Audio Devices (CoreAudio)

    private func readAudioDevices() -> [ConnectedDevice] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr, size > 0 else {
            return []
        }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var deviceIDs = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceIDs) == noErr else {
            return []
        }

        var result: [ConnectedDevice] = []
        for devID in deviceIDs {
            let name = audioStringProperty(deviceID: devID, selector: kAudioObjectPropertyName) ?? "Audio Device"
            let manufacturer = audioStringProperty(deviceID: devID, selector: kAudioObjectPropertyManufacturer)
            let transportRaw = audioUInt32Property(deviceID: devID, selector: kAudioDevicePropertyTransportType) ?? 0
            let transport = decodeAudioTransport(transportRaw)
            let sampleRate = audioDoubleProperty(deviceID: devID, selector: kAudioDevicePropertyNominalSampleRate)
            let inChannels = audioChannelCount(deviceID: devID, scope: kAudioObjectPropertyScopeInput)
            let outChannels = audioChannelCount(deviceID: devID, scope: kAudioObjectPropertyScopeOutput)
            let volume = audioVolumePercent(deviceID: devID)
            let muted = audioMuted(deviceID: devID)

            let isVirtual = (transport == "Virtual" || transport == "Aggregate")
            let dirLabel: String = {
                if inChannels > 0 && outChannels > 0 { return "\(inChannels) In / \(outChannels) Out" }
                if outChannels > 0 { return "Output (\(outChannels) ch)" }
                if inChannels > 0 { return "Input (\(inChannels) ch)" }
                return "Audio"
            }()

            let srText = sampleRate.map { String(format: "%.1f kHz", $0 / 1000.0) }
            var extras: [DeviceMetricPair] = [
                DeviceMetricPair(label: "Transport", value: transport),
                DeviceMetricPair(label: "Channels", value: dirLabel)
            ]
            if let srText { extras.append(DeviceMetricPair(label: "Sample Rate", value: srText)) }
            if let volume { extras.append(DeviceMetricPair(label: "Output Volume", value: muted == true ? "\(volume)% (Muted)" : "\(volume)%")) }

            let sym: String = {
                if inChannels > 0 && outChannels == 0 { return "mic.fill" }
                if transport == "Bluetooth" { return "headphones" }
                if transport == "HDMI" || transport == "DisplayPort" { return "tv.and.mediabox" }
                if transport == "AirPlay" { return "airplayaudio" }
                return "speaker.wave.2.fill"
            }()

            result.append(ConnectedDevice(
                id: "audio-\(devID)-\(name)",
                name: name,
                category: .audio,
                subtitle: [transport, dirLabel, srText].compactMap { $0 }.joined(separator: " • "),
                symbol: sym,
                isConnected: true,
                isInternalOrHub: isVirtual,
                vendor: cleanString(manufacturer),
                connectionLabel: transport,
                linkSpeedText: srText,
                sampleRateHz: sampleRate,
                inputChannels: inChannels,
                outputChannels: outChannels,
                volumePercent: volume,
                isMuted: muted,
                extraDetails: extras
            ))
        }
        return result
    }

    private func audioStringProperty(deviceID: AudioObjectID, selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfStr: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &cfStr) == noErr,
              let value = cfStr?.takeRetainedValue() as String? else {
            return nil
        }
        return cleanString(value)
    }

    private func audioUInt32Property(deviceID: AudioObjectID, selector: AudioObjectPropertySelector) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var val: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &val) == noErr else { return nil }
        return val
    }

    private func audioDoubleProperty(deviceID: AudioObjectID, selector: AudioObjectPropertySelector) -> Double? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var val: Double = 0
        var size = UInt32(MemoryLayout<Double>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &val) == noErr else { return nil }
        return val
    }

    private func audioChannelCount(deviceID: AudioObjectID, scope: AudioObjectPropertyScope) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr, size >= MemoryLayout<AudioBufferList>.size else {
            return 0
        }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let listPtr = raw.assumingMemoryBound(to: AudioBufferList.self)
        let buffers = UnsafeMutableAudioBufferListPointer(listPtr)
        return buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private func audioVolumePercent(deviceID: AudioObjectID) -> Int? {
        for element: AudioObjectPropertyElement in [kAudioObjectPropertyElementMain, 1] {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: element
            )
            guard AudioObjectHasProperty(deviceID, &address) else { continue }
            var val: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &val) == noErr {
                return Int((min(max(val, 0), 1) * 100.0).rounded())
            }
        }
        return nil
    }

    private func audioMuted(deviceID: AudioObjectID) -> Bool? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }
        var val: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &val) == noErr else { return nil }
        return val != 0
    }

    private func decodeAudioTransport(_ type: UInt32) -> String {
        switch type {
        case kAudioDeviceTransportTypeBuiltIn: return "Built-In"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "Bluetooth"
        case kAudioDeviceTransportTypeUSB: return "USB"
        case kAudioDeviceTransportTypeHDMI: return "HDMI"
        case kAudioDeviceTransportTypeDisplayPort: return "DisplayPort"
        case kAudioDeviceTransportTypeAirPlay: return "AirPlay"
        case kAudioDeviceTransportTypeThunderbolt: return "Thunderbolt"
        case kAudioDeviceTransportTypeVirtual: return "Virtual"
        case kAudioDeviceTransportTypeAggregate: return "Aggregate"
        default: return "Audio"
        }
    }

    // MARK: - External Storage Drives (cross-linked to DiskCollector live telemetry)

    private func mapExternalDrives(disks: [PhysicalDiskInfo]) -> [ConnectedDevice] {
        disks.filter { !$0.isInternal && !$0.isVirtual }.map { d in
            let rw = "R \(ByteFormatter.diskSpeed(d.readBytesPerSec)) • W \(ByteFormatter.diskSpeed(d.writeBytesPerSec))"
            var extras: [DeviceMetricPair] = [
                DeviceMetricPair(label: "Disk ID", value: d.id),
                DeviceMetricPair(label: "Capacity", value: ByteFormatter.bytesDecimal(d.totalBytes)),
                DeviceMetricPair(label: "Live Speed", value: rw),
                DeviceMetricPair(label: "SMART Status", value: d.smartStatus),
                DeviceMetricPair(label: "Health", value: d.healthState.rawValue)
            ]
            if let temp = d.temperatureCelsius {
                extras.append(DeviceMetricPair(label: "Temperature", value: String(format: "%.1f °C", temp)))
            }
            return ConnectedDevice(
                id: "extdisk-\(d.id)",
                name: d.model,
                category: .storage,
                subtitle: "\(d.protocolName) \(d.mediumType) • \(ByteFormatter.bytesDecimal(d.totalBytes)) • \(rw)",
                symbol: "externaldrive.fill",
                isConnected: true,
                isInternalOrHub: false,
                connectionLabel: "\(d.protocolName) \(d.mediumType)",
                linkSpeedText: rw,
                temperatureCelsius: d.temperatureCelsius,
                linkedDiskID: d.id,
                extraDetails: extras
            )
        }
    }

    // MARK: - Background Deep Scan (system_profiler JSON)

    private func performDeepScan() {
        defer {
            lock.lock()
            deepScanInFlight = false
            lock.unlock()
        }

        let bt = scanBluetooth()
        let tb = scanThunderbolt()
        let disp = scanDisplayMetadata()

        lock.lock()
        cachedBluetooth = bt
        cachedThunderbolt = tb
        cachedDisplayMeta = disp
        lastDeepScan = Date()
        lock.unlock()
    }

    private func scanBluetooth() -> [ConnectedDevice] {
        guard let json = runSystemProfilerJSON(dataType: "SPBluetoothDataType"),
              let roots = json["SPBluetoothDataType"] as? [[String: Any]] else {
            return []
        }

        var devices: [ConnectedDevice] = []
        for root in roots {
            guard let connectedList = root["device_connected"] as? [[String: Any]] else { continue }
            for item in connectedList {
                for (name, rawValue) in item {
                    guard let info = rawValue as? [String: Any] else { continue }
                    let mac = cleanString(info["device_address"] as? String)
                    let vendor = cleanString(info["device_vendorID"] as? String)
                    let productID = cleanString(info["device_productID"] as? String)
                    let firmware = cleanString(info["device_firmwareVersion"] as? String)
                    let minorType = cleanString(info["device_minorType"] as? String) ?? "Bluetooth Device"
                    let rssi = parseInt(info["device_rssi"])

                    let mainBat = parsePercent(info["device_batteryLevelMain"] ?? info["device_batteryPercent"])
                    let leftBat = parsePercent(info["device_batteryLevelLeft"])
                    let rightBat = parsePercent(info["device_batteryLevelRight"])
                    let caseBat = parsePercent(info["device_batteryLevelCase"])

                    var extras: [DeviceMetricPair] = [
                        DeviceMetricPair(label: "Device Type", value: minorType)
                    ]
                    if let rssi { extras.append(DeviceMetricPair(label: "Signal (RSSI)", value: "\(rssi) dBm")) }
                    if let mainBat { extras.append(DeviceMetricPair(label: "Battery", value: "\(mainBat)%")) }
                    if let leftBat { extras.append(DeviceMetricPair(label: "Left Battery", value: "\(leftBat)%")) }
                    if let rightBat { extras.append(DeviceMetricPair(label: "Right Battery", value: "\(rightBat)%")) }
                    if let caseBat { extras.append(DeviceMetricPair(label: "Case Battery", value: "\(caseBat)%")) }
                    if let fw = firmware { extras.append(DeviceMetricPair(label: "Firmware", value: fw)) }

                    let vidPid: String? = {
                        if let v = vendor, let p = productID { return "\(v):\(p)" }
                        return vendor ?? productID
                    }()

                    var subParts: [String] = [minorType]
                    if let mainBat { subParts.append("\(mainBat)%") }
                    else if let l = leftBat, let r = rightBat { subParts.append("L \(l)% / R \(r)%") }
                    if let rssi { subParts.append("\(rssi) dBm") }

                    devices.append(ConnectedDevice(
                        id: "bt-\(mac ?? name)",
                        name: name,
                        category: .bluetooth,
                        subtitle: subParts.joined(separator: " • "),
                        symbol: bluetoothSymbol(name: name, minorType: minorType),
                        isConnected: true,
                        isInternalOrHub: false,
                        vendor: cleanString(info["device_manufacturer"] as? String),
                        connectionLabel: "Bluetooth",
                        linkSpeedText: rssi.map { "\($0) dBm" },
                        batteryPercent: mainBat,
                        batteryLeftPercent: leftBat,
                        batteryRightPercent: rightBat,
                        batteryCasePercent: caseBat,
                        rssiDbm: rssi,
                        macAddress: mac,
                        firmwareVersion: firmware,
                        vendorProductID: vidPid,
                        extraDetails: extras
                    ))
                }
            }
        }
        return devices
    }

    private func bluetoothSymbol(name: String, minorType: String) -> String {
        let s = (name + " " + minorType).lowercased()
        if s.contains("airpods") { return "airpodspro" }
        if s.contains("headphone") || s.contains("headset") || s.contains("beats") || s.contains("earbud") || s.contains("sony wh") {
            return "headphones"
        }
        if s.contains("keyboard") { return "keyboard" }
        if s.contains("mouse") { return "computermouse" }
        if s.contains("trackpad") { return "rectangle.and.hand.point.up.left" }
        if s.contains("gamepad") || s.contains("controller") || s.contains("joystick") { return "gamecontroller.fill" }
        if s.contains("speaker") || s.contains("audio") { return "hifispeaker.fill" }
        if s.contains("iphone") || s.contains("phone") { return "iphone" }
        if s.contains("watch") { return "applewatch" }
        return "wave.3.right"
    }

    private func scanThunderbolt() -> [ConnectedDevice] {
        guard let json = runSystemProfilerJSON(dataType: "SPThunderboltDataType"),
              let buses = json["SPThunderboltDataType"] as? [[String: Any]] else {
            return []
        }

        var devices: [ConnectedDevice] = []
        for bus in buses {
            guard let items = bus["_items"] as? [[String: Any]] else { continue }
            for item in items {
                let name = cleanString(item["device_name_key"] as? String)
                    ?? cleanString(item["_name"] as? String)
                    ?? "Thunderbolt Device"
                let vendor = cleanString(item["vendor_name_key"] as? String)
                let mode = cleanString(item["mode_key"] as? String) ?? "Thunderbolt / USB4"
                let speed = cleanString(item["current_speed_key"] as? String)
                let uid = cleanString(item["domain_uuid_key"] as? String) ?? cleanString(item["device_id_key"] as? String)
                let fw = cleanString(item["device_revision_key"] as? String)

                var extras: [DeviceMetricPair] = [
                    DeviceMetricPair(label: "Mode", value: mode)
                ]
                if let speed { extras.append(DeviceMetricPair(label: "Link Speed", value: speed)) }
                if let fw { extras.append(DeviceMetricPair(label: "Firmware", value: fw)) }
                if let uid { extras.append(DeviceMetricPair(label: "UUID / ID", value: uid)) }

                devices.append(ConnectedDevice(
                    id: "tb-\(uid ?? name)",
                    name: name,
                    category: .thunderbolt,
                    subtitle: [vendor, mode, speed].compactMap { $0 }.joined(separator: " • "),
                    symbol: "bolt.horizontal.fill",
                    isConnected: true,
                    isInternalOrHub: false,
                    vendor: vendor,
                    connectionLabel: mode,
                    linkSpeedText: speed,
                    serialNumber: uid,
                    firmwareVersion: fw,
                    extraDetails: extras
                ))
            }
        }
        return devices
    }

    private func scanDisplayMetadata() -> [CGDirectDisplayID: DisplayMeta] {
        guard let json = runSystemProfilerJSON(dataType: "SPDisplaysDataType"),
              let gpus = json["SPDisplaysDataType"] as? [[String: Any]] else {
            return [:]
        }
        var map: [CGDirectDisplayID: DisplayMeta] = [:]
        for gpu in gpus {
            guard let ndrvs = gpu["spdisplays_ndrvs"] as? [[String: Any]] else { continue }
            for disp in ndrvs {
                guard let name = cleanString(disp["_name"] as? String) else { continue }
                let connRaw = cleanString(disp["spdisplays_connection_type"] as? String) ?? ""
                let conn: String = {
                    if connRaw.localizedCaseInsensitiveContains("internal") { return "Built-In" }
                    if connRaw.localizedCaseInsensitiveContains("thunderbolt") { return "Thunderbolt" }
                    if connRaw.localizedCaseInsensitiveContains("hdmi") { return "HDMI" }
                    if connRaw.localizedCaseInsensitiveContains("displayport") || connRaw.localizedCaseInsensitiveContains("dp") { return "DisplayPort" }
                    return connRaw.isEmpty ? "External" : connRaw
                }()
                if let idNum = parseInt(disp["_spdisplays_displayID"]) {
                    map[CGDirectDisplayID(idNum)] = DisplayMeta(name: name, connectionType: conn, vendorName: nil)
                }
            }
        }
        return map
    }

    private func runSystemProfilerJSON(dataType: String) -> [String: Any]? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        proc.arguments = [dataType, "-json"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0, !data.isEmpty else { return nil }
            return try JSONSerialization.jsonObject(with: data) as? [String: Any]
        } catch {
            return nil
        }
    }

    // MARK: - Helpers

    private func cleanString(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private func parseInt(_ raw: Any?) -> Int? {
        if let n = raw as? NSNumber { return n.intValue }
        if let s = raw as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if let v = Int(trimmed) { return v }
            if trimmed.hasPrefix("0x"), let v = Int(trimmed.dropFirst(2), radix: 16) { return v }
        }
        return nil
    }

    private func parsePercent(_ raw: Any?) -> Int? {
        guard let s = raw as? String else {
            if let n = raw as? NSNumber, (0...100).contains(n.intValue) { return n.intValue }
            return nil
        }
        let digits = s.filter { $0.isNumber }
        if let val = Int(digits), (0...100).contains(val) { return val }
        return nil
    }
}
