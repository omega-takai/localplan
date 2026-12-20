import Foundation

public enum PositionOrdering {
    public static let defaultStep: Double = 1024.0
    public static let minimumGap: Double = 1e-6

    public static func appendPosition(after last: Double?) -> Double {
        guard let last else { return defaultStep }
        return last + defaultStep
    }

    /// `before` と `after` の間へ挿入するための position を返す。
    /// 間隔が狭すぎて精度が落ちる場合は `nil`（リバランス必要）を返す。
    public static func insertPosition(before: Double?, after: Double?) -> Double? {
        switch (before, after) {
        case (nil, nil):
            return defaultStep
        case (let lower?, nil):
            return lower + defaultStep
        case (nil, let upper?):
            return upper - defaultStep
        case (let lower?, let upper?):
            let gap = upper - lower
            if gap <= minimumGap {
                return nil
            }
            return lower + (gap / 2.0)
        }
    }

    public static func rebalancedPositions(count: Int) -> [Double] {
        guard count > 0 else { return [] }
        return (1...count).map { Double($0) * defaultStep }
    }
}

public enum ProjectKeyValidator {
    public static func normalize(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !trimmed.isEmpty, trimmed.count <= 10 else {
            throw DomainError.invalidInput("Project Key は1〜10文字の英大文字・数字で指定してください。")
        }
        guard let first = trimmed.unicodeScalars.first,
              CharacterSet.uppercaseLetters.contains(first),
              first.isASCII else {
            throw DomainError.invalidInput("Project Key の先頭は英字（A-Z）である必要があります。")
        }
        for scalar in trimmed.unicodeScalars {
            let isUpperASCII = scalar.value >= 65 && scalar.value <= 90
            let isDigitASCII = scalar.value >= 48 && scalar.value <= 57
            if !isUpperASCII && !isDigitASCII {
                throw DomainError.invalidInput("Project Key に使用できるのは英字（A-Z）と数字（0-9）のみです。")
            }
        }
        return trimmed
    }

    /// `"LP-12"` 形式の Issue キーを `(projectKey, number)` に分解する。
    public static func parseIssueKey(_ raw: String) -> (projectKey: String, number: Int)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let number = Int(parts[1]),
              number > 0,
              let normalizedKey = try? normalize(String(parts[0])) else {
            return nil
        }
        return (normalizedKey, number)
    }
}
