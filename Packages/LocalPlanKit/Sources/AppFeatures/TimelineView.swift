import AppState
import CoreDomain
import SwiftUI

struct TimelineView: View {
    @Environment(AppStore.self) private var store

    @State private var anchorStartDate: Date = {
        let cal = Calendar(identifier: .gregorian)
        let today = cal.startOfDay(for: Date())
        return cal.date(byAdding: .day, value: -7, to: today) ?? today
    }()
    @State private var draggingIssueID: String?
    @State private var dragTranslationX: CGFloat = 0
    @State private var isUnscheduledExpanded = true

    private let totalDays = 42
    private let dayWidth: CGFloat = 34
    private let labelColumnWidth: CGFloat = 230
    private let rowHeight: CGFloat = 38
    private let calendar = Calendar(identifier: .gregorian)

    private var days: [Date] {
        (0..<totalDays).compactMap { calendar.date(byAdding: .day, value: $0, to: anchorStartDate) }
    }

    private var scheduledIssues: [CoreDomain.Issue] {
        store.issues
            .filter { $0.startDate != nil || $0.dueDate != nil }
            .sorted { lhs, rhs in
                let lDate = lhs.startDate ?? lhs.dueDate ?? .distantFuture
                let rDate = rhs.startDate ?? rhs.dueDate ?? .distantFuture
                if lDate != rDate { return lDate < rDate }
                return lhs.number < rhs.number
            }
    }

    private var unscheduledIssues: [CoreDomain.Issue] {
        store.issues
            .filter { $0.startDate == nil && $0.dueDate == nil }
            .sorted { $0.number < $1.number }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            ScrollView([.horizontal, .vertical]) {
                VStack(alignment: .leading, spacing: 0) {
                    axisHeader
                    Divider()

                    ZStack(alignment: .topLeading) {
                        timelineBackgroundCanvas
                            .frame(
                                width: labelColumnWidth + CGFloat(totalDays) * dayWidth,
                                height: max(CGFloat(scheduledIssues.count) * rowHeight, 180)
                            )

                        if scheduledIssues.isEmpty {
                            Text("開始日または期日が設定された Issue がありません。下の「未スケジュール」からワンクリックで配置できます。")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .padding(.leading, labelColumnWidth + 24)
                                .padding(.top, 40)
                        } else {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(scheduledIssues) { issue in
                                    issueRow(issue)
                                        .frame(height: rowHeight)
                                }
                            }
                        }
                    }
                }
            }
            .background(Color(nsColor: .windowBackgroundColor))

            if !unscheduledIssues.isEmpty {
                Divider()
                unscheduledSection
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 10) {
            Button {
                shiftRange(days: -7)
            } label: {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("前週へ")

            Button("今日") {
                let today = calendar.startOfDay(for: Date())
                anchorStartDate = calendar.date(byAdding: .day, value: -7, to: today) ?? today
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                shiftRange(days: 7)
            } label: {
                Image(systemName: "chevron.right")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("翌週へ")

            Text(rangeTitle)
                .font(.headline)
                .padding(.leading, 6)

            Spacer()

            Text("スケジュール済 \(scheduledIssues.count) / 未設定 \(unscheduledIssues.count)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var axisHeader: some View {
        HStack(spacing: 0) {
            Text("Issue")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .frame(width: labelColumnWidth, height: 34, alignment: .leading)
                .background(.bar)

            HStack(spacing: 0) {
                ForEach(days, id: \.self) { day in
                    let isToday = calendar.isDateInToday(day)
                    let weekday = calendar.component(.weekday, from: day)
                    let isWeekend = weekday == 1 || weekday == 7
                    let dayNum = calendar.component(.day, from: day)

                    VStack(spacing: 1) {
                        Text(dayLabel(day, dayNum: dayNum))
                            .font(.caption2.monospacedDigit().weight(isToday ? .bold : .regular))
                            .foregroundStyle(isToday ? Color.accentColor : (isWeekend ? .secondary : .primary))
                        Text(weekdayShort(weekday))
                            .font(.system(size: 9))
                            .foregroundStyle(isToday ? Color.accentColor : .secondary)
                    }
                    .frame(width: dayWidth, height: 34)
                    .background(isToday ? Color.accentColor.opacity(0.14) : (isWeekend ? Color.secondary.opacity(0.06) : Color.clear))
                }
            }
        }
    }

    // MARK: - Canvas background

    private var timelineBackgroundCanvas: some View {
        Canvas { context, size in
            let todayStart = calendar.startOfDay(for: Date())
            var todayLineX: CGFloat?

            for (index, day) in days.enumerated() {
                let x = labelColumnWidth + CGFloat(index) * dayWidth
                let weekday = calendar.component(.weekday, from: day)
                if weekday == 1 || weekday == 7 {
                    let rect = CGRect(x: x, y: 0, width: dayWidth, height: size.height)
                    context.fill(Path(rect), with: .color(.secondary.opacity(0.05)))
                }

                var vLine = Path()
                vLine.move(to: CGPoint(x: x, y: 0))
                vLine.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(vLine, with: .color(.primary.opacity(0.07)), lineWidth: 0.5)

                if calendar.isDate(day, inSameDayAs: todayStart) {
                    todayLineX = x + dayWidth / 2
                }
            }

            // Label column divider
            var sep = Path()
            sep.move(to: CGPoint(x: labelColumnWidth, y: 0))
            sep.addLine(to: CGPoint(x: labelColumnWidth, y: size.height))
            context.stroke(sep, with: .color(.primary.opacity(0.16)), lineWidth: 1)

            // Horizontal row dividers
            let rowCount = max(scheduledIssues.count, 1)
            for row in 0...rowCount {
                let y = CGFloat(row) * rowHeight
                var hLine = Path()
                hLine.move(to: CGPoint(x: 0, y: y))
                hLine.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(hLine, with: .color(.primary.opacity(0.06)), lineWidth: 0.5)
            }

            // Today vertical marker
            if let todayLineX {
                var todayPath = Path()
                todayPath.move(to: CGPoint(x: todayLineX, y: 0))
                todayPath.addLine(to: CGPoint(x: todayLineX, y: size.height))
                context.stroke(todayPath, with: .color(.accentColor.opacity(0.85)), lineWidth: 1.5)
            }
        }
    }

    // MARK: - Rows

    private func issueRow(_ issue: CoreDomain.Issue) -> some View {
        let isSelected = store.selectedIssueID == issue.id
        let column = store.column(forID: issue.columnID)
        let barColor = column.map { ColorTokens.categoryColor($0.category) } ?? Color.accentColor

        let rawStart = calendar.startOfDay(for: issue.startDate ?? issue.dueDate ?? anchorStartDate)
        let rawEnd = calendar.startOfDay(for: issue.dueDate ?? issue.startDate ?? anchorStartDate)
        let clampedEnd = max(rawStart, rawEnd)

        let startOffsetDays = calendar.dateComponents([.day], from: anchorStartDate, to: rawStart).day ?? 0
        let durationDays = max((calendar.dateComponents([.day], from: rawStart, to: clampedEnd).day ?? 0) + 1, 1)

        let barX = CGFloat(startOffsetDays) * dayWidth
        let barWidth = max(CGFloat(durationDays) * dayWidth - 4, dayWidth - 4)
        let activeTranslation = draggingIssueID == issue.id ? dragTranslationX : 0

        return HStack(spacing: 0) {
            Button {
                store.send(.selectIssue(issue.id))
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(barColor)
                        .frame(width: 7, height: 7)
                    Text(issue.key)
                        .font(.caption.monospaced().weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(issue.title)
                        .font(.callout)
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .frame(width: labelColumnWidth, height: rowHeight, alignment: .leading)
                .background(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
            }
            .buttonStyle(.plain)

            ZStack(alignment: .leading) {
                Color.clear
                    .frame(width: CGFloat(totalDays) * dayWidth, height: rowHeight)

                HStack(spacing: 4) {
                    Text(issue.key)
                        .font(.caption2.monospaced().weight(.bold))
                    Text(issue.title)
                        .font(.caption2)
                        .lineLimit(1)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .frame(width: barWidth, height: 24, alignment: .leading)
                .background(barColor.opacity(isSelected ? 1.0 : 0.85), in: RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(isSelected ? Color.primary : Color.clear, lineWidth: 1.5)
                )
                .shadow(color: draggingIssueID == issue.id ? .black.opacity(0.2) : .clear, radius: 4, y: 2)
                .offset(x: barX + 2 + activeTranslation)
                .onTapGesture {
                    store.send(.selectIssue(issue.id))
                }
                .gesture(
                    DragGesture(minimumDistance: 4)
                        .onChanged { value in
                            draggingIssueID = issue.id
                            dragTranslationX = value.translation.width
                        }
                        .onEnded { value in
                            let deltaDays = Int((value.translation.width / dayWidth).rounded())
                            draggingIssueID = nil
                            dragTranslationX = 0
                            guard deltaDays != 0 else { return }
                            commitShift(issue: issue, deltaDays: deltaDays)
                        }
                )
            }
            .clipped()
        }
    }

    // MARK: - Unscheduled strip

    private var unscheduledSection: some View {
        DisclosureGroup(isExpanded: $isUnscheduledExpanded) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(unscheduledIssues) { issue in
                        HStack(spacing: 6) {
                            Button {
                                store.send(.selectIssue(issue.id))
                            } label: {
                                HStack(spacing: 4) {
                                    Text(issue.key)
                                        .font(.caption2.monospaced().weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    Text(issue.title)
                                        .font(.caption)
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)

                            Button("今日〜+3日") {
                                scheduleDefaultRange(for: issue)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                .padding(.top, 4)
            }
        } label: {
            Text("未スケジュール (\(unscheduledIssues.count) 件)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    // MARK: - Actions & helpers

    private func shiftRange(days offset: Int) {
        if let next = calendar.date(byAdding: .day, value: offset, to: anchorStartDate) {
            anchorStartDate = next
        }
    }

    private func commitShift(issue: CoreDomain.Issue, deltaDays: Int) {
        let newStart = issue.startDate.flatMap { calendar.date(byAdding: .day, value: deltaDays, to: $0) }
        let newDue = issue.dueDate.flatMap { calendar.date(byAdding: .day, value: deltaDays, to: $0) }
        store.send(.updateIssue(
            idOrKey: issue.id,
            input: UpdateIssueInput(startDate: newStart, dueDate: newDue)
        ))
    }

    private func scheduleDefaultRange(for issue: CoreDomain.Issue) {
        let today = calendar.startOfDay(for: Date())
        let end = calendar.date(byAdding: .day, value: 3, to: today) ?? today
        store.send(.updateIssue(
            idOrKey: issue.id,
            input: UpdateIssueInput(startDate: today, dueDate: end)
        ))
    }

    private var rangeTitle: String {
        guard let end = days.last else { return "" }
        return "\(ShortDateFormatter.string(from: anchorStartDate)) – \(ShortDateFormatter.string(from: end))"
    }

    private func dayLabel(_ date: Date, dayNum: Int) -> String {
        if dayNum == 1 {
            let month = calendar.component(.month, from: date)
            return "\(month)/1"
        }
        return "\(dayNum)"
    }

    private func weekdayShort(_ weekday: Int) -> String {
        switch weekday {
        case 1: return "日"
        case 2: return "月"
        case 3: return "火"
        case 4: return "水"
        case 5: return "木"
        case 6: return "金"
        case 7: return "土"
        default: return ""
        }
    }
}
