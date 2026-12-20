import AppState
import CoreDomain
import SwiftUI

public struct RootView: View {
    @Environment(AppStore.self) private var store
    private let onSelectDataDirectory: () -> Void

    public init(onSelectDataDirectory: @escaping () -> Void) {
        self.onSelectDataDirectory = onSelectDataDirectory
    }

    public var body: some View {
        @Bindable var bindableStore = store

        NavigationSplitView {
            List {
                Section("Projects") {
                    Label("Phase 1 実装予定", systemImage: "folder")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("LocalPlan")
            .navigationSplitViewColumnWidth(min: 200, ideal: 240)
        } detail: {
            detailContent
                .navigationTitle("LocalPlan (Phase 0)")
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            onSelectDataDirectory()
                        } label: {
                            Label("データフォルダ選択", systemImage: "folder.badge.gearshape")
                        }
                    }

                    ToolbarItem(placement: .automatic) {
                        Button {
                            store.send(.refreshStatus)
                        } label: {
                            Label("再読み込み", systemImage: "arrow.clockwise")
                        }
                        .disabled(store.dataDirectoryURL == nil)
                    }
                }
                .inspector(isPresented: $bindableStore.isInspectorPresented) {
                    inspectorContent
                        .inspectorColumnWidth(min: 240, ideal: 280)
                }
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let errorMessage = store.errorMessage {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(errorMessage)
                        .font(.callout)
                    Spacer()
                    Button("閉じる") {
                        store.send(.dismissError)
                    }
                }
                .padding(12)
                .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }

            if let status = store.databaseStatus {
                GroupBox("SQLite / GRDB 接続状態") {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                        statusRow("保存先", value: status.databasePath)
                        statusRow("スキーマ", value: status.schemaVersion)
                        statusRow("SQLite", value: status.sqliteVersion)
                        statusRow("Journal Mode", value: status.journalMode)
                        statusRow("Foreign Keys", value: status.foreignKeysEnabled ? "ON" : "OFF")
                        statusRow("Busy Timeout", value: "\(status.busyTimeoutMilliseconds) ms")
                        statusRow("FTS5", value: status.fts5Enabled ? "有効" : "無効")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                }
            } else {
                ContentUnavailableView {
                    Label("共有データディレクトリ未設定", systemImage: "externaldrive")
                } description: {
                    Text("GUI アプリと localplan CLI が共有するデータフォルダを選択してください。")
                } actions: {
                    Button("データフォルダを選択…") {
                        onSelectDataDirectory()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }

            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func statusRow(_ label: String, value: String) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
                .font(.callout)
            Text(value)
                .font(.callout.monospaced())
                .textSelection(.enabled)
        }
    }

    private var inspectorContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("インスペクタ")
                .font(.headline)
            Text("Phase 1 で Issue 詳細・チェックリスト・リンク・添付・活動履歴の編集ペインを配置します。")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
