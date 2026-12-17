import XCTest
@testable import RetinaScaleCore

final class OverridePlistTests: XCTestCase {

    func testOverrideFilePathUsesLowercaseHexWithoutLeadingZeros() {
        let key = DisplayKey(vendorID: 0x0E6F, productID: 0x1606)
        let path = OverridePlistService.overrideFilePath(for: key)

        XCTAssertEqual(
            path,
            "/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-e6f/DisplayProductID-1606"
        )

        let paddedKey = DisplayKey(vendorID: 0x004C, productID: 0x000A)
        XCTAssertEqual(
            OverridePlistService.overrideFilePath(for: paddedKey),
            "/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-4c/DisplayProductID-a"
        )
    }

    func testEncodeScaleEntry12BigEndianBytes() {
        let data = OverridePlistService.encodeScaleEntry12(width: 2048, height: 1280, flags: 1)
        let expected = Data([
            0x00, 0x00, 0x08, 0x00,
            0x00, 0x00, 0x05, 0x00,
            0x00, 0x00, 0x00, 0x01
        ])

        XCTAssertEqual(data, expected)
        XCTAssertEqual(data.count, 12)
    }

    func testEncodeScaleEntry16BigEndianBytes() {
        let data = OverridePlistService.encodeScaleEntry16(
            width: 4096,
            height: 2560,
            flags1: 9,
            flags2: 0x00A0_0000
        )
        let expected = Data([
            0x00, 0x00, 0x10, 0x00,
            0x00, 0x00, 0x0A, 0x00,
            0x00, 0x00, 0x00, 0x09,
            0x00, 0xA0, 0x00, 0x00
        ])

        XCTAssertEqual(data, expected)
        XCTAssertEqual(data.count, 16)
    }

    func testEncodeScaleResolutionsFiltersExceedingMaxBackingWidth() {
        let validPreset = ProportionalPreset(
            logicalWidth: 2048,
            logicalHeight: 1280,
            uiScalePercent: 125,
            label: "2048×1280"
        )
        let oversizedPreset = ProportionalPreset(
            logicalWidth: 3200,
            logicalHeight: 2000,
            uiScalePercent: 80,
            label: "3200×2000"
        )

        let entries = OverridePlistService.encodeScaleResolutions(
            for: [validPreset, oversizedPreset],
            maxBackingWidth: 6144
        )

        XCTAssertFalse(entries.isEmpty)
        let expectedHiDPI = OverridePlistService.encodeScaleEntry16(
            width: 4096,
            height: 2560,
            flags1: 9,
            flags2: 0x00A0_0000
        )
        let disallowedHiDPI = OverridePlistService.encodeScaleEntry16(
            width: 6400,
            height: 4000,
            flags1: 9,
            flags2: 0x00A0_0000
        )

        XCTAssertTrue(entries.contains(expectedHiDPI))
        XCTAssertFalse(entries.contains(disallowedHiDPI), "超过 maxBackingWidth 的 2x 档位不应编码进 scale-resolutions")
    }

    func testBuildOverrideDictionaryPreservesBasePlistOmitsEDIDAndSerializesXML() throws {
        let key = DisplayKey(vendorID: 0x0E6F, productID: 0x1606)
        let presets = [
            ProportionalPreset(logicalWidth: 2048, logicalHeight: 1280, uiScalePercent: 125, label: "2048×1280"),
            ProportionalPreset(logicalWidth: 1920, logicalHeight: 1200, uiScalePercent: 133, label: "1920×1200")
        ]
        let baseSystemPlist: [String: Any] = [
            "DisplayProductName": "Legacy Panel",
            "IODisplayEDID": Data([0x00, 0xFF, 0xFF, 0xFF]),
            "ExistingCustomProperty": "keep-me",
            "ExistingNumericFlag": 123
        ]

        let dict = OverridePlistService.buildOverrideDictionary(
            for: key,
            displayName: "CSOT 2560×1600",
            presets: presets,
            maxBackingWidth: 7680,
            baseSystemPlist: baseSystemPlist
        )

        XCTAssertNil(dict["IODisplayEDID"], "Override plist 不应写入 IODisplayEDID")
        XCTAssertEqual(dict["ExistingCustomProperty"] as? String, "keep-me")
        XCTAssertEqual(dict["ExistingNumericFlag"] as? Int, 123)

        let scaleResolutions = dict["scale-resolutions"] as? [Data]
        XCTAssertNotNil(scaleResolutions)
        XCTAssertFalse(scaleResolutions?.isEmpty ?? true)

        let xmlData = try OverridePlistService.serializeOverrideXML(dictionary: dict)
        let decodedAny = try PropertyListSerialization.propertyList(
            from: xmlData,
            options: [],
            format: nil
        )
        let decoded = try XCTUnwrap(decodedAny as? [String: Any])

        XCTAssertNil(decoded["IODisplayEDID"])
        XCTAssertEqual(decoded["ExistingCustomProperty"] as? String, "keep-me")
        let decodedScales = try XCTUnwrap(decoded["scale-resolutions"] as? [Data])
        XCTAssertEqual(decodedScales, scaleResolutions)
    }
}
