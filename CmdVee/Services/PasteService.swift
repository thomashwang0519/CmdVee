import AppKit
import ApplicationServices
import Carbon
import Foundation
import SwiftData

final class PasteService {
    static let shared = PasteService()

    private init() {}

    /// 손쉬운 사용(Accessibility) 권한 여부를 확인하고 필요 시 권한 프롬프트를 표시합니다.
    @discardableResult
    func checkAccessibilityPermission(prompt: Bool = false) -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// 선택한 항목을 시스템 클립보드 1순위로 덮어쓰고, 직전 앱으로 포커스를 복귀시켜 Cmd+V를 전송합니다.
    func copyAndPaste(
        item: ClipboardItem,
        monitor: ClipboardMonitor,
        modelContext: ModelContext,
        targetApp: NSRunningApplication?,
        closePopover: @escaping () -> Void
    ) {
        monitor.isInternalCopy = true

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        switch item.type {
        case .text:
            pasteboard.setString(item.content, forType: .string)

        case .image:
            if let fileName = item.imageFileName,
               let image = ImageStorageManager.shared.loadOriginalImage(named: fileName) {
                pasteboard.writeObjects([image])
            }

        case .fileURL:
            let fileURL = NSURL(fileURLWithPath: item.content)
            pasteboard.writeObjects([fileURL])
        }

        monitor.syncChangeCount()

        // 선택한 항목을 최신 순위로 갱신
        item.createdAt = Date()
        try? modelContext.save()

        closePopover()

        guard let targetApp else { return }
        targetApp.activate(options: [.activateIgnoringOtherApps])

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            self.simulateCommandV()
        }
    }

    private func simulateCommandV() {
        guard checkAccessibilityPermission(prompt: true) else { return }

        let source = CGEventSource(stateID: .hidSystemState)
        let keyCodeV = CGKeyCode(kVK_ANSI_V) // 0x09

        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCodeV, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCodeV, keyDown: false) else {
            return
        }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand

        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}
