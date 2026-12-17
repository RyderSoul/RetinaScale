import XCTest
@testable import RetinaScaleCore

final class EDIDParserTests: XCTestCase {

    // MARK: - Synthetic EDID Builder

    /// 构造符合 VESA EDID 1.3/1.4 规范的 128 字节测试数据
    private func makeValid128ByteEDID(
        manufacturerBigEndian: UInt16 = 0x0E6F, // "CSO"
        productCodeLittleEndian: UInt16 = 0x1606,
        nativeWidth: Int = 2560,
        nativeHeight: Int = 1600,
        monitorName: String = "DELL U2723QE",
        asciiDescriptor: String = "CSOT T3",
        minVRate: UInt8 = 48,
        maxVRate: UInt8 = 165
    ) -> Data {
        var bytes = [UInt8](repeating: 0, count: 128)

        // 0..7: Standard EDID header
        let header: [UInt8] = [0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x00]
        bytes.replaceSubrange(0..<8, with: header)

        // 8..9: Manufacturer ID (big-endian)
        bytes[8] = UInt8((manufacturerBigEndian >> 8) & 0xFF)
        bytes[9] = UInt8(manufacturerBigEndian & 0xFF)

        // 10..11: Product code (little-endian)
        bytes[10] = UInt8(productCodeLittleEndian & 0xFF)
        bytes[11] = UInt8((productCodeLittleEndian >> 8) & 0xFF)

        // 18..19: Version 1.4
        bytes[18] = 1
        bytes[19] = 4

        // 54..71: Descriptor 1 — Detailed Timing Descriptor (2560x1600)
        bytes[54] = 0x1D
        bytes[55] = 0x56 // Non-zero pixel clock
        let hBlank = 160
        let vBlank = 46
        bytes[56] = UInt8(nativeWidth & 0xFF)
        bytes[57] = UInt8(hBlank & 0xFF)
        bytes[58] = UInt8(((nativeWidth >> 8) & 0x0F) << 4 | ((hBlank >> 8) & 0x0F))
        bytes[59] = UInt8(nativeHeight & 0xFF)
        bytes[60] = UInt8(vBlank & 0xFF)
        bytes[61] = UInt8(((nativeHeight >> 8) & 0x0F) << 4 | ((vBlank >> 8) & 0x0F))

        // 72..89: Descriptor 2 — Monitor Name (0xFC)
        writeTextDescriptor(&bytes, offset: 72, tag: 0xFC, text: monitorName)

        // 90..107: Descriptor 3 — Unspecified ASCII String (0xFE)
        writeTextDescriptor(&bytes, offset: 90, tag: 0xFE, text: asciiDescriptor)

        // 108..125: Descriptor 4 — Range Limits (0xFD)
        bytes[108] = 0x00
        bytes[109] = 0x00
        bytes[110] = 0x00
        bytes[111] = 0xFD
        bytes[112] = 0x00
        bytes[113] = minVRate
        bytes[114] = maxVRate
        bytes[115] = 30
        bytes[116] = 250
        bytes[117] = 60

        // 127: Checksum
        let sum = bytes[0..<127].reduce(0) { ($0 + Int($1)) & 0xFF }
        bytes[127] = UInt8((256 - sum) & 0xFF)

        return Data(bytes)
    }

    private func writeTextDescriptor(_ bytes: inout [UInt8], offset: Int, tag: UInt8, text: String) {
        bytes[offset + 0] = 0x00
        bytes[offset + 1] = 0x00
        bytes[offset + 2] = 0x00
        bytes[offset + 3] = tag
        bytes[offset + 4] = 0x00

        let raw = Array(text.utf8.prefix(12))
        var payload = [UInt8](repeating: 0x20, count: 13)
        for (idx, ch) in raw.enumerated() {
            payload[idx] = ch
        }
        if raw.count < 13 {
            payload[raw.count] = 0x0A
        }
        bytes.replaceSubrange((offset + 5)..<(offset + 18), with: payload)
    }

    // MARK: - Tests

    func testParseValid128ByteEDID() {
        let edidData = makeValid128ByteEDID()
        let parsed = EDIDParser.parseRawEDID(edidData)

        XCTAssertEqual(parsed.manufacturerCode, "CSO")
        XCTAssertEqual(parsed.nativePixelWidth, 2560)
        XCTAssertEqual(parsed.nativePixelHeight, 1600)
        XCTAssertEqual(parsed.edidProductName, "DELL U2723QE")
        XCTAssertTrue(
            parsed.panelDescriptorStrings.contains("CSOT T3"),
            "应解析出 ASCII 描述符 CSOT T3，实际: \(parsed.panelDescriptorStrings)"
        )
    }

    func testParseInvalidOrTruncatedEDIDDoesNotCrash() {
        let empty = EDIDParser.parseRawEDID(Data())
        XCTAssertNil(empty.edidProductName)
        XCTAssertNil(empty.manufacturerCode)
        XCTAssertNil(empty.nativePixelWidth)
        XCTAssertNil(empty.nativePixelHeight)
        XCTAssertTrue(empty.panelDescriptorStrings.isEmpty)

        let truncated = EDIDParser.parseRawEDID(Data(repeating: 0xFF, count: 64))
        XCTAssertNil(truncated.edidProductName)
        XCTAssertNil(truncated.nativePixelWidth)

        var badHeader = [UInt8](repeating: 0x00, count: 128)
        badHeader[0] = 0x12
        let invalidHeader = EDIDParser.parseRawEDID(Data(badHeader))
        XCTAssertNil(invalidHeader.edidProductName)
        XCTAssertNil(invalidHeader.manufacturerCode)
        XCTAssertNil(invalidHeader.nativePixelWidth)
    }

    func testBestDisplayNameFallbackOrder() {
        let key = DisplayKey(vendorID: 0x0E6F, productID: 0x1606)
        let richEDID = EDIDMetadata(
            edidProductName: "DELL U2723QE",
            manufacturerCode: "CSO",
            nativePixelWidth: 2560,
            nativePixelHeight: 1600,
            panelDescriptorStrings: ["CSOT T3"]
        )

        // 有效本地化名称优先
        XCTAssertEqual(
            EDIDParser.bestDisplayName(localizedName: "Studio Display", edid: richEDID, key: key, isBuiltin: false),
            "Studio Display"
        )

        // localizedName 为空或泛化名 "Display" 时回退到 EDID 型号名
        XCTAssertEqual(
            EDIDParser.bestDisplayName(localizedName: nil, edid: richEDID, key: key, isBuiltin: false),
            "DELL U2723QE"
        )
        XCTAssertEqual(
            EDIDParser.bestDisplayName(localizedName: "", edid: richEDID, key: key, isBuiltin: false),
            "DELL U2723QE"
        )
        XCTAssertEqual(
            EDIDParser.bestDisplayName(localizedName: "Display", edid: richEDID, key: key, isBuiltin: false),
            "DELL U2723QE"
        )

        // 无型号名时回退到面板 ASCII 描述符
        let panelOnlyEDID = EDIDMetadata(
            edidProductName: nil,
            manufacturerCode: "CSO",
            panelDescriptorStrings: ["CSOT T3"]
        )
        let panelFallback = EDIDParser.bestDisplayName(
            localizedName: "Display",
            edid: panelOnlyEDID,
            key: key,
            isBuiltin: false
        )
        XCTAssertTrue(
            panelFallback.contains("CSOT T3"),
            "无型号名时应回退到面板描述符，实际: \(panelFallback)"
        )

        // 全部缺失时仍应返回非空安全名称
        let emptyFallback = EDIDParser.bestDisplayName(
            localizedName: nil,
            edid: EDIDMetadata(),
            key: key,
            isBuiltin: true
        )
        XCTAssertFalse(emptyFallback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
}
