import Foundation
import IOKit

/// Lightweight read-only AppleSMC IOKit client for power, thermal, and fan sensors.
/// Works without root privileges on macOS when AppleSMC exposes keys.
final class AppleSMCClient: @unchecked Sendable {
    private var connection: io_connect_t = 0
    private let lock = NSLock()
    private(set) var isConnected: Bool = false

    private struct SMCKeyDataVers {
        var major: UInt8 = 0
        var minor: UInt8 = 0
        var build: UInt8 = 0
        var reserved: UInt8 = 0
        var release: UInt16 = 0
    }

    private struct SMCKeyDataPLimitData {
        var version: UInt16 = 0
        var length: UInt16 = 0
        var cpuPLimit: UInt32 = 0
        var gpuPLimit: UInt32 = 0
        var memPLimit: UInt32 = 0
    }

    private struct SMCKeyDataKeyInfo {
        var dataSize: UInt32 = 0
        var dataType: UInt32 = 0
        var dataAttributes: UInt8 = 0
    }

    private typealias SMCBytes = (
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
    )

    private struct SMCKeyData {
        var key: UInt32 = 0
        var vers = SMCKeyDataVers()
        var pLimitData = SMCKeyDataPLimitData()
        var keyInfo = SMCKeyDataKeyInfo()
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: SMCBytes = (
            0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,
            0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0
        )
    }

    private let kKernelIndexSMC: UInt32 = 2
    private let kSMCReadKey: UInt8 = 5
    private let kSMCGetKeyInfo: UInt8 = 9

    init() {
        open()
    }

    deinit {
        close()
    }

    private func open() {
        lock.lock()
        defer { lock.unlock() }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        var conn: io_connect_t = 0
        let kr = IOServiceOpen(service, mach_task_self_, 0, &conn)
        if kr == kIOReturnSuccess && conn != 0 {
            connection = conn
            isConnected = true
        }
    }

    private func close() {
        lock.lock()
        defer { lock.unlock() }
        if connection != 0 {
            IOServiceClose(connection)
            connection = 0
        }
        isConnected = false
    }

    private func fourCharCode(_ key: String) -> UInt32 {
        var result: UInt32 = 0
        for byte in key.utf8.prefix(4) {
            result = (result << 8) | UInt32(byte)
        }
        return result
    }

    private func fourCharString(_ code: UInt32) -> String {
        let bytes: [UInt8] = [
            UInt8((code >> 24) & 0xFF),
            UInt8((code >> 16) & 0xFF),
            UInt8((code >> 8) & 0xFF),
            UInt8(code & 0xFF)
        ]
        return String(bytes: bytes, encoding: .ascii) ?? ""
    }

    private func callSMC(_ input: inout SMCKeyData) -> SMCKeyData? {
        guard isConnected, connection != 0 else { return nil }
        var output = SMCKeyData()
        var outputSize = MemoryLayout<SMCKeyData>.stride
        let inputSize = MemoryLayout<SMCKeyData>.stride
        let kr = IOConnectCallStructMethod(
            connection,
            kKernelIndexSMC,
            &input,
            inputSize,
            &output,
            &outputSize
        )
        guard kr == kIOReturnSuccess, output.result == 0 else { return nil }
        return output
    }

    func readDouble(key: String) -> Double? {
        lock.lock()
        defer { lock.unlock() }
        guard key.utf8.count == 4, isConnected else { return nil }

        var infoInput = SMCKeyData()
        infoInput.key = fourCharCode(key)
        infoInput.data8 = kSMCGetKeyInfo
        guard let infoOutput = callSMC(&infoInput) else { return nil }

        let dataSize = infoOutput.keyInfo.dataSize
        let dataType = fourCharString(infoOutput.keyInfo.dataType)
        guard dataSize > 0 && dataSize <= 32 else { return nil }

        var readInput = SMCKeyData()
        readInput.key = infoInput.key
        readInput.keyInfo.dataSize = dataSize
        readInput.data8 = kSMCReadKey
        guard let readOutput = callSMC(&readInput) else { return nil }

        var bytes = readOutput.bytes
        return withUnsafeBytes(of: &bytes) { raw -> Double? in
            let ptr = raw.bindMemory(to: UInt8.self)
            switch dataType {
            case "sp78":
                guard dataSize >= 2 else { return nil }
                let value = Int16(bitPattern: (UInt16(ptr[0]) << 8) | UInt16(ptr[1]))
                return Double(value) / 256.0
            case "sp87":
                guard dataSize >= 2 else { return nil }
                let value = Int16(bitPattern: (UInt16(ptr[0]) << 8) | UInt16(ptr[1]))
                return Double(value) / 128.0
            case "sp96":
                guard dataSize >= 2 else { return nil }
                let value = Int16(bitPattern: (UInt16(ptr[0]) << 8) | UInt16(ptr[1]))
                return Double(value) / 64.0
            case "fpe2":
                guard dataSize >= 2 else { return nil }
                let value = (UInt16(ptr[0]) << 8) | UInt16(ptr[1])
                return Double(value) / 4.0
            case "flt ":
                guard dataSize >= 4 else { return nil }
                var floatVal: Float = 0
                withUnsafeMutableBytes(of: &floatVal) { dst in
                    dst[0] = ptr[0]
                    dst[1] = ptr[1]
                    dst[2] = ptr[2]
                    dst[3] = ptr[3]
                }
                return Double(floatVal)
            case "ui8 ":
                return Double(ptr[0])
            case "ui16":
                guard dataSize >= 2 else { return nil }
                return Double((UInt16(ptr[0]) << 8) | UInt16(ptr[1]))
            case "ui32":
                guard dataSize >= 4 else { return nil }
                let b0 = UInt32(ptr[0]) << 24
                let b1 = UInt32(ptr[1]) << 16
                let b2 = UInt32(ptr[2]) << 8
                let b3 = UInt32(ptr[3])
                return Double(b0 | b1 | b2 | b3)
            default:
                return nil
            }
        }
    }

    func readFirstValid(keys: [String], validRange: ClosedRange<Double>) -> Double? {
        for key in keys {
            if let value = readDouble(key: key), value.isFinite, validRange.contains(value) {
                return value
            }
        }
        return nil
    }
}
