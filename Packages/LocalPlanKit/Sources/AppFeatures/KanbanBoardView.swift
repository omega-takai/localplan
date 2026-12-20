import AppState
import CoreDomain
import SwiftUI

struct KanbanBoardView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(store.columns) { column in
                    KanbanColumnView(
                        column: column,
                        issues: store.issues(inColumnID: column.id),
                        selectedIssueID: store.selectedIssueID,
                        onSelectIssue: { store.send(.selectIssue($0)) },
                        onOpenDetailWindow: { openWindow(id: "issue-detail", value: $0) },
                        onMoveIssue: { issueID, targetColumnID, position in
                            store.send(.moveIssue(idOrKey: issueID, toColumn: targetColumnID, position: position))
                        },
                        onQuickCreate: { title in
                            guard let projectID = store.selectedProjectID else { return }
                            store.send(.createIssue(CreateIssueInput(
                                projectKeyOrID: projectID,
                                title: title,
                                columnIdentifier: column.id
                            )))
                        }
                    )
                }
            }
            .padding(16)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct KanbanColumnView: View {
    let column: ProjectColumn
    let issues: [CoreDomain.Issue]
    let selectedIssueID: String?
    let onSelectIssue: (String) -> Void
    let onOpenDetailWindow: (String) -> Void
    let onMoveIssue: (String, String, Double?) -> Void
    let onQuickCreate: (String) -> Void

    @State private var isDropTargeted = false
    @State private var isAdding = false
    @State private var newIssueTitle = ""
    @State private var targetedCardID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header
            HStack(spacing: 8) {
                Circle()
                    .fill(ColorTokens.categoryColor(column.category))
                    .frame(width: 10, height: 10)
                Text(column.name)
                    .font(.headline)
                Text("\(issues.count)")
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.secondary.opacity(0.15), in: Capsule())
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    isAdding.toggle()
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .help("\(column.name) に新規 Issue を追加")
            }
            .padding(.horizontal, 4)

            if isAdding {
                HStack(spacing: 6) {
                    TextField("タイトルを入力…", text: $newIssueTitle)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(submitNewIssue)
                    Button("追加") { submitNewIssue() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(newIssueTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button {
                        newIssueTitle = ""
                        isAdding = false
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                }
            }

            // Card list
            ScrollView(.vertical) {
                LazyVStack(spacing: 8) {
                    ForEach(Array(issues.enumerated()), id: \.element.id) { index, issue in
                        let summary = IssueCardSummary(issue: issue)
                        let cardView = EquatableView(
                            content: IssueCardView(summary: summary, isSelected: selectedIssueID == issue.id)
                        )
                        cardView
                            .overlay(alignment: .top) {
                                if targetedCardID == issue.id {
                                    Rectangle()
                                        .fill(Color.accentColor)
                                        .frame(height: 2)
                                        .offset(y: -5)
                                }
                            }
                            .onTapGesture {
                                onSelectIssue(issue.id)
                            }
                            .contextMenu {
                                Button("インスペクタで開く") { onSelectIssue(issue.id) }
                                Button("独立ウィンドウで開く") { onOpenDetailWindow(issue.id) }
                            }
                            .draggable(IssueTransferItem(issueID: issue.id))
                            .dropDestination(for: IssueTransferItem.self, isEnabled: true) { items, _ in
                                guard let item = items.first, item.issueID != issue.id else { return }
                                let previousPos = index > 0 ? issues[index - 1].position : nil
                                let targetPos = PositionOrdering.insertPosition(before: previousPos, after: issue.position)
                                onMoveIssue(item.issueID, column.id, targetPos)
                                targetedCardID = nil
                                isDropTargeted = false
                            }
                            .onDropSessionUpdated { session in
                                switch session.phase {
                                case .entering, .active:
                                    targetedCardID = issue.id
                                case .exiting, .ended:
                                    if targetedCardID == issue.id {
                                        targetedCardID = nil
                                    }
                                default:
                                    break
                                }
                            }
                    }

                    // Drop area at bottom of column
                    Color.clear
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .padding(.horizontal, 2)
                .padding(.vertical, 2)
            }
        }
        .padding(10)
        .frame(width: 280)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(isDropTargeted ? Color.accentColor.opacity(0.09) : Color.secondary.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(isDropTargeted ? Color.accentColor : Color.clear, lineWidth: 2)
        )
        .dropDestination(for: IssueTransferItem.self, isEnabled: true) { items, _ in
            guard let item = items.first else { return }
            let lastPos = issues.last?.position
            let appendPos = PositionOrdering.appendPosition(after: lastPos)
            onMoveIssue(item.issueID, column.id, appendPos)
            isDropTargeted = false
            targetedCardID = nil
        }
        .onDropSessionUpdated { session in
            switch session.phase {
            case .entering, .active:
                isDropTargeted = true
            case .exiting, .ended:
                isDropTargeted = false
            default:
                break
            }
        }
    }

    private func submitNewIssue() {
        let trimmed = newIssueTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onQuickCreate(trimmed)
        newIssueTitle = ""
        isAdding = false
    }
}
