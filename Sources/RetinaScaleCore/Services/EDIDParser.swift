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
        var nativeWidth: Int?
        var nativeHeight: Int?
        var edidProductName: String?
        var panelDescriptorStrings: [String] = []
        var minRefreshRate: Double?
        var maxRefreshRate: Double?

        for offset in [54, 72, 90, 108] where offset + 18 <= bytes.count {
            let isDisplayDescriptor = (bytes[offset] == 0x00 && bytes[offset + 1] == 0x00)
            if !isDisplayDescriptor {
                if nativeWidth == nil && nativeHeight == nil {
                    let hActive = Int(bytes[offset + 2]) | (Int(bytes[offset + 4] & 0xF0) << 4)
                    let vActive = Int(bytes[offset + 5]) | (Int(bytes[offset + 7] & 0xF0) << 4)
                    if hActive > 0 && vActive > 0 {
                        nativeWidth = hActive
                        nativeHeight = vActive
                    }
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

        return EDIDMetadata(
            edidProductName: edidProductName,
            manufacturerCode: manufacturerCode,
            nativePixelWidth: nativeWidth,
            nativePixelHeight: nativeHeight,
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
        var bestAttrScore = -1
        var bestEDIDScore = -1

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
            }
        }

        let parsedEDID = matchedEDIDData.map { parseRawEDID($0) } ?? EDIDMetadata()
        let productAttrs = matchedAttributes?["ProductAttributes"] as? [String: Any]

        let attrWidth = intValue(matchedAttributes?["NativeFormatHorizontalPixels"])
        let attrHeight = intValue(matchedAttributes?["NativeFormatVerticalPixels"])
        let nativeWidth = (attrWidth ?? 0) > 0 ? attrWidth : parsedEDID.nativePixelWidth
        let nativeHeight = (attrHeight ?? 0) > 0 ? attrHeight : parsedEDID.nativePixelHeight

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
