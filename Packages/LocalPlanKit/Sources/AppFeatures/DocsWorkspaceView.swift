import AppState
import CoreDomain
import SwiftUI

struct DocsWorkspaceView: View {
    @Environment(AppStore.self) private var store

    @State private var draftTitle = ""
    @State private var draftBody = ""
    @State private var isPreviewing = false
    @State private var linkIssueKey = ""
    @State private var isRevisionsExpanded = false

    private struct TreeItem: Identifiable {
        let id: String
        let document: CoreDomain.Document
        let depth: Int
    }

    private var treeItems: [TreeItem] {
        let trimmedQuery = store.documentSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedQuery.isEmpty {
            return store.documents.map { TreeItem(id: $0.id, document: $0, depth: 0) }
        }

        let byParent = Dictionary(grouping: store.documents) { $0.parentID ?? "" }
        var result: [TreeItem] = []
        var visited = Set<String>()

        func walk(parentID: String, depth: Int) {
            let children = (byParent[parentID] ?? []).sorted {
                if $0.position != $1.position { return $0.position < $1.position }
                return $0.createdAt < $1.createdAt
            }
            for child in children where !visited.contains(child.id) {
                visited.insert(child.id)
                result.append(TreeItem(id: child.id, document: child, depth: min(depth, 5)))
                walk(parentID: child.id, depth: depth + 1)
            }
        }

        walk(parentID: "", depth: 0)
        // Include orphans whose parent is missing
        for doc in store.documents where !visited.contains(doc.id) {
            result.append(TreeItem(id: doc.id, document: doc, depth: 0))
        }
        return result
    }

    var body: some View {
        HSplitView {
            leftSidebar
                .frame(minWidth: 220, idealWidth: 260, maxWidth: 340)

            rightEditor
                .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: store.selectedDocumentDetail?.document.id) { _, _ in
            syncDrafts()
        }
        .onChange(of: store.selectedDocumentDetail?.document.updatedAt) { _, _ in
            syncDrafts()
        }
        .onAppear {
            syncDrafts()
        }
    }

    // MARK: - Left sidebar

    private var leftSidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("ドキュメント検索…", text: Binding(
                    get: { store.documentSearchQuery },
                    set: { store.send(.setDocumentSearchQuery($0)) }
                ))
                .textFieldStyle(.plain)
                if !store.documentSearchQuery.isEmpty {
                    Button {
                        store.send(.setDocumentSearchQuery(""))
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
            .padding(10)

            HStack {
                Text("ドキュメント (\(store.documents.count))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    store.send(.createDocument(title: "無題ドキュメント", parentID: nil, bodyMarkdown: ""))
                } label: {
                    SwiftUI.Label("新規", systemImage: "plus")
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 6)

            Divider()

            if treeItems.isEmpty {
                ContentUnavailableView(
                    "ドキュメントなし",
                    systemImage: "doc.text",
                    description: Text("「新規」ボタンでローカル Markdown ドキュメントを作成できます。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(treeItems) { item in
                        let isSelected = store.selectedDocumentID == item.id
                        HStack(spacing: 6) {
                            Spacer()
                                .frame(width: CGFloat(item.depth) * 14)

                            Button {
                                store.send(.selectDocument(item.id))
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: item.depth > 0 ? "doc.plaintext" : "doc.text")
                                        .font(.caption)
                                        .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                                    Text(item.document.title)
                                        .fontWeight(isSelected ? .semibold : .regular)
                                        .lineLimit(1)
                                    Spacer()
                                }
                            }
                            .buttonStyle(.plain)

                            Button {
                                store.send(.createDocument(title: "子ドキュメント", parentID: item.id, bodyMarkdown: ""))
                            } label: {
                                Image(systemName: "plus.square")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help("子ドキュメントを追加")

                            Button {
                                store.send(.deleteDocument(item.id))
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help("削除")
                        }
                        .padding(.vertical, 2)
                        .listRowBackground(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
                    }
                }
                .listStyle(.sidebar)
            }
        }
        .background(.bar)
    }

    // MARK: - Right editor

    @ViewBuilder
    private var rightEditor: some View {
        if let detail = store.selectedDocumentDetail {
            VStack(spacing: 0) {
                // Header
                HStack(spacing: 10) {
                    TextField("ドキュメントタイトル", text: $draftTitle)
                        .font(.title3.weight(.semibold))
                        .textFieldStyle(.plain)
                        .onSubmit { saveChanges(doc: detail.document) }

                    Spacer()

                    Picker("表示", selection: $isPreviewing) {
                        Text("編集").tag(false)
                        Text("プレビュー").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 150)

                    Button("保存") {
                        saveChanges(doc: detail.document)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!hasUnsavedChanges(doc: detail.document))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.bar)

                Divider()

                // Linked issues bar
                linkedIssuesBar(detail: detail)
                Divider()

                // Markdown body / native AttributedString preview
                if isPreviewing {
                    ScrollView {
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
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(16)
                    }
                } else {
                    TextEditor(text: $draftBody)
                        .font(.body.monospaced())
                        .padding(12)
                }

                Divider()

                // Revision history
                revisionsSection(detail: detail)
            }
        } else {
            ContentUnavailableView(
                "ドキュメント未選択",
                systemImage: "doc.richtext",
                description: Text("左の一覧からドキュメントを選択するか、新規作成してください。")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func linkedIssuesBar(detail: DocumentDetail) -> some View {
        HStack(spacing: 8) {
            Text("関連 Issue:")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(detail.linkedIssues) { issue in
                        HStack(spacing: 4) {
                            Button {
                                store.send(.selectIssue(issue.id))
                            } label: {
                                Text("\(issue.key) \(issue.title)")
                                    .font(.caption)
                                    .lineLimit(1)
                            }
                            .buttonStyle(.plain)

                            Button {
                                store.send(.unlinkDocumentIssue(documentID: detail.document.id, issueIDOrKey: issue.key))
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2)
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }
                }
            }

            Spacer()

            TextField("LP-1", text: $linkIssueKey)
                .textFieldStyle(.roundedBorder)
                .frame(width: 90)
                .onSubmit { addLink(documentID: detail.document.id) }
            Button("リンク") {
                addLink(documentID: detail.document.id)
            }
            .controlSize(.small)
            .disabled(linkIssueKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func revisionsSection(detail: DocumentDetail) -> some View {
        DisclosureGroup(isExpanded: $isRevisionsExpanded) {
            if detail.revisions.isEmpty {
                Text("まだ変更履歴はありません。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(detail.revisions) { rev in
                            HStack(spacing: 10) {
                                Text("r\(rev.revisionNumber)")
                                    .font(.caption.monospaced().weight(.semibold))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                                Text(rev.title)
                                    .font(.callout)
                                    .lineLimit(1)
                                Text(ShortDateFormatter.string(from: rev.createdAt))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("このリビジョンに復元") {
                                    store.send(.restoreDocumentRevision(
                                        documentID: detail.document.id,
                                        revisionID: rev.id
                                    ))
                                }
                                .controlSize(.small)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .padding(.top, 4)
                }
                .frame(maxHeight: 150)
            }
        } label: {
            Text("リビジョン履歴 (\(detail.revisions.count) 件)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }

    // MARK: - Helpers

    private func syncDrafts() {
        guard let doc = store.selectedDocumentDetail?.document else {
            draftTitle = ""
            draftBody = ""
            return
        }
        draftTitle = doc.title
        draftBody = doc.bodyMarkdown
    }

    private func hasUnsavedChanges(doc: CoreDomain.Document) -> Bool {
        let trimmedTitle = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return (!trimmedTitle.isEmpty && trimmedTitle != doc.title) || draftBody != doc.bodyMarkdown
    }

    private func saveChanges(doc: CoreDomain.Document) {
        let trimmedTitle = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return }
        store.send(.updateDocument(
            id: doc.id,
            title: trimmedTitle,
            bodyMarkdown: draftBody,
            parentID: nil,
            clearParent: false
        ))
    }

    private func addLink(documentID: String) {
        let trimmed = linkIssueKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.send(.linkDocumentIssue(documentID: documentID, issueIDOrKey: trimmed))
        linkIssueKey = ""
    }
}
