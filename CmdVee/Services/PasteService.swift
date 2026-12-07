import AppKit
import ApplicationServices
import Carbon
import Darwin
import Foundation
import SwiftData

@_silgen_name("sandbox_extension_issue_file")
private func c_sandbox_extension_issue_file(
    _ extensionClass: UnsafePointer<CChar>,
    _ path: UnsafePointer<CChar>,
    _ flags: UInt32
) -> UnsafeMutablePointer<CChar>?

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
            pasteboard.setData(Data(), forType: ClipboardMonitor.internalPasteboardType)

        case .image:
            if let fileName = item.imageFileName {
                if let pngData = ImageStorageManager.shared.loadOriginalPNGData(named: fileName),
                   let image = NSImage(data: pngData) {
                    let pasteboardItem = NSPasteboardItem()
                    pasteboardItem.setData(pngData, forType: .png)
                    if let tiffData = image.tiffRepresentation {
                        pasteboardItem.setData(tiffData, forType: .tiff)
                    }
                    pasteboardItem.setData(Data(), forType: ClipboardMonitor.internalPasteboardType)
                    pasteboard.writeObjects([pasteboardItem])
                } else if let image = ImageStorageManager.shared.loadOriginalImage(named: fileName) {
                    pasteboard.writeObjects([image])
                    pasteboard.setData(Data(), forType: ClipboardMonitor.internalPasteboardType)
                }
            }

        case .fileURL:
            writeFileToPasteboard(path: item.content, monitor: monitor, pasteboard: pasteboard)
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

    /// 파일 URL을 클립보드에 기록합니다.
    /// 원본 경로에 대해 CFPasteboard 샌드박스 확장 토큰 발급이 불가능한 경우,
    /// 복사 시점에 로컬 캐시된 동일 파일명의 URL을 사용하여 pboard 검증 거부(-20)를 방지합니다.
    private func writeFileToPasteboard(
        path: String,
        monitor: ClipboardMonitor,
        pasteboard: NSPasteboard
    ) {
        if let retainedURL = monitor.retainedSecurityScopedURL(forPath: path) {
            _ = retainedURL.startAccessingSecurityScopedResource()
        }

        let targetURL: URL
        if canIssuePasteboardSandboxExtension(forPath: path) {
            targetURL = URL(fileURLWithPath: path)
        } else if let cachedURL = monitor.cachedOrAccessibleFileURL(forPath: path),
                  canIssuePasteboardSandboxExtension(forPath: cachedURL.path) {
            targetURL = cachedURL
        } else {
            targetURL = (monitor.retainedSecurityScopedURL(forPath: path) as URL?) ?? URL(fileURLWithPath: path)
        }

        pasteboard.writeObjects([targetURL as NSURL])
        pasteboard.setPropertyList(
            [targetURL.path],
            forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")
        )
        pasteboard.setData(Data(), forType: ClipboardMonitor.internalPasteboardType)
    }

    /// CFPasteboard가 public.file-url 등록 시 내부적으로 수행하는 sandbox_extension_issue_file 가능 여부를 사전 검증합니다.
    private func canIssuePasteboardSandboxExtension(forPath path: String) -> Bool {
        guard FileManager.default.fileExists(atPath: path) else { return false }
        return path.withCString { pathPtr in
            "com.apple.app-sandbox.read".withCString { classPtr in
                guard let token = c_sandbox_extension_issue_file(classPtr, pathPtr, 0) else {
                    return false
                }
                free(token)
                return true
            }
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
