import AppKit
import SwiftData
import SwiftUI

struct PopoverContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openSettings) private var openSettings

    @Query(sort: \ClipboardItem.createdAt, order: .reverse)
    private var rawItems: [ClipboardItem]

    @Bindable var monitor: ClipboardMonitor
    let onSelectItem: (ClipboardItem) -> Void
    let onClosePopover: () -> Void

    @State private var selectedIndex: Int = 0
    @State private var keyEventMonitor: Any?
    @State private var hasAccessibilityPermission: Bool = PasteService.shared.checkAccessibilityPermission()

    /// 고정(Pin)된 항목을 상단에, 나머지는 최신순으로 정렬
    private var items: [ClipboardItem] {
        let pinned = rawItems.filter(\.isPinned)
        let unpinned = rawItems.filter { !$0.isPinned }
        return pinned + unpinned
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            if !hasAccessibilityPermission {
                accessibilityBanner
            }

            Divider()

            if items.isEmpty {
                emptyStateView
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                ClipboardRowView(
                                    item: item,
                                    isSelected: index == selectedIndex,
                                    onSelect: {
                                        selectedIndex = index
                                        onSelectItem(item)
                                    },
                                    onTogglePin: {
                                        togglePin(for: item)
                                    },
                                    onDelete: {
                                        deleteItem(item, at: index)
                                    }
                                )
                                .id(item.id)
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: selectedIndex) { _, newIndex in
                        guard items.indices.contains(newIndex) else { return }
                        withAnimation(.easeInOut(duration: 0.1)) {
                            proxy.scrollTo(items[newIndex].id, anchor: nil)
                        }
                    }
                }
            }

            Divider()

            footerBar
        }
        .frame(width: 360, height: 460)
        .onAppear {
            selectedIndex = 0
            hasAccessibilityPermission = PasteService.shared.checkAccessibilityPermission()
            setupKeyMonitor()
        }
        .onDisappear {
            removeKeyMonitor()
        }
        .onChange(of: items.count) { _, newCount in
            if newCount == 0 {
                selectedIndex = 0
            } else if selectedIndex >= newCount {
                selectedIndex = max(0, newCount - 1)
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.on.clipboard.fill")
                .foregroundStyle(.tint)
            Text("클립보드 히스토리")
                .font(.system(size: 13, weight: .semibold))

            Spacer()

            Button {
                monitor.isPaused.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: monitor.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 10))
                    Text(monitor.isPaused ? "재개" : "일시정지")
                        .font(.system(size: 11, weight: .medium))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(monitor.isPaused ? Color.orange.opacity(0.2) : Color.secondary.opacity(0.12))
                )
                .foregroundStyle(monitor.isPaused ? .orange : .primary)
            }
            .buttonStyle(.plain)
            .help(monitor.isPaused ? "클립보드 감지 재개" : "클립보드 감지 일시정지")

            Button {
                monitor.clearUnpinnedItems()
                selectedIndex = 0
            } label: {
                Text("전체 지우기")
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(Color.secondary.opacity(0.12))
                    )
            }
            .buttonStyle(.plain)
            .disabled(items.allSatisfy(\.isPinned))
            .help("고정된 항목을 제외한 모든 기록을 삭제합니다")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var accessibilityBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.raised.fill")
                .foregroundStyle(.orange)
                .font(.system(size: 12))

            Text("자동 붙여넣기(Cmd+V)를 위해 손쉬운 사용 권한이 필요합니다.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2)

            Spacer()

            Button("권한 설정") {
                PasteService.shared.openAccessibilitySettings()
            }
            .font(.system(size: 11, weight: .medium))
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.1))
    }

    private var emptyStateView: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: monitor.isPaused ? "pause.circle" : "clipboard")
                .font(.system(size: 32))
                .foregroundStyle(.tertiary)
            Text(monitor.isPaused ? "클립보드 기록이 일시정지되었습니다." : "저장된 클립보드 내역이 없습니다.")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            Text("Cmd + C로 텍스트, 이미지, 파일을 복사하면 여기에 표시됩니다.")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footerBar: some View {
        HStack {
            Text("↑↓ 이동 · ⏎ 붙여넣기 · Esc 닫기 · ⌥V 호출")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)

            Spacer()

            Button {
                onClosePopover()
                NSApp.activate(ignoringOtherApps: true)
                openSettings()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 12))
            }
            .buttonStyle(.plain)
            .help("설정 열기")

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Image(systemName: "power")
                    .font(.system(size: 12))
            }
            .buttonStyle(.plain)
            .help("종료")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func togglePin(for item: ClipboardItem) {
        item.isPinned.toggle()
        try? modelContext.save()
    }

    private func deleteItem(_ item: ClipboardItem, at index: Int) {
        monitor.deleteItem(item)
        if selectedIndex >= items.count - 1 {
            selectedIndex = max(0, items.count - 2)
        }
    }

    private func setupKeyMonitor() {
        removeKeyMonitor()
        keyEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            switch event.keyCode {
            case 125: // Down Arrow (↓)
                if !items.isEmpty {
                    selectedIndex = min(selectedIndex + 1, items.count - 1)
                }
                return nil

            case 126: // Up Arrow (↑)
                if !items.isEmpty {
                    selectedIndex = max(selectedIndex - 1, 0)
                }
                return nil

            case 36, 76: // Return / Keypad Enter
                if items.indices.contains(selectedIndex) {
                    onSelectItem(items[selectedIndex])
                }
                return nil

            case 53: // Escape
                onClosePopover()
                return nil

            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let keyEventMonitor {
            NSEvent.removeMonitor(keyEventMonitor)
            self.keyEventMonitor = nil
        }
    }
}
