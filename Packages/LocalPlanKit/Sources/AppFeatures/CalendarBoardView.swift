import AppState
import CoreDomain
import SwiftUI

struct CalendarBoardView: View {
    @Environment(AppStore.self) private var store

    @State private var displayedMonth: Date = {
        let cal = Calendar(identifier: .gregorian)
        let comps = cal.dateComponents([.year, .month], from: Date())
        return cal.date(from: comps) ?? Date()
    }()
    @State private var targetedDay: Date?

    private let calendar = Calendar(identifier: .gregorian)
    private let weekdays = ["日", "月", "火", "水", "木", "金", "土"]

    private var monthCells: [Date] {
        guard let monthInterval = calendar.dateInterval(of: .month, for: displayedMonth) else {
            return []
        }
        let firstWeekday = calendar.component(.weekday, from: monthInterval.start)
        let leadingOffset = firstWeekday - 1
        guard let gridStart = calendar.date(byAdding: .day, value: -leadingOffset, to: monthInterval.start) else {
            return []
        }
        return (0..<42).compactMap { calendar.date(byAdding: .day, value: $0, to: gridStart) }
    }

    private var undatedIssues: [CoreDomain.Issue] {
        store.issues
            .filter { $0.dueDate == nil }
            .sorted { $0.number < $1.number }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            // Weekday strip
            HStack(spacing: 0) {
                ForEach(weekdays.indices, id: \.self) { idx in
                    Text(weekdays[idx])
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(idx == 0 || idx == 6 ? .secondary : .primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
            }
            .background(.bar)
            Divider()

            // 6x7 calendar grid with Canvas background
            GeometryReader { proxy in
                let cellWidth = max(proxy.size.width / 7, 1)
                let cellHeight = max(proxy.size.height / 6, 1)
                let cells = monthCells

                ZStack(alignment: .topLeading) {
                    calendarCanvas(cells: cells, cellWidth: cellWidth, cellHeight: cellHeight)

                    VStack(spacing: 0) {
                        ForEach(0..<6, id: \.self) { row in
                            HStack(spacing: 0) {
                                ForEach(0..<7, id: \.self) { col in
                                    let index = row * 7 + col
                                    if index < cells.count {
                                        let day = cells[index]
                                        calendarCell(day: day)
                                            .frame(width: cellWidth, height: cellHeight, alignment: .topLeading)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .background(Color(nsColor: .windowBackgroundColor))

            if !undatedIssues.isEmpty {
                Divider()
                undatedStrip
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 10) {
            Button {
                shiftMonth(by: -1)
            } label: {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button("今月") {
                let comps = calendar.dateComponents([.year, .month], from: Date())
                displayedMonth = calendar.date(from: comps) ?? Date()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                shiftMonth(by: 1)
            } label: {
                Image(systemName: "chevron.right")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Text(monthTitle)
                .font(.headline)
                .padding(.leading, 6)

            Spacer()

            Text("期日設定済 \(store.issues.count - undatedIssues.count) / 未設定 \(undatedIssues.count)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    // MARK: - Canvas gridlines

    private func calendarCanvas(cells: [Date], cellWidth: CGFloat, cellHeight: CGFloat) -> some View {
        Canvas { context, size in
            for row in 0..<6 {
                for col in 0..<7 {
                    let index = row * 7 + col
                    guard index < cells.count else { continue }
                    let day = cells[index]
                    let rect = CGRect(
                        x: CGFloat(col) * cellWidth,
                        y: CGFloat(row) * cellHeight,
                        width: cellWidth,
                        height: cellHeight
                    )

                    if calendar.isDateInToday(day) {
                        context.fill(Path(rect), with: .color(.accentColor.opacity(0.08)))
                    } else if col == 0 || col == 6 {
                        context.fill(Path(rect), with: .color(.secondary.opacity(0.045)))
                    }
                }
            }

            // Vertical lines
            for col in 0...7 {
                let x = CGFloat(col) * cellWidth
                var path = Path()
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(path, with: .color(.primary.opacity(0.09)), lineWidth: 0.5)
            }

            // Horizontal lines
            for row in 0...6 {
                let y = CGFloat(row) * cellHeight
                var path = Path()
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(path, with: .color(.primary.opacity(0.09)), lineWidth: 0.5)
            }
        }
    }

    // MARK: - Day cell

    private func calendarCell(day: Date) -> some View {
        let isCurrentMonth = calendar.isDate(day, equalTo: displayedMonth, toGranularity: .month)
        let isToday = calendar.isDateInToday(day)
        let isTargeted = targetedDay.map { calendar.isDate($0, inSameDayAs: day) } ?? false
        let dayIssues = store.issues.filter { issue in
            guard let due = issue.dueDate else { return false }
            return calendar.isDate(due, inSameDayAs: day)
        }.sorted { $0.number < $1.number }

        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("\(calendar.component(.day, from: day))")
                    .font(.caption.monospacedDigit().weight(isToday ? .bold : .regular))
                    .foregroundStyle(isToday ? .white : (isCurrentMonth ? .primary : .secondary))
                    .padding(.horizontal, isToday ? 5 : 0)
                    .padding(.vertical, isToday ? 1 : 0)
                    .background(isToday ? Color.accentColor : Color.clear, in: Capsule())
                Spacer()
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(dayIssues) { issue in
                        issueChip(issue)
                    }
                }
            }
        }
        .padding(5)
        .overlay(
            Rectangle()
                .stroke(isTargeted ? Color.accentColor : Color.clear, lineWidth: 2)
        )
        .background(isTargeted ? Color.accentColor.opacity(0.10) : Color.clear)
        .contentShape(Rectangle())
        .dropDestination(for: IssueTransferItem.self, isEnabled: true) { items, _ in
            guard let item = items.first else { return }
            let normalizedDay = calendar.startOfDay(for: day)
            store.send(.updateIssue(
                idOrKey: item.issueID,
                input: UpdateIssueInput(dueDate: normalizedDay)
            ))
            targetedDay = nil
        }
        .onDropSessionUpdated { session in
            switch session.phase {
            case .entering, .active:
                targetedDay = day
            case .exiting, .ended:
                if let targetedDay, calendar.isDate(targetedDay, inSameDayAs: day) {
                    self.targetedDay = nil
                }
            default:
                break
            }
        }
    }

    private func issueChip(_ issue: CoreDomain.Issue) -> some View {
        let col = store.column(forID: issue.columnID)
        let color = col.map { ColorTokens.categoryColor($0.category) } ?? .accentColor
        let isSelected = store.selectedIssueID == issue.id

        return Button {
            store.send(.selectIssue(issue.id))
        } label: {
            HStack(spacing: 4) {
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
                Text(issue.key)
                    .font(.system(size: 10).monospaced().weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(issue.title)
                    .font(.caption2)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(
                isSelected ? Color.accentColor.opacity(0.22) : color.opacity(0.12),
                in: RoundedRectangle(cornerRadius: 4)
            )
        }
        .buttonStyle(.plain)
        .draggable(IssueTransferItem(issueID: issue.id))
    }

    // MARK: - Undated strip

    private var undatedStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("期日未設定（カレンダーの日付へドラッグ＆ドロップ）")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(undatedIssues) { issue in
                        issueChip(issue)
                            .frame(maxWidth: 200)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    // MARK: - Helpers

    private func shiftMonth(by value: Int) {
        if let next = calendar.date(byAdding: .month, value: value, to: displayedMonth) {
            displayedMonth = next
        }
    }

    private var monthTitle: String {
        let comps = calendar.dateComponents([.year, .month], from: displayedMonth)
        let year = comps.year ?? 2026
        let month = comps.month ?? 1
        return "\(year)年\(month)月"
    }
}
