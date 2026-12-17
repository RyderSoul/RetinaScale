import XCTest
@testable import RetinaScaleCore

final class ScalingCalculatorTests: XCTestCase {

    // MARK: - 2K 16:10 (2560x1600, M1 Pro 7680px)

    func test2K16x10ProportionalPresetsOnM1Pro() {
        let nativeWidth = 2560
        let nativeHeight = 1600
        let maxBackingWidth = 7680
        let maxBackingHeight = 4320

        let presets = ScalingCalculator.generateProportionalPresets(
            nativeWidth: nativeWidth,
            nativeHeight: nativeHeight,
            maxBackingWidth: maxBackingWidth,
            maxBackingHeight: maxBackingHeight,
            customScalePercents: [],
            customResolutions: []
        )

        XCTAssertFalse(presets.isEmpty, "2K 16:10 应生成等比例 HiDPI 预设")

        let expectedPairs: [(Int, Int)] = [
            (2048, 1280),
            (1920, 1200),
            (1600, 1000),
            (1440, 900),
            (1280, 800)
        ]

        for (w, h) in expectedPairs {
            XCTAssertTrue(
                presets.contains { $0.logicalWidth == w && $0.logicalHeight == h },
                "2K 16:10 预设应包含 \(w)x\(h)"
            )
        }

        for preset in presets {
            XCTAssertEqual(preset.logicalWidth % 2, 0, "逻辑宽度 \(preset.logicalWidth) 必须为偶数")
            XCTAssertEqual(preset.logicalHeight % 2, 0, "逻辑高度 \(preset.logicalHeight) 必须为偶数")
            XCTAssertLessThanOrEqual(preset.backingWidth, maxBackingWidth, "2x 渲染宽度不得超过 7680px")

            let error = ScalingCalculator.aspectRatioErrorPercent(
                logicalWidth: preset.logicalWidth,
                logicalHeight: preset.logicalHeight,
                nativeWidth: nativeWidth,
                nativeHeight: nativeHeight
            )
            XCTAssertLessThanOrEqual(error, 0.5, "\(preset.id) 宽高比误差 \(error)% 超过 0.5%")
        }
    }

    // MARK: - 4K 16:9 (3840x2160, M1 Pro 7680px vs Base M1 6144px)

    func test4K16x9ProportionalPresetsOnM1Pro() {
        let nativeWidth = 3840
        let nativeHeight = 2160
        let maxBackingWidth = 7680
        let maxBackingHeight = 4320

        let presets = ScalingCalculator.generateProportionalPresets(
            nativeWidth: nativeWidth,
            nativeHeight: nativeHeight,
            maxBackingWidth: maxBackingWidth,
            maxBackingHeight: maxBackingHeight,
            customScalePercents: [],
            customResolutions: []
        )

        let expectedPairs: [(Int, Int)] = [
            (3008, 1692),
            (2560, 1440),
            (2304, 1296),
            (2048, 1152),
            (1920, 1080)
        ]

        for (w, h) in expectedPairs {
            XCTAssertTrue(
                presets.contains { $0.logicalWidth == w && $0.logicalHeight == h },
                "4K 16:9 (M1 Pro) 预设应包含 \(w)x\(h)"
            )
        }

        for preset in presets {
            XCTAssertEqual(preset.logicalWidth % 2, 0)
            XCTAssertEqual(preset.logicalHeight % 2, 0)
            XCTAssertLessThanOrEqual(preset.backingWidth, maxBackingWidth)

            let error = ScalingCalculator.aspectRatioErrorPercent(
                logicalWidth: preset.logicalWidth,
                logicalHeight: preset.logicalHeight,
                nativeWidth: nativeWidth,
                nativeHeight: nativeHeight
            )
            XCTAssertLessThanOrEqual(error, 0.5, "\(preset.id) 应保持 16:9 比例")
        }
    }

    func test4K16x9FiltersExceedingBaseM1BackingLimit() {
        let nativeWidth = 3840
        let nativeHeight = 2160
        let baseM1MaxBackingWidth = 6144
        let baseM1MaxBackingHeight = 3456

        let presets = ScalingCalculator.generateProportionalPresets(
            nativeWidth: nativeWidth,
            nativeHeight: nativeHeight,
            maxBackingWidth: baseM1MaxBackingWidth,
            maxBackingHeight: baseM1MaxBackingHeight,
            customScalePercents: [],
            customResolutions: []
        )

        XCTAssertFalse(presets.isEmpty)

        for preset in presets {
            XCTAssertLessThanOrEqual(
                preset.logicalWidth,
                3072,
                "Base M1 上限 6144px 下不应生成逻辑宽 > 3072 的档位: \(preset.id)"
            )
            XCTAssertLessThanOrEqual(
                preset.backingWidth,
                baseM1MaxBackingWidth,
                "Base M1 2x 渲染宽不得超过 6144px: \(preset.id)"
            )
        }

        // 常见合法档位仍应保留
        XCTAssertTrue(presets.contains { $0.logicalWidth == 2560 && $0.logicalHeight == 1440 })
        XCTAssertTrue(presets.contains { $0.logicalWidth == 1920 && $0.logicalHeight == 1080 })

        // 115% 缩放 (~3339px > 3072px) 应被拒绝
        let oversized = ScalingCalculator.presetForZoomPercent(
            115,
            nativeWidth: nativeWidth,
            nativeHeight: nativeHeight,
            maxBackingWidth: baseM1MaxBackingWidth,
            maxBackingHeight: baseM1MaxBackingHeight
        )
        XCTAssertNil(oversized, "超出 Base M1 6144px 渲染上限的缩放百分比应返回 nil")
    }

    // MARK: - 2K 16:9, 21:9 Ultrawide, 1080P

    func test2K16x9ProportionalPresets() {
        let presets = ScalingCalculator.generateProportionalPresets(
            nativeWidth: 2560,
            nativeHeight: 1440,
            maxBackingWidth: 7680,
            maxBackingHeight: 4320,
            customScalePercents: [],
            customResolutions: []
        )

        XCTAssertFalse(presets.isEmpty)
        XCTAssertTrue(presets.contains { $0.logicalWidth == 1920 && $0.logicalHeight == 1080 })
        XCTAssertTrue(presets.contains { $0.logicalWidth == 1280 && $0.logicalHeight == 720 })

        for preset in presets {
            XCTAssertEqual(preset.logicalWidth % 2, 0)
            XCTAssertEqual(preset.logicalHeight % 2, 0)
            let error = ScalingCalculator.aspectRatioErrorPercent(
                logicalWidth: preset.logicalWidth,
                logicalHeight: preset.logicalHeight,
                nativeWidth: 2560,
                nativeHeight: 1440
            )
            XCTAssertLessThanOrEqual(error, 0.5)
        }
    }

    func test21x9UltrawideProportionalPresets() {
        let nativeWidth = 3440
        let nativeHeight = 1440

        let presets = ScalingCalculator.generateProportionalPresets(
            nativeWidth: nativeWidth,
            nativeHeight: nativeHeight,
            maxBackingWidth: 7680,
            maxBackingHeight: 4320,
            customScalePercents: [],
            customResolutions: []
        )

        XCTAssertFalse(presets.isEmpty, "21:9 带鱼屏应生成等比例预设")
        XCTAssertTrue(presets.contains { $0.logicalWidth == 1720 && $0.logicalHeight == 720 })

        for preset in presets {
            XCTAssertEqual(preset.logicalWidth % 2, 0)
            XCTAssertEqual(preset.logicalHeight % 2, 0)
            XCTAssertLessThanOrEqual(preset.backingWidth, 7680)
            let error = ScalingCalculator.aspectRatioErrorPercent(
                logicalWidth: preset.logicalWidth,
                logicalHeight: preset.logicalHeight,
                nativeWidth: nativeWidth,
                nativeHeight: nativeHeight
            )
            XCTAssertLessThanOrEqual(error, 0.5, "21:9 预设 \(preset.id) 不应变形")
        }
    }

    func test1080PProportionalPresets() {
        let presets = ScalingCalculator.generateProportionalPresets(
            nativeWidth: 1920,
            nativeHeight: 1080,
            maxBackingWidth: 7680,
            maxBackingHeight: 4320,
            customScalePercents: [],
            customResolutions: []
        )

        XCTAssertFalse(presets.isEmpty, "1080P 显示器应生成等比例预设")
        for preset in presets {
            XCTAssertEqual(preset.logicalWidth % 2, 0)
            XCTAssertEqual(preset.logicalHeight % 2, 0)
            let error = ScalingCalculator.aspectRatioErrorPercent(
                logicalWidth: preset.logicalWidth,
                logicalHeight: preset.logicalHeight,
                nativeWidth: 1920,
                nativeHeight: 1080
            )
            XCTAssertLessThanOrEqual(error, 0.5)
        }
    }

    // MARK: - Custom Scale Percents & Custom Resolution Validation

    func testCustomScalePercentsAndCustomResolutions() {
        let customRes = CustomLogicalResolution(width: 2240, height: 1400)
        let presets = ScalingCalculator.generateProportionalPresets(
            nativeWidth: 2560,
            nativeHeight: 1600,
            maxBackingWidth: 7680,
            maxBackingHeight: 4320,
            customScalePercents: [135],
            customResolutions: [customRes]
        )

        XCTAssertTrue(
            presets.contains { $0.logicalWidth == 2240 && $0.logicalHeight == 1400 && $0.isCustom },
            "合法自定义分辨率应被合并进预设列表"
        )
    }

    func testValidateCustomResolutionRejectsInvalidAndAcceptsValid() {
        // 奇数宽度
        let oddWidth = ScalingCalculator.validateCustomResolution(
            logicalWidth: 2049,
            logicalHeight: 1280,
            nativeWidth: 2560,
            nativeHeight: 1600,
            maxBackingWidth: 7680,
            maxBackingHeight: 4320
        )
        if case .success = oddWidth {
            XCTFail("奇数宽度应被 validateCustomResolution 拦截")
        }

        // 奇数高度
        let oddHeight = ScalingCalculator.validateCustomResolution(
            logicalWidth: 2048,
            logicalHeight: 1281,
            nativeWidth: 2560,
            nativeHeight: 1600,
            maxBackingWidth: 7680,
            maxBackingHeight: 4320
        )
        if case .success = oddHeight {
            XCTFail("奇数高度应被 validateCustomResolution 拦截")
        }

        // 超出 Base M1 6144px 渲染上限 (3200 * 2 = 6400 > 6144)
        let exceedingLimit = ScalingCalculator.validateCustomResolution(
            logicalWidth: 3200,
            logicalHeight: 1800,
            nativeWidth: 3840,
            nativeHeight: 2160,
            maxBackingWidth: 6144,
            maxBackingHeight: 3456
        )
        if case .success = exceedingLimit {
            XCTFail("超出 maxBackingWidth 的自定义分辨率应被拦截")
        }

        // 过小分辨率
        let tooSmall = ScalingCalculator.validateCustomResolution(
            logicalWidth: 320,
            logicalHeight: 200,
            nativeWidth: 2560,
            nativeHeight: 1600,
            maxBackingWidth: 7680,
            maxBackingHeight: 4320
        )
        if case .success = tooSmall {
            XCTFail("过小分辨率应被 validateCustomResolution 拦截")
        }

        // 合法自定义分辨率
        let valid = ScalingCalculator.validateCustomResolution(
            logicalWidth: 2048,
            logicalHeight: 1280,
            nativeWidth: 2560,
            nativeHeight: 1600,
            maxBackingWidth: 7680,
            maxBackingHeight: 4320
        )
        switch valid {
        case .success(let preset):
            XCTAssertEqual(preset.logicalWidth, 2048)
            XCTAssertEqual(preset.logicalHeight, 1280)
            XCTAssertTrue(preset.isCustom)
        case .failure(let error):
            XCTFail("合法分辨率不应失败: \(error)")
        }
    }

    // MARK: - Mode Matching & Native Availability

    func testBestMatchingModePrefersHiDPIAndHighRefreshRate() {
        let modes: [DisplayModeInfo] = [
            DisplayModeInfo(
                ioDisplayModeID: 1,
                logicalWidth: 1920,
                logicalHeight: 1200,
                pixelWidth: 1920,
                pixelHeight: 1200,
                refreshRate: 165.0,
                isUsableForDesktopGUI: true,
                ioFlags: 0
            ),
            DisplayModeInfo(
                ioDisplayModeID: 2,
                logicalWidth: 1920,
                logicalHeight: 1200,
                pixelWidth: 3840,
                pixelHeight: 2400,
                refreshRate: 60.0,
                isUsableForDesktopGUI: true,
                ioFlags: 0
            ),
            DisplayModeInfo(
                ioDisplayModeID: 3,
                logicalWidth: 1920,
                logicalHeight: 1200,
                pixelWidth: 3840,
                pixelHeight: 2400,
                refreshRate: 165.0,
                isUsableForDesktopGUI: true,
                ioFlags: 0
            ),
            DisplayModeInfo(
                ioDisplayModeID: 4,
                logicalWidth: 1600,
                logicalHeight: 1000,
                pixelWidth: 1600,
                pixelHeight: 1000,
                refreshRate: 60.0,
                isUsableForDesktopGUI: true,
                ioFlags: 0
            )
        ]

        let bestAuto = ScalingCalculator.bestMatchingMode(
            logicalWidth: 1920,
            logicalHeight: 1200,
            preferHiDPI: true,
            preferredRefreshRate: nil,
            in: modes
        )
        XCTAssertEqual(bestAuto?.ioDisplayModeID, 3, "未指定刷新率时应优先选中 165Hz HiDPI 模式")

        let best60Hz = ScalingCalculator.bestMatchingMode(
            logicalWidth: 1920,
            logicalHeight: 1200,
            preferHiDPI: true,
            preferredRefreshRate: 60.0,
            in: modes
        )
        XCTAssertEqual(best60Hz?.ioDisplayModeID, 2, "指定 60Hz 时应准确命中 60Hz HiDPI 模式")

        let hidpiPreset = ProportionalPreset(logicalWidth: 1920, logicalHeight: 1200, uiScalePercent: 133, label: "1920×1200")
        let lodpiOnlyPreset = ProportionalPreset(logicalWidth: 1600, logicalHeight: 1000, uiScalePercent: 160, label: "1600×1000")

        XCTAssertTrue(ScalingCalculator.isPresetAvailableNatively(hidpiPreset, in: modes))
        XCTAssertFalse(ScalingCalculator.isPresetAvailableNatively(lodpiOnlyPreset, in: modes))
    }

    // MARK: - HardwareInfoService Max Backing Width

    func testHardwareInfoServiceMaxBackingWidth() {
        XCTAssertEqual(HardwareInfoService.maxBackingWidth(forChipBrand: "Apple M1", architecture: "arm64"), 6144)
        XCTAssertEqual(HardwareInfoService.maxBackingWidth(forChipBrand: "Apple M2", architecture: "arm64"), 6144)
        XCTAssertEqual(HardwareInfoService.maxBackingWidth(forChipBrand: "Apple M3", architecture: "arm64"), 6144)

        XCTAssertEqual(HardwareInfoService.maxBackingWidth(forChipBrand: "Apple M1 Pro", architecture: "arm64"), 7680)
        XCTAssertEqual(HardwareInfoService.maxBackingWidth(forChipBrand: "Apple M1 Max", architecture: "arm64"), 7680)
        XCTAssertEqual(HardwareInfoService.maxBackingWidth(forChipBrand: "Apple M1 Ultra", architecture: "arm64"), 7680)
        XCTAssertEqual(HardwareInfoService.maxBackingWidth(forChipBrand: "Apple M4", architecture: "arm64"), 7680)

        XCTAssertEqual(HardwareInfoService.maxBackingWidth(forChipBrand: "Intel(R) Core(TM) i9-9980HK", architecture: "x86_64"), 7680)
    }
}
