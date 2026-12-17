import Foundation
import IOKit

public enum EDIDParser {
    private static let edidHeader: [UInt8] = [0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x00]

    public static func parseRawEDID(_ data: Data) -> EDIDMetadata {
        guard data.count >= 128 else {
            return EDIDMetadata()
        }

        let bytes = [UInt8](data)
        guard Array(bytes[0..<8]) == edidHeader else {
            return EDIDMetadata()
        }

        let manufacturerCode = decodePNPManufacturer(bytes[8], bytes[9])
        var timingCandidates: [(width: Int, height: Int, preferred: Bool)] = []
        var edidProductName: String?
        var panelDescriptorStrings: [String] = []
        var minRefreshRate: Double?
        var maxRefreshRate: Double?

        // 1. Base EDID Block 0 (offsets 54, 72, 90, 108)
        for (idx, offset) in [54, 72, 90, 108].enumerated() where offset + 18 <= bytes.count {
            let isDisplayDescriptor = (bytes[offset] == 0x00 && bytes[offset + 1] == 0x00)
            if !isDisplayDescriptor {
                if let (w, h) = parseEDIDDetailedTiming(bytes, offset: offset) {
                    timingCandidates.append((w, h, idx == 0))
                }
                continue
            }

            guard bytes[offset + 2] == 0x00 else { continue }
            let tag = bytes[offset + 3]

            switch tag {
            case 0xFC:
                let text = decodeDescriptorText(bytes, start: offset + 5, end: offset + 18)
                if !text.isEmpty && edidProductName == nil {
                    edidProductName = text
                }
            case 0xFE:
                let text = decodeDescriptorText(bytes, start: offset + 5, end: offset + 18)
                if !text.isEmpty {
                    panelDescriptorStrings.append(text)
                }
            case 0xFD:
                let minV = Int(bytes[offset + 5])
                let maxV = Int(bytes[offset + 6])
                if minV > 0 && maxV >= minV {
                    minRefreshRate = Double(minV)
                    maxRefreshRate = Double(maxV)
                }
            default:
                break
            }
        }

        // 2. EDID Extension Blocks (CTA-861 tag 0x02 & DisplayID 1.3/2.0 tag 0x70)
        // High-refresh 4K/2K/5K monitors commonly place 1920x1080 in Block 0 for legacy compatibility
        // and store their true native timing (e.g. 3840x2160 @ 144/160/180Hz) in extension blocks.
        let declaredExtensions = Int(bytes[126])
        let availableExtensions = max(0, (bytes.count / 128) - 1)
        let extCount = min(declaredExtensions, availableExtensions)

        for extIdx in 0..<extCount {
            let blockStart = (extIdx + 1) * 128
            let extTag = bytes[blockStart]
            switch extTag {
            case 0x02:
                timingCandidates.append(contentsOf: parseCTA861ExtensionTimings(bytes, blockStart: blockStart))
            case 0x70:
                timingCandidates.append(contentsOf: parseDisplayIDExtensionTimings(bytes, blockStart: blockStart))
            default:
                break
            }
        }

        let bestTiming = timingCandidates.max { lhs, rhs in
            let areaL = lhs.width * lhs.height
            let areaR = rhs.width * rhs.height
            if areaL != areaR {
                return areaL < areaR
            }
            return !lhs.preferred && rhs.preferred
        }

        return EDIDMetadata(
            edidProductName: edidProductName,
            manufacturerCode: manufacturerCode,
            nativePixelWidth: bestTiming?.width,
            nativePixelHeight: bestTiming?.height,
            supportsHDR: false,
            supportsVRR: false,
            minRefreshRate: minRefreshRate,
            maxRefreshRate: maxRefreshRate,
            panelDescriptorStrings: panelDescriptorStrings
        )
    }

    public static func readDisplayMetadata(
        vendorID: UInt32,
        productID: UInt32,
        serialNumber: UInt32
    ) -> EDIDMetadata {
        var matchedAttributes: [String: Any]?
        var matchedEDIDData: Data?
        var matchedTimingMax: (Int, Int)?
        var bestAttrScore = -1
        var bestEDIDScore = -1
        var bestTimingScore = -1

        let serviceClasses = [
            "AppleCLCD2",
            "IOMobileFramebuffer",
            "IODisplayConnect",
            "IOPortTransportStateDisplayPort",
            "IOPortTransportStateHDMI",
            "DCPAVServiceProxy"
        ]

        for className in serviceClasses {
            guard let matching = IOServiceMatching(className) else { continue }
            var iterator: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
                continue
            }
            defer { IOObjectRelease(iterator) }

            while case let service = IOIteratorNext(iterator), service != 0 {
                defer { IOObjectRelease(service) }

                var propsRef: Unmanaged<CFMutableDictionary>?
                guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                      let props = propsRef?.takeRetainedValue() as? [String: Any] else {
                    continue
                }

                let candidateEDID = extractEDIDData(from: props)
                let candidateAttrs = props["DisplayAttributes"] as? [String: Any]
                let candidateMatch = matchScore(
                    props: props,
                    attributes: candidateAttrs,
                    edidData: candidateEDID,
                    targetVendorID: vendorID,
                    targetProductID: productID,
                    targetSerialNumber: serialNumber
                )

                guard candidateMatch >= 0 else { continue }

                if let candidateAttrs, candidateMatch > bestAttrScore {
                    bestAttrScore = candidateMatch
                    matchedAttributes = candidateAttrs
                }
                if let candidateEDID, candidateMatch > bestEDIDScore {
                    bestEDIDScore = candidateMatch
                    matchedEDIDData = candidateEDID
                }
                if let timingMax = extractMaxPhysicalTiming(from: props), candidateMatch > bestTimingScore {
                    bestTimingScore = candidateMatch
                    matchedTimingMax = timingMax
                }
            }
        }

        let parsedEDID = matchedEDIDData.map { parseRawEDID($0) } ?? EDIDMetadata()
        let productAttrs = matchedAttributes?["ProductAttributes"] as? [String: Any]

        let attrWidth = intValue(matchedAttributes?["NativeFormatHorizontalPixels"])
        let attrHeight = intValue(matchedAttributes?["NativeFormatVerticalPixels"])

        var nativeCandidates: [(Int, Int)] = []
        if let w = attrWidth, let h = attrHeight, w > 0, h > 0 {
            nativeCandidates.append((w, h))
        }
        if let timingMax = matchedTimingMax, timingMax.0 > 0, timingMax.1 > 0 {
            nativeCandidates.append(timingMax)
        }
        if let w = parsedEDID.nativePixelWidth, let h = parsedEDID.nativePixelHeight, w > 0, h > 0 {
            nativeCandidates.append((w, h))
        }
        let bestNative = nativeCandidates.max { ($0.0 * $0.1) < ($1.0 * $1.1) }
        let nativeWidth = bestNative?.0
        let nativeHeight = bestNative?.1

        var manufacturer = parsedEDID.manufacturerCode
        if manufacturer == nil,
           let rawManu = productAttrs?["ManufacturerID"] as? String,
           rawManu.count == 3,
           rawManu.allSatisfy({ $0.isASCII && $0.isLetter }) {
            manufacturer = rawManu.uppercased()
        }

        let supportsPQ = boolValue(matchedAttributes?["SupportsPQEOTF"])
        let supportsHDRMeta = boolValue(matchedAttributes?["SupportsHDRStaticMetadataType1"])
        let supportsHDR = supportsPQ || supportsHDRMeta || parsedEDID.supportsHDR
        let supportsVRR = boolValue(matchedAttributes?["SupportsVariableRefreshRate"]) || parsedEDID.supportsVRR

        let minHz = doubleValue(matchedAttributes?["MinimumRefreshRate"]) ?? parsedEDID.minRefreshRate
        let maxHz = doubleValue(matchedAttributes?["MaximumRefreshRate"]) ?? parsedEDID.maxRefreshRate

        return EDIDMetadata(
            edidProductName: parsedEDID.edidProductName,
            manufacturerCode: manufacturer,
            nativePixelWidth: nativeWidth,
            nativePixelHeight: nativeHeight,
            supportsHDR: supportsHDR,
            supportsVRR: supportsVRR,
            minRefreshRate: minHz,
            maxRefreshRate: maxHz,
            panelDescriptorStrings: parsedEDID.panelDescriptorStrings
        )
    }

    public static func bestDisplayName(
        localizedName: String?,
        edid: EDIDMetadata,
        key: DisplayKey,
        isBuiltin: Bool
    ) -> String {
        let trimmedLocalized = localizedName?.trimmingCharacters(in: .whitespacesAndNewlines)

        if isBuiltin {
            if let name = trimmedLocalized, !name.isEmpty {
                return name
            }
            return "内建视网膜显示器"
        }

        if let name = trimmedLocalized, !name.isEmpty, !isGenericDisplayName(name) {
            return name
        }

        if let productName = edid.edidProductName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !productName.isEmpty {
            return productName
        }

        let descriptors = edid.panelDescriptorStrings
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !descriptors.isEmpty {
            if descriptors.count == 1 {
                return descriptors[0]
            }
            return "\(descriptors[0]) (\(descriptors.dropFirst().joined(separator: " / ")))"
        }

        let vendorLabel = edid.manufacturerCode ?? key.vendorHex.uppercased()
        return "外接显示器 (\(vendorLabel) \(key.productHex.uppercased()))"
    }

    // MARK: - Helpers

    private static func parseEDIDDetailedTiming(_ bytes: [UInt8], offset: Int) -> (Int, Int)? {
        guard offset + 18 <= bytes.count else { return nil }
        // Pixel clock == 0 indicates a display descriptor, not a DTD.
        guard bytes[offset] != 0x00 || bytes[offset + 1] != 0x00 else { return nil }
        let hActive = Int(bytes[offset + 2]) | (Int(bytes[offset + 4] & 0xF0) << 4)
        let vActive = Int(bytes[offset + 5]) | (Int(bytes[offset + 7] & 0xF0) << 4)
        guard isSaneNativeResolution(width: hActive, height: vActive) else { return nil }
        return (hActive, vActive)
    }

    private static func parseCTA861ExtensionTimings(_ bytes: [UInt8], blockStart: Int) -> [(width: Int, height: Int, preferred: Bool)] {
        guard blockStart + 128 <= bytes.count else { return [] }
        var results: [(width: Int, height: Int, preferred: Bool)] = []
        let dtdOffset = Int(bytes[blockStart + 2])

        // 1. Data Block Collection (bytes 4 ..< dtdOffset) — parse Video Data Block VICs for UHD/4K/5K/8K
        if dtdOffset > 4 && dtdOffset <= 127 {
            var pos = blockStart + 4
            let dataEnd = blockStart + dtdOffset
            while pos < dataEnd {
                let header = bytes[pos]
                let tagCode = (header >> 5) & 0x07
                let length = Int(header & 0x1F)
                let blockEnd = min(pos + 1 + length, dataEnd)
                if tagCode == 2 { // Video Data Block
                    for idx in (pos + 1)..<blockEnd {
                        let raw = bytes[idx]
                        let isNative = (raw & 0x80) != 0
                        let vic = Int(raw & 0x7F)
                        if let (w, h) = resolutionForCTAVIC(vic) {
                            results.append((w, h, isNative))
                        }
                    }
                }
                pos = blockEnd
            }
        }

        // 2. Detailed Timing Descriptors starting at dtdOffset
        if dtdOffset >= 4 && dtdOffset <= 109 {
            var pos = blockStart + dtdOffset
            let blockEnd = blockStart + 127
            while pos + 18 <= blockEnd {
                if bytes[pos] == 0x00 && bytes[pos + 1] == 0x00 {
                    break
                }
                if let (w, h) = parseEDIDDetailedTiming(bytes, offset: pos) {
                    results.append((w, h, false))
                }
                pos += 18
            }
        }

        return results
    }

    private static func resolutionForCTAVIC(_ vic: Int) -> (Int, Int)? {
        switch vic {
        case 93...97, 103...107, 117, 118:
            return (3840, 2160)
        case 98...102, 218, 219:
            return (4096, 2160)
        case 125, 126:
            return (5120, 2160)
        case 194...201:
            return (7680, 4320)
        default:
            return nil
        }
    }

    private static func parseDisplayIDExtensionTimings(_ bytes: [UInt8], blockStart: Int) -> [(width: Int, height: Int, preferred: Bool)] {
        guard blockStart + 128 <= bytes.count else { return [] }
        var results: [(width: Int, height: Int, preferred: Bool)] = []

        // DisplayID section header starts at blockStart + 1:
        // [1] version/rev, [2] payload length, [3] product type, [4] ext count, [5...] data blocks
        let sectionLength = Int(bytes[blockStart + 2])
        let sectionEnd = min(blockStart + 5 + sectionLength, blockStart + 127)
        var pos = blockStart + 5

        while pos + 3 <= sectionEnd {
            let blockTag = bytes[pos]
            let dataLen = Int(bytes[pos + 2])
            let dataStart = pos + 3
            let dataEnd = min(dataStart + dataLen, sectionEnd)

            switch blockTag {
            case 0x03, 0x22:
                // DisplayID 1.3 Type I (0x03) and DisplayID 2.0 Type VII (0x22) Detailed Timing (20 bytes each)
                var tPos = dataStart
                while tPos + 20 <= dataEnd {
                    let isPreferred = (bytes[tPos + 3] & 0x80) != 0
                    let hActive = 1 + (Int(bytes[tPos + 4]) | (Int(bytes[tPos + 5]) << 8))
                    let vActive = 1 + (Int(bytes[tPos + 12]) | (Int(bytes[tPos + 13]) << 8))
                    if isSaneNativeResolution(width: hActive, height: vActive) {
                        results.append((hActive, vActive, isPreferred))
                    }
                    tPos += 20
                }
            case 0x01:
                // DisplayID 1.3 Display Parameters Data Block: native pixel count at payload offset 4..7
                if dataStart + 8 <= dataEnd {
                    let w = Int(bytes[dataStart + 4]) | (Int(bytes[dataStart + 5]) << 8)
                    let h = Int(bytes[dataStart + 6]) | (Int(bytes[dataStart + 7]) << 8)
                    if isSaneNativeResolution(width: w, height: h) {
                        results.append((w, h, true))
                    }
                }
            case 0x21:
                // DisplayID 2.0 Display Parameters Data Block: native pixel count at payload offset 8..11
                if dataStart + 12 <= dataEnd {
                    let w = Int(bytes[dataStart + 8]) | (Int(bytes[dataStart + 9]) << 8)
                    let h = Int(bytes[dataStart + 10]) | (Int(bytes[dataStart + 11]) << 8)
                    if isSaneNativeResolution(width: w, height: h) {
                        results.append((w, h, true))
                    }
                }
            default:
                break
            }

            if dataEnd <= pos {
                break
            }
            pos = dataEnd
        }

        return results
    }

    private static func extractMaxPhysicalTiming(from props: [String: Any]) -> (Int, Int)? {
        guard let timings = props["TimingElements"] as? [[String: Any]] else { return nil }
        var best: (Int, Int)?
        for item in timings {
            if boolValue(item["IsVirtual"]) { continue }
            guard let hAttrs = item["HorizontalAttributes"] as? [String: Any],
                  let vAttrs = item["VerticalAttributes"] as? [String: Any],
                  let w = intValue(hAttrs["Active"]),
                  let h = intValue(vAttrs["Active"]),
                  isSaneNativeResolution(width: w, height: h) else {
                continue
            }
            if let existing = best {
                if w * h > existing.0 * existing.1 {
                    best = (w, h)
                }
            } else {
                best = (w, h)
            }
        }
        return best
    }

    private static func isSaneNativeResolution(width: Int, height: Int) -> Bool {
        width >= 640 && height >= 480 && width <= 16384 && height <= 8640
    }

    private static func decodePNPManufacturer(_ b0: UInt8, _ b1: UInt8) -> String? {
        let raw = (UInt16(b0) << 8) | UInt16(b1)
        let c1 = Int((raw >> 10) & 0x1F)
        let c2 = Int((raw >> 5) & 0x1F)
        let c3 = Int(raw & 0x1F)
        guard (1...26).contains(c1), (1...26).contains(c2), (1...26).contains(c3) else {
            return nil
        }
        guard let u1 = UnicodeScalar(64 + c1),
              let u2 = UnicodeScalar(64 + c2),
              let u3 = UnicodeScalar(64 + c3) else {
            return nil
        }
        return String([Character(u1), Character(u2), Character(u3)])
    }

    private static func decodeDescriptorText(_ bytes: [UInt8], start: Int, end: Int) -> String {
        var filtered: [UInt8] = []
        for idx in start..<min(end, bytes.count) {
            let b = bytes[idx]
            if b == 0x0A || b == 0x00 {
                break
            }
            if b >= 0x20 && b != 0x7F {
                filtered.append(b)
            }
        }
        let str = String(bytes: filtered, encoding: .utf8)
            ?? String(bytes: filtered, encoding: .isoLatin1)
            ?? ""
        return str.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractEDIDData(from props: [String: Any]) -> Data? {
        if let data = props["IODisplayEDID"] as? Data, data.count >= 128 {
            return data
        }
        if let data = props["EDID"] as? Data, data.count >= 128 {
            return data
        }
        if let metadata = props["Metadata"] as? [String: Any],
           let data = metadata["EDID"] as? Data, data.count >= 128 {
            return data
        }
        return nil
    }

    private static func matchScore(
        props: [String: Any],
        attributes: [String: Any]?,
        edidData: Data?,
        targetVendorID: UInt32,
        targetProductID: UInt32,
        targetSerialNumber: UInt32
    ) -> Int {
        if let productAttrs = attributes?["ProductAttributes"] as? [String: Any],
           let v = uint32Value(productAttrs["LegacyManufacturerID"]),
           let p = uint32Value(productAttrs["ProductID"]),
           v == targetVendorID,
           p == targetProductID {
            let s = uint32Value(productAttrs["SerialNumber"]) ?? 0
            if targetSerialNumber != 0 && s == targetSerialNumber {
                return 30
            }
            return 20
        }

        if let v = uint32Value(props["DisplayVendorID"]),
           let p = uint32Value(props["DisplayProductID"]),
           v == targetVendorID,
           p == targetProductID {
            let s = uint32Value(props["DisplaySerialNumber"]) ?? 0
            if targetSerialNumber != 0 && s == targetSerialNumber {
                return 25
            }
            return 15
        }

        if let edidData, edidData.count >= 16 {
            let b = [UInt8](edidData)
            if Array(b[0..<8]) == edidHeader {
                let edidVendor = (UInt32(b[8]) << 8) | UInt32(b[9])
                let edidProduct = UInt32(b[10]) | (UInt32(b[11]) << 8)
                if edidVendor == targetVendorID && edidProduct == targetProductID {
                    let edidSerial = UInt32(b[12])
                        | (UInt32(b[13]) << 8)
                        | (UInt32(b[14]) << 16)
                        | (UInt32(b[15]) << 24)
                    if targetSerialNumber != 0 && edidSerial == targetSerialNumber {
                        return 22
                    }
                    return 12
                }
            }
        }

        return -1
    }

    private static func isGenericDisplayName(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower == "display"
            || lower == "unknown display"
            || lower == "monitor"
            || lower == "generic display"
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let n = raw as? NSNumber {
            return n.intValue
        }
        return nil
    }

    private static func uint32Value(_ raw: Any?) -> UInt32? {
        if let n = raw as? NSNumber {
            return n.uint32Value
        }
        return nil
    }

    private static func doubleValue(_ raw: Any?) -> Double? {
        if let n = raw as? NSNumber {
            return n.doubleValue
        }
        return nil
    }

    private static func boolValue(_ raw: Any?) -> Bool {
        if let b = raw as? Bool {
            return b
        }
        if let n = raw as? NSNumber {
            return n.boolValue
        }
        return false
    }
}
