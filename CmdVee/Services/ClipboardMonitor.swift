import AppKit
import Foundation
import Observation
import SwiftData

@Observable
final class ClipboardMonitor {
    var isPaused: Bool = false

    /// 팝업에서 항목 선택으로 시스템 클립보드를 덮어쓸 때 중복 감지 방지 플래그
    var isInternalCopy: Bool = false

    private var timer: Timer?
    private var lastChangeCount: Int = NSPasteboard.general.changeCount
    private let modelContext: ModelContext

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        self.lastChangeCount = NSPasteboard.general.changeCount
    }

    func startMonitoring() {
        stopMonitoring()
        lastChangeCount = NSPasteboard.general.changeCount

        timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.checkPasteboard()
            }
        }
        if let timer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    func stopMonitoring() {
        timer?.invalidate()
        timer = nil
    }

    func syncChangeCount() {
        lastChangeCount = NSPasteboard.general.changeCount
    }

    private func checkPasteboard() {
        let pasteboard = NSPasteboard.general
        guard pasteboard.changeCount != lastChangeCount else { return }
        lastChangeCount = pasteboard.changeCount

        if isInternalCopy {
            isInternalCopy = false
            return
        }

        guard !isPaused else { return }

        let frontAppBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        if frontAppBundleID == Bundle.main.bundleIdentifier {
            return
        }

        if isExcludedApp(bundleID: frontAppBundleID) {
            return
        }

        // 파싱 우선순위: 1. 파일 URL -> 2. 이미지 -> 3. 텍스트
        if let urls = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL],
           let firstURL = urls.first {
            saveFileItem(path: firstURL.path, sourceAppBundleID: frontAppBundleID)
            return
        }

        if let image = extractImage(from: pasteboard) {
            saveImageItem(image: image, sourceAppBundleID: frontAppBundleID)
            return
        }

        if let text = pasteboard.string(forType: .string),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            saveTextItem(text: text, sourceAppBundleID: frontAppBundleID)
        }
    }

    private func extractImage(from pasteboard: NSPasteboard) -> NSImage? {
        if let pngData = pasteboard.data(forType: .png),
           let image = NSImage(data: pngData) {
            return image
        }
        if let tiffData = pasteboard.data(forType: .tiff),
           let image = NSImage(data: tiffData) {
            return image
        }
        return nil
    }

    private func saveFileItem(path: String, sourceAppBundleID: String) {
        removeExistingDuplicate(type: .fileURL, content: path)
        let item = ClipboardItem(
            type: .fileURL,
            content: path,
            sourceAppBundleID: sourceAppBundleID
        )
        modelContext.insert(item)
        saveAndTrimHistory()
    }

    private func saveImageItem(image: NSImage, sourceAppBundleID: String) {
        guard let fileName = ImageStorageManager.shared.saveImage(image) else { return }
        let width = Int(image.size.width)
        let height = Int(image.size.height)
        let item = ClipboardItem(
            type: .image,
            content: "이미지 (\(width)×\(height))",
            imageFileName: fileName,
            sourceAppBundleID: sourceAppBundleID
        )
        modelContext.insert(item)
        saveAndTrimHistory()
    }

    private func saveTextItem(text: String, sourceAppBundleID: String) {
        removeExistingDuplicate(type: .text, content: text)
        let item = ClipboardItem(
            type: .text,
            content: text,
            sourceAppBundleID: sourceAppBundleID
        )
        modelContext.insert(item)
        saveAndTrimHistory()
    }

    private func removeExistingDuplicate(type: ClipboardItemType, content: String) {
        let rawType = type.rawValue
        let descriptor = FetchDescriptor<ClipboardItem>(
            predicate: #Predicate { $0.typeRawValue == rawType && $0.content == content }
        )
        guard let duplicates = try? modelContext.fetch(descriptor) else { return }
        for duplicate in duplicates where !duplicate.isPinned {
            if let imageFileName = duplicate.imageFileName {
                ImageStorageManager.shared.deleteImage(named: imageFileName)
            }
            modelContext.delete(duplicate)
        }
    }

    func saveAndTrimHistory() {
        let rawLimit = UserDefaults.standard.integer(forKey: "maxHistoryCount")
        let maxCount = (10...50).contains(rawLimit) ? rawLimit : 30

        let descriptor = FetchDescriptor<ClipboardItem>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        guard let allItems = try? modelContext.fetch(descriptor) else { return }

        let unpinnedItems = allItems.filter { !$0.isPinned }
        if unpinnedItems.count > maxCount {
            let overflowItems = unpinnedItems.dropFirst(maxCount)
            for item in overflowItems {
                if let imageFileName = item.imageFileName {
                    ImageStorageManager.shared.deleteImage(named: imageFileName)
                }
                modelContext.delete(item)
            }
        }

        try? modelContext.save()
    }

    func deleteItem(_ item: ClipboardItem) {
        if let imageFileName = item.imageFileName {
            ImageStorageManager.shared.deleteImage(named: imageFileName)
        }
        modelContext.delete(item)
        try? modelContext.save()
    }

    func clearUnpinnedItems() {
        let descriptor = FetchDescriptor<ClipboardItem>(
            predicate: #Predicate { $0.isPinned == false }
        )
        guard let unpinnedItems = try? modelContext.fetch(descriptor) else { return }
        for item in unpinnedItems {
            if let imageFileName = item.imageFileName {
                ImageStorageManager.shared.deleteImage(named: imageFileName)
            }
            modelContext.delete(item)
        }
        try? modelContext.save()
    }

    private func isExcludedApp(bundleID: String) -> Bool {
        guard !bundleID.isEmpty else { return false }
        let excludedList = Self.loadExcludedBundleIDs()
        return excludedList.contains(bundleID)
    }

    static func loadExcludedBundleIDs() -> [String] {
        guard let raw = UserDefaults.standard.string(forKey: "excludedAppBundleIDs"),
              let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return decoded
    }

    static func saveExcludedBundleIDs(_ bundleIDs: [String]) {
        guard let data = try? JSONEncoder().encode(bundleIDs),
              let json = String(data: data, encoding: .utf8) else {
            return
        }
        UserDefaults.standard.set(json, forKey: "excludedAppBundleIDs")
    }
}
