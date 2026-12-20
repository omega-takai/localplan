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

            Button("Timeline ビュー") {
                store.send(.setViewMode(.timeline))
            }
            .keyboardShortcut("3", modifiers: .command)
            .disabled(store.selectedProject == nil)

            Button("Calendar ビュー") {
                store.send(.setViewMode(.calendar))
            }
            .keyboardShortcut("4", modifiers: .command)
            .disabled(store.selectedProject == nil)

            Divider()

            Button("Docs") {
                store.send(.setViewMode(.docs))
            }
            .keyboardShortcut("5", modifiers: .command)
            .disabled(store.selectedProject == nil)

            Button("Notes") {
                store.send(.setViewMode(.notes))
            }
            .keyboardShortcut("6", modifiers: .command)
            .disabled(store.selectedProject == nil)

            Button("Dashboard") {
                store.send(.setViewMode(.dashboard))
            }
            .keyboardShortcut("7", modifiers: .command)
            .disabled(store.selectedProject == nil)

            Divider()

            Button("ワークスペースを再読み込み") {
                store.send(.refreshWorkspace)
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(store.dataDirectoryURL == nil)
        }

        CommandMenu("データ") {
            Button("JSON バックアップ出力…") {
                if let url = DirectoryPickerHelper.chooseDirectory(
                    title: "JSON バックアップの出力先を選択",
                    message: "全テーブルと添付ファイルのバックアップ先フォルダを選択してください。"
                ) {
                    store.send(.exportJSON(url))
                }
            }
            .disabled(store.dataDirectoryURL == nil)

            Button("JSON バックアップから復元…") {
                if let url = DirectoryPickerHelper.chooseDirectory(
                    title: "JSON バックアップのフォルダを選択",
                    message: "manifest.json を含むバックアップフォルダを選択してください。",
                    canCreateDirectories: false
                ) {
                    store.send(.importJSON(url))
                }
            }
            .disabled(store.dataDirectoryURL == nil)

            Button("Markdown エクスポート…") {
                if let url = DirectoryPickerHelper.chooseDirectory(
                    title: "Markdown 出力先を選択",
                    message: "Frontmatter 付き Markdown と添付ファイルの出力先を選択してください。"
                ) {
                    store.send(.exportMarkdown(url))
                }
            }
            .disabled(store.dataDirectoryURL == nil)
        }
    }
}
