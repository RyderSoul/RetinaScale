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

    func testParse4KDisplayIDExtensionOverrides1080PBaseBlock() {
        var base = [UInt8](makeValid128ByteEDID(nativeWidth: 1920, nativeHeight: 1080))
        base[126] = 1 // 1 extension block

        // Build 128-byte DisplayID 2.0 extension block (tag 0x70) with Type VII detailed timing (0x22) for 3840x2160
        var ext = [UInt8](repeating: 0, count: 128)
        ext[0] = 0x70 // DisplayID extension tag
        ext[1] = 0x20 // Version 2.0
        ext[2] = 23   // Section payload bytes (3-byte block header + 20-byte timing)
        ext[3] = 0x00
        ext[4] = 0x00

        // Data block at offset 5: tag 0x22 (Type VII timing), rev 0, len 20
        ext[5] = 0x22
        ext[6] = 0x00
        ext[7] = 20

        // 20-byte timing payload at offset 8..27: hActive-1 at [4..5], vActive-1 at [12..13]
        let hActiveMinus1 = UInt16(3840 - 1)
        let vActiveMinus1 = UInt16(2160 - 1)
        ext[8 + 3] = 0x80 // Preferred timing flag
        ext[8 + 4] = UInt8(hActiveMinus1 & 0xFF)
        ext[8 + 5] = UInt8((hActiveMinus1 >> 8) & 0xFF)
        ext[8 + 12] = UInt8(vActiveMinus1 & 0xFF)
        ext[8 + 13] = UInt8((vActiveMinus1 >> 8) & 0xFF)

        let combined = Data(base + ext)
        let parsed = EDIDParser.parseRawEDID(combined)
        XCTAssertEqual(parsed.nativePixelWidth, 3840)
        XCTAssertEqual(parsed.nativePixelHeight, 2160)
    }

    func testParse4KCTA861ExtensionOverrides1080PBaseBlock() {
        var base = [UInt8](makeValid128ByteEDID(nativeWidth: 1920, nativeHeight: 1080))
        base[126] = 1 // 1 extension block

        // Build 128-byte CTA-861 extension block (tag 0x02) with a Video Data Block containing VIC 97 (3840x2160 @ 60Hz)
        var ext = [UInt8](repeating: 0, count: 128)
        ext[0] = 0x02 // CTA-861 tag
        ext[1] = 0x03 // Revision 3
        ext[2] = 7    // DTD offset (data blocks occupy bytes 4..6)
        ext[3] = 0x00
        ext[4] = (2 << 5) | 2 // Tag 2 (Video Data Block), length 2
        ext[5] = 0x80 | 97    // VIC 97 (3840x2160), native bit set
        ext[6] = 16           // VIC 16 (1920x1080)

        let combined = Data(base + ext)
        let parsed = EDIDParser.parseRawEDID(combined)
        XCTAssertEqual(parsed.nativePixelWidth, 3840)
        XCTAssertEqual(parsed.nativePixelHeight, 2160)
    }
}
