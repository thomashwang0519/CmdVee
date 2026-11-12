import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @AppStorage("maxHistoryCount") private var maxHistoryCount: Int = 30
    @AppStorage("persistHistory") private var persistHistory: Bool = true
    @State private var launchAtLogin: Bool = (SMAppService.mainApp.status == .enabled)
    @State private var hasAccessibilityPermission: Bool = PasteService.shared.checkAccessibilityPermission()

    private let historyCountOptions = [10, 20, 30, 40, 50]

    var body: some View {
        TabView {
            generalSettingsTab
                .tabItem {
                    Label("일반", systemImage: "gearshape")
                }

            ExcludedAppsView()
                .tabItem {
                    Label("제외 앱", systemImage: "nosign")
                }
        }
        .frame(width: 460, height: 340)
        .onAppear {
            hasAccessibilityPermission = PasteService.shared.checkAccessibilityPermission()
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
    }

    private var generalSettingsTab: some View {
        Form {
            Section("보관 정책") {
                Picker("최대 보관 개수 (고정 항목 제외)", selection: $maxHistoryCount) {
                    ForEach(historyCountOptions, id: \.self) { count in
                        Text("\(count)개").tag(count)
                    }
                }
                .pickerStyle(.segmented)

                Toggle("재부팅 및 앱 종료 후에도 일반 기록 유지", isOn: $persistHistory)
                Text(persistHistory
                     ? "앱을 종료하거나 재부팅해도 모든 클립보드 기록이 유지됩니다."
                     : "앱 종료 및 시작 시 고정(Pin)된 항목을 제외한 일반 기록이 자동으로 삭제됩니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("단축키 및 시작 옵션") {
                LabeledContent("히스토리 팝업 호출 단축키") {
                    Text("Option (⌥) + V")
                        .font(.system(.body, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color.secondary.opacity(0.15))
                        )
                }

                Toggle("로그인 시 자동 실행", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, newValue in
                        updateLaunchAtLogin(enabled: newValue)
                    }
            }

            Section("권한 상태") {
                HStack {
                    Image(systemName: hasAccessibilityPermission ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(hasAccessibilityPermission ? .green : .orange)
                    Text(hasAccessibilityPermission ? "손쉬운 사용 권한 허용됨 (즉시 붙여넣기 활성)" : "손쉬운 사용 권한 필요")
                    Spacer()
                    if !hasAccessibilityPermission {
                        Button("권한 허용") {
                            PasteService.shared.checkAccessibilityPermission(prompt: true)
                            PasteService.shared.openAccessibilitySettings()
                        }
                    } else {
                        Button("새로고침") {
                            hasAccessibilityPermission = PasteService.shared.checkAccessibilityPermission()
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func updateLaunchAtLogin(enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
    }
}
