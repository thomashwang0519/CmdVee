import AppKit
import SwiftData
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var previousApp: NSRunningApplication?

    var modelContainer: ModelContainer!
    var clipboardMonitor: ClipboardMonitor!

    func applicationDidFinishLaunching(_ notification: Notification) {
        registerDefaultPreferences()
        setupModelContainerAndMonitor()

        // persistHistory == false 인 경우 앱 시작 시 비고정 항목 정리
        cleanUpUnpinnedHistoryIfNeeded()

        setupStatusItem()
        setupPopover()
        setupGlobalHotkey()

        // 손쉬운 사용(Accessibility) 권한 상태 확인 (미허용 시 시스템 프롬프트 요청)
        _ = PasteService.shared.checkAccessibilityPermission(prompt: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        clipboardMonitor?.stopMonitoring()
        HotkeyManager.shared.unregister()

        // persistHistory == false 인 경우 앱 종료 시 고정(Pin)된 항목을 제외한 일반 기록 정리
        cleanUpUnpinnedHistoryIfNeeded()
    }

    private func registerDefaultPreferences() {
        UserDefaults.standard.register(defaults: [
            "maxHistoryCount": 30,
            "persistHistory": true,
            "excludedAppBundleIDs": "[]"
        ])
    }

    private func setupModelContainerAndMonitor() {
        do {
            let schema = Schema([ClipboardItem.self])
            let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
            modelContainer = try ModelContainer(for: schema, configurations: [config])
            clipboardMonitor = ClipboardMonitor(modelContext: modelContainer.mainContext)
            clipboardMonitor.startMonitoring()
        } catch {
            fatalError("SwiftData ModelContainer 초기화 실패: \(error)")
        }
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(
                systemSymbolName: "doc.on.clipboard",
                accessibilityDescription: "ClipManager"
            )
            button.action = #selector(handleStatusItemClick(_:))
            button.target = self
        }
        self.statusItem = item
    }

    private func setupPopover() {
        popover.contentSize = NSSize(width: 360, height: 460)
        popover.behavior = .transient
        popover.animates = true

        let contentView = PopoverContentView(
            monitor: clipboardMonitor,
            onSelectItem: { [weak self] selectedItem in
                guard let self else { return }
                PasteService.shared.copyAndPaste(
                    item: selectedItem,
                    monitor: self.clipboardMonitor,
                    modelContext: self.modelContainer.mainContext,
                    targetApp: self.previousApp,
                    closePopover: { [weak self] in
                        self?.closePopover()
                    }
                )
            },
            onClosePopover: { [weak self] in
                self?.closePopover()
            }
        )
        .modelContainer(modelContainer)

        popover.contentViewController = NSHostingController(rootView: contentView)
    }

    private func setupGlobalHotkey() {
        HotkeyManager.shared.registerOptionV { [weak self] in
            self?.togglePopover()
        }
    }

    @objc private func handleStatusItemClick(_ sender: AnyObject?) {
        togglePopover()
    }

    func togglePopover() {
        if popover.isShown {
            closePopover()
        } else {
            showPopover()
        }
    }

    private func showPopover() {
        guard let button = statusItem?.button else { return }

        // 팝업을 열기 직전 활성화된 외부 앱을 기록하여 붙여넣기 시 포커스 복귀에 사용
        if let frontApp = NSWorkspace.shared.frontmostApplication,
           frontApp.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = frontApp
        }

        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func closePopover() {
        guard popover.isShown else { return }
        popover.performClose(nil)
    }

    private func cleanUpUnpinnedHistoryIfNeeded() {
        let persistHistory = UserDefaults.standard.bool(forKey: "persistHistory")
        guard !persistHistory else { return }
        clipboardMonitor?.clearUnpinnedItems()
    }
}
