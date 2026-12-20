import AppFeatures
import AppKit
import AppState
import CoreDomain
import Storage
import SwiftUI

@main
struct LocalPlanApp: App {
    @State private var store: AppStore
    @State private var bookmarkStore = DataDirectoryBookmarkStore()

    init() {
        let store = AppStore { url in
            let layout = DataDirectoryLayout(rootURL: url)
            let database = try AppDatabase.open(layout: layout)
            let notifier = DarwinDatabaseChangeNotifier()
            let attachmentStore = AttachmentStore(layout: layout)
            return WorkspaceSession(
                statusProvider: GRDBDatabaseStatusRepository(database: database),
                repository: GRDBWorkspaceRepository(database: database, notifier: notifier),
                attachments: attachmentStore,
                changeObserver: DatabaseChangeObserver(dataDirectoryURL: layout.rootURL),
                exporter: WorkspaceExporter(database: database, attachmentStore: attachmentStore, notifier: notifier)
            )
        }
        _store = State(initialValue: store)
    }

    var body: some Scene {
        WindowGroup {
            RootView(onSelectDataDirectory: selectDataDirectory)
                .environment(store)
                .frame(minWidth: 960, minHeight: 600)
                .task {
                    guard store.dataDirectoryURL == nil,
                          let restoredURL = bookmarkStore.restore() else {
                        return
                    }
                    store.send(.configureDataDirectory(restoredURL))
                }
        }
        .commands {
            InspectorCommands()
            LocalPlanCommands(store: store)
        }

        WindowGroup("Issue 詳細", id: "issue-detail", for: String.self) { $issueID in
            if let issueID {
                IssueDetailWindowView(issueID: issueID)
                    .environment(store)
            } else {
                ContentUnavailableView("Issue 未指定", systemImage: "doc.text")
            }
        }
    }

    private func selectDataDirectory() {
        let panel = NSOpenPanel()
        panel.title = "共有データディレクトリを選択"
        panel.message = "LocalPlan.app と localplan CLI が共有するデータ保存先フォルダを選択してください。"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let selectedURL = panel.url else {
            return
        }

        do {
            try bookmarkStore.save(url: selectedURL)
        } catch {
            // Bookmark保存失敗時も今回の起動中はディレクトリ接続を試みる
        }
        store.send(.configureDataDirectory(selectedURL))
    }
}
