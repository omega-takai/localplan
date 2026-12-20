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
            sidebarContent
                .navigationTitle("LocalPlan")
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
        } detail: {
            detailArea
                .navigationTitle(store.selectedProject.map { "\($0.key) — \($0.name)" } ?? "LocalPlan")
                .toolbar {
                    toolbarContent
                }
                .inspector(isPresented: $bindableStore.isInspectorPresented) {
                    inspectorContent
                        .inspectorColumnWidth(min: 300, ideal: 360, max: 520)
                }
        }
        .overlay {
            if store.isQuickInputPresented {
                QuickInputPaletteView()
                    .environment(store)
            }
        }
        .sheet(isPresented: $bindableStore.isCreateProjectPresented) {
            CreateProjectSheet()
                .environment(store)
        }
    }

    // MARK: - Sidebar

    private var sidebarContent: some View {
        List(selection: Binding(
            get: { store.selectedProjectID },
            set: { store.send(.selectProject($0)) }
        )) {
            Section {
                if store.projects.isEmpty {
                    Text("プロジェクトなし")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.projects) { project in
                        HStack(spacing: 8) {
                            Text(project.key)
                                .font(.caption.monospaced().weight(.semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                            Text(project.name)
                                .lineLimit(1)
                        }
                        .tag(project.id)
                    }
                }
            } header: {
                HStack {
                    Text("Projects")
                    Spacer()
                    Button {
                        store.send(.setCreateProjectPresented(true))
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.borderless)
                    .disabled(store.dataDirectoryURL == nil)
                    .help("新規プロジェクトを作成")
                }
            }

            if let status = store.databaseStatus {
                Section("ローカル DB") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(status.journalMode.uppercased()) · SQLite \(status.sqliteVersion)")
                            .font(.caption.monospaced())
                        Text("schema: \(status.schemaVersion)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: - Detail

    @ViewBuilder
    private var detailArea: some View {
        VStack(spacing: 0) {
            if let errorMessage = store.errorMessage {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(errorMessage)
                        .font(.callout)
                        .lineLimit(2)
                    Spacer()
                    Button("閉じる") {
                        store.send(.dismissError)
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.orange.opacity(0.12))
            }

            if store.dataDirectoryURL == nil {
                ContentUnavailableView {
                    SwiftUI.Label("共有データディレクトリ未設定", systemImage: "externaldrive")
                } description: {
                    Text("GUI アプリと localplan CLI が共有するデータフォルダを選択してください。")
                } actions: {
                    Button("データフォルダを選択…") {
                        onSelectDataDirectory()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.selectedProject == nil {
                ContentUnavailableView {
                    SwiftUI.Label("プロジェクトを作成", systemImage: "folder.badge.plus")
                } description: {
                    Text("最初のプロジェクトを作成してタスク管理を始めましょう。")
                } actions: {
                    Button("新規プロジェクト…") {
                        store.send(.setCreateProjectPresented(true))
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                filterBar
                Divider()

                switch store.viewMode {
                case .kanban:
                    KanbanBoardView()
                case .table:
                    IssueTableView()
                case .timeline, .calendar:
                    ContentUnavailableView(
                        "\(store.viewMode.title) ビュー準備中",
                        systemImage: store.viewMode == .timeline ? "calendar.day.timeline.left" : "calendar"
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private var filterBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("タイトル・本文で検索…", text: Binding(
                    get: { store.searchQuery },
                    set: { store.send(.setSearchQuery($0)) }
                ))
                .textFieldStyle(.plain)
                .frame(minWidth: 160, maxWidth: 260)
                if !store.searchQuery.isEmpty {
                    Button {
                        store.send(.setSearchQuery(""))
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))

            Picker("優先度", selection: Binding(
                get: { store.priorityFilter },
                set: { store.send(.setPriorityFilter($0)) }
            )) {
                Text("すべての優先度").tag(Optional<IssuePriority>.none)
                ForEach(IssuePriority.allCases, id: \.self) { priority in
                    Text(priority.label).tag(Optional(priority))
                }
            }
            .frame(width: 145)

            Picker("ラベル", selection: Binding(
                get: { store.labelFilter },
                set: { store.send(.setLabelFilter($0)) }
            )) {
                Text("すべてのラベル").tag(Optional<String>.none)
                ForEach(store.labels) { label in
                    Text(label.name).tag(Optional(label.name))
                }
            }
            .frame(width: 145)

            Toggle("アーカイブ表示", isOn: Binding(
                get: { store.includeArchived },
                set: { store.send(.setIncludeArchived($0)) }
            ))
            .toggleStyle(.checkbox)

            if !store.searchQuery.isEmpty || store.priorityFilter != nil || store.labelFilter != nil || store.includeArchived {
                Button("クリア") {
                    store.send(.clearFilters)
                }
                .controlSize(.small)
            }

            Spacer()

            Text("\(store.issues.count) 件")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker("表示", selection: Binding(
                get: { store.viewMode },
                set: { store.send(.setViewMode($0)) }
            )) {
                ForEach(WorkspaceViewMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 170)
            .disabled(store.selectedProject == nil)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                store.send(.setQuickInputPresented(true))
            } label: {
                SwiftUI.Label("クイック入力", systemImage: "plus.circle")
            }
            .disabled(store.selectedProject == nil)
            .help("クイック Issue 登録 (⌘K)")

            Button {
                onSelectDataDirectory()
            } label: {
                SwiftUI.Label("フォルダ選択", systemImage: "folder.badge.gearshape")
            }

            Button {
                store.send(.refreshWorkspace)
            } label: {
                SwiftUI.Label("再読み込み", systemImage: "arrow.clockwise")
            }
            .disabled(store.dataDirectoryURL == nil)

            Button {
                store.isInspectorPresented.toggle()
            } label: {
                SwiftUI.Label("インスペクタ", systemImage: "sidebar.right")
            }
        }
    }

    @ViewBuilder
    private var inspectorContent: some View {
        if let detail = store.selectedIssueDetail {
            IssueDetailEditorView(detail: detail, showOpenInWindowButton: true)
        } else {
            ContentUnavailableView {
                SwiftUI.Label("Issue 未選択", systemImage: "sidebar.right")
            } description: {
                Text("一覧から Issue を選択すると、詳細・チェックリスト・リンク・添付・コメントを編集できます。")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
