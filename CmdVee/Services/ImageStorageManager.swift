import AppKit
import Foundation

final class ImageStorageManager {
    static let shared = ImageStorageManager()

    private let fileManager = FileManager.default
    private let originalsDirectory: URL
    private let thumbnailsDirectory: URL
    private let memoryCache = NSCache<NSString, NSImage>()

    private init() {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let baseDir = appSupport.appendingPathComponent("ClipManager/Images", isDirectory: true)
        self.originalsDirectory = baseDir.appendingPathComponent("Originals", isDirectory: true)
        self.thumbnailsDirectory = baseDir.appendingPathComponent("Thumbnails", isDirectory: true)

        try? fileManager.createDirectory(at: originalsDirectory, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: thumbnailsDirectory, withIntermediateDirectories: true)
    }

    /// 원본 이미지와 가로 120px 썸네일을 저장하고 파일명을 반환합니다.
    func saveImage(_ image: NSImage, pngData: Data? = nil) -> String? {
        let fileName = "\(UUID().uuidString).png"
        let originalURL = originalsDirectory.appendingPathComponent(fileName)
        let thumbnailURL = thumbnailsDirectory.appendingPathComponent(fileName)

        guard let originalData = pngData ?? makePNGData(from: image) else { return nil }

        do {
            try originalData.write(to: originalURL, options: .atomic)
            if let thumbImage = resizedThumbnail(from: image, targetWidth: 120),
               let thumbData = makePNGData(from: thumbImage) {
                try thumbData.write(to: thumbnailURL, options: .atomic)
                memoryCache.setObject(thumbImage, forKey: fileName as NSString)
            }
            return fileName
        } catch {
            return nil
        }
    }

    /// 붙여넣기용 원본 이미지를 로드합니다.
    func loadOriginalImage(named fileName: String) -> NSImage? {
        let url = originalsDirectory.appendingPathComponent(fileName)
        return NSImage(contentsOf: url)
    }

    /// 붙여넣기용 원본 PNG 데이터를 로드합니다.
    func loadOriginalPNGData(named fileName: String) -> Data? {
        let url = originalsDirectory.appendingPathComponent(fileName)
        return try? Data(contentsOf: url)
    }

    /// 리스트 스크롤 최적화를 위한 120px 썸네일을 로드합니다.
    func loadThumbnail(named fileName: String) -> NSImage? {
        if let cached = memoryCache.object(forKey: fileName as NSString) {
            return cached
        }
        let thumbURL = thumbnailsDirectory.appendingPathComponent(fileName)
        if let image = NSImage(contentsOf: thumbURL) {
            memoryCache.setObject(image, forKey: fileName as NSString)
            return image
        }
        if let original = loadOriginalImage(named: fileName) {
            memoryCache.setObject(original, forKey: fileName as NSString)
            return original
        }
        return nil
    }

    /// 개별 이미지 파일(원본 + 썸네일)을 삭제합니다.
    func deleteImage(named fileName: String?) {
        guard let fileName else { return }
        memoryCache.removeObject(forKey: fileName as NSString)
        let originalURL = originalsDirectory.appendingPathComponent(fileName)
        let thumbnailURL = thumbnailsDirectory.appendingPathComponent(fileName)
        try? fileManager.removeItem(at: originalURL)
        try? fileManager.removeItem(at: thumbnailURL)
    }

    func makePNGData(from image: NSImage) -> Data? {
        if let tiffData = image.tiffRepresentation,
           let bitmap = NSBitmapImageRep(data: tiffData),
           let pngData = bitmap.representation(using: .png, properties: [:]) {
            return pngData
        }
        if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let bitmap = NSBitmapImageRep(cgImage: cgImage)
            return bitmap.representation(using: .png, properties: [:])
        }
        return nil
    }

    private func resizedThumbnail(from image: NSImage, targetWidth: CGFloat) -> NSImage? {
        let originalSize = image.size
        guard originalSize.width > 0, originalSize.height > 0 else { return nil }

        if originalSize.width <= targetWidth {
            return image
        }

        let scale = targetWidth / originalSize.width
        let targetSize = NSSize(
            width: targetWidth,
            height: max(1, round(originalSize.height * scale))
        )

        let thumbnail = NSImage(size: targetSize)
        thumbnail.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(
            in: NSRect(origin: .zero, size: targetSize),
            from: NSRect(origin: .zero, size: originalSize),
            operation: .copy,
            fraction: 1.0
        )
        thumbnail.unlockFocus()
        return thumbnail
    }
}
