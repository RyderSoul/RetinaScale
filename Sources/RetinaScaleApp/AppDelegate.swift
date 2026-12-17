import AppKit
import Combine
import RetinaScaleCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var viewModel: RetinaScaleViewModel?
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var cancellables: Set<AnyCancellable> = []
    private var wakeObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let viewModel = RetinaScaleViewModel()
        self.viewModel = viewModel

        setupStatusItem()
        setupPopover(with: viewModel)
        bindMenuBarSummary(to: viewModel)
        observeSystemWake(viewModel: viewModel)
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        viewModel?.invalidateSafetyTimer()
        MediaKeyController.shared.stop()
        BrightnessControlService.shared.resetAllSoftwareAdjustments()
        VirtualHiDPIService.shared.stopAllSessions()
        DisplayManager.shared.stopMonitoring()
    }

    // MARK: - Setup

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: 24)
        self.statusItem = item
        if let button = item.button {
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(handleStatusItemClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            updateStatusButtonAppearance(summary: "", tooltip: "RetinaScale", hasVirtualSession: false)
        }
    }

    private func setupPopover(with viewModel: RetinaScaleViewModel) {
        let popover = NSPopover()
        popover.contentSize = NSSize(width: 368, height: 680)
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        let rootView = PopoverRootView(
            viewModel: viewModel,
            onQuitRequested: {
                NSApp.terminate(nil)
            }
        )
        let hostingController = NSHostingController(rootView: rootView)
        hostingController.preferredContentSize = NSSize(width: 368, height: 680)
        popover.contentViewController = hostingController
        self.popover = popover
    }

    private func bindMenuBarSummary(to viewModel: RetinaScaleViewModel) {
        Publishers.CombineLatest3(
            viewModel.$allDisplays,
            viewModel.$selectedDisplayID,
            viewModel.$config
        )
        .receive(on: RunLoop.main)
        .sink { [weak self, weak viewModel] _, _, _ in
            guard let self, let viewModel else { return }
            self.updateStatusButtonAppearance(
                summary: viewModel.menuBarSummaryText,
                tooltip: viewModel.menuBarTooltipText,
                hasVirtualSession: !VirtualHiDPIService.shared.activeSessions.isEmpty
            )
        }
        .store(in: &cancellables)
    }

    private func observeSystemWake(viewModel: RetinaScaleViewModel) {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak viewModel] _ in
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                viewModel?.handleSystemWake()
            }
        }
    }

    private func updateStatusButtonAppearance(summary: String, tooltip: String, hasVirtualSession: Bool) {
        guard let button = statusItem?.button else { return }
        let symbolName = hasVirtualSession ? "sparkles.rectangle.stack" : "display"
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "RetinaScale")?
            .withSymbolConfiguration(symbolConfig)
        image?.isTemplate = true
        button.image = image
        button.toolTip = tooltip
        button.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)

        if summary.isEmpty {
            button.title = ""
            button.imagePosition = .imageOnly
            statusItem?.length = 24
        } else {
            button.title = " \(summary)"
            button.imagePosition = .imageLeading
            statusItem?.length = NSStatusItem.variableLength
        }
    }

    // MARK: - Actions

    @objc private func handleStatusItemClick(_ sender: Any?) {
        guard let event = NSApp.currentEvent else {
            togglePopover()
            return
        }

        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    private func togglePopover() {
        guard let popover, let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            viewModel?.refreshDisplays(triggerAutoApply: false)
            viewModel?.refreshMediaKeyStatus()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func showContextMenu() {
        guard let statusItem, let button = statusItem.button else { return }
        if popover?.isShown == true {
            popover?.performClose(nil)
        }

        let menu = NSMenu()
        let openItem = NSMenuItem(title: "打开 RetinaScale 面板", action: #selector(menuOpenPopover), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let refreshItem = NSMenuItem(title: "刷新显示器列表", action: #selector(menuRefreshDisplays), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        if let viewModel, let target = viewModel.selectedDisplay ?? viewModel.externalDisplays.first {
            menu.addItem(.separator())
            let header = NSMenuItem(title: "快速切换 · \(target.name)", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)

            let presets = viewModel.presets(for: target)
            let isVirtual = viewModel.activeVirtualSession(for: target.displayID) != nil
            let availablePresets = presets.filter { preset in
                isVirtual || ScalingCalculator.isPresetAvailableNatively(preset, in: target.allModes)
            }

            if availablePresets.isEmpty {
                let emptyItem = NSMenuItem(title: "  暂无已开放的原生 HiDPI 档位", action: nil, keyEquivalent: "")
                emptyItem.isEnabled = false
                menu.addItem(emptyItem)
            } else {
                for preset in availablePresets {
                    let title = "  \(preset.uiScalePercent)% · \(preset.resolutionText)\(isVirtual ? " (虚拟)" : "")"
                    let item = NSMenuItem(title: title, action: #selector(menuApplyPreset(_:)), keyEquivalent: "")
                    item.target = self
                    item.representedObject = preset
                    if viewModel.isPresetActive(preset, for: target) {
                        item.state = .on
                    }
                    menu.addItem(item)
                }
            }
        }

        if !VirtualHiDPIService.shared.activeSessions.isEmpty {
            menu.addItem(.separator())
            let stopVirtualItem = NSMenuItem(title: "停止全部虚拟 HiDPI", action: #selector(menuStopAllVirtual), keyEquivalent: "")
            stopVirtualItem.target = self
            menu.addItem(stopVirtualItem)
        }

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出 RetinaScale", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        button.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuOpenPopover() {
        togglePopover()
    }

    @objc private func menuRefreshDisplays() {
        viewModel?.refreshDisplays(triggerAutoApply: false)
    }

    @objc private func menuApplyPreset(_ sender: NSMenuItem) {
        guard let preset = sender.representedObject as? ProportionalPreset,
              let viewModel else { return }
        if let target = viewModel.selectedDisplay ?? viewModel.externalDisplays.first {
            viewModel.selectedDisplayID = target.displayID
        }
        viewModel.applyPreset(preset)
    }

    @objc private func menuStopAllVirtual() {
        viewModel?.stopAllVirtualSessions()
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }
}
