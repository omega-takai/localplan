import AppState
import CoreDomain
import SwiftUI
import UniformTypeIdentifiers

struct IssueDetailEditorView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.openWindow) private var openWindow

    let detail: IssueDetail
    let showOpenInWindowButton: Bool

    @State private var draftTitle = ""
    @State private var draftBody = ""
    @State private var isPreviewingMarkdown = false
    @State private var hasStartDate = false
    @State private var draftStartDate = Date()
    @State private var hasDueDate = false
    @State private var draftDueDate = Date()
    @State private var customFieldDrafts: [String: String] = [:]

    @State private var newLabelName = ""
    @State private var newChecklistTitle = ""
    @State private var newSubtaskTitle = ""
    @State private var newLinkTargetKey = ""
    @State private var newLinkKind: IssueLinkKind = .relates
    @State private var newCommentBody = ""
    @State private var isFileImporterPresented = false

    private var issue: CoreDomain.Issue { detail.issue }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerSection
                Divider()
                metadataSection
                if !store.customFields.isEmpty {
                    Divider()
                    customFieldsSection
                }
                Divider()
                markdownSection
                Divider()
                labelsSection
                Divider()
                checklistSection
                Divider()
                subtasksSection
                Divider()
                linksSection
                Divider()
                attachmentsSection
                Divider()
                activitiesSection
            }
            .padding(16)
        }
        .onAppear { syncDrafts(from: detail) }
        .onChange(of: issue.id) { _, _ in syncDrafts(from: detail) }
        .onChange(of: issue.updatedAt) { _, _ in
            if draftTitle != issue.title { draftTitle = issue.title }
            if draftBody != issue.bodyMarkdown { draftBody = issue.bodyMarkdown }
            hasStartDate = issue.startDate != nil
            if let start = issue.startDate { draftStartDate = start }
            hasDueDate = issue.dueDate != nil
            if let due = issue.dueDate { draftDueDate = due }
            syncCustomFieldDrafts(from: detail)
        }
        .fileImporter(
            isPresented: $isFileImporterPresented,
            allowedContentTypes: [.data],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                for url in urls {
                    store.send(.attachFile(issueIDOrKey: issue.id, fileURL: url))
                }
            }
        }
    }

    // MARK: - Sections

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(issue.key)
                    .font(.caption.monospaced().weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                Spacer()
                if showOpenInWindowButton {
                    Button {
                        openWindow(id: "issue-detail", value: issue.id)
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                    }
                    .buttonStyle(.borderless)
                    .help("独立ウィンドウで開く")
                }
                Button {
                    let isArchived = issue.archivedAt != nil
                    store.send(.updateIssue(idOrKey: issue.id, input: UpdateIssueInput(isArchived: !isArchived)))
                } label: {
                    Image(systemName: issue.archivedAt == nil ? "archivebox" : "arrow.uturn.backward")
                }
                .buttonStyle(.borderless)
                .help(issue.archivedAt == nil ? "アーカイブ" : "アーカイブ解除")

                Button(role: .destructive) {
                    store.send(.deleteIssue(issue.id))
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("Issue を削除")
            }

            TextField("タイトル", text: $draftTitle)
                .font(.title3.weight(.semibold))
                .textFieldStyle(.plain)
                .onSubmit(commitTitle)
                .onChange(of: draftTitle) { _, newValue in
                    let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty && trimmed != issue.title {
                        // 明示保存ボタンまたは Enter で反映する（不要な連続 DB 書込を避ける）
                    }
                }

            if draftTitle.trimmingCharacters(in: .whitespacesAndNewlines) != issue.title {
                HStack {
                    Button("タイトルを保存") { commitTitle() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Button("戻す") { draftTitle = issue.title }
                        .controlSize(.small)
                }
            }
        }
    }

    private var metadataSection: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
                Text("ステータス")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Picker("ステータス", selection: Binding(
                    get: { issue.columnID },
                    set: { store.send(.moveIssue(idOrKey: issue.id, toColumn: $0, position: nil)) }
                )) {
                    ForEach(store.columns) { column in
                        Text(column.name).tag(column.id)
                    }
                }
                .labelsHidden()
            }

            GridRow {
                Text("優先度")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Picker("優先度", selection: Binding(
                    get: { issue.priority },
                    set: { store.send(.updateIssue(idOrKey: issue.id, input: UpdateIssueInput(priority: $0))) }
                )) {
                    ForEach(IssuePriority.allCases, id: \.self) { priority in
                        Text(priority.label).tag(priority)
                    }
                }
                .labelsHidden()
            }

            GridRow {
                Text("開始日")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("開始日を設定", isOn: Binding(
                        get: { hasStartDate },
                        set: { enabled in
                            hasStartDate = enabled
                            if enabled {
                                store.send(.updateIssue(idOrKey: issue.id, input: UpdateIssueInput(startDate: draftStartDate)))
                            } else {
                                store.send(.updateIssue(idOrKey: issue.id, input: UpdateIssueInput(clearStartDate: true)))
                            }
                        }
                    ))
                    .toggleStyle(.checkbox)

                    if hasStartDate {
                        DatePicker(
                            "開始日",
                            selection: Binding(
                                get: { draftStartDate },
                                set: { newDate in
                                    draftStartDate = newDate
                                    store.send(.updateIssue(idOrKey: issue.id, input: UpdateIssueInput(startDate: newDate)))
                                }
                            ),
                            displayedComponents: .date
                        )
                        .labelsHidden()
                    }
                }
            }

            GridRow {
                Text("期日")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("期日を設定", isOn: Binding(
                        get: { hasDueDate },
                        set: { enabled in
                            hasDueDate = enabled
                            if enabled {
                                store.send(.updateIssue(idOrKey: issue.id, input: UpdateIssueInput(dueDate: draftDueDate)))
                            } else {
                                store.send(.updateIssue(idOrKey: issue.id, input: UpdateIssueInput(clearDueDate: true)))
                            }
                        }
                    ))
                    .toggleStyle(.checkbox)

                    if hasDueDate {
                        DatePicker(
                            "期日",
                            selection: Binding(
                                get: { draftDueDate },
                                set: { newDate in
                                    draftDueDate = newDate
                                    store.send(.updateIssue(idOrKey: issue.id, input: UpdateIssueInput(dueDate: newDate)))
                                }
                            ),
                            displayedComponents: .date
                        )
                        .labelsHidden()
                    }
                }
            }

            GridRow {
                Text("Cycle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Picker("Cycle", selection: Binding(
                    get: { issue.cycleID },
                    set: { newID in
                        if let newID {
                            store.send(.updateIssue(idOrKey: issue.id, input: UpdateIssueInput(cycleID: newID)))
                        } else {
                            store.send(.updateIssue(idOrKey: issue.id, input: UpdateIssueInput(clearCycle: true)))
                        }
                    }
                )) {
                    Text("なし").tag(Optional<String>.none)
                    ForEach(store.cycles) { cycle in
                        Text(cycle.name).tag(Optional(cycle.id))
                    }
                }
                .labelsHidden()
            }

            GridRow {
                Text("Initiative")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Picker("Initiative", selection: Binding(
                    get: { issue.initiativeID },
                    set: { newID in
                        if let newID {
                            store.send(.updateIssue(idOrKey: issue.id, input: UpdateIssueInput(initiativeID: newID)))
                        } else {
                            store.send(.updateIssue(idOrKey: issue.id, input: UpdateIssueInput(clearInitiative: true)))
                        }
                    }
                )) {
                    Text("なし").tag(Optional<String>.none)
                    ForEach(store.initiatives) { initiative in
                        Text(initiative.name).tag(Optional(initiative.id))
                    }
                }
                .labelsHidden()
            }
        }
    }

    private var customFieldsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("カスタムフィールド")
                .font(.headline)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                ForEach(store.customFields) { field in
                    GridRow {
                        Text(field.name)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        customFieldEditor(for: field)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func customFieldEditor(for field: CustomField) -> some View {
        let binding = Binding<String>(
            get: { customFieldDrafts[field.id] ?? "" },
            set: { customFieldDrafts[field.id] = $0 }
        )

        switch field.fieldType {
        case .select:
            Picker(field.name, selection: Binding(
                get: { customFieldDrafts[field.id] ?? "" },
                set: { newVal in
                    customFieldDrafts[field.id] = newVal
                    store.send(.setCustomFieldValue(
                        issueIDOrKey: issue.id,
                        customFieldID: field.id,
                        valueText: newVal
                    ))
                }
            )) {
                Text("未設定").tag("")
                ForEach(field.options, id: \.self) { option in
                    Text(option).tag(option)
                }
            }
            .labelsHidden()
        case .text, .number, .date:
            HStack(spacing: 6) {
                TextField(
                    field.fieldType == .date ? "YYYY-MM-DD" : (field.fieldType == .number ? "数値" : "値"),
                    text: binding
                )
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    store.send(.setCustomFieldValue(
                        issueIDOrKey: issue.id,
                        customFieldID: field.id,
                        valueText: customFieldDrafts[field.id] ?? ""
                    ))
                }
                Button("保存") {
                    store.send(.setCustomFieldValue(
                        issueIDOrKey: issue.id,
                        customFieldID: field.id,
                        valueText: customFieldDrafts[field.id] ?? ""
                    ))
                }
                .controlSize(.small)
            }
        }
    }

    private var markdownSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("本文（Markdown）")
                    .font(.headline)
                Spacer()
                Picker("", selection: $isPreviewingMarkdown) {
                    Text("編集").tag(false)
                    Text("プレビュー").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
            }

            if isPreviewingMarkdown {
                Group {
                    if draftBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("（本文なし）")
                            .foregroundStyle(.secondary)
                    } else if let attributed = try? AttributedString(
                        markdown: draftBody,
                        options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
                    ) {
                        Text(attributed)
                            .textSelection(.enabled)
                    } else {
                        Text(draftBody)
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
                .padding(10)
                .background(.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            } else {
                TextEditor(text: $draftBody)
                    .font(.callout.monospaced())
                    .frame(minHeight: 120)
                    .padding(4)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(.primary.opacity(0.15), lineWidth: 1)
                    )
            }

            if draftBody != issue.bodyMarkdown {
                HStack {
                    Button("本文を保存") {
                        store.send(.updateIssue(idOrKey: issue.id, input: UpdateIssueInput(bodyMarkdown: draftBody)))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    Button("戻す") { draftBody = issue.bodyMarkdown }
                        .controlSize(.small)
                }
            }
        }
    }

    private var labelsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("ラベル")
                .font(.headline)

            if !detail.labels.isEmpty {
                FlowLabelWrap {
                    ForEach(detail.labels) { label in
                        HStack(spacing: 4) {
                            Circle()
                                .fill(ColorTokens.color(for: label.colorToken))
                                .frame(width: 7, height: 7)
                            Text(label.name)
                                .font(.caption)
                            Button {
                                store.send(.detachLabel(issueIDOrKey: issue.id, labelID: label.id))
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2)
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.secondary.opacity(0.14), in: Capsule())
                    }
                }
            }

            HStack(spacing: 6) {
                TextField("ラベル名を追加…", text: $newLabelName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(addLabel)
                Button("追加") { addLabel() }
                    .controlSize(.small)
                    .disabled(newLabelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var checklistSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            let doneCount = detail.checklistItems.filter(\.isDone).count
            HStack {
                Text("チェックリスト")
                    .font(.headline)
                Spacer()
                if !detail.checklistItems.isEmpty {
                    Text("\(doneCount)/\(detail.checklistItems.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            ForEach(detail.checklistItems) { item in
                HStack(spacing: 8) {
                    Button {
                        store.send(.toggleChecklistItem(id: item.id, isDone: !item.isDone))
                    } label: {
                        Image(systemName: item.isDone ? "checkmark.square.fill" : "square")
                            .foregroundStyle(item.isDone ? Color.accentColor : .secondary)
                    }
                    .buttonStyle(.borderless)

                    Text(item.title)
                        .font(.callout)
                        .strikethrough(item.isDone)
                        .foregroundStyle(item.isDone ? .secondary : .primary)
                    Spacer()
                    Button {
                        store.send(.deleteChecklistItem(id: item.id))
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                }
            }

            HStack(spacing: 6) {
                TextField("チェック項目を追加…", text: $newChecklistTitle)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(addChecklist)
                Button("追加") { addChecklist() }
                    .controlSize(.small)
                    .disabled(newChecklistTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var subtasksSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("サブタスク")
                .font(.headline)

            ForEach(detail.subtasks) { subtask in
                Button {
                    store.send(.selectIssue(subtask.id))
                } label: {
                    HStack(spacing: 6) {
                        Text(subtask.key)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                        Text(subtask.title)
                            .font(.callout)
                            .lineLimit(1)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 6) {
                TextField("サブタスクタイトル…", text: $newSubtaskTitle)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(addSubtask)
                Button("追加") { addSubtask() }
                    .controlSize(.small)
                    .disabled(newSubtaskTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var linksSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("関連リンク")
                .font(.headline)

            ForEach(detail.links) { link in
                HStack(spacing: 8) {
                    Text(link.kind.rawValue)
                        .font(.caption.monospaced())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                    Text(linkDisplayText(for: link))
                        .font(.callout.monospaced())
                    Spacer()
                    Button {
                        store.send(.deleteIssueLink(id: link.id))
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                }
            }

            HStack(spacing: 6) {
                Picker("種別", selection: $newLinkKind) {
                    ForEach(IssueLinkKind.allCases, id: \.self) { kind in
                        Text(kind.rawValue).tag(kind)
                    }
                }
                .labelsHidden()
                .frame(width: 95)

                TextField("対象キー（例: LP-2）", text: $newLinkTargetKey)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(addLink)
                Button("追加") { addLink() }
                    .controlSize(.small)
                    .disabled(newLinkTargetKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var attachmentsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("添付ファイル")
                    .font(.headline)
                Spacer()
                Button("GC") {
                    store.send(.runAttachmentGC)
                }
                .controlSize(.small)
                .help("24時間以上未参照の孤立添付ファイルを削除")

                Button {
                    isFileImporterPresented = true
                } label: {
                    SwiftUI.Label("追加…", systemImage: "paperclip")
                }
                .controlSize(.small)
            }

            if let gcReport = store.lastGCReport {
                Text("GC 結果: 削除 \(gcReport.deletedCount) 件 / 猶予内スキップ \(gcReport.skippedWithinGraceCount) 件")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            ForEach(detail.attachments) { attachment in
                HStack(spacing: 10) {
                    AttachmentThumbnailView(
                        fileURL: store.attachmentFileURL(forSHA256: attachment.sha256),
                        mimeType: attachment.mimeType
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(attachment.originalName)
                            .font(.callout)
                            .lineLimit(1)
                        Text("\(ByteCountFormatter.string(fromByteCount: attachment.byteSize, countStyle: .file)) · \(attachment.sha256.prefix(8))")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        store.send(.deleteAttachment(id: attachment.id))
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
    }

    private var activitiesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("活動履歴・コメント")
                .font(.headline)

            ForEach(detail.activities) { activity in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(activity.kind.rawValue)
                            .font(.caption2.monospaced())
                            .foregroundStyle(activity.kind == .comment ? Color.accentColor : .secondary)
                        Text(ShortDateFormatter.string(from: activity.createdAt))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if activity.kind == .comment {
                            Button {
                                store.send(.deleteComment(id: activity.id))
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    Text(activity.bodyMarkdown)
                        .font(.callout)
                        .textSelection(.enabled)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    activity.kind == .comment ? Color.accentColor.opacity(0.06) : Color.secondary.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: 6)
                )
            }

            VStack(alignment: .trailing, spacing: 6) {
                TextField("コメント・メモを追加…", text: $newCommentBody, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(2...5)
                Button("コメント投稿") {
                    addComment()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(newCommentBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    // MARK: - Helpers

    private func syncDrafts(from detail: IssueDetail) {
        let issue = detail.issue
        draftTitle = issue.title
        draftBody = issue.bodyMarkdown
        hasStartDate = issue.startDate != nil
        draftStartDate = issue.startDate ?? Date()
        hasDueDate = issue.dueDate != nil
        draftDueDate = issue.dueDate ?? Date()
        syncCustomFieldDrafts(from: detail)
    }

    private func syncCustomFieldDrafts(from detail: IssueDetail) {
        var map: [String: String] = [:]
        for value in detail.customFieldValues {
            map[value.customFieldID] = value.valueText
        }
        customFieldDrafts = map
    }

    private func commitTitle() {
        let trimmed = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != issue.title else { return }
        store.send(.updateIssue(idOrKey: issue.id, input: UpdateIssueInput(title: trimmed)))
    }

    private func addLabel() {
        let trimmed = newLabelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.send(.attachLabel(issueIDOrKey: issue.id, name: trimmed))
        newLabelName = ""
    }

    private func addChecklist() {
        let trimmed = newChecklistTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.send(.addChecklistItem(issueIDOrKey: issue.id, title: trimmed))
        newChecklistTitle = ""
    }

    private func addSubtask() {
        let trimmed = newSubtaskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.send(.createIssue(CreateIssueInput(
            projectKeyOrID: issue.projectID,
            title: trimmed,
            parentIDOrKey: issue.id
        )))
        newSubtaskTitle = ""
    }

    private func addLink() {
        let trimmed = newLinkTargetKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.send(.addIssueLink(sourceIDOrKey: issue.id, targetIDOrKey: trimmed, kind: newLinkKind))
        newLinkTargetKey = ""
    }

    private func addComment() {
        let trimmed = newCommentBody.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.send(.addComment(issueIDOrKey: issue.id, body: trimmed))
        newCommentBody = ""
    }

    private func linkDisplayText(for link: IssueLink) -> String {
        let otherID = link.sourceIssueID == issue.id ? link.targetIssueID : link.sourceIssueID
        if let matched = store.issues.first(where: { $0.id == otherID }) {
            return matched.key
        }
        return String(otherID.prefix(8))
    }
}

private struct FlowLabelWrap: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth && x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX && x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
