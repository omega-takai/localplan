import CoreDomain
import SwiftUI

enum ColorTokens {
    static func color(for token: String) -> Color {
        switch token.lowercased() {
        case "blue": return .blue
        case "orange": return .orange
        case "green": return .green
        case "red": return .red
        case "purple": return .purple
        case "yellow": return .yellow
        case "pink": return .pink
        case "teal": return .teal
        case "indigo": return .indigo
        default: return .secondary
        }
    }

    static func categoryColor(_ category: ColumnCategory) -> Color {
        switch category {
        case .backlog: return .secondary
        case .todo: return .blue
        case .inProgress: return .orange
        case .done: return .green
        case .canceled: return .red
        }
    }

    static func priorityColor(_ priority: IssuePriority) -> Color {
        switch priority {
        case .none: return .secondary
        case .low: return .blue
        case .medium: return .yellow
        case .high: return .orange
        case .urgent: return .red
        }
    }

    static func prioritySymbol(_ priority: IssuePriority) -> String {
        switch priority {
        case .none: return "minus"
        case .low: return "arrow.down"
        case .medium: return "equal"
        case .high: return "arrow.up"
        case .urgent: return "exclamationmark.2"
        }
    }
}

enum ShortDateFormatter {
    static func string(from date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "yyyy/MM/dd"
        return formatter.string(from: date)
    }
}
