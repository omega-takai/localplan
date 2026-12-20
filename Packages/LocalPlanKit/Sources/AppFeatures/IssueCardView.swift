import CoreDomain
import SwiftUI

struct IssueCardSummary: Equatable, Identifiable, Sendable {
    let id: String
    let key: String
    let title: String
    let priority: IssuePriority
    let dueDate: Date?
    let hasBody: Bool
    let isArchived: Bool

    init(issue: CoreDomain.Issue) {
        self.id = issue.id
        self.key = issue.key
        self.title = issue.title
        self.priority = issue.priority
        self.dueDate = issue.dueDate
        self.hasBody = !issue.bodyMarkdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        self.isArchived = issue.archivedAt != nil
    }
}

struct IssueCardView: View, Equatable {
    let summary: IssueCardSummary
    let isSelected: Bool

    nonisolated static func == (lhs: IssueCardView, rhs: IssueCardView) -> Bool {
        lhs.summary == rhs.summary && lhs.isSelected == rhs.isSelected
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(summary.key)
                    .font(.caption.monospaced().weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                if summary.priority != .none {
                    Image(systemName: ColorTokens.prioritySymbol(summary.priority))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(ColorTokens.priorityColor(summary.priority))
                        .accessibilityLabel(summary.priority.label)
                }
                if summary.isArchived {
                    Image(systemName: "archivebox")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Text(summary.title)
                .font(.callout.weight(.medium))
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .foregroundStyle(.primary)

            if summary.dueDate != nil || summary.hasBody {
                HStack(spacing: 8) {
                    if let dueDate = summary.dueDate {
                        SwiftUI.Label(ShortDateFormatter.string(from: dueDate), systemImage: "calendar")
                            .font(.caption2)
                            .foregroundStyle(dueDate < Date() ? .red : .secondary)
                    }
                    if summary.hasBody {
                        Image(systemName: "text.alignleft")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(.background)
                .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isSelected ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: isSelected ? 2 : 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 8))
    }
}
