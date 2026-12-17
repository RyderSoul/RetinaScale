import CoreAudio
import XCTest
@testable import RetinaScaleCore

final class DisplayControlTests: XCTestCase {

    // MARK: - Color Mode Parsing & Sorting

    func testParseCADisplayColorModes() {
        let rgb10SDR = DisplayColorMode.parse(
            width: 2560,
            height: 1600,
            refreshRate: 165.0,
            colorModeString: "RGBFullRange",
            colorModeIsYCbCr: false,
            hdrModeString: "SDR",
            colorGamut: "gamut_SRGB",
            bitDepth: 10,
            isVRR: false,
            isVirtual: false,
            description: "<CADisplayMode 2560 x 1600 fmt:RGBCalibrated_10bit range:full>"
        )
        XCTAssertEqual(rgb10SDR.encoding, .rgb)
        XCTAssertEqual(rgb10SDR.bitDepth, 10)
        XCTAssertEqual(rgb10SDR.range, .full)
        XCTAssertEqual(rgb10SDR.dynamicRange, .sdr)
        XCTAssertFalse(rgb10SDR.dynamicRange.isHDR)
        XCTAssertEqual(rgb10SDR.shortSummary, "RGB 10-bit SDR")

        let rgb10HDR = DisplayColorMode.parse(
            width: 2560,
            height: 1600,
            refreshRate: 165.0,
            colorModeString: "RGBFullRange",
            colorModeIsYCbCr: false,
            hdrModeString: "HDR10",
            colorGamut: "gamut_SRGB",
            bitDepth: 10,
            isVRR: true,
            isVirtual: false,
            description: "<CADisplayMode 2560 x 1600 fmt:RGB_PQ_10bit range:full>"
        )
        XCTAssertEqual(rgb10HDR.encoding, .rgb)
        XCTAssertEqual(rgb10HDR.dynamicRange, .hdr10)
        XCTAssertTrue(rgb10HDR.dynamicRange.isHDR)
        XCTAssertTrue(rgb10HDR.isVRR)
        XCTAssertTrue(rgb10HDR.title.contains("HDR10"))
        XCTAssertTrue(rgb10HDR.title.contains("VRR"))

        let ycbcr422HDR = DisplayColorMode.parse(
            width: 2560,
            height: 1600,
            refreshRate: 60.0,
            colorModeString: "YCbCrLimitedRange",
            colorModeIsYCbCr: true,
            hdrModeString: "HDR10",
            colorGamut: "gamut_SRGB",
            bitDepth: 12,
            isVRR: false,
            isVirtual: false,
            description: "<CADisplayMode 2560 x 1600 fmt:YCbCr422_PQ_12bit range:limited>"
        )
        XCTAssertEqual(ycbcr422HDR.encoding, .ycbcr422)
        XCTAssertEqual(ycbcr422HDR.bitDepth, 12)
        XCTAssertEqual(ycbcr422HDR.range, .limited)
        XCTAssertEqual(ycbcr422HDR.dynamicRange, .hdr10)

        let ycbcr444 = DisplayColorMode.parse(
            width: 2560,
            height: 1600,
            refreshRate: 165.0,
            colorModeString: "YCbCrLimitedRange",
            colorModeIsYCbCr: true,
            hdrModeString: "SDR",
            colorGamut: "gamut_SRGB",
            bitDepth: 8,
            isVRR: false,
            isVirtual: false,
            description: "<CADisplayMode 2560 x 1600 fmt:YCbCr444_8bit range:limited>"
        )
        XCTAssertEqual(ycbcr444.encoding, .ycbcr444)
        XCTAssertEqual(ycbcr444.bitDepth, 8)
        XCTAssertEqual(ycbcr444.range, .limited)

        let snap = ColorModeSnapshot(
            currentMode: rgb10SDR,
            availableModes: [ycbcr422HDR, ycbcr444, rgb10HDR, rgb10SDR],
            supportsHDR: true,
            isHDREnabled: false,
            isSupported: true
        )
        let sorted = snap.modesForNativeResolution(nativeWidth: 2560, nativeHeight: 1600)
        XCTAssertEqual(sorted.count, 4)
        // SDR RGB 10-bit should sort ahead of YCbCr and HDR modes
        XCTAssertEqual(sorted.first?.id, rgb10SDR.id)
    }

    // MARK: - DDC/CI Packet Framing, Parsing & IORegistry Bus Extraction

    func testDDCGetAndSetVCPPacketChecksums() {
        let getBrightness = DDCControlService.buildGetVCPPacket(vcpCode: 0x10)
        // Expected: [0x82, 0x01, 0x10, 0x6E ^ 0x51 ^ 0x82 ^ 0x01 ^ 0x10]
        let expectedGetChecksum: UInt8 = 0x6E ^ 0x51 ^ 0x82 ^ 0x01 ^ 0x10
        XCTAssertEqual(getBrightness, [0x82, 0x01, 0x10, expectedGetChecksum])

        let setVolume50 = DDCControlService.buildSetVCPPacket(vcpCode: 0x62, value: 50)
        let expectedSetChecksum: UInt8 = 0x6E ^ 0x51 ^ 0x84 ^ 0x03 ^ 0x62 ^ 0x00 ^ 0x32
        XCTAssertEqual(setVolume50, [0x84, 0x03, 0x62, 0x00, 0x32, expectedSetChecksum])
    }

    func testDDCParseVCPReply() {
        // Valid reply for VCP 0x10 (Brightness): max = 100 (0x0064), current = 75 (0x004B)
        let validReply: [UInt8] = [0x6E, 0x88, 0x02, 0x00, 0x10, 0x00, 0x00, 0x64, 0x00, 0x4B, 0x00, 0x00]
        let parsed = DDCControlService.parseVCPReply(validReply, expectedCode: 0x10)
        XCTAssertEqual(parsed, DDCValue(current: 75, max: 100))
        XCTAssertEqual(parsed?.percent, 75)
        XCTAssertEqual(DDCValue.rawValue(forPercent: 50, max: 255), 128)

        // Unsupported result code (reply[3] == 0x01)
        let unsupportedReply: [UInt8] = [0x6E, 0x88, 0x02, 0x01, 0x10, 0x00, 0x00, 0x64, 0x00, 0x4B, 0x00, 0x00]
        XCTAssertNil(DDCControlService.parseVCPReply(unsupportedReply, expectedCode: 0x10))

        // Mismatched VCP code
        XCTAssertNil(DDCControlService.parseVCPReply(validReply, expectedCode: 0x62))

        // Truncated buffer
        XCTAssertNil(DDCControlService.parseVCPReply([0x6E, 0x88, 0x02], expectedCode: 0x10))
    }

    func testExtractAppleSiliconDisplayBusToken() {
        let clcdPath = "IOService:/AppleARMPE/arm-io/AppleT600xIO/dispext0@88000000/AppleCLCD2"
        let proxyPath = "IOService:/AppleARMPE/arm-io/AppleT600xIO/dcpext0@89C00000/AppleASCWrapV4/dispext0:dcpav-service-epic:0/DCPAVServiceProxy"
        let dcpOnlyPath = "IOService:/AppleARMPE/arm-io/AppleT600xIO/dcpext2@8AC00000/DCPAVServiceProxy"
        let embeddedPath = "IOService:/AppleARMPE/arm-io/AppleT600xIO/disp0@8A000000/AppleCLCD2"

        XCTAssertEqual(DDCControlService.extractBusToken(fromIORegistryPath: clcdPath), "dispext0")
        XCTAssertEqual(DDCControlService.extractBusToken(fromIORegistryPath: proxyPath), "dispext0")
        XCTAssertEqual(DDCControlService.extractBusToken(fromIORegistryPath: dcpOnlyPath), "dispext2")
        XCTAssertEqual(DDCControlService.extractBusToken(fromIORegistryPath: embeddedPath), "disp0")
    }

    // MARK: - Software Gamma LUT Computation

    func testSoftwareGammaLUTIdentityAndDimming() {
        let identity = BrightnessControlService.computeGammaLUT(
            adjustment: SoftwareImageAdjustment(),
            tableSize: 256
        )
        XCTAssertEqual(identity.count, 256)
        XCTAssertEqual(identity.first ?? -1, 0.0, accuracy: 0.0001)
        XCTAssertEqual(identity.last ?? -1, 1.0, accuracy: 0.0001)
        XCTAssertEqual(identity[128], Float(128.0 / 255.0), accuracy: 0.001)

        let dimmed = BrightnessControlService.computeGammaLUT(
            adjustment: SoftwareImageAdjustment(brightness: 0.5, contrast: 1.0, gamma: 1.0),
            tableSize: 256
        )
        XCTAssertEqual(dimmed.first ?? -1, 0.0, accuracy: 0.0001)
        XCTAssertEqual(dimmed.last ?? -1, 0.5, accuracy: 0.001)
        for i in 1..<dimmed.count {
            XCTAssertGreaterThanOrEqual(dimmed[i], dimmed[i - 1], "亮度曲线应保持单调递增")
        }
    }

    // MARK: - Legacy Config Backwards Compatibility

    func testLegacyV1ProfileJSONDecodesCleanly() throws {
        let legacyJSON = """
        {
          "schemaVersion": 1,
          "showResolutionInMenuBar": true,
          "showBuiltinDisplay": false,
          "enableSafetyRevertCountdown": true,
          "safetyRevertSeconds": 15,
          "profiles": {
            "e6f-1606": {
              "profileKey": "e6f-1606",
              "displayName": "CSOT T3",
              "nativePixelWidth": 2560,
              "nativePixelHeight": 1600,
              "preferredLogicalWidth": 2048,
              "preferredLogicalHeight": 1280,
              "preferredHiDPI": true,
              "preferredRefreshRate": 165.0,
              "customScalePercents": [135],
              "customResolutions": [],
              "autoApplyOnReconnect": false,
              "updatedAt": "2026-12-16T08:00:00Z"
            }
          }
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(RetinaScaleConfig.self, from: Data(legacyJSON.utf8))

        XCTAssertEqual(decoded.schemaVersion, 1)
        XCTAssertTrue(decoded.showResolutionInMenuBar)
        let profile = try XCTUnwrap(decoded.profiles["e6f-1606"])
        XCTAssertEqual(profile.preferredLogicalWidth, 2048)
        XCTAssertFalse(profile.autoApplyOnReconnect)
        XCTAssertFalse(profile.configProtection.enabled)
        XCTAssertTrue(profile.softwareAdjustment.isDefault)
        XCTAssertNil(profile.preferredColorModeID)
        XCTAssertNil(profile.preferredColorProfilePath)
    }

    // MARK: - Native Resolution Arbitration & Native HiDPI Merging

    func testResolveNativeDimensionsPrefers4KNativeFlagOverStale1080PEDID() {
        let stale1080EDID = EDIDMetadata(nativePixelWidth: 1920, nativePixelHeight: 1080)
        let modes: [DisplayModeInfo] = [
            DisplayModeInfo(
                ioDisplayModeID: 1,
                logicalWidth: 1920,
                logicalHeight: 1080,
                pixelWidth: 3840,
                pixelHeight: 2160,
                refreshRate: 144.0,
                isUsableForDesktopGUI: true,
                ioFlags: 0x02000007 // kDisplayModeNativeFlag
            ),
            DisplayModeInfo(
                ioDisplayModeID: 2,
                logicalWidth: 3840,
                logicalHeight: 2160,
                pixelWidth: 3840,
                pixelHeight: 2160,
                refreshRate: 144.0,
                isUsableForDesktopGUI: true,
                ioFlags: 0x02000003 // kDisplayModeNativeFlag
            )
        ]

        let resolved = DisplayManager.resolveNativeDimensions(
            displayID: 2,
            edid: stale1080EDID,
            allModes: modes,
            currentMode: modes[0],
            colorModeSnapshot: nil
        )
        XCTAssertEqual(resolved.0, 3840)
        XCTAssertEqual(resolved.1, 2160)
    }

    func testResolveNativeDimensionsIgnoresOverrideVirtualModesOn2KPanel() {
        let edid2K = EDIDMetadata(nativePixelWidth: 2560, nativePixelHeight: 1600)
        let modes: [DisplayModeInfo] = [
            DisplayModeInfo(
                ioDisplayModeID: 1,
                logicalWidth: 2560,
                logicalHeight: 1600,
                pixelWidth: 2560,
                pixelHeight: 1600,
                refreshRate: 165.0,
                isUsableForDesktopGUI: true,
                ioFlags: 0x02000003 // true native panel
            ),
            // Synthetic override mode (no kDisplayModeNativeFlag)
            DisplayModeInfo(
                ioDisplayModeID: 2,
                logicalWidth: 2048,
                logicalHeight: 1280,
                pixelWidth: 4096,
                pixelHeight: 2560,
                refreshRate: 165.0,
                isUsableForDesktopGUI: true,
                ioFlags: 0x00000003
            )
        ]
        let caSnap = ColorModeSnapshot(
            currentMode: DisplayColorMode(
                width: 2560, height: 1600, refreshRate: 165,
                encoding: .rgb, bitDepth: 10, range: .full, dynamicRange: .sdr, isVirtual: false
            ),
            availableModes: [
                DisplayColorMode(
                    width: 5120, height: 2880, refreshRate: 165,
                    encoding: .rgb, bitDepth: 8, range: .full, dynamicRange: .sdr, isVirtual: true
                ),
                DisplayColorMode(
                    width: 2560, height: 1600, refreshRate: 165,
                    encoding: .rgb, bitDepth: 10, range: .full, dynamicRange: .sdr, isVirtual: false
                )
            ],
            supportsHDR: true,
            isHDREnabled: false,
            isSupported: true
        )

        let resolved = DisplayManager.resolveNativeDimensions(
            displayID: 2,
            edid: edid2K,
            allModes: modes,
            currentMode: modes[1],
            colorModeSnapshot: caSnap
        )
        XCTAssertEqual(resolved.0, 2560)
        XCTAssertEqual(resolved.1, 1600)
    }

    func testMergeNativeHiDPIModesPreservesSystem4KHiDPIModes() {
        let basePresets = ScalingCalculator.generateProportionalPresets(
            nativeWidth: 3840,
            nativeHeight: 2160,
            maxBackingWidth: 7680,
            maxBackingHeight: 4320
        )
        let systemModes: [DisplayModeInfo] = [
            // Aspect-matched native HiDPI mode not in defaultPercents (300% = 1280x720)
            DisplayModeInfo(
                ioDisplayModeID: 10,
                logicalWidth: 1280,
                logicalHeight: 720,
                pixelWidth: 2560,
                pixelHeight: 1440,
                refreshRate: 144.0,
                isUsableForDesktopGUI: true,
                ioFlags: 0
            ),
            // Distorted aspect ratio (4:3 on 16:9) should NOT be merged
            DisplayModeInfo(
                ioDisplayModeID: 11,
                logicalWidth: 1600,
                logicalHeight: 1200,
                pixelWidth: 3200,
                pixelHeight: 2400,
                refreshRate: 60.0,
                isUsableForDesktopGUI: true,
                ioFlags: 0
            )
        ]

        let merged = ScalingCalculator.mergeNativeHiDPIModes(
            basePresets,
            nativeWidth: 3840,
            nativeHeight: 2160,
            availableModes: systemModes
        )
        XCTAssertTrue(merged.contains { $0.logicalWidth == 2560 && $0.logicalHeight == 1440 })
        XCTAssertTrue(merged.contains { $0.logicalWidth == 1280 && $0.logicalHeight == 720 })
        XCTAssertFalse(merged.contains { $0.logicalWidth == 1600 && $0.logicalHeight == 1200 })
    }

    // MARK: - CoreAudio DDC Volume Routing

    func testAudioOutputRoutingPrefersDDCForExternalDisplayAudioOnly() {
        let dpMonitor = DefaultAudioOutputInfo(
            deviceID: 10,
            name: "LG HDR 4K",
            transportType: kAudioDeviceTransportTypeDisplayPort,
            hasSystemVolumeControl: false
        )
        XCTAssertTrue(dpMonitor.shouldRouteVolumeKeysToDDC)

        let hdmiMonitor = DefaultAudioOutputInfo(
            deviceID: 11,
            name: "DELL U2723QE",
            transportType: kAudioDeviceTransportTypeHDMI,
            hasSystemVolumeControl: true
        )
        XCTAssertTrue(hdmiMonitor.shouldRouteVolumeKeysToDDC)

        let airpods = DefaultAudioOutputInfo(
            deviceID: 12,
            name: "AirPods Pro",
            transportType: kAudioDeviceTransportTypeBluetooth,
            hasSystemVolumeControl: true
        )
        XCTAssertFalse(airpods.shouldRouteVolumeKeysToDDC)

        let builtinSpeakers = DefaultAudioOutputInfo(
            deviceID: 13,
            name: "MacBook Pro Speakers",
            transportType: kAudioDeviceTransportTypeBuiltIn,
            hasSystemVolumeControl: true
        )
        XCTAssertFalse(builtinSpeakers.shouldRouteVolumeKeysToDDC)
    }

    func testBestMatchingDDCDisplayIDMatchesAudioDeviceNameThenCursor() {
        let candidates: [(displayID: CGDirectDisplayID, name: String)] = [
            (2, "DELL U2723QE"),
            (3, "LG HDR 4K")
        ]

        // Exact/contains match on audio device name wins over cursor
        XCTAssertEqual(
            AudioOutputHelper.bestMatchingDDCDisplayID(
                audioDeviceName: "LG HDR 4K",
                candidates: candidates,
                cursorDisplayID: 2,
                selectedDisplayID: 2
            ),
            3
        )

        // When audio device name is generic, falls back to cursor display
        XCTAssertEqual(
            AudioOutputHelper.bestMatchingDDCDisplayID(
                audioDeviceName: "Display Audio",
                candidates: candidates,
                cursorDisplayID: 2,
                selectedDisplayID: 3
            ),
            2
        )
    }
}
