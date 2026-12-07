import AppKit
import CryptoKit
import Foundation
import Observation
import SwiftData

@Observable
final class ClipboardMonitor {
    /// CmdVee 내부에서 붙여넣기 시 기록한 클립보드 항목임을 식별하는 마커 타입
    static let internalPasteboardType = NSPasteboard.PasteboardType("devplaceholder.P9FNDQGD.CmdVee.internal")

    /// 캐시할 최대 파일 크기 (100MB)
    private static let maxCachedFileSize: Int64 = 100 * 1024 * 1024

    var isPaused: Bool = false

    /// 팝업에서 항목 선택으로 시스템 클립보드를 덮어쓸 때 중복 감지 방지 플래그
    var isInternalCopy: Bool = false

    private var timer: Timer?
    private var lastChangeCount: Int = NSPasteboard.general.changeCount
    private let modelContext: ModelContext

    /// Finder 등 외부 앱에서 복사된 파일 URL의 Security-Scoped Sandbox Extension을 유지하기 위한 저장소
    private var retainedFileURLs: [String: NSURL] = [:]

    /// 샌드박스/TCC 권한 제한 시에도 원본 파일명으로 다시 붙여넣을 수 있도록 보관하는 로컬 캐시 디렉토리
    private let cachedFilesDirectoryURL: URL = {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first!
        let dir = appSupport
            .appendingPathComponent("ClipManager", isDirectory: true)
            .appendingPathComponent("CachedFiles", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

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
        isInternalCopy = false
    }

    private func checkPasteboard() {
        let pasteboard = NSPasteboard.general
        guard pasteboard.changeCount != lastChangeCount else { return }
        lastChangeCount = pasteboard.changeCount

        if isInternalCopy {
            isInternalCopy = false
            return
        }

        // CmdVee 내부 붙여넣기(PasteService)로 인해 기록된 클립보드 데이터는 재저장하지 않음
        if pasteboard.types?.contains(Self.internalPasteboardType) == true {
            return
        }

        guard !isPaused else { return }

        let rawFrontBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        if isExcludedApp(bundleID: rawFrontBundleID) {
            return
        }
        let sourceAppBundleID = (rawFrontBundleID == Bundle.main.bundleIdentifier) ? "" : rawFrontBundleID

        // 파싱 우선순위: 1. 파일 URL (단, 임시 캡처 파일은 이미지로 처리) -> 2. 이미지 -> 3. 텍스트
        if let nsURLs = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [NSURL],
           let firstNSURL = nsURLs.first {
            // 외부 앱(Finder 등)이 클립보드에 첨부한 Security-Scoped Sandbox Extension을 즉시 소비하여 읽기 권한 확보
            _ = firstNSURL.startAccessingSecurityScopedResource()
            let resolvedURL = firstNSURL.filePathURL ?? (firstNSURL as URL)
            let filePath = resolvedURL.path

            if isTemporaryCaptureFileURL(resolvedURL),
               let image = extractImage(from: pasteboard)
                ?? NSImage(contentsOf: firstNSURL as URL)
                ?? NSImage(contentsOf: resolvedURL) {
                saveImageItem(image: image, sourceAppBundleID: sourceAppBundleID)
                return
            }

            if !filePath.isEmpty {
                retainSecurityScopedURL(firstNSURL, forPath: filePath)
                cacheFileForPasteIfNeeded(sourceNSURL: firstNSURL, resolvedURL: resolvedURL, path: filePath)
                saveFileItem(path: filePath, sourceAppBundleID: sourceAppBundleID)
                return
            }
        }

        if let image = extractImage(from: pasteboard) {
            saveImageItem(image: image, sourceAppBundleID: sourceAppBundleID)
            return
        }

        if let text = pasteboard.string(forType: .string),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            saveTextItem(text: text, sourceAppBundleID: sourceAppBundleID)
        }
    }

    // MARK: - 파일 접근 권한 유지 및 로컬 캐시 관리

    func retainedSecurityScopedURL(forPath path: String) -> NSURL? {
        retainedFileURLs[path]
    }

    private func retainSecurityScopedURL(_ nsURL: NSURL, forPath path: String) {
        _ = nsURL.startAccessingSecurityScopedResource()
        retainedFileURLs[path] = nsURL
    }

    private func releaseSecurityScopedURL(forPath path: String) {
        if let retained = retainedFileURLs.removeValue(forKey: path) {
            retained.stopAccessingSecurityScopedResource()
        }
    }

    private func cacheDirectoryURL(forPath path: String) -> URL {
        let digest = SHA256.hash(data: Data(path.utf8))
        let folderName = digest.map { String(format: "%02x", $0) }.joined()
        return cachedFilesDirectoryURL.appendingPathComponent(folderName, isDirectory: true)
    }

    /// 복사 시점에 확보된 Security-Scoped 권한으로 파일을 로컬 캐시에 복사하여,
    /// 이후 다시 붙여넣기 시 CFPasteboard 샌드박스 검증 실패(-20)가 발생하지 않도록 보장합니다.
    private func cacheFileForPasteIfNeeded(sourceNSURL: NSURL, resolvedURL: URL, path: String) {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            return
        }

        if let attrs = try? fm.attributesOfItem(atPath: path),
           let fileSize = attrs[.size] as? Int64,
           fileSize > Self.maxCachedFileSize {
            return
        }

        let fileName = URL(fileURLWithPath: path).lastPathComponent
        guard !fileName.isEmpty else { return }

        let targetDir = cacheDirectoryURL(forPath: path)
        let destinationURL = targetDir.appendingPathComponent(fileName, isDirectory: false)

        do {
            try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
            if fm.fileExists(atPath: destinationURL.path) {
                try fm.removeItem(at: destinationURL)
            }
            if let data = try? Data(contentsOf: sourceNSURL as URL) {
                try data.write(to: destinationURL, options: .atomic)
            } else if let data = try? Data(contentsOf: resolvedURL) {
                try data.write(to: destinationURL, options: .atomic)
            } else {
                try fm.copyItem(at: resolvedURL, to: destinationURL)
            }
        } catch {
            // 캐시 실패 시에는 원본 경로를 그대로 사용
        }
    }

    /// 다시 붙여넣기 시 사용할 수 있는 캐시된 파일 URL을 반환합니다. (없을 경우 즉시 캐시 생성 시도)
    func cachedOrAccessibleFileURL(forPath path: String) -> URL? {
        let fileName = URL(fileURLWithPath: path).lastPathComponent
        guard !fileName.isEmpty else { return nil }

        let destinationURL = cacheDirectoryURL(forPath: path).appendingPathComponent(fileName, isDirectory: false)
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            return destinationURL
        }

        let resolvedURL = URL(fileURLWithPath: path)
        let sourceNSURL = retainedFileURLs[path] ?? (resolvedURL as NSURL)
        _ = sourceNSURL.startAccessingSecurityScopedResource()
        cacheFileForPasteIfNeeded(sourceNSURL: sourceNSURL, resolvedURL: resolvedURL, path: path)

        if FileManager.default.fileExists(atPath: destinationURL.path) {
            return destinationURL
        }
        return nil
    }

    private func deleteCachedFile(forPath path: String) {
        releaseSecurityScopedURL(forPath: path)
        let targetDir = cacheDirectoryURL(forPath: path)
        try? FileManager.default.removeItem(at: targetDir)
    }

    private func isTemporaryCaptureFileURL(_ url: URL) -> Bool {
        let path = url.path
        let tempDir = NSTemporaryDirectory()
        return path.hasPrefix(tempDir)
            || path.hasPrefix("/var/folders/")
            || path.hasPrefix("/private/var/folders/")
            || path.hasPrefix("/tmp/")
            || path.hasPrefix("/private/tmp/")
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
        let additionalImageTypes = [
            NSPasteboard.PasteboardType("public.jpeg"),
            NSPasteboard.PasteboardType("public.heic")
        ]
        for type in additionalImageTypes {
            if let data = pasteboard.data(forType: type),
               let image = NSImage(data: data) {
                return image
            }
        }
        if let images = pasteboard.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
           let firstImage = images.first {
            return firstImage
        }
        if NSImage.canInit(with: pasteboard),
           let image = NSImage(pasteboard: pasteboard) {
            return image
        }
        return nil
    }

    private func saveFileItem(path: String, sourceAppBundleID: String) {
        let fileTypeRaw = ClipboardItemType.fileURL.rawValue
        let descriptor = FetchDescriptor<ClipboardItem>(
            predicate: #Predicate { $0.typeRawValue == fileTypeRaw && $0.content == path },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        if let existingItems = try? modelContext.fetch(descriptor),
           let primaryItem = existingItems.first(where: { $0.isPinned }) ?? existingItems.first {
            primaryItem.createdAt = Date()
            if !sourceAppBundleID.isEmpty {
                primaryItem.sourceAppBundleID = sourceAppBundleID
            }
            for extra in existingItems where extra.id != primaryItem.id && !extra.isPinned {
                modelContext.delete(extra)
            }
            saveAndTrimHistory()
            return
        }

        let item = ClipboardItem(
            type: .fileURL,
            content: path,
            sourceAppBundleID: sourceAppBundleID
        )
        modelContext.insert(item)
        saveAndTrimHistory()
    }

    private func saveImageItem(image: NSImage, sourceAppBundleID: String) {
        guard let pngData = ImageStorageManager.shared.makePNGData(from: image) else { return }
        let width = Int(image.size.width)
        let height = Int(image.size.height)
        let content = "이미지 (\(width)×\(height))"

        // 동일한 이미지 데이터가 이미 히스토리에 존재하는지 확인하여 중복 저장 대신 우선순위(createdAt)만 갱신
        let imageTypeRaw = ClipboardItemType.image.rawValue
        let descriptor = FetchDescriptor<ClipboardItem>(
            predicate: #Predicate { $0.typeRawValue == imageTypeRaw && $0.content == content },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        if let candidates = try? modelContext.fetch(descriptor) {
            let matchingItems = candidates.filter { candidate in
                guard let existingFileName = candidate.imageFileName,
                      let existingData = ImageStorageManager.shared.loadOriginalPNGData(named: existingFileName) else {
                    return false
                }
                return existingData == pngData
            }

            if let primaryItem = matchingItems.first(where: { $0.isPinned }) ?? matchingItems.first {
                primaryItem.createdAt = Date()
                if !sourceAppBundleID.isEmpty {
                    primaryItem.sourceAppBundleID = sourceAppBundleID
                }
                // 만약 이전에 중복 생성된 고정되지 않은 동일 이미지 항목이 더 있다면 정리
                for extra in matchingItems where extra.id != primaryItem.id && !extra.isPinned {
                    if let extraFileName = extra.imageFileName {
                        ImageStorageManager.shared.deleteImage(named: extraFileName)
                    }
                    modelContext.delete(extra)
                }
                saveAndTrimHistory()
                return
            }
        }

        guard let fileName = ImageStorageManager.shared.saveImage(image, pngData: pngData) else { return }
        let item = ClipboardItem(
            type: .image,
            content: content,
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
            if duplicate.type == .fileURL {
                deleteCachedFile(forPath: duplicate.content)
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
                if item.type == .fileURL {
                    deleteCachedFile(forPath: item.content)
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
        if item.type == .fileURL {
            deleteCachedFile(forPath: item.content)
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
            if item.type == .fileURL {
                deleteCachedFile(forPath: item.content)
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
