import AppKit
import SwiftUI

struct ClipboardRowView: View {
    let item: ClipboardItem
    let isSelected: Bool
    let onSelect: () -> Void
    let onTogglePin: () -> Void
    let onDelete: () -> Void

    @State private var isHovered: Bool = false

    private var fileExists: Bool {
        item.fileExists
    }

    var body: some View {
        HStack(spacing: 10) {
            leadingThumbnailOrIcon

            VStack(alignment: .leading, spacing: 3) {
                mainContentView

                HStack(spacing: 6) {
                    Text(typeLabel)
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    if item.type == .fileURL && !fileExists {
                        Label("원본 파일 없음", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }

                    Spacer(minLength: 0)

                    Text(item.createdAt, style: .relative)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                Button(action: onTogglePin) {
                    Image(systemName: item.isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(item.isPinned ? .orange : .secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(item.isPinned ? "고정 해제" : "상단 고정")
                .opacity(item.isPinned || isHovered || isSelected ? 1 : 0.35)

                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("삭제")
                .opacity(isHovered || isSelected ? 1 : 0.35)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(backgroundColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            onSelect()
        }
        .onHover { hovering in
            isHovered = hovering
        }
    }

    @ViewBuilder
    private var leadingThumbnailOrIcon: some View {
        switch item.type {
        case .text:
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.secondary.opacity(0.12))
                    .frame(width: 34, height: 34)
                Image(systemName: "doc.plaintext")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
            }

        case .image:
            if let fileName = item.imageFileName,
               let thumbnail = ImageStorageManager.shared.loadThumbnail(named: fileName) {
                Image(nsImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 48, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
                    )
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.secondary.opacity(0.12))
                        .frame(width: 48, height: 36)
                    Image(systemName: "photo")
                        .foregroundStyle(.secondary)
                }
            }

        case .fileURL:
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.secondary.opacity(0.12))
                    .frame(width: 34, height: 34)
                if fileExists {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: item.content))
                        .resizable()
                        .scaledToFit()
                        .frame(width: 26, height: 26)
                } else {
                    Image(systemName: "doc.badge.exclamationmark")
                        .font(.system(size: 16))
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    @ViewBuilder
    private var mainContentView: some View {
        switch item.type {
        case .text:
            Text(item.content.replacingOccurrences(of: "\n", with: " ↵ "))
                .font(.system(size: 13))
                .lineLimit(2)
                .foregroundStyle(.primary)

        case .image:
            Text(item.content)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(.primary)

        case .fileURL:
            VStack(alignment: .leading, spacing: 1) {
                Text(item.displayFileName)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .strikethrough(!fileExists, color: .orange)
                    .foregroundStyle(fileExists ? .primary : .secondary)

                Text(item.content)
                    .font(.system(size: 10))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var typeLabel: String {
        switch item.type {
        case .text:
            return "텍스트"
        case .image:
            return "이미지"
        case .fileURL:
            return "파일 경로"
        }
    }

    private var backgroundColor: Color {
        if isSelected {
            return Color.accentColor.opacity(0.18)
        } else if isHovered {
            return Color.primary.opacity(0.06)
        } else {
            return Color.clear
        }
    }
}
