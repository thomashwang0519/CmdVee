import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ExcludedAppsView: View {
    @AppStorage("excludedAppBundleIDs") private var excludedAppBundleIDsRaw: String = "[]"
    @State private var excludedBundleIDs: [String] = []
    @State private var showingRunningAppsSheet: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("아래 목록에 등록된 앱에서 복사(Cmd + C)한 내용은 클립보드 히스토리에 저장되지 않습니다.")
                .font(.caption)
                .foregroundStyle(.secondary)

            List {
                if excludedBundleIDs.isEmpty {
                    Text("제외된 앱이 없습니다.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 20)
                } else {
                    ForEach(excludedBundleIDs, id: \.self) { bundleID in
                        HStack(spacing: 10) {
                            Image(nsImage: appIcon(for: bundleID))
                                .resizable()
                                .frame(width: 24, height: 24)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(appName(for: bundleID))
                                    .font(.system(size: 13, weight: .medium))
                                Text(bundleID)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            Button(role: .destructive) {
                                removeBundleID(bundleID)
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                            .help("제외 목록에서 제거")
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))

            HStack(spacing: 8) {
                Button {
                    pickAppFromFinder()
                } label: {
                    Label("파일에서 앱 선택...", systemImage: "folder.badge.plus")
                }

                Button {
                    showingRunningAppsSheet = true
                } label: {
                    Label("실행 중인 앱에서 추가...", systemImage: "macwindow.badge.plus")
                }

                Spacer()
            }
        }
        .padding()
        .onAppear {
            loadExcludedList()
        }
        .onChange(of: excludedAppBundleIDsRaw) { _, _ in
            loadExcludedList()
        }
        .sheet(isPresented: $showingRunningAppsSheet) {
            runningAppsPickerSheet
        }
    }

    private var runningAppsPickerSheet: some View {
        let runningApps = NSWorkspace.shared.runningApplications.filter { app in
            app.activationPolicy == .regular &&
            app.bundleIdentifier != nil &&
            app.bundleIdentifier != Bundle.main.bundleIdentifier &&
            !excludedBundleIDs.contains(app.bundleIdentifier ?? "")
        }

        return VStack(alignment: .leading, spacing: 12) {
            Text("실행 중인 앱 선택")
                .font(.headline)

            List(runningApps, id: \.processIdentifier) { app in
                Button {
                    if let bundleID = app.bundleIdentifier {
                        addBundleID(bundleID)
                    }
                    showingRunningAppsSheet = false
                } label: {
                    HStack(spacing: 10) {
                        if let icon = app.icon {
                            Image(nsImage: icon)
                                .resizable()
                                .frame(width: 24, height: 24)
                        }
                        VStack(alignment: .leading) {
                            Text(app.localizedName ?? "알 수 없는 앱")
                                .font(.system(size: 13, weight: .medium))
                            Text(app.bundleIdentifier ?? "")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(minHeight: 220)

            HStack {
                Spacer()
                Button("닫기") {
                    showingRunningAppsSheet = false
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding()
        .frame(width: 380, height: 320)
    }

    private func loadExcludedList() {
        excludedBundleIDs = ClipboardMonitor.loadExcludedBundleIDs()
    }

    private func addBundleID(_ bundleID: String) {
        guard !bundleID.isEmpty, !excludedBundleIDs.contains(bundleID) else { return }
        excludedBundleIDs.append(bundleID)
        ClipboardMonitor.saveExcludedBundleIDs(excludedBundleIDs)
    }

    private func removeBundleID(_ bundleID: String) {
        excludedBundleIDs.removeAll { $0 == bundleID }
        ClipboardMonitor.saveExcludedBundleIDs(excludedBundleIDs)
    }

    private func pickAppFromFinder() {
        let panel = NSOpenPanel()
        panel.title = "제외할 앱 선택"
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")

        if panel.runModal() == .OK {
            for url in panel.urls {
                if let bundle = Bundle(url: url),
                   let bundleID = bundle.bundleIdentifier {
                    addBundleID(bundleID)
                }
            }
        }
    }

    private func appName(for bundleID: String) -> String {
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
           let bundle = Bundle(url: appURL),
           let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String {
            return name
        }
        return bundleID
    }

    private func appIcon(for bundleID: String) -> NSImage {
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return NSWorkspace.shared.icon(forFile: appURL.path)
        }
        return NSWorkspace.shared.icon(for: .applicationBundle)
    }
}
