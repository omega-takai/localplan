import AppState
import CoreDomain
import SwiftUI

public struct RootView: View {
    @Environment(AppStore.self) private var store
    private let onSelectDataDirectory: () -> Void

    @State private var isCreateCyclePresented = false
    @State private var isRolloverCyclePresented = false
    @State private var isCreateInitiativePresented = false
    @State private var isManageCustomFieldsPresented = false
    @State private var isSaveViewPresented = false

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
        .sheet(isPresented: $isCreateCyclePresented) {
            CreateCycleSheet()
                .environment(store)
        }
        .sheet(isPresented: $isRolloverCyclePresented) {
            RolloverCycleSheet()
                .environment(store)
        }
        .sheet(isPresented: $isCreateInitiativePresented) {
            CreateInitiativeSheet()
                .environment(store)
        }
        .sheet(isPresented: $isManageCustomFieldsPresented) {
            ManageCustomFieldsSheet()
                .environment(store)
        }
        .sheet(isPresented: $isSaveViewPresented) {
            SaveViewSheet()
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

            if store.selectedProject != nil {
                Section("ワークスペース") {
                    ForEach(WorkspaceViewMode.allCases, id: \.self) { mode in
                        let isSelected = store.viewMode == mode
                        Button {
                            store.send(.setViewMode(mode))
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: mode.systemImageName)
                                    .font(.caption)
                                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                                    .frame(width: 16)
                                Text(mode.title)
                                    .fontWeight(isSelected ? .semibold : .regular)
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                Section {
                    if store.savedViews.isEmpty {
                        Text("保存ビューなし")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.savedViews) { view in
                            HStack(spacing: 6) {
                                Button {
                                    store.send(.applySavedView(view))
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "bookmark")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        Text(view.name)
                                            .lineLimit(1)
                                        Spacer()
                                        Text(view.viewMode.title)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .buttonStyle(.plain)

                                Button {
                                    store.send(.deleteSavedView(view.id))
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("Saved Views")
                        Spacer()
                        Button {
                            isSaveViewPresented = true
                        } label: {
                            Image(systemName: "plus")
                        }
                        .buttonStyle(.borderless)
                        .help("現在のビューを保存")
                    }
                }

                Section {
                    if store.cycles.isEmpty {
                        Text("Cycle なし")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.cycles) { cycle in
                            let isFiltered = store.cycleFilter == cycle.id
                            Button {
                                store.send(.setCycleFilter(isFiltered ? nil : cycle.id))
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: isFiltered ? "arrow.triangle.2.circlepath.circle.fill" : "arrow.triangle.2.circlepath.circle")
                                        .font(.caption)
                                        .foregroundStyle(isFiltered ? Color.accentColor : .secondary)
                                    Text(cycle.name)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(cycle.status.rawValue)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                .fontWeight(isFiltered ? .semibold : .regular)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } header: {
                    HStack(spacing: 6) {
                        Text("Cycles")
                        Spacer()
                        if store.cycles.count >= 2 {
                            Button {
                                isRolloverCyclePresented = true
                            } label: {
                                Image(systemName: "arrow.right.arrow.left")
                            }
                            .buttonStyle(.borderless)
                            .help("Cycle 繰越")
                        }
                        Button {
                            isCreateCyclePresented = true
                        } label: {
                            Image(systemName: "plus")
                        }
                        .buttonStyle(.borderless)
                        .help("新規 Cycle を作成")
                    }
                }
            }

            if store.dataDirectoryURL != nil {
                Section {
                    if store.initiatives.isEmpty {
                        Text("Initiative なし")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.initiatives) { initiative in
                            let isFiltered = store.initiativeFilter == initiative.id
                            HStack(spacing: 6) {
                                Button {
                                    store.send(.setInitiativeFilter(isFiltered ? nil : initiative.id))
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: isFiltered ? "flag.fill" : "flag")
                                            .font(.caption)
                                            .foregroundStyle(isFiltered ? Color.accentColor : .secondary)
                                        Text(initiative.name)
                                            .lineLimit(1)
                                        Spacer()
                                    }
                                    .fontWeight(isFiltered ? .semibold : .regular)
                                }
                                .buttonStyle(.plain)

                                Button {
                                    store.send(.deleteInitiative(initiative.id))
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("Initiatives")
                        Spacer()
                        Button {
                            isCreateInitiativePresented = true
                        } label: {
                            Image(systemName: "plus")
                        }
                        .buttonStyle(.borderless)
                        .help("新規 Initiative を作成")
                    }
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

            if let statusMessage = store.statusMessage {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(statusMessage)
                        .font(.callout)
                        .lineLimit(2)
                    Spacer()
                    Button("閉じる") {
                        store.send(.dismissStatusMessage)
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.green.opacity(0.12))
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
                if store.viewMode.isIssueView {
                    filterBar
                    Divider()
                }

                switch store.viewMode {
                case .kanban:
                    KanbanBoardView()
                case .table:
                    IssueTableView()
                case .timeline:
                    TimelineView()
                case .calendar:
                    CalendarBoardView()
                case .docs:
                    DocsWorkspaceView()
                case .notes:
                    NotesCanvasView()
                case .dashboard:
                    DashboardView()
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

            if !store.searchQuery.isEmpty
                || store.priorityFilter != nil
                || store.labelFilter != nil
                || store.cycleFilter != nil
                || store.initiativeFilter != nil
                || store.includeArchived {
                Button("クリア") {
                    store.send(.clearFilters)
                }
                .controlSize(.small)
            }

            Button("ビュー保存") {
                isSaveViewPresented = true
            }
            .controlSize(.small)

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
                    Image(systemName: mode.systemImageName)
                        .help(mode.title)
                        .tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 260)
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

            Menu {
                Button("カスタムフィールド管理…") {
                    isManageCustomFieldsPresented = true
                }
                .disabled(store.selectedProject == nil)

                Divider()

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
            } label: {
                SwiftUI.Label("ツール", systemImage: "ellipsis.circle")
            }
            .help("カスタムフィールド・エクスポート／インポート")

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
