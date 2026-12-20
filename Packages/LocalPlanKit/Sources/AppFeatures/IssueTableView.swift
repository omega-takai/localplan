import AppState
import CoreDomain
import SwiftUI

private struct IssueRowItem: Identifiable, Sendable {
    let id: String
    let key: String
    let title: String
    let columnID: String
    let columnName: String
    let columnOrder: Double
    let priority: IssuePriority
    let priorityValue: Int
    let dueDate: Date?
    let dueSortKey: TimeInterval
    let updatedAt: Date
    let isArchived: Bool
}

struct IssueTableView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.openWindow) private var openWindow

    @State private var selection = Set<String>()
    @State private var sortOrder = [KeyPathComparator(\IssueRowItem.updatedAt, order: .reverse)]
    @State private var editingIssueID: String?
    @State private var editingTitle = ""

    private var sortedRows: [IssueRowItem] {
        let rows = store.issues.map { issue -> IssueRowItem in
            let col = store.column(forID: issue.columnID)
            return IssueRowItem(
                id: issue.id,
                key: issue.key,
                title: issue.title,
                columnID: issue.columnID,
                columnName: col?.name ?? "-",
                columnOrder: col?.position ?? 0,
                priority: issue.priority,
                priorityValue: issue.priority.rawValue,
                dueDate: issue.dueDate,
                dueSortKey: issue.dueDate?.timeIntervalSince1970 ?? .greatestFiniteMagnitude,
                updatedAt: issue.updatedAt,
                isArchived: issue.archivedAt != nil
            )
        }
        return rows.sorted(using: sortOrder)
    }

    var body: some View {
        Table(sortedRows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("キー", value: \.key) { row in
                Text(row.key)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            .width(min: 70, ideal: 90, max: 120)

            TableColumn("タイトル", value: \.title) { row in
                if editingIssueID == row.id {
                    TextField("タイトル", text: $editingTitle)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            commitInlineEdit(for: row.id)
                        }
                        .onExitCommand {
                            cancelInlineEdit()
                        }
                } else {
                    HStack(spacing: 6) {
                        Text(row.title)
                            .lineLimit(1)
                        if row.isArchived {
                            Image(systemName: "archivebox")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        beginInlineEdit(for: row)
                    }
                }
            }
            .width(min: 220, ideal: 360)

            TableColumn("ステータス", value: \.columnOrder) { row in
                HStack(spacing: 6) {
                    if let category = store.column(forID: row.columnID)?.category {
                        Circle()
                            .fill(ColorTokens.categoryColor(category))
                            .frame(width: 8, height: 8)
                    }
                    Text(row.columnName)
                        .font(.callout)
                }
            }
            .width(min: 100, ideal: 130)

            TableColumn("優先度", value: \.priorityValue) { row in
                if row.priority == .none {
                    Text("—").foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 4) {
                        Image(systemName: ColorTokens.prioritySymbol(row.priority))
                            .foregroundStyle(ColorTokens.priorityColor(row.priority))
                        Text(row.priority.label)
                    }
                    .font(.callout)
                }
            }
            .width(min: 80, ideal: 100)

            TableColumn("期日", value: \.dueSortKey) { row in
                if let due = row.dueDate {
                    Text(ShortDateFormatter.string(from: due))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(due < Date() ? .red : .primary)
                } else {
                    Text("—").foregroundStyle(.secondary)
                }
            }
            .width(min: 95, ideal: 110)

            TableColumn("更新日", value: \.updatedAt) { row in
                Text(ShortDateFormatter.string(from: row.updatedAt))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .width(min: 95, ideal: 110)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if let first = ids.first {
                Button("タイトルをインライン編集") {
                    if let row = sortedRows.first(where: { $0.id == first }) {
                        beginInlineEdit(for: row)
                    }
                }
                Button("独立ウィンドウで開く") {
                    openWindow(id: "issue-detail", value: first)
                }
                Divider()
                Menu("ステータス変更") {
                    ForEach(store.columns) { column in
                        Button(column.name) {
                            for id in ids {
                                store.send(.moveIssue(idOrKey: id, toColumn: column.id, position: nil))
                            }
                        }
                    }
                }
                Divider()
                Button("削除", role: .destructive) {
                    for id in ids {
                        store.send(.deleteIssue(id))
                    }
                }
            }
        } primaryAction: { ids in
            if let first = ids.first {
                openWindow(id: "issue-detail", value: first)
            }
        }
        .onChange(of: selection) { _, newValue in
            if let first = newValue.first, newValue.count == 1 {
                store.send(.selectIssue(first))
            }
        }
    }

    private func beginInlineEdit(for row: IssueRowItem) {
        editingIssueID = row.id
        editingTitle = row.title
    }

    private func commitInlineEdit(for issueID: String) {
        let trimmed = editingTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            store.send(.updateIssue(idOrKey: issueID, input: UpdateIssueInput(title: trimmed)))
        }
        editingIssueID = nil
        editingTitle = ""
    }

    private func cancelInlineEdit() {
        editingIssueID = nil
        editingTitle = ""
    }
}
