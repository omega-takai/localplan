import AppState
import CoreDomain
import SwiftUI

struct DashboardView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        let metrics = store.dashboardMetrics

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // KPI Cards
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 12)], spacing: 12) {
                    kpiCard(title: "総 Issue 数", value: "\(metrics.totalIssues)", systemImage: "checklist", tint: .blue)
                    kpiCard(title: "未完了", value: "\(metrics.openIssues)", systemImage: "circle.dashed", tint: .orange)
                    kpiCard(
                        title: "完了率",
                        value: "\(Int((metrics.completionRate * 100).rounded()))%",
                        systemImage: "checkmark.circle",
                        tint: .green
                    )
                    kpiCard(
                        title: "期限超過",
                        value: "\(metrics.overdueIssues)",
                        systemImage: "exclamationmark.triangle",
                        tint: metrics.overdueIssues > 0 ? .red : .secondary
                    )
                }

                // Category & Priority Breakdown
                HStack(alignment: .top, spacing: 16) {
                    sectionCard(title: "ステータス別分布") {
                        let maxCount = max(metrics.countsByCategory.values.max() ?? 1, 1)
                        VStack(spacing: 10) {
                            ForEach(ColumnCategory.allCases, id: \.self) { category in
                                let count = metrics.countsByCategory[category] ?? 0
                                barRow(
                                    label: category.rawValue,
                                    count: count,
                                    ratio: Double(count) / Double(maxCount),
                                    color: ColorTokens.categoryColor(category)
                                )
                            }
                        }
                    }

                    sectionCard(title: "優先度別分布") {
                        let maxCount = max(metrics.countsByPriority.values.max() ?? 1, 1)
                        VStack(spacing: 10) {
                            ForEach(IssuePriority.allCases.reversed(), id: \.self) { priority in
                                let count = metrics.countsByPriority[priority] ?? 0
                                barRow(
                                    label: priority.label,
                                    count: count,
                                    ratio: Double(count) / Double(maxCount),
                                    color: ColorTokens.priorityColor(priority)
                                )
                            }
                        }
                    }
                }

                // Cycle progress
                if !metrics.cycleProgress.isEmpty {
                    sectionCard(title: "Cycle 進捗") {
                        VStack(spacing: 10) {
                            ForEach(metrics.cycleProgress) { cycle in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(cycle.cycleName)
                                            .font(.callout.weight(.medium))
                                        Text(cycle.status.rawValue)
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        Text("\(cycle.doneIssues)/\(cycle.totalIssues) (\(Int((cycle.completionRate * 100).rounded()))%)")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                        Text("〜\(ShortDateFormatter.string(from: cycle.endDate))")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    ProgressView(value: cycle.completionRate)
                                        .tint(cycle.status == .completed ? .green : .accentColor)
                                }
                            }
                        }
                    }
                }

                // Upcoming due issues
                sectionCard(title: "直近の期日 Issue") {
                    if metrics.upcomingDueIssues.isEmpty {
                        Text("期日が設定された未完了 Issue はありません。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(metrics.upcomingDueIssues) { issue in
                                Button {
                                    store.send(.selectIssue(issue.id))
                                } label: {
                                    HStack(spacing: 10) {
                                        Text(issue.key)
                                            .font(.caption.monospaced().weight(.semibold))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 60, alignment: .leading)
                                        Text(issue.title)
                                            .font(.callout)
                                            .lineLimit(1)
                                        Spacer()
                                        if let due = issue.dueDate {
                                            let isOverdue = Calendar(identifier: .gregorian).startOfDay(for: due) < Calendar(identifier: .gregorian).startOfDay(for: Date())
                                            Text(ShortDateFormatter.string(from: due))
                                                .font(.caption.monospacedDigit())
                                                .foregroundStyle(isOverdue ? .red : .secondary)
                                        }
                                    }
                                    .padding(.vertical, 4)
                                    .padding(.horizontal, 6)
                                    .background(.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func kpiCard(title: String, value: String, systemImage: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Image(systemName: systemImage)
                    .foregroundStyle(tint)
            }
            Text(value)
                .font(.title.bold().monospacedDigit())
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }

    private func sectionCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }

    private func barRow(label: String, count: Int, ratio: Double, color: Color) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.caption.monospaced())
                .frame(width: 90, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(.secondary.opacity(0.14))
                    RoundedRectangle(cornerRadius: 4)
                        .fill(color)
                        .frame(width: max(0, proxy.size.width * ratio))
                }
            }
            .frame(height: 12)
            Text("\(count)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 32, alignment: .trailing)
        }
    }
}
