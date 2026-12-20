import AppState
import CoreDomain
import SwiftUI

public struct LocalPlanCommands: Commands {
    private let store: AppStore

    public init(store: AppStore) {
        self.store = store
    }

    public var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("クイック Issue 登録…") {
                store.send(.setQuickInputPresented(true))
            }
            .keyboardShortcut("k", modifiers: .command)
            .disabled(store.selectedProject == nil)

            Button("新規プロジェクト…") {
                store.send(.setCreateProjectPresented(true))
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
            .disabled(store.dataDirectoryURL == nil)
        }

        CommandMenu("表示") {
            Button("Kanban ボード") {
                store.send(.setViewMode(.kanban))
            }
            .keyboardShortcut("1", modifiers: .command)
            .disabled(store.selectedProject == nil)

            Button("Table リスト") {
                store.send(.setViewMode(.table))
            }
            .keyboardShortcut("2", modifiers: .command)
            .disabled(store.selectedProject == nil)

            Divider()

            Button("ワークスペースを再読み込み") {
                store.send(.refreshWorkspace)
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(store.dataDirectoryURL == nil)
        }
    }
}
