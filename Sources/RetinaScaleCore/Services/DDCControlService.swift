import Foundation
import CoreGraphics
import IOKit

/// Apple Silicon DDC/CI controller over `IOAVService` (`DCPAVServiceProxy`).
/// Supports per-display IORegistry bus matching (`dispextN`) and VESA MCCS VCP commands:
/// Brightness (0x10), Contrast (0x12), Input Source (0x60), Audio Volume (0x62), Audio Mute (0x8D).
public final class DDCControlService: @unchecked Sendable {
    public static let shared = DDCControlService()

    private typealias IOAVServiceRef = CFTypeRef
    private typealias FnCreateWithService = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<IOAVServiceRef>?
    private typealias FnWriteI2C = @convention(c) (IOAVServiceRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
    private typealias FnReadI2C = @convention(c) (IOAVServiceRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn

    private static let ddcChipAddress: UInt32 = 0x37
    private static let ddcDataAddress: UInt32 = 0x51
    private static let ddcWriteDestinationByte: UInt8 = 0x6E

    private let iokitHandle: UnsafeMutableRawPointer?
    private let fnCreateWithService: FnCreateWithService?
    private let fnWriteI2C: FnWriteI2C?
    private let fnReadI2C: FnReadI2C?

    private let ioQueue = DispatchQueue(label: "app.retinascaler.ddc.io", qos: .userInitiated)

    private init() {
        let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY)
        self.iokitHandle = handle
        if let handle {
            self.fnCreateWithService = dlsym(handle, "IOAVServiceCreateWithService")
                .map { unsafeBitCast($0, to: FnCreateWithService.self) }
            self.fnWriteI2C = dlsym(handle, "IOAVServiceWriteI2C")
                .map { unsafeBitCast($0, to: FnWriteI2C.self) }
            self.fnReadI2C = dlsym(handle, "IOAVServiceReadI2C")
                .map { unsafeBitCast($0, to: FnReadI2C.self) }
        } else {
            self.fnCreateWithService = nil
            self.fnWriteI2C = nil
            self.fnReadI2C = nil
        }
    }

    public var isIOAVServiceAvailable: Bool {
        fnCreateWithService != nil && fnWriteI2C != nil && fnReadI2C != nil
    }

    // MARK: - Pure MCCS Packet Helpers (Unit-Testable)

    /// Builds a 4-byte DDC/CI Get VCP Feature payload (sent with chip=0x37, dataAddr=0x51).
    public static func buildGetVCPPacket(vcpCode: UInt8) -> [UInt8] {
        var packet: [UInt8] = [0x82, 0x01, vcpCode, 0x00]
        var checksum: UInt8 = ddcWriteDestinationByte ^ UInt8(ddcDataAddress)
        for i in 0..<3 {
            checksum ^= packet[i]
        }
        packet[3] = checksum
        return packet
    }

    /// Builds a 6-byte DDC/CI Set VCP Feature payload (sent with chip=0x37, dataAddr=0x51).
    public static func buildSetVCPPacket(vcpCode: UInt8, value: UInt16) -> [UInt8] {
        let hi = UInt8((value >> 8) & 0xFF)
        let lo = UInt8(value & 0xFF)
        var packet: [UInt8] = [0x84, 0x03, vcpCode, hi, lo, 0x00]
        var checksum: UInt8 = ddcWriteDestinationByte ^ UInt8(ddcDataAddress)
        for i in 0..<5 {
            checksum ^= packet[i]
        }
        packet[5] = checksum
        return packet
    }

    /// Parses a 12-byte DDC/CI VCP Feature Reply packet into `(current, max)`.
    public static func parseVCPReply(_ reply: [UInt8], expectedCode: UInt8) -> DDCValue? {
        guard reply.count >= 11 else { return nil }
        // reply[2] == 0x02 (VCP Feature Reply), reply[3] == 0x00 (No error), reply[4] == requested VCP code
        guard reply[2] == 0x02, reply[3] == 0x00, reply[4] == expectedCode else {
            return nil
        }
        let maxVal = (Int(reply[6]) << 8) | Int(reply[7])
        let curVal = (Int(reply[8]) << 8) | Int(reply[9])
        return DDCValue(current: curVal, max: maxVal)
    }

    /// Extracts an Apple Silicon display bus identifier (e.g. "dispext0", "dispext1", "disp0") from an IORegistry path.
    public static func extractBusToken(fromIORegistryPath path: String) -> String? {
        let lower = path.lowercased()
        // Match "dispext<N>" first, then "dcpext<N>" -> normalize to "dispext<N>"
        if let range = lower.range(of: #"dispext\d+"#, options: .regularExpression) {
            return String(lower[range])
        }
        if let range = lower.range(of: #"dcpext\d+"#, options: .regularExpression) {
            let token = String(lower[range])
            return token.replacingOccurrences(of: "dcpext", with: "dispext")
        }
        if let range = lower.range(of: #"disp\d+"#, options: .regularExpression) {
            return String(lower[range])
        }
        return nil
    }

    // MARK: - Live Probing & VCP Operations

    /// Probes DDC/CI support and reads Brightness, Contrast, Volume, Mute, and Input Source for an external display.
    public func probeDisplay(_ display: DisplayInfo) -> DDCDisplayState {
        guard !display.isBuiltin && !display.isVirtual else {
            return DDCDisplayState(isBusAvailable: false, lastError: "内建屏或虚拟屏不走 DDC/CI")
        }
        guard isIOAVServiceAvailable else {
            return DDCDisplayState(isBusAvailable: false, lastError: "当前系统不支持 IOAVService I2C 接口")
        }

        return ioQueue.sync {
            let resolved = resolveAVService(for: display.key)
            guard let avService = resolved.service else {
                return DDCDisplayState(
                    isBusAvailable: false,
                    busIdentifier: resolved.busToken,
                    lastError: resolved.error ?? "未找到该显示器对应的外部 DCPAVServiceProxy 通道"
                )
            }

            // Probe Brightness first; if I2C bus itself rejects with fatal error, bail quickly without long timeouts.
            let brightRes = readVCPInternal(avService, code: .brightness)
            if let fatalErr = brightRes.fatalError {
                return DDCDisplayState(
                    isBusAvailable: true,
                    busIdentifier: resolved.busToken,
                    lastError: fatalErr
                )
            }

            let contrastRes = readVCPInternal(avService, code: .contrast)
            let volumeRes = readVCPInternal(avService, code: .audioVolume)
            let muteRes = readVCPInternal(avService, code: .audioMute)
            let inputRes = readVCPInternal(avService, code: .inputSource)

        // Never infer mute state from VCP 0x8D raw value because many monitor scalers invert 1/2 or 0/1.
        // Treat volume == 0 as muted by default, and keep mute operations strictly on VCP 0x62.
        let isMuted = (volumeRes.value?.current == 0)

        return DDCDisplayState(
            isBusAvailable: true,
            busIdentifier: resolved.busToken,
            supportsBrightness: brightRes.value != nil,
            brightness: brightRes.value,
            supportsContrast: contrastRes.value != nil,
            contrast: contrastRes.value,
            supportsVolume: volumeRes.value != nil,
            volume: volumeRes.value,
            supportsMute: muteRes.value != nil,
            isMuted: isMuted,
            supportsInputSource: inputRes.value != nil,
            currentInputSource: inputRes.value?.current,
            lastError: nil
        )
        }
    }

    public func probeDisplayAsync(_ display: DisplayInfo) async -> DDCDisplayState {
        await withCheckedContinuation { continuation in
            ioQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: DDCDisplayState())
                    return
                }
                let state = self.probeDisplayUnsynchronized(display)
                continuation.resume(returning: state)
            }
        }
    }

    public func readVCP(_ code: DDCVCPCode, for key: DisplayKey) throws -> DDCValue {
        guard isIOAVServiceAvailable else {
            throw RetinaScaleError.ddcUnsupported("IOAVService 不可用")
        }
        return try ioQueue.sync {
            let resolved = resolveAVService(for: key)
            guard let avService = resolved.service else {
                throw RetinaScaleError.ddcUnsupported(resolved.error ?? "未匹配到 DDC 通道")
            }
            let res = readVCPInternal(avService, code: code)
            if let value = res.value {
                return value
            }
            throw RetinaScaleError.ddcOperationFailed(res.fatalError ?? "显示器未响应 \(code.displayName)")
        }
    }

    public func writeVCP(_ code: DDCVCPCode, value: UInt16, for key: DisplayKey) throws {
        guard isIOAVServiceAvailable else {
            throw RetinaScaleError.ddcUnsupported("IOAVService 不可用")
        }
        try ioQueue.sync {
            let resolved = resolveAVService(for: key)
            guard let avService = resolved.service else {
                throw RetinaScaleError.ddcUnsupported(resolved.error ?? "未匹配到 DDC 通道")
            }
            try writeVCPInternal(avService, code: code, value: value)
        }
    }

    public func writeVCPAsync(_ code: DDCVCPCode, value: UInt16, for key: DisplayKey) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            ioQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: RetinaScaleError.ddcOperationFailed("服务已释放"))
                    return
                }
                guard self.isIOAVServiceAvailable else {
                    continuation.resume(throwing: RetinaScaleError.ddcUnsupported("IOAVService 不可用"))
                    return
                }
                let resolved = self.resolveAVService(for: key)
                guard let avService = resolved.service else {
                    continuation.resume(throwing: RetinaScaleError.ddcUnsupported(resolved.error ?? "未匹配到 DDC 通道"))
                    return
                }
                do {
                    try self.writeVCPInternal(avService, code: code, value: value)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - Internal (Must run on ioQueue)

    private func probeDisplayUnsynchronized(_ display: DisplayInfo) -> DDCDisplayState {
        guard !display.isBuiltin && !display.isVirtual else {
            return DDCDisplayState(isBusAvailable: false, lastError: "内建屏或虚拟屏不走 DDC/CI")
        }
        guard isIOAVServiceAvailable else {
            return DDCDisplayState(isBusAvailable: false, lastError: "当前系统不支持 IOAVService I2C 接口")
        }

        let resolved = resolveAVService(for: display.key)
        guard let avService = resolved.service else {
            return DDCDisplayState(
                isBusAvailable: false,
                busIdentifier: resolved.busToken,
                lastError: resolved.error ?? "未找到该显示器对应的外部 DCPAVServiceProxy 通道"
            )
        }

        let brightRes = readVCPInternal(avService, code: .brightness)
        if let fatalErr = brightRes.fatalError {
            return DDCDisplayState(
                isBusAvailable: true,
                busIdentifier: resolved.busToken,
                lastError: fatalErr
            )
        }

        let contrastRes = readVCPInternal(avService, code: .contrast)
        let volumeRes = readVCPInternal(avService, code: .audioVolume)
        let muteRes = readVCPInternal(avService, code: .audioMute)
        let inputRes = readVCPInternal(avService, code: .inputSource)

        return DDCDisplayState(
            isBusAvailable: true,
            busIdentifier: resolved.busToken,
            supportsBrightness: brightRes.value != nil,
            brightness: brightRes.value,
            supportsContrast: contrastRes.value != nil,
            contrast: contrastRes.value,
            supportsVolume: volumeRes.value != nil,
            volume: volumeRes.value,
            supportsMute: muteRes.value != nil,
            isMuted: (volumeRes.value?.current == 0),
            supportsInputSource: inputRes.value != nil,
            currentInputSource: inputRes.value?.current,
            lastError: nil
        )
    }

    private func readVCPInternal(_ avService: IOAVServiceRef, code: DDCVCPCode) -> (value: DDCValue?, fatalError: String?) {
        guard let fnWriteI2C, let fnReadI2C else {
            return (nil, "IOAVService I2C 符号缺失")
        }

        var packet = Self.buildGetVCPPacket(vcpCode: code.rawValue)
        var lastWriteReturn: IOReturn = kIOReturnError

        for attempt in 0..<2 {
            // Send Get VCP request (some monitors need a brief retry on Apple Silicon)
            var writeOK = false
            for _ in 0..<2 {
                lastWriteReturn = packet.withUnsafeMutableBytes { buf in
                    guard let base = buf.baseAddress else { return kIOReturnBadArgument }
                    return fnWriteI2C(avService, Self.ddcChipAddress, Self.ddcDataAddress, base, UInt32(buf.count))
                }
                if lastWriteReturn == KERN_SUCCESS {
                    writeOK = true
                    break
                }
                usleep(10_000)
            }

            if !writeOK {
                let hex = String(format: "0x%08x", UInt32(bitPattern: lastWriteReturn))
                // 0xe0114000 / kIOReturnUnsupported / kIOReturnNotResponding means monitor/port does not accept DDC
                return (nil, "显示器或当前接口未响应 DDC/CI（I2C 返回 \(hex)）")
            }

            usleep(40_000)
            var reply = [UInt8](repeating: 0, count: 12)
            let readRet = reply.withUnsafeMutableBytes { buf in
                guard let base = buf.baseAddress else { return kIOReturnBadArgument }
                return fnReadI2C(avService, Self.ddcChipAddress, 0x00, base, UInt32(buf.count))
            }

            if readRet == KERN_SUCCESS,
               let parsed = Self.parseVCPReply(reply, expectedCode: code.rawValue) {
                return (parsed, nil)
            }

            if attempt == 0 {
                usleep(20_000)
            }
        }

        return (nil, nil)
    }

    private func writeVCPInternal(_ avService: IOAVServiceRef, code: DDCVCPCode, value: UInt16) throws {
        guard let fnWriteI2C else {
            throw RetinaScaleError.ddcUnsupported("IOAVServiceWriteI2C 不可用")
        }

        var packet = Self.buildSetVCPPacket(vcpCode: code.rawValue, value: value)
        var lastRet: IOReturn = kIOReturnError
        var succeededOnce = false

        // Send twice with short delay for Apple Silicon DisplayPort/USB-C reliability.
        for _ in 0..<2 {
            lastRet = packet.withUnsafeMutableBytes { buf in
                guard let base = buf.baseAddress else { return kIOReturnBadArgument }
                return fnWriteI2C(avService, Self.ddcChipAddress, Self.ddcDataAddress, base, UInt32(buf.count))
            }
            if lastRet == KERN_SUCCESS {
                succeededOnce = true
            }
            usleep(10_000)
        }

        guard succeededOnce else {
            let hex = String(format: "0x%08x", UInt32(bitPattern: lastRet))
            throw RetinaScaleError.ddcOperationFailed("写入 \(code.displayName) 失败（I2C 返回 \(hex)）")
        }
    }

    /// Resolves the `IOAVServiceRef` matching a physical external display by pairing `AppleCLCD2`'s bus token (`dispextN`)
    /// with the corresponding `DCPAVServiceProxy` (`Location == "External"`).
    private func resolveAVService(for key: DisplayKey) -> (service: IOAVServiceRef?, busToken: String?, error: String?) {
        guard let fnCreateWithService else {
            return (nil, nil, "IOAVServiceCreateWithService 符号缺失")
        }

        let targetBusToken = findAppleCLCDBusToken(for: key)

        var iter: io_iterator_t = 0
        guard let matching = IOServiceMatching("DCPAVServiceProxy"),
              IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iter) == KERN_SUCCESS else {
            return (nil, targetBusToken, "未检测到 DCPAVServiceProxy 服务")
        }
        defer { IOObjectRelease(iter) }

        var externalCandidates: [(service: io_service_t, busToken: String?)] = []
        while case let svc = IOIteratorNext(iter), svc != 0 {
            var propsRef: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(svc, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let props = propsRef?.takeRetainedValue() as? [String: Any],
               let location = props["Location"] as? String,
               location.caseInsensitiveCompare("External") == .orderedSame {
                let path = registryPath(for: svc)
                let token = path.flatMap(Self.extractBusToken(fromIORegistryPath:))
                externalCandidates.append((svc, token))
            } else {
                IOObjectRelease(svc)
            }
        }
        defer {
            for item in externalCandidates {
                IOObjectRelease(item.service)
            }
        }

        if let targetBusToken,
           let matched = externalCandidates.first(where: { $0.busToken == targetBusToken }) {
            let av = fnCreateWithService(kCFAllocatorDefault, matched.service)?.takeRetainedValue()
            return (av, matched.busToken, av == nil ? "IOAVServiceCreateWithService 返回空" : nil)
        }

        // Safe single-external fallback when only one external DCPAVServiceProxy exists.
        if externalCandidates.count == 1 {
            let only = externalCandidates[0]
            let av = fnCreateWithService(kCFAllocatorDefault, only.service)?.takeRetainedValue()
            return (av, only.busToken ?? targetBusToken, av == nil ? "IOAVServiceCreateWithService 返回空" : nil)
        }

        return (nil, targetBusToken, "未能为型号 \(key.modelKey) 唯一匹配外部 DDC 总线（候选通道数：\(externalCandidates.count)）")
    }

    private func findAppleCLCDBusToken(for key: DisplayKey) -> String? {
        var iter: io_iterator_t = 0
        guard let matching = IOServiceMatching("AppleCLCD2"),
              IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iter) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iter) }

        var bestScore = -1
        var bestToken: String?

        while case let svc = IOIteratorNext(iter), svc != 0 {
            defer { IOObjectRelease(svc) }
            var propsRef: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(svc, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let props = propsRef?.takeRetainedValue() as? [String: Any] else {
                continue
            }

            let attrs = props["DisplayAttributes"] as? [String: Any]
            let productAttrs = attrs?["ProductAttributes"] as? [String: Any]
            var score = -1

            if let v = (productAttrs?["LegacyManufacturerID"] as? NSNumber)?.uint32Value,
               let p = (productAttrs?["ProductID"] as? NSNumber)?.uint32Value,
               v == key.vendorID, p == key.productID {
                let s = (productAttrs?["SerialNumber"] as? NSNumber)?.uint32Value ?? 0
                score = (key.serialNumber != 0 && s == key.serialNumber) ? 30 : 20
            } else if let edid = (props["EDID"] as? Data) ?? (props["IODisplayEDID"] as? Data),
                      edid.count >= 16 {
                let b = [UInt8](edid)
                let v = (UInt32(b[8]) << 8) | UInt32(b[9])
                let p = UInt32(b[10]) | (UInt32(b[11]) << 8)
                if v == key.vendorID && p == key.productID {
                    score = 15
                }
            }

            if score > bestScore, let path = registryPath(for: svc),
               let token = Self.extractBusToken(fromIORegistryPath: path) {
                bestScore = score
                bestToken = token
            }
        }

        return bestToken
    }

    private func registryPath(for entry: io_registry_entry_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 1024)
        guard IORegistryEntryGetPath(entry, kIOServicePlane, &buffer) == KERN_SUCCESS else {
            return nil
        }
        return String(cString: buffer)
    }
}
