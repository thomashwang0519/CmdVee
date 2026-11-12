import Foundation
import SwiftData

enum ClipboardItemType: String, Codable, Sendable {
    case text
    case image
    case fileURL
}

@Model
final class ClipboardItem {
    @Attribute(.unique) var id: UUID
    var typeRawValue: String
    var content: String            // 텍스트 내용 또는 파일/폴더 경로
    var imageFileName: String?     // 이미지 타입일 경우 로컬 저장 파일명
    var sourceAppBundleID: String  // 복사 출처 앱 ID
    var isPinned: Bool             // 상단 고정 여부
    var createdAt: Date            // 생성 일시

    var type: ClipboardItemType {
        get { ClipboardItemType(rawValue: typeRawValue) ?? .text }
        set { typeRawValue = newValue.rawValue }
    }

    init(
        id: UUID = UUID(),
        type: ClipboardItemType,
        content: String,
        imageFileName: String? = nil,
        sourceAppBundleID: String = "",
        isPinned: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.typeRawValue = type.rawValue
        self.content = content
        self.imageFileName = imageFileName
        self.sourceAppBundleID = sourceAppBundleID
        self.isPinned = isPinned
        self.createdAt = createdAt
    }

    var fileExists: Bool {
        guard type == .fileURL else { return true }
        return FileManager.default.fileExists(atPath: content)
    }

    var displayFileName: String {
        guard type == .fileURL else { return content }
        return URL(fileURLWithPath: content).lastPathComponent
    }
}
